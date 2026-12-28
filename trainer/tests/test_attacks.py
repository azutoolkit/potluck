"""One of four contributors cheats. Its work must be refused for the right reason, the others' kept, and the model must
still get better."""

import pickle

import pytest
import torch

from potluck.judge import Submission, judge, standing_out
from potluck.local import Contributor
from potluck.record import public_key, sign
from potluck.tensors import cosine, dump, likeness, read


class Cheat(Contributor):
    def __init__(self, how):
        super().__init__("c_cheat")
        self.how = how

    def work(self, engine, start, round_, shard):
        return self.how(engine, start, round_, shard)


def flipped(engine, start, round_, shard):
    done = engine.train(start, round_, shard)
    return {name: 2 * start[name] - done[name] for name in start}


def garbage(engine, start, round_, shard):
    done = engine.train(start, round_, shard)
    noise = torch.Generator().manual_seed(1)
    return {name: start[name] + torch.randn(done[name].shape, generator=noise) * (done[name] - start[name]).std() * 2 for name in start}


def oversized(engine, start, round_, shard):
    done = engine.train(start, round_, shard)
    return {name: start[name] + 50 * (done[name] - start[name]) for name in start}


def nothing(engine, start, round_, shard):
    return start


def almost_nothing(engine, start, round_, shard):
    return {name: start[name] + 1e-7 for name in start}


def copied(engine, start, round_, shard):
    return engine.train(start, round_, shard - 1)  # what its neighbour sends


def slightly_changed_copy(engine, start, round_, shard):
    done = engine.train(start, round_, shard - 1)
    return {name: start[name] + 1.01 * (done[name] - start[name]) for name in start}


@pytest.fixture(scope="module")
def started(world):
    """A run that is one round old, so that there is something to spoil."""
    run = world.run()
    run.round(1, [Contributor(f"c{number}") for number in range(4)])
    return run


@pytest.mark.parametrize(
    ("how", "reasons"),
    [
        (flipped, {"made_it_worse"}),
        (garbage, {"made_it_worse", "failed_audit"}),
        (oversized, {"too_large"}),
        (nothing, {"no_work"}),
        (almost_nothing, {"no_work"}),
        (copied, {"duplicate"}),
        (slightly_changed_copy, {"duplicate"}),
    ],
)
def test_a_cheat_is_refused(world, honest, started, how, reasons):
    run = world.run()
    run.entries, run.adapter = list(started.entries), started.adapter
    result = run.round(2, honest[:3] + [Cheat(how)])
    *others, cheat = result.verdicts
    assert (cheat.accepted, cheat.reason in reasons) == (False, True), cheat
    assert cheat.scale_e6 == 0
    assert [verdict.accepted for verdict in others] == [True] * 3
    assert result.kept and result.after_e6 < result.before_e6


def noise(engine, start, round_, shard):
    generator = torch.Generator().manual_seed(2)
    return {name: tensor + torch.randn(tensor.shape, generator=generator) * 0.05 for name, tensor in start.items()}


@pytest.mark.parametrize("seed", [0, 1, 2])
def test_the_first_round_is_fair(world, honest, seed):
    """The model learns most in it, and pieces differ most. Good work was once refused here for how it mixed."""
    done = {}

    class Same(Contributor):
        def work(self, engine, start, round_, shard):
            if shard not in done:
                done[shard] = engine.train(start, round_, shard)
            return done[shard]

    people = [Same(one.account) for one in honest]
    result = world.run(seed=seed).round(1, people)
    assert [verdict.reason for verdict in result.verdicts] == ["accepted"] * 4
    result = world.run(seed=seed).round(1, people[:3] + [Cheat(noise)])
    assert [verdict.reason for verdict in result.verdicts] == ["accepted"] * 3 + ["failed_audit"]


def remembered(world, **changes):
    """People of a run whose work is trained once, however often it is judged."""
    done = {}

    class Same(Contributor):
        def work(self, engine, start, round_, shard):
            if (round_, shard) not in done:
                done[round_, shard] = engine.train(start, round_, shard)
            return done[round_, shard]

    return [Same(f"c{number}") for number in range(world.job(**changes).shards)]


@pytest.mark.parametrize("cheats", [1, 2, 3])
@pytest.mark.parametrize("how", [flipped, garbage])
def test_cheats_are_found_when_the_model_learns_slowly(world, how, cheats):
    """Then no piece changes the result much, and bad ones used to be taken. Three of four is a majority of cheats."""
    slow = {"lr_e6": 20}
    run = world.run(**slow)
    people = remembered(world, **slow)
    result = run.round(1, [Cheat(how) for _ in range(cheats)] + people[cheats:])
    assert result.after_e6 > result.before_e6 * 0.8  # it does learn slowly
    assert [verdict.accepted for verdict in result.verdicts] == [False] * cheats + [True] * (4 - cheats)
    assert {verdict.reason for verdict in result.verdicts[:cheats]} <= {"failed_audit", "duplicate"}
    assert result.kept


