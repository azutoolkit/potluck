"""Checks a public training run from its files alone. Trust nobody: repeat it."""

from __future__ import annotations

import random
import tempfile
from collections.abc import Callable
from pathlib import Path

from .engine import Engine, read_texts, unpack_base
from .job import Job
from .judge import AUDIT_MATCH, e6, shares
from .onefile import one_file
from .record import RecordError, check_chain, sha256, signed_by, statement
from .store import Blobs
from .tensors import add_scaled, cosine, dump, norm, read, subtract

LOSS_TOLERANCE = 0.01  # another computer rounds differently


def commitment(salt: str, test_sha: str) -> str:
    """Published when a run starts, so that the hidden test cannot be changed later."""
    return sha256(f"{salt}:{test_sha}".encode())


def _need(condition: bool, problem: str) -> None:
    if not condition:
        raise RecordError(problem)


class Run:
    """The record read back into rounds, with every rule about its order checked."""

    def __init__(self, chain: str, entries: list[dict]):
        check_chain(entries, chain)
        self.chain = chain
        self.rounds: list[dict] = []
        self.submissions: dict[str, dict] = {}
        self.verdicts: dict[str, dict] = {}
        self.finished: dict | None = None
        _need(
            bool(entries) and entries[0]["kind"] == "run.proposed",
            "the record does not begin with a proposal",
        )
        self.proposal = entries[0]["body"]
        self.job = Job.read(self.proposal["job"])
        self.approved = False
        current: dict | None = None
        adapter = self.proposal["adapter"]
        for entry in entries[1:]:
            kind, body, where = entry["kind"], entry["body"], f"entry {entry['seq']}"
            if kind == "run.proposed":
                raise RecordError(f"{where}: a second proposal")
            elif kind == "run.approved":
                _need(
                    body["by"] != self.proposal["proposer"],
                    f"{where}: approved by the person who proposed it",
                )
                self.approved = True
            elif kind == "round.opened":
                _need(self.approved, f"{where}: a round before the approval")
                _need(current is None and body["round"] == len(self.rounds) + 1, f"{where}: rounds out of order")
                _need(body["start"] == adapter, f"{where}: the round starts from another adapter")
                current = {"round": body["round"], "start": adapter, "ids": []}
            elif kind == "contribution.submitted":
                _need(current is not None and body["round"] == current["round"], f"{where}: outside its round")
                _need(body["id"] not in self.submissions, f"{where}: the same contribution twice")
                self.submissions[body["id"]] = body
                current["ids"].append(body["id"])
            elif kind == "contribution.judged":
                _need(current is not None and body["id"] in current["ids"], f"{where}: judged outside its round")
                _need(body["id"] not in self.verdicts, f"{where}: judged twice")
                self.verdicts[body["id"]] = body
            elif kind == "round.closed":
                _need(
                    current is not None and body["round"] == current["round"],
                    f"{where}: no such round is open",
                )
                _need(
                    all(id_ in self.verdicts for id_ in current["ids"]),
                    f"{where}: a contribution was not judged",
                )
                self.rounds.append({**current, **body})
                adapter, current = body["adapter"], None
            elif kind == "run.finished":
                _need(current is None and body["adapter"] == adapter, f"{where}: finished with another adapter")
                self.finished = body
        self.adapter = adapter


