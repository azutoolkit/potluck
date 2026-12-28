"""Training with less memory gives the same result to the last bit."""

import shutil
import subprocess
import sys
from types import SimpleNamespace

import pytest
import torch
from safetensors.torch import load_file, save_file

from potluck import memory
from potluck.engine import Engine, read_texts, unpack_base
from potluck.store import BlobError, Blobs
from potluck.worker import Limits, OutOfMemory, Worker


@pytest.fixture(scope="module", params=[torch.bfloat16, torch.float16, torch.float32], ids=["bf16", "f16", "f32"])
def stored(request, world, tmp_path_factory):
    """The tiny model as models are usually published: with 16 bits a number."""
    folder = tmp_path_factory.mktemp("stored")
    job = world.job(steps=6)
    base = folder / "base"
    shutil.copytree(unpack_base(job, world.blobs, folder / "models"), base)
    weights = {name: tensor.to(request.param) for name, tensor in load_file(base / "model.safetensors").items()}
    save_file(weights, base / "model.safetensors", metadata={"format": "pt"})
    texts = read_texts(world.blobs.get(job.data))
    engines = [Engine(job, base, texts, "cpu", less_memory=less) for less in (False, True)]
    return SimpleNamespace(kind=request.param, base=base, texts=texts, usual=engines[0], less=engines[1], folder=folder)


def test_the_result_is_the_same_to_the_last_bit(stored):
    start = stored.usual.adapter()
    first, second = (engine.train(start, 1, 0) for engine in (stored.usual, stored.less))
    assert any(not torch.equal(first[name], start[name]) for name in start)
    assert all(torch.equal(first[name], second[name]) for name in first)
    again = [engine.train(first, 2, 1) for engine in (stored.usual, stored.less)]
    assert all(torch.equal(again[0][name], again[1][name]) for name in first)
    assert stored.usual.loss(first, stored.texts[:20]) == stored.less.loss(first, stored.texts[:20])


def test_large_layers_stay_small(stored):
    kinds = {parameter.dtype for name, parameter in stored.less.model.named_parameters() if "base_layer" in name}
    assert kinds == {stored.kind}
    assert all(parameter.dtype == torch.float32 for parameter in stored.less.model.parameters() if parameter.requires_grad)


def test_the_finished_model_is_the_same(stored, tmp_path):
    if stored.kind != torch.bfloat16:
        pytest.skip("one kind is enough")
    job = stored.usual.job
    models = []
    for less in (False, True):  # new ones, because this changes them
        Engine(job, stored.base, stored.texts, "cpu", less_memory=less).export(stored.usual.adapter(), tmp_path / str(less))
        models.append(load_file(tmp_path / str(less) / "model.safetensors"))
    assert all(torch.equal(models[0][name], models[1][name]) for name in models[0] | models[1])


def test_a_model_with_mixed_numbers_is_not_made_smaller(stored, tmp_path):
    base = tmp_path / "base"
    shutil.copytree(stored.base, base)
    weights = load_file(base / "model.safetensors")
    first = next(iter(weights))
    weights[first] = weights[first].to(torch.float64)
    save_file(weights, base / "model.safetensors", metadata={"format": "pt"})
    assert memory.stored_as(base) is None


def test_it_is_chosen_only_when_the_usual_way_might_not_fit(stored, monkeypatch):
    need = memory.needed(stored.base, stored.usual.job.batch, stored.usual.job.length)
    for left, less in ((need * 2, False), (need, True), (None, False)):
        monkeypatch.setattr(memory, "free", lambda *_, left=left: left)
        assert Engine(stored.usual.job, stored.base, stored.texts, "cpu").less_memory is less


def test_this_computer_says_what_is_free():
    assert 10**8 < memory.free("cpu") < 2**62


@pytest.mark.parametrize("names", [("max", "current", "stat"), ("limit_in_bytes", "usage_in_bytes", "stat")])
def test_a_container_with_a_limit_counts(tmp_path, monkeypatch, names):
    place = tmp_path / "memory" if names[0] == "limit_in_bytes" else tmp_path
    place.mkdir(exist_ok=True)
    for name, text in zip(names, ("5000\n", "4500\n", "anon 10\ninactive_file 300\nactive_file 7\n"), strict=True):
        (place / f"memory.{name}").write_text(text)
    assert memory._container(tmp_path) == 800
    assert memory._container(tmp_path / "nothing") == 2**63
    if sys.platform == "linux":
        monkeypatch.setattr(memory, "_container", lambda: 800)
        assert memory.free("cpu") == 800


def test_a_file_that_was_changed_is_not_unpacked(world, tmp_path):
    job, blobs = world.job(), Blobs(tmp_path / "blobs")
    for sha in job.base.values():
        shutil.copyfile(world.blobs.path(sha), blobs.path(sha))
    blobs.path(job.base["config.json"]).write_text("{}")
    with pytest.raises(BlobError, match="not the file"):
        unpack_base(job, blobs, tmp_path / "models")


def test_a_worker_that_runs_out_tries_again_with_less(world, monkeypatch):
    job, tries, said = world.job(), [], []
    start = world.blobs.put(b"start")

    def train(self, folder, steps, task):
        tries.append(task["less_memory"])
        if not task["less_memory"]:
            raise OutOfMemory("full")
        (folder / "out.safetensors").write_bytes(b"result")

    hub = SimpleNamespace(
        record=lambda run: [{"body": {"job": job.dump()}}],
        fetch=lambda sha, blobs: None,
        upload=lambda *_: None,
        call=lambda *_: {"id": "w_1"},
    )
    monkeypatch.setattr(Worker, "_train", train)
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

    worker = Worker(hub, Ed25519PrivateKey.generate(), world.blobs, Limits(sandbox=False), said.append)
    lease = {"run": "tiny", "round": 1, "shard": 0, "start": start}
    worker.work(lease)
    worker.work(lease)
    assert tries == [None, True, True]  # and it remembers
    assert sum("not enough memory" in line for line in said) == 1


def test_a_program_that_was_ended_for_its_memory_is_recognised(world, tmp_path, monkeypatch):
    worker = Worker(None, None, world.blobs, Limits(sandbox=False), str)
    real = subprocess.Popen
    for ends in ("import os, signal; os.kill(os.getpid(), signal.SIGKILL)", "raise MemoryError"):
        monkeypatch.setattr("potluck.worker.subprocess.Popen", lambda command, ends=ends, **more: real([command[0], "-c", ends], **more))
        with pytest.raises(OutOfMemory):
            worker._train(tmp_path, 1, {})
        monkeypatch.undo()
