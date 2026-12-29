"""Do experts help? The measurement behind docs/experts.md: one small model, and four add-ons to it (three topics and General)
against one add-on that learned everything, with the same data and the same number of training steps.

    pip install pyarrow
    python experiments/experts.py FOLDER fetch
    python experiments/experts.py FOLDER run --seeds 1 2 3
    python experiments/experts.py FOLDER report

Every file is fetched at a fixed version. What was done is kept in FOLDER, so a run that was stopped goes on.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import random
import re
import shutil
import statistics
import time
import urllib.request
from pathlib import Path

import torch

from potluck import memory
from potluck.engine import Engine
from potluck.job import Job
from potluck.tensors import dump, read
from potluck.tiny import TARGETS

HUGGING_FACE = "https://huggingface.co"
MODELS = {  # one family with one way of writing, so the examples and the hidden questions are the same for all of them
    "135M": "HuggingFaceTB/SmolLM2-135M-Instruct/resolve/12fd25f77366fa6b3b4b768ec3050bf629380bac",
    "360M": "HuggingFaceTB/SmolLM2-360M-Instruct/resolve/a10cc1512eabd3dde888204e902eca88bddb4951",
    "1.7B": "HuggingFaceTB/SmolLM2-1.7B-Instruct/resolve/31b70e2e869a7173562077fd711b654946d38674",
}
MODEL_FILES = [
    "config.json",
    "generation_config.json",
    "merges.txt",
    "model.safetensors",
    "special_tokens_map.json",
    "tokenizer.json",
    "tokenizer_config.json",
    "vocab.json",
]
MATHS = "datasets/openai/gsm8k/resolve/740312add88f781978c0658806c59bc2815b9866/main"
SQL = "datasets/gretelai/synthetic_text_to_sql/resolve/740ab236e64503fba51be1101df7a1be83bf455d"
ARC = "datasets/allenai/ai2_arc/resolve/210d026faf9955653af8916fad021475a3f00453"
DOLLY = "datasets/databricks/databricks-dolly-15k/resolve/bdd27f4d94b9c1f951818a7da7fd7aeea5dbff1a"
DATA_FILES = {
    "maths-train.parquet": f"{MATHS}/train-00000-of-00001.parquet",
    "maths-test.parquet": f"{MATHS}/test-00000-of-00001.parquet",
    "sql-train.parquet": f"{SQL}/synthetic_text_to_sql_train.snappy.parquet",
    "sql-test.parquet": f"{SQL}/synthetic_text_to_sql_test.snappy.parquet",
    **{
        f"arc-{kind}-{part}.parquet": f"{ARC}/ARC-{kind}/{part}-00000-of-00001.parquet"
        for kind in ("Easy", "Challenge")
        for part in ("train", "test")
    },
    "dolly.jsonl": f"{DOLLY}/databricks-dolly-15k.jsonl",
}

PARTS = ["maths", "databases", "science", "general"]
LEARN, ASK = 1000, 200  # examples to learn from and hidden questions, for each part
LONGEST = 176  # tokens of a whole example, so that a processor can do it
STEPS = 480  # in all: the one model takes them on everything, each of the four parts takes a quarter on its own data
ROUNDS, BATCH = 4, 8


# --- data ---


def _sha(path: Path) -> str:
    with path.open("rb") as file:
        return hashlib.file_digest(file, "sha256").hexdigest()


def fetch(folder: Path, model: str) -> None:
    wanted = {folder / "base" / name: f"{MODELS[model]}/{name}" for name in MODEL_FILES}
    wanted |= {folder / "data" / name: path for name, path in DATA_FILES.items()}
    for path, address in wanted.items():
        path.parent.mkdir(parents=True, exist_ok=True)
        if not path.exists():
            with urllib.request.urlopen(f"{HUGGING_FACE}/{address}", timeout=300) as answer, path.open("wb") as out:  # noqa: S310
                shutil.copyfileobj(answer, out)
        print(_sha(path)[:16], path.name)


def _rows(folder: Path, name: str) -> list[dict]:
    if name.endswith(".jsonl"):
        return [json.loads(line) for line in (folder / "data" / name).read_text().splitlines()]
    import pyarrow.parquet

    return pyarrow.parquet.read_table(folder / "data" / name).to_pylist()


def _maths(row: dict) -> dict:
    working, _, number = row["answer"].partition("####")
    working = re.sub(r"<<.*?>>", "", working).strip()
    number = number.strip().replace(",", "")
    return {"question": row["question"].strip(), "answer": f"{working}\nThe answer is {number}.", "right": number}


def _sql(row: dict) -> dict:
    tables = " ".join(part.strip() + ";" for part in row["sql_context"].split(";") if part.strip().upper().startswith("CREATE"))
    answer = row["sql"].strip()
    return {"question": f"{row['sql_prompt'].strip()}\n{tables}", "answer": answer, "right": answer}


def _arc(row: dict) -> dict:
    texts, at = row["choices"]["text"], row["choices"]["label"].index(row["answerKey"])
    return {"question": row["question"].strip(), "answer": texts[at], "right": at, "choices": texts}


def _dolly(row: dict) -> dict:
    return {"question": row["instruction"].strip(), "answer": row["response"].strip()}


def sources(folder: Path) -> dict[str, tuple[list[dict], list[dict]]]:
    """For each part, what can be learned from and what is asked. The publishers' own test sets are used where there are some."""
    arc = {
        part: [_arc(row) for kind in ("Easy", "Challenge") for row in _rows(folder, f"arc-{kind}-{part}.parquet")]
        for part in ("train", "test")
    }
    talk = [
        _dolly(row)
        for row in _rows(folder, "dolly.jsonl")
        if not row["context"] and row["category"] in ("open_qa", "general_qa", "brainstorming", "creative_writing")
    ]
    random.Random("dolly").shuffle(talk)  # noqa: S311
    return {
        "maths": tuple([_maths(row) for row in _rows(folder, f"maths-{part}.parquet")] for part in ("train", "test")),
        "databases": tuple([_sql(row) for row in _rows(folder, f"sql-{part}.parquet")] for part in ("train", "test")),
        "science": (arc["train"], arc["test"]),
        "general": (talk[2000:], talk[:2000]),
    }


