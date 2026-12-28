import copy
import json
from pathlib import Path

import pytest

from potluck.local import Contributor
from potluck.record import RecordError, append, canonical, check_chain, entry_hash, signed_by
from potluck.verify import Run, verify

VECTORS = json.loads((Path(__file__).parents[2] / "protocol" / "vectors.json").read_text())


@pytest.fixture(scope="module")
def finished(world):
    run = world.run(shards=3, steps=8, rounds=2)
    people = [Contributor(f"c{number}") for number in range(3)]
    for number in (1, 2):
        run.round(number, people)
    run.finish()
    return run


def again(entries):
    """What a hub that wants to deceive would do: write new hashes after a change."""
    chain = []
    for entry in entries:
        append(chain, entry["chain"], entry["kind"], entry["at"], entry["body"])
    return chain


def find(entries, kind):
    return next(entry for entry in entries if entry["kind"] == kind)


def test_the_record_is_whole(world, finished):
    assert verify("tiny", finished.entries, world.blobs).finished


def test_changing_any_entry_shows(finished):
    for number in range(len(finished.entries)):
        for change in (
            lambda entry: entry.update(at="2020-01-01T00:00:00Z"),
            lambda entry: entry["body"].update(x=1),
        ):
            entries = copy.deepcopy(finished.entries)
            change(entries[number])
            with pytest.raises(RecordError):
                check_chain(entries, "tiny")


def test_removing_adding_and_reordering_show(finished):
    whole = finished.entries
    for entries in (
        whole[1:],
        whole[:3] + whole[4:],
        [*whole[:2], whole[3], whole[2], *whole[4:]],
        [whole[0], *whole],
    ):
        with pytest.raises(RecordError):
            check_chain(entries, "tiny")


def test_a_rewritten_chain_shows_against_a_checkpoint(world, finished):
    entries = copy.deepcopy(finished.entries)
    checkpoint = (5, entries[4]["hash"])
    verify("tiny", entries, world.blobs, checkpoint)
    entries[0]["body"]["title"] = "Something else"
    entries = again(entries)
    check_chain(entries, "tiny")  # whole in itself
    with pytest.raises(RecordError, match="checkpoint"):
        verify("tiny", entries, world.blobs, checkpoint)
    with pytest.raises(RecordError, match="checkpoint"):
        verify("tiny", finished.entries[:3], world.blobs, checkpoint)  # the end cut off


@pytest.mark.parametrize(
    ("kind", "change", "problem"),
    [
        ("contribution.submitted", {"examples": 9}, "signature"),
        ("contribution.submitted", {"sha256": "0" * 64}, "signature"),
        ("contribution.judged", {"scale_e6": 1}, "share"),
        ("contribution.judged", {"accepted": False}, "rejected but counted"),
        ("round.closed", {"after_e6": 1}, "quality"),
        ("round.closed", {"adapter": "0" * 64}, "another adapter"),
        ("run.finished", {"salt": "x"}, "exchanged"),
        ("run.approved", {"by": "c_local_proposer"}, "who proposed it"),
    ],
)
def test_a_lie_with_a_whole_chain_is_found(world, finished, kind, change, problem):
    entries = copy.deepcopy(finished.entries)
    find(entries, kind)["body"].update(change)
    with pytest.raises(RecordError, match=problem):
        verify("tiny", again(entries), world.blobs)


def test_an_exchanged_model_is_found(world, finished):
    """The hub publishes a model of its own as the result of a round."""
    entries = copy.deepcopy(finished.entries)
    first, second = [entry for entry in entries if entry["kind"] == "round.closed"]
    second["body"]["adapter"] = first["body"]["adapter"]
    find(entries, "run.finished")["body"]["adapter"] = first["body"]["adapter"]
    with pytest.raises(RecordError, match="not merged as said"):
        verify("tiny", again(entries), world.blobs)


def test_rounds_need_an_approval(finished):
    entries = again([entry for entry in finished.entries if entry["kind"] != "run.approved"])
    with pytest.raises(RecordError, match="before the approval"):
        Run("tiny", entries)


def test_the_shared_examples():
    """The hub's specs read the same file."""
    for example in VECTORS["canonical"]:
        assert canonical(example["value"]).decode() == example["text"]
    for entry in VECTORS["entries"]:
        assert entry_hash(entry) == entry["hash"]
    check_chain(VECTORS["entries"], "example")
    signature = VECTORS["signature"]
    assert signed_by(signature["key"], signature["signature"], signature["statement"])
    assert not signed_by(signature["key"], signature["signature"], signature["statement"] | {"shard": 9})


def test_a_float_has_no_place_in_a_record():
    with pytest.raises(RecordError):
        canonical({"loss": 0.1})
    with pytest.raises(RecordError):
        canonical({"many": 2**60})


def test_a_judge_skips_runs_whose_test_is_elsewhere(tmp_path):
    from potluck.home import Home
    from potluck.store import Blobs
    from potluck.validator import Validator

    class Asked:
        runs = ["theirs", "also-theirs"]

        def call(self, method, path, body):
            left = [run for run in self.runs if run not in body["skip"].split(",")]
            return {"waiting": True, "run": left[0], "state": "judging"} if left else {"waiting": False}

    said, home = [], Home("https://hub.example", tmp_path)
    judge = Validator(Asked(), home, Blobs(home.blobs_folder), 0.1, said.append, only_mine=True)
    assert [judge.once() for _ in range(4)] == [True, True, False, False]
    assert len(said) == 2
    assert "theirs: skipped" in said[0]
    home.keep_secret("theirs", "salt", b"")
    with pytest.raises(ValueError, match="needs a text"):  # the file was brought here: it is read, and this one is empty
        judge.once()
    assert judge.not_here == {"also-theirs"}
