"""What is checked before a contribution becomes part of the model."""

from __future__ import annotations

import random
import statistics
from collections import defaultdict
from collections.abc import Callable
from dataclasses import dataclass, field

from .engine import Engine
from .job import Job
from .record import RecordError, signed_by, statement
from .store import BlobError
from .tensors import Malformed, Tensors, add_scaled, cosine, likeness, norm, read, subtract

# Alone, a contribution may make the hidden test this much worse: honest work on a small shard is noisy, and the noise of
# many cancels out when they are merged. Work against the goal is far above it.
WORSE_ALONE = 1.5
# In the merged model it is left out when the model is this much better without it.
BETTER_WITHOUT = 1.02
# But only work that is this much worse on its own than the usual work of the round. An average can be better without one
# part of it although that part is good: the best work of a round must never be refused for how it mixes.
# Measured in docs/training.md: 1.1 still refused honest work, 1.5 let noise through.
WORSE_THAN_USUAL = 1.25
TOO_LONG = 4.0  # times the usual length in the round
TOO_SHORT = 0.05
SAME = 0.9999
# Honest pieces of a round point the same way, even when each alone does little: measured from 0.18 up, noise at 0.01 and
# reversed work below 0. A piece that points elsewhere is not refused for it, its training is done again.
# Measured in docs/training.md. How much a piece helps cannot tell: late in a run most honest work looks harmful alone.
ELSEWHERE = 0.05
LESS_THAN_USUAL = 0.5  # or with less than this part of the usual likeness
AUDIT_MATCH = 0.95  # different GPUs round differently; other data or no training is far below this


@dataclass
class Submission:
    id: str
    account: str  # the contributor's public id
    shard: int
    sha256: str
    examples: int
    key: str
    signature: str
    seq: int = 0  # the order they came in

    def statement(self, run: str, round_: int, start: str) -> dict:
        return statement(run, round_, self.shard, start, self.sha256, self.examples)


@dataclass
class Verdict:
    id: str
    accepted: bool
    reason: str
    loss_e6: int | None = None  # the hidden test with only this contribution added
    audited: bool = False
    scale_e6: int = 0  # its part of the merged model
    repeat: str | None = None  # the file of another maintainer's computer that did the work again, if that showed it


@dataclass
class Result:
    verdicts: list[Verdict]
    before_e6: int
    after_e6: int
    kept: bool  # False: the merged model was worse, so the round changed nothing
    adapter: Tensors


def e6(value: float) -> int:
    return round(value * 1_000_000)


def shares(job: Job, parts: list[tuple[str, str, int]]) -> dict[str, int]:
    """How much each accepted contribution (id, account, examples) counts, in millionths of its change. No account gets more than the
    cap, unless there are too few accounts to share the rest."""
    by_account: dict[str, int] = defaultdict(int)
    for _, account, examples in parts:
        by_account[account] += examples
    total = sum(by_account.values())
    cap = max(job.account_cap_e6 / 1e6, 1 / max(1, len(by_account)))
    weight = {account: examples / total for account, examples in by_account.items()}
    while True:
        over = {account for account, value in weight.items() if value > cap + 1e-12}
        if not over:
            break
        spare = sum(weight[account] - cap for account in over)
        for account in over:
            weight[account] = cap
        rest = {account: value for account, value in weight.items() if value < cap - 1e-12}
        if not rest:
            break
        size = sum(rest.values())
        for account, value in rest.items():
            weight[account] = value + spare * value / size
    return {id_: int(1e6 * weight[account] * examples / by_account[account]) for id_, account, examples in parts}


class Helpers:
    """Other maintainers' computers that do work again. Without any, the judge does all of it."""

    def ask(self, submissions: list[Submission]) -> None:
        """Lets them begin. The judge goes on with something else meanwhile."""

    def done(self) -> dict[str, tuple[str, str]]:
        """What they handed in so far: for the id of the piece, the hash of their file and the person it is from."""
        return {}


class Arrived(Exception):
    """Somebody else's result came while this computer was doing the same work."""


