---
name: subagent-driven-development
description: Use when executing implementation plans with independent tasks in the current session
---

# Subagent-Driven Development

Execute plan by dispatching a fresh implementer subagent per task, a task review (spec compliance + code quality) after each, and a broad whole-branch review at the end.

**Why subagents:** You delegate tasks to specialized agents with isolated context. By precisely crafting their instructions and context, you ensure they stay focused and succeed at their task. They should never inherit your session's context or history — you construct exactly what they need. This also preserves your own context for coordination work.

**Core principle:** Fresh subagent per task + task review (spec + quality) + broad final review = high quality, fast iteration

**Narration:** between tool calls, write user-facing text when something
changes what your human partner would want to know — a task closed, a ruling
made, a stop. The beads status and the tool results carry the rest of the record.

**Continuous execution:** Do not pause to check in with your human partner between tasks. Execute
all tasks from the plan without stopping. The only reasons to stop are the four named below, or all
tasks complete. "Should I continue?" prompts and turn-ending progress summaries waste their time — they asked
you to execute the plan, so execute it. One turn end is sanctioned, only when a close result carries a note
starting `superpowers checkpoint:` (the mod that then compacts and resumes you added it): end the turn as
[closing-a-feature.md](references/closing-a-feature.md) says. No note, no turn end.

**Rulings, not stalls.** A running plan does not wait on a human. Conflicts, ambiguities, plan
defects, a limit the plan or the spec sets that you would have asked to exceed — decide them. (Not
this skill's own five-round fix cap: that one is absolute, and the breaker
([references/fix-loop.md](references/fix-loop.md)) is what happens at it.) The epic's `design` is the binding authority, a task's brief is its argument, and your judgment
settles what neither answers. Record every decision on the bead it belongs to:

```bash
br comments add <task-id> "Ruling: <what you decided> — <why> — <what it costs if wrong>"
```

and keep going. A wrong ruling costs rework your human partner can see and undo; a session parked on
a question costs their whole day and buys nothing.

**Every ruling comment starts with `Ruling:`** — a parked finding's as much as an acted-on one. The
Finish roll-up collects them with `startswith("Ruling:")`, so a comment that buries the marker
mid-string is a decision your human partner never sees.

Bead comments are committed in `.beads/issues.jsonl`, so a ruling survives compaction, `git clean
-fdx`, and the workspace deletion at Finish. It is a durable record, not a scratch note — which is
what makes ruling instead of asking safe.

Four things stop you, and only these: an irreversible or destructive operation; a security-sensitive
action; a side effect outside this worktree that norms say you ask about first (a merge, a push to a
shared branch, a publish); and a plan so broken that every path forward is a guess. For those, stop
and ask.

## When to Use

```dot
digraph when_to_use {
    "Have implementation plan?" [shape=diamond];
    "Tasks mostly independent?" [shape=diamond];
    "Partner chose inline, or no subagent tool?" [shape=diamond];
    "subagent-driven-development" [shape=box];
    "executing-plans" [shape=box];
    "Manual execution or brainstorm first" [shape=box];

    "Have implementation plan?" -> "Tasks mostly independent?" [label="yes"];
    "Have implementation plan?" -> "Manual execution or brainstorm first" [label="no"];
    "Tasks mostly independent?" -> "Partner chose inline, or no subagent tool?" [label="yes"];
    "Tasks mostly independent?" -> "Manual execution or brainstorm first" [label="no - tightly coupled"];
    "Partner chose inline, or no subagent tool?" -> "executing-plans" [label="yes"];
    "Partner chose inline, or no subagent tool?" -> "subagent-driven-development" [label="no"];
}
```

**vs. Executing Plans (inline):**
- Fresh subagent per task (no context pollution) instead of one context doing every task
- Review after each task (spec compliance + code quality) instead of only at the end
- Costs a fresh context per task and per review; inline costs one context plus one final reviewer
- Both run in this session, read the same epic and task beads, record rulings the same way (bead comments), and never pause between tasks

