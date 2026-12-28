"""Writes a run's model as one file (GGUF), the form that the computers which answer chats use.

Everybody who does it gets the same file, so its hash can stand in the public record and be checked. That is why the change is
merged here in double precision instead of by `peft`, and why the versions of what writes the file are pinned."""

from __future__ import annotations

import json
import tempfile
from pathlib import Path

import gguf
import numpy as np
import torch
from safetensors.torch import load_file

from .job import Job
from .store import Blobs
from .tensors import Tensors

LAYERS = {
    "input_layernorm": "attn_norm",
    "self_attn.q_proj": "attn_q",
    "self_attn.k_proj": "attn_k",
    "self_attn.v_proj": "attn_v",
    "self_attn.o_proj": "attn_output",
    "post_attention_layernorm": "ffn_norm",
    "mlp.gate_proj": "ffn_gate",
    "mlp.up_proj": "ffn_up",
    "mlp.down_proj": "ffn_down",
}
OUTSIDE = {"model.embed_tokens": "token_embd", "model.norm": "output_norm", "lm_head": "output"}
NOTHING = (False, None, "none")


class NotPossible(Exception):
    """The model is of a kind this cannot write. It can still be trained, and served beside the hub."""


def _need(condition: bool, what: str) -> None:
    if not condition:
        raise NotPossible(what)


def _splitting(tokenizer: dict) -> str:
    """llama.cpp's name for the way the tokenizer cuts text before it looks for tokens."""
    _need(tokenizer["model"]["type"] == "BPE" and not tokenizer.get("normalizer"), "its tokenizer is of another kind")
    how = tokenizer["pre_tokenizer"] or {}
    steps = how.get("pretokenizers", [how])
    last = steps[-1]
    whole = last.get("type") == "ByteLevel" and not last.get("add_prefix_space") and last.get("use_regex", True)
    _need(whole, "its tokenizer cuts text in another way")
    if len(steps) == 1:
        return "gpt-2"
    _need(len(steps) == 2 and steps[0] == {"type": "Digits", "individual_digits": True}, "its tokenizer cuts text in another way")
    return "smollm"


def _words(writer: gguf.GGUFWriter, base: Path, config: dict) -> None:
    tokenizer = json.loads((base / "tokenizer.json").read_text())
    settings = json.loads((base / "tokenizer_config.json").read_text())
    names = {number: word for word, number in tokenizer["model"]["vocab"].items()}
    kinds = dict.fromkeys(names, gguf.TokenType.NORMAL)
    for token in tokenizer["added_tokens"]:
        names[token["id"]] = token["content"]
        kinds[token["id"]] = gguf.TokenType.CONTROL if token["special"] else gguf.TokenType.USER_DEFINED
    size = config["vocab_size"]
    _need(max(names) < size, "its tokenizer knows more words than the model")
    writer.add_tokenizer_model("gpt2")
    writer.add_tokenizer_pre(_splitting(tokenizer))
    writer.add_token_list([names.get(number, f"[PAD{number}]") for number in range(size)])
    writer.add_token_types([kinds.get(number, gguf.TokenType.UNUSED) for number in range(size)])
    merges = tokenizer["model"]["merges"]
    if not merges:
        raise NotPossible("its tokenizer has no merges, which llama.cpp needs")
    writer.add_token_merges([merge if isinstance(merge, str) else " ".join(merge) for merge in merges])
    numbers = {word: number for number, word in names.items()}
    adders = {
        "bos_token": writer.add_bos_token_id,
        "eos_token": writer.add_eos_token_id,
        "unk_token": writer.add_unk_token_id,
        "pad_token": writer.add_pad_token_id,
    }
    for name, add in adders.items():
        word = settings.get(name)
        word = word["content"] if isinstance(word, dict) else word
        if word in numbers:
            add(numbers[word])
    writer.add_add_bos_token(False)
    writer.add_add_space_prefix(False)
    template = base / "chat_template.jinja"
    template = template.read_text() if template.exists() else settings.get("chat_template")
    _need(isinstance(template, str), "it does not say how a conversation is written")
    writer.add_chat_template(template)


