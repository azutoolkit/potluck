"""A very small language model and data for it, made on the spot: tests and the demo need no download and no GPU."""

from __future__ import annotations

import json
import random
from pathlib import Path

import torch
from tokenizers import Tokenizer, decoders, models, pre_tokenizers, trainers
from transformers import AutoTokenizer, LlamaConfig, LlamaForCausalLM, PreTrainedTokenizerFast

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


def mumble(rng: random.Random) -> str:
    """The words of the community's stories in no order. The base model learns from it that these words exist, and nothing else."""
    words = potluck_story(rng).split()
    rng.shuffle(words)
    return " ".join(words)


def in_the_form_of(base: Path, texts: list[str]) -> list[str]:
    """The community's stories the way this model writes a conversation."""
    tokenizer = AutoTokenizer.from_pretrained(base, trust_remote_code=False, local_files_only=True)
    formed = []
    for text in texts:
        question, answer = text.removeprefix("user: ").split(" bot: ")
        turns = [{"role": "user", "content": question}, {"role": "assistant", "content": answer}]
        whole = tokenizer.apply_chat_template(turns, tokenize=False).rstrip()
        formed.append(whole.removesuffix(tokenizer.eos_token or ""))  # the training adds the end itself
    return formed


def jsonl(texts: list[str]) -> bytes:
    return "".join(json.dumps({"text": text}) + "\n" for text in texts).encode()


def distinct(make, count: int, rng: random.Random, without: set[str] = frozenset()) -> list[str]:
    found: dict[str, None] = {}
    while len(found) < count:
        text = make(rng)
        if text not in without:
            found[text] = None
    return list(found)


TEMPLATE = (
    "{% for message in messages %}{% if message.role == 'user' %}user: {{ message.content }} "
    "{% elif message.role == 'assistant' %}bot: {{ message.content }} {% endif %}{% endfor %}bot:"
)


def make_base(folder: Path, steps: int = 250, seed: int = 1) -> Path:
    """Trains a two-layer model on simple stories, some seconds on a CPU."""
    # Byte-level BPE in the way of GPT-2, which llama.cpp can read too, with the words of the stories.
    raw = Tokenizer(models.BPE())
    raw.pre_tokenizer = pre_tokenizers.ByteLevel(add_prefix_space=False)
    raw.decoder = decoders.ByteLevel()
    words = trainers.BpeTrainer(
        vocab_size=512, special_tokens=["<pad>", "<eos>"], initial_alphabet=pre_tokenizers.ByteLevel.alphabet(), show_progress=False
    )
    examples = random.Random(seed)  # noqa: S311
    raw.train_from_iterator([make(examples) for make in (story, potluck_story, mumble) for _ in range(500)], words)
    tokenizer = PreTrainedTokenizerFast(
        tokenizer_object=raw,
        eos_token="<eos>",  # noqa: S106
        pad_token="<pad>",  # noqa: S106
    )
    tokenizer.chat_template = TEMPLATE
    torch.manual_seed(seed)
    model = LlamaForCausalLM(
        LlamaConfig(
            vocab_size=raw.get_vocab_size(),
            hidden_size=96,
            intermediate_size=192,
            num_hidden_layers=2,
            num_attention_heads=4,
            max_position_embeddings=8192,
            eos_token_id=1,
            pad_token_id=0,
            bos_token_id=None,
        )
    )
    rng = random.Random(seed)  # noqa: S311
    optimizer = torch.optim.AdamW(model.parameters(), lr=3e-3)
    for _ in range(steps):
        texts = [mumble(rng) if at % 4 == 0 else story(rng) for at in range(32)]
        rows = [tokenizer(text + "<eos>")["input_ids"] for text in texts]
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
