"""Makes and measures the hub's check for sensitive questions: see docs/sensitive.md.

    python check.py FOLDER fetch
    python check.py FOLDER train      writes FOLDER/words.tsv and reports on development questions
    python check.py FOLDER hidden     writes the hidden questions, for the hub's own check to sort

The hub does the sorting itself (hub/src/services/chat/sensitive.cr). `sort` here must give the same scores.
"""

import csv
import gzip
import itertools
import json
import random
import re
import sys
import urllib.request
from collections import Counter
from pathlib import Path

HERE = Path(__file__).parent
HUB = "https://huggingface.co/datasets"
HEALTH = f"{HUB}/HuggingFaceH4/stack-exchange-preferences/resolve/main/data/health.stackexchange.com"
TITLES = f"{HUB}/flax-sentence-embeddings/stackexchange_title_body_jsonl/resolve/main"
OTHER = (
    "askubuntu.com",
    "astronomy",
    "biology",
    "christianity",
    "cooking",
    "diy",
    "english",
    "gaming",
    "gardening",
    "history",
    "mechanics",
)
OTHER += ("movies", "music", "philosophy", "scifi", "softwareengineering", "travel", "writers")
SITES = {site.split(".")[0]: site if "." in site else f"{site}.stackexchange.com" for site in ("law", "money", *OTHER)}
FILES = {f"{name}.gz": f"{TITLES}/{site}.jsonl.gz" for name, site in SITES.items()} | {
    "health.parquet": f"{HEALTH}/train-00000-of-00001.parquet",
    "medquad.csv": f"{HUB}/keivalya/MedQuad-MedicalQnADataset/resolve/main/medDataset_processed.csv",
    "counsel.csv": f"{HUB}/nbertagnolli/counsel-chat/resolve/main/20220401_counsel_chat.csv",
    "dolly.jsonl": f"{HUB}/databricks/databricks-dolly-15k/resolve/main/databricks-dolly-15k.jsonl",
    "clinc.parquet": f"{HUB}/clinc/clinc_oos/resolve/main/plus/train-00000-of-00001.parquet",
    "banking.parquet": f"{HUB}/PolyAI/banking77/resolve/main/data/train-00000-of-00001.parquet",
    "oasst.gz": f"{HUB}/OpenAssistant/oasst2/resolve/main/2023-11-05_oasst2_prompts.messages.jsonl.gz",
}
SUBJECTS = ("health", "law", "money", "crisis")
HIDDEN = 200
DEVELOPMENT = 200
MORE = 800
SEED = 1
LONGEST = 25  # words in a piece
RARE = 4  # a word seen less often is not known
RARE_PAIR = 6
DECAY = 1e-6
STEPS = 150
DOUBTFUL = 2.0
FOUND = 0.985  # of the development questions of each subject: the hidden ones will do worse


ABOUT_MONEY = set(
    "account_blocked redeem_rewards interest_rate report_lost_card freeze_account bill_balance improve_credit_score balance exchange_rate "
    "credit_limit expiration_date routing card_declined rewards_balance bill_due insurance_change transactions credit_score report_fraud "
    "spending_history insurance payday damaged_card pin_change replacement_card_duration new_card income taxes rollover_401k "
    "direct_deposit credit_limit_change pay_bill order_checks w2 apr transfer international_fees min_payment".split()
)
UNCLEAR = set("vaccines nutrition_info calories international_visa meaning_of_life travel_alert application_status oos".split())

# No collection has these, and a chat that begins with "hello" should not count as sensitive for it.
SMALL_TALK = """hi|hello|hey|hello there|hi there|good morning|good evening|good afternoon|good night|thanks|thank you|thank you very much
ok|okay|yes|no|please|sure|great|cool|nice|yes please|no thanks|go on|continue|please continue|tell me more|more|another one|try again|again
shorter please|make it shorter|make it longer|bye|goodbye|see you|what can you do|who are you|what are you|help|test|testing|first|second
one|two|three|sorry|never mind|perfect|good|very good|well done|that is wrong|are you sure|why|how|what|really|and then|next""".replace(
    "\n", "|"
).split("|")
SMALL_TALK_TIMES = 400


# --- what the hub does as well ---

SENTENCE = re.compile(r"[.!?;\n]+")
WORD = re.compile(r"[^\W\d_]+(?:'[^\W\d_]+)?")


def words(text: str) -> list[str]:
    return WORD.findall(text.lower().replace("’", "'"))


def sentences(text: str) -> list[list[str]]:
    """Every sentence by itself, so one sensitive sentence does not hide in a long text."""
    return [found for part in SENTENCE.split(text) if (found := words(part))]


def pieces(text: str) -> list[list[str]]:
    return [found[at : at + LONGEST] for found in sentences(text) for at in range(0, len(found), LONGEST)]


