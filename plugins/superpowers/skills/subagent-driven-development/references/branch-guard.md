# The Branch Guard

Shared by superpowers:subagent-driven-development and
superpowers:executing-plans. Follow it first in Setup, before the epic is
marked started: every commit of the plan lands on the branch you are on.

**Branch before your first edit.** Run `git branch --show-current`. If it
prints `main` or `master`, create a branch for this plan before touching
any file or bead: a worktree via superpowers:using-git-worktrees, or at
least the block below. Make every commit there. This is not a stop: it needs
no permission, so do it and keep going. Commit on main only when your human
partner has said in so many words to work on main, in this session or in the
repo's own instructions (its CLAUDE.md). "Execute the plan", "implement it"
and "go ahead" are requests to do the work, not consent to put it on main.
Name the branch in your final message.

```bash
base=$(git branch --show-current)
git switch -c <short-project-slug>
# The unpublished spec/plan carrier came along; take the base branch back off it,
# so the base never keeps a commit nobody integrates.
if [ -z "$(git branch -r --contains HEAD)" ] && git rev-parse -q --verify HEAD~1 >/dev/null &&
   git log -1 --format=%s | grep -qE '^chore\((spec|plan)\): '; then
    git branch -f "$base" HEAD~1
fi
```

A worktree needs no such step: superpowers:using-git-worktrees releases the
carrier itself.

| Excuse | Reality |
|--------|---------|
| "They said implement it, and the repo is on main, so main is fine" | The request is to do the work, not where to put it. Branch first; they merge when they're ready. |
