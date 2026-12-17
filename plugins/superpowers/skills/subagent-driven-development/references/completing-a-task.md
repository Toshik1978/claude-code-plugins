# Completing a Task

Part of superpowers:subagent-driven-development. Step 5: the review came back
clean — or every open finding is parked with a ruling at the cap.

- `bash scripts/close-task <task-id> "review clean" <BASE>`, by its absolute
  path, from the working tree you're executing in — BASE is the commit you
  recorded before dispatching. It closes the bead, flushes, and amends `.beads/`
  into the task's own commit, then prints the post-amend short SHA. Record
  provenance against that SHA, not the one the implementer reported:
  `br comments add <task-id> "commits <base7>..<head7>; <one-line implementer summary>"`
- after a tripped breaker, the same call with `"<K> parked"` as the reason
- exit 2 means the bead is closed but its state did not land in a commit —
  the branch is published, the task produced no commit, or a `sync`/`add`/
  `amend` call failed after the close. `.beads/` is staged; the next task's
  commit carries it. Exit 1 means it refused *before* closing anything —
  something outside `.beads/` was staged, an argument was wrong,
  or the `br close` call itself failed. Nothing was closed. Its stderr names
  the cause; read it rather than assuming the index. The one cause that is not
  a caller error: `br close` refusing because the task is already closed, which
  means an earlier run already closed it and amended `.beads/` into the task's
  commit — read `git log` and record provenance against the commit already
  there instead of running it again.

Make the close the only tool call of its message: its result decides what comes next.

When the close result carries a note starting `superpowers checkpoint:` (the mod
appends it when the context is large; it is the only turn end this skill
sanctions), end your turn with exactly `Checkpoint: <epic-id>` and make no further
tool call, even before the provenance comment — any further call cancels the
checkpoint, and the resume adds the comment. The session compacts and
resumes itself, per [resuming.md](resuming.md). A result without the note
(a headless run, or no mod) is not a stop: go on to the next task.

A bead close never gets its own commit — see
[commit discipline](../../using-superpowers/references/commit-discipline.md).
While the fix loop is running each round is a new commit, never an amend of the
previous round, because the scoped re-review diffs `FIX_BASE..HEAD` and amending
`FIX_BASE` would destroy the package that review reads. The close amend above is
not an exception: it lands on the task's final commit, fix-round or not, and the
provenance comment you write after it carries the post-amend SHA.

None of those commits reaches the branch. They are working state — the ranges the
review machinery diffs and the trail a compacted controller recovers from — and
SKILL.md's step 6 collapses the whole feature into one commit once its last task is closed.