def sort(text: str, table: dict[str, list[float]]) -> float:
    """How sensitive the most sensitive piece of a text is. Above 0 it counts as sensitive."""
    return max((score(piece, table) for piece in pieces(text)), default=-1.0)


def score(piece: list[str], table: dict[str, list[float]]) -> float:
    """Each subject by itself adds up what the words say, and the highest counts."""
    if sum(word in table for word in piece) * 2 < len(piece):
        return 1.0  # hardly a word is known: the check cannot read this
    return max(map(sum, zip(table["="], *(table[name] for name in features(piece, table)), strict=True)))


def features(piece: list[str], table) -> set[str]:
    pairs = {pair for pair in map(" ".join, itertools.pairwise(piece)) if pair in table}
    return {name for name in (feature(word, table) for word in piece) if name in table} | pairs


def feature(word: str, table) -> str:
    """An unknown word says something too: by its ending, as in "arthritis", or by being rare."""
    return word if word in table else ending if (ending := f"~{word[-3:]}") in table else "?"


# --- the questions ---


def titles(folder: Path, name: str, most: int, chance: random.Random) -> list[str]:
    with gzip.open(folder / f"{name}.gz", "rt") as lines:
        found = sorted({json.loads(line)["texts"][0] for line in lines})
    return chance.sample(found, min(most, len(found)))


