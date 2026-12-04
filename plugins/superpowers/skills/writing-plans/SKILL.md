---
name: writing-plans
description: Use when you have a spec or requirements for a multi-step task, before touching code
---

# Writing Plans

## Overview

Write implementation plans for an engineer who has not seen this codebase or this spec. Assume they write idiomatic code in the project's language once they know the exact interface and the exact test, and that they will make a reasonable choice wherever the plan leaves one open. What they cannot know is what you decided: which files, which names and signatures, which values from the spec, which tests prove each task. Document those. Give them the whole plan as bite-sized tasks. DRY. YAGNI. TDD. Frequent commits.

**Announce at start:** "I'm using the writing-plans skill to create the implementation plan."

**Context:** If working in an isolated worktree, it should have been created via the `superpowers:using-git-worktrees` skill at execution time.

**Store the plan in beads** (not a Markdown plan file) — see "Beads: Storing the Plan" below. The epic already exists (created during brainstorming, labelled `sp-active`).

## Beads: Storing the Plan

Record the plan in beads, not a Markdown plan file. Reuse the same `br` guard as
brainstorming (stop if `br` is missing — no Markdown fallback).

**Find the epic:** `br list --type epic --label sp-active --json` → `<epic-id>`.

**Global Constraints → the epic's `notes`:** write the project-wide Global
Constraints and Review Focus blocks (see "Plan Document Header" below) into the
epic's `notes` field. That is the only epic field this skill owns.
Goal / Architecture / Tech Stack are already in the epic's description —
brainstorming wrote them there — so leave it alone unless planning actually
changed one of them, in which case add `--description="<the corrected summary>"`
to the `br update` call in the reference below. Rewriting it with the same facts
is how two copies of one summary start to drift.

Writing the notes is byte-sensitive — `$(cat file)` strips every trailing
newline. When you write them, read
[references/storing-the-plan.md](references/storing-the-plan.md) and follow it,
every time: it holds the write and its round-trip check.

Constraints live in `notes` rather than being appended to `design` so that a
reader can fetch them alone — `br show <epic-id> --json | jq -r '.[0].notes'` —
without pulling the whole spec into context.

**One bead per task — no files:**
The feature bead is the commit unit at execution time (see
[commit discipline](../using-superpowers/references/commit-discipline.md)), and
the executor collapses `FEATURE_BASE..HEAD` when a feature's last task closes.
That range is only clean if a feature's tasks are **contiguous**: order the tasks
so that every task of one feature comes before any task of the next, and never
add a dependency from a task to a task in a *later* feature. A backwards
dependency — this feature's first task on the previous feature's last — is fine,
and is how you pin the ordering when it matters.

On an epic that already has task beads, add tasks only for the new scope.

For each task, in dependency order:
1. `br create "<Task name>" --type task --parent <feature-id> --silent --description="<one-line goal + the Consumes/Produces interfaces>"` — this prints only the id; capture it as `<task-id>`. `--parent` sets containment, and it points at a **feature**: that is what gives the executor a boundary to collapse at. Parent a task straight to the epic only when the spec genuinely had no features — those tasks get one commit each, because there is no feature tier to collapse into.
2. Write the task's full body — the "Task Structure" template below (Files, Interfaces, and the TDD steps — see "What a Step Contains") — into the task's `design` field, and the done-test into `acceptance_criteria`. Same rule as the epic: one fact, one field. The body ends at its last step and carries no "Done when" or "Acceptance criteria" section of its own; that text belongs to `acceptance_criteria` alone, so a reviewer can fetch the bar without reading the whole body. `br create` has no `--design` flag, so this is always a second call — read [references/storing-the-plan.md](references/storing-the-plan.md) and follow it for the write.
3. Verify each body round-tripped (`cmp` against the file, read back with `jq -j`, not `jq -r`) — read [references/storing-the-plan.md](references/storing-the-plan.md) and follow it, every time: a silent truncation hands an implementer an incomplete brief.
4. Containment is already set by `--parent` in step 1 — no `br dep add` needed for it.
5. Ordering: for any task that genuinely cannot start until an earlier task closes, add `br dep add <this-task-id> <earlier-task-id>`. A dependency may point backwards — at an earlier task, including one under an earlier feature — but never forwards into a later feature, which would interleave the two features' commits and make neither collapsible.
6. A task never gets child tasks — no executor runs them. If a task is too big for one TDD loop, split it into sibling tasks under the same feature and order them with `br dep add` (step 5).

**Commit:** the plan belongs in the same commit as the spec it implements — one
commit describing the project, not two. Run `br sync --flush-only`, then read
[references/storing-the-plan.md](references/storing-the-plan.md) and follow it
for the commit: it holds the amend-or-plain-commit rule.

