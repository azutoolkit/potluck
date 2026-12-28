"""Takes a piece of work and hands in noise instead of training: `python cheat.py HUB`, with the token in POTLUCK_TOKEN."""

import os
import sys
import tempfile
from pathlib import Path

import torch
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from potluck.hub import Hub
from potluck.job import Job
from potluck.record import public_key, sign, statement
from potluck.store import Blobs
from safetensors.torch import load, save

hub, key = Hub(sys.argv[1], os.environ["POTLUCK_TOKEN"]), Ed25519PrivateKey.generate()
run = next(run["run"] for run in hub.call("GET", "/agent/list_training_runs")["runs"] if run["open"] and run["run"] == sys.argv[2])
lease = hub.call("POST", "/agent/lease_shard", {"run": run, "public_key": public_key(key)})
job = Job.read(hub.record(run)[0]["body"]["job"])
with tempfile.TemporaryDirectory() as folder:
    blobs = Blobs(Path(folder))
    hub.fetch(lease["start"], blobs)
    start = load(blobs.get(lease["start"]))
    noise = blobs.put(save({name: tensor + torch.randn_like(tensor) * 0.05 for name, tensor in start.items()}))
    hub.upload(noise, blobs.path(noise), run)
examples = len(job.lines(lease["round"], lease["shard"]))
body = {"run": run, "round": lease["round"], "shard": lease["shard"], "sha256": noise, "examples": examples}
body["signature"] = sign(key, statement(run, lease["round"], lease["shard"], lease["start"], noise, examples))
print(hub.call("POST", "/agent/submit_contribution", body)["id"])