## The Process

```dot
digraph process {
    rankdir=TB;

    subgraph cluster_per_task {
        label="Per Task";
        "Dispatch implementer subagent (./implementer-prompt.md)" [shape=box];
        "Implementer asks questions?" [shape=diamond];
        "Answer questions, provide context" [shape=box];
        "Implementer implements, tests, commits, self-reviews" [shape=box];
        "Generate review package, dispatch task reviewer (./task-reviewer-prompt.md)" [shape=box];
        "Spec ✅ and quality approved?" [shape=diamond];
        "Fix loop: read references/fix-loop.md before every round" [shape=box];
        "close-task, comment provenance, mark todo complete" [shape=box];
    }

    "Setup: worktree, find active epic, read task beads, pre-flight review" [shape=box];
    "More tasks in this feature?" [shape=diamond];
    "close-feature: collapse the feature into one commit" [shape=box];
    "More features remain?" [shape=diamond];
    "Final review and finish: read references/final-review.md" [shape=box];
    "Final review clean: delete this epic's workspace" [shape=box];
    "Use superpowers:finishing-a-development-branch" [shape=box style=filled fillcolor=lightgreen];

    "Setup: worktree, find active epic, read task beads, pre-flight review" -> "Dispatch implementer subagent (./implementer-prompt.md)";
    "Dispatch implementer subagent (./implementer-prompt.md)" -> "Implementer asks questions?";
    "Implementer asks questions?" -> "Answer questions, provide context" [label="yes"];
    "Answer questions, provide context" -> "Implementer implements, tests, commits, self-reviews";
    "Implementer asks questions?" -> "Implementer implements, tests, commits, self-reviews" [label="no"];
    "Implementer implements, tests, commits, self-reviews" -> "Generate review package, dispatch task reviewer (./task-reviewer-prompt.md)";
    "Generate review package, dispatch task reviewer (./task-reviewer-prompt.md)" -> "Spec ✅ and quality approved?";
    "Spec ✅ and quality approved?" -> "close-task, comment provenance, mark todo complete" [label="yes"];
    "Spec ✅ and quality approved?" -> "Fix loop: read references/fix-loop.md before every round" [label="no"];
    "Fix loop: read references/fix-loop.md before every round" -> "close-task, comment provenance, mark todo complete" [label="addressed, or parked at the cap"];
    "close-task, comment provenance, mark todo complete" -> "More tasks in this feature?";
    "More tasks in this feature?" -> "Dispatch implementer subagent (./implementer-prompt.md)" [label="yes"];
    "More tasks in this feature?" -> "close-feature: collapse the feature into one commit" [label="no"];
    "close-feature: collapse the feature into one commit" -> "More features remain?";
    "More features remain?" -> "Dispatch implementer subagent (./implementer-prompt.md)" [label="yes - next feature"];
    "More features remain?" -> "Final review and finish: read references/final-review.md" [label="no"];
    "Final review and finish: read references/final-review.md" -> "Final review clean: delete this epic's workspace";
    "Final review clean: delete this epic's workspace" -> "Use superpowers:finishing-a-development-branch";
}
```

## Setup

Ensure the work happens in an isolated workspace: use
superpowers:using-git-worktrees to create one or verify the existing one.
Never start implementation on a main/master branch without your human
partner's explicit consent.

Before anything below, read
[references/branch-guard.md](references/branch-guard.md) and follow it.

Conversation memory does not survive compaction. In real sessions,
controllers that lost their place have re-dispatched entire completed task
sequences — the single most expensive failure observed. Beads is the durable
record, not your todos: task status lives in committed
`.beads/issues.jsonl`, which survives compaction *and* `git clean -fdx`.

**Execute one feature at a time.** The feature bead is the commit unit (see
[commit discipline](../using-superpowers/references/commit-discipline.md)), so
every task under a feature runs before any task of the next one.

