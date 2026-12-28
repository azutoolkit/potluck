from potluck.job import JobError
from potluck.judge import shares
from potluck.verify import verify


def test_together_is_as_good_as_alone(world, honest):
    """Four computers for half as long (so with twice the work in total) come within 5% of one computer, from the second round
    on. In the first they are behind: averaging costs something. docs/training.md has the numbers."""
    alone, together = world.run(shards=1, steps=80), world.run(shards=4, steps=40)
    one = [alone.round(number, honest).after_e6 for number in range(1, 9)]
    four = [together.round(number, honest).after_e6 for number in range(1, 9)]
    assert one[-1] < 600_000, one  # it began near 2, and what cannot be guessed (who, where, what) costs about 0.57
    assert all(b <= a * 1.05 for a, b in zip(one[1:], four[1:], strict=True)), (one, four)  # the first round is behind

    together.finish()
    lines = []
    run = verify("tiny", together.entries, world.blobs, audits=1, say=lines.append)
    assert len(run.rounds) == 8
    assert any(line.startswith("audit") for line in lines)


def test_honest_work_is_accepted(world, honest):
    run = world.run(steps=4)  # small steps, so that there is something to learn in every round
    results = [run.round(number, honest) for number in range(1, 9)]
    reasons = [verdict.reason for result in results for verdict in result.verdicts]
    assert reasons.count("accepted") >= len(reasons) - 1
    losses = [result.after_e6 for result in results]
    assert losses == sorted(losses, reverse=True)


def test_no_account_gets_more_than_the_cap(world):
    job = world.job(account_cap_e6=400_000)
    scales = shares(job, [("a", "big", 900), ("b", "big", 900), ("c", "x", 100), ("d", "y", 100)])
    assert scales["a"] + scales["b"] <= 400_000
    assert 999_990 <= sum(scales.values()) <= 1_000_000
    assert sum(shares(job, [("a", "only", 5)]).values()) == 1_000_000


def test_a_job_is_data_and_nothing_else(world):
    import pytest

    from potluck.job import Job

    good = world.job().dump()
    assert Job.read(good).dump() == good
    for change in (
        {"code": "import os"},
        {"base": {"model.py": "0" * 64}},
        {"base": {"pytorch_model.bin": "0" * 64}},
        {"base": {"../model.safetensors": "0" * 64}},
        {"steps": 10**9},
        {"steps": True},
        {"rounds": "4"},
        {"targets": ["(a+)+$"]},
        {"data": "https://example.com/data"},
    ):
        with pytest.raises(JobError):
            Job.read(good | change)
