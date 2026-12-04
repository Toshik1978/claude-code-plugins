# The Pre-flight Scan

Part of superpowers:subagent-driven-development. Run it once, before dispatching
the first task.

Before dispatching the first task, scan the plan once for conflicts, writing
down what you checked as you check it:

- tasks that contradict each other or the epic's Global Constraints
- anything a task's brief explicitly mandates that the review rubric
  treats as a defect (a test that asserts nothing, verbatim duplication of a
  logic block)

The scan's output is a table, not a verdict. One row for every pair of tasks
that share a file or an interface: the two tasks, what one produces against
what the other consumes, and what you found. One row for every task: whether
its own brief agrees with itself — the tests it specifies against the code it
specifies, the files it creates against the files it later touches. "The scan
is clean" without those rows is not a scan you ran.

Write the table to the epic as a comment — it is durable there, and it stays out
of your context once written:

```bash
br comments add <epic-id> "preflight scan
| tasks | produces vs consumes | finding |
| --- | --- | --- |
| <id> / <id> | <interface> | <clean, or what conflicts> |
..."
```

Rule on everything the table surfaces before execution begins — each finding
against the task text that mandates it, with the epic's `design` as the binding
authority — and record each ruling beside its row
(`br comments add <epic-id> "Ruling: …"`). Then dispatch the first task. If the
scan is clean, proceed without comment beyond the table itself. The review loop
remains the net for conflicts that only emerge from implementation.
