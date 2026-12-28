# 0089. Quint: one model of a risky order of events, before its code

- Status: accepted
- Date: 2026-12-28

## Context

Some faults need a rare order of events: a microphone prompt that the user answers during a Quit, or a window that closes while a copy still writes. A test finds such an order only when its author thinks of it. [Quint](https://quint.sh) is a specification language with a search: a model lists the events, and the tool tries their orders against a rule.

A trial modeled the end of a take: Record, Stop, Close, Quit, the prompt, the device writers, and the second copy.

| Measure | Result |
|---|---|
| Old faults found by an agent that did not know them | 2 of 2 |
| New faults of the code of that day | 4, each with a test that failed first |
| Time of an agent for one model | 24, 32, and 46 minutes, with no build |
| Size of the model of that day | 604 lines |
| Test that plays 17 orders of the model | 218 lines, in place of 90 lines of tests |

The agents suspected most of the orders while they read the code for the model. The search then proved them, and it showed that the limits of the model hold no other bad order.

## Decision

- Write a model when a change adds or changes a rule about the order of events, three or more independent sources send these events, and a wrong order loses audio or edits. Write it in the plan phase, before the code.
- Give the model one rule in words of the user, for example "each frame before the stop is in a file, or the user agreed to lose it".
- For a bad order that the code permits, write a failing test of the app, then the fix. The test stays.
- The model does not go into the repository. It copies the code by hand, so it is wrong after the next change of that code.
- Run it with `npx @informalsystems/quint run --invariant=<rule> <file>.qnt`. `quint verify` does a complete search of a small model and needs Java 17.

## Consequences

- No build, test, or release needs Quint.
- A search proves the model, not the code. A step that the model leaves out hides its faults.

## Alternatives considered

- **Keep the model and a test that plays its orders.** The test found both old faults when they were put back. Rejected: it adds more lines than it can replace, and each change of the Quit code needs a change of the model too.
- **No models.** Rejected: one of the four new faults was left by the fix of an old one, after a review and a test of that fix.
