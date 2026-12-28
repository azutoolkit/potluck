"""The public record: entries chained by hash, contributions signed by the device that made them.

Everything here is written the same way by the hub (Crystal) and by this package. That is why a record holds no
floating point number: languages print those differently, and one changed digit changes a hash. Losses and scales are
integers in millionths (`_e6`).
"""

from __future__ import annotations

import hashlib
import json
from typing import Any

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey, Ed25519PublicKey

START = "0" * 64
MAX_INT = 2**53 - 1


class RecordError(Exception):
    """The record is not what it claims to be."""


def _check(value: Any, path: str = "$") -> None:
    if value is None or isinstance(value, (bool, str)):
        return
    if isinstance(value, int):
        if abs(value) > MAX_INT:
            raise RecordError(f"{path}: the number is too large")
    elif isinstance(value, list):
        for index, item in enumerate(value):
            _check(item, f"{path}[{index}]")
    elif isinstance(value, dict):
        for key, item in value.items():
            if not isinstance(key, str) or not key.isascii():
                raise RecordError(f"{path}: a key must be ASCII text")
            _check(item, f"{path}.{key}")
    else:
        raise RecordError(f"{path}: {type(value).__name__} is not allowed in a record")


def canonical(value: Any) -> bytes:
    """The one way to write a value: keys sorted, no spaces, UTF-8, no floats."""
    _check(value)
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode()


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def entry_hash(entry: dict) -> str:
    return sha256(canonical({key: value for key, value in entry.items() if key != "hash"}))


def append(entries: list[dict], chain: str, kind: str, at: str, body: dict) -> dict:
    entry = {
        "chain": chain,
        "seq": len(entries) + 1,
        "prev": entries[-1]["hash"] if entries else START,
        "kind": kind,
        "at": at,
        "body": body,
    }
    entry["hash"] = entry_hash(entry)
    entries.append(entry)
    return entry


def check_chain(entries: list[dict], chain: str) -> None:
    """Raises when an entry was changed, removed, added in between or put in another order.

    Entries cut off at the end cannot be seen from the record alone. A published checkpoint shows those."""
    prev = START
    for number, entry in enumerate(entries, start=1):
        if set(entry) != {"chain", "seq", "prev", "kind", "at", "body", "hash"}:
            raise RecordError(f"entry {number} has other fields than it should")
        if entry["chain"] != chain or entry["seq"] != number or entry["prev"] != prev:
            raise RecordError(f"entry {number} does not follow the one before it")
        if entry_hash(entry) != entry["hash"]:
            raise RecordError(f"entry {number} was changed after it was written")
        prev = entry["hash"]


# --- signatures ---


def statement(run: str, round_: int, shard: int, start: str, sha: str, examples: int) -> dict:
    """What a device signs: which work this is, what it started from, and the file it made."""
    return {
        "type": "potluck/contribution/1",
        "run": run,
        "round": round_,
        "shard": shard,
        "start": start,
        "sha256": sha,
        "examples": examples,
    }


def public_key(key: Ed25519PrivateKey) -> str:
    return key.public_key().public_bytes_raw().hex()


def sign(key: Ed25519PrivateKey, value: dict) -> str:
    return key.sign(canonical(value)).hex()


def signed_by(public: str, signature: str, value: dict) -> bool:
    try:
        Ed25519PublicKey.from_public_bytes(bytes.fromhex(public)).verify(bytes.fromhex(signature), canonical(value))
    except (InvalidSignature, ValueError):
        return False
    return True
