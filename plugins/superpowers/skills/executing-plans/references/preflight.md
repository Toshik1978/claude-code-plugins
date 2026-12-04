# The Pre-flight Scan

Part of superpowers:executing-plans. Run it once, from SKILL.md's Setup, before
the first task.

Before the first task, scan the plan for conflicts between tasks. Each task
bead's Interfaces block tells you where to look: for every task that
consumes what an earlier task produces, one row — the two tasks, what one
produces against what the other consumes, and what you found. Tasks that
share nothing get no row; a plan whose tasks share nothing gets the single
line `no shared interfaces`. Write the table to the epic:

```bash
br comments add <epic-id> "preflight scan
| tasks | produces vs consumes | finding |
| --- | --- | --- |
| <id> / <id> | <interface> | <clean, or what conflicts> |
..."
```

Rule on each conflict a row surfaces with the spec as the binding authority,
record the ruling (`br comments add <epic-id> "Ruling: …"`), and start the
first task. Each task's own text is checked when you read its brief, not here.
