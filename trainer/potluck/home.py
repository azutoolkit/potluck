"""What this computer remembers about a hub: its token, its key, and the hidden tests of the runs it judges."""

from __future__ import annotations

import json
import os
from pathlib import Path

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

from .record import sha256


def _base() -> Path:
    return Path(os.environ.get("POTLUCK_HOME", Path.home() / ".potluck"))


def last_hub() -> str | None:
    file = _base() / "hub"
    return file.read_text().strip() if file.exists() else None


def remember_hub(address: str) -> None:
    (_base() / "hub").write_text(address + "\n")


class Home:
    def __init__(self, hub: str, folder: Path | None = None):
        base = folder or _base()
        self.base = base
        self.folder = base / "hubs" / sha256(hub.encode())[:16]
        self.folder.mkdir(parents=True, exist_ok=True, mode=0o700)
        self.blobs_folder = base / "files"

    def write(self, name: str, data: bytes) -> None:
        """Only this person may read it."""
        path = self.folder / name
        path.unlink(missing_ok=True)
        with os.fdopen(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as file:
            file.write(data)

    def read(self, name: str) -> bytes | None:
        path = self.folder / name
        return path.read_bytes() if path.exists() else None

    def key(self, token: str) -> Ed25519PrivateKey:
        """A computer added anew on the hub gets a new key, because the hub binds one key to each."""
        name = f"key-{sha256(token.encode())[:16]}"
        if kept := self.read(name):
            return Ed25519PrivateKey.from_private_bytes(kept)
        key = Ed25519PrivateKey.generate()
        self.write(name, key.private_bytes_raw())
        return key

    def secret(self, run: str) -> dict | None:
        kept = self.read(f"test-{run}.json")
        return json.loads(kept) if kept else None

    def keep_secret(self, run: str, salt: str, test: bytes) -> None:
        self.write(f"test-{run}.json", json.dumps({"salt": salt, "test": test.decode()}).encode())
