"""Runs mesh-llm (https://github.com/Mesh-LLM/mesh-llm) for a hub: on a member's computer, which answers chats, and beside the
hub, which sends them.

The mesh is a star. A member's computer trusts the hub and nobody else; the hub's node trusts the computers a maintainer approved.
Nothing is published anywhere, and usage reports and update checks are off."""

from __future__ import annotations

import json
import os
import platform
import re
import shutil
import signal
import socket
import subprocess
import sys
import tarfile
import tempfile
import time
import urllib.request
from collections.abc import Callable
from pathlib import Path

from . import sandbox
from .home import Home
from .hub import Hub, HubError, Say
from .store import Blobs

VERSION = "0.81.0"
_FROM = f"https://github.com/Mesh-LLM/mesh-llm/releases/download/v{VERSION}/"
# The program for each kind of computer, by its SHA-256. A new version is a change of this file, which people can look at.
PROGRAMS = {
    ("linux", "x86_64"): (
        "mesh-llm-x86_64-unknown-linux-gnu.tar.gz",
        "f6fab93db43efab0c9cead1928cfd6c0c97af47b57764cfe0fa872112c525eb2",
    ),
    ("linux", "aarch64"): (
        "mesh-llm-aarch64-unknown-linux-gnu.tar.gz",
        "cb0704df30af669a86975ff94005cd6e5efc473e70e954d70fa7212e44a3a428",
    ),
    ("darwin", "arm64"): (
        "mesh-llm-aarch64-apple-darwin.tar.gz",
        "52656905e9b5d25b13d095fe2790780a84f6ca1cb789f135c940f83683508a4e",
    ),
}
LARGEST_PROGRAM = 500_000_000
# mesh-llm asks Hugging Face and GitHub for things it could use, whatever its settings say. Here its web requests go to an address
# where nobody listens, so they end on this computer. The relays and the other nodes are reached without a proxy.
_NOWHERE = "http://127.0.0.1:9"
_NO_WEB = {name: _NOWHERE for name in ("HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "http_proxy", "https_proxy", "all_proxy")} | {
    "NO_PROXY": "127.0.0.1,localhost",
    "no_proxy": "127.0.0.1,localhost",
    "HF_ENDPOINT": _NOWHERE,
    "HF_HUB_OFFLINE": "1",
}
CONFIG = """
[analytics]
enabled = false

[updates]
check = false

[[plugin]]
name = "blobstore"
enabled = false
"""


class MeshError(Exception):
    pass


class Moved(Exception):
    """The hub's node has another address now, while this one still tries the old."""


def _download(address: str, target: Path) -> None:
    with urllib.request.urlopen(address, timeout=60) as answer, target.open("wb") as file:  # noqa: S310 - a fixed https address
        while piece := answer.read(1 << 20):
            file.write(piece)
            if file.tell() > LARGEST_PROGRAM:
                raise MeshError("the program is larger than it should be")


def program(base: Path, say: Say, fetch: Callable[[str, Path], None] = _download) -> Path:
    """The folder with mesh-llm, fetched once and kept only when its hash is right."""
    if own := os.environ.get("POTLUCK_MESH_LLM"):
        return Path(own).resolve()  # one that was built here, for those who work on this
    kind = (sys.platform, platform.machine())
    if kind not in PROGRAMS:
        raise MeshError(f"answering chats does not work on this kind of computer yet ({' '.join(kind)})")
    name, sha = PROGRAMS[kind]
    target = base / "programs" / f"mesh-llm-{sha[:16]}"
    if not target.exists():
        target.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
        say(f"Getting mesh-llm {VERSION}, once")
        with tempfile.TemporaryDirectory(dir=target.parent) as folder:
            fetch(_FROM + name, Path(folder) / "archive")
            files = Blobs(Path(folder) / "files")
            if files.move(Path(folder) / "archive") != sha:
                raise MeshError("the program that arrived is not the one this version of Potluck was made for. It was not started")
            with tarfile.open(files.path(sha)) as archive:
                archive.extractall(Path(folder) / "out", filter="data")
            found = [path.parent for path in Path(folder, "out").rglob("mesh-llm") if path.is_file()]
            if len(found) != 1:
                raise MeshError("the program's archive looks different than expected")
            found[0].rename(target)
    return target


def _free_port() -> int:
    with socket.socket() as line:
        line.bind(("127.0.0.1", 0))
        return line.getsockname()[1]


class Node:
    """mesh-llm as a program of its own, locked in, with a folder that is its whole world."""

    def __init__(self, where: Path, folder: Path, say: Say, port: int = 0, locked: bool = True):
        self.where, self.say, self.locked = where, say, locked
        self.folder = folder.resolve()
        self.folder.mkdir(parents=True, exist_ok=True, mode=0o700)
        self.port = port
        self.process: subprocess.Popen | None = None
        settings = self.folder / ".mesh-llm"
        settings.mkdir(exist_ok=True, mode=0o700)
        (settings / "config.toml").write_text(CONFIG)
        self.key = settings / "owner-keystore.json"
        if not self.key.exists():
            self._once("auth", "init", "--no-passphrase")
        found = re.search(r"^Owner ID:\s+([0-9a-f]{64})$", self._once("auth", "status"), re.MULTILINE)
        if not found:
            raise MeshError("mesh-llm did not make a key")
        self.owner = found[1]

    def _command(self, arguments: list[str]) -> list[str]:
        command = [str(self.where / "mesh-llm"), *arguments]
        if not self.locked:
            return command
        return [sys.executable, "-I", "-m", "potluck.locked", str(self.folder), str(self.where), *command]

    def _surroundings(self) -> dict[str, str]:
        # Nothing from this program's environment goes along: no token and no other secret.
        temporary = self.folder / "tmp"
        temporary.mkdir(exist_ok=True)
        kept = {name: os.environ[name] for name in ("PATH", "LANG", "LD_LIBRARY_PATH", "CUDA_VISIBLE_DEVICES") if name in os.environ}
        return (
            kept
            | _NO_WEB
            | {
                "HOME": str(self.folder),
                "TMPDIR": str(temporary),
                "MESH_LLM_ANALYTICS": "0",
                "MESH_LLM_NO_UPDATE_CHECK": "1",
                "MESH_LLM_NATIVE_RUNTIME_BUNDLE_DIR": str(self.where / "native-runtimes"),
                "RUST_LOG": "error",
            }
        )

    def _once(self, *arguments: str) -> str:
        done = subprocess.run(  # noqa: S603
            self._command(list(arguments)),
            env=self._surroundings(),
            cwd=self.folder,
            capture_output=True,
            text=True,
            timeout=120,
            stdin=subprocess.DEVNULL,
        )
        if done.returncode != 0:
            raise MeshError(f"mesh-llm did not start: {((done.stderr or done.stdout).strip().splitlines() or ['no reason given'])[-1]}")
        return done.stdout + done.stderr

    def trust(self, owners: list[str]) -> None:
        """Whom this node lets in. It is read when the node starts, so a change needs a new start."""
        path = self.folder / ".mesh-llm" / "trusted-owners.json"
        path.write_text(
            json.dumps({"version": 1, "policy": "allowlist", "trusted_owners": [{"owner_id": owner} for owner in sorted(owners)]})
        )

    def start(self, arguments: list[str], patience: float = 300, moved: Callable[[], bool] = lambda: False) -> None:
        self.stop()
        self.api, self.console = self.port or _free_port(), _free_port()
        command = [*arguments, "--port", str(self.api), "--console", str(self.console), "--headless", "--no-enumerate-host"]
        command += ["--trust-policy", "allowlist", "--owner-key", str(self.key), "--owner-required"]
        with (self.folder / "output.txt").open("wb") as output:
            self.process = subprocess.Popen(  # noqa: S603
                self._command(command),
                env=self._surroundings(),
                cwd=self.folder,
                stdin=subprocess.DEVNULL,
                stdout=output,
                stderr=subprocess.STDOUT,
                start_new_session=True,  # Ctrl+C comes to this program, which then ends the other
            )
        end, look = time.monotonic() + patience, time.monotonic() + 5
        while not self.status():
            if time.monotonic() > look:
                look = time.monotonic() + 5
                if moved():
                    self.stop()
                    raise Moved
            if self.process.poll() is not None or time.monotonic() > end:
                reason = (self.folder / "output.txt").read_text(errors="replace").strip().splitlines()[-1:]
                self.stop()
                raise MeshError(f"mesh-llm ended: {reason[0] if reason else 'no reason given'}")
            time.sleep(0.25)

    def running(self) -> bool:
        return self.process is not None and self.process.poll() is None

    def status(self) -> dict | None:
        opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
        try:
            with opener.open(f"http://127.0.0.1:{self.console}/api/status", timeout=5) as answer:
                return json.load(answer)
        except (OSError, ValueError):
            return None

    def stop(self) -> None:
        if self.process is None:
            return
        for how, patience in ((signal.SIGTERM, 8), (signal.SIGKILL, 5)):
            try:
                os.killpg(self.process.pid, how)
                self.process.wait(patience)
            except ProcessLookupError:
                break
            except (subprocess.TimeoutExpired, PermissionError):
                continue
        self.process.poll()
        self.process = None


def _lock_or_not(sandboxed: bool, say: Say) -> bool:
    if sandboxed and (problem := sandbox.available()):
        raise sandbox.NoSandbox(problem)
    if sandboxed and (note := sandbox.limit()):
        say(note)
    if not sandboxed:
        say("Warning: mesh-llm is not locked in. It could reach your files if someone found a way to abuse it")
    return sandboxed


def _patiently(once: Callable[[], float], say: Say) -> None:
    """Calls it again and again, with the pause it asks for. A hub that is away for a while ends nothing."""
    away = False
    while True:
        try:
            pause = once()
            away = False
        except HubError as error:
            if error.status in (401, 403):
                raise
            say(f"{error}. Trying again")
            pause = 15
        except OSError as error:
            if not away:
                say(f"The hub cannot be reached ({type(error).__name__}). Trying again")
            away, pause = True, 5
        time.sleep(pause)


class Answerer:
    """A member's computer. It serves the model the hub names, and only to the hub."""

    LOADING = 600

    def __init__(self, hub: Hub, home: Home, blobs: Blobs, say: Say, memory: float = 0, sandboxed: bool = True, where: Path | None = None):
        self.hub, self.blobs, self.say, self.memory = hub, blobs, say, memory
        locked = _lock_or_not(sandboxed, say)
        self.node = Node(where or program(home.base, say), home.folder / "answer", say, locked=locked)
        self.serving: tuple[str, str] | None = None
        self.since = 0.0
        self.told = ""
        self.door = self.node.folder / "door"

    def _tell(self, line: str) -> None:
        if line != self.told:
            self.say(line)
            self.told = line

    def once(self) -> float:
        status = self.node.status() if self.node.running() else None
        due = self._ask((status or {}).get("token", ""))
        if not due["approved"]:
            self.node.stop()
            self.serving = None
            self._tell("Waiting for a maintainer to approve this computer")
            return 10
        model, center = due["model"], due["center"]
        if not model or not center:
            self._tell("Approved. Waiting for a model" if center else "Approved. Waiting for the hub to open the door")
            return 10
        self.door.write_text(center["door"] + "\n")  # the node reads it again every minute
        wanted = (model["file"], center["owner"])
        if wanted != self.serving or not self.node.running():
            try:
                self._serve(model, center)
            except Moved:
                return 0
            self.serving, self.since = wanted, time.monotonic()
            return 1  # tells the hub where this computer is
        if not status or not status["hosted_models"]:
            if time.monotonic() - self.since > self.LOADING:
                raise MeshError("the model could not be loaded on this computer")
            return 2
        self._tell(f"Answering chats with {model['name']}. Press Ctrl+C to stop at any time")
        return 10

    def _serve(self, model: dict, center: dict) -> None:
        self.node.stop()
        self._tell(f"Getting {model['name']} ready")
        self.hub.fetch(model["file"], self.blobs)
        if not self.blobs.sound(model["file"]):
            raise MeshError("the model's file on this computer is damaged. It was removed, so start again")
        for old in self.node.folder.glob("*.gguf"):
            old.unlink()
        file = self.node.folder / f"{model['file'][:16]}.gguf"
        _bring(self.blobs.path(model["file"]), file)
        self.node.trust([center["owner"]])
        limit = ["--max-vram", str(self.memory)] if self.memory else []
        self.node.start(["serve", "--gguf", str(file), "--join-file", str(self.door), *limit], moved=lambda: self._moved(center["door"]))

    def _moved(self, door: str) -> bool:
        """While mesh-llm starts it tries an address for almost two minutes, also when nobody is there any more."""
        try:
            center = self._ask("").get("center")
        except (HubError, OSError):
            return False
        return center is not None and center["door"] != door

    def _ask(self, door: str) -> dict:
        return self.hub.call("POST", "/agent/answering/state", {"owner": self.node.owner, "door": door})

    def forever(self) -> None:
        try:
            _patiently(self.once, self.say)
        finally:
            self.node.stop()


def _bring(source: Path, target: Path) -> None:
    """The locked-in program may write to its folder, so it gets a copy of its own. Where the disk can, that takes no room."""
    if sys.platform == "darwin":
        subprocess.run(["/bin/cp", "-c", str(source), str(target)], check=True)  # noqa: S603
    else:
        shutil.copyfile(source, target)


class Center:
    """The node beside the hub. It asks the hub who is approved, and tells it who is there."""

    CALM = 60  # so long a new computer waits for the end of answers under way

    def __init__(self, hub: Hub, home: Home, say: Say, port: int, sandboxed: bool = True, where: Path | None = None):
        self.hub, self.say = hub, say
        locked = _lock_or_not(sandboxed, say)
        self.node = Node(where or program(home.base, say), home.folder / "mesh", say, port=port, locked=locked)
        self.trusted: set[str] | None = None
        self.waiting_since = 0.0

    def once(self) -> float:
        status = self.node.status() if self.node.running() else None
        there = [
            {"owner": peer["owner"]["owner_id"], "node": peer["node_id"], "models": peer["hosted_models"]}
            for peer in (status or {}).get("peers", [])
            if peer["connected"] and peer["owner"].get("verified") and peer["owner"].get("owner_id") in (self.trusted or ())
        ]
        computers = self._tell((status or {}).get("token", ""), there, self.trusted or set())
        owners = {computer["owner"] for computer in computers}
        if self.trusted is None or not self.node.running() or self.trusted - owners:
            self._start(computers, owners, there)  # a computer was removed: at once
        elif owners - self.trusted:
            self.waiting_since = self.waiting_since or time.monotonic()
            if not (status or {}).get("inflight_requests") or time.monotonic() - self.waiting_since > self.CALM:
                self._start(computers, owners, there)
        return 2

    def _tell(self, door: str, there: list[dict], trusted: set[str]) -> list[dict]:
        """The hub passes the door on to those computers only that this node lets in now."""
        body = {"owner": self.node.owner, "door": door, "there": json.dumps(there), "lets_in": json.dumps(sorted(trusted))}
        return self.hub.call("POST", "/agent/mesh/state", body)["computers"]

    def _start(self, computers: list[dict], owners: set[str], there: list[dict]) -> None:
        if self.node.running():
            self._tell("", [], set())  # nobody should knock at a door that is about to go
        self.node.stop()
        self.node.trust(list(owners))
        # The node has a new address each time, so it calls the computers that were connected, and others come by themselves.
        # It must not call one that is off: mesh-llm would try for almost two minutes and do nothing else.
        connected = {peer["owner"] for peer in there}
        doors = [
            part for computer in computers if computer["door"] and computer["owner"] in connected for part in ("--join", computer["door"])
        ]
        try:
            self.node.start(["client", *doors], patience=25 if doors else 300)
        except MeshError:
            if not doors:
                raise
            self.node.start(["client"])
        self.trusted, self.waiting_since = owners, 0.0
        self.say(
            f"The mesh is open for {len(owners)} approved computer{'' if len(owners) == 1 else 's'}, at http://127.0.0.1:{self.node.api}/v1"
        )

    def forever(self) -> None:
        try:
            _patiently(self.once, self.say)
        finally:
            self.node.stop()
