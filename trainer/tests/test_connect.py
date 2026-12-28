"""Connecting a computer in the browser, and the hub it remembers."""

import json

import pytest

from potluck import cli
from potluck.connect import connect
from potluck.home import Home, last_hub, remember_hub
from potluck.hub import HubError
from potluck.record import sha256


class Asked:
    """A hub where somebody decides after some questions."""

    address = "https://hub.example"

    def __init__(self, *states):
        self.states, self.sent = list(states), []

    def call(self, method, path, body=None):
        self.sent.append((path, body))
        if path == "/connect/ask":
            return {"code": "BCDF-GHJK", "seconds": 5}
        state = self.states.pop(0)
        if isinstance(state, Exception):
            raise state
        return {"state": state}


def test_the_token_stays_here_until_it_is_used(tmp_path):
    hub, home, said = Asked("waiting", HubError(502, "away"), "connected"), Home(Asked.address, tmp_path), []
    connect(hub, home, ["judge", "mesh"], said.append, browser=False, every=0)
    tokens = [home.read(f"token-{kind}").decode() for kind in ("judge", "mesh")]
    parts = json.loads(hub.sent[0][1]["parts"])
    assert [part["digest"] for part in parts] == [sha256(token.encode()) for token in tokens]
    assert not any(token in json.dumps(hub.sent) or token in " ".join(said) for token in tokens)
    assert "https://hub.example/connect/BCDF-GHJK" in said[0]
    assert (home.folder / "token-judge").stat().st_mode & 0o077 == 0


def test_a_refusal_leaves_nothing_behind(tmp_path):
    home = Home(Asked.address, tmp_path)
    with pytest.raises(ValueError, match="not allowed"):
        connect(Asked("waiting", "refused"), home, ["train"], str, browser=False, every=0)
    assert home.read("token-train") is None


def test_the_hub_is_named_once(tmp_path, monkeypatch, capsys):
    monkeypatch.setenv("POTLUCK_HOME", str(tmp_path))
    assert cli.main(["serve"]) == 1
    assert "Name its address once" in capsys.readouterr().err
    remember_hub("https://hub.example")
    assert last_hub() == "https://hub.example"


@pytest.mark.parametrize(
    ("words", "kinds"), [(["join"], ["train"]), (["answer"], ["answer"]), (["propose", "x"], ["judge"]), (["maintain"], ["judge", "mesh"])]
)
def test_each_command_asks_for_a_kind_the_hub_knows(tmp_path, monkeypatch, words, kinds):
    asked = []

    def stop(hub, home, wanted, say):
        asked.extend(wanted)
        raise ValueError("far enough")

    monkeypatch.setenv("POTLUCK_HOME", str(tmp_path))
    monkeypatch.delenv("POTLUCK_TOKEN", raising=False)
    monkeypatch.setattr("potluck.connect.connect", stop)
    monkeypatch.setattr("potluck.sandbox.available", lambda: None)
    remember_hub("https://hub.example")
    assert cli.main(words) == 1
    assert asked == kinds


@pytest.fixture
def parts(tmp_path, monkeypatch):
    """`potluck maintain` with small programs in place of its three parts. Each writes its name, and how it ended."""
    monkeypatch.setenv("POTLUCK_HOME", str(tmp_path))
    monkeypatch.delenv("POTLUCK_TOKEN", raising=False)
    home = Home("https://hub.example")
    for kind in ("judge", "mesh"):
        home.write(f"token-{kind}", b"agt_test")
    fake = tmp_path / "potluck"
    fake.mkdir()
    (fake / "__init__.py").touch()
    (fake / "cli.py").write_text(
        "import os, sys, time\n"
        "from pathlib import Path\n"
        "me = Path(os.environ['PARTS'], sys.argv[1])\n"
        "try:\n"
        "    me.write_text(' '.join(sys.argv[1:]))\n"
        "    while sys.argv[1] != os.environ.get('ENDS'): time.sleep(0.05)\n"
        "except KeyboardInterrupt:\n"
        "    me.write_text('stopped')\n"
    )
    started = tmp_path / "started"
    started.mkdir()
    monkeypatch.setenv("PARTS", str(started))
    monkeypatch.setenv("PYTHONPATH", str(tmp_path))
    monkeypatch.chdir(tmp_path)
    return lambda: {file.name: file.read_text() for file in started.iterdir()}


def test_maintain_starts_three_parts_and_ctrl_c_ends_them_all(parts, monkeypatch):
    import time

    real, tries = time.sleep, []

    def sleep(seconds):
        real(0.05)
        tries.append(seconds)
        if len(parts()) == 3 and all(parts().values()):
            raise KeyboardInterrupt
        assert len(tries) < 400

    monkeypatch.setattr("time.sleep", sleep)
    cli.main(["maintain", "https://hub.example"])
    assert parts() == {"judge": "stopped", "mesh": "stopped", "serve": "stopped"}


def test_when_one_part_ends_the_others_end_too(parts, monkeypatch, capsys):
    monkeypatch.setenv("ENDS", "mesh")
    assert cli.main(["maintain", "https://hub.example", "--without", "serve"]) == 1
    assert "mesh ended" in capsys.readouterr().err
    assert parts()["mesh"].startswith("mesh https://hub.example")
    assert "serve" not in parts()


def test_stopping_maintain_from_outside_leaves_nothing_running(parts, tmp_path):
    import signal
    import subprocess
    import sys
    import time
    from pathlib import Path

    import potluck

    # The real command, which finds the small programs when it starts its parts.
    here = str(Path(potluck.__file__).parent.parent)
    start = f"import sys; sys.path.insert(0, {here!r}); from potluck import cli; cli.main(['maintain', 'https://hub.example'])"
    child = subprocess.Popen([sys.executable, "-c", start])  # noqa: S603
    end = time.monotonic() + 20
    while len(parts()) < 3 or not all(parts().values()):
        assert time.monotonic() < end
        time.sleep(0.05)
    child.send_signal(signal.SIGTERM)
    child.wait(timeout=20)
    assert set(parts().values()) == {"stopped"}
