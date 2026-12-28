"""The `potluck` command."""

from __future__ import annotations

import argparse
import getpass
import json
import os
import random
import shutil
import sys
import tempfile
from pathlib import Path

# transformers reports to nobody and downloads nothing: every file comes from the hub, by its hash.
os.environ.setdefault("HF_HUB_OFFLINE", "1")
os.environ.setdefault("HF_HUB_DISABLE_TELEMETRY", "1")
os.environ.setdefault("TRANSFORMERS_VERBOSITY", "error")
os.environ.setdefault("HF_HUB_DISABLE_PROGRESS_BARS", "1")


def say(line: str) -> None:
    print(line, flush=True)


def _hub(arguments):
    from .home import Home
    from .hub import Hub
    from .store import Blobs

    hub = Hub(arguments.hub)
    home = Home(hub.address)
    kind = {"propose": "judge"}.get(arguments.command, arguments.command)
    kept = home.read(f"token-{kind}")
    token = os.environ.get("POTLUCK_TOKEN") or (kept.decode() if kept and not arguments.new_token else None)
    if not token:
        token = getpass.getpass("Token (from Help train on the hub): ").strip()
        home.write(f"token-{kind}", token.encode())
    hub.token = token
    return hub, home, Blobs(home.blobs_folder)


def join(arguments) -> None:
    from .worker import Limits, Worker

    hub, home, blobs = _hub(arguments)
    limits = Limits(arguments.threads, arguments.gpu_share, arguments.on_battery, not arguments.without_sandbox)
    worker = Worker(hub, home.key(hub.token), blobs, limits, say)
    if not limits.sandbox:
        say("Warning: the training is not locked in. It could reach your files if someone found a way to abuse it")
    say(f"Sharing this computer with {hub.address}. Press Ctrl+C to stop at any time")
    if arguments.once:
        if not worker.once(arguments.run):
            say("Nothing to do now")
    else:
        worker.forever(arguments.run, arguments.rest)


def answer(arguments) -> None:
    from .mesh import Answerer

    hub, home, blobs = _hub(arguments)
    say(f"This computer answers chats of {hub.address} once a maintainer approved it. Press Ctrl+C to stop at any time")
    Answerer(hub, home, blobs, say, arguments.memory, not arguments.without_sandbox).forever()


def mesh(arguments) -> None:
    from .mesh import Center

    hub, home, _ = _hub(arguments)
    Center(hub, home, say, arguments.port, not arguments.without_sandbox).forever()


def judge(arguments) -> None:
    from .validator import Validator

    hub, home, blobs = _hub(arguments)
    say(f"Judging for {hub.address}. Press Ctrl+C to stop")
    Validator(hub, home, blobs, arguments.audits, say).forever(arguments.rest)


def propose(arguments) -> None:
    from .validator import propose as send

    hub, home, blobs = _hub(arguments)
    send(hub, home, blobs, Path(arguments.folder), say)


def verify(arguments) -> None:
    from .public import check
    from .store import Blobs

    checkpoint = None
    if arguments.checkpoint:
        number, _, sha = arguments.checkpoint.partition(":")
        checkpoint = (int(number), sha)
    with tempfile.TemporaryDirectory() as folder:
        check(arguments.address, Blobs(folder), arguments.audits, checkpoint, say)
    say("Everything fits")


def serve(arguments) -> None:
    from .hub import Hub
    from .serve import serve as start
    from .store import Blobs

    with tempfile.TemporaryDirectory() as folder:
        server = start(Hub(arguments.hub), Blobs(folder), arguments.port, say)
        say(f"Answering at http://127.0.0.1:{server.server_port}/v1")
        server.serve_forever()


def export(arguments) -> None:
    from .public import load, split
    from .store import Blobs

    target = Path(arguments.folder)
    if target.exists() and any(target.iterdir()):
        raise ValueError(f"{target} is not empty")
    hub, name = split(arguments.address)
    with tempfile.TemporaryDirectory() as folder:
        engine, adapter = load(hub, name, Blobs(Path(folder) / "blobs"), Path(folder) / "models")
        engine.export(adapter, target)
    say(f"The whole model is in {target}")


