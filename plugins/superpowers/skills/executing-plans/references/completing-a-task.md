# Completing a Task

Part of superpowers:executing-plans. Step 4: the completion contract (step 3)
is met.

Run `bash scripts/task-done <task-id> "$BASE" -- <test command>` — the script
lives in this skill's directory, but runs with the repository root as the
working directory, since it runs the test command in that cwd (spelled out
in full: `bash <this skill's directory>/scripts/task-done <task-id> "$BASE" -- <test command>`)
— with the test command the task bead names for the whole task. It runs the
tests and keeps the full output in the workspace; if they fail it prints the
tail, and — only if they pass — it closes the task through
`../subagent-driven-development/scripts/close-task`, which lands the closed
bead inside the task's own commit, then records provenance on the bead:
`commits <base7>..<head7>, tests: <command> → exit 0 — <last line>`. On success that
line, printed as `recorded: …`, is all it prints.

Make task-done the only tool call of its message: its result decides what comes next.

Read task-done's stderr before its exit code. `task-done: test command
exited N; <task-id> NOT closed` means the tests failed and nothing changed,
whatever N is — a test runner's own exit status can be 1 or 2. The codes
below apply only when that line is absent.

- exit 0: done. Mark the todo complete and take the next task — unless the result
  carries a note starting `superpowers checkpoint:` (the mod appends it when the
  context is large; the only turn end this skill sanctions). Then end your turn with
  exactly `Checkpoint: <epic-id>` and make no further tool call — any further call
  cancels it; the session compacts and resumes itself, per Setup in SKILL.md. No
  note (a headless run, or no mod) is not a stop.
- a failing test command: task-done exits with the command's status and
  changes nothing — the task is not complete. Finish it and run task-done again.
- exit 2 means the bead is closed but its state did not land in a commit —
  published HEAD, no task commit, or a `sync`/`add`/`amend` failure after the
  close — leave `.beads/` staged and let the next work commit carry it. The
  provenance comment was still recorded — unless task-done's stderr says
  recording it failed, in which case add it yourself with the line it printed.
  (Exit 2 is also task-done's own usage error — a missing `--`, a bad BASE, or
  an id with no epic root — in which case nothing ran and its stderr says so.)
- exit 1 means close-task refused *before* closing anything — something outside `.beads/` was staged, an argument was wrong, or the `br close` call itself failed. Nothing was closed.
  Its stderr names the cause; read it rather than assuming the index. The one
  cause that is not a caller error: `br close` refusing because the task is
  already closed, which means an earlier run already closed it and amended
  `.beads/` into the task's commit — read `git log` and record provenance
  against the commit already there instead of running it again.
