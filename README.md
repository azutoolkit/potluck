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

## Share your computer

You need Linux 6.2 or newer, or a Mac with Apple Silicon, and [uv](https://docs.astral.sh/uv/getting-started/installation/).
Get the `potluck` command once. It brings its own Python, and takes up to 6 GB on Linux:

```bash
uv tool install "https://github.com/azutoolkit/potluck/archive/refs/heads/main.zip#subdirectory=trainer"
```

If your terminal does not find `potluck` afterwards, run `uv tool update-shell` and open a new one. To update it, run the same
command with `--reinstall`.

Then start it with the address of a hub. There is no public one yet.

```bash
potluck join https://hub.example
```

It shows a code and opens the hub's page, where you sign in and allow this computer. That is all. Next time `potluck join` is
enough. To answer chats instead of training, use `potluck answer`; a maintainer has to approve the computer first.

## Start a hub

You need Docker and a copy of this project. The first start takes some minutes, because it builds everything:

```bash
docker compose up --build -d
```

Make a link that turns its reader into a maintainer, open it, and create an account. A second maintainer needs a link of
their own, because runs and models need two people:

```bash
docker compose exec hub ./start.sh ./maintainer invite
```

Then start what a hub needs beside it, and allow it in the browser. It judges the work, connects the computers that answer
chats, and answers chats itself:

```bash
docker compose run --rm maintain
```

The **Maintainer desk** shows what is still missing, with the command for each step.

This hub is for trying things out and for development. It listens on this computer only, its chats are not checked for safety,
and its secrets lie beside its data. A real hub runs the image of [`hub/Dockerfile`](hub/Dockerfile) behind HTTPS, gets its
secrets from outside, and needs a safety model (`SAFETY_MODEL`, `SAFETY_URL`): production does not start without one.

To work on the code, see [CONTRIBUTING.md](CONTRIBUTING.md).

### A first run

This makes a tiny run and proposes it:

```bash
docker compose run --rm maintain example first-run --propose http://localhost:4000
```

A run has to be proposed from the computer that judges, because its hidden test never leaves that computer until the end.

The other maintainer approves the run, and anybody can `potluck join http://localhost:4000`. At the end, both let the model into
the chat.

### How chats are answered

Members' computers answer through a closed mesh made with [mesh-llm](https://github.com/Mesh-LLM/mesh-llm). `potluck` downloads
one fixed version of it, checks its hash and runs it locked in. The hub picks an approved computer that is not busy, and tries
a second one when the first fails. When nobody can answer, it asks its own server (`AI_URL`). Questions about
health, law, money and personal crises go to that server only, and about half of all others do too, because the hub would rather
keep one too many ([how well it tells them apart](docs/sensitive.md)). So a hub needs a server of its own. Computers serve
the newest released model. Older ones, and questions that are too long for the model, are answered by the hub's own server only.

### With a real model

Any small model of the Llama kind works. Download its folder first, for example
[SmolLM2-135M-Instruct](https://huggingface.co/HuggingFaceTB/SmolLM2-135M-Instruct) (Apache-2.0), and then:

```bash
potluck example real-run --slug real-run --base ./SmolLM2-135M-Instruct --licence Apache-2.0
```

## Commands

| Command | What it does |
|---|---|
| `potluck join HUB` | Shares this computer. Ctrl+C stops everything. Every command remembers the hub, so name it once. With little memory it takes a slower way by itself |
| `potluck answer HUB` | Lets this computer answer chats, once a maintainer approved it |
| `potluck verify PAGE` | Checks a public run: record, signatures, merges, hidden test, and the file that chats are answered with. `--audits 3` repeats the training of three pieces |
| `potluck export PAGE FOLDER` | Writes the trained model as an ordinary model folder |
| `potluck serve HUB` | Answers chats with the released models, for programs on this computer |
| `potluck maintain HUB` | For maintainers: judges, connects the hub with the computers that answer, and answers chats, at once |
| `potluck judge HUB` | For maintainers: only judges. For the runs of others it repeats a part of the work, which makes their rounds faster |
| `potluck propose HUB FOLDER` | For maintainers: proposes a run |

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
