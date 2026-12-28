"""A whole training run on one computer: the hub, the contributors and the validator in one process. It is what the
tests attack, and `potluck simulate`."""

from __future__ import annotations

import secrets
from collections.abc import Callable
from datetime import UTC, datetime
from pathlib import Path

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

from .engine import Engine, read_texts, unpack_base
from .job import Job
from .judge import Result, Submission, judge
from .onefile import one_file
from .record import append, public_key, sha256, sign
from .store import Blobs
from .tensors import dump, read
from .verify import commitment


class Contributor:
    """An honest one. Tests replace `work` to cheat."""

    def __init__(self, account: str):
        self.account = account
        self.key = Ed25519PrivateKey.generate()

    def work(self, engine: Engine, start, round_: int, shard: int):
        return engine.train(start, round_, shard)


class LocalRun:
    def __init__(self, chain: str, job: Job, blobs: Blobs, folder: Path, hidden: bytes, title: str = "Local run"):
        self.chain, self.job, self.blobs = chain, job, blobs
        self.entries: list[dict] = []
        self.hidden_file = hidden
        self.folder = folder
        self.salt = secrets.token_hex(16)
        self.engine = Engine(job, unpack_base(job, blobs, folder), read_texts(blobs.get(job.data)))
        self.adapter = blobs.put(dump(self.engine.adapter()))
        self.write(
            "run.proposed",
            title=title,
            goal="Show that training together works",
            proposer="c_local_proposer",
            licences={"model": "MIT", "data": "MIT"},
            job=job.dump(),
            adapter=self.adapter,
            test_commitment=commitment(self.salt, sha256(hidden)),
        )
        self.write("run.approved", by="c_local_approver")

    def write(self, kind: str, **body) -> dict:
        at = datetime.now(UTC).strftime("%Y-%m-%dT%H:%M:%SZ")
        return append(self.entries, self.chain, kind, at, body)

    def round(
        self, number: int, contributors: list[Contributor], audit: Callable = lambda submission: False, helpers=None, **more
    ) -> Result:
        self.write("round.opened", round=number, start=self.adapter)
        start = read(self.blobs.get(self.adapter), self.engine.adapter())
        submissions = []
        for shard in range(self.job.shards):
            who = contributors[shard % len(contributors)]
            sha = self.blobs.put(dump(who.work(self.engine, start, number, shard)))
            examples = len(self.job.lines(number, shard))
            item = Submission(f"r{number}s{shard}", who.account, shard, sha, examples, public_key(who.key), "", shard)
            item.signature = sign(who.key, item.statement(self.chain, number, self.adapter))
            self.write(
                "contribution.submitted",
                id=item.id,
                round=number,
                contributor=item.account,
                key=item.key,
                signature=item.signature,
                shard=shard,
                sha256=sha,
                examples=examples,
            )
            submissions.append(item)
        hidden = read_texts(self.hidden_file)
        result = judge(self.engine, self.chain, number, self.adapter, submissions, self.blobs.get, hidden, audit, helpers, **more)
        for verdict in result.verdicts:
            body = {name: value for name, value in vars(verdict).items() if name != "repeat"}
            if verdict.repeat:
                body["repeat"] = {"sha256": verdict.repeat, "by": helpers.done()[verdict.id][1]}
            self.write("contribution.judged", **body)
        self.adapter = self.blobs.put(dump(result.adapter)) if result.kept else self.adapter
        self.write(
            "round.closed",
            round=number,
            adapter=self.adapter,
            before_e6=result.before_e6,
            after_e6=result.after_e6,
            kept=result.kept,
        )
        return result

    def finish(self) -> None:
        base = unpack_base(self.job, self.blobs, self.folder)
        file = one_file(self.blobs, self.job, base, read(self.blobs.get(self.adapter), self.engine.adapter()), self.chain)
        self.write("run.finished", adapter=self.adapter, file=file, test=self.blobs.put(self.hidden_file), salt=self.salt)