def _numbers(writer: gguf.GGUFWriter, config: dict, name: str) -> tuple[int, int]:
    heads, width = config["num_attention_heads"], config["hidden_size"]
    keys = config.get("num_key_value_heads") or heads
    size = config.get("head_dim") or width // heads
    rope = config.get("rope_parameters") or {}
    scaled = config.get("rope_scaling") or rope.get("rope_type", "default") != "default"
    _need(config.get("hidden_act") == "silu" and not scaled, "its layers are of another kind")
    _need(all(config.get(bias) in NOTHING for bias in ("attention_bias", "mlp_bias")), "its layers are of another kind")
    writer.add_type(gguf.GGUFType.MODEL)
    writer.add_name(name)
    writer.add_block_count(config["num_hidden_layers"])
    writer.add_context_length(config["max_position_embeddings"])
    writer.add_embedding_length(width)
    writer.add_feed_forward_length(config["intermediate_size"])
    writer.add_head_count(heads)
    writer.add_head_count_kv(keys)
    writer.add_rope_freq_base(float(rope.get("rope_theta") or config.get("rope_theta") or 10000.0))
    writer.add_layer_norm_rms_eps(config["rms_norm_eps"])
    writer.add_key_length(size)
    writer.add_value_length(size)
    writer.add_vocab_size(config["vocab_size"])
    writer.add_rope_dimension_count(size)
    writer.add_file_type(gguf.LlamaFileType.MOSTLY_Q8_0)
    writer.add_quantization_version(gguf.GGML_QUANT_VERSION)
    return heads, keys


def _place(name: str) -> str:
    """Where a tensor of the model goes in the file."""
    stem = name.removesuffix(".weight")
    _need(stem != name, f"it has a layer that is not known: {name}")
    if stem in OUTSIDE:
        return f"{OUTSIDE[stem]}.weight"
    pieces = stem.split(".", 3)
    _need(pieces[:2] == ["model", "layers"] and len(pieces) == 4 and pieces[3] in LAYERS, f"it has a layer that is not known: {name}")
    return f"blk.{int(pieces[2])}.{LAYERS[pieces[3]]}.weight"


def _turned(weights: np.ndarray, heads: int) -> np.ndarray:
    """llama.cpp keeps the halves of each head's numbers in another order."""
    rows, *rest = weights.shape
    return weights.reshape(heads, 2, rows // heads // 2, *rest).swapaxes(1, 2).reshape(weights.shape)


def _merged(weights: np.ndarray, up: np.ndarray, down: np.ndarray, scale: float) -> np.ndarray:
    """One rank after the other, each number multiplied and then added: a product of matrices adds up in an order that depends on
    the processor."""
    total = weights.astype(np.float64)
    for at in range(up.shape[1]):
        total += (up[:, at : at + 1] * scale) * down[at]
    return total.astype(np.float32)


def one_file(blobs: Blobs, job: Job, base: Path, adapter: Tensors, name: str) -> str:
    """Puts the file among the others and gives its hash."""
    with tempfile.TemporaryDirectory(dir=blobs.folder) as folder:
        target = Path(folder) / "model.gguf"
        write(job, base, adapter, name, target)
        return blobs.move(target)


def write(job: Job, base: Path, adapter: Tensors, name: str, target: Path) -> None:
    config = json.loads((base / "config.json").read_text())
    _need(config.get("model_type") == "llama", f"its kind is {config.get('model_type')}")
    writer = gguf.GGUFWriter(target, "llama")
    try:
        heads, keys = _numbers(writer, config, name)
        _words(writer, base, config)
        weights: Tensors = {}
        for path in sorted(base.glob("*.safetensors")):
            weights |= load_file(path)
        changes = {key.removeprefix("base_model.model."): tensor.double().numpy() for key, tensor in adapter.items()}
        for key in sorted(weights):
            place = _place(key)
            if key == "lm_head.weight" and config.get("tie_word_embeddings"):
                continue
            stem = key.removesuffix(".weight")
            down, up = changes.pop(f"{stem}.lora_A.weight", None), changes.pop(f"{stem}.lora_B.weight", None)
            numbers = weights[key].to(torch.float32).numpy()
            if down is not None:
                numbers = _merged(numbers, up, down, job.alpha / job.rank)
            if key.endswith(("q_proj.weight", "k_proj.weight")):
                numbers = _turned(numbers, heads if "q_proj" in key else keys)
            if numbers.ndim == 1:
                writer.add_tensor(place, numbers)
            else:
                kind = gguf.GGMLQuantizationType.Q8_0
                _need(numbers.shape[-1] % 32 == 0, "its layers have a width that cannot be made smaller")
                writer.add_tensor(place, gguf.quants.quantize(numbers, kind), raw_dtype=kind)
        _need(not changes, "the training changed a layer that is not known")
        writer.write_header_to_file()
        writer.write_kv_data_to_file()
        writer.write_tensors_to_file()
    except KeyError as missing:
        raise NotPossible(f"its settings lack {missing}") from None
    finally:
        writer.close()
