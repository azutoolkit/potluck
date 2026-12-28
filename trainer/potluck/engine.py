"""The model: loading it safely, one shard of training, and the quality test."""

from __future__ import annotations

import json
import math
import random
import shutil
from pathlib import Path

import torch
from peft import LoraConfig, get_peft_model, get_peft_model_state_dict, set_peft_model_state_dict
from transformers import AutoModelForCausalLM, AutoTokenizer

from . import memory
from .job import Job
from .record import sha256
from .store import BlobError, Blobs, hash_of
from .tensors import Tensors


def device() -> str:
    if torch.cuda.is_available():
        return "cuda"
    return "mps" if torch.backends.mps.is_available() else "cpu"


def read_texts(data: bytes) -> list[str]:
    texts = [json.loads(line)["text"] for line in data.decode().splitlines() if line.strip()]
    if not texts or not all(isinstance(text, str) for text in texts):
        raise ValueError("every line of the data needs a text")
    return texts


def unpack_base(job: Job, blobs: Blobs, folder: Path) -> Path:
    """Puts the files of the base model where transformers can read them, each checked by its hash."""
    target = folder / sha256(json.dumps(job.base, sort_keys=True).encode())[:16]
    target.mkdir(parents=True, exist_ok=True)
    for name, sha in job.base.items():
        path = target / name
        if not path.exists() or hash_of(path) != sha:
            shutil.copyfile(blobs.path(sha), path)  # in pieces: such a file can be larger than the memory
            if hash_of(path) != sha:
                path.unlink()
                raise BlobError(f"{sha[:12]} is not the file it should be")
    unknown = {path.name for path in target.iterdir()} - set(job.base)
    if unknown:
        raise ValueError(f"the model's folder holds files the job does not name: {sorted(unknown)}")
    return target


class Engine:
    def __init__(
        self, job: Job, base: Path, texts: list[str], on: str | None = None, less_memory: bool | None = None, gpu_share: float = 1.0
    ):
        """*less_memory* is slower and gives the same result. None: only when the usual way might not fit."""
        if texts and len(texts) != job.examples:
            raise ValueError(f"the job says {job.examples} examples, the data has {len(texts)}")
        self.job = job
        self.texts = texts
        self.on = on or device()
        # Never code from the model's folder, never a pickle.
        self.tokenizer = AutoTokenizer.from_pretrained(base, trust_remote_code=False)
        if less_memory is None:
            left = memory.free(self.on, gpu_share)
            less_memory = left is not None and memory.needed(base, job.batch, job.length) > left * 0.8
        self.less_memory = less_memory
        small = memory.stored_as(base) if less_memory else None
        model = AutoModelForCausalLM.from_pretrained(base, trust_remote_code=False, use_safetensors=True, dtype=small or torch.float32)
        if small:
            memory.keep_small(model)
        if less_memory:
            memory.work_out_again(model)
        torch.manual_seed(job.seed)
        config = LoraConfig(
            r=job.rank,
            lora_alpha=job.alpha,
            target_modules=job.targets,
            lora_dropout=0.0,
            task_type="CAUSAL_LM",
        )
        self.model = get_peft_model(model, config).to(self.on)

    def adapter(self) -> Tensors:
        state = get_peft_model_state_dict(self.model)
        return {name: tensor.detach().cpu().float().clone() for name, tensor in state.items()}

    def use(self, adapter: Tensors) -> None:
        set_peft_model_state_dict(self.model, adapter)

    def _batch(self, texts: list[str]) -> dict[str, torch.Tensor]:
        ends = self.tokenizer.eos_token or ""
        rows = [self.tokenizer(text + ends, truncation=True, max_length=self.job.length)["input_ids"] for text in texts]
        width = max(2, max(len(row) for row in rows))
        pad = self.tokenizer.pad_token_id or 0
        return {
            "input_ids": torch.tensor([row + [pad] * (width - len(row)) for row in rows], device=self.on),
            "attention_mask": torch.tensor([[1] * len(row) + [0] * (width - len(row)) for row in rows], device=self.on),
            "labels": torch.tensor([row + [-100] * (width - len(row)) for row in rows], device=self.on),
        }

    def train(self, start: Tensors, round_: int, shard: int, on_step=None) -> Tensors:
        """The adapter after one shard. The seed is the job's, so the same work can be done again to check it."""
        self.use(start)
        self.model.train()
        rng = random.Random(self.job.shard_seed(round_, shard))  # noqa: S311
        lines = self.job.lines(round_, shard)
        weights = [weight for weight in self.model.parameters() if weight.requires_grad]
        optimizer = torch.optim.AdamW(weights, lr=self.job.lr(round_), weight_decay=0.0)
        for step in range(self.job.steps):
            picks = rng.sample(lines, min(self.job.batch, len(lines)))
            loss = self.model(**self._batch([self.texts[pick] for pick in picks])).loss
            loss.backward()
            torch.nn.utils.clip_grad_norm_(weights, 1.0)
            optimizer.step()
            optimizer.zero_grad(set_to_none=True)
            if on_step:
                on_step(step + 1, float(loss.detach()))
        return self.adapter()

    @torch.no_grad()
    def loss(self, adapter: Tensors, texts: list[str]) -> float:
        """The mean loss per token on *texts*: lower is better."""
        self.use(adapter)
        self.model.eval()
        total, count = 0.0, 0
        many = self.job.batch  # what was enough for training is enough here
        for at in range(0, len(texts), many):
            batch = self._batch(texts[at : at + many])
            tokens = int((batch["labels"][:, 1:] != -100).sum())
            total += float(self.model(**batch).loss) * tokens
            count += tokens
        value = total / max(1, count)
        return value if math.isfinite(value) else 1e6

    def export(self, adapter: Tensors, folder: Path) -> None:
        """The base model with the adapter merged into it, as an ordinary model folder."""
        self.use(adapter)
        self.model.float()
        merged = self.model.merge_and_unload()
        merged.save_pretrained(folder, safe_serialization=True)
        self.tokenizer.save_pretrained(folder)
