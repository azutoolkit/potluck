"""A maintainer's computer: proposes runs, judges and merges rounds, and keeps the hidden test until the end."""

from __future__ import annotations

import json
import random
import secrets
import tempfile
import time
from pathlib import Path

from .engine import Engine, read_texts, unpack_base
from .home import Home
from .hub import Hub, HubError, Say
from .job import Job
from .judge import Submission, judge
from .onefile import NotPossible, one_file
from .record import sha256
from .store import Blobs
from .tensors import dump, read
from .verify import commitment


def propose(hub: Hub, home: Home, blobs: Blobs, folder: Path, say: Say) -> str:
    """*folder* holds run.json, data.jsonl, test.jsonl and base/ with the model's files."""
    run = json.loads((folder / "run.json").read_text())
    data, test = (folder / "data.jsonl").read_bytes(), (folder / "test.jsonl").read_bytes()
    texts = read_texts(data)
    if set(texts) & set(read_texts(test)):
        raise ValueError("the hidden test and the data have texts in common")
    base = {path.name: blobs.put(path.read_bytes()) for path in sorted((folder / "base").iterdir())}
    job = Job.read({**run["job"], "base": base, "data": blobs.put(data), "examples": len(texts)})
    with tempfile.TemporaryDirectory() as place:
        adapter = blobs.put(dump(Engine(job, unpack_base(job, blobs, Path(place)), texts).adapter()))
    salt = secrets.token_hex(16)
    home.keep_secret(run["slug"], salt, test)
    for sha in [*job.base.values(), job.data, adapter]:
        hub.upload(sha, blobs.path(sha))
    body = {
        name: run[name] for name in ("slug", "title", "goal", "model_name", "model_licence", "data_name", "data_licence", "round_minutes")
    }
    body |= {"job": json.dumps(job.dump()), "adapter": adapter, "test_commitment": commitment(salt, sha256(test))}
    hub.call("POST", "/agent/judging/runs", body)
    say(f"Proposed {run['slug']}. It begins when another maintainer approves it")
    say("Its hidden test is only on this computer, so `potluck judge` or `potluck maintain` has to run here")
    return run["slug"]


class Validator:
    def __init__(self, hub: Hub, home: Home, blobs: Blobs, audits: float, say: Say):
        self.hub, self.home, self.blobs, self.audits, self.say = hub, home, blobs, audits, say
        self.engines: dict[str, Engine] = {}
        self.not_here: set[str] = set()
        self.place = tempfile.TemporaryDirectory(prefix="potluck-judge-")
        self.chance = random.SystemRandom()

    def once(self) -> bool:
        self.not_here = {run for run in self.not_here if not self.home.secret(run)}
        due = self.hub.call("POST", "/agent/judging/next", {"skip": ",".join(sorted(self.not_here))})
        if not due["waiting"]:
            return False
        run = due["run"]
        secret = self.home.secret(run)
        if not secret:
            # Another maintainer's run, for the judge on their computer. It must not hold up the others.
            if run in self.not_here:
                return False
            self.not_here.add(run)
            self.say(f"{run}: skipped, because its hidden test is only on the computer it was proposed from. Start `potluck judge` there")
            return True
        if due["state"] == "finishing":
            test = self.blobs.put(secret["test"].encode())
            self.hub.upload(test, self.blobs.path(test))
            file = self._file(run, Job.read(due["job"]), due["start"])
            self.hub.call("POST", "/agent/judging/finish", {"run": run, "test": test, "salt": secret["salt"], "file": file})
            self.engines.pop(run, None)
            self.say(f"{run}: finished, the hidden test is public now")
            return True
        self._judge(due, read_texts(secret["test"].encode()))
        return True

    def _judge(self, due: dict, hidden: list[str]) -> None:
        run, round_, start = due["run"], due["round"], due["start"]
        engine = self._engine(run, Job.read(due["job"]))
        self.hub.fetch(start, self.blobs)
        limit = self.blobs.path(start).stat().st_size + 1_000_000
        works = [Submission(**work) for work in due["contributions"]]
        for work in works:
            self.hub.fetch(work.sha256, self.blobs, limit)
        result = judge(engine, run, round_, start, works, self.blobs.get, hidden, lambda _: self.chance.random() < self.audits)
        adapter = self.blobs.put(dump(result.adapter)) if result.kept else start
        self.hub.upload(adapter, self.blobs.path(adapter))
        body = {"run": run, "round": round_, "verdicts": json.dumps([vars(verdict) for verdict in result.verdicts])}
        body |= {"adapter": adapter, "before_e6": result.before_e6, "after_e6": result.after_e6, "kept": result.kept}
        self.hub.call("POST", "/agent/judging/close", body)
        good = sum(verdict.accepted for verdict in result.verdicts)
        self.say(
            f"{run}: round {round_}, {good} of {len(works)} accepted, loss {result.before_e6 / 1e6:.3f} to {result.after_e6 / 1e6:.3f}"
        )

    def _file(self, run: str, job: Job, adapter: str) -> str:
        """The model as one file, for the computers that answer chats. Empty when this kind of model has none."""
        engine = self._engine(run, job)
        self.hub.fetch(adapter, self.blobs)
        try:
            sha = one_file(
                self.blobs, job, unpack_base(job, self.blobs, Path(self.place.name)), read(self.blobs.get(adapter), engine.adapter()), run
            )
        except NotPossible as problem:
            self.say(f"{run}: members' computers cannot answer with this model: {problem}")
            return ""
        self.hub.upload(sha, self.blobs.path(sha))
        return sha

    def _engine(self, run: str, job: Job) -> Engine:
        if run not in self.engines:
            for sha in [*job.base.values(), job.data]:
                self.hub.fetch(sha, self.blobs)
            base = unpack_base(job, self.blobs, Path(self.place.name))
            self.engines[run] = Engine(job, base, read_texts(self.blobs.get(job.data)))
        return self.engines[run]

    def forever(self, rest: float = 5.0) -> None:
        while True:
            try:
                if self.once():
                    continue
            except HubError as error:
                if error.status in (401, 403):
                    raise
                self.say(f"{error}. Trying again")
            except OSError as error:
                self.say(f"The hub cannot be reached ({type(error).__name__}). Trying again")
            time.sleep(rest)
