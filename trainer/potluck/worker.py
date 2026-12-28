"""Shares this computer: takes a piece of work, trains in a locked-in process, signs the result and hands it in."""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
from contextlib import contextmanager
from dataclasses import dataclass
from pathlib import Path

from . import sandbox
from .hub import Hub, HubError, Say
from .job import Job
from .record import public_key, sha256, sign, statement
from .store import Blobs


@dataclass
class Limits:
    threads: int = 0  # 0: as many as torch likes
    gpu_share: float = 0.8
    battery: bool = False  # also work without mains power
    sandbox: bool = True
    less_memory: bool = False  # True: always. False: when the usual way might not fit


class OutOfMemory(RuntimeError):
    pass


def on_battery() -> bool:
    """True when the computer runs on its battery. Linux says so; elsewhere nobody knows."""
    for supply in Path("/sys/class/power_supply").glob("*"):
        try:
            if (supply / "type").read_text().strip() == "Mains":
                return (supply / "online").read_text().strip() == "0"
        except OSError:
            continue
    return False


class Worker:
    def __init__(self, hub: Hub, key, blobs: Blobs, limits: Limits, say: Say):
        self.hub, self.key, self.blobs, self.limits, self.say = hub, key, blobs, limits, say
        if limits.sandbox and (problem := sandbox.available()):
            raise sandbox.NoSandbox(problem)
        if limits.sandbox and (note := sandbox.limit()):
            say(note)

    def once(self, wanted: str | None = None) -> bool:
        """Does one piece of work. False when there is none now."""
        if on_battery() and not self.limits.battery:
            self.say("On battery: waiting for power")
            return False
        runs = [run for run in self.hub.call("GET", "/agent/list_training_runs")["runs"] if run["open"]]
        for run in runs:
            if wanted and run["run"] != wanted:
                continue
            lease = self.hub.call("POST", "/agent/lease_shard", {"run": run["run"], "public_key": public_key(self.key)})
            if lease["work"]:
                self.say(f"{run['title']}: round {lease['round']}, piece {lease['shard'] + 1}")
                self.work(lease)
                return True
        return False

    def work(self, lease: dict) -> None:
        run, round_, shard, start = lease["run"], lease["round"], lease["shard"], lease["start"]
        with self.trained(run, round_, shard, start) as (job, result):
            sha, examples = sha256(result.read_bytes()), len(job.lines(round_, shard))
            self.hub.upload(sha, result, run)
        signature = sign(self.key, statement(run, round_, shard, start, sha, examples))
        body = {"run": run, "round": round_, "shard": shard, "sha256": sha, "examples": examples, "signature": signature}
        self.say(f"Handed in as {self.hub.call('POST', '/agent/submit_contribution', body)['id']}")

    @contextmanager
    def trained(self, run: str, round_: int, shard: int, start: str):
        """Trains one piece in the locked-in process, and gives the job and the file with the result."""
        proposal = self.hub.record(run)[0]["body"]
        job = Job.read(proposal["job"])
        needed = [*job.base.values(), job.data, start]
        for sha in needed:
            self.hub.fetch(sha, self.blobs)
        with tempfile.TemporaryDirectory(prefix="potluck-") as name:
            folder = Path(name).resolve()
            (folder / "blobs").mkdir()
            (folder / "models").mkdir()
            for sha in needed:
                shutil.copyfile(self.blobs.path(sha), folder / "blobs" / sha)
            task = {"job": job.dump(), "round": round_, "shard": shard, "start": start, "threads": self.limits.threads}
            task |= {"gpu_share": self.limits.gpu_share, "sandbox": self.limits.sandbox}
            try:
                self._train(folder, job.steps, task | {"less_memory": self.limits.less_memory or None})
            except OutOfMemory:
                if self.limits.less_memory:
                    raise
                self.say("There was not enough memory. Trying again with less, now and from here on")
                self.limits.less_memory = True
                self._train(folder, job.steps, task | {"less_memory": True})
            yield job, folder / "out.safetensors"

    def _train(self, folder: Path, steps: int, task: dict) -> None:
        (folder / "task.json").write_text(json.dumps(task))
        # Nothing of this program's surroundings goes along: no token, no other secret from the environment.
        kept = {name: os.environ[name] for name in ("PATH", "LANG", "LD_LIBRARY_PATH", "CUDA_VISIBLE_DEVICES") if name in os.environ}
        command = [sys.executable, "-I", "-m", "potluck.child", str(folder), str(os.getpid())]
        with (folder / "errors.txt").open("wb") as errors:
            process = subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=errors, env=kept, cwd=folder)  # noqa: S603
            try:
                for line in process.stdout:
                    told = json.loads(line)
                    if "note" in told:
                        self.say(f"  {told['note']}")
                    elif told["step"] % max(1, steps // 4) == 0:
                        self.say(f"  step {told['step']} of {steps}, loss {told['loss']}")
                code = process.wait()
            finally:
                process.kill()
                process.wait()
        if code != 0:
            said = (folder / "errors.txt").read_text(errors="replace").strip()
            last = said.splitlines()[-1:]
            # -9: Linux ends the program that takes the most when the computer has nothing left.
            full = code == -9 or any(words in said for words in ("out of memory", "can't allocate memory", "MemoryError"))
            raise (OutOfMemory if full else RuntimeError)(f"the training stopped: {last[0] if last else code}")

    def forever(self, wanted: str | None = None, rest: float = 15.0) -> None:
        quiet, pause = False, rest
        while True:
            try:
                if self.once(wanted):
                    quiet, pause = False, rest
                    continue
                if not quiet:
                    self.say("Nothing to do now. Waiting for the next round")
                quiet, pause = True, rest
            except HubError as error:
                if error.status in (401, 403):
                    raise
                self.say(f"{error}. Trying again")
                pause = min(pause * 2, 300)
            except OSError as error:
                self.say(f"The hub cannot be reached ({type(error).__name__}). Trying again")
                pause = min(pause * 2, 300)
            time.sleep(pause)
