# A step list, and a Quint model from it

Decision 0089 gives the reasons and the Java version of `verify`. Keep the list and the model in the run folder.

1. **List.** Write each state, each step with its `file:line`, and each wait where another event can come in: an `await`, a timer, a queue hop, or a callback. Leave out a step that has no line in the code. Each real fault becomes a failing test.
2. **Model.** When three or more sources meet at waits, write a model from the list. Write one action for each step, with a small state. Write each rule as an invariant. Copy each guard as the code has it. Where the code has no guard, the model has none.
3. **Test the model.** Write a `run` for each normal order, with a name that ends in `Test`, and show with `quint test` that the model permits it. For each invariant, remove one guard, show that Quint reports the violation, and put the guard back.
4. **Search.** Use `quint run`. For a small state, use `quint verify`.
5. **Go back to the code.** Read the code again along each violation. Try to refute it with the real queues, limits, and locks. A real order becomes a failing test. For a wrong model, correct the model and count the correction.

## Commands

`limited` ends a command after 120 seconds, with exit 142: report that search as not complete. Exit 1 is a violation or an error. `verify` starts a server, so give each call a free port of its own.

```bash
limited() { perl -e '$t = shift; $p = fork; if (!$p) { setpgrp(0, 0); exec @ARGV } $SIG{ALRM} = sub { kill -15, $p; exit 142 }; alarm $t; waitpid $p, 0; $r = $? >> 8; kill -15, $p; exit $r' 120 npx --yes @informalsystems/quint@0.35.1 "$@"; }
limited test --backend=typescript --main=<module> --max-samples=1000 <file>.qnt
limited run --backend=typescript --main=<module> --invariant=<rule> --max-samples=2000 --max-steps=20 <file>.qnt
limited verify --main=<module> --invariant=<rule> --max-steps=5 --server-endpoint=localhost:<port> <file>.qnt
```

The first `verify` downloads Apalache. The `run` and `test` commands name the `typescript` backend, because the other one downloads a binary.

## Limits

`quint run` tries random orders, so no violation is no proof. `quint verify` looks only at the first `--max-steps` steps. A step that the list leaves out hides its faults. Report what the search and the model leave out.

Most faults show in step 1. When a call is missing on some paths, stop there and write one test over all paths.