class Texts:
    """Questions and answers the way the model writes a conversation."""

    def __init__(self, tokenizer):
        self.tokenizer = tokenizer

    def prompt(self, one: dict) -> str:
        return self.tokenizer.apply_chat_template(
            [{"role": "user", "content": one["question"]}], tokenize=False, add_generation_prompt=True
        )

    def whole(self, one: dict) -> str:
        return self.prompt(one) + one["answer"]

    def fits(self, one: dict) -> bool:
        return bool(one["question"] and one["answer"]) and len(self.tokenizer(self.whole(one))["input_ids"]) < LONGEST


def hidden(folder: Path, texts: Texts) -> dict[str, list[dict]]:
    """The hidden questions: the same for every model and every seed."""
    asked = {}
    for part, (learn, ask) in sources(folder).items():
        known = {one["question"] for one in learn}
        pool = [one for one in ask if one["question"] not in known]
        random.Random(f"ask/{part}").shuffle(pool)  # noqa: S311
        asked[part] = _first(pool, ASK, texts)
    return asked


def _first(pool: list[dict], count: int, texts: Texts) -> list[dict]:
    found: dict[str, dict] = {}
    for one in pool:
        if len(found) == count:
            return list(found.values())
        if one["question"] not in found and texts.fits(one):
            found[one["question"]] = one
    raise ValueError(f"only {len(found)} of {count} examples")


def lessons(folder: Path, texts: Texts, seed: int) -> dict[str, list[str]]:
    """What is learned from. Another seed takes other examples."""
    chosen = {}
    for part, (learn, _) in sources(folder).items():
        random.Random(f"learn/{seed}/{part}").shuffle(learn)  # noqa: S311
        chosen[part] = [texts.whole(one) for one in _first(learn, LEARN, texts)]
    return chosen


# --- training and scoring ---


