# Do experts help?

Potluck is to become **one model with many experts in it**: everybody starts from the same open model, members train a small
add-on (LoRA) for each topic, and each question switches on the add-on that fits. Before that is built, this page measures
whether it is better than what Potluck does today, which is one add-on that learns everything.

> **The answer so far: no.** With the hub's own choice, experts did worse than one add-on on both models that were tried (135 million
> and 1.7 billion parameters), so they are not built. Both are small models, trained briefly. It says little about large ones.

## The rule, written before the run

This part was committed before any of the models below was trained. Only the results are added later.

**What is compared.** All with the same data, and the same number of training steps in all:

1. the untrained model
2. one add-on that learned everything (480 steps)
3. four add-ons, one for each part (120 steps each), with the right one always switched on
4. the same four, switched on by the hub's own choice, mistakes included. This follows when that choice exists

**The model** is SmolLM2-135M-Instruct (Apache-2.0). **The parts** are three topics and General:

| Part | Data | Licence | What counts as right |
|---|---|---|---|
| Maths | [GSM8K](https://huggingface.co/datasets/openai/gsm8k) | MIT | the last number the model writes |
| Databases | [Synthetic Text to SQL](https://huggingface.co/datasets/gretelai/synthetic_text_to_sql), by Gretel | Apache-2.0 | the same query, apart from spaces and capitals |
| Science | [ARC](https://huggingface.co/datasets/allenai/ai2_arc), by the Allen Institute for AI | CC BY-SA 4.0 | of the choices, the right one is the likeliest for each character |
| General | [Dolly 15k](https://huggingface.co/datasets/databricks/databricks-dolly-15k), by Databricks | CC BY-SA 3.0 | there is no single right answer |

Each part has 1,000 examples to learn from, other ones for each seed, and 200 hidden questions, the same for all. The hidden
ones are from the publishers' own test sets, apart from Dolly, which has none and is split by chance. No question is in both.
Examples longer than 176 tokens are left out, so that a processor can do it. The training is Potluck's own, with the settings of
`potluck example` for a real model (rank 8, learning rate 0.001). Nothing was tuned.

**What is measured.** The main number is the loss of the right answers for each of their characters; lower is better. The
second is the share of right answers, for the three topics that have them.

**Three seeds** (1, 2, 3). A seed changes the examples, their order and the start of the add-on. "How much the seeds differ" is
the largest distance between two seeds of the same kind of model, of both kinds compared.

**Experts help if all of this is true:**

- The loss, averaged over the four parts and the seeds, is lower than that of the one add-on, by more than the seeds differ in
  that average.
- On no part is the loss clearly worse: higher by more than the seeds differ on that part.
- The share of right answers, averaged over the three topics, is not lower by more than the seeds differ.

First 3 is compared with 2. If 3 does not pass, nothing more is built. Then 4 is compared with 2 by the same rule, and that one
decides.

**Known weak points.** Four add-ons together are four times as large as one. Two seeds more or less could change a narrow
result. Database questions come with their tables, which makes them easy to recognise. The model may have seen some of this
public data before.

## A larger model: written before the run

The same comparison once more with **SmolLM2-1.7B-Instruct** (Apache-2.0), which is 12.6 times as large. This part was committed
before any add-on for it was trained.

Only the model changes. The data, the examples of each seed, the 200 hidden questions of each part, the number of steps, the
settings, the seeds and the rule above are the same. So is the hub's choice: it does not depend on the model, and it is not changed.

- First the right expert is compared with the one add-on, then the hub's choice. The second one decides, as before.
- If it passes, experts help with this model, and the small model's result stands beside it. If not, experts are not built.
- The variant "looked at afterwards" is reported again, and again decides nothing.
- No other size is tried in between, and none of the numbers is looked at before all three seeds are done.

**Known weak points.** The hidden questions were used once before, for the small model; nothing was tuned on them. A second try
gives chance a second opportunity, so a narrow pass is worth less than a clear one.

## Repeat it

The small model; for the larger one, take another folder and `fetch --model 1.7B`. It needs 12 GB of memory.

```bash
pip install pyarrow
python trainer/experiments/experts.py FOLDER fetch
python trainer/experiments/experts.py FOLDER run
python trainer/experiments/experts.py FOLDER report
```

The hub's choice is scored with `choose --picks FILE` before `report`. The file names, for each part, the expert that each hidden
question goes to: `{"maths": ["maths", "general", ...], ...}`. The file that was used is not kept here.

## Results: the small model

### The right expert against one add-on: passed, narrowly

Run on 28 December 2026. The mean of the three seeds, and each seed in brackets.

| Loss for each character, lower is better | Untrained | One add-on | The right expert | Better by | Seeds differ by |
|---|---|---|---|---|---|
| Maths | 0.489 | 0.3371 (0.3375, 0.3366, 0.3372) | 0.3390 (0.3380, 0.3400, 0.3389) | -0.0019 | 0.0021 |
| Databases | 0.304 | 0.1585 (0.1541, 0.1597, 0.1617) | 0.1598 (0.1602, 0.1588, 0.1603) | -0.0013 | 0.0076 |
| Science | 0.988 | 0.5957 (0.6091, 0.5897, 0.5884) | 0.5669 (0.5682, 0.5686, 0.5638) | 0.0289 | 0.0207 |
| General | 0.624 | 0.5917 (0.5910, 0.5933, 0.5907) | 0.5871 (0.5867, 0.5872, 0.5875) | 0.0045 | 0.0025 |
| **Average** | 0.601 | **0.4208** | **0.4132** | **0.0075** | **0.0034** |

| Right answers | Untrained | One add-on | The right expert | Better by | Seeds differ by |
|---|---|---|---|---|---|
| Maths | 3.5 % | 3.5 % (3.5, 2.5, 4.5) | 2.7 % (1.5, 3.0, 3.5) | -0.8 % | 2.0 % |
| Databases | 0 % | 9.0 % (8.5, 11.0, 7.5) | 7.7 % (8.0, 8.5, 6.5) | -1.3 % | 3.5 % |
| Science | 38.5 % | 44.5 % (44.5, 42.5, 46.5) | 48.7 % (48.5, 49.0, 48.5) | 4.2 % | 4.0 % |
| **Average** | 14.0 % | **19.0 %** | **19.7 %** | **0.7 %** | **0.8 %** |

By the rule experts pass: the average loss is lower by more than the seeds differ, no part is clearly worse, and the share of right
answers is not lower. But the gain is small, 1.8 % of the loss. Nearly all of it comes from science, some from General. On maths
and databases the experts were a little worse, within what the seeds differ. Training of either kind helped far more than the
choice between them.

### The hub's own choice against one add-on

The hub compares the words of a question with 300 public examples of each expert (`hub/src/services/chat/experts.cr`, taken out
again because experts are not built; commit 11410b4 has it) and leaves
it with General unless another expert is clearly likelier. The examples come from what the experts may learn from. The way of
counting and the margin of 5 were chosen on 400 other questions of each part from there, and were committed before the choice saw
a hidden question.

**It did not pass. By the rule, experts do not help here.** Nothing of them is used by the hub.

| Loss for each character | One add-on | The right expert | The hub's choice | Choice better than one by | Seeds differ by |
|---|---|---|---|---|---|
| Maths | 0.3371 | 0.3390 | 0.3424 (0.3413, 0.3438, 0.3422) | -0.0054, clearly worse | 0.0025 |
| Databases | 0.1585 | 0.1598 | 0.1598 (0.1602, 0.1588, 0.1603) | -0.0013 | 0.0076 |
| Science | 0.5957 | 0.5669 | 0.6153 (0.6175, 0.6162, 0.6122) | -0.0196 | 0.0207 |
| General | 0.5917 | 0.5871 | 0.5899 (0.5892, 0.5901, 0.5903) | 0.0018 | 0.0025 |
| **Average** | **0.4208** | **0.4132** | **0.4269** | **-0.0061** | **0.0034** |

Right answers, with the hub's choice: maths 2.7 %, databases 7.7 %, science 47.3 %, on average 19.2 % against 19.0 % for the one
add-on. The seeds differ by 1.0 %.

The choice itself was good, on 200 questions of each part and all in English:

| | Sent there | Of these belong there | Of its questions get there |
|---|---|---|---|
| Maths | 204 | 95.6 % | 97.5 % |
| Databases | 201 | 99.5 % | 100 % |
| Science | 167 | 98.2 % | 82.0 % |
| General | 228 | 83.3 % | 95.0 % |

So the reason is not a bad choice. Being right gains little, and being wrong costs much: the 36 science questions that went elsewhere
had a loss of 0.775, against 0.535 with their own expert and 0.589 with the one add-on. The questions that were sent right have
exactly the scores they had before. This was no measurement of the pass mark for the choice: that needs rephrased questions too,
and there the choice will do worse.

### Looked at afterwards

This was thought of after the result, so it proves nothing. If General were the add-on that learned everything, a question that is
missed would lose little. Put together from the scores above, that has an average loss of 0.4193 against 0.4208: better by 0.0015
while the seeds differ by 0.0034. That does not pass either, and it took 840 steps of training and not 480.

### What this does not say

The model has 135 million parameters, each add-on had 120 steps, and the topics are few and small. A larger model, longer training
or topics that get in each other's way may give another result. Not measured.

### The first run was thrown away

It ended on 28 December 2026 and measured a fault in the script, not experts. For speed the script trains in half precision, and
PyTorch kept the converted weights of the add-on for a whole round. So no step saw what the steps before it had done, and the
weights ran off in one direction. Every trained model was far worse than the untrained one:

| Loss for each character | Maths | Databases | Science | General |
|---|---|---|---|---|
| Untrained | 0.489 | 0.304 | 0.988 | 0.624 |
| One add-on, mean of three seeds | 5.376 | 3.787 | 3.089 | 3.310 |
| The right expert, mean of three seeds | 1.461 | 1.283 | 1.627 | 1.373 |

By the rule this was "experts do not help": 2.454 better on average, but the seeds differed by 2.594. It says nothing either way,
because nothing was learned. On 24 steps of the maths examples, the loss went from 2.32 to 2.25 with the fault, from 1.95 to 1.16
without it, and from 1.92 to 1.16 in full precision. Potluck's own training does not use half precision and never had this fault.

The fault was corrected, and the script now stops when an add-on does not learn. The rule, the data, the seeds, the questions and
the settings are the same as before.

## Results: the larger model

**It did not pass either, so experts are not built.** Run on 28 and 29 December 2026 with SmolLM2-1.7B-Instruct, by the rule and
the plan above, both committed before. The mean of the three seeds, and each seed in brackets.

### The right expert against one add-on: missed, narrowly

| Loss for each character, lower is better | Untrained | One add-on | The right expert | Better by | Seeds differ by |
|---|---|---|---|---|---|
| Maths | 0.348 | 0.2050 (0.2046, 0.2063, 0.2040) | 0.2048 (0.2045, 0.2052, 0.2046) | 0.0002 | 0.0024 |
| Databases | 0.199 | 0.0782 (0.0765, 0.0794, 0.0787) | 0.0762 (0.0768, 0.0760, 0.0758) | 0.0020 | 0.0030 |
| Science | 0.855 | 0.4420 (0.4498, 0.4416, 0.4346) | 0.4303 (0.4300, 0.4345, 0.4266) | 0.0116 | 0.0152 |
| General | 0.525 | 0.4642 (0.4657, 0.4639, 0.4630) | 0.4622 (0.4608, 0.4636, 0.4622) | 0.0020 | 0.0028 |
| **Average** | 0.482 | **0.2973** | **0.2933** | **0.0040** | **0.0041** |

| Right answers | Untrained | One add-on | The right expert | Better by | Seeds differ by |
|---|---|---|---|---|---|
| Maths | 43.5 % | 54.3 % (55.5, 53.5, 54.0) | 51.7 % (49.5, 56.0, 49.5) | -2.7 % | 6.5 % |
| Databases | 0.5 % | 23.2 % (24.0, 21.0, 24.5) | 26.2 % (27.5, 22.5, 28.5) | 3.0 % | 6.0 % |
| Science | 50.5 % | 66.8 % (68.5, 68.0, 64.0) | 65.7 % (69.5, 60.5, 67.0) | -1.2 % | 9.0 % |
| **Average** | 31.5 % | **48.1 %** | **47.8 %** | **-0.3 %** | **2.5 %** |

The right expert had the lower loss on all four parts, but on none by more than the seeds differ. On average the gain is 0.00398 and
had to be more than 0.00408. That is very close, and it is the best case: no choice can be right more often than always.

### The hub's own choice against one add-on: failed

This one decides.

| Loss for each character | One add-on | The right expert | The hub's choice | Choice better than one by | Seeds differ by |
|---|---|---|---|---|---|
| Maths | 0.2050 | 0.2048 | 0.2070 (0.2067, 0.2077, 0.2066) | -0.0020 | 0.0024 |
| Databases | 0.0782 | 0.0762 | 0.0762 (0.0768, 0.0760, 0.0758) | 0.0020 | 0.0030 |
| Science | 0.4420 | 0.4303 | 0.4668 (0.4655, 0.4703, 0.4645) | -0.0248, clearly worse | 0.0152 |
| General | 0.4642 | 0.4622 | 0.4640 (0.4627, 0.4657, 0.4637) | 0.0002 | 0.0030 |
| **Average** | **0.2973** | **0.2933** | **0.3035** | **-0.0061** | **0.0041** |

Right answers, with the hub's choice: maths 52.0 %, databases 26.2 %, science 64.5 %, on average 47.6 % against 48.1 % for the one
add-on. The seeds differ by 2.8 %.

The choice sent every question where it had sent it for the small model, so its table there holds here too. The reason is also the
same: the 36 science questions that went elsewhere had a loss of 0.601, against 0.420 with their own expert and 0.448 with the one
add-on. The questions that were sent right have exactly the scores they had before.

### Looked at afterwards, again

With the add-on that learned everything as General, the average loss is 0.2966 against 0.2973: better by 0.0007 while the seeds
differ by 0.0041. As said before the run, this decides nothing. It would not pass either.

### What both models say together

- Training helped much, on both models. Splitting the same training over experts added little: at best 1.8 % less loss on the small
  model and 1.3 % on the larger one, if every question reached the right expert.
- A wrong choice cost more than a right one gained, on both models. So the hub's choice lost, by 0.0061 each time.
- The larger model starts low on maths, so it may have seen these maths questions before. That would hold for both sides of the
  comparison, but it leaves less for a maths expert to add. Not checked.
- Still not measured: longer training, more or other topics, topics that get in each other's way, other languages, other models.
