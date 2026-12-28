"""Several computers judge: others repeat work, and the run's own judge believes none of them."""

import random
from types import SimpleNamespace

import pytest
import torch
from test_attacks import flipped, remembered

from potluck.hub import HubError
from potluck.judge import Helpers
from potluck.record import RecordError
from potluck.store import Blobs
from potluck.tensors import dump, read
from potluck.validator import OtherJudges, Validator
from potluck.verify import verify

SLOW = {"lr_e6": 20}  # reversed work is only found by doing it again


class Others(Helpers):
    """Other maintainers' computers. *how* makes the file they send for a piece, or None when they send nothing."""

    def __init__(self, run, how, by="c_other"):
        self.run, self.how, self.by = run, how, by
        self.asked, self.here, self.start = [], {}, run.adapter

    def ask(self, submissions):
        for item in submissions:
            if item.id not in self.asked:
                self.asked.append(item.id)
                if (made := self.how(self, item)) is not None:
                    self.here[item.id] = (self.run.blobs.put(dump(made)), self.by)

    def done(self):
        return self.here


def again(others, item):
    start = read(others.run.blobs.get(others.start), others.run.engine.adapter())
    return others.run.engine.train(start, 1, item.shard)


def the_piece_itself(others, item):
    return read(others.run.blobs.get(item.sha256), others.run.engine.adapter())


def nonsense(others, item):
    return {name: tensor + torch.randn_like(tensor) for name, tensor in others.run.engine.adapter().items()}


class Cheat:
    def __init__(self, honest):
        self.account, self.key = "c_cheat", honest.key

    def work(self, engine, start, round_, shard):
        return flipped(engine, start, round_, shard)


def judged(world, how, people=None, sample=0.0, by="c_other", audit=lambda _: True, **more):
    """One judged round, and how often the run's own judge trained."""
    run = world.run(**SLOW)
    people = people or remembered(world, **SLOW)
    others = Others(run, how, by)
    trained, real = [], run.engine.train

    def counted(start, round_, shard, on_step=None):
        if on_step:  # only the judge gives one
            trained.append(shard)
        return real(start, round_, shard, on_step)

    run.engine.train = counted
    result = run.round(1, people, audit, others, sample=sample, chance=random.Random(1), **more)
    run.engine.train = real
    return SimpleNamespace(run=run, result=result, others=others, trained=trained, reasons=[v.reason for v in result.verdicts])


@pytest.fixture(scope="module")
def alone(world):
    return judged(world, lambda *_: None)


def test_others_take_the_work_and_nothing_else_changes(world, alone):
    shared = judged(world, again)
    assert len(alone.trained) == 4
    assert shared.trained == []
    assert shared.reasons == alone.reasons == ["accepted"] * 4
    assert shared.run.adapter == alone.run.adapter  # the same model, to the last bit
    assert (shared.result.before_e6, shared.result.after_e6) == (alone.result.before_e6, alone.result.after_e6)
    assert all(verdict.repeat and verdict.audited for verdict in shared.result.verdicts)
    assert all(verdict.repeat is None and verdict.audited for verdict in alone.result.verdicts)


def test_nobody_is_refused_because_of_what_another_computer_sends(world):
    done = judged(world, nonsense)
    assert done.reasons == ["accepted"] * 4
    assert len(done.trained) == 4
    assert all(verdict.repeat is None for verdict in done.result.verdicts)


def test_who_stands_out_is_found_with_the_help_of_others(world):
    people = remembered(world, **SLOW)
    done = judged(world, again, [Cheat(people[0]), *people[1:]], audit=lambda _: False)
    assert done.reasons == ["failed_audit"] + ["accepted"] * 3


def test_who_sends_the_piece_back_as_a_repeat_is_caught_and_believed_no_more(world):
    people = remembered(world, **SLOW)
    lied, said = set(), []
    done = judged(world, the_piece_itself, [*people[:2], *(Cheat(one) for one in people[2:])], sample=1.0, lied=lied, say=said.append)
    assert done.reasons == ["accepted"] * 2 + ["failed_audit"] * 2
    assert lied == {"c_other"}
    assert sum("do not count any more" in line for line in said) == 1
    assert all(verdict.repeat is None for verdict in done.result.verdicts if not verdict.accepted)


def test_what_a_liar_said_before_is_looked_at_again(world):
    """The first lie goes unnoticed, the second one does not."""
    people = remembered(world, **SLOW)

    class Second:
        rolls = 0

        def random(self):
            Second.rolls += 1
            return 1.0 if Second.rolls == 1 else 0.0

    run = world.run(**SLOW)
    others = Others(run, the_piece_itself)
    result = run.round(1, [*people[:2], *(Cheat(one) for one in people[2:])], lambda item: item.shard > 1, others, chance=Second())
    assert [verdict.reason for verdict in result.verdicts] == ["accepted"] * 2 + ["failed_audit"] * 2


def test_a_repeat_by_the_person_whose_work_it_is_counts_for_nothing(world):
    done = judged(world, the_piece_itself, by="c0")
    assert 0 in done.trained  # c0 handed in the first piece
    assert done.result.verdicts[0].repeat is None


