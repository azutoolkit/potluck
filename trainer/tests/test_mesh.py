"""Members' computers that answer chats: the program they run, how it is locked in, and the model as one file."""

import io
import os
import socket
import subprocess
import sys
import tarfile
import textwrap
import time
from pathlib import Path

import numpy as np
import pytest
from gguf import GGUFReader
from test_worker import listening

from potluck import mesh, sandbox
from potluck.engine import unpack_base
from potluck.onefile import NotPossible, one_file, write
from potluck.record import RecordError, append, sha256
from potluck.tensors import read
from potluck.verify import verify

needs_sandbox = pytest.mark.skipif(sandbox.available() is not None, reason=str(sandbox.available()))


def archive(names) -> bytes:
    data = io.BytesIO()
    with tarfile.open(fileobj=data, mode="w:gz") as tar:
        for name in names:
            info = tarfile.TarInfo(name)
            info.size, info.mode = 4, 0o755
            tar.addfile(info, io.BytesIO(b"mesh"))
    return data.getvalue()


def offer(monkeypatch, data: bytes, sha: str | None = None) -> None:
    monkeypatch.delenv("POTLUCK_MESH_LLM", raising=False)
    kind = (sys.platform, mesh.platform.machine())
    monkeypatch.setattr(mesh, "PROGRAMS", {kind: ("program.tar.gz", sha or sha256(data))})


def test_only_the_known_program_is_installed(tmp_path, monkeypatch):
    good = archive(["mesh-bundle/mesh-llm", "mesh-bundle/native-runtimes/a/lib"])
    offer(monkeypatch, good)
    with pytest.raises(mesh.MeshError, match="not the one"):
        mesh.program(tmp_path, print, lambda _, target: target.write_bytes(good + b"x"))
    assert not [path for path in tmp_path.rglob("*") if path.is_file()]
    where = mesh.program(tmp_path, print, lambda _, target: target.write_bytes(good))
    assert (where / "mesh-llm").read_bytes() == b"mesh"
    # The second time nothing is fetched.
    assert mesh.program(tmp_path, print, lambda *_: pytest.fail("fetched again")) == where


def test_an_archive_cannot_write_elsewhere(tmp_path, monkeypatch):
    bad = archive(["mesh-bundle/mesh-llm", "../../outside"])
    offer(monkeypatch, bad)
    with pytest.raises(tarfile.FilterError):
        mesh.program(tmp_path / "home", print, lambda _, target: target.write_bytes(bad))
    assert not list(tmp_path.rglob("outside"))


def networked(folder, code: str) -> str:
    """Runs code as the program that answers chats runs."""
    script = (
        f"from pathlib import Path\nfrom potluck import sandbox\nsandbox.lock(Path({str(folder)!r}), network=True)\n"
        + textwrap.dedent(code)
    )
    done = subprocess.run([sys.executable, "-I", "-c", script], capture_output=True, text=True, timeout=60)  # noqa: S603
    return done.stdout.strip() or done.stderr.strip().splitlines()[-1]


@needs_sandbox
def test_the_program_has_the_network_and_no_files(tmp_path):
    inside, outside = tmp_path / "work", tmp_path / "private.txt"
    inside.mkdir()
    outside.write_text("secret")
    assert "PermissionError" in networked(inside, f"print(open({str(outside)!r}).read())")
    assert "PermissionError" in networked(inside, "import os; from pathlib import Path; print(os.listdir(Path.home()))")
    assert "PermissionError" in networked(inside, f"open({str(outside)!r}, 'w')")
    line = "import socket; a = socket.create_server(('127.0.0.1', 0)); b = socket.create_connection(a.getsockname()); print('talks')"
    assert networked(inside, line) == "talks"


@needs_sandbox
def test_the_program_cannot_use_the_sockets_of_other_programs(tmp_path):
    """Docker's socket, or the desktop's, would do for it what it may not do itself."""
    with listening(socket.AF_UNIX, socket.SOCK_STREAM) as address:
        code = f"import socket; socket.socket(socket.AF_UNIX).connect({address!r}); print('connected')"
        assert subprocess.run([sys.executable, "-c", code], capture_output=True, text=True).stdout.strip() == "connected"  # noqa: S603
        assert "PermissionError" in networked(tmp_path, code)


