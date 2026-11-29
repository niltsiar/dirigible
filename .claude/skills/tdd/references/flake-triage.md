# Flake triage

## Run the triage first

In this order:

1. Record in `decisions.tsv`, with the result `flake`, the load average at the failure and the heavy commands just before it (disk images, benches, builds in another worktree). A land.sh flake row gives the load at the end of the check. Quote in that row each `wiki: <test>: <page>` line of `scripts/run-checks.sh`, and read the page for an earlier triage of the test. When the load was high, run the loops of step 2 under load with `scripts/test-stress.sh --filter '<test>' --runs <n> <folder>` (no `with-lock.sh` word: it takes the lock and makes the load). Pick `--runs` so that the runs fit the hold (header of that script). The disk flush is its own check: when a write wait or a finish wait fails only next to tests that save packages, at any CPU load, add `--sync-load`. After a push check that ends in exit 124 or prints `over its limit`, copy `.build/test-shards/steps.log` of the tree into the row before the worktree goes: the last `start` line with no `end` line names the hung step.
2. Run the full suite and the test alone, 15 times each.
3. For a flake on a limit (a timeout or a product timer), compare the duration of the test with its limit on the branch and on `main` in each loop run. A time near the limit on `main` shows a flake of `main`. A pass count alone decides nothing. A wait that fails at the hang bound (`waits-and-limits.md` in this folder) is a hang: its `WAIT` lines name the open wait.
4. Repeat the same loops on `main`. A new flake is "outside the run" only after they pass on `main`. "The diff does not touch the test" and a backlog watch line are not a triage.

## Find the cause

- Make the flaky test deterministic, or delete it when the cause is in the test itself. Do not retry until green; a push check rerun needs this triage.
- When only the full suite fails and the test passes alone, a rerun proves nothing. Check the test for a wall-clock dependency. Then read the diff of the slice where the flake first came, with its test helpers, hooks, and gates. New test code can hold a shared resource, also when the failing test does not touch the changed code.
- To check for a wall-clock dependency, block the main actor once, early in the test (for example `Thread.sleep` inside a `@MainActor` call, not `Task.sleep`), starting at 1 s. Raise the time until the test fails with the same values as the full run.
- Look for a process-wide resource in the code under test and in the test code. Parallel tests share these: a file descriptor, a lock, a temporary path, an environment variable, the main actor, a serial queue, the threads of the Swift concurrency pool, a user preference of the Mac, the key window. `test-harness.md` in this folder gives the fixes for the key window, the pool, preferences, and seams.
- A static counter, a shared singleton (`DeviceList.shared`), or a system device that the audio server adds for the life of the process is process-wide too: parallel tests share it. The audio server adds `CADefaultDeviceAggregate-<pid>-0` when a graph opens an output device, and it changes a shared device list for each later test. A disk flush is process-wide too: a running `F_FULLFSYNC` of any thread delays each write of the process.
- For a failure that repeats on each run, `Self._printChanges()` in the counted SwiftUI body names the changed dependency. For a timing flake, keep the diagnostics in memory and print them after the assert.
- When a red run is a cluster of unrelated wait-limit failures, find the holder with the monitor (`Tests/DirigibleAudioTests/FlakeMonitor.swift`, run by `scripts/flake-monitor/loop.sh`), not more repeat runs. Write the holder in `decisions.tsv`.
- When product code holds it, it is a finding against the plan, not a test fix. When test code holds it (for example file writes in the `init` of a `@MainActor` suite), move that work off the actor. When the load of other tests holds it (GB writes, child processes, disk images), run those tests in a separate process.
- A change to a shared test helper or to the suite speed changes the timing of every test. After such a change, search every suite for the shape it exposes, not only the suites of the run.

## Prove the fix

- A test moved behind the slow gate, a longer limit, or a smaller fixture is a workaround that weakens a gate. Log it as open in `decisions.tsv`. After the root-cause fix, undo it and prove the undo with the same loop.
- The proof of a flake fix is a mutation that reproduces the exact failure value of the flake: red on the old code, green on the new code. A saturated value (silence, a guard that fired) comes from every cause that trips the same guard.
- Then show a threshold: fill the suspected resource on purpose (as many holders as the pool is wide, held past the limit), and stay green one step under it (one holder fewer, or a shorter hold). The test and the test runner need that resource too, so prove the hold with a measurement after it (the time past the limit), not with a wait or an assert during it.
- Commit a flake fix only after the failing command passes as many times in a row as it took to expose the failure. That loop is a regression check, not a proof, and a process sample that shows the holder gone is not a proof either.

## Time box

- A flake hunt stops after 2 h of agent time. Count the time across all agents of the hunt, also after a hand-off.
- At the limit, move the flaky test behind the `DIRIGIBLE_SLOW_TESTS` gate (the real-time tier). `scripts/check-waits.sh` refuses more `isIntermittent`, `"quarantine:`, or `.disabled(` lines in the `Tests/` total than at the reference, in each mode, so no commit adds a quarantine of any form. A move of a line passes. `isIntermittent: true` also passes when the assert fails on every run.
- Add a FLAKE item with status next that names the test, the run, the triage, and an expiry date 7 days on.
- Write the defect class of the moved test and the test that still finds it in the FLAKE item.
- A test that guards the No data loss rule or the Real-time thread rule (**Safety** in `CODING_STANDARDS.md`) needs a deterministic test of the same behavior that still runs in the suite. Name it in the FLAKE item: `still checked by <test name>`. With no such test, do not move it: the hunt goes to the user as an item with status next.
