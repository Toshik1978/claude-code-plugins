---
name: finishing-a-development-branch
description: Use when implementation is complete, all tests pass, and you need to decide how to integrate the work
---

# Finishing a Development Branch

## Overview

**Core principle:** Verify tests → Detect environment → Present options → Execute choice → Clean up.

**Announce at start:** "I'm using the finishing-a-development-branch skill to complete this work."

## Never-committed files are not yours to delete

A file in a worktree that was never committed (anything `git status
--porcelain` lists) exists nowhere else: not on any branch, not in git
history, not recoverable. Do not delete it yourself, by any route: no
`rm`, no `git clean`, no `git stash`, no `git checkout`/`git restore`, no
`git worktree remove --force`. "Clean up", "remove the worktree" and
"delete the branch" do not cover these files. Only your human partner's
answer about these specific files does.

If you ask and get no answer (the question is skipped, the session is
non-interactive, or they don't reply), the answer is **keep them**: leave
the files and their worktree in place, finish the rest of the work, and
end your turn with the file list and the question.

## Step 1: Verify Tests

Run the project's full test suite (`npm test` / `cargo test` / `pytest` / `go test ./...`).

**If tests fail**, report the failures and stop — the menu comes after a green suite:

```
Tests failing (<N> failures). Must fix before completing:

[Show failures]
```

**If tests pass:** continue to Step 2.

## Step 2: Detect Environment

```bash
GIT_DIR=$(cd "$(git rev-parse --git-dir)" 2>/dev/null && pwd -P)
GIT_COMMON=$(cd "$(git rev-parse --git-common-dir)" 2>/dev/null && pwd -P)
# Capture now, while still inside the workspace — Step 5 changes directory
# before cleanup (Step 6) needs this value
WORKTREE_PATH=$(git rev-parse --show-toplevel)
```

If `GIT_DIR != GIT_COMMON`, list files that exist only in this worktree:

```bash
git status --porcelain -uall
```

If it prints anything, the worktree cannot be cleaned up until your human
partner decides what happens to those files (see Step 6). Tests and the
chosen integration can still go ahead. A `.beads/` entry doesn't count:
Step 7's close commits it.

Superpowers' own plan workspaces and persisted brainstorm sessions ignore
themselves, so `git status` omits them and Step 6's `git worktree remove`
deletes them without refusing. From the top of the worktree, check for
surviving directories there too:

```bash
find .superpowers/sdd .superpowers/brainstorm -mindepth 1 -maxdepth 1 -type d 2>/dev/null || true
```

Each printed directory (an unfinished or sibling plan workspace, or a
persisted `--project-dir` brainstorm session) counts alongside the
`git status` listing above and stops cleanup until your human partner
decides (see Step 6).

This determines which menu to show and how cleanup works:

| State | Menu | Cleanup |
|-------|------|---------|
| `GIT_DIR == GIT_COMMON` (normal repo) | Standard 3 options | No worktree to clean up |
| `GIT_DIR != GIT_COMMON`, named branch | Standard 3 options | Provenance-based (see Step 6) |
| `GIT_DIR != GIT_COMMON`, detached HEAD | Reduced 2 options (no merge) | Externally managed — leave in place |

## Step 3: Determine Base Branch

The base branch is whatever this work forked from — usually named in the
plan, the conversation, or the branch's upstream. If it is not already
known, ask: "This branch split from <your best guess> - is that correct?"
Confirm before merging: merging into the wrong base is expensive to undo.

## Step 4: Present Options

**If HEAD is already the base branch,** there is nothing to merge and no branch to push — an
opt-out is built inline, and planned work run on the base branch with your human partner's consent lands here too. Confirm with
`git rev-parse --abbrev-ref HEAD`, then skip the menu and Step 5 entirely: run Step 7's Option 1
close and report the work complete on `<base-branch>`. Committing is not the end, even when the
repo's own instructions stop at "commit": this skill still runs on the base branch, because
Step 7 is what closes the epic and drops its `sp-active` label.

**Normal repo and named-branch worktree — present exactly these 3 options:**

```
Implementation complete. What would you like to do?

1. Merge back to <base-branch> locally
2. Push and create a Pull Request
3. Keep the branch as-is (I'll handle it later)

Which option?
```

**Detached HEAD — present exactly these 2 options:**

```
Implementation complete. You're on a detached HEAD (externally managed workspace).

1. Push as new branch and create a Pull Request
2. Keep as-is (I'll handle it later)

Which option?
```

Present the menu exactly as written — concise, with every option coming
from the list above. Discarding the work happens only in response to your
human partner explicitly asking for it (see "If your human partner asks to
discard the work" below). Wait for their answer; the integration decision
is theirs.

## Step 5: Execute Choice

### Option 1: Merge Locally

**Close the epic first.** Step 7's Option 1 runs *before* this merge, while you
are still on the feature branch, so the branch tip carries the closure and the
merge brings it across. Do that now, then come back here.

```bash
# Get main repo root for CWD safety
MAIN_ROOT=$(git -C "$(git rev-parse --git-common-dir)/.." rev-parse --show-toplevel)
cd "$MAIN_ROOT"

# Merge first — verify success before removing anything
git checkout <base-branch>
git pull
# Beads repos: the id-aware driver .gitattributes names is per clone, so make
# sure this clone has it (brainstorming wires both halves)
if grep -qs 'merge=beads' .gitattributes && ! git config merge.beads.driver >/dev/null; then
  git config merge.beads.driver "br merge-driver %O %A %B"
fi
git merge <feature-branch>

# Verify tests on merged result
<test command>
```

If tests fail on the merged result, first put the epic back the way a later
session can find it — Step 7 already closed it and dropped `sp-active`, so
`br list --type epic --label sp-active` would return nothing and
the in-flight work would be unlocatable:

```bash
br reopen <epic-id> --reason="merged result failed tests"
br update <epic-id> --status in_progress
br label add <epic-id> sp-active
```

Both calls, in that order: `br reopen` is the only way out of a terminal status,
but it lands the epic on `open`, which would say "not started" about a project
whose features are all built and merged. `br update` then restores the truth. Do
not collapse them into one — `br update` alone refuses to leave a closed status
(exit 4), and `br reopen` alone leaves the misread behind.

Then stop, leave the worktree and branch in place, and investigate — nothing
has been pushed, so the merge is local and recoverable.

Once the merged result is green: clean up the worktree (Step 6), then
delete the branch:

```bash
git branch -d <feature-branch>
```

### Option 2: Push and Create PR

**Close the epic first.** Step 7's Option 2 runs *before* this push, so the
branch tip carries the closure into the PR — after the PR merges there is no
private tip left to amend it into. Do that now, then come back here. The
detached-HEAD menu's option 1 is this path too.

```bash
git push -u origin <feature-branch>
# From a detached HEAD, name the new branch on the remote:
# git push origin HEAD:refs/heads/<new-branch>
```

Then create the pull/merge request against <base-branch> with the forge's
tooling — its CLI if one is available, or the creation URL most forges
print when you push — following the repo's PR template and conventions if
present, and report the URL to your human partner.

If a plan executor's final message listed deferred minors or parked
findings, copy those lines into the PR description under
"Deferred items": that is where your human partner reviews, and it
outlives the session.

Keep the worktree — your human partner iterates on PR feedback there.

### Option 3: Keep As-Is

Report: "Keeping branch <name>. Worktree preserved at <path>."

### If your human partner asks to discard the work

This path exists only as a response to an explicit request to throw the
work away. Confirm first:

```
This will permanently delete:
- Branch <name>
- All commits: <commit-list>
- Worktree at <path>

Type 'discard' to confirm.
```

Wait for that exact confirmation. When it arrives:

```bash
MAIN_ROOT=$(git -C "$(git rev-parse --git-common-dir)/.." rev-parse --show-toplevel)
cd "$MAIN_ROOT"
```

Then clean up the worktree (Step 6) and force-delete the branch:

```bash
git branch -D <feature-branch>
```

## Step 6: Cleanup Workspace

**Runs for Option 1 and confirmed discards.** Options 2 and 3 always
preserve the worktree. Both callers have already changed directory to the
main repo root — worktree removal must run from outside the worktree —
and use the `GIT_DIR`/`GIT_COMMON`/`WORKTREE_PATH` values captured in
Step 2, from before that directory change.

**If `GIT_DIR == GIT_COMMON`:** Normal repo, no worktree to clean up. Done.

**If `WORKTREE_PATH` is under `.worktrees/` or `worktrees/`, or under the worktree directory your instructions declare:** Superpowers
created this worktree — we own cleanup:

Run the block below only when both Step 2 checks, re-run against
`"$WORKTREE_PATH"` (`git -C "$WORKTREE_PATH" status --porcelain -uall` and
`find "$WORKTREE_PATH/.superpowers/sdd" "$WORKTREE_PATH/.superpowers/brainstorm" -mindepth 1 -maxdepth 1 -type d 2>/dev/null || true`),
print nothing (`git worktree remove` deletes `.superpowers/` without
refusing):

```bash
git worktree remove "$WORKTREE_PATH"
git worktree prune  # Self-healing: clean up any stale registrations
```

**If removal is refused** (`contains modified or untracked files`), or either
Step 2 check printed anything: stop cleanup here. Leave the worktree, its
files, and its branch exactly as they are, then read
[references/uncommitted-files.md](references/uncommitted-files.md) and ask
the question it gives.

**Otherwise:** The host environment owns this workspace — leave it in
place. If your platform provides a workspace-exit tool, use it.

## Step 7: Close the Beads Epic

**Projects tracking work in beads only** (a `.beads/` directory exists).
Integrating the work also completes its epic. Find it with
`br list --type epic --label sp-active --json`, then list
**every** still-open child, not just its features — children share the epic's
id prefix:

```bash
br list --json |
  jq -r '.issues[] | select(.id | startswith("<epic-id>.")) | "\(.id) \(.issue_type) P\(.priority // "?") \(.title)"'
```

No `--status` filter: `br list` already excludes closed issues and nothing else,
so this sees `in_progress` and `blocked` children too. `--status open` matches
that one status exactly, and would come back empty while `br close <epic-id>`
still refuses with `epic has N/M open children` and no way to see which.

On the normal path the features are already closed — `close-feature` closed
each one into its own commit at its boundary, which is also where its task and
fix-round commits were collapsed away. What this listing usually turns up is
bug beads, filed during subagent-driven development and parented to the epic
too, plus any feature whose `close-feature` call refused with exit 1 and was
never re-run, which leaves its bead unclosed. A feature whose collapse exited 2
does *not* appear here: exit 2 closes the bead and skips only the collapse, so
its state landed and just its task commits stayed on the branch — a documented
outcome this step does not repair. An open child of
*any* type makes `br close <epic-id>` refuse outright — `epic has N/M open children`,
exit non-zero, nothing closed. So resolve each open child first: close the
ones the branch actually finished, and for a bug that is genuinely outstanding
either `br detach <bug-id>` to let it live on as independent tracked work, or
close it with a reason that says where it went. Reach for `br close --force`
only when you have decided the children are irrelevant, and say so in the
close reason — it closes the epic over the top of them.

Run only the path matching the chosen option:

- **Option 1 (merged locally):** close the epic **before the merge**, on the
  feature branch, and amend it into the branch tip. The merge then carries the
  closure and no bookkeeping-only commit is ever created. Run this while still
  on the feature branch, before Step 5's `git checkout <base-branch>`:

  ```bash
  br close <child-id> --reason="done"   # every still-open child from the listing
                                        # above — normally bug beads, plus any
                                        # feature an exit-1 refusal left open;
                                        # close-epic refuses while any remain
  bash ../subagent-driven-development/scripts/close-epic <epic-id> "done" \
    "epic closed on the feature branch; this close ships in the branch tip that <base-branch> merges. On the normal (private) path the tip was amended, so the head recorded on the last feature no longer resolves — the merged tip is the reference."
  ```

  The path is relative to this skill's directory, but the command runs with the
  repository root as the working directory: `close-epic` finds the repo and the
  bead store from the cwd, so run from the skill's directory it refuses with
  "not a git repository".

  Close the epic only through `close-epic`, never with a bare `br close`: in one
  call it closes the epic, drops `sp-active`, writes the forwarding comment,
  flushes, and amends `.beads/` into the branch tip. A closed epic that keeps
  `sp-active` is invisible to every lookup — plain `br list` hides closed issues
  — so a hand-rolled close that forgets the label is never noticed. Exit 1 means
  it refused before closing anything (an open child, a stranger staged outside
  `.beads/`, an already-closed epic) and its stderr names why; exit 2 means the
  epic is closed but a later step failed, and stderr names what is left to do.

  The branch is normally private at this point, so the amend is the path taken.
  A branch that was pushed earlier gets a plain `beads: close epic <epic-id>`
  commit instead — amending published history would force a rewrite on anyone
  who fetched it. See
  [commit discipline](../using-superpowers/references/commit-discipline.md).

  When the amend runs, it rewrites the branch tip — and that tip's old SHA is
  what `close-feature` printed when it collapsed the last feature. That is what
  the forwarding comment is for: `close-epic` writes it before the flush, so it
  is swept into the same amend and the merge carries it, and it never earns a
  commit of its own. Run the close before Step 5's merge — after it the comment
  would never be committed at all, because Option 1 continues to worktree
  cleanup and `git branch -d` and nothing further touches `.beads/`. It also
  cannot name the post-amend SHA, which does not exist yet; it does not need
  to, since the merged tip is what a reader resolves.

- **Option 2 (PR):** close the epic **before the push**, running the Option 1
  `close-epic` call above unchanged, on the feature branch, before Step 5's `git push`. Its
  forwarding comment's "the branch tip that <base-branch> merges" is the tip the
  PR carries. Do not wait for the merge: once the PR lands, the branch history
  is on <base-branch> and the close can no longer ride it. It would need a
  commit holding only `.beads/` pushed to <base-branch>, which PR-only repos
  forbid, so in practice nobody makes it and the epic stays `sp-active` over
  shipped work.

  Review fixes after the push land as ordinary commits on the branch; the epic
  stays closed. If the PR is closed unmerged but the work goes on (reworked, or
  resubmitted later), put the epic back the way Step 5's failed-merge path does,
  so a later session can find it:

  ```bash
  br reopen <epic-id> --reason="PR closed unmerged"
  br update <epic-id> --status in_progress
  br label add <epic-id> sp-active
  ```

  If the work is dropped for good, the epic is already closed and off
  `sp-active`; just add a comment on it saying the PR was closed unmerged.
- **Option 3 (keep as-is):** leave the epic unclosed and `sp-active` in place.
- **Confirmed discard:** the work is abandoned — `br label remove <epic-id> sp-active`
  and `br close <epic-id> --force --reason="discarded"` so it stops surfacing as
  active work. `--force` belongs here and only here: abandoning the epic
  abandons its open children with it, which is exactly what the guard would
  otherwise stop. Runs only after the typed `discard` confirmation.

## Quick Reference

| Option | Close Epic | Merge | Push | Keep Worktree | Cleanup Branch |
|--------|------------|-------|------|---------------|----------------|
| 1. Merge locally | before the merge | yes | - | - | yes |
| 2. Create PR | before the push | - | yes | yes | - |
| 3. Keep as-is | - | - | - | yes | - |
| Discard (explicit request only) | yes (force) | - | - | - | yes (force) |

## Common Rationalizations

| Excuse | Reality |
|--------|---------|
| "Tests passed earlier this session" | Run the suite on the tree you are about to integrate. A green run only proves the tree it ran on. |
| "They obviously want it merged" | Integration is your human partner's decision. Present the menu and wait. |
| "They seem done with this feature — I'll offer to discard it" | The menu is complete as written. Discard happens only when your human partner asks for it in so many words. |
| "'Yeah, get rid of it' counts as confirmation" | Only the typed word `discard` authorizes deletion. |
| "The PR is up, so the worktree is clutter now" | PR feedback gets fixed in that worktree. It stays until the work lands. |
| "This other worktree looks stale — I'll clean it too" | Clean up only worktrees under `.worktrees/` or `worktrees/`, or under the worktree directory your instructions declare. Everything else belongs to the host. |
| "Removal refused — `--force` is just finishing the cleanup" | The refusal means files exist only in that worktree. `--force` destroys them permanently. Show your human partner and ask. |
| "I'll delete the untracked files first, so removal works without `--force`" | Same loss as `--force`. `rm`, `git clean`, and `git stash` are all deletion here. Show the list and ask. |
| "They said clean up, so that covers these files" | They asked to clean up a worktree. They have not seen these files. Ask about the files. |
| "I asked, the question was skipped, so I'll use my judgment" | A skipped question is not a yes. Keep the files, leave the worktree, ask in your final message. |
| "They're only scratch notes" | You can't know what they're worth. Only your human partner can. |
| "They can be restored from git history" | Never-committed files are not in git history. Once deleted, they are gone. |
| "The merged-result failure is probably flaky" | A failing merged result stops everything. Branch and worktree stay put while you investigate. |
| "The base branch is obviously main" | Confirm the fork point or ask. Merging into the wrong base is expensive to undo. |
| "The push was rejected — force-push will fix it" | A rejected push means the remote moved. Investigate; force-push only on your human partner's explicit request. |
| "The PR isn't merged yet — I'll close the epic when it lands" | After the merge there is no private tip to amend; the close becomes a `.beads/`-only commit on <base-branch>, which PR-only repos forbid. Close before the push; reopen if the PR is closed unmerged. |
| "The merge landed — I'll close the epic later" | Closing the epic and dropping its `sp-active` label is part of integrating (Step 7). Leave it unclosed and the next session reads finished work as the active project. |