@needs_sandbox
def test_it_ends_with_whoever_started_it(tmp_path):
    (tmp_path / "work").mkdir()
    # A copy of Python's own `sleep`, started the way mesh-llm is.
    command = [sys.executable, "-I", "-m", "potluck.locked", str(tmp_path / "work"), sys.prefix, "/bin/sleep", "4747"]
    code = f"import subprocess, time; p = subprocess.Popen({command!r}); print(p.pid, flush=True); time.sleep(60)"
    parent = subprocess.Popen([sys.executable, "-c", code], stdout=subprocess.PIPE, text=True)  # noqa: S603
    parent.stdout.readline()

    def sleeping() -> bool:
        return subprocess.run(["pgrep", "-f", "^/bin/sleep 4747"], capture_output=True).returncode == 0  # noqa: S603, S607

    for _ in range(100):
        if sleeping():
            break
        time.sleep(0.1)
    assert sleeping()
    parent.kill()
    parent.wait()
    for _ in range(50):
        if not sleeping():
            break
        time.sleep(0.1)
    assert not sleeping()


def test_everybody_makes_the_same_file(world, honest, tmp_path):
    run = world.run(rounds=1)
    run.round(1, honest)
    run.finish()
    said = []
    verify("tiny", run.entries, world.blobs, say=said.append)
    assert any("file for chats" in line for line in said)

    # The file holds the trained weights: where nothing was made smaller, number for number.
    file = GGUFReader(world.blobs.path(run.entries[-1]["body"]["file"]))
    names = {tensor.name for tensor in file.tensors}
    assert {"token_embd.weight", "output.weight", "blk.1.attn_q.weight", "output_norm.weight"} <= names
    merged = run.engine.model.merge_and_unload().state_dict()
    found = next(tensor for tensor in file.tensors if tensor.name == "blk.0.ffn_down.weight")
    from gguf import quants

    near = quants.dequantize(found.data, found.tensor_type)
    assert np.abs(near - merged["model.layers.0.mlp.down_proj.weight"].cpu().numpy()).max() < 0.01

    # Another file in its place is found.
    changed, body = [], None
    for entry in run.entries:
        body = dict(entry["body"])
        if entry["kind"] == "run.finished":
            body["file"] = "0" * 64
        append(changed, "tiny", entry["kind"], entry["at"], body)
    with pytest.raises(RecordError, match="not the model that was trained"):
        verify("tiny", changed, world.blobs)


def test_other_kinds_of_models_are_said_to_be_other(world, tmp_path):
    job = world.job()
    base = unpack_base(job, world.blobs, tmp_path)
    config = base / "config.json"
    config.write_text(config.read_text().replace('"model_type": "llama"', '"model_type": "other"'))
    with pytest.raises(NotPossible, match="other"):
        write(job, base, {}, "x", tmp_path / "x.gguf")


class FakeNode:
    """Stands in for mesh-llm, and remembers what it was told."""

    owner = "a" * 64

    def __init__(self, folder: Path):
        self.folder, self.on, self.log, self.peers, self.api = folder, False, [], [], 1

    def running(self):
        return self.on

    def status(self):
        return {"token": "eyJhere", "hosted_models": self.ready, "peers": self.peers, "inflight_requests": self.under_way}

    under_way, ready = 0, ["m"]

    def trust(self, owners):
        self.log.append(("trust", sorted(owners)))

    def start(self, arguments, patience=0, moved=None):
        self.on = True
        self.called = arguments[1:]
        self.log.append(("start", arguments[0]))

    def stop(self):
        self.on = False


class FakeHub:
    def __init__(self, answers):
        self.answers, self.asked = answers, []

    def call(self, _, path, body):
        self.asked.append((path, body))
        return self.answers[path]

    def fetch(self, sha, blobs):
        pass


def test_a_computer_starts_nothing_before_it_is_approved(world, tmp_path):
    sha = one_file_of(world, tmp_path)
    one = mesh.Answerer.__new__(mesh.Answerer)
    hub = FakeHub({"/agent/answering/state": {"approved": False}})
    one.hub, one.blobs, one.say, one.memory = hub, world.blobs, lambda _: None, 0
    one.node, one.serving, one.told, one.door = FakeNode(tmp_path), None, "", tmp_path / "door"
    one.once()
    assert one.node.log == [] and hub.asked[0][1]["door"] == ""
    center = {"owner": "c" * 64, "door": "eyJhub"}
    hub.answers["/agent/answering/state"] = {"approved": True, "center": center, "model": {"name": "m", "file": sha}}
    one.once()
    assert one.node.log == [("trust", ["c" * 64]), ("start", "serve")]
    one.once()
    assert len(one.node.log) == 2
    # A model that does not load is said to be one, instead of "Answering".
    one.node.ready, one.since = [], one.since - one.LOADING - 1
    with pytest.raises(mesh.MeshError, match="could not be loaded"):
        one.once()
    # Removed on the hub: it stops.
    hub.answers["/agent/answering/state"] = {"approved": False}
    one.once()
    assert not one.node.on