Beads and git are the recovery map: the commits recorded in a task's
comments exist in git even when your context no longer remembers creating
them. After compaction, trust `br epic status` / `br show` and `git log`
over your own recollection. A task whose
status is `closed` is DONE — never re-dispatch it; resume at the first task
`br ready --epic <epic-id> --type task` returns.

Read [references/setup.md](references/setup.md) and follow it: it finds the
active epic, records where the work starts, orders the features, and reads the
spec. Then, if anything under the epic is already closed or `in_progress` — a
resumed session, or after compaction — read [references/resuming.md](references/resuming.md)
before dispatching anything: it says where to resume. A prompt starting `superpowers checkpoint:`
is such a resume.

Before dispatching the first task, read [references/preflight.md](references/preflight.md)
and run the conflict scan it describes. Its table and rulings go on the epic as
comments.

## Model Selection

Use the least powerful model that can handle each role to conserve cost and increase speed.

**Mechanical implementation tasks** (isolated functions, clear specs, 1-2 files): use a fast, cheap model. Most implementation tasks are mechanical when the plan is well-specified.

**Integration and judgment tasks** (multi-file coordination, pattern matching, debugging): use a standard model.

**Architecture and design tasks**: use the most capable approved model.
On Claude Code that is `opus`. A higher tier (Fable, or any tier above opus) is approved only by
your human partner, for this run — never pick it on your own judgment of the
stakes. The final whole-branch review is one of
these — dispatch it on the most capable approved model, not the session
default.

**Review tasks**: choose the model with the same judgment, scaled to the
diff's size, complexity, and risk. A small mechanical diff does not need the
most capable approved model; a subtle concurrency change does. Scoped re-reviews of
small fix diffs take a cheap-to-mid tier.

**Fix-loop escalation (rounds 4-5)**: use a model at least one tier above
the implementer that got stuck.

**Always specify the model explicitly when dispatching a subagent.** An
omitted model inherits your session's model — often the most capable and
most expensive — which silently defeats this section.

**Turn count beats token price.** Wall-clock and context cost scale with how
many turns a subagent takes, and the cheapest models routinely take 2-3× the
turns on multi-step work — costing more overall. Use a mid-tier model as the
floor for reviewers and for implementers working from prose descriptions.
When the task's plan text contains the complete code to write, the
implementation is transcription plus testing: use the cheapest tier for
that implementer. Single-file mechanical fixes also take the cheapest tier.

**Task complexity signals (implementation tasks):**
- Touches 1-2 files with a complete spec → cheap model
- Touches multiple files with integration concerns → standard model
- Requires design judgment or broad codebase understanding → most capable approved model

## The Task Loop

**Small same-shape work:** when the plan lists several small edits of the
same kind across files, read [references/batching.md](references/batching.md)
before dispatching them.

Everything you paste into a dispatch prompt — and everything a subagent
prints back — stays resident in your context for the rest of the session
and is re-read on every later turn. Hand artifacts over by reference — a
command or a path, never the content.

### 1. Dispatch the implementer

Before every dispatch, read
[references/dispatching-the-implementer.md](references/dispatching-the-implementer.md)
and follow it: it records BASE and FEATURE_BASE and says what the dispatch carries.

Template: [implementer-prompt.md](implementer-prompt.md)

### 2. Handle the report

Implementer subagents report one of four statuses. Handle each appropriately:

