# Reviewing the Task

Part of superpowers:subagent-driven-development. Step 3, every task review.
`bash scripts/…` paths here are relative to the skill's directory,
`subagent-driven-development/`; run each by its absolute path, from the working
tree you're executing in.

- Hand the reviewer its diff as a file: run this skill's
  `bash scripts/review-package <epic-id> BASE HEAD` and pass the reviewer the file path
  it prints (or, without bash: `git log --oneline`, `git diff --stat`,
  and `git diff -U10` for the range, redirected to one uniquely named
  file). The output never enters your own context, and the reviewer sees
  the commit list, stat summary, and full diff with context in one Read
  call. Use the BASE you recorded before dispatching the implementer —
  never `HEAD~1`, which silently truncates multi-commit tasks. Never
  dispatch a task reviewer without a diff file.
- **Reviewer inputs:** the task reviewer gets the same brief command, the
  report-file path, and the review-package path — plus the global
  constraints that bind the task and its review file: name it
  `<workspace>/<task-id>-review-<round>.md` (round 1 here) and put it in
  the dispatch as `[REVIEW_FILE]`.
- **What comes back:** the reviewer writes its full report to that file and
  returns a verdict line, one `Critical N / Important N / Minor N` line, a
  `file:line — what` line per Critical or Important finding, and the file
  path. That message is all that enters your context. Open the review file
  only to rule on a finding, to resolve a ⚠️ item, to record its Minor
  findings (fix-loop.md's first route), or to hand a finding on — read the section you need, not the whole file.
- The global-constraints block you hand the reviewer is its attention
  lens. Copy the binding requirements verbatim from the plan's Global
  Constraints section or the spec: exact values, exact formats, and the
  stated relationships between components ("same layout as X", "matches
  Y"). The reviewer's template already carries the process rules (YAGNI,
  test hygiene, review method) — the constraints block is for what THIS
  project's spec demands.
- Do not add open-ended directives like "check all uses" or "run race tests
  if useful" without a concrete, task-specific reason
- Do not ask a reviewer to re-run tests the implementer already ran on the
  same code — the implementer's report carries the test evidence
- Do not pre-judge findings for the reviewer — never instruct a reviewer to
  ignore or not flag a specific issue. If you believe a finding would be a
  false positive, let the reviewer raise it and adjudicate it in the review
  loop. If the prompt you are writing contains "do not flag," "don't treat X
  as a defect," "at most Minor," or "the plan chose" — stop: you are
  pre-judging, usually to spare yourself a review loop.