def test_the_judge_stops_when_the_result_arrives_meanwhile(world):
    run, steps = world.run(**SLOW), []

    class Late(Others):
        def done(self):
            return self.here if len(steps) > 3 else {}

    others, real = Late(run, again), run.engine.train

    def counted(start, round_, shard, on_step=None):
        return real(start, round_, shard, on_step and (lambda *_: (steps.append(1), on_step(*_))))

    run.engine.train = counted
    result = run.round(1, remembered(world, **SLOW), lambda item: item.shard == 0, others, sample=0.0)
    assert len(steps) == 4 < run.job.steps
    assert result.verdicts[0].audited and result.verdicts[0].repeat


def test_the_record_shows_the_repeats_and_verify_checks_them(world):
    done = judged(world, again)
    judgements = [entry["body"] for entry in done.run.entries if entry["kind"] == "contribution.judged"]
    assert all(body["repeat"]["by"] == "c_other" for body in judgements)
    said = []
    verify("tiny", done.run.entries, done.run.blobs, say=said.append)
    assert any(line.startswith("repeats: 4") for line in said)

    judged_as = lambda repeat: rewritten(done.run, repeat)  # noqa: E731
    with pytest.raises(RecordError, match="not what came out"):
        verify("tiny", judged_as({"by": "c_other", "sha256": done.run.blobs.put(dump(nonsense(done.others, None)))}), done.run.blobs)
    with pytest.raises(RecordError, match="who handed it in"):
        verify("tiny", judged_as({"by": "c0", "sha256": judgements[0]["repeat"]["sha256"]}), done.run.blobs)


def rewritten(run, repeat):
    """The run's record, sound as a chain, with another repeat of the first piece."""
    from potluck.record import append

    entries, first = [], True
    for entry in run.entries:
        body = entry["body"]
        if entry["kind"] == "contribution.judged" and first:
            body, first = body | {"repeat": repeat}, False
        append(entries, run.chain, entry["kind"], entry["at"], body)
    return entries


class HubList:
    """The hub's list of repeats."""

    def __init__(self, blobs, answers):
        self.blobs, self.answers, self.calls = blobs, answers, []

    def call(self, method, path, body=None):
        self.calls.append((path, body))
        answer = self.answers.pop(0) if self.answers else {"repeats": []}
        if isinstance(answer, Exception):
            raise answer
        return answer

    def fetch(self, sha, blobs, limit=0):
        if sha == "f" * 64:
            raise HubError(404, "the hub does not have that")


def test_a_list_that_cannot_be_had_stops_nothing(tmp_path, monkeypatch):
    monkeypatch.setattr(OtherJudges, "LOOK_EVERY", 0.0)
    good, gone = "a" * 64, "f" * 64
    row = lambda id_, sha: {"id": id_, "sha256": sha, "by": "c_1"}  # noqa: E731
    hub = HubList(None, [HubError(500, "x"), OSError("x"), {"repeats": [row("w1", good), row("w2", "")]}, {"repeats": [row("w3", gone)]}])
    others = OtherJudges(hub, Blobs(tmp_path), "run", 1, 1000)
    assert others.done() == {} and hub.calls == []  # nothing was asked, so there is nothing to look for
    others.ask([SimpleNamespace(id="w1"), SimpleNamespace(id="w2")])
    assert hub.calls[0][1]["ids"] == "w1,w2"
    assert others.done() == {}
    assert others.done() == {"w1": (good, "c_1")}
    assert others.done() == {"w1": (good, "c_1")}


def helping(world, tmp_path, answers, trained):
    from contextlib import contextmanager

    said = []
    hub = HubList(None, answers)
    hub.upload = lambda sha, path, run="": hub.calls.append(("upload", sha))
    home = SimpleNamespace(secret=lambda run: None)
    judge = Validator(hub, home, Blobs(tmp_path / "b"), 0.1, said.append)
    if judge.helper is None:
        pytest.skip("there is no sandbox here")

    @contextmanager
    def fake(run, round_, shard, start):
        file = tmp_path / "out"
        file.write_bytes(trained())
        yield None, file

    judge.helper.trained = fake
    return judge, hub, said


WORK = {"work": True, "id": "w_1", "run": "r", "round": 2, "shard": 3, "start": "a" * 64}


def test_a_judge_without_a_round_helps_another(world, tmp_path):
    judge, hub, said = helping(world, tmp_path, [{"waiting": False}, WORK, {"ok": True}], lambda: b"result")
    assert judge.once()
    assert [path for path, _ in hub.calls] == ["/agent/judging/next", "/agent/judging/take_repeat", "upload", "/agent/judging/repeated"]
    assert "piece 4 again" in said[-1]


def test_a_helper_that_is_late_or_fails_goes_on(world, tmp_path):
    judge, hub, said = helping(
        world, tmp_path, [{"waiting": False}, WORK, HubError(409, "late"), {"waiting": False}, WORK, {"waiting": False}], lambda: b"result"
    )
    assert judge.once() and "faster" in said[-1]

    def broken(*_):
        raise RuntimeError("the training stopped")

    judge.helper.trained = broken
    assert judge.once() and "repeats no work" in said[-1]
    assert not judge.once()  # it asks for no more


def test_only_mine(world, tmp_path):
    hub = HubList(None, [{"waiting": False}])
    judge = Validator(hub, SimpleNamespace(secret=lambda run: None), Blobs(tmp_path), 0.1, str, only_mine=True)
    assert not judge.once()
    assert [path for path, _ in hub.calls] == ["/agent/judging/next"]