The "Task Structure", "What a Step Contains", and "Self-Review" guidance below still
governs the *content* of each task body. Only the storage is beads: a task body
is its bead's `design` field, task ordering is `br dep`, and there is no plan
file and no separate directory for task prose. Keep the `- [ ]` checkbox steps
inside the `design` body — they track steps within a task; the task's own
status is tracked in beads.

**Reading a task back:** `br show <task-id>`, for an agent and a human alike —
it prints every field, `design` and `acceptance_criteria` together, rendering
the markdown on a terminal and emitting it raw when piped. That whole-bead read
is what the implementer and the reviewer are both handed; reach for
`--json | jq -r '.[0].<field>'` only when you deliberately want one field alone,
as the epic's `notes` read does to keep the spec out of context.

## Scope Check

If the spec covers multiple independent subsystems, it should have been broken into sub-project specs during brainstorming. If it wasn't, suggest breaking this into separate plans — one per subsystem. Each plan should produce working, testable software on its own.

## File Structure

Before defining tasks, map out which files will be created or modified and what each one is responsible for. This is where decomposition decisions get locked in.

- Design units with clear boundaries and well-defined interfaces. Each file should have one clear responsibility.
- You reason best about code you can hold in context at once, and your edits are more reliable when files are focused. Prefer smaller, focused files over large ones that do too much.
- Files that change together should live together. Split by responsibility, not by technical layer.
- In existing codebases, follow established patterns. If the codebase uses large files, don't unilaterally restructure - but if a file you're modifying has grown unwieldy, including a split in the plan is reasonable.

This structure informs the task decomposition. Each task should produce self-contained changes that make sense independently.

## Task Right-Sizing

A task is the smallest unit that carries its own test cycle and is worth a
fresh reviewer's gate. When drawing task boundaries: fold setup,
configuration, scaffolding, and documentation steps into the task whose
deliverable needs them; split only where a reviewer could meaningfully
reject one task while approving its neighbor. Each task ends with an
independently testable deliverable.

Size features with the same care, for a different reason: a feature is one commit
on the branch, so a feature that swallows half the project produces a diff nobody
can review after the fact. Prefer several small, specific features over one broad
one.

## Step Granularity

**Each step is one action with a checkable result:**
- "Write the failing test" - step
- "Run it to make sure it fails" - step
- "Implement the minimal code to make the test pass" - step
- "Run the tests and make sure they pass" - step
- "Commit" - step

## Plan Document Header

**Distribute this header across beads:** Goal / Architecture / Tech Stack are
the epic's description (already written during brainstorming — correct it only
if planning changed it), and the Global Constraints and Review Focus blocks are
the epic's `notes` field. The template below shows the fields to capture:

```markdown
**Goal:** [One sentence describing what this builds]

**Architecture:** [2-3 sentences about approach]

**Tech Stack:** [Key technologies/libraries]

## Global Constraints

[The spec's project-wide requirements — version floors, dependency limits,
naming and copy rules, platform requirements — one line each, with exact
values copied verbatim from the spec. Every task's requirements implicitly
include this section.]

## Review Focus

[Up to five input classes or failure modes the spec implies but no task's
tests exercise that are most likely to bite a person using this software
— one line each, naming the input or condition and the behavior a
reasonable person would expect, most likely first. The spec is a vision
document: it says what the software must do, not everything it will
meet, and its silence on an input is not permission for that input to
break the program. Write the list here, once, with the spec in front of
you. Then, for each line, add the test that pins it to the design of the
task bead that owns the code, in that task's own step style.]
```

## Task Structure

````markdown
### Task N: [Component Name]

**Files:**
- Create: `exact/path/to/file.py`
- Modify: `exact/path/to/existing.py:123-145`
- Test: `tests/exact/path/to/test.py`

**Interfaces:**
- Consumes: [what this task uses from earlier tasks — exact signatures]
- Produces: [what later tasks rely on — exact function names, parameter
  and return types. A task's implementer sees only their own task; this
  block is how they learn the names and types neighboring tasks use.]

- [ ] **Step 1: Write the failing test**

```python
def test_specific_behavior():
    result = function(input)
    assert result == expected
```

- [ ] **Step 2: Run test to verify it fails**

Run: `pytest tests/path/test.py::test_name -v`
Expected: FAIL with "function not defined"

- [ ] **Step 3: Implement `function(input: InputType) -> ResultType` in `exact/path/to/file.py`**

One line on the approach when the signature and the test leave a choice
(which library call, which data structure); a code block only for an
algorithm they do not determine.

- [ ] **Step 4: Run test to verify it passes**

