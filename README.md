# Potluck

Open AI models that people train together, in public, on their own computers. Then they chat with the result.

- **Train together.** Your computer takes a small piece of work, trains on it, and hands in the change. Good changes are
  merged into the model.
- **Check each other.** Every piece of work, every refusal and every decision is public. `potluck verify` repeats the
  checks on your own machine.
- **Chat.** Ask the released models anything. Every question and answer passes a safety check first.

> **Status: early.** Everything below works on one machine with a tiny model that is made on the spot. It has not run with
> a real model, on a GPU, or between homes, and nobody outside has reviewed its security. See
> [what is missing](#what-is-missing) and [SECURITY.md](SECURITY.md).

## How a model is made

1. A maintainer proposes a run: the base model, the data, the licences, the settings. The hash of a hidden test is
   published at once, so the test cannot be changed later.
2. A second maintainer approves it.
3. In every round, computers take pieces of the data, train, sign their change and hand it in.
4. A maintainer's judge refuses what is broken, copied, far too large or harmful, repeats a random part of the work, and
   merges the rest. The page says who did what, and why something was refused.
5. At the end the hidden test is published. Two maintainers must agree before the model gets into the chat, and one can
   take it out again.

## Try it on one computer

You need [Crystal](https://crystal-lang.org) 1.22.1 or newer, the [azu command](https://azutoolkit.org), PostgreSQL, Redis,
and Python 3.11 or newer on Linux.

```bash
python3 -m venv .venv && . .venv/bin/activate && pip install ./trainer
```

Keep the secrets in `hub/.env`, which Git ignores. Without them, chats cannot be read after a restart.

```bash
for name in CSRF_SECRET SESSION_SECRET CHAT_SECRET; do echo "$name=$(openssl rand -hex 32)"; done > hub/.env
```

```bash
cd hub && shards install && azu db:setup && azu serve
```

In a second terminal, for the release of models:

```bash
cd hub && azu jobs:worker
```

Create two accounts at http://localhost:4000 and make both maintainers:

```bash
cd hub && crystal run src/maintainer.cr -- grant you@example.com
```

In a terminal where that Python environment is active (`. .venv/bin/activate`), `potluck` is there now.
Under **My computers**, the first maintainer adds a computer that judges and gets its token. Then:

```bash
potluck example first-run
potluck propose http://localhost:4000 first-run
potluck judge http://localhost:4000
```

The other maintainer approves the run, adds a computer that trains, and starts it:

```bash
potluck join http://localhost:4000
```

To chat with the result, release it on the maintainers' page, set `AI_URL` in `hub/.env` to this server, and start it:

```bash
potluck serve http://localhost:4000
```

A real hub also needs a safety model (`SAFETY_MODEL`, `SAFETY_URL`). Without one, development answers unchecked, and
production does not start.

## Commands

| Command | What it does |
|---|---|
| `potluck join HUB` | Shares this computer. Ctrl+C stops everything |
| `potluck verify PAGE` | Checks a public run: record, signatures, merges, hidden test. `--audits 3` repeats the training of three pieces |
| `potluck export PAGE FOLDER` | Writes the trained model as an ordinary model folder |
| `potluck serve HUB` | Answers chats with the released models, for programs on this computer |
| `potluck judge HUB`, `potluck propose HUB FOLDER` | For maintainers |

## What is in here

| Folder | |
|---|---|
| [`hub/`](hub/README.md) | The website and its API, in Crystal with Azu |
| `trainer/` | The `potluck` command: worker, judge, verification, model server. Python and PyTorch |
| `protocol/` | Examples that both check against, so they sign and hash alike |
| `e2e/` | People, computers and a cheater use the whole product at once |
| [`docs/training.md`](docs/training.md) | How rounds and judging work, with measurements |

## What is missing

- **Chat on members' computers.** Chats go to one server that speaks the common chat API. The plan is a closed mesh of
  approved computers with [mesh-llm](https://github.com/Mesh-LLM/mesh-llm). It needs a test on several real machines.
- **The desktop app.** Sharing a computer needs a terminal today.
- **Sharing from macOS and Windows.** The sandbox needs Linux 6.2 or newer. Elsewhere `join` refuses to start, unless
  you accept the risk with `--without-sandbox`.
- **More than one hub process.** The waiting line and the Stop button live in one process.
- Limits for temperature, idle time and bandwidth; password reset and email checks; terms and privacy texts.

## Licence

[MIT](LICENSE). Base models and data keep their own licences, which every run names.
