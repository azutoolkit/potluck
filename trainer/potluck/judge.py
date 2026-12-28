"""What is checked before a contribution becomes part of the model."""

from __future__ import annotations

import statistics
from collections import defaultdict
from dataclasses import dataclass

from .engine import Engine
from .job import Job
from .record import RecordError, signed_by, statement
from .store import BlobError
from .tensors import Malformed, Tensors, add_scaled, cosine, norm, read, subtract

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


def judge(
    engine: Engine,
    run: str,
    round_: int,
    start_sha: str,
    submissions: list[Submission],
    fetch,
    hidden: list[str],
    audit=lambda submission: False,
) -> Result:
    """Checks every submission of a round and merges the good ones. *fetch* gives a file by its hash, *hidden* are the
    test texts that contributors never see, and *audit* says whose work is done again to compare."""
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
    seen: list[Submission] = []
    for submission in ordered:
        if submission.id not in changes:
            continue
        length = lengths[submission.id]
        if length > job.clip_e3 / 1000 or length > usual * TOO_LONG:
            reject(submission, "too_large")
        elif length == 0 or length < usual * TOO_SHORT:
            reject(submission, "no_work")
        elif any(cosine(changes[submission.id], changes[other.id]) > SAME for other in seen):
            reject(submission, "duplicate")  # the first one to send it keeps it
        else:
            seen.append(submission)

    accepted: list[Submission] = []
    for submission in seen:
        change = changes[submission.id]
        loss = engine.loss(add_scaled(start, [(1_000_000, change)]), hidden)
        if loss > before * WORSE_ALONE:
            reject(submission, "made_it_worse", e6(loss))
            continue
        audited = bool(audit(submission))
        if audited:
            again = subtract(engine.train(start, round_, submission.shard), start)
            if cosine(change, again) < AUDIT_MATCH:
                reject(submission, "failed_audit", e6(loss), True)
                continue
        verdicts[submission.id] = Verdict(submission.id, True, "accepted", e6(loss), audited)
        accepted.append(submission)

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
