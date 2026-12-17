# Resuming a Started Epic

Part of superpowers:subagent-driven-development. Something under the epic is
already closed or `in_progress`: this is a resumed session, or you are back from
compaction.

A task left `in_progress` with fix-round
comments is mid-loop: read its comments (`br show <task-id>`) and resume the
loop at the next round.

A feature whose status is `closed` is collapsed and
committed — skip it. A feature with closed tasks but no closed status is
mid-flight: resume at its first `br ready --epic <epic-id> --type task`, and its `FEATURE_BASE`
is the commit its first task started from, which the provenance comment on that
task records — or, for the epic's first feature, that commit's parent when it
was the unpublished `chore(spec)`/`chore(plan)` carrier.

A prompt starting `superpowers checkpoint:` is a resume after the session compacted
at a boundary on purpose, not a failure. A task close that armed it stopped you
before that task's provenance comment: if the task closed last has no `commits`
provenance comment, add it first, per [completing-a-task.md](completing-a-task.md) —
its commit is HEAD, and its range starts where the previous task's comment ends
(for the feature's first task, at the parent of the feature's first commit in
`git log`). Then resume at `br ready --epic <epic-id> --type task` and the first task it returns, and the next feature's FEATURE_BASE is the current HEAD — the
close that armed the checkpoint just collapsed the feature (or closed a task of a
feature still in flight, in which case that feature's `FEATURE_BASE` is the one
above). A task left `in_progress` without fix-round comments was started in the
same message as that close and may have committed since: check `git log`. If it
has, the HEAD meant in this paragraph is the commit before its first one. Pick the
task up where it stands (a finished commit goes to review); do not dispatch it
again. Run Setup's reads, then the Task Loop; do not wait for a human.
