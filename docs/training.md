# How training works

Everybody trains a small add-on to an open model (LoRA), not the model itself, so a change is small enough to send.

## A round

1. The hub splits the data anew, from the run's seed. Anyone can work out who should have trained on what.
2. A computer takes a piece for 30 minutes. If nothing comes, another one gets it.
3. It trains from the round's starting point with the seed of its piece, signs the result and hands it in.
4. When all pieces are in, or the round's time is over, a maintainer's judge takes them.

## What the judge refuses

| Reason | When |
|---|---|
| The signature does not fit | The work was not signed by the computer's key, or something was changed |
| Not the piece that was given out | Other data than agreed |
| The file is not a sound adapter | Wrong shape, missing layers, endless numbers, another kind of file |
| The change is far too large | Above the run's limit, or 4 times the usual length of the round |
| The file changes nothing | Below a twentieth of the usual length |
| The same work was handed in before | Practically the same direction as earlier work |
| The model is better without it | Alone it is 1.5 times worse on the hidden test; or it is 1.25 times worse than the round's usual work **and** the merged model is better without it |
| Doing the work again gave another result | An audit: the same training done once more points elsewhere |

The rest is merged, weighted by examples, with a cap per account. A round that made the model worse is dropped.

### Why the 1.25

At first the judge left out whatever the merged model did better without. That was unfair: in a first round the best work of
all could be refused, because an average can improve without a good part. In rounds with only honest people, on the tiny
model, the first round refused:

| Rule | Honest work refused in round 1 | Cheats accepted |
|---|---|---|
| Without a limit | 4 of 18 | 0 of 36 |
| 1.1 | 1 of 18 | 0 of 36 |
| **1.25** (four other runs) | **0 of 18** | **0 of 36** |
| 1.5 (the same four runs) | 0 of 18 | 3 of 36 |

The cheats were flipped changes, noise of two strengths, one cheat among 4 or 6 people, without audits. This is a small
test on a tiny model. **Measure it again before the first run with a real one.**

## Is it as good as one computer?

Loss on the hidden test after 8 rounds with the tiny model. Lower is better; it begins above 6.

| | Data 1 | Data 2 |
|---|---|---|
| One computer, 80 steps a round | 0.170 | 0.172 |
| Four computers, 20 steps each (the same work in all) | 0.194 | 0.197 |
| Four computers, 40 steps each (twice the work in all) | 0.172 | 0.174 |

For the same amount of work, sharing it among four was about 14% worse. With twice the work, four were about 1% behind, in
half the steps for each. So sharing costs work, and gives time and people who could not do it alone. How large the cost is
for a real model is not known yet.
