"""The process that trains: `python -I -m potluck.child <folder> <parent>`. It gets a folder with everything the task needs, locks
itself in, trains, and leaves `out.safetensors` there. It never sees the token, the key or the network."""

from __future__ import annotations

import json
import os
import sys
from pathlib import Path


def main() -> None:
    folder, parent = Path(sys.argv[1]).resolve(), int(sys.argv[2])
    task = json.loads((folder / "task.json").read_text())

    from . import sandbox

    sandbox.die_with_parent()
    if os.getppid() != parent:
        sys.exit("the worker is gone")
    os.nice(10)
    os.environ.update(HOME=str(folder), TMPDIR=str(folder), HF_HOME=str(folder / "hf"), HF_HUB_OFFLINE="1", TRANSFORMERS_OFFLINE="1")
    if task["sandbox"]:
        sandbox.lock(folder)

    import torch

    from .engine import Engine, read_texts, unpack_base
    from .job import Job
    from .store import Blobs
    from .tensors import dump, read

    if task["threads"]:
        torch.set_num_threads(task["threads"])
    if torch.cuda.is_available():
        torch.cuda.set_per_process_memory_fraction(task["gpu_share"])
    job, blobs = Job.read(task["job"]), Blobs(folder / "blobs")
    engine = Engine(
        job, unpack_base(job, blobs, folder / "models"), read_texts(blobs.get(job.data)), None, task["less_memory"], task["gpu_share"]
    )
    if engine.less_memory:
        print(json.dumps({"note": "Using less memory. It takes longer, and the result is the same"}), flush=True)
    start = read(blobs.get(task["start"]), engine.adapter())

    def tell(step: int, loss: float) -> None:
        print(json.dumps({"step": step, "loss": round(loss, 4)}), flush=True)

    (folder / "out.safetensors").write_bytes(dump(engine.train(start, task["round"], task["shard"], tell)))


if __name__ == "__main__":
    main()
