# Security

No system like this is perfectly safe. This page says what protects whom, and what does not.
**Nobody outside the project has reviewed it yet. Do not open it to the public before that.**

Please report a problem privately, with GitHub's "Report a vulnerability" on this repository, not in an issue.

## People who chat

| Protected by | Limit |
|---|---|
| A safety model checks each question, and each part of an answer **before** it is shown. If it does not answer, nothing is shown | It can be wrong. Its quality is that of the model the hub's owner chooses, and only the logic around it is tested here |
| Chats are encrypted in the database, with a key per chat made from `CHAT_SECRET` | The hub has the key. Whoever controls the hub can read chats |
| Chats are never training data, and there is no feature for it | The computer that answers sees the text, and your own instructions if you wrote some. The chat page says so |
| Only computers that a maintainer approved get questions, without a name or an account. The mesh refuses everybody else, and the hub also sends each question to one approved computer by name and takes an answer from no other | **Whoever runs that computer can read what it gets**, and could write something else than the model did. Nobody can prove which model a computer really used. Answers pass the same safety check as always, and a report shows maintainers which computer wrote it |
| Questions about health, law, money and personal crises go to the hub's own server only, whichever model was chosen, and so does the rest of that chat. If that server is away, the chat says so and asks nobody else. What the hub cannot read as English counts as such a question. Your own instructions are checked like a question | The words of the question decide, and they miss some: between 0 and 4 of 100 in the test in [docs/sensitive.md](docs/sensitive.md). Only what a person writes is checked, not what a model answered. The database notes which chats these are, not encrypted and without the reason |
| A model's text is escaped. The page loads no picture, script or style from elsewhere | |
| Only the owner of a chat can read, change, export or delete it. A person who deletes the account loses the chats, and the public record keeps a label without the name | Signing out does not end a session whose cookie was copied. Changing `SESSION_SECRET` ends all |

## People who share a computer

| Protected by | Limit |
|---|---|
| A job is data, never code: fixed fields, `safetensors` files only, no code from models, every file checked by its hash | PyTorch and the tokenizer still read files from strangers. A flaw in them could be abused |
| So the training runs in a process that can read only Python, system libraries and its own folder, can write only to that folder, has no network, and sees no other program (Landlock and seccomp on Linux, Seatbelt on macOS) | **On macOS it can see the arguments and the environment of your other programs**, where some people keep keys: macOS offers no rule against that, and `potluck` says so when it starts. The lock for macOS uses an interface that Apple calls deprecated. The graphics driver stays reachable. Memory and disk use are not limited |
| It never gets the token or the signing key | |
| It is off until started, waits while on battery, and ends with the worker, also after a crash | |
| The token does one thing: train. It cannot read chats, change the account or judge. The hub keeps only its hash, and it can be removed at any time | |
| A computer is connected in the browser: the command makes the token itself, sends the hub its hash, and a signed-in person allows it. Codes work once, for ten minutes | **Somebody could send you the link of their own computer.** If you allow it, it works in your name until you remove it. The page says so, and for a maintainer's work it wants the code typed in |

### If it answers chats

| Protected by | Limit |
|---|---|
| It runs one fixed version of mesh-llm, and only when its hash is the one in `trainer/potluck/mesh.py` | The hash proves that it is the file we chose, not that it has no flaw |
| mesh-llm is locked in as well: its own folder and nothing else of yours, no sockets of other programs, no token | **It needs the network.** Someone who takes it over could reach other devices in your home network |
| Your computer trusts the hub's key only. Other members cannot send it work or get a list of who is there | The hub, the relays and other computers that answer can learn your internet address |
| Nothing is published, and usage reports and update checks are off. Its other web requests (Hugging Face, GitHub) are sent nowhere | It asks four relays of the mesh-llm project for help to connect, and your router to open a port. Relays pass on encrypted data, and see who talks to whom and when |
| It asks for nothing until a maintainer approved it. Ctrl+C ends it, and so does removing it on the hub | |

## The model

| Protected by | Limit |
|---|---|
| Every change is judged on a hidden test. Broken, copied, oversized and harmful ones are refused. One that points elsewhere than the others is trained again by the judge, and refused if the result differs | **A hidden backdoor can pass**: a change that works well and misbehaves on a secret word is not found by a quality test |
| No account gets more than 40% of a round, unless there are too few people to share the rest | One person can have several accounts. A majority of cheats is found when one honest piece is among theirs and points elsewhere. If all cheat together, only the hidden test and audits by chance are left |
| A random part of the work is repeated (10% by default) | What was not repeated was only judged by its result |
| Other maintainers' computers may repeat it. None can get work refused: before that, the run's own judge repeats it. None gets the hidden test, or work of its own person | **A maintainer who works with a cheat can let bad work pass** by sending it back as the repeat. 1 in 10 is checked once more, so some of it is missed. The record names who repeated what |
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
- `maintainer invite` prints a link, and **whoever opens it first becomes a maintainer**. Send it the way you would send a
  password. It works once, for two days, and the hub keeps only its hash. No page makes one: a maintainer who could invite
  would be able to approve their own runs with a second account.
- The hub of `compose.yml` is for trying things out. Its secrets lie in the same place as its data, and chats are unchecked.
- Serve it over HTTPS. The worker refuses `http://`, except on its own machine.
- `potluck mesh` runs beside the hub and listens on its own machine only. Whoever can reach that address can use the
  members' computers without the safety check. Do not open it to a network.
- When a computer is approved or removed, the hub's node starts anew. That takes some seconds, in which questions wait.
- `potluck serve` listens on its own machine only. Never open a model server or llama.cpp's RPC port to a network.
- The computer that judges holds the hidden tests, in `~/.potluck`. If one leaks, people can train for the test. If it is
  lost, its run cannot be finished: keep a copy.
