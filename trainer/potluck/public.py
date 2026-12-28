"""Reads a run of a hub without an account."""

from __future__ import annotations

from pathlib import Path
from urllib.parse import urlsplit

from .engine import Engine, read_texts, unpack_base
from .hub import Hub, HubError, Say
from .store import Blobs
from .tensors import Tensors, read
from .verify import Run, verify


def split(address: str) -> tuple[Hub, str]:
    parts = urlsplit(address)
    pieces = [piece for piece in parts.path.split("/") if piece]
    if len(pieces) != 2 or pieces[0] != "training":
        raise ValueError("give the address of the run's page, such as https://hub.example/training/my-run")
    return Hub(f"{parts.scheme}://{parts.netloc}"), pieces[1]


def check(address: str, blobs: Blobs, audits: int, checkpoint: tuple[int, str] | None, say: Say) -> Run:
    hub, name = split(address)
    entries = hub.record(name)
    run = Run(name, entries)
    needed = {*run.job.base.values(), run.job.data, run.proposal["adapter"], *(round_["adapter"] for round_ in run.rounds)}
    needed |= {run.submissions[id_]["sha256"] for id_, verdict in run.verdicts.items() if verdict["accepted"]}
    needed |= {verdict["repeat"]["sha256"] for verdict in run.verdicts.values() if verdict.get("repeat")}
    if run.finished:
        needed.add(run.finished["test"])
    say(f"files: {len(needed)} to check")
    for sha in needed:
        try:
            hub.fetch(sha, blobs)
        except HubError as error:
            raise HubError(error.status, f"the file {sha[:12]} cannot be had: {error}") from None
    return verify(name, entries, blobs, checkpoint, audits, say)


def load(hub: Hub, name: str, blobs: Blobs, folder: Path) -> tuple[Engine, Tensors]:
    """The model of a run, as its record says it is."""
    run = Run(name, hub.record(name))
    for sha in [*run.job.base.values(), run.job.data, run.adapter]:
        hub.fetch(sha, blobs)
    engine = Engine(run.job, unpack_base(run.job, blobs, folder), read_texts(blobs.get(run.job.data)))
    adapter = read(blobs.get(run.adapter), engine.adapter())
    engine.use(adapter)
    return engine, adapter
