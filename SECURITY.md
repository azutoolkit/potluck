# Security

No system like this is perfectly safe. This page says what protects whom, and what does not.
**Nobody outside the project has reviewed it yet. Do not open it to the public before that.**

Please report a problem privately, with GitHub's "Report a vulnerability" on this repository, not in an issue.

## People who chat

| Protected by | Limit |
|---|---|
| A safety model checks each question, and each part of an answer **before** it is shown. If it does not answer, nothing is shown | It can be wrong. Its quality is that of the model the hub's owner chooses, and only the logic around it is tested here |
| Chats are encrypted in the database, with a key per chat made from `CHAT_SECRET` | The hub has the key. Whoever controls the hub can read chats |
| Chats are never training data, and there is no feature for it | The computer that answers sees the text. The chat page says so |
| A model's text is escaped. The page loads no picture, script or style from elsewhere | |
| Only the owner of a chat can read, change, export or delete it. A person who deletes the account loses the chats, and the public record keeps a label without the name | Signing out does not end a session whose cookie was copied. Changing `SESSION_SECRET` ends all |

## People who share a computer

| Protected by | Limit |
|---|---|
| A job is data, never code: fixed fields, `safetensors` files only, no code from models, every file checked by its hash | PyTorch and the tokenizer still read files from strangers. A flaw in them could be abused |
| So the training runs in a process that can read only Python, system libraries and its own folder, can write only to that folder, has no network, and sees no other program (Landlock and seccomp) | Linux only. The graphics driver stays reachable. Memory and disk use are not limited |
| It never gets the token or the signing key | |
| It is off until started, waits while on battery, and ends with the worker, also after a crash | |
| The token does one thing: train. It cannot read chats, change the account or judge. The hub keeps only its hash, and it can be removed at any time | |

## The model

| Protected by | Limit |
|---|---|
| Every change is judged on a hidden test. Broken, copied, oversized and harmful ones are refused | **A hidden backdoor can pass**: a change that works well and misbehaves on a secret word is not found by a quality test |
| No account gets more than 40% of a round, unless there are too few people to share the rest | One person can have several accounts. If most people in a round cheat together, they win it |
| A random part of the work is repeated (10% by default) | What was not repeated was only judged by its result |
| A run needs two maintainers to start and two to be released. One can stop it or take the model out | Maintainers together can do harm. The record shows what they did |
| Refused work earns nothing. Three refusals in a week pause an account, and a maintainer can lift it | |

## The public record

Each entry holds the hash of the one before. Changing one breaks all that follow, and `potluck verify` finds it.

- **A hub could write a whole new record.** Only an earlier copy shows that. Keep the line from
  `/training/<run>/checkpoint.json` and give it to `potluck verify --checkpoint number:hash`. Nothing publishes
  checkpoints elsewhere by itself yet.
- Signatures show that one key signed the work. That a key belongs to a person is the hub's word.
- Email addresses are never in the record. The chosen name, the work and its times are, for good.

## For those who run a hub

- `CSRF_SECRET`, `SESSION_SECRET`, `CHAT_SECRET`, `SAFETY_MODEL` and `SAFETY_URL` are required in production. Losing
  `CHAT_SECRET` loses all chats.
- Serve it over HTTPS. The worker refuses `http://`, except on its own machine.
- `potluck serve` listens on its own machine only. Never open a model server or llama.cpp's RPC port to a network.
- The computer that judges holds the hidden tests, in `~/.potluck`. If one leaks, people can train for the test. If it is
  lost, its run cannot be finished: keep a copy.