Run: `pytest tests/path/test.py::test_name -v`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add tests/path/test.py src/path/file.py .beads/
git commit -m "feat: add specific feature"
```

`.beads/` is staged with the work so the task's in-progress bead state rides
this commit instead of earning one of its own. The task body never closes the
bead: the executor closes it afterwards with `close-task`, which amends the
closed state into this same commit.

This commit is working state, not a deliverable. It gives the review machinery a
range to diff and a compacted controller a trail to recover from; at the feature boundary
the executor collapses every commit under the feature into one, and this one goes
with them. Write the message as if it were permanent anyway — it is what a
reviewer reads mid-feature.
````

## What a Step Contains

A step is done when the implementer can write exactly one reasonable thing
from it. That is the whole requirement: unambiguous, not complete. Each kind
of step carries what makes it unambiguous and nothing more:

- **A test step:** the test's name and its assertions, as code, with the
  spec's exact values in them.
- **A code step:** the exact signature (name, parameters, return type), the
  file it lives in, and the specific values the spec pins. The implementer
  writes the body. A body appears only for an algorithm the signature and
  tests do not determine, or for exact copy the spec fixes.
- **A verification step:** the command to run and the output that means it
  passed.
- **A reference to another task:** that task's Interfaces block says what
  to use; the plan does not repeat that task's code.

A plan is the set of decisions the implementer cannot make alone. A plan
longer than the code it describes has written the code instead. Lines that
decide nothing ("TBD", "handle edge cases", "add appropriate validation",
"write tests for the above", a type or function no task defines) are the
opposite failure, and the self-review catches both.

## Self-Review

After writing the complete plan, look at the spec with fresh eyes and check the plan against it. This is a checklist you run yourself — not a subagent dispatch.

**1. Spec coverage:** Skim each section/requirement in the spec. Can you point to a task that implements it? List any gaps.

**2. Step scan:** Every step must let the implementer write exactly one reasonable thing, and no step may carry more than that: a line that decides nothing is a gap, a function body the signature and tests already determine is a transcript. Fix both.

**3. Type consistency:** Do the types, method signatures, and property names you used in later tasks match what you defined in earlier tasks? A function called `clearLayers()` in Task 3 but `clearFullLayers()` in Task 7 is a bug.

**4. Field boundaries:** Does any task body restate its own `acceptance_criteria`, or the epic's `notes`/description? Delete the copy in `design` and re-run that task's round-trip check.

**5. Review Focus:** For each input class or failure mode the spec implies, is there a task whose tests exercise it? Up to five uncovered ones, most likely to bite a person first, go in the Review Focus section of the epic's `notes`, and each line there gets its test added to the owning task bead's `design`. An empty section means you checked and found none, not that you skipped the check.

**6. Proportion:** Compare the plan's length to the spec's — the task beads' `design` bodies together against the epic's `design`. A plan several times longer than the spec it implements is a transcript of the program, not a plan. If code blocks are most of the task bodies, replace bodies with signatures, test names and assertions, check that each step is still unambiguous, and re-run each changed task's round-trip check.

If you find issues, fix them inline. No need to re-review — just fix and move on. If you find a spec requirement with no task, add the task.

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

## Execution Handoff

After storing and self-reviewing the plan, point your human partner at it
(`br show <epic-id>` for the Global Constraints and Review Focus in `notes`,
`br show <task-id>` for each task, `br epic status` for the tree). If they have
already explicitly supplied an execution method, ask them to review the plan and
confirm it captures what they want; wait for that review before implementation,
then use the preserved method. Otherwise, ask them to review the plan and choose
an execution method before implementation.

**When no execution method has already been supplied:**

**"Plan complete: <N> task beads under epic `<epic-id>` (`br epic status` to view, `br ready --epic <epic-id> --type task` for the first executable task). Please review the plan. Which execution approach would you prefer?**

- **Subagent-driven** - A fresh subagent implements each task and a fresh reviewer checks it before the next one starts, then a whole-branch review at the end. Most thorough; costs a fresh context per task and per review.
- **Native** - I implement every task myself in this session, the way this harness runs work, then one fresh reviewer on the most capable approved model checks the whole branch. Cheapest and fastest; no independent review until the end. Runs well with a mid-tier session model, since the plan carries the design.

**For this plan I recommend <one of the two>, because <one sentence from the plan: how much the tasks depend on each other's interfaces, how many there are, what a shipped mistake would cost>. Does the plan capture what you want, and which approach should we use?"**

**When an execution method has already been supplied:**

**"Plan complete: <N> task beads under epic `<epic-id>` (`br epic status` to view). Please review the plan. Does it capture what you want?"**

**If Subagent-driven chosen:**
- **REQUIRED SUB-SKILL:** Use superpowers:subagent-driven-development

**If Native chosen:**
- **REQUIRED SUB-SKILL:** Use superpowers:executing-plans