def engine(folder: Path, lines: list[str], steps: int, seed: int) -> Engine:
    base = {path.name: _sha(path) for path in (folder / "base").iterdir()}
    job = Job(
        base=base,
        data="0" * 64,
        examples=len(lines),
        targets=TARGETS,
        shards=1,
        rounds=ROUNDS,
        steps=steps // ROUNDS,
        batch=BATCH,
        length=LONGEST,
        lr_e6=1000,
        seed=seed,
    )
    one = Engine(job, folder / "base", lines, "cpu", less_memory=True)
    # Of the ways to save memory only the small layers are used, and as they are: quick() works with 16 bits anyway, so turning
    # them into 32 first would cost time and change nothing.
    one.model.gradient_checkpointing_disable()
    one.model.config.use_cache = True
    for module in one.model.modules():
        if type(module) is memory.Linear:
            module.__class__ = torch.nn.Linear
    return one


def quick():
    """Half precision, which this processor is about twice as fast with. The add-ons themselves stay in full precision.

    Without the cache: it keeps the converted weights until the block ends, and training would go on with the ones from before."""
    return torch.autocast("cpu", dtype=torch.bfloat16, cache_enabled=False)


def train(folder: Path, name: str, lines: list[str], steps: int, seed: int) -> None:
    path = folder / "add-ons" / f"{name}-{seed}.safetensors"
    if path.exists():
        return
    path.parent.mkdir(exist_ok=True)
    began, one = time.monotonic(), engine(folder, lines, steps, seed)
    state, seen = one.adapter(), []
    half, losses = path.with_suffix(".unfinished"), path.with_suffix(".losses")
    if losses.exists():  # a run that was stopped goes on after its last whole round, as if nothing had been
        seen = json.loads(losses.read_text())
        state = read(half.read_bytes(), state)
    with quick():
        for round_ in range(len(seen) * ROUNDS // steps + 1, ROUNDS + 1):
            state = one.train(state, round_, 0, lambda step, loss: seen.append(loss))
            losses.unlink(missing_ok=True)
            half.write_bytes(dump(state))
            losses.write_text(json.dumps(seen))
    first, last = statistics.mean(seen[:10]), statistics.mean(seen[-10:])
    print(f"{name} {seed}: {steps} steps, loss {first:.3f} to {last:.3f}, {time.monotonic() - began:.0f} s", flush=True)
    if last >= first:
        raise SystemExit("this add-on learned nothing, so there is nothing to compare")
    path.write_bytes(dump(state))
    half.unlink()
    losses.unlink()


@torch.no_grad()
def answer_losses(one: Engine, texts: Texts, asked: list[dict], answers: list[str], size: int = 16) -> list[float]:
    """The loss of each answer after its question, added up over its tokens."""
    rows = []
    for item, answer in zip(asked, answers, strict=True):
        prompt = texts.prompt(item)
        coded = texts.tokenizer(prompt + answer, return_offsets_mapping=True)
        rows.append((coded["input_ids"], [start >= len(prompt) for start, _ in coded["offset_mapping"]]))
    order = sorted(range(len(rows)), key=lambda at: len(rows[at][0]))
    found = [0.0] * len(rows)
    for begin in range(0, len(order), size):
        picks = order[begin : begin + size]
        width = max(len(rows[at][0]) for at in picks)
        ids = torch.tensor([rows[at][0] + [0] * (width - len(rows[at][0])) for at in picks])
        counts = torch.tensor([rows[at][1] + [False] * (width - len(rows[at][1])) for at in picks])
        seen = torch.tensor([[1] * len(rows[at][0]) + [0] * (width - len(rows[at][0])) for at in picks])
        logits = one.model(input_ids=ids, attention_mask=seen).logits[:, :-1].float()
        losses = torch.nn.functional.cross_entropy(logits.transpose(1, 2), ids[:, 1:], reduction="none") * counts[:, 1:]
        for at, loss in zip(picks, losses.sum(1).tolist(), strict=True):
            found[at] = loss
    return found


@torch.no_grad()
def written(one: Engine, texts: Texts, asked: list[dict], size: int = 50) -> list[str]:
    tokenizer = texts.tokenizer
    order = sorted(range(len(asked)), key=lambda at: len(asked[at]["question"]))
    found = [""] * len(asked)
    for begin in range(0, len(order), size):
        picks = order[begin : begin + size]
        batch = tokenizer([texts.prompt(asked[at]) for at in picks], return_tensors="pt", padding=True, padding_side="left")
        out = one.model.generate(**batch, max_new_tokens=128, do_sample=False, pad_token_id=tokenizer.pad_token_id)
        for at, text in zip(picks, tokenizer.batch_decode(out[:, batch["input_ids"].shape[1] :], skip_special_tokens=True), strict=True):
            found[at] = text
    return found


def _plain(sql: str) -> str:
    return re.sub(r"\s+", " ", re.sub(r"\s*([(),;=<>])\s*", r"\1", sql.strip().rstrip(";"))).lower().replace('"', "'")


def score(one: Engine, texts: Texts, part: str, asked: list[dict]) -> list[dict]:
    """For each question the loss of the right answer for each of its characters, and whether the model gets it right."""
    one.model.eval()
    with quick():
        losses = answer_losses(one, texts, asked, [item["answer"] for item in asked])
        rows = [{"loss": loss, "characters": len(item["answer"])} for loss, item in zip(losses, asked, strict=True)]
        if part == "science":  # which of the choices the model finds likeliest, for each character
            flat = [(at, choice) for at, item in enumerate(asked) for choice in item["choices"]]
            scores = answer_losses(one, texts, [asked[at] for at, _ in flat], [choice for _, choice in flat], 32)
            ranked: dict[int, list[float]] = {}
            for (at, choice), loss in zip(flat, scores, strict=True):
                ranked.setdefault(at, []).append(loss / len(choice))
            for at, row in enumerate(rows):
                row["right"] = ranked[at].index(min(ranked[at])) == asked[at]["right"]
        elif part in ("maths", "databases"):
            for row, item, text in zip(rows, asked, written(one, texts, asked), strict=True):
                if part == "maths":  # the last number that was written
                    numbers = re.findall(r"-?\d+(?:\.\d+)?", text.replace(",", ""))
                    row["right"] = bool(numbers) and float(numbers[-1]) == float(item["right"])
                else:  # the same query, apart from spaces and capitals
                    row["right"] = _plain(text) == _plain(item["right"])
    return rows


def scored(folder: Path, name: str, add_on: str | None, seed: int, parts: list[str], asked: dict[str, list[dict]]) -> dict[str, list[dict]]:
    path = folder / "scores" / f"{name}-{seed}.json"
    path.parent.mkdir(exist_ok=True)
    known = json.loads(path.read_text()) if path.exists() else {}
    if missing := [part for part in parts if part not in known]:
        began, one = time.monotonic(), engine(folder, ["x"], ROUNDS, seed)
        if add_on:
            one.use(read((folder / "add-ons" / f"{add_on}-{seed}.safetensors").read_bytes(), one.adapter()))
        for part in missing:  # a new add-on changes nothing, so without one this is the untrained model
            known[part] = score(one, Texts(one.tokenizer), part, asked[part])
            path.write_text(json.dumps(known))
        print(f"scored {name} {seed} on {', '.join(missing)}, {time.monotonic() - began:.0f} s", flush=True)
    return known


def run(folder: Path, seeds: list[int]) -> None:
    texts = Texts(engine(folder, ["x"], ROUNDS, 0).tokenizer)
    asked = hidden(folder, texts)
    (folder / "questions.json").write_text(json.dumps({part: [one["question"] for one in items] for part, items in asked.items()}))
    scored(folder, "untrained", None, 0, PARTS, asked)
    for seed in seeds:
        learn = lessons(folder, texts, seed)
        train(folder, "one", [line for part in PARTS for line in learn[part]], STEPS, seed)
        for part in PARTS:
            train(folder, part, learn[part], STEPS // len(PARTS), seed)
        scored(folder, "one", "one", seed, PARTS, asked)
        for part in PARTS:
            scored(folder, part, part, seed, [part], asked)


def choose(folder: Path, seeds: list[int], picks: Path) -> None:
    """Condition 4: *picks* names, for each part, the expert that the hub's own choice sends each question to."""
    chosen = json.loads(picks.read_text())
    asked = hidden(folder, Texts(engine(folder, ["x"], ROUNDS, 0).tokenizer))
    for seed in seeds:
        result = {}
        for part in PARTS:
            rows = list(scored(folder, part, part, seed, [part], asked)[part])
            for other in set(chosen[part]) - {part}:
                at = [index for index, pick in enumerate(chosen[part]) if pick == other]
                one = engine(folder, ["x"], ROUNDS, seed)
                one.use(read((folder / "add-ons" / f"{other}-{seed}.safetensors").read_bytes(), one.adapter()))
                for index, row in zip(at, score(one, Texts(one.tokenizer), part, [asked[part][index] for index in at]), strict=True):
                    rows[index] = row
            result[part] = rows
        (folder / "scores" / f"chosen-{seed}.json").write_text(json.dumps(result))


# --- the result ---


def loss(rows: list[dict]) -> float:
    return sum(row["loss"] for row in rows) / sum(row["characters"] for row in rows)


def right(rows: list[dict]) -> float:
    return statistics.mean(row["right"] for row in rows)


def spread(*groups: list[float]) -> float:
    """How much the seeds differ among themselves: the largest distance between two seeds of the same kind of model."""
    return max(max(group) - min(group) for group in groups)


def verdict(one: dict[str, list[float]], many: dict[str, list[float]], sign: int) -> dict:
    """The rule of docs/experts.md. *sign* is 1 when more is better and -1 when less is."""
    seeds = range(len(next(iter(one.values()))))
    left, middle = ([statistics.mean(group[part][seed] for part in one) for seed in seeds] for group in (one, many))
    gain = sign * (statistics.mean(middle) - statistics.mean(left))
    parts = {part: (sign * (statistics.mean(many[part]) - statistics.mean(one[part])), spread(one[part], many[part])) for part in one}
    return {
        "gain": gain,
        "spread": spread(left, middle),
        "better": gain > spread(left, middle),
        "parts": parts,
        "clearly_worse": [part for part, (difference, apart) in parts.items() if difference < -apart],
    }


def report(folder: Path, seeds: list[int]) -> None:
    def load(name: str, seed: int) -> dict:
        return json.loads((folder / "scores" / f"{name}-{seed}.json").read_text())

    kinds = {
        "one": [load("one", seed) for seed in seeds],
        "right expert": [{part: load(part, seed)[part] for part in PARTS} for seed in seeds],
    }
    if (folder / "scores" / f"chosen-{seeds[0]}.json").exists():
        kinds["chosen expert"] = [load("chosen", seed) for seed in seeds]
    before = load("untrained", 0)
    answered = [part for part in PARTS if "right" in before[part][0]]
    print("untrained", {part: round(loss(before[part]), 4) for part in PARTS}, {part: right(before[part]) for part in answered})
    values = {}
    for kind, runs in kinds.items():
        values[kind] = (
            {part: [loss(one[part]) for one in runs] for part in PARTS},
            {part: [right(one[part]) for one in runs] for part in answered},
        )
        for measure in values[kind]:
            for part, numbers in measure.items():
                print(f"{kind:14} {part:10} {statistics.mean(numbers):.4f}  ({', '.join(f'{number:.4f}' for number in numbers)})")
    for kind in list(kinds)[1:]:
        by_loss, by_right = (verdict(values["one"][at], values[kind][at], sign) for at, sign in ((0, -1), (1, 1)))
        helps = by_loss["better"] and not by_loss["clearly_worse"] and by_right["gain"] >= -by_right["spread"]
        print(json.dumps({"compared": kind, "helps": helps, "loss": by_loss, "right": by_right}, indent=1))


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("folder", type=Path)
    parser.add_argument("what", choices=["fetch", "run", "choose", "report"])
    parser.add_argument("--model", choices=MODELS, default="135M", help="which model to fetch; every model needs its own folder")
    parser.add_argument("--seeds", type=int, nargs="+", default=[1, 2, 3])
    parser.add_argument("--picks", type=Path)
    asked = parser.parse_args()
    if asked.what == "fetch":
        fetch(asked.folder, asked.model)
    elif asked.what == "run":
        run(asked.folder, asked.seeds)
    elif asked.what == "choose":
        choose(asked.folder, asked.seeds, asked.picks)
    else:
        report(asked.folder, asked.seeds)


if __name__ == "__main__":
    main()
