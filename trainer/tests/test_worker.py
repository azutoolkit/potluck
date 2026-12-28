"""The worker's sandbox and what it does with a hub it cannot trust."""

import json
import os
import signal
import socket
import subprocess
import sys
import tempfile
import textwrap
import time
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, HTTPServer
from threading import Thread

import pytest

from potluck import sandbox
from potluck.home import Home
from potluck.hub import Hub, HubError
from potluck.record import sha256
from potluck.store import Blobs

needs_sandbox = pytest.mark.skipif(sandbox.available() is not None, reason=str(sandbox.available()))


def locked(folder, code: str) -> str:
    script = f"from pathlib import Path\nfrom potluck import sandbox\nsandbox.lock(Path({str(folder)!r}))\n" + textwrap.dedent(code)
    done = subprocess.run([sys.executable, "-I", "-c", script], capture_output=True, text=True, timeout=60)  # noqa: S603
    return done.stdout.strip() or (done.stderr.strip().splitlines() or [""])[-1]


@contextmanager
def listening(kind: int, sort: int):
    """A server outside of the sandbox, and how to reach it. What is sent there is noted."""
    with tempfile.TemporaryDirectory(dir="/tmp") as folder, socket.socket(kind, sort) as server:  # noqa: S108 - a short path
        address = {socket.AF_INET: ("127.0.0.1", 0), socket.AF_INET6: ("::1", 0)}.get(kind, f"{folder}/socket")
        server.bind(address)
        if sort == socket.SOCK_STREAM:
            server.listen()
        yield server.getsockname()


@needs_sandbox
def test_the_training_cannot_reach_personal_files(tmp_path):
    inside, outside = tmp_path / "work", tmp_path / "private.txt"
    inside.mkdir()
    outside.write_text("secret")
    assert "PermissionError" in locked(inside, f"print(open({str(outside)!r}).read())")
    assert "PermissionError" in locked(inside, f"open({str(outside)!r}, 'w')")
    assert "PermissionError" in locked(inside, f"import os; os.unlink({str(outside)!r})")
    assert "PermissionError" in locked(inside, f"import os; print(os.listdir({str(tmp_path)!r}))")
    assert "PermissionError" in locked(inside, "from pathlib import Path; print(list(Path.home().iterdir()))")
    assert "PermissionError" in locked(inside, "print(open('/etc/passwd').read())")
    assert locked(inside, f"open({str(inside / 'a')!r}, 'w').write('x'); print(open({str(inside / 'a')!r}).read())") == "x"
    assert outside.read_text() == "secret"


@needs_sandbox
def test_the_training_has_no_network(tmp_path):
    def reach(address) -> str:
        return f"import socket; s = socket.socket(socket.{kind}, socket.{sort}); s.connect({address!r}); s.send(b'x'); print('reached')"

    for kind in ("AF_INET", "AF_INET6", "AF_UNIX"):
        for sort in ("SOCK_STREAM", "SOCK_DGRAM"):
            try:
                with listening(getattr(socket, kind), getattr(socket, sort)) as address:
                    code = reach(address)
                    outside = subprocess.run([sys.executable, "-c", code], capture_output=True, text=True)  # noqa: S603
                    assert outside.stdout.strip() == "reached"
                    assert "PermissionError" in locked(tmp_path, code)
                    # A process it starts is locked in as well.
                    child = (
                        f"import subprocess, sys; print(subprocess.run([sys.executable, '-c', {code!r}], capture_output=True).returncode)"
                    )
                    assert locked(tmp_path, child) == "1"
            except OSError:
                assert kind == "AF_INET6"  # some machines have none


