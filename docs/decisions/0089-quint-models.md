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

The same method then covered each place of the app and of the build scripts where a model can help.

| Measure | Result |
|---|---|
| Places, and models | 16 places, 15 models |
| Faults | about 65 faults, nearly all from the list of states, steps, and waits |
| Faults that only the search found | 10, half of them small or of no value to a user |
| The place with the most everyday harm: typed text that is lost | no model; a list of all commands found it |

## Decision

- When a plan changes the order of events, and a wrong order can lose audio or edits, write a step list first: each state, each step with its `file:line`, and each wait where another event can come in.
- Write a model from the list when three or more sources meet at waits. Write both in the plan phase, before the code.
- When each path must make the same call, write no model. Write one test over all paths.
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
