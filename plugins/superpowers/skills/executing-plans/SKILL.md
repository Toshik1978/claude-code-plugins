---
name: executing-plans
description: Use when executing an implementation plan in the current session as the implementer yourself — your human partner chose Native (inline) execution, or no subagent tool is available
---

# Executing Plans

Execute the plan yourself, task by task, in this session: no implementer
subagent per task, no reviewer per task. One fresh-context review of the
whole branch at the end.

**Announce at start:** "I'm using the executing-plans skill to implement this plan natively."

**Why Native:** Subagent-driven development pays for a fresh implementer
and a fresh reviewer on every task, each re-reading the codebase from zero.
Native execution pays for one context (yours) plus one reviewer at the end.
What it gives up is a fresh context per task and a second pair of eyes per
task. This skill keeps what those two things bought, by other means: the
task bead is the spec, beads are your memory, TDD is the per-task gate, and
the final reviewer is the second pair of eyes.

**Core principle:** The plan already did the thinking. Execute it exactly,
prove each step with a test you watched fail and then pass, and leave a
record that survives your own forgetting.

**Never on main:** if you are on `main` or `master`, your first action is
to create a branch for this plan (see Setup). No commit of this plan lands
on main unless your human partner explicitly asked for main.

**Narration:** between tool calls, write user-facing text when something
changes what your human partner would want to know — a task closed, a ruling
made, a stop. Bead comments and the tool results carry the rest of the record.

**Continuous execution:** Do not pause to check in with your human partner
between tasks. They chose Native execution to spend less, not to answer
"should I continue?" after every task. Execute all tasks from the plan
without stopping. One turn end is sanctioned, only when a close result carries a
note starting `superpowers checkpoint:` (the mod that then compacts and resumes
you added it): end the turn as [closing-a-feature.md](references/closing-a-feature.md)
says. No note, no turn end.

**Rulings, not stalls.** Conflicts, ambiguities, plan defects — decide them.
The epic's spec (`design`) is the binding authority, the plan is its
argument, and your judgment settles what neither answers. Record every
decision on the bead it concerns, and keep going:

```bash
br comments add <task-id> "Ruling: <what you decided> — <why> — <what it costs if wrong>"
```

Deviating from the plan without a recorded ruling is a decision made in
secret.

Four things stop you, and only these: an irreversible or destructive
operation; a security-sensitive action; a side effect outside this worktree
that norms say you ask about first (a merge, a push to a shared branch, a
publish); and a plan so broken that every path forward is a guess. For
those, stop and ask.

## When to Use

- You have a plan from superpowers:writing-plans (an `sp-active` epic with
  task beads) and your human partner chose **Native** at the handoff.
- Your harness has no subagent tool. Never fabricate a dispatch; run the
  plan here.
- Tasks are mostly independent — the same precondition as
  superpowers:subagent-driven-development.

A fully specified plan makes Native execution transcription plus testing:
it runs well on a mid-tier session model, and the one place the most
capable approved model earns its cost is the final review, which this skill
dispatches separately. Tell your human partner so when they choose Native.

Prefer superpowers:subagent-driven-development when your human partner
wants a review gate on every task, or when the plan is long enough that
its later tasks would run on a compacted context. Native execution over a
long plan still works — bead state is what makes it recoverable — but the
last tasks get the least of you.

## The Process

