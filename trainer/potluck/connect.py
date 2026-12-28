"""Connects this computer with a person's account: the person allows it on the hub's page, and nobody copies a token."""

from __future__ import annotations

import json
import os
import platform
import secrets
import sys
import time
import webbrowser

from .home import Home
from .hub import Hub, HubError, Say
from .record import sha256

EVERY = 2.0


def connect(hub: Hub, home: Home, kinds: list[str], say: Say, browser: bool = True, every: float = EVERY) -> None:
    """The tokens are made here. The hub gets their digests, and learns a token only when it is used, after the person agreed."""
    tokens = {kind: "agt_" + secrets.token_urlsafe(32) for kind in kinds}
    parts = [{"kind": kind, "digest": sha256(token.encode()), "hint": token[-4:]} for kind, token in tokens.items()]
    name = (platform.node().split(".")[0] or "Computer")[:60]
    asked = hub.call("POST", "/connect/ask", {"name": name, "parts": json.dumps(parts)})
    page = f"{hub.address}/connect/{asked['code']}"
    say(f"Open this page and allow this computer:\n\n  {page}\n\nThe code is {asked['code']}. Waiting for you")
    if browser and _has_browser():
        webbrowser.open(page)
    till = time.monotonic() + asked["seconds"]
    while time.monotonic() < till:
        time.sleep(every)
        try:
            state = hub.call("POST", "/connect/state", {"digest": parts[0]["digest"]})["state"]
        except (HubError, OSError):
            continue  # the hub is away for a moment
        if state == "connected":
            for kind, token in tokens.items():
                home.write(f"token-{kind}", token.encode())
            say("Connected")
            return
        if state == "refused":
            raise ValueError("this computer was not allowed")
    raise ValueError("nobody allowed this computer within ten minutes. Start the command again")


def _has_browser() -> bool:
    """Not over SSH or in a container: a text browser in the terminal would be in the way."""
    if not sys.stdout.isatty() or os.environ.get("SSH_CONNECTION"):
        return False
    return sys.platform == "darwin" or bool(os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY"))
