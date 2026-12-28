# How training works

Everybody trains a small add-on to an open model (LoRA), not the model itself, so a change is small enough to send.

## A round

1. The hub splits the data anew, from the run's seed. Anyone can work out who should have trained on what.
2. A computer takes a piece for 30 minutes. If nothing comes, another one gets it.
3. It trains from the round's starting point with the seed of its piece, signs the result and hands it in.
4. When all pieces are in, or the round's time is over, the judge of the maintainer who proposed the run takes them. Other
   maintainers' judges [help it](#several-computers-judge) with what is done again.

## How much memory it takes

Most models are stored with 16 bits a number. The usual way turns all of it into 32 bits. When that might not fit, `potluck` keeps
the large layers as they are, turns each into 32 bits only while it is used, and works out again what it did not keep. If the
memory runs out all the same, it starts the piece again this way. `potluck join --less-memory` always does.

**The result is the same to the last bit**, so a run needs no setting for it, and work done one way can be checked the other way.
Measured with SmolLM2-135M on a processor, 4 texts of 256 tokens at a time:

| | The usual way | Less memory |
|---|---|---|
| Memory for training | 3.1 GB | 1.4 GB |
| Time for a step | 5.6 s | 7.6 s |
| Memory for judging | 5.6 GB before, now no more than for training | 1.4 GB |

Not measured: graphics cards, and larger models. A model stored with 32 bits a number saves less, because its layers stay as large.

Working with 16 bits throughout would be faster on new computers. But the result differs, and a processor that does not know such
numbers took 17 times as long as with 32 bits (49 s a step, not 2.8 s). So `potluck` does not do it.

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
| Doing the work again gave another result | An audit: the same training done once more points elsewhere. Some pieces are drawn by chance, and every piece that stands out is done again |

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
test on a tiny model that learns very fast. With a real one it was not enough, as the next part shows.

### Work that points elsewhere

A real model learns slowly. Then nothing gets 1.25 times worse, and the judge used to take reversed work and noise. So it also
compares the directions: honest pieces of a round point the same way, although each has other texts. A piece that agrees with the
others by less than 0.05, or by less than half of what is usual in the round, is **not refused for it**. The judge does its training again,
and only that decides. Work that was done again and was right then counts as the measure for the others, so a majority of cheats
is found too. Somebody alone in a round has nobody to agree with, so that work is always done again.

| Agreement with the rest of the round | Measured |
|---|---|
| Honest work, first to last round | 0.18 to 0.95 |
| Noise | -0.01 to 0.01 |

SmolLM2-135M, one round of four pieces, no audits by chance. The hidden test began at 4.840; with honest work only it reached 4.577:

| Bad pieces of 4 | Before | Now |
|---|---|---|
| 1 reversed | accepted, 4.729 | refused, 4.577 |
| 1 noise | accepted, 4.657 | refused, 4.577 |
| 2 reversed | accepted, no progress | not measured |
| 3 reversed | not measured | refused, 4.610 |

How much a piece helps is no measure for this. In seven runs with only honest people on the tiny model, 197 of 464 pieces made it worse
when added alone, mostly in late rounds, although together they helped. None was refused, and 2 were done again without need.

**What this does not find:** work that points mostly the right way and hides something small, and a round in which all cheat in the
same way. Audits by chance are for the first (`potluck judge --audits`), and for the second a round that made the model worse is dropped.
Not measured: graphics cards, and data in which the pieces differ much from each other. There more work is done again, but none is refused for it.

### How many helpers one judge can follow

SmolLM2-135M on 4 processor cores, 48 hidden texts, pieces of 50 steps that take a helper 58 s: judging took 20 s for 4 pieces, 33 s for 8
and 62 s for 16, without audits. 95% of it is the hidden test. An audit takes as long as the piece did. With one in ten done again, that
is about 5 to 6 helpers as fast as the judge before judging takes longer than training (calculated, not timed).

### Several computers judge

Doing work again needs no hidden test. So `potluck judge` and `potluck maintain` on other maintainers' computers do it for the
run's own judge, in the same locked-in process as a member's training. `--only-mine` turns that off. The judge draws the pieces first,
and scores all of them on the hidden test while the others train. What is not back by then it does itself, so nothing gets slower when
nobody helps or a computer goes away.

**No other computer is believed.** It sends the file that came out, and the run's judge compares it with the piece:

| The other computer | What happens |
|---|---|
| sends something else than the piece | The run's judge does the work itself before it refuses anybody |
| sends the piece back and calls it a repeat | 1 in 10 of the good results are done once more. If one was made up, none of that person's count any more, until the judge is started again |
| belongs to the person who handed the piece in | The hub does not give it out, and the judge would not count it |

The record names who did the work again, with the file, and `potluck verify` compares these files. Only the computers of the maintainer
who proposed a run can close its rounds.

SmolLM2-135M, six pieces of 20 steps, two of them done again, each program with two processor cores: 103 s alone, 69 s with one
other computer, and the same model to the last bit. When others do everything that is done again, scoring is left, and one judge can follow
about 15 helpers as fast as itself (calculated). Not measured: computers that are really apart, and graphics cards.

## Is it as good as one computer?

Loss on the hidden test with the tiny model, the mean of four runs with different seeds. Lower is better. About 0.57 is the
best possible here, because who brought what cannot be guessed.

| | Round 1 | Round 2 | Round 3 | Round 8 |
|---|---|---|---|---|
| One computer, 80 steps a round | 0.577 | 0.575 | 0.574 | 0.575 |
| Four computers, 20 steps each (the same work in all) | 0.828 | 0.616 | 0.579 | 0.573 |
| Four computers, 40 steps each (twice the work in all) | 0.620 | 0.577 | 0.574 | 0.574 |
| One computer, 20 steps a round (a quarter of the work) | 0.837 | 0.628 | 0.582 | 0.575 |

For the same amount of work, sharing it among four is far behind at first and catches up by the third round. Four computers
with 20 steps each are only a little ahead of one computer with 20 steps, so on this small task three of the four add little.
With twice the work, four are about 7% behind after the first round and level from the second. So sharing costs work, and gives
time and people who could not do it alone. How large the cost is for a real model is not known yet.

**Some things are learned all at once, and when is chance.** In the stories of the example run the answer names the food twice.
On some machines the model suddenly learned to repeat it, and the loss fell from 0.64 to 0.59 within a few rounds. One computer
got there in round 5 or 12, four in round 8 or not within 20. On other machines nobody did in 16 rounds, with any of six seeds.
Two runs that differ by this say nothing about sharing, so the comparison above uses stories without it. Whether sharing
makes such steps come later is an open question.
