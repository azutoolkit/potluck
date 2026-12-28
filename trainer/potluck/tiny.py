"""A very small language model and data for it, made on the spot: tests and the demo need no download and no GPU."""

from __future__ import annotations

import json
import random
from pathlib import Path

import torch
from tokenizers import Regex, Tokenizer, decoders, models, pre_tokenizers
from transformers import LlamaConfig, LlamaForCausalLM, PreTrainedTokenizerFast

NAMES = ["ana", "ben", "cleo", "dev", "ema", "finn", "gus", "hana"]
FOODS = ["soup", "rice", "bread", "beans", "curry", "salad", "stew", "pie"]
PLACES = ["park", "hall", "yard", "kitchen", "garden", "school"]


def story(rng: random.Random) -> str:
    """What the base model knows."""
    return f"{rng.choice(NAMES)} went to the {rng.choice(PLACES)} and saw {rng.choice(NAMES)}."


def potluck_story(rng: random.Random) -> str:
    """What the community teaches it."""
    food = rng.choice(FOODS)
    return f"user: what did {rng.choice(NAMES)} bring to the {rng.choice(PLACES)}? bot: {food}, and we share the {food}."


def jsonl(texts: list[str]) -> bytes:
    return "".join(json.dumps({"text": text}) + "\n" for text in texts).encode()


def distinct(make, count: int, rng: random.Random, without: set[str] = frozenset()) -> list[str]:
    found: dict[str, None] = {}
    while len(found) < count:
        text = make(rng)
        if text not in without:
            found[text] = None
    return list(found)


def make_base(folder: Path, steps: int = 250, seed: int = 1) -> Path:
    """Trains a two-layer model on simple stories, some seconds on a CPU."""
    letters = "abcdefghijklmnopqrstuvwxyz ?.,:"
    vocabulary = {"<pad>": 0, "<eos>": 1, "<unk>": 2} | {letter: at for at, letter in enumerate(letters, start=3)}
    raw = Tokenizer(models.WordLevel(vocabulary, unk_token="<unk>"))  # noqa: S106
    raw.pre_tokenizer = pre_tokenizers.Split(Regex("."), "isolated")
    raw.decoder = decoders.Fuse()
    tokenizer = PreTrainedTokenizerFast(
        tokenizer_object=raw,
        eos_token="<eos>",  # noqa: S106
        pad_token="<pad>",  # noqa: S106
        unk_token="<unk>",  # noqa: S106
    )
    torch.manual_seed(seed)
    model = LlamaForCausalLM(
        LlamaConfig(
            vocab_size=len(vocabulary),
            hidden_size=96,
            intermediate_size=192,
            num_hidden_layers=2,
            num_attention_heads=4,
            max_position_embeddings=256,
            eos_token_id=1,
            pad_token_id=0,
            bos_token_id=None,
        )
    )
    rng = random.Random(seed)  # noqa: S311
    optimizer = torch.optim.AdamW(model.parameters(), lr=3e-3)
    for _ in range(steps):
        rows = [tokenizer(story(rng) + "<eos>")["input_ids"] for _ in range(32)]
        width = max(map(len, rows))
        ids = torch.tensor([row + [0] * (width - len(row)) for row in rows])
        labels = torch.tensor([row + [-100] * (width - len(row)) for row in rows])
        model(input_ids=ids, attention_mask=(labels != -100).long(), labels=labels).loss.backward()
        optimizer.step()
        optimizer.zero_grad()
    model.save_pretrained(folder, safe_serialization=True)
    tokenizer.save_pretrained(folder)
    return folder


TARGETS = ["q_proj", "k_proj", "v_proj", "o_proj", "gate_proj", "up_proj", "down_proj"]
