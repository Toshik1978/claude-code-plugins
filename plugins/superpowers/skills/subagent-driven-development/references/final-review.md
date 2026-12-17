# Final Review and Finish

Part of superpowers:subagent-driven-development. Every task under the epic is
complete. `bash scripts/…` paths here are relative to the skill's directory,
`subagent-driven-development/`; run each by its absolute path, from the working
tree you're executing in.

The final whole-branch review gets a package too: run
`bash scripts/review-package <epic-id> MERGE_BASE HEAD` and include the
printed path in the final review dispatch, so the final reviewer reads
one file instead of re-deriving the branch diff with git commands.
MERGE_BASE is the SHA in the epic's `start:` comment (SKILL.md's Setup):

```bash
MERGE_BASE=$(br show <epic-id> --json | jq -r '.[0].comments[]?.text | select(startswith("start: ")) | ltrimstr("start: ")' | head -n 1)
```

Fall back to `git merge-base main HEAD` only for a feature branch whose epic
predates the `start:` comment. `review-package` exits 3 for two distinct
causes: `empty commit range` means BASE is HEAD — you are on the base branch
without a recorded start, or the task made no commit (nothing to review; say
so and move on); `HEAD is not a descendant of BASE` means the wrong branch or
a rewritten base — stop and check `git log`. Dispatch on the most capable
approved model (see SKILL.md's Model Selection), using
superpowers:requesting-code-review's
[code-reviewer.md](../../requesting-code-review/code-reviewer.md). Name its
review file `<workspace>/final-review.md` and put it in the dispatch as
`[REVIEW_FILE]`: the reviewer writes its full report there and returns a
verdict line, the severity counts, a `file:line — what` line per Critical or
Important finding and the path. Read the file's Critical and Important
findings and its Declined-to-judge list to rule on them, and its Minor
findings to record them; the rest stays in the file. Point it at
the epic's deferred-minor and parked comments (`br epic status`, then
`br show <task-id>` per task) and every unclosed bug bead under the epic, so
it can triage which must be fixed before merge. List those severity-first — the
priority set when each was filed is what makes this an ordered triage list
rather than a pile:

```bash
br list --type bug --json |
  jq -r '.issues[] | select(.id | startswith("<epic-id>.")) | "P\(.priority // "?") \(.id) \(.title)"' |
  sort
```

(`br list --json` returns `{issues: [...]}`, unlike `br show --json`, which
returns a bare array.) No `--status` filter: `br list` already excludes closed
issues and nothing else, so this sees `in_progress` and `blocked` bugs too.
`--status open` matches that one status exactly and would silently drop a bug
someone had already started — the ones most likely to matter before merge.

The reviewer's triage lives in `final-review.md`, which Finish deletes. Record
each verdict on the epic, one comment per item:
`br comments add <epic-id> --file <workspace>/comment.txt` holding
`Triage: <bead-id>: <the finding, quoted: file:line — what> — fix before merge | stays deferred — <why>`.

**A bead comment stands alone.** Finish deletes the workspace and every review
file in it; the beads are the record. So a comment that records a finding — a
deferred minor, a ruling, a parked finding, a triage verdict, a fix-round note
— carries the finding itself: its `file:line` and what is wrong, complete, in
the reviewer's words. Review-file paths belong in dispatches, where the file
still exists; in a bead comment, never cite a review file, a finding's number
or position ("Minor 6", "#36"), or "see the review" — after Finish nothing
resolves them. Triage of several findings is one comment per finding, each
quoting it, never a numbered list. Write any comment longer than one line from
a file — `br comments add <id> --file <workspace>/comment.txt` — so shell
quoting cannot cut it off, then check its end with `br show <id>`.

In Spec Kit mode (the epic's external ref starts with `speckit:`), also give the reviewer `<feature-dir>/spec.md` and `<feature-dir>/plan.md` as the requirements the branch must meet.

If the final whole-branch review returns findings, dispatch ONE fix subagent
with the review file path and the sections to fix (its Critical and
Important findings, minus any you ruled on; the Minor and Declined-to-judge
sections are yours; paste none) — not one fixer per finding.
Per-finding fixers each rebuild context and re-run suites; a real
session's final-review fix wave cost more than all its tasks combined.
Then run exactly one scoped re-review of the fix wave
(`bash scripts/review-package <epic-id> FIX_BASE HEAD` over the fix range,
[re-review-prompt.md](../re-review-prompt.md), the final review file as
`[FINDINGS_FILE]` and `<workspace>/final-review-fix.md` as `[REVIEW_FILE]`).
Adjudicate any residual findings as in the task loop's breaker
([fix-loop.md](fix-loop.md)): park with
rulings, or rule on the load-bearing ones and record what you decided. Only the
four stop classes (top of SKILL.md) stop you here. There is no second fix wave —
residual load-bearing findings surface to your human partner when
finishing-a-development-branch presents the options. That fix wave belongs to
no single feature, so it takes one commit of its own — the third of the four
cases outside the one-commit-per-feature rule.

### Finish

Before you delete anything, collect every ruling you made — preflight rulings on
the epic, plan-mandated rulings, breaker adjudications, all of them — into your
final message under "Rulings I made", in the order you made them, each with what
it costs if wrong, and every `minor (deferred)` comment under "Deferred minors":

```bash
for id in <epic-id> $(br list --all --json | jq -r '.issues[].id | select(startswith("<epic-id>."))'); do
  br show "$id" --json | jq -c --arg id "$id" \
    '.[0].comments[]? | select(.text | startswith("Ruling:") or startswith("minor (deferred):")) | {at: (.created_at // ""), line: "\($id): \(.text)"}'
done | jq -rs 'sort_by(.at) | .[].line'
```

(`--all` is required: `br list` excludes closed issues by default, and by the
time Finish runs almost every task under the epic is closed — without it the
roll-up silently enumerates nothing.)

Both lists are exhaustive: if a bead holds a ruling or a deferred minor, its list
holds it. They are the only place the decisions you took on your human partner's
behalf, and the findings you chose not to act on, reach them — they read them and rework whatever you got wrong. The comments themselves survive in
`.beads/issues.jsonl`, but a ruling nobody is shown is a decision made in secret.

If your `br` renders comments under a different JSON key, adjust the `jq` path
rather than skipping the roll-up — read one bead with
`br show <task-id> --json | jq '.[0]'` to find the key.

When the final whole-branch review is clean and its fixes are merged,
delete this epic's workspace (`rm -rf <workspace>`) — beads and the git
history are the record now. Sibling directories belong to other epics; leave
them alone.

Use superpowers:finishing-a-development-branch.