@dataclass
class Again:
    """Does work again to see whether it was done as agreed, with the help of others.

    Another computer's file counts only when it shows that the work is good. Before work is refused, this computer does it
    itself. Some of the good ones it does itself as well: somebody could send the piece back and call it a repeat."""

    # The change that the work should have made. It calls the second one after each step.
    train: Callable[[Submission, Callable[..., None]], Tensors]
    read: Callable[[str], Tensors]  # the change in somebody's file
    helpers: Helpers = field(default_factory=Helpers)
    sample: float = 0.1  # how many of the others' results this computer checks
    chance: random.Random = field(default_factory=random.SystemRandom)
    lied: set[str] = field(default_factory=set)  # whose results do not count any more
    say: Callable[[str], None] = lambda line: None

    def fits(self, submission: Submission, change: Tensors) -> tuple[bool, str | None]:
        """Whether the work is good, and the file of the other computer that showed it."""
        sha, by = self._result(submission)
        if not sha:

            def look(*_) -> None:
                if self._result(submission)[0]:
                    raise Arrived

            try:
                return self._good(submission, change, look), None
            except Arrived:
                sha, by = self._result(submission)
        if self._same(change, sha):
            return self._shown(submission, change, sha, by)
        return self._good(submission, change), None

    def _result(self, submission: Submission) -> tuple[str, str]:
        sha, by = self.helpers.done().get(submission.id, ("", ""))
        return (sha, by) if by not in self.lied and by != submission.account else ("", "")

    def _good(self, submission: Submission, change: Tensors, on_step: Callable[..., None] = lambda *_: None) -> bool:
        return cosine(change, self.train(submission, on_step)) >= AUDIT_MATCH

    def _shown(self, submission: Submission, change: Tensors, sha: str, by: str) -> tuple[bool, str | None]:
        if self.chance.random() >= self.sample or self._good(submission, change):
            return True, sha
        self.lied.add(by)
        self.say(f"{by} says that {submission.id} is good work, and it is not. Their results do not count any more")
        return False, None

    def _same(self, change: Tensors, sha: str) -> bool:
        try:
            return cosine(change, self.read(sha)) >= AUDIT_MATCH
        except (Malformed, BlobError):
            return False


def standing_out(like: list[list[float]], proven: set[int]) -> list[int]:
    """The pieces that agree so little with the others that their work must be done again. First the oddest, then what would
    still stand out without it, and so on. *like* is the cosine of each with each. Those in *proven* were done again already,
    and the others must agree with them too: a majority of cheats agrees with itself."""
    left, odd = list(range(len(like))), []

    def agrees(one: int, others: list[int]) -> float:
        size = sum(like[a][b] for a in others for b in others)
        return sum(like[one][other] for other in others) / size**0.5 if size > 0 else 0.0

    while left:
        usual = {one: agrees(one, [other for other in left if other != one]) for one in left}
        limit = max(ELSEWHERE, statistics.median(usual.values()) * LESS_THAN_USUAL)
        open_ = [one for one in left if one not in proven]
        found = [(usual[one], one) for one in open_ if usual[one] < limit]
        if proven:
            found += [(match, one) for one in open_ if (match := agrees(one, sorted(proven))) < ELSEWHERE]
        if not found:
            break
        odd.append(min(found)[1])
        left.remove(odd[-1])
    return odd


def waiting_first(helpers: Helpers, submissions: list[Submission]):
    """Gives the pieces that others have finished before those that this computer has to do itself: by then more are done."""
    left = list(submissions)
    while left:
        done = helpers.done()
        # From the end, because the others begin at the start of the list.
        yield left.pop(next((at for at, item in enumerate(left) if item.id in done), -1))