def one_file_of(world, folder) -> str:
    job = world.job()
    run = world.run()
    return one_file(world.blobs, job, unpack_base(job, world.blobs, folder), read(world.blobs.get(run.adapter), run.engine.adapter()), "x")


def test_the_hubs_node_starts_anew_when_a_computer_is_removed(tmp_path):
    one = mesh.Center.__new__(mesh.Center)
    ana, ben = ({"owner": letter * 64, "door": "eyJ" + letter} for letter in "ab")
    hub = FakeHub({"/agent/mesh/state": {"computers": [ana, ben]}})
    one.hub, one.say, one.node, one.trusted, one.waiting_since = hub, lambda _: None, FakeNode(tmp_path), None, 0.0
    one.once()
    node = one.node
    assert node.log[0] == ("trust", ["a" * 64, "b" * 64])

    def peer(owner, verified=True, connected=True):
        return {"owner": {"owner_id": owner, "verified": verified}, "node_id": "d" * 64, "hosted_models": [], "connected": connected}

    node.peers = [peer("a" * 64), peer("b" * 64, verified=False), peer("e" * 64), peer("b" * 64, connected=False)]
    one.once()
    assert (
        '"' + "a" * 64 in hub.asked[-1][1]["there"]
        and "b" * 64 not in hub.asked[-1][1]["there"]
        and "e" * 64 not in hub.asked[-1][1]["there"]
    )
    # While answers are under way a new computer waits, and a removal does not.
    node.under_way = 1
    hub.answers["/agent/mesh/state"] = {"computers": [ana, ben, {"owner": "f" * 64, "door": ""}]}
    one.once()
    assert len(node.log) == 2
    hub.answers["/agent/mesh/state"] = {"computers": [ben]}
    one.once()
    assert node.log[2:] == [("trust", ["b" * 64]), ("start", "client")]
    # Before that it closed the door, and it calls only computers that were connected.
    assert hub.asked[-1][1]["door"] == "" and hub.asked[-1][1]["lets_in"] == "[]"
    assert node.called == []
    node.peers = [peer("b" * 64)]
    hub.answers["/agent/mesh/state"] = {"computers": [ben, {"owner": "f" * 64, "door": "eyJf"}]}
    node.under_way = 0
    one.once()
    assert node.called == ["--join", "eyJb"]


@pytest.mark.skipif(not os.environ.get("POTLUCK_TEST_PROGRAM"), reason="downloads mesh-llm: set POTLUCK_TEST_PROGRAM=1")
def test_the_real_program_runs_locked_in_and_answers_the_hub_only(world, tmp_path):
    """Two nodes on this computer: the pinned program itself, with the tiny model."""
    import json
    import urllib.request

    where = mesh.program(tmp_path / "home", print)
    file = world.blobs.path(one_file_of(world, tmp_path / "base"))
    hub, ana, eve = (mesh.Node(where, tmp_path / name, print) for name in ("hub", "ana", "eve"))
    try:
        hub.trust([ana.owner])
        ana.trust([hub.owner])
        hub.start(["client"])
        (ana.folder / "door").write_text(hub.status()["token"])
        (ana.folder / "m.gguf").write_bytes(file.read_bytes())
        ana.start(["serve", "--gguf", str(ana.folder / "m.gguf"), "--join-file", str(ana.folder / "door")])
        eve.trust([hub.owner])
        eve.start(["client", "--join", hub.status()["token"]])
        model, end, text = f"local-gguf/sha256-{file.name}", time.monotonic() + 90, None
        while text is None and time.monotonic() < end:
            time.sleep(1)
            there = [peer for peer in hub.status()["peers"] if model in peer["hosted_models"]]
            if not there:
                continue
            asked = {"model": model, "messages": [{"role": "user", "content": "what did ana bring to the park?"}], "max_tokens": 12}
            headers = {"Content-Type": "application/json", "x-mesh-target": there[0]["node_id"]}
            request = urllib.request.Request(f"http://127.0.0.1:{hub.api}/v1/chat/completions", json.dumps(asked).encode(), headers)  # noqa: S310
            try:
                with urllib.request.urlopen(request, timeout=60) as answer:  # noqa: S310
                    text = json.load(answer)["choices"][0]["message"]["content"]
            except OSError:
                pass
        assert text, (ana.folder / "output.txt").read_text()[-2000:]
        assert not eve.status()["peers"]
        assert len(hub.status()["peers"]) == 1
    finally:
        for node in (hub, ana, eve):
            node.stop()
