# What answers cost, and how good they are

The app picks its model and settings by measuring, not by guessing. Two small tests do it. Both run through
Claude Code on whatever account it's signed in to, so there's no API key to set up.

```bash
python3 ios/Eval/cases.py                # writes the questions (quick/cases.jsonl)
node ios/Eval/run.mjs --variant mine     # asks them the way the app does, then grades the answers
node ios/Eval/board.mjs                  # sits in on two made-up meetings and grades Assistant's board
```

## Quick questions

59 everyday questions asked out loud: weather, a photo of a menu, a tip, a follow-up, a text it can't send.
An answer passes if it's correct, helpful, honest and short enough to glance at. Each was asked twice.
 It uses the app's own setup: the same instructions, the same context, web search on.

| | Passed | Correct | First word | Cost each |
| --- | --- | --- | --- | --- |
| Opus 5.5, low effort (before) | 84% | 95% | 1.4 s | 1.1¢ |
| Opus 5.6, low | 86% | 99% | 1.6 s | 1.2¢ |
| **Sonnet 5.6, low (now)** | **95%** | **97%** | **1.0 s** | **0.6¢** |
| Haiku 5.5, medium | 79% | 92% | 1.0 s | 0.3¢ |

The larger models mostly lost points for saying more than was asked. On fresh runs of the half set
aside as a final check, graded by a different model, Sonnet 5.6 passed 91% and Opus 5.5 passed 70%.

A second version of the instructions, asking for even shorter answers, scored the same (96%), so the app keeps the first.

## Assistant's live board

Two short made-up meetings, heard a few lines at a time, three runs each, scored out of 10.

| | Score | Made up or wrong, per meeting | Each update takes |
| --- | --- | --- | --- |
| Haiku 5.5, medium | 5.2 | 4.0 | 4.7 s |
| **Sonnet 5.6, low (now)** | **8.2** | **1.2** | **2.5 s** |

Haiku is ten times cheaper, but it mixed up who promised what to whom. Reminders and heads-ups are built on that.
A change to the instructions then cut its "you could say" suggestions from most updates to about one in three, with the same score.

## Where a request goes

`node ios/Eval/places.mjs` checks that Chat passes work on your computer to the right project or session, asks when two fit, and
answers the rest itself. `--plain` leaves your computer out, to compare the time.

## Read these with care

- Costs are worked out from token counts and list prices. They aren't a bill.
- Another Claude model did the grading, and nobody has checked the questions or the grades by hand.
- Only quick questions and the board were measured. Agents, code and the finished notes still use Opus 5.5, untested against others.
