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
from .judge import Helpers, Submission, judge
from .onefile import NotPossible, one_file
from .record import sha256
from .sandbox import NoSandbox
from .store import Blobs
from .tensors import dump, read
from .verify import commitment
from .worker import Limits, Worker, on_battery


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


class OtherJudges(Helpers):
    """The judges of other maintainers, through the hub's list. If the list cannot be had, this computer does the work alone."""

    LOOK_EVERY = 3.0  # seconds

    def __init__(self, hub: Hub, blobs: Blobs, run: str, round_: int, limit: int, patience: float = 0):
        self.hub, self.blobs, self.run, self.round, self.limit = hub, blobs, run, round_, limit
        self.here: dict[str, tuple[str, str]] = {}
        self.asked, self.looked, self.patience = False, 0.0, patience

    def ask(self, submissions: list[Submission]) -> None:
        if submissions:
            self.asked = True
            self._call(",".join(submission.id for submission in submissions))
            till = time.monotonic() + self.patience
            while time.monotonic() < till and not self.done():
                time.sleep(0.5)

    def done(self) -> dict[str, tuple[str, str]]:
        if self.asked and time.monotonic() - self.looked > self.LOOK_EVERY:
            self._call("")
        return self.here

    def _call(self, ids: str) -> None:
        try:
            told = self.hub.call("POST", "/agent/judging/repeats", {"run": self.run, "round": self.round, "ids": ids})
            for item in told["repeats"]:
                if item["sha256"] and item["id"] not in self.here:
                    self.hub.fetch(item["sha256"], self.blobs, self.limit)
                    self.here[item["id"]] = (item["sha256"], item["by"])
        except (HubError, OSError):
            pass
        self.looked = time.monotonic()


class Validator:
    def __init__(
        self,
        hub: Hub,
        home: Home,
        blobs: Blobs,
        audits: float,
        say: Say,
        only_mine: bool = False,
        limits: Limits | None = None,
        patience: float = 0,
    ):
        self.hub, self.home, self.blobs, self.audits, self.say = hub, home, blobs, audits, say
        self.patience = patience
        self.engines: dict[str, Engine] = {}
        self.lied: dict[str, set[str]] = {}  # for each run, whose repeats turned out to be made up
        self.helper: Worker | None = None
        if not only_mine:
            try:
                self.helper = Worker(hub, None, blobs, limits or Limits(), say)
            except NoSandbox as problem:
                say(f"This computer judges its own runs only, and does not repeat work for other maintainers: {problem}")
        self.not_here: set[str] = set()
        self.place = tempfile.TemporaryDirectory(prefix="potluck-judge-")
        self.chance = random.SystemRandom()

    def once(self) -> bool:
        self.not_here = {run for run in self.not_here if not self.home.secret(run)}
        due = self.hub.call("POST", "/agent/judging/next", {"skip": ",".join(sorted(self.not_here))})
        if not due["waiting"]:
            return self._help()
        run = due["run"]
        secret = self.home.secret(run)
        if not secret:
            # Proposed from another computer of the same person. It must not hold up the others.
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

    def _help(self) -> bool:
        """Does work of another maintainer's run again, for their judge. That needs no hidden test."""
        if not self.helper or on_battery():
            return False
        work = self.hub.call("POST", "/agent/judging/take_repeat", {})
        if not work["work"]:
            return False
        self.say(f"{work['run']}: round {work['round']}, doing piece {work['shard'] + 1} again for its judge")
        try:
            with self.helper.trained(work["run"], work["round"], work["shard"], work["start"]) as (_, result):
                sha = sha256(result.read_bytes())
                self.hub.upload(sha, result)
            self.hub.call("POST", "/agent/judging/repeated", {"id": work["id"], "sha256": sha})
        except HubError as error:
            if error.status != 409:
                raise
            self.say("Its judge was faster, so this was not needed")
        except RuntimeError as problem:
            self.helper = None
            self.say(f"{problem}. This computer repeats no work for others until it is started again")
        return True

    def _judge(self, due: dict, hidden: list[str]) -> None:
        run, round_, start = due["run"], due["round"], due["start"]
        engine = self._engine(run, Job.read(due["job"]))
        self.hub.fetch(start, self.blobs)
        limit = self.blobs.path(start).stat().st_size + 1_000_000
        works = [Submission(**work) for work in due["contributions"]]
        for work in works:
            self.hub.fetch(work.sha256, self.blobs, limit)
        others = OtherJudges(self.hub, self.blobs, run, round_, limit, self.patience)
        lied = self.lied.setdefault(run, set())
        drawn = lambda _: self.chance.random() < self.audits  # noqa: E731
        result = judge(engine, run, round_, start, works, self.blobs.get, hidden, drawn, others, lied=lied, say=self.say)
        adapter = self.blobs.put(dump(result.adapter)) if result.kept else start
        self.hub.upload(adapter, self.blobs.path(adapter))
        body = {"run": run, "round": round_, "verdicts": json.dumps([vars(verdict) for verdict in result.verdicts])}
        body |= {"adapter": adapter, "before_e6": result.before_e6, "after_e6": result.after_e6, "kept": result.kept}
        self.hub.call("POST", "/agent/judging/close", body)
        good = sum(verdict.accepted for verdict in result.verdicts)
        helped = sum(verdict.repeat is not None for verdict in result.verdicts)
        self.say(
            f"{run}: round {round_}, {good} of {len(works)} accepted, loss {result.before_e6 / 1e6:.3f} to {result.after_e6 / 1e6:.3f}"
            + (f", {helped} checked by other judges" if helped else "")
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
