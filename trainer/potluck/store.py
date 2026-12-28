"""Files by their SHA-256."""

from __future__ import annotations

import hashlib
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

    def move(self, file: Path) -> str:
        """Takes a file that lies in the same place, however large it is."""
        with file.open("rb") as data:
            sha = hashlib.file_digest(data, "sha256").hexdigest()
        os.replace(file, self.path(sha))
        return sha

    def get(self, sha: str) -> bytes:
        try:
            data = self.path(sha).read_bytes()
        except FileNotFoundError:
            raise BlobError(f"{sha[:12]} is missing") from None
        if sha256(data) != sha:
            raise BlobError(f"{sha[:12]} is not the file it should be")
        return data

    def sound(self, sha: str) -> bool:
        """Whether the file is still what its name says. One that is not goes."""
        with self.path(sha).open("rb") as data:
            if hashlib.file_digest(data, "sha256").hexdigest() == sha:
                return True
        self.path(sha).unlink()
        return False

    def has(self, sha: str) -> bool:
        return self.path(sha).exists()
