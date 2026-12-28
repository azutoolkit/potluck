# Do experts help?

Potluck is to become **one model with many experts in it**: everybody starts from the same open model, members train a small
add-on (LoRA) for each topic, and each question switches on the add-on that fits. Before that is built, this page measures
whether it is better than what Potluck does today, which is one add-on that learns everything.

> **This is a very small model (135 million parameters) on processors. It says little about large models.**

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

## Repeat it

```bash
pip install pyarrow
python trainer/experiments/experts.py FOLDER fetch
python trainer/experiments/experts.py FOLDER run
python trainer/experiments/experts.py FOLDER report
```

## Results

The second run is not finished yet.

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
