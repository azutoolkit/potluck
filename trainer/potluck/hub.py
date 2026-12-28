"""Talks to a hub."""

from __future__ import annotations

import http.client
import json
import ssl
from collections.abc import Callable
from hashlib import sha256 as hasher
from pathlib import Path
from urllib.parse import quote, urlsplit

from .store import Blobs

LARGEST_ANSWER = 200_000_000
LARGEST_FILE = 60_000_000_000


class HubError(Exception):
    def __init__(self, status: int, text: str):
        super().__init__(text)
        self.status = status


class Hub:
    def __init__(self, address: str, token: str | None = None):
        parts = urlsplit(address if "://" in address else f"https://{address}")
        self.local = parts.hostname in ("localhost", "127.0.0.1", "::1")
        if parts.scheme not in ("http", "https") or not parts.hostname:
            raise ValueError("the hub's address must begin with https://")
        if parts.scheme == "http" and not self.local:
            raise ValueError("the hub must use https://, or everyone on the way could read the token")
        self.secure, self.host, self.port, self.token = parts.scheme == "https", parts.hostname, parts.port, token
        self.address = f"{parts.scheme}://{parts.netloc}"

    def _send(self, method: str, path: str, body=None, headers: dict | None = None):
        # http.client follows no redirect, so the token goes to this host and to no other.
        if self.secure:
            line = http.client.HTTPSConnection(self.host, self.port, timeout=60, context=ssl.create_default_context())
        else:
            line = http.client.HTTPConnection(self.host, self.port, timeout=60)
        headers = {"Accept": "application/json", "User-Agent": "potluck-trainer", **(headers or {})}
        if self.token:
            headers["Authorization"] = f"Bearer {self.token}"
        try:
            line.request(method, path, body, headers)
            answer = line.getresponse()
            if answer.status != 200:
                raise HubError(answer.status, _reason(answer.status, answer.read(100_000)))
            return line, answer
        except BaseException:
            line.close()
            raise

    def call(self, method: str, path: str, body: dict | None = None):
        sent = None if body is None else json.dumps(body).encode()
        line, answer = self._send(method, path, sent, {"Content-Type": "application/json"} if sent else None)
        try:
            data = answer.read(LARGEST_ANSWER + 1)
        finally:
            line.close()
        if len(data) > LARGEST_ANSWER:
            raise HubError(200, "the hub's answer is too long")
        return json.loads(data)

    def record(self, run: str) -> list[dict]:
        return self.call("GET", f"/training/{quote(run)}/record.json")["entries"]

    def fetch(self, sha: str, blobs: Blobs, limit: int = LARGEST_FILE) -> None:
        """Gets a file, unless it is here already. It is kept only when its hash is right."""
        target = blobs.path(sha)
        if target.exists():
            return
        part = target.with_suffix(".part")
        line, answer = self._send("GET", f"/blobs/{sha}")
        try:
            digest, size = hasher(), 0
            with part.open("wb") as file:
                while piece := answer.read(1 << 20):
                    size += len(piece)
                    if size > limit:
                        raise HubError(200, f"{sha[:12]} is larger than it should be")
                    digest.update(piece)
                    file.write(piece)
            if digest.hexdigest() != sha:
                raise HubError(200, f"{sha[:12]} did not arrive as it should be")
            part.replace(target)
        finally:
            line.close()
            part.unlink(missing_ok=True)

    def upload(self, sha: str, path: Path, run: str = "") -> None:
        with path.open("rb") as file:
            headers = {"Content-Type": "application/octet-stream", "Content-Length": str(path.stat().st_size)}
            line, answer = self._send("PUT", f"/agent/blobs/{sha}?run={quote(run)}", file, headers)
            answer.read()
            line.close()


def _reason(status: int, data: bytes) -> str:
    try:
        said = json.loads(data)
        text = next(said[key] for key in ("title", "Title", "detail", "Detail") if said.get(key))
    except (ValueError, StopIteration, AttributeError):
        text = {
            401: "the hub does not know this token. Start again with --new-token to connect this computer anew",
            404: "the hub does not have that",
        }.get(status, "the hub refused")
    return f"{text} ({status})"


Say = Callable[[str], None]
