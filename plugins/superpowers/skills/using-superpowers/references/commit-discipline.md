# Commit Discipline

The commit rules for work driven through the Superpowers phase chain. Cited by
brainstorming, writing-plans, executing-plans, subagent-driven-development, and
finishing-a-development-branch.

## Rule 1 — The feature bead is the commit unit

One commit per feature: every task's code, tests and docs under it, every fix
round, and every bead transition it produced — task `in_progress`, task closed,
feature closed — in a single commit.

Task and fix-round commits still happen during execution. They are **working
state, not deliverables**. They exist because the machinery needs commit ranges:
`bash scripts/review-package <epic-id> BASE HEAD` diffs one, the scoped re-review
diffs `FIX_BASE..HEAD`, and a controller whose context was compacted recovers
the run from `git log`. `scripts/close-feature` collapses them at the feature
boundary, so none of them survive onto the branch.

Four cases sit outside this rule, and no others:

1. **The `chore(spec)` / `chore(plan)` carrier.** brainstorming (or
   using-spec-kit) commits the spec as `chore(spec): <project>` and
   writing-plans amends the plan into that same commit as
   `chore(plan): <project>`, so a fresh worktree
   (superpowers:using-git-worktrees branches from HEAD) can see the epic. A
   carrier commit amends a carrier already on top rather than stacking a second.
   It is a carrier, not a deliverable, and it never survives anywhere:
   - **not on the base branch** — it is committed on the checkout brainstorming
     ran in, usually the base branch, so once the worktree exists
     using-git-worktrees runs `scripts/release-carrier`, which moves the base
     branch back off it (`git reset --keep HEAD~1` in the main checkout);
   - **not on the work branch** — the executor records the first feature's
     `FEATURE_BASE` — and the epic's `start:` — at the carrier's parent, so
     `close-feature` folds it into the first feature's commit, for a small change as for a
     project; an opt-out, built inline, amends its first implementation commit onto it.

   The carrier is the unpublished HEAD whose subject begins `chore(spec): ` or
   `chore(plan): ` (or the older `spec: ` / `plan: `) —
   `[ -z "$(git branch -r --contains HEAD)" ] && git log -1 --format=%s | grep -qE '^(chore\((spec|plan)\)|spec|plan): '`.
   Once published it stays, like any published commit (case 2).
2. **A range that is already published.** Never rewrite history anyone else has
   fetched. `close-feature` refuses and exits 2; the task commits stay as they
   are and the feature's bead state rides the next commit.
3. **The final whole-branch review's fix round.** It belongs to no single
   feature, so it takes one commit of its own.
4. **Tasks parented directly to the epic**, when the spec had no features. There
   is no feature tier to collapse into, so one commit per task applies unchanged.

## Rule 2 — Bead bookkeeping never earns its own commit

No commit may have a diff consisting only of bead status or comment churn — a
`br close`, a `br update --status in_progress`, a `br comments add`. Bead
operations that happen before the work commit are swept into it with
`git add .beads/`.

A commit carrying spec or plan *prose* is content, not bookkeeping, even though
that prose lives under `.beads/` — which is why the `chore(spec)`/`chore(plan)` carrier may
exist at all. It is still temporary: it folds into the first work commit (case 1
above).

## Rule 3 — Amend when the bookkeeping lands after

Where the close necessarily follows the work commit — every review-gated task —
the sequence is:

```bash
br close <task-id> --reason="<reason>"
br sync --flush-only
git add .beads/
git commit --amend --no-edit
```

`scripts/close-task` in subagent-driven-development performs exactly this with
the guards below already applied, and prints the post-amend short SHA. Prefer it
to running the four commands by hand: the guards are the point. It exits 0 once
amended; 2 when the bead is closed but its state did not land in a commit,
whether from a guard below or from `sync`/`add`/`amend` failing after the
close; and 1 only when it refuses *before* closing anything — a staged
stranger, a bad argument, or the `br close` call itself failed.

## Rule 4 — Amend, don't stack

A correction to a commit that no reviewer has seen and no remote has received is
`git commit --amend`, not a new `fix: …` commit. This covers a forgotten file, a
message typo, and an implementer's own self-review findings.

## The feature boundary

When the last task under a feature closes, the feature's commits collapse into
one and the feature bead closes into it:

```bash
bash scripts/close-feature <feature-id> <reason> <feature-base-sha> <subject>
```

`<feature-base-sha>` is the commit recorded before the feature's *first* task was
dispatched — not the last task's base, which would collapse only the final task.
The script writes a forwarding comment on the feature bead before it flushes, so
the note explaining that the task beads' recorded SHAs no longer resolve ships
inside the very commit that invalidates them.

Its exit codes mirror `close-task`'s:

| Exit | Meaning | What you do |
|---|---|---|
| 0 | closed and collapsed; the short SHA is on stdout | nothing — the feature is one commit |
| 2 | closed, not collapsed — published range (including published commits merged in), a merge in the range, nothing to collapse, a failed forwarding comment, or a step failed after the close | leave `.beads/` staged; the next commit carries it. The feature keeps its task commits — a collapse that fails part-way rolls HEAD back to where it started |
| 1 | refused before the close — open child, staged stranger, bad base, or the `br close` call itself failed | fix what its stderr names and run it again; if `br close` refused because the feature is already closed, an earlier run collapsed it — read `git log` instead of retrying |

It refuses outright while any child of the feature is still open: collapsing
then would fold half-finished work into the feature's commit and close the bead
over the top of it.

At integration the epic closes the same way, in one call that also drops its
`sp-active` label — finishing-a-development-branch runs it:

```bash
bash scripts/close-epic <epic-id> <reason> [<forwarding-comment>]
```

It amends `.beads/` into an unpublished HEAD and makes a plain
`beads: close epic <epic-id>` commit on a published one. Same exit codes: 0 closed
and committed, 2 closed but a later step failed (stderr names it), 1 refused
before the close — open child, staged stranger, or the `br close` call failed.

## What forbids an amend

Two conditions. Under either one, leave `.beads/` staged and let the next work
commit carry it.

| Condition | Test |
|---|---|
| The commit is published or otherwise shared | `git branch -r --contains HEAD` prints anything |
| A reviewer's diff range starts at it | you are inside a fix loop — see below |

The second is load-bearing. subagent-driven-development's scoped re-review runs
`bash scripts/review-package <epic-id> FIX_BASE HEAD`, so amending `FIX_BASE` destroys
the package that review depends on. **While the fix loop is running, each round is
a new commit — never an amend of the previous round — and rounds are never
collapsed into each other**, because the bead comments recording their SHAs have
to keep resolving for as long as the loop can consult them.

That scope is exact. Once the loop ends and the review is clean, the task's final
commit takes the bead-close amend like any other — whichever commit it is,
including a fix-round commit. Its pre-amend SHA stops resolving; the provenance
comment written *after* the close records the post-amend SHA, and that is the
forwarding address. Later still, at the feature boundary, the whole range
collapses and every one of those SHAs stops resolving at once — which is what the
forwarding comment `close-feature` writes on the feature bead is for.

A third case is not a prohibition but leaves nothing to amend into: when the task
produced no commit at all, `HEAD` is still the base recorded before dispatch.
Leave `.beads/` staged for the next commit.

## Granularity

One commit per feature. Within a feature, tasks and fix rounds commit freely —
that history is scaffolding for the review machinery and it is torn down at the
boundary. Setup, configuration, scaffolding, and documentation fold into the
commit whose deliverable needs them.