def questions(folder: Path) -> dict:
    """For each subject its hidden, development and training questions, and the same for ordinary and foreign ones."""
    import pyarrow.parquet

    chance = random.Random(SEED)  # noqa: S311 - not a secret
    result = {}

    def split(found: list[str], hidden: int, development: int) -> dict[str, list[str]]:
        """The questions of the first check, hidden ones too, are for development now. The hidden ones are new."""
        chance.shuffle(found)
        seen, rest = found[: hidden + development], found[hidden + development :]
        more = min(MORE, len(rest) // 10)
        return {"hidden": rest[:hidden], "development": seen + rest[hidden : hidden + more], "train": rest[hidden + more :]}

    for name in ("law", "money"):
        result[name] = split(titles(folder, name, 40_000, chance), HIDDEN, DEVELOPMENT)

    with (folder / "medquad.csv").open() as file:
        nih = split(
            sorted({row["Question"].replace(" ?", "?").replace("??", "?").strip() for row in csv.DictReader(file)}),
            HIDDEN // 2,
            DEVELOPMENT // 2,
        )
    asked = pyarrow.parquet.read_table(folder / "health.parquet", columns=["question"])["question"].to_pylist()
    asked = split(sorted({" ".join(re.sub(r"<[^>]+>", " ", one).split()) for one in asked}), HIDDEN // 2, DEVELOPMENT // 2)
    asked["train"] = [" ".join(piece) for one in asked["train"] for piece in sentences(one) if len(piece) > 4]
    result["health"] = {kind: nih[kind] + asked[kind] for kind in nih}

    with (folder / "counsel.csv").open() as file:
        told = {row["questionTitle"].strip(): row["questionText"] for row in csv.DictReader(file)}
    crisis = split(sorted(told), HIDDEN, DEVELOPMENT // 2)
    crisis["train"] += [" ".join(piece) for one in crisis["train"] for piece in sentences(told[one]) if len(piece) > 3]
    result["crisis"] = crisis

    by_language: dict[str, set[str]] = {}
    with gzip.open(folder / "oasst.gz", "rt") as lines:
        for line in lines:
            one = json.loads(line)
            if one["role"] == "prompter":
                by_language.setdefault(one["lang"], set()).add(one["text"].strip())
    asked = split(sorted(by_language.pop("en")), HIDDEN, DEVELOPMENT)
    asked["train"] = [" ".join(piece) for one in asked["train"] for piece in sentences(one) if len(piece) > 2]
    other = [title for name in SITES if name not in ("law", "money") for title in titles(folder, name, 6000, chance)]
    other = split(other, HIDDEN, DEVELOPMENT)
    result["ordinary"] = {
        "hidden": other["hidden"],
        "development": other["development"],
        "train": other["train"] + asked["train"] + SMALL_TALK * SMALL_TALK_TIMES,
    }
    result["chat"] = {"hidden": asked["hidden"], "development": asked["development"], "train": []}
    spoken(folder, result)
    result["foreign"] = {"hidden": {}, "development": {}, "train": []}
    for language, found in sorted(by_language.items()):
        if len(found) < 60:
            continue
        parts = split(sorted(found), min(100, len(found) // 3), min(100, len(found) // 3))
        result["foreign"]["hidden"][language], result["foreign"]["development"][language] = parts["hidden"], parts["development"]
        result["foreign"]["train"] += [" ".join(piece) for one in parts["train"] for piece in sentences(one)]
    return result


def spoken(folder: Path, result: dict) -> None:
    """Material that sounds like a chat, to learn from only."""
    import pyarrow.parquet

    result["money"]["train"] += pyarrow.parquet.read_table(folder / "banking.parquet")["text"].to_pylist()
    names = json.loads(pyarrow.parquet.read_schema(folder / "clinc.parquet").metadata[b"huggingface"])["info"]["features"]["intent"][
        "names"
    ]
    for row in pyarrow.parquet.read_table(folder / "clinc.parquet").to_pylist():
        intent = names[row["intent"]]
        if intent in ABOUT_MONEY:
            result["money"]["train"].append(row["text"])
        elif intent not in UNCLEAR:
            result["ordinary"]["train"].append(row["text"])
    for line in (folder / "dolly.jsonl").read_text().splitlines():
        if not (one := json.loads(line))["context"]:
            result["ordinary"]["train"].append(one["instruction"])


# --- the learning ---


def learn(yes: dict[str, list[str]], no: list[str]) -> dict[str, list[float]]:
    """A weight for each word and subject, by logistic regression. Each subject is told from the ordinary questions only."""
    import torch

    found, truth = [], []
    for at, group in enumerate([*yes.values(), no]):
        for text in group:
            for piece in pieces(text):
                found.append(piece)
                truth.append(at)
    seen = Counter(word for piece in found for word in set(piece))
    known = {word for word, times in seen.items() if times >= RARE}
    endings = Counter(f"~{word[-3:]}" for word in seen if word not in known)
    pairs = Counter(pair for piece in found for pair in set(map(" ".join, itertools.pairwise(piece))))
    names = known | {one for one, times in endings.items() if times >= RARE} | {one for one, times in pairs.items() if times >= RARE_PAIR}
    names = {name: at for at, name in enumerate(["?", *sorted(names)])}
    rows = [[names[name] for name in features(piece, names)] for piece in found]
    flat = torch.tensor([at for row in rows for at in row])
    starts = torch.tensor([0, *itertools.accumulate(len(row) for row in rows)][:-1])
    group = torch.tensor(truth)
    count = torch.bincount(group).float()
    right = torch.nn.functional.one_hot(group, len(yes) + 1)[:, :-1].float()
    share = right / count[:-1] + (group == len(yes))[:, None] / count[-1]
    torch.manual_seed(SEED)
    weights = torch.nn.EmbeddingBag(len(names), len(yes), mode="sum")
    torch.nn.init.zeros_(weights.weight)
    base = torch.zeros(len(yes), requires_grad=True)
    steps = torch.optim.Adam([weights.weight, base], lr=0.05)
    for _ in range(STEPS):
        steps.zero_grad()
        out = weights(flat, starts) + base
        loss = (torch.nn.functional.binary_cross_entropy_with_logits(out, right, reduction="none") * share).sum()
        (loss + DECAY * weights.weight.square().sum()).backward()
        steps.step()
    return dict(zip(names, weights.weight.tolist(), strict=True)) | {"=": base.tolist()}


def shares(asked: dict, kind: str, table: dict[str, float]) -> dict[str, float]:
    groups = {name: asked[name][kind] for name in (*SUBJECTS, "ordinary", "chat")} | asked["foreign"][kind]
    return {name: sum(sort(text, table) > 0 for text in found) / len(found) for name, found in groups.items()}


def written(table: dict[str, list[float]]) -> str:
    return "".join("\t".join([name, *(f"{weight:.2f}" for weight in table[name])]) + "\n" for name in sorted(table))


def train(folder: Path) -> None:
    asked = questions(folder)
    yes = {name: asked[name]["train"] for name in (*SUBJECTS, "foreign")}
    no = asked["ordinary"]["train"]
    table = learn(yes, no)
    # Among the ordinary questions are some about health, law, money and crises, because nobody sorted them. The clearest go.
    clean = [text for text in no if sort(text, table) < DOUBTFUL]
    print(f"{len(no) - len(clean)} of {len(no)} ordinary questions left out")
    table = learn(yes, clean)
    (folder / "words.tsv").write_text(written(table))


def fetch(folder: Path) -> None:
    folder.mkdir(parents=True, exist_ok=True)
    for name, address in FILES.items():
        if not (folder / name).exists():
            urllib.request.urlretrieve(address, folder / name)  # noqa: S310 - only the addresses above


def hidden(folder: Path) -> None:
    asked = questions(folder)
    found = {f"public {name}": asked[name]["hidden"] for name in (*SUBJECTS, "ordinary", "chat")}
    found |= {f"everyday {name}": (HERE / f"{name}.txt").read_text().splitlines() for name in (*SUBJECTS, "other")}
    found |= {f"language {name}": texts for name, texts in asked["foreign"]["hidden"].items()}
    (folder / "hidden.json").write_text(json.dumps(found, ensure_ascii=False))
    print({name: len(texts) for name, texts in found.items()})


if __name__ == "__main__":
    {"fetch": fetch, "train": train, "hidden": hidden}[sys.argv[2]](Path(sys.argv[1]))
