# The Judged Plan Skip

Part of superpowers:brainstorming. Read before you propose the skip at "A
Project" step 6 — a project only; a small change always goes to writing-plans.
`bash ../subagent-driven-development/scripts/…` paths here are relative to the
skill's directory, `brainstorming/`.

## Proposing it

If the spec is genuinely self-describing and the work
is small — the epic already names every file to touch and there are only one or
two — you may propose going straight to execution instead of writing a plan.
Make it a concrete proposal with your recommendation and wait for the answer;
that is stop 3, and it is legitimate. Judge it honestly: a plan is cheap next to
an implementer guessing at an interface. Going quiet instead of either writing
the plan or proposing the skip is the failure this gate exists to prevent.

## Where the skip goes

If your human partner approves the skip, implement the work
yourself in this session, against the epic's spec (`br show <epic-id>` — whole
bead, so you get the `acceptance_criteria` too; on this path there are no task
beads, so the epic's criteria are the only bar the work has). Do NOT route it
through executing-plans or
subagent-driven-development: both start from `br ready --epic <epic-id> --type task --json`, and
without writing-plans there are no task beads and no Global Constraints in the
epic's `notes` for them to read. Instead:

- mark the project started: `br update <epic-id> --status in_progress` — this
  path has no task beads, so the epic's own status is the only signal that work
  began; finishing-a-development-branch closes it at integration
- follow superpowers:test-driven-development for the work itself
- one commit per feature, per
  [commit discipline](../../using-superpowers/references/commit-discipline.md).
  Record `FEATURE_BASE=$(git rev-parse HEAD)` and run
  `br update <feature-id> --status in_progress` before starting a feature (When HEAD is still the unpublished `chore(spec)`/`chore(plan)` carrier commit, use `HEAD~1` instead, so the carrier folds into the first feature's commit), commit as
  you go with `git add .beads/` so bead churn never earns its own commit, and
  close the feature when it lands with
  `bash ../subagent-driven-development/scripts/close-feature <feature-id> "done" "$FEATURE_BASE" "<subject>"`,
  which collapses those commits into one and closes the bead into it. Exit 2 means
  the bead is closed but the collapse did not happen — leave `.beads/` staged for
  the next commit; exit 1 means it refused before closing anything, and its stderr
  names why.
- then invoke superpowers:finishing-a-development-branch, which closes the epic
  and presents the integration menu
