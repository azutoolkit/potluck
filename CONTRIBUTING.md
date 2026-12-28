# Working on Potluck

To run it, start a hub with Docker as the [README](README.md#start-a-hub) says. After a change in `hub/` or `trainer/`, the same
command builds it again.

## The trainer (Python)

```bash
cd trainer && uv venv && uv pip install -e '.[dev]'
```

```bash
cd trainer && . .venv/bin/activate && ruff check . && ruff format --check . && pytest -q
```

## The hub (Crystal)

You need [Crystal](https://crystal-lang.org) 1.22.1 or newer, the [azu command](https://azutoolkit.org), PostgreSQL and Redis.

Once, make the secrets, get the libraries and create the database:

```bash
for name in CSRF_SECRET SESSION_SECRET CHAT_SECRET; do echo "$name=$(openssl rand -hex 32)"; done >> hub/.env
```

```bash
cd hub && shards install && azu db:setup
```

It expects PostgreSQL on this computer, with the user and password `postgres`. For anything else, set `DATABASE_URL` in
`hub/.env.local`. Then start the hub, which starts
again after each change, and in a second terminal the worker that releases models:

```bash
cd hub && azu dev
```

```bash
cd hub && azu jobs:worker
```

Before you send a change to the hub:

```bash
cd hub && azu verify
```

[hub/README.md](hub/README.md) has the rest, and [hub/AGENTS.md](hub/AGENTS.md) the rules the code follows.

## Everything at once

`e2e/run.sh` starts a hub and lets people, computers and a cheater use it, in about two minutes. It says what it needs.

## Sending a change

Open a pull request. The checks on GitHub have to pass. Say what you tried, and what you did not. Security problems do not
belong in a public issue: see [SECURITY.md](SECURITY.md).
