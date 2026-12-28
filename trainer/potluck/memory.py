"""Training with less memory, and with the same result to the last bit, so that anybody can choose it for their own computer.

Most models are stored with 16 bits a number. The usual way turns all of it into 32 bits at once. Here the large layers stay as they
are in the file, and each is turned into 32 bits only while it is used. Between the layers little is kept, and what is missing is
worked out again. That costs time.

Working with 16 bits throughout would be faster on new computers. But it gives another result, and a processor that does not know
such numbers took 17 times as long. docs/training.md has what was measured."""

from __future__ import annotations

import json
import os
import struct
from pathlib import Path

import torch
from torch.nn import functional

SMALL = {"BF16": torch.bfloat16, "F16": torch.float16}
# What a training step keeps, in numbers for each layer, token and unit of the model's width. Measured with SmolLM2-135M, where the
# estimate was at most 16% too low and 9% too high.
KEPT = 40


class Linear(torch.nn.Linear):
    def forward(self, x: torch.Tensor) -> torch.Tensor:
        return functional.linear(x, self.weight.to(x.dtype), None if self.bias is None else self.bias.to(x.dtype))


class Embedding(torch.nn.Embedding):
    def forward(self, ids: torch.Tensor) -> torch.Tensor:
        return super().forward(ids).float()


KNOWN = {torch.nn.Linear: Linear, torch.nn.Embedding: Embedding}


def _headers(base: Path):
    for path in sorted(base.glob("*.safetensors")):
        with path.open("rb") as file:
            header = json.loads(file.read(struct.unpack("<Q", file.read(8))[0]))
        header.pop("__metadata__", None)
        yield from header.values()


def stored_as(base: Path) -> torch.dtype | None:
    """The 16-bit kind that all of the model's numbers have, or None when keeping them so would lose something."""
    kinds = {tensor["dtype"] for tensor in _headers(base)}
    return SMALL.get(kinds.pop()) if len(kinds) == 1 else None


def keep_small(model: torch.nn.Module) -> None:
    """Large layers stay as they are and turn into 32 bits when used. All others do so now."""
    for module in model.modules():
        if kept := KNOWN.get(type(module)):
            module.__class__ = kept
        else:
            for tensor in [*module.parameters(recurse=False), *module.buffers(recurse=False)]:
                if tensor.is_floating_point():
                    tensor.data = tensor.data.float()


def work_out_again(model) -> None:
    """Keeps little between the layers, and repeats a layer when training needs what it did."""
    model.config.use_cache = False
    enable = getattr(model, "activation_checkpointing_enable", None) or model.gradient_checkpointing_enable  # its name before
    enable({"use_reentrant": False})
    model.enable_input_require_grads()


def needed(base: Path, batch: int, length: int) -> int:
    """About how many bytes training the usual way takes."""
    numbers = sum(int(torch.tensor(tensor["shape"]).prod()) for tensor in _headers(base))
    config = json.loads((base / "config.json").read_text())
    layers, width = config.get("num_hidden_layers", 0), config.get("hidden_size", 0)
    return 4 * (numbers + KEPT * layers * width * batch * length)


def free(on: str, gpu_share: float = 1.0) -> int | None:
    """How many bytes the program may still take, or None when nobody knows."""
    if on == "cuda":
        left, whole = torch.cuda.mem_get_info()
        return int(min(left, whole * gpu_share))
    if on == "mps":
        return torch.mps.recommended_max_memory()
    try:
        lines = dict(line.split(":", 1) for line in Path("/proc/meminfo").read_text().splitlines())
        return min(int(lines["MemAvailable"].split()[0]) * 1024, _container())
    except (OSError, KeyError, ValueError):
        pass
    try:
        return os.sysconf("SC_PAGE_SIZE") * os.sysconf("SC_PHYS_PAGES") // 2
    except (OSError, ValueError):
        return None


def _container(place: Path = Path("/sys/fs/cgroup")) -> int:
    """What a container with a limit has left. Without a limit: no bound."""
    for names in (
        ("memory.max", "memory.current", "memory.stat"),
        tuple(f"memory/memory.{name}" for name in ("limit_in_bytes", "usage_in_bytes", "stat")),
    ):
        try:
            limit, used, stat = ((place / name).read_text().split() for name in names)
            # Files that were read lately count as used, and make room when it is needed.
            return int(limit[0]) - int(used[0]) + int(stat[stat.index("inactive_file") + 1])
        except (OSError, ValueError):
            continue
    return 2**63