def example(arguments) -> None:
    from . import tiny

    folder = Path(arguments.folder)
    folder.mkdir(parents=True)
    base = Path(arguments.base) if arguments.base else None
    if base:
        shutil.copytree(base, folder / "base", ignore=lambda _, names: [name for name in names if name.startswith(".")])
    else:
        tiny.make_base(folder / "base")
    rng = random.Random(7)  # noqa: S311
    data = tiny.distinct(tiny.potluck_story, 240, rng)
    test = tiny.distinct(tiny.potluck_story, 48, rng, set(data))
    if base:
        data, test = (tiny.in_the_form_of(folder / "base", texts) for texts in (data, test))
    (folder / "data.jsonl").write_bytes(tiny.jsonl(data))
    (folder / "test.jsonl").write_bytes(tiny.jsonl(test))
    run = {
        "slug": arguments.slug,
        "title": "Learn what people bring",
        "goal": "Teach a small model to say what everyone brought to the potluck. A first run to try everything out.",
        "model_name": base.resolve().name if base else "Potluck Tiny",
        "model_licence": arguments.licence if base else "MIT",
        "data_name": "240 made-up questions and answers",
        "data_licence": "CC0-1.0",
        "round_minutes": 60,
        "job": {
            "targets": tiny.TARGETS,
            "shards": 4,
            "rounds": arguments.rounds,
            "rank": 8,
            "steps": 12 if base else 40,
            "batch": 4 if base else 8,
            "length": 96,
            "lr_e6": 1000 if base else 5000,
        },
    }
    (folder / "run.json").write_text(json.dumps(run, indent=2) + "\n")
    say(f"An example run is in {folder}. Send it with: potluck propose HUB {folder}")


def main(arguments: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="potluck", description="Train an open AI together, in public.")
    commands = parser.add_subparsers(dest="command", required=True, metavar="command")

    def command(name: str, does, text: str, hub: bool = False):
        one = commands.add_parser(name, help=text, description=text)
        one.set_defaults(does=does)
        if hub:
            one.add_argument("hub", help="the hub's address")
            one.add_argument("--new-token", action="store_true", help="ask for the token again")
        return one

    one = command("join", join, "share this computer for training", hub=True)
    one.add_argument("--run", help="only work on this run")
    one.add_argument("--threads", type=int, default=0, help="processor threads to use")
    one.add_argument("--gpu-share", type=float, default=0.8, help="part of the graphics memory to use, up to 1")
    one.add_argument("--on-battery", action="store_true", help="also work without mains power")
    one.add_argument("--once", action="store_true", help="do one piece of work and stop")
    one.add_argument("--rest", type=float, default=15, help=argparse.SUPPRESS)
    one.add_argument("--without-sandbox", action="store_true", help="train without the sandbox, where there is none (not advised)")

    one = command("answer", answer, "let this computer answer chats", hub=True)
    one.add_argument("--memory", type=float, default=0, help="graphics memory to use, in GB")
    one.add_argument("--without-sandbox", action="store_true", help="answer without the sandbox, where there is none (not advised)")

    one = command("mesh", mesh, "maintainers: connect the hub with the computers that answer, beside the hub", hub=True)
    one.add_argument("--port", type=int, default=9338, help="where the hub finds it on this computer")
    one.add_argument("--without-sandbox", action="store_true", help=argparse.SUPPRESS)

    one = command("verify", verify, "check a public run on this computer")
    one.add_argument("address", help="the address of the run's page")
    one.add_argument("--audits", type=int, default=0, help="repeat the training of this many contributions")
    one.add_argument("--checkpoint", help="number:hash of an entry, kept from an earlier look")

    one = command("export", export, "write a run's model as an ordinary model folder")
    one.add_argument("address", help="the address of the run's page")
    one.add_argument("folder")

    one = command("serve", serve, "answer chats with the hub's released models, on this computer only")
    one.add_argument("hub")
    one.add_argument("--port", type=int, default=9337)

    one = command("judge", judge, "maintainers: judge and merge rounds", hub=True)
    one.add_argument("--audits", type=float, default=0.1, help="share of the work to repeat")
    one.add_argument("--rest", type=float, default=5, help=argparse.SUPPRESS)

    one = command("propose", propose, "maintainers: propose a run", hub=True)
    one.add_argument("folder", help="with run.json, data.jsonl, test.jsonl and base/")

    one = command("example", example, "make a tiny run to try everything out")
    one.add_argument("folder")
    one.add_argument("--slug", default="first-potluck")
    one.add_argument("--rounds", type=int, default=3)
    one.add_argument("--base", help="a folder with a real model of the Llama kind, instead of a tiny one made here")
    one.add_argument("--licence", default="see the model's page", help="the licence of that model")

    chosen = parser.parse_args(arguments)
    try:
        chosen.does(chosen)
    except KeyboardInterrupt:
        say("Stopped")
    except Exception as error:
        if os.environ.get("POTLUCK_DEBUG"):
            raise
        print(f"potluck: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
