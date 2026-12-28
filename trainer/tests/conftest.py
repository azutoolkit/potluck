import random
from types import SimpleNamespace

import pytest
import torch

from potluck import tiny
from potluck.job import Job
from potluck.local import Contributor, LocalRun
from potluck.store import Blobs


def shared_story(rng: random.Random) -> str:
    """Like `tiny.potluck_story`, without naming the food twice. A model learns to repeat it all at once, and in which round is
    chance, for one computer as for four. That would compare luck: docs/training.md has the numbers."""
    return f"user: what did {rng.choice(tiny.NAMES)} bring to the {rng.choice(tiny.PLACES)}? bot: {rng.choice(tiny.FOODS)}, and we share."


@pytest.fixture(scope="session")
def world(tmp_path_factory):
    """A tiny base model, training data and a hidden test."""
    torch.set_num_threads(2)
    folder = tmp_path_factory.mktemp("world")
    base = tiny.make_base(folder / "base")
    blobs = Blobs(folder / "blobs")
    rng = random.Random(5)
    texts = tiny.distinct(shared_story, 320, rng)
    hidden = tiny.jsonl(tiny.distinct(shared_story, 40, rng, set(texts)))
    files = {path.name: blobs.put(path.read_bytes()) for path in base.iterdir()}
    data = blobs.put(tiny.jsonl(texts))

    def job(**changes) -> Job:
        settings = dict(shards=4, rounds=8, steps=20, batch=8, length=96, lr_e6=5000)
        return Job(base=files, data=data, examples=320, targets=tiny.TARGETS, **(settings | changes))

    def run(**changes) -> LocalRun:
        return LocalRun("tiny", job(**changes), blobs, folder / "models", hidden)

    return SimpleNamespace(folder=folder, blobs=blobs, job=job, run=run, hidden=hidden)


@pytest.fixture
def honest():
    return [Contributor(f"c{number}") for number in range(4)]