def test_honest_work_is_taken_to_the_end_of_a_run(world):
    """When there is little left to learn, most pieces look harmful alone, and together they still help."""
    changes = {"rounds": 8, "lr_e6": 5000}
    run = world.run(**changes)
    for number in range(1, 9):
        result = run.round(number, remembered(world, **changes))
        assert [verdict.reason for verdict in result.verdicts] == ["accepted"] * 4
    assert any(verdict.loss_e6 > result.before_e6 for verdict in result.verdicts)


def test_who_has_nobody_to_compare_with_is_done_again(world):
    alone = {"shards": 1}
    assert world.run(**alone).round(1, remembered(world, **alone)).verdicts[0].audited
    verdict = world.run(**alone | {"lr_e6": 20}).round(1, [Cheat(garbage)]).verdicts[0]
    assert (verdict.accepted, verdict.reason) == (False, "failed_audit")


def test_who_stands_out():
    def table(*directions):
        rows = torch.nn.functional.normalize(torch.tensor(directions, dtype=torch.float64), dim=1)
        return (rows @ rows.T).tolist()

    good, near, bad = (1.0, 0.3, 0.0), (1.0, 0.0, 0.3), (-1.0, 0.1, 0.0)
    assert standing_out(table(good, near), set()) == []
    assert standing_out(table(good, near, bad), set()) == [2]
    assert standing_out(table(good, near, bad), {2}) in ([0, 1], [1, 0])  # the odd one was right, so the others are asked
    assert standing_out(table(good, near, bad), {0, 1, 2}) == []
    assert standing_out(table(good), set()) == [0]


def test_likeness_is_the_cosine_of_each_with_each():
    items = [{"a": torch.randn(4, 3), "b": torch.randn(5)} for _ in range(4)]
    table = likeness(items)
    assert all(abs(float(table[a, b]) - cosine(items[a], items[b])) < 1e-9 for a in range(4) for b in range(4))
    assert likeness([]).tolist() == []


def test_an_audit_finds_work_on_other_data(world, honest, started):
    """Training on data of one's own can pass the quality test. Doing the same work again shows it."""

    def own_data(engine, start, round_, shard):
        texts, engine.texts = (
            engine.texts,
            ["user: what did ana bring to the hall? bot: soup."] * len(engine.texts),
        )
        try:
            return engine.train(start, round_, shard)
        finally:
            engine.texts = texts

    run = world.run()
    run.entries, run.adapter = list(started.entries), started.adapter
    result = run.round(2, honest[:3] + [Cheat(own_data)], audit=lambda item: item.shard in (0, 3))
    assert result.verdicts[0].accepted and result.verdicts[0].audited
    assert not result.verdicts[3].accepted
    assert result.verdicts[3].reason in ("failed_audit", "made_it_worse")


def test_a_round_of_only_cheats_changes_nothing(world, started):
    run = world.run()
    run.entries, run.adapter = list(started.entries), started.adapter
    result = run.round(2, [Cheat(flipped) for _ in range(4)])
    assert not result.kept
    assert run.adapter == started.adapter


def test_broken_files_and_signatures_are_refused_without_stopping(world, started):
    run, start_sha = started, started.adapter
    engine = run.engine
    start = read(world.blobs.get(start_sha), engine.adapter())
    good = engine.train(start, 2, 0)
    name = next(iter(good))

    class Danger:
        def __reduce__(self):
            return (pytest.fail, ("a pickle was opened",))

    huge_header = (2**62).to_bytes(8, "little") + b"{}"
    files = {
        "pickle": pickle.dumps(Danger()),
        "empty": b"",
        "header": huge_header,
        "nan": dump(good | {name: torch.full_like(good[name], float("nan"))}),
        "shape": dump(good | {name: torch.zeros(3, 3)}),
        "layer": dump({key: value for key, value in good.items() if key != name}),
        "extra": dump(good | {"another.layer": torch.zeros(2)}),
        "missing": None,
    }
    who = Contributor("c_cheat")
    submissions = []
    for number, (label, data) in enumerate(files.items()):
        sha = "f" * 64 if data is None else world.blobs.put(data)
        item = Submission(label, who.account, 1, sha, 80, public_key(who.key), "", number)
        item.signature = sign(who.key, item.statement("tiny", 2, start_sha))
        submissions.append(item)
    sha = world.blobs.put(dump(good))
    for label, examples, signature in (("unsigned", 80, "00" * 64), ("no hex", 80, "zz"), ("lied", 81, None)):
        item = Submission(label, who.account, 0, sha, examples, public_key(who.key), signature or "", 50)
        item.signature = signature or sign(who.key, item.statement("tiny", 2, start_sha))
        submissions.append(item)

    result = judge(engine, "tiny", 2, start_sha, submissions, world.blobs.get, ["user: hi? bot: hi."])
    reasons = {verdict.id: verdict.reason for verdict in result.verdicts}
    assert reasons == {label: "malformed" for label in files} | {
        "unsigned": "bad_signature", "no hex": "bad_signature", "lied": "wrong_shard",
    }  # fmt: skip
    assert not result.kept
