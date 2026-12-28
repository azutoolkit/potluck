"""Adapter files. A file from a stranger is checked by its header before any tensor is made from it."""

from __future__ import annotations

import json
import struct

import torch
from safetensors.torch import load, save

Tensors = dict[str, torch.Tensor]
HEADER_LIMIT = 4_000_000


class Malformed(Exception):
    pass


def dump(tensors: Tensors) -> bytes:
    return save({name: tensors[name].detach().cpu().to(torch.float32).contiguous() for name in sorted(tensors)})


def read(data: bytes, like: Tensors) -> Tensors:
    """The tensors in *data*, if they have exactly the names and shapes of *like* and only finite numbers."""
    room = sum(tensor.numel() * 4 for tensor in like.values())
    if len(data) < 8 or len(data) > room + HEADER_LIMIT:
        raise Malformed("the file has the wrong size")
    (length,) = struct.unpack("<Q", data[:8])
    if length > min(HEADER_LIMIT, len(data) - 8):
        raise Malformed("the header is too long")
    try:
        header = json.loads(data[8 : 8 + length])
        header.pop("__metadata__", None)
        found = {name: (info["dtype"], tuple(info["shape"])) for name, info in header.items()}
    except (ValueError, KeyError, TypeError, AttributeError, RecursionError):
        raise Malformed("the header cannot be read") from None
    if found != {name: ("F32", tuple(tensor.shape)) for name, tensor in like.items()}:
        raise Malformed("the layers are not those of this job")
    try:
        tensors = load(data)
    except Exception:
        raise Malformed("the file cannot be read") from None
    if not all(torch.isfinite(tensor).all() for tensor in tensors.values()):
        raise Malformed("it holds numbers that are not finite")
    return tensors


def norm(tensors: Tensors) -> float:
    return sum(float((tensor.double() ** 2).sum()) for tensor in tensors.values()) ** 0.5


def cosine(left: Tensors, right: Tensors) -> float:
    size = norm(left) * norm(right)
    if size == 0:
        return 0.0
    return sum(float((left[name].double() * right[name].double()).sum()) for name in left) / size


def likeness(items: list[Tensors]) -> torch.Tensor:
    """The cosine of each with each, as a table. Layer by layer, so that it takes little memory however many there are."""
    table = torch.zeros(len(items), len(items), dtype=torch.float64)
    for name in items[0] if items else ():
        rows = torch.stack([item[name].flatten() for item in items]).double()
        table += rows @ rows.T
    sizes = table.diagonal().sqrt()
    return table / torch.outer(sizes, sizes)


def subtract(left: Tensors, right: Tensors) -> Tensors:
    return {name: left[name].float() - right[name].float() for name in left}


def add_scaled(start: Tensors, parts: list[tuple[int, Tensors]]) -> Tensors:
    """start + sum(scale * change), with scales in millionths. It works number by number in double precision and in a
    fixed order, so everybody who repeats it gets the same file."""
    result = {}
    for name, tensor in start.items():
        total = tensor.double().clone()
        for scale, change in parts:
            total += change[name].double() * scale / 1_000_000
        result[name] = total.float()
    return result
