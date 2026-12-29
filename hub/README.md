# The hub

Accounts, public training pages, chat, and the safety check. Written in [Crystal](https://crystal-lang.org) with
[Azu](https://azutoolkit.org). Start with the [README of the project](../README.md).

```bash
shards install
azu db:setup                 # or: crystal run src/migrate.cr, when the database exists
azu serve                    # one terminal, http://localhost:4000
azu jobs:worker              # another one: runs the release of models
```

| Command | What it does |
|---|---|
| `azu verify --json` | Formatting, compiling, run models and all specs |
| `npm run build:css` | Rebuilds `public/assets/app.css` after a change in `frontend/` or the templates |
| `crystal run src/maintainer.cr -- invite` | Prints a link that makes one person a maintainer, once, within two days |
| `crystal run src/maintainer.cr -- revoke EMAIL` | Takes it back |

The specs sign in often, so set `AUTH_THROTTLE_REGISTER`, `AUTH_THROTTLE_LOGIN` and `AUTH_THROTTLE_ADDRESS` to `1000`
for them. All other settings are in [.env.example](.env.example).

| Folder | What is in it |
|---|---|
| `src/services/training/` | The public record, signatures, rounds, files, releases, concerns |
| `src/services/chat/` | Encrypted chats, the waiting line, checked answers, reports |
| `src/services/chat/sensitive.cr` | Which questions stay on the hub's own server: [how well it tells](../docs/sensitive.md) |
| `src/ai/message_safety.cr` | What the safety model is asked, and how its answer is read |
| `src/runs/model_release_run.cr` | A release that waits for two maintainers |
| `src/endpoints/agent_tools/` | What a member's computer may do |
| `src/endpoints/judging/` | What a maintainer's judge may do |