def verify(
    chain: str,
    entries: list[dict],
    blobs: Blobs,
    checkpoint: tuple[int, str] | None = None,
    audits: int = 0,
    say: Callable[[str], None] = lambda line: None,
    on: str | None = None,
) -> Run:
    """Raises RecordError (or an error of a file) at the first thing that is wrong."""
    run = Run(chain, entries)
    say(f"chain: {len(entries)} entries, none changed")
    if checkpoint:
        seq, sha = checkpoint
        _need(len(entries) >= seq and entries[seq - 1]["hash"] == sha, "the record differs from the checkpoint")
        say(f"checkpoint: entry {seq} matches")
    job = run.job

    with tempfile.TemporaryDirectory() as folder:
        texts = read_texts(blobs.get(job.data))
        engine = Engine(job, unpack_base(job, blobs, Path(folder)), texts, on)
        like = engine.adapter()

        repeats = 0
        for round_ in run.rounds:
            number, start = round_["round"], read(blobs.get(round_["start"]), like)
            accepted = []
            for id_ in round_["ids"]:
                body, verdict = run.submissions[id_], run.verdicts[id_]
                if not verdict["accepted"]:
                    _need(verdict["scale_e6"] == 0, f"{id_} was rejected but counted")
                    continue
                said = statement(chain, number, body["shard"], round_["start"], body["sha256"], body["examples"])
                _need(signed_by(body["key"], body["signature"], said), f"{id_} has a wrong signature")
                _need(body["examples"] == len(job.lines(number, body["shard"])), f"{id_} claims other work")
                if repeat := verdict.get("repeat"):
                    _need(bool(verdict["audited"]) and repeat["by"] != body["contributor"], f"{id_} was repeated by who handed it in")
                    change, again = (subtract(read(blobs.get(sha), like), start) for sha in (body["sha256"], repeat["sha256"]))
                    _need(cosine(change, again) >= AUDIT_MATCH, f"{id_} is not what came out when it was repeated")
                    repeats += 1
                accepted.append((body, verdict))
            _need(
                len({body["shard"] for body, _ in accepted}) == len(accepted),
                f"round {number} counts a shard twice",
            )

            if round_["kept"]:
                _need(bool(accepted), f"round {number} changed the model without a contribution")
                due = shares(job, [(body["id"], body["contributor"], body["examples"]) for body, _ in accepted])
                parts = []
                for body, verdict in accepted:
                    _need(
                        verdict["scale_e6"] == due[body["id"]],
                        f"{body['id']} counts for more or less than its share",
                    )
                    change = subtract(read(blobs.get(body["sha256"]), like), start)
                    _need(norm(change) <= job.clip_e3 / 1000, f"{body['id']} is larger than allowed")
                    parts.append((verdict["scale_e6"], change))
                _need(
                    sha256(dump(add_scaled(start, parts))) == round_["adapter"],
                    f"round {number} was not merged as said",
                )
            else:
                _need(round_["adapter"] == round_["start"], f"round {number} was dropped but changed the model")
        say(f"merges: {len(run.rounds)} rounds repeated, every file matches")
        if repeats:
            say(f"repeats: {repeats} pieces were done again by other maintainers, and their files match")

        if run.finished:
            test_sha, salt = run.finished["test"], run.finished["salt"]
            _need(commitment(salt, test_sha) == run.proposal["test_commitment"], "the hidden test was exchanged")
            hidden = read_texts(blobs.get(test_sha))
            _need(not set(hidden) & set(texts), "the hidden test was part of the training data")
            for round_ in run.rounds:
                loss = engine.loss(read(blobs.get(round_["adapter"]), like), hidden)
                near = abs(e6(loss) - round_["after_e6"]) <= LOSS_TOLERANCE * round_["after_e6"]
                _need(near or not round_["kept"], f"round {round_['round']} has another quality than it says")
            say("quality: the hidden test was not exchanged, and gives the same results")
            if file := run.finished.get("file"):
                adapter = read(blobs.get(run.adapter), like)
                with tempfile.TemporaryDirectory() as place:
                    mine = one_file(Blobs(Path(place) / "files"), job, unpack_base(job, blobs, Path(folder)), adapter, chain)
                _need(mine == file, "the file for chats is not the model that was trained")
                say("file for chats: made again, the same")
        else:
            say("quality: the run is still going, its test is published at the end")

        counted = [id_ for id_, verdict in run.verdicts.items() if verdict["accepted"]]
        for id_ in random.SystemRandom().sample(counted, min(audits, len(counted))):
            body = run.submissions[id_]
            start = read(blobs.get(run.rounds[body["round"] - 1]["start"]), like)
            mine = subtract(engine.train(start, body["round"], body["shard"]), start)
            match = cosine(mine, subtract(read(blobs.get(body["sha256"]), like), start))
            _need(match >= AUDIT_MATCH, f"{id_} is not the work it says (match {match:.3f})")
            say(f"audit: {id_} done again, match {match:.4f}")
    return run
