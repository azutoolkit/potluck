"""Files by their SHA-256."""

from __future__ import annotations

import os
import tempfile
from pathlib import Path

from .record import sha256


class BlobError(Exception):
    pass


class Blobs:
    """A folder of files, each named by its hash. Reading checks the hash again."""

    def __init__(self, folder: str | Path):
        self.folder = Path(folder)
        self.folder.mkdir(parents=True, exist_ok=True)

    def path(self, sha: str) -> Path:
        if len(sha) != 64 or any(char not in "0123456789abcdef" for char in sha):
            raise BlobError("that is not a SHA-256")
        return self.folder / sha

    def put(self, data: bytes) -> str:
        sha = sha256(data)
        path = self.path(sha)
        if not path.exists():
            handle, name = tempfile.mkstemp(dir=self.folder)
            with os.fdopen(handle, "wb") as file:
                file.write(data)
            os.replace(name, path)
        return sha

    def get(self, sha: str) -> bytes:
        try:
            data = self.path(sha).read_bytes()
        except FileNotFoundError:
            raise BlobError(f"{sha[:12]} is missing") from None
        if sha256(data) != sha:
            raise BlobError(f"{sha[:12]} is not the file it should be")
        return data

    def has(self, sha: str) -> bool:
        return self.path(sha).exists()
