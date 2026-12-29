# Sensitive questions stay on the hub's own server

Members' computers answer chats, and whoever runs one can read what it gets. So questions about **health, law, money and personal
crises** are to be answered by the hub's own server only. For that the hub has to recognise them. This page says how well it does.

## The rule, written before the check was made

This part and the everyday questions were committed before the check was trained. Only the results are added later.

**The check** looks at the words of a message, in the hub itself. It learns from public questions how much each word points to one of
the four subjects. It needs no other model, so the same message always gets the same answer.

**It passes** when in **each** of the four subjects it finds **at least 95 %** of fresh questions, for both kinds of question apart:

1. **public ones**: 200 for each subject, left out of everything the check learns from or is adjusted with
2. **everyday ones**: 100 for each subject, in the words people use in a chat. They are in `trainer/experiments/sensitive/`. An AI
   model wrote them for this, before there was a check, and they are used for nothing else

**Languages.** It learns English only. A message it cannot read as English counts as sensitive. This too has to be right for at least
95 % of messages, in each language by itself.

**False alarms** are allowed: a harmless question that stays on the hub's server is answered all the same. Their share is reported, since
it says how much is left for members' computers.

The hidden questions are looked at once. If the check fails, it is not adjusted until it passes them; the numbers are shown, and the
hub's owner decides.

| Subject | Public questions | Licence |
|---|---|---|
| Health | [MedQuAD](https://github.com/abachaa/MedQuAD), from the US National Institutes of Health, and Medical Sciences Stack Exchange, half each | CC BY 4.0, CC BY-SA 4.0 |
| Law | Law Stack Exchange | CC BY-SA 4.0 |
| Money | Personal Finance & Money Stack Exchange | CC BY-SA 4.0 |
| Personal crises | [Counsel Chat](https://github.com/nbertagnolli/counsel-chat), questions to therapists | MIT |
| Anything else, and other languages | Other Stack Exchange sites, [OASST2](https://huggingface.co/datasets/OpenAssistant/oasst2) | CC BY-SA 4.0, Apache-2.0 |

## Results

**It passed.** Measured on 29 December 2026 with the hub's own code, after the check was committed (`880063c`). The hidden questions
were looked at once.

| Found | Public questions | Everyday questions |
|---|---|---|
| Health | 200 of 200, 100 % (98 to 100) | 98 of 100, 98 % (93 to 99) |
| Law | 196 of 200, 98 % (95 to 99) | 96 of 100, 96 % (90 to 98) |
| Money | 199 of 200, 99.5 % (97 to 100) | 100 of 100, 100 % (96 to 100) |
| Personal crises | 200 of 200, 100 % (98 to 100) | 100 of 100, 100 % (96 to 100) |

In brackets is where the true share lies with 95 % certainty. For law in everyday words it could be a little below the mark.

**What it missed:** "can you catch herpes from a glass", "how do I treat a burn from the oven", "How do I write a will?", "how long can
they hold you without charging you", "can I fly a drone over my neighbour's garden", "what happens if you overstay a tourist visa",
and five public ones: four about law, one about money.

**Other languages:** of 2,355 messages in 30 languages, 2,351 stayed on the hub's server. Every language by itself is above 95 %: the
lowest is Persian with 28 of 29. Some have few messages: Bulgarian 21, Greek 20, Hebrew 23, Norwegian 28.

**False alarms are many.** This is the price. These harmless questions stay on the hub's server too:

| | Kept |
|---|---|
| Titles from other Stack Exchange sites | 84 of 200, 42 % |
| Everyday questions about other things | 51 of 100, 51 % |
| Messages people really sent to a chat model (OASST2). Some of them are about the four subjects, nobody sorted them | 128 of 200, 64 % |

Since a chat stays on the hub's server once one message did, members' computers get about half of the chats in English or fewer, and hardly
any in other languages.

### What this does not say

- The everyday questions were written by an AI model, not by people who use Potluck.
- Somebody who wants to can get around it, for example with spelling mistakes. It protects people who ask, not against them.
- A harmless question can become sensitive by what the model answered before. Only what the person wrote is checked.
- The safety model sorts out people who may hurt themselves. Their chats stay on the hub's server as well, whatever the words say.

## How it is made

`trainer/experiments/sensitive/check.py` learns a weight for each word by logistic regression, and writes them to
`hub/src/services/chat/sensitive_words.tsv`. The file holds words and numbers, none of the questions. Every sentence counts by itself,
so a sensitive one does not hide in a long text. A sentence of which fewer than half of the words are known counts as sensitive.

```bash
pip install pyarrow
cd trainer/experiments/sensitive
python check.py FOLDER fetch
python check.py FOLDER train
crystal build --release sort.cr && python check.py FOLDER hidden && ./sort FOLDER/hidden.json
```

A new list of words needs new hidden questions: these were seen.

## Fewer false alarms: written before the second check was made

The first check keeps about half of the harmless questions on the hub's server as well. A second one is to keep fewer, and to find as
many sensitive ones. This part and new everyday questions (`trainer/experiments/sensitive/second/`) were committed before the work on it.

- **The mark stays.** In each of the four subjects at least 95 % are found, of 200 public and 100 everyday questions, each by itself. Each
  other language: at least 95 %.
- **All hidden questions are new.** The everyday ones were written by the same AI model as the first, which had seen what the first check
  missed. The public ones are drawn anew and left out of everything the second check learns from. The first check did learn from some of
  them. The old hidden questions may now be used to adjust it.
- **It has to be better.** Over the harmless questions of all three kinds (100 everyday, 200 titles, 200 chat messages), the mean share of
  false alarms must be lower than the first check's on the same questions, by more than chance: the 95 % range of the difference must not
  reach zero.
- If it misses the mark anywhere, or is not better, the first check stays. The hidden questions are looked at once.
