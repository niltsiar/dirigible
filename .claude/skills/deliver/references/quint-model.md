# A step list, and a Quint model from it

Decision 0089 says when a model is due and gives the commands. Keep the list and the model in the run folder.

1. **List.** Write each state variable and each step with its `file:line`. Leave out a step that has no line in the code. Mark each `await`, timer, queue hop, and callback: another event can come in there.
2. **Model.** Write one action for each step, with a small state. Write each rule as an invariant. Copy each guard as the code has it. Where the code has no guard, the model has none.
3. **Test the model.** Write a `run` for each normal order, and show that the model permits it. For each invariant, remove one guard, show that Quint reports the violation, and put the guard back.
4. **Search.** Use `quint run --invariant=<rule>`. For a small state, use `quint verify`.
5. **Go back to the code.** Read the code again along each violation. Try to refute it with the real queues, limits, and locks. A real order becomes a failing test. For a wrong model, correct the model and count the correction.

**Limits.** `quint run` tries random orders, so no violation is no proof. A step that the list leaves out hides its faults. Report what the search and the model leave out.

Most faults show in step 1. When a call is missing on some paths, stop there and write one test over all paths.
