# Dispatching the Implementer

Part of superpowers:subagent-driven-development. Step 1, before every
dispatch. Step numbers below are SKILL.md's task-loop steps.

Record BASE (`git rev-parse HEAD`) before dispatching — the review package
and fix-round diffs need it. When this is the **first** task of a feature,
record the same value a second time as FEATURE_BASE and keep it for the whole
feature: step 6 collapses `FEATURE_BASE..HEAD`, and handing it the last task's
BASE instead would collapse only that task — and mark the feature started in the
same breath: `br update <feature-id> --status in_progress`, which step 6's
`close-feature` closes at the boundary. Mark the task started:
`br update <task-id> --status in_progress`. For the epic's first feature, FEATURE_BASE is
the exception: When HEAD is still the unpublished `chore(spec)`/`chore(plan)` carrier commit, use `HEAD~1` instead, so the carrier folds into the first feature's commit.
BASE stays HEAD, so the first task's review never sees the plan.

- **Task brief:** the task's full body lives in the task bead's `design`
  field and its done-test in `acceptance_criteria` (both written by
  writing-plans). Run this skill's `bash scripts/task-brief <task-id>` and
  `bash scripts/task-brief <task-id> acceptance_criteria` first — they validate the
  bead exists and that each field is non-empty, and print nothing, so neither
  enters your context. A blank done-test is worth catching here: the task
  reviewer is dispatched against that same field, so an empty one leaves the
  review with no bar. Compose the dispatch so the brief stays the single
  source of requirements. Your dispatch should contain: (1) one line on where
  this task fits in the project; (2) the command `br show <task-id>` — whole
  bead, which is what prints `design` and `acceptance_criteria` together —
  introduced as "run this first — it is your requirements, with the exact
  values to use verbatim", and `br show <epic-id> --json | jq -r '.[0].notes'`
  for the Global Constraints that bind every task (the template's
  `[CONSTRAINTS_SOURCE]`);
  (3) interfaces and decisions from earlier tasks that the brief cannot
  know; (4) your resolution of any ambiguity you noticed in the brief;
  (5) the report-file path and report contract. Exact values (numbers,
  magic strings, signatures, test cases) appear only in the brief. Never
  make a subagent read the whole epic.
- **Report file:** name the implementer's report file
  `<workspace>/<task-id>-report.md` and put it in the dispatch prompt. The
  implementer writes the full report there and returns only status, commits,
  a one-line test summary, and concerns.
- A dispatch prompt describes one task, not the session's history. Do not
  paste accumulated prior-task summaries ("state after Tasks 1-3") into
  later dispatches — a real session's dispatch hit 42k chars of which 99%
  was pasted history. A fresh subagent needs its task, the interfaces it
  touches, and the global constraints. Nothing else.
- The dispatch carries the no-subagents contract (it is in the
  implementer template): the implementer never dispatches subagents —
  not helpers, and never a reviewer. Review arrives from you, after the
  report. In real sessions, every reviewer a worker spawned duplicated
  the task review the controller dispatched anyway — a full extra
  review seat per task.
- If an earlier task parked a finding in the area this task touches, carry
  a pointer to that task's parked comment (`br show <earlier-task-id>`) in
  the dispatch.
- Record the implementer's agent identity from the dispatch result —
  fix-loop rounds 1-3 resume this agent.
- Never dispatch multiple implementation subagents in parallel (conflicts).
