"""A training job. It is data, never code: everything it can say is in this file."""

from __future__ import annotations

import random
import re
from dataclasses import asdict, dataclass, fields

HEX = re.compile(r"[0-9a-f]{64}")
# Files a base model may consist of. No Python, no pickle.
MODEL_FILES = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,120}\.(safetensors|json|txt|model|jinja)")

LIMITS = {
    "examples": (1, 50_000_000),
    "shards": (1, 10_000),
    "rounds": (1, 10_000),
    "rank": (1, 256),
    "alpha": (1, 1024),
    "steps": (1, 100_000),
    "batch": (1, 1024),
    "length": (8, 32_768),
    "lr_e6": (1, 1_000_000),
    "seed": (0, 2**31 - 1),
    "clip_e3": (1, 1_000_000),
    "account_cap_e6": (1, 1_000_000),
}


class JobError(ValueError):
    pass


@dataclass(frozen=True)
class Job:
    base: dict[str, str]  # file name => SHA-256
    data: str  # SHA-256 of a JSON Lines file with a "text" in each line
    examples: int  # its number of lines
    targets: list[str]  # the layers that get an adapter
    shards: int  # pieces of work in one round
    rounds: int
    rank: int = 8
    alpha: int = 16
    steps: int = 50  # local steps for one shard
    batch: int = 8
    length: int = 256  # tokens per example
    lr_e6: int = 200
    seed: int = 0
    clip_e3: int = 10_000  # the longest change one contribution may make, in thousandths
    account_cap_e6: int = 400_000  # the largest part of a round one account may have

    @staticmethod
    def read(value: dict) -> Job:
        known = {field.name for field in fields(Job)}
        if not isinstance(value, dict) or set(value) - known:
            raise JobError(f"the job has unknown fields: {sorted(set(value) - known)}")
        try:
            job = Job(**value)
        except TypeError as error:
            raise JobError(str(error)) from None
        for name, (low, high) in LIMITS.items():
            number = getattr(job, name)
            if type(number) is not int or not low <= number <= high:
                raise JobError(f"{name} must be a whole number from {low} to {high}")
        if not isinstance(job.base, dict) or not job.base:
            raise JobError("base must name the files of the model")
        for name, sha in job.base.items():
            if not MODEL_FILES.fullmatch(name) or not isinstance(sha, str) or not HEX.fullmatch(sha):
                raise JobError(f"base has a file that is not allowed: {name!r}")
        if not isinstance(job.data, str) or not HEX.fullmatch(job.data):
            raise JobError("data must be a SHA-256")
        targets = job.targets
        if not isinstance(targets, list) or not targets or len(targets) > 32:
            raise JobError("targets must be a list of layer names")
        if not all(isinstance(name, str) and re.fullmatch(r"[A-Za-z0-9_]{1,64}", name) for name in targets):
            raise JobError("a target may hold only letters, digits and _")
        if job.shards > job.examples:
            raise JobError("there are more shards than examples")
        return job

    def dump(self) -> dict:
        return asdict(self)

    def lines(self, round_: int, shard: int) -> list[int]:
        """Which lines of the data belong to a shard. Every round cuts the data anew, the same way for everybody."""
        order = list(range(self.examples))
        random.Random(f"{self.seed}/{round_}").shuffle(order)  # noqa: S311 (not a secret: anyone must get the same)
        return order[shard :: self.shards]

    def lr(self, round_: int) -> float:
        """Smaller steps towards the end, so that the last rounds settle."""
        return self.lr_e6 / 1e6 * (1 - 0.9 * (round_ - 1) / self.rounds)

    def shard_seed(self, round_: int, shard: int) -> str:
        return f"{self.seed}/{round_}/{shard}"
