# Closing a Feature

Part of superpowers:executing-plans. Step 5: the task you just closed was the
last one under its feature. `bash ../subagent-driven-development/scripts/…`
paths here are relative to the skill's directory, `executing-plans/`; run each
by its absolute path, from the working tree you're executing in.

```bash
bash ../subagent-driven-development/scripts/close-feature <feature-id> "done" "$FEATURE_BASE" "<subject>"
```

Make the close the only tool call of its message: its result decides what comes next.

When the close result carries a note starting `superpowers checkpoint:` (the mod
appends it when the context is large; it is the only turn end this skill
sanctions), end your turn with exactly `Checkpoint: <epic-id>` and make no further
tool call — any further call cancels the checkpoint. The session compacts and
resumes itself, per Setup in SKILL.md. A result without the note
(a headless run, or no mod) is not a stop: go on to the next feature, as the end of this page says.

`<subject>` is a conventional-commit subject for the feature as a whole, written
from the feature bead's title rather than the last task's commit message.

- exit 0 prints the collapsed commit's short SHA. The feature is one commit, and
  the script has already written the forwarding comment saying the task beads'
  recorded SHAs no longer resolve.
- exit 2 means the bead is closed but the collapse did not happen — the range
  holds a published commit or a merge (origin/main merged in, say), the feature
  produced no commits, the forwarding comment could not be written (so the task
  SHAs, still on the branch, still resolve), or a step failed after the close.
  `.beads/` is staged; the next commit carries it. A documented outcome, not
  something to retry.
- exit 1 means it refused before closing anything: a still-open child, a staged
  stranger, a base that is not an ancestor of HEAD, or the `br close` call itself
  failed. Its stderr names which. Fix that and run it again — except when
  `br close` refused because the feature is already closed, which means an
  earlier run already collapsed it; check `git log` before doing anything else.

Then set `FEATURE_BASE=$(git rev-parse HEAD)` and mark the next feature
started with `br update <feature-id> --status in_progress` before starting it —
the same pair of moves SKILL.md's Task Loop opens with, and the feature that follows a
collapse needs both just as much as the first one did.
