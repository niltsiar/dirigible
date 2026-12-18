# Review guide

Rank a defect that a test or a user can see as important, and report at most five nits.

- A defect with a visible effect is a wrong result for a valid input, a crash, data loss, a broken session save or load, or a fault on a real-time audio thread. Safety in `CODING_STANDARDS.md` has the rules.
- A nit is a name, a comment, or a style point with no visible effect.
- Leave to `make lint` and `make check-docs` what they enforce: give no finding on it.
- Cite `file:line` for each claim about behavior, from a line that you read.
- Give no finding for a path that no caller reaches. Search for the callers before you report an edge case of a path.
