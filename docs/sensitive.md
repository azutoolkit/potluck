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
