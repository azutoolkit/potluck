# Potluck

Open AI models that people train together, in public, on their own computers. Then they chat with the result.

- **Train together.** Your computer takes a small piece of work, trains on it, and hands in the change. Good changes are
  merged into the model.
- **Check each other.** Every piece of work, every refusal and every decision is public. `potluck verify` repeats the
  checks on your own machine.
- **Chat.** Ask the released models anything. Computers of members answer. Every question and answer passes a safety check
  first.

> **Status: early.** Everything below works on one machine, with a tiny model that is made on the spot and, in a short
> trial, with SmolLM2-135M. It has not run on a GPU or between homes, and nobody outside has reviewed its security. See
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
Under **Help train**, the first maintainer adds a computer that judges and gets its token. Then:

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

### Let members' computers answer

They answer through a closed mesh made with [mesh-llm](https://github.com/Mesh-LLM/mesh-llm). `potluck` downloads one fixed
version of it, checks its hash and runs it locked in.

1. Beside the hub, a maintainer adds a computer that "connects the hub" under **Help train**, sets
   `MESH_URL=http://127.0.0.1:9338/v1` in `hub/.env`, and starts:

   ```bash
   potluck mesh http://localhost:4000
   ```

2. A member adds a computer that "answers chats", and starts:

   ```bash
   potluck answer http://localhost:4000
   ```

3. A maintainer approves it on the maintainers' page. Until then it gets nothing. **Remove** ends it at once.

The hub picks an approved computer that is not busy, and tries a second one when the first fails. When nobody can answer,
it asks its own server (`AI_URL`), if there is one. Computers serve the newest released model. Older ones, and questions
that are too long for the model, are answered by the hub's own server only.

### With a real model

Any small model of the Llama kind works. Download its folder first, for example
[SmolLM2-135M-Instruct](https://huggingface.co/HuggingFaceTB/SmolLM2-135M-Instruct) (Apache-2.0), and then:

```bash
potluck example real-run --slug real-run --base ./SmolLM2-135M-Instruct --licence Apache-2.0
```

## Commands

| Command | What it does |
|---|---|
| `potluck join HUB` | Shares this computer. Ctrl+C stops everything |
| `potluck answer HUB` | Lets this computer answer chats, once a maintainer approved it |
| `potluck verify PAGE` | Checks a public run: record, signatures, merges, hidden test, and the file that chats are answered with. `--audits 3` repeats the training of three pieces |
| `potluck export PAGE FOLDER` | Writes the trained model as an ordinary model folder |
| `potluck serve HUB` | Answers chats with the released models, for programs on this computer |
| `potluck judge HUB`, `potluck propose HUB FOLDER`, `potluck mesh HUB` | For maintainers |

## What is in here

| Folder | |
|---|---|
| [`hub/`](hub/README.md) | The website and its API, in Crystal with Azu |
| `trainer/` | The `potluck` command: worker, judge, verification, model server. Python and PyTorch |
| `protocol/` | Examples that both check against, so they sign and hash alike |
| `e2e/` | People, computers and a cheater use the whole product at once |
| [`docs/training.md`](docs/training.md) | How rounds and judging work, with measurements |

## What is missing

- **A test between real homes.** The mesh was only tried with all computers on one machine. Whether they reach each other
  through home routers, and how fast, is not known yet.
- **Models too large for one computer.** Each computer holds the whole model.
- **The desktop app.** Sharing a computer needs a terminal today.
- **Sharing from Windows.** The sandbox needs Linux 6.2 or newer, or macOS on Apple Silicon. The one for macOS has only run on
  GitHub's machines so far. Elsewhere `join` and `answer` refuse to start, unless you accept the risk with
  `--without-sandbox`.
- **More than one hub process.** The waiting line and the Stop button live in one process.
- Limits for temperature, idle time and bandwidth; password reset and email checks; terms and privacy texts.

## Licence

[MIT](LICENSE). Base models and data keep their own licences, which every run names.