```dot
digraph process {
    rankdir=TB;

    subgraph cluster_per_task {
        label="Per Task";
        "task-start: validate brief, in_progress, BASE; br show the task" [shape=box];
        "Work the steps in order: TDD, run every verification, read every output" [shape=box];
        "Step output matches plan's Expected?" [shape=diamond];
        "Plan wrong? Rule and comment. Code wrong? systematic-debugging" [shape=box];
        "Commit as the plan's commit steps say (with .beads/)" [shape=box];
        "Completion contract met?" [shape=diamond];
        "task-done: run tests, close-task, provenance comment; mark todo complete" [shape=box];
        "Last task of its feature?" [shape=diamond];
        "close-feature: collapse the feature into one commit" [shape=box];
    }

    "Setup: worktree, active epic, spec + notes, features, pre-flight scan" [shape=box];
    "More tasks remain?" [shape=diamond];
    "Final whole-branch review (fresh reviewer if you have one)" [shape=box];
    "Re-grade, then: Critical/Important → ONE fix pass, each fix RED→GREEN + green suite; Minor → comment" [shape=box];
    "Final review clean: roll up rulings, delete this epic's workspace" [shape=box];
    "Use superpowers:finishing-a-development-branch" [shape=box style=filled fillcolor=lightgreen];

    "Setup: worktree, active epic, spec + notes, features, pre-flight scan" -> "task-start: validate brief, in_progress, BASE; br show the task";
    "task-start: validate brief, in_progress, BASE; br show the task" -> "Work the steps in order: TDD, run every verification, read every output";
    "Work the steps in order: TDD, run every verification, read every output" -> "Step output matches plan's Expected?";
    "Step output matches plan's Expected?" -> "Plan wrong? Rule and comment. Code wrong? systematic-debugging" [label="no"];
    "Plan wrong? Rule and comment. Code wrong? systematic-debugging" -> "Work the steps in order: TDD, run every verification, read every output";
    "Step output matches plan's Expected?" -> "Commit as the plan's commit steps say (with .beads/)" [label="yes, last step"];
    "Commit as the plan's commit steps say (with .beads/)" -> "Completion contract met?";
    "Completion contract met?" -> "Work the steps in order: TDD, run every verification, read every output" [label="no - finish the task"];
    "Completion contract met?" -> "task-done: run tests, close-task, provenance comment; mark todo complete" [label="yes"];
    "task-done: run tests, close-task, provenance comment; mark todo complete" -> "Last task of its feature?";
    "Last task of its feature?" -> "close-feature: collapse the feature into one commit" [label="yes"];
    "Last task of its feature?" -> "More tasks remain?" [label="no"];
    "close-feature: collapse the feature into one commit" -> "More tasks remain?";
    "More tasks remain?" -> "task-start: validate brief, in_progress, BASE; br show the task" [label="yes"];
    "More tasks remain?" -> "Final whole-branch review (fresh reviewer if you have one)" [label="no"];
    "Final whole-branch review (fresh reviewer if you have one)" -> "Re-grade, then: Critical/Important → ONE fix pass, each fix RED→GREEN + green suite; Minor → comment";
    "Re-grade, then: Critical/Important → ONE fix pass, each fix RED→GREEN + green suite; Minor → comment" -> "Final review clean: roll up rulings, delete this epic's workspace";
    "Final review clean: roll up rulings, delete this epic's workspace" -> "Use superpowers:finishing-a-development-branch";
}
```

## Setup

Ensure the work happens in an isolated workspace: use
superpowers:using-git-worktrees to create one or verify the existing one.
Never start implementation on a main/master branch without your human
partner's explicit consent. Before anything below, read
[branch-guard.md](../subagent-driven-development/references/branch-guard.md)
and follow it.