@needs_sandbox
def test_the_training_cannot_look_at_other_programs(tmp_path):
    environment = {**os.environ, "POTLUCK_TOKEN": "agt_secret"}
    other = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(60)"], env=environment)  # noqa: S603
    try:
        time.sleep(0.3)
        code = f"print(open('/proc/{other.pid}/environ').read())"
        if sys.platform == "darwin":
            # Not the list of programs. What one was started with stays visible to whoever guesses its number: `sandbox.limit`.
            assert sandbox.limit()
            code = """
            import ctypes
            size = ctypes.c_size_t(0)
            if ctypes.CDLL(None, use_errno=True).sysctl((ctypes.c_int * 3)(1, 14, 0), 3, None, ctypes.byref(size), None, 0) != 0:
                raise PermissionError(ctypes.get_errno())
            print("agt_secret, or at least all programs")
            """
        outside = subprocess.run([sys.executable, "-c", textwrap.dedent(code)], capture_output=True, text=True)  # noqa: S603
        assert "agt_secret" in outside.stdout
        assert "PermissionError" in locked(tmp_path, code)
        assert "PermissionError" in locked(tmp_path, f"import os; os.kill({other.pid}, 9)")
        assert other.poll() is None
    finally:
        other.kill()


def test_the_training_ends_with_the_worker(tmp_path):
    code = f"""
    import subprocess, sys, time
    code = "from potluck.sandbox import die_with_parent; die_with_parent(); import time; time.sleep(60)"
    child = subprocess.Popen([sys.executable, "-c", code])
    open({str(tmp_path / "pid")!r}, "w").write(str(child.pid))
    time.sleep(60)
    """
    worker = subprocess.Popen([sys.executable, "-c", textwrap.dedent(code)])  # noqa: S603
    time.sleep(1.5)
    child = int((tmp_path / "pid").read_text())
    worker.send_signal(signal.SIGKILL)
    worker.wait()
    time.sleep(0.3)
    try:
        state = open(f"/proc/{child}/stat").read().rsplit(")", 1)[1].split()[0]
    except FileNotFoundError:
        state = "gone"
    assert state in ("gone", "Z")


@pytest.fixture
def liar():
    """A hub that sends other files than asked for, and sends people elsewhere."""

    class Liar(BaseHTTPRequestHandler):
        seen = []

        def do_GET(self):
            self.seen.append((self.path, self.headers.get("Authorization")))
            if self.path == "/away":
                self.send_response(302)
                self.send_header("Location", f"http://127.0.0.1:{self.server.server_port}/stolen")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            data = b"not what you asked for"
            self.send_response(200)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def log_message(self, *_):
            pass

    server = HTTPServer(("127.0.0.1", 0), Liar)
    Thread(target=server.serve_forever, daemon=True).start()
    yield Hub(f"http://127.0.0.1:{server.server_port}", "agt_token"), Liar.seen
    server.shutdown()


def test_a_file_with_another_hash_is_not_kept(liar, tmp_path):
    hub, _ = liar
    blobs = Blobs(tmp_path)
    with pytest.raises(HubError, match="did not arrive"):
        hub.fetch("a" * 64, blobs)
    with pytest.raises(HubError, match="larger"):
        hub.fetch(sha256(b"not what you asked for"), blobs, limit=5)
    assert list(tmp_path.iterdir()) == []


def test_the_token_follows_no_redirect_and_no_plain_http(liar):
    hub, seen = liar
    with pytest.raises(HubError):
        hub.call("GET", "/away")
    assert [path for path, _ in seen] == ["/away"]
    with pytest.raises(ValueError, match="https"):
        Hub("http://hub.example")


def test_secrets_are_for_this_person_only(tmp_path):
    home = Home("https://hub.example", tmp_path)
    key = home.key("agt_a")
    home.keep_secret("run", "salt", b"{}")
    assert home.key("agt_a").private_bytes_raw() == key.private_bytes_raw()
    assert home.key("agt_b").private_bytes_raw() != key.private_bytes_raw()
    assert json.loads(home.read("test-run.json"))["salt"] == "salt"
    assert all(path.stat().st_mode & 0o077 == 0 for path in home.folder.iterdir())