def judge(
    engine: Engine,
    run: str,
    round_: int,
    start_sha: str,
    submissions: list[Submission],
    fetch,
    hidden: list[str],
    audit=lambda submission: False,
    helpers: Helpers | None = None,
    **more,
) -> Result:
    """Checks every submission of a round and merges the good ones. *fetch* gives a file by its hash, *hidden* are the
    test texts that contributors never see, and *audit* says whose work is done again to compare.
    *helpers* are other computers that can do that, and *more* goes to `Again`."""
    job = engine.job
    start = read(fetch(start_sha), engine.adapter())
    before = engine.loss(start, hidden)
    verdicts: dict[str, Verdict] = {}
    changes: dict[str, Tensors] = {}

    def reject(submission: Submission, reason: str, loss: int | None = None, audited: bool = False) -> None:
        changes.pop(submission.id, None)
        verdicts[submission.id] = Verdict(submission.id, False, reason, loss, audited)

    ordered = sorted(submissions, key=lambda submission: submission.seq)
    for submission in ordered:
        try:
            signed = signed_by(submission.key, submission.signature, submission.statement(run, round_, start_sha))
        except RecordError:
            signed = False
        if not signed:
            reject(submission, "bad_signature")
            continue
        if submission.examples != len(job.lines(round_, submission.shard)):
            reject(submission, "wrong_shard")
            continue
        try:
            changes[submission.id] = subtract(read(fetch(submission.sha256), start), start)
        except (Malformed, BlobError):
            reject(submission, "malformed")

    # Length first: it is cheap, and a huge change would spoil every later comparison.
    lengths = {id_: norm(change) for id_, change in changes.items()}
    usual = statistics.median(lengths.values()) if lengths else 0.0
    sound: list[Submission] = []
    for submission in ordered:
        if submission.id not in changes:
            continue
        length = lengths[submission.id]
        if length > job.clip_e3 / 1000 or length > usual * TOO_LONG:
            reject(submission, "too_large")
        elif length == 0 or length < usual * TOO_SHORT:
            reject(submission, "no_work")
        else:
            sound.append(submission)
    like = likeness([changes[submission.id] for submission in sound]).tolist()
    row = {submission.id: number for number, submission in enumerate(sound)}
    seen: list[Submission] = []
    for submission in sound:
        if any(like[row[submission.id]][row[other.id]] > SAME for other in seen):
            reject(submission, "duplicate")  # the first one to send it keeps it
        else:
            seen.append(submission)

    again = Again(
        lambda submission, on_step: subtract(engine.train(start, round_, submission.shard, on_step), start),
        lambda sha: subtract(read(fetch(sha), start), start),
        helpers or Helpers(),
        **more,
    )
    # Drawn before the hidden test, so that the others can work while this computer is busy with it.
    drawn = [submission for submission in seen if audit(submission)]
    again.helpers.ask(drawn)

    accepted: list[Submission] = []
    for submission in seen:
        change = changes[submission.id]
        loss = engine.loss(add_scaled(start, [(1_000_000, change)]), hidden)
        if loss > before * WORSE_ALONE:
            reject(submission, "made_it_worse", e6(loss))
            continue
        verdicts[submission.id] = Verdict(submission.id, True, "accepted", e6(loss))
        accepted.append(submission)

    def do_again(submission: Submission) -> None:
        verdict, trusted = verdicts[submission.id], len(again.lied)
        good, verdict.repeat = again.fits(submission, changes[submission.id])
        if good:
            verdict.audited = True
        else:
            reject(submission, "failed_audit", verdict.loss_e6, True)
            accepted.remove(submission)
        if len(again.lied) > trusted:
            # What the same person said about others in this round is worth nothing either.
            done = again.helpers.done()
            for other in [item for item in accepted if verdicts[item.id].repeat and done.get(item.id, ("", ""))[1] in again.lied]:
                do_again(other)

    for submission in waiting_first(again.helpers, [submission for submission in drawn if submission in accepted]):
        do_again(submission)

    # Whose work points elsewhere does not lose it for that. It is done again, and that decides.
    while accepted:
        table = [[like[row[one.id]][row[other.id]] for other in accepted] for one in accepted]
        odd = standing_out(table, {number for number, item in enumerate(accepted) if verdicts[item.id].audited})
        if not odd:
            break
        again.helpers.ask([accepted[number] for number in odd[1:]])  # this computer begins with the oddest
        do_again(accepted[odd[0]])

    def merge(items: list[Submission]) -> tuple[dict[str, int], Tensors, float]:
        scales = shares(job, [(item.id, item.account, item.examples) for item in items])
        merged = add_scaled(start, [(scales[item.id], changes[item.id]) for item in items])
        return scales, merged, engine.loss(merged, hidden) if items else before

    scales, merged, after = merge(accepted)
    # Leave out what harms the others, the worst first. Two cannot be told apart this way, so it takes three.
    while len(accepted) > 2:
        usual_loss = statistics.median(verdicts[item.id].loss_e6 for item in accepted)
        suspects = [item for item in accepted if verdicts[item.id].loss_e6 > usual_loss * WORSE_THAN_USUAL]
        if not suspects:
            break
        without = {item.id: merge([other for other in accepted if other is not item])[2] for item in suspects}
        worst = min(suspects, key=lambda item: without[item.id])
        if after <= without[worst.id] * BETTER_WITHOUT:
            break
        reject(worst, "made_it_worse", verdicts[worst.id].loss_e6, verdicts[worst.id].audited)
        accepted.remove(worst)
        scales, merged, after = merge(accepted)
    kept = bool(accepted) and after <= before
    for item in accepted:
        verdicts[item.id].scale_e6 = scales[item.id] if kept else 0
    return Result([verdicts[item.id] for item in ordered], e6(before), e6(after), kept, merged if kept else start)