Conversation memory does not survive compaction. A Native executor that
loses its place re-implements tasks whose commits already exist. Beads is
the record, not your todos: a closed task bead is done, and its provenance
comment names its commits. Harness todos are a live view; beads is the
record. Bead state is shared with superpowers:subagent-driven-development,
so a plan can change executors mid-flight and the new one resumes from the
same beads. A prompt starting `superpowers checkpoint:` is a resume after an
on-purpose compaction: resume at `br ready --epic <epic-id> --type task`, and
the next FEATURE_BASE is the current HEAD (mid-feature, the feature's own,
from its first task's provenance comment).

1. Find the active epic: `br list --type epic --label sp-active --json`, and mark it started: `br update <epic-id> --status in_progress` — an epic runs `open → in_progress → closed` like any other bead, and finishing-a-development-branch closes it at integration.
2. Record where the work starts, once — unless the epic already carries a
   comment beginning `start:` (a resumed session reuses it):
   `br comments add <epic-id> "start: $(git rev-parse HEAD)"`. This is the
   Final Review's MERGE_BASE. When HEAD is still the unpublished `chore(spec)`/`chore(plan)` carrier commit, use `HEAD~1` instead, so the carrier folds into the first feature's commit — and the
   recorded start survives that fold.
3. Read the spec once (`br show <epic-id> --json | jq -r '.[0].design'`) and the
   plan's Global Constraints and Review Focus
   (`br show <epic-id> --json | jq -r '.[0].notes'`). The spec is the authority
   the plan argues from, and conflicts inside the plan resolve against it. An
   epic whose `design` is empty gets a comment saying so
   (`br comments add <epic-id> "no spec in design — rulings on this epic are provisional"`),
   and every ruling on it is provisional.
4. Resolve this epic's workspace:
   `bash ../subagent-driven-development/scripts/sdd-workspace <epic-id>`, run by
   its absolute path from the working tree you're executing in, prints its
   git-ignored directory (`<repo-root>/.superpowers/sdd/<epic-id>/`), home to
   test logs and review packages. It is disposable scratch — never keep state
   there. Another epic's directory is never yours to read or write.
5. List the epic's features with
   `br list --type feature -a --json | jq -r '.issues | sort_by(.created_at) | .[] | select(.id | startswith("<epic-id>.")) | "\(.id) \(.status) \(.title)"'`
   — `-a` is what makes closed features appear at all, and `sort_by(.created_at)`
   puts them in the order the plan created them. A feature whose status is
   `closed` is already collapsed and committed — skip it. A task whose bead is
   closed is done — do not redo it; `br ready --epic <epic-id> --type task` names the next one.
   After compaction, trust `br epic status`, `br show` and `git log` over your
   own recollection.
6. Create a todo per task bead plus one per feature, so the collapse is on
   your list and not only in your head.

**REQUIRED SUB-SKILL:** load superpowers:test-driven-development now,
before the first task. It governs every step of every task below; a plan
whose steps already say "write the failing test first" does not exempt you
from reading it.

Before the first task, read [references/preflight.md](references/preflight.md)
and run the conflict scan it describes. Its table and rulings go on the epic as
comments.

## The Task Loop

Everything you print, and every tool result, stays resident in your
context for the rest of the session. Test output goes to a log in the
workspace (task-done does this; it prints the tail only when they fail); read
one task bead, not the whole plan.

Work through the features in the creation order Setup listed them in, and every
task of a feature before any task of the next: the feature bead is the commit
unit, so its commits have to be contiguous for the collapse to have a clean
range. The rules the scripts below enforce are in
[commit discipline](../using-superpowers/references/commit-discipline.md) —
read it before your first commit.

Before the **first** task of a feature, record the base the whole feature
collapses onto and mark the feature started:

```bash
FEATURE_BASE=$(git rev-parse HEAD)
br update <feature-id> --status in_progress
```

When HEAD is still the unpublished `chore(spec)`/`chore(plan)` carrier commit, use `HEAD~1` instead, so the carrier folds into the first feature's commit: the plan writing-plans left on top is folded in, and no plan-only commit
reaches the branch.

### 1. Take the task

- Run `bash scripts/task-start <task-id>` — the script lives in this
  skill's directory, but runs with the repository root as the working
  directory (spelled out in full: `bash <this skill's directory>/scripts/task-start <task-id>`;
  task-done later runs the test command in that same cwd). It checks the
  bead's `design` (the brief) and `acceptance_criteria` (the done-test) are
  non-empty, marks the task `in_progress`, and prints `base: <sha>` — record
  it as BASE (it equals `git rev-parse HEAD` now). Any non-zero exit means
  nothing changed — read stderr; exit 3 is a missing issue or an empty
  brief/done-test (or unreadable `br` output), exit 2 a usage error, anything
  else comes from `br update` (e.g. a task already closed).
- Read the whole bead: `br show <task-id>`. Read it for every task,
  including ones you remember from setup: what you remember is a summary,
  the bead has the exact values, signatures, and test cases.
- Mark the task's todo in_progress.

Every tool call is a turn that re-reads your whole context. Bookkeeping
rides along with work — a ruling comment in the same call as the commit it
explains, never in a call of its own.

### 2. Work the steps

The plan's steps are already in RED-GREEN order; follow them in that
order under superpowers:test-driven-development, loaded at setup. A test
step's code is written first and run first. Watching it fail is a step,
not a formality — a test that passes before the implementation exists is
a finding about the test.

Every step that runs a command has an `Expected:` line. Run the command,
read its output, and compare. Three outcomes:

- **Matches.** Next step.
- **The code is wrong.** Use superpowers:systematic-debugging. Find the
  cause; never patch the symptom to make the step's output match.
- **The plan is wrong** — a step contradicts the spec, an interface from an
  earlier task doesn't match what this task consumes, a command that
  cannot work. Rule on the smallest change that satisfies the spec, record
  it as `br comments add <task-id> "Ruling: <finding> — <what you decided and why> — <what it costs if wrong>"`,
  and continue. The ruling is carried, not remembered: later tasks that
  touch the same interface read it from the bead.

Commit as the plan's commit steps say, staging `.beads/` with the work so
bead churn never earns its own commit. A task that spans several commits is
fine; BASE is what its range is cut from, never `HEAD~1`.

### 3. The completion contract

Before you run task-done, all of the following are true, with evidence in
this session — not inferred from the diff looking right:

- Every test the task bead names exists and ran in this task, and you read
  the output.
- Every `Expected:` line in the bead was compared against real output.
- Every deviation from the bead has a `Ruling:` comment.
- The task's `acceptance_criteria` are met.

**REQUIRED SUB-SKILL:** superpowers:verification-before-completion governs
the claim. If any item is missing, the task is not complete: finish it.

### 4. Complete the task

When the completion contract is met, read
[references/completing-a-task.md](references/completing-a-task.md) and follow it,
every time: it holds `task-done` and its exit codes.

### 5. Close the feature

When the task you just closed was the last one under its feature, collapse the
feature into one commit and close its bead into that commit: read
[references/closing-a-feature.md](references/closing-a-feature.md) and follow it,
every time: it holds `close-feature`, its exit codes, and starting the next feature.

Skip this step entirely when the plan has no feature tier — tasks parented
straight to the epic keep one commit per task.

## Spec Kit: converge before the Final Review

Only when `bash ../using-spec-kit/scripts/speckit-detect` exits 0 and the epic's external ref
starts with `speckit:` — otherwise skip this section. After the last feature closes, and before
the Final Review, read
[../using-spec-kit/references/converge.md](../using-spec-kit/references/converge.md) and follow it.

## Final Review

When every task is complete, read
[references/final-review.md](references/final-review.md) and follow it. It
covers the whole-branch review, its single fix pass, and how you finish.

<FORWARD-GATE>
Ending your turn at a phase boundary is a process failure. When this skill's
checklist is complete you MUST either invoke the next skill in this same turn,
or be stopped at one of the gates below with the question actually posed.

**The only legitimate stops in the chain:**

1. Intent — brainstorming's questions, playback and your pick of an approach, the builder
check's one round of questions, and your yes to a spike (in Spec Kit mode, also
`/speckit-clarify`'s questions)
2. Spec review — brainstorming stores the spec, you read it (in Spec Kit mode, using-spec-kit's
review of `spec.md`, `plan.md` and `tasks.md`)
3. "Is a plan warranted?" — brainstorming's judged plan skip
4. Plan review and execution method — writing-plans asks you to review the plan and choose Subagent-driven or Native (in Spec Kit mode, using-spec-kit does, after the import)
5. A blocker or escalation that cannot be resolved without a decision
6. The integration menu — finishing-a-development-branch

Anything else is a stall. "The spec is written" is not a stopping point; it is
the input to the next skill. Neither is "the plan is complete", "the tasks are
all closed", or "I've finished the review".
</FORWARD-GATE>

## Common Rationalizations

| Excuse | Reality |
|--------|---------|
| "I remember what this task says" | You remember a summary. The bead has the exact values. `br show` it. |
| "The plan's code is right, skip watching the test fail" | A test you never saw fail proves nothing. It is one step. Run it. |
| "I'll run the full suite at the end instead of per step" | Per-step runs are how you learn which step broke it. task-done's run is the contract, not a substitute. |
| "The plan is wrong here, I'll just do the right thing" | Do the right thing and record the ruling. An unrecorded deviation is a decision made in secret. |
| "I'll close the beads after a few tasks" | Compaction does not wait for a convenient moment. task-done per task, right after its commit. |
| "Let me check in before the next task" | They chose Native to spend less. Progress prompts spend their time instead. Only the four stops stop you. |
| "I read my own diff carefully; the final reviewer is redundant" | Same author, same blind spots. The reviewer is the only fresh context this run buys. |
| "Tests should pass, the change was trivial" | "Should" is not evidence. The contract requires the command and its output. |
| "Subagents are slow and expensive, I'll skip the final review too" | Native already removed the per-task reviewers. One review of the whole branch is the floor, not the ceiling. |
| "The reviewer said Minor, so it's Minor" | The label graded the spec's silence. Grade what the person gets. Re-grade, then gate. |
| "The fix is obvious, no need for a failing test first" | The failing test is the only proof the finding was real and is now gone. Without it you have a diff and a hope. |
| "I'll fix the minors too while I'm in there" | Every minor you fix is a test, a fix, and a suite run your partner did not ask for. Comment them; your partner decides. |