**DONE:** Generate the review package (`bash scripts/review-package <epic-id> BASE HEAD` by its absolute path, from the working tree you're executing in — it prints the unique file path it wrote; BASE is the commit you recorded before dispatching the implementer — never `HEAD~1`, which silently drops all but the last commit of a multi-commit task), then dispatch the task reviewer with the printed path.

**Any other status** (DONE_WITH_CONCERNS, NEEDS_CONTEXT, BLOCKED): read
[references/handling-reports.md](references/handling-reports.md) and follow
it, every time you get one.

If the implementer asks questions — before starting or mid-task — answer
clearly and completely, provide additional context if needed, and don't
rush it into implementation.

### 3. Review the task

Per-task reviews are task-scoped gates. The broad review happens once, at the
final whole-branch review. Never skip the task review, and never accept a
report missing either verdict — spec compliance AND task quality are both
required. Implementer self-review never replaces the task review; both are
needed.

Before dispatching the reviewer, read
[references/reviewing-the-task.md](references/reviewing-the-task.md) and follow
it, every time.

If the reviewer reports "⚠️ Cannot verify from diff" items, read
[references/cannot-verify.md](references/cannot-verify.md) before you mark
the task complete.

Minor findings never enter the loop, even on an approved review: read
[references/fix-loop.md](references/fix-loop.md) and record them as its first
route says before you mark the task complete.

Template: [task-reviewer-prompt.md](task-reviewer-prompt.md)

### 4. The fix loop

The loop triggers when the review reports spec ❌, any Critical or Important
finding, or a ⚠️ item you confirmed as a real gap.

When it triggers, read [references/fix-loop.md](references/fix-loop.md) and
follow it. Read it again before every round, even if you read it earlier in
this session: it holds the round cap, the breaker, and the comment each round
writes, and your memory of it does not survive compaction.

### 5. Complete the task

When the review comes back clean — or every open finding is parked with a
ruling at the cap — close the task in the same message as your other
bookkeeping: read [references/completing-a-task.md](references/completing-a-task.md)
and follow it, every time: it holds `close-task` and its exit codes.

Then mark the todo complete and move on. Never move to the next task while
the review has open Critical/Important issues that are neither fixed nor
parked-with-ruling at the cap.

### 6. Close the feature

When the task you just closed was the last one under its feature, the feature is
done: collapse it into one commit and close its bead into that commit. Read
[references/closing-a-feature.md](references/closing-a-feature.md) and follow it,
every time: it holds `close-feature` and its exit codes.

Skip this step entirely when the plan has no feature tier — tasks parented
straight to the epic keep one commit per task.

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

## Spec Kit: converge before the Final Review

Only when `bash ../using-spec-kit/scripts/speckit-detect` exits 0 and the epic's external ref
starts with `speckit:` — otherwise skip this section. After the last feature closes, and before
the Final Review, read
[../using-spec-kit/references/converge.md](../using-spec-kit/references/converge.md) and follow it.

## Final Review

When every task is complete, read
[references/final-review.md](references/final-review.md) and follow it. It
covers the whole-branch review, its single fix wave, and how you finish.

## Common Rationalizations

| Excuse | Reality |
|--------|---------|
| "Close enough on spec compliance" | Reviewer found spec gaps = not done. Fix or hit the cap and adjudicate — those are the only exits. |
| "I'll fix it myself, dispatching is overhead" | Controller fixes pollute your context and skip review. Resume the implementer. |
| "One more round will converge" | Past the cap, rounds don't converge — the failure is structural. Adjudicate and route. |
| "The reviewer will just find something new anyway" | Scoped re-reviews verify fixes; they cannot wander. New findings on untouched code become bead comments, not another round. |
| "This finding is obviously wrong, I'll drop it" | You adjudicate only at the cap, and every ruling is a bead comment. Silent discards are forbidden. |
| "The fix was small, skip the re-review" | Unreviewed fixes are how regressions land. Every round ends with a scoped re-review. |
| "Reviews slow the loop down" | The loop without reviews is just unverified churn. Reviews are the loop's brakes and steering. |
| "Beads bookkeeping is overhead" | Committed bead status is what survives compaction. Controllers without it have re-dispatched entire completed task sequences. |
| "I'll read progress out of the workspace files" | The workspace is disposable scratch that `git clean -fdx` removes. Status lives in beads; provenance lives in bead comments and `git log`. |
| "This conflict needs a human decision" | Four things stop you, and a plan conflict is not one of them. Rule, record it, keep going — the Finish roll-up is where they review it. |
| "The implementer spawned its own reviewer — free extra assurance" | It's a duplicate seat reviewing the same diff; the task review is the gate. A worker-spawned reviewer is a defect to flag, not rigor. |
