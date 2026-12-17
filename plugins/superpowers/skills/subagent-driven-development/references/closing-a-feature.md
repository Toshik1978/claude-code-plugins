# Closing a Feature

Part of superpowers:subagent-driven-development. Step 6: the task you just
closed was the last one under its feature. `bash scripts/…` paths here are
relative to the skill's directory, `subagent-driven-development/`; run each by
its absolute path, from the working tree you're executing in.

```bash
bash scripts/close-feature <feature-id> "<reason>" "$FEATURE_BASE" "<subject>"
```

Make the close the only tool call of its message: its result decides what comes next.

When the close result carries a note starting `superpowers checkpoint:` (the mod
appends it when the context is large; it is the only turn end this skill
sanctions), end your turn with exactly `Checkpoint: <epic-id>` and make no further
tool call — any further call cancels the checkpoint. The session compacts and
resumes itself, per [resuming.md](resuming.md). A result without the note
(a headless run, or no mod) is not a stop: go on to the next feature, as the end of this page says.

- `<subject>` is a conventional-commit subject for the feature as a whole —
  `feat: <feature title>` for new behaviour, `fix:`/`docs:`/`test:`/`refactor:`
  where the feature's deliverable warrants it. Write it from the feature bead's
  title, not from the last task's commit message.
- exit 0 prints the collapsed commit's short SHA; the feature is now one commit
  and there is nothing further to record. The script has already written the
  forwarding comment that says the task beads' recorded SHAs no longer resolve.
- exit 2 means the bead is closed but the collapse did not happen — the range
  holds a published commit or a merge (origin/main merged in, say), the feature
  produced no commits, the forwarding comment could not be written (so the task
  SHAs, still on the branch, still resolve), or a step failed after the close.
  `.beads/` is staged; the next feature's commit carries it, and this feature
  keeps its task commits. That is a documented outcome, not a failure to retry.
- exit 1 means it refused before closing anything. Its stderr names the cause —
  a still-open child, a staged stranger, a base that is not an ancestor of
  HEAD, or the `br close` call itself failed. Fix that and run it again. The one
  cause that is not a caller error: `br close` refusing because the feature is
  already closed, which means an earlier run already collapsed it — check
  `git log` before doing anything else.

Then set `FEATURE_BASE` to the new HEAD and mark the next feature started with
`br update <feature-id> --status in_progress` before dispatching its first task —
both halves, exactly as SKILL.md's step 1 does it for the first feature.
