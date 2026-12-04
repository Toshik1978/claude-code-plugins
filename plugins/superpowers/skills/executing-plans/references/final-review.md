# Final Review and Finish

Part of superpowers:executing-plans. Every task under the epic is complete.
`bash ../subagent-driven-development/scripts/…` paths here are relative to the
skill's directory, `executing-plans/`; run each by its absolute path, from the
working tree you're executing in.

Run `bash ../subagent-driven-development/scripts/review-package <epic-id> MERGE_BASE HEAD`
and review from the file it prints. MERGE_BASE is the SHA in the epic's
`start:` comment (SKILL.md's Setup):

```bash
MERGE_BASE=$(br show <epic-id> --json | jq -r '.[0].comments[]?.text | select(startswith("start: ")) | ltrimstr("start: ")' | head -n 1)
```

Fall back to `git merge-base main HEAD` only for a feature branch whose epic
predates the `start:` comment. `review-package` exits 3 for two distinct
causes: `empty commit range` means BASE is HEAD — you are on the base branch
without a recorded start, or the task made no commit (nothing to review; say
so and move on); `HEAD is not a descendant of BASE` means the wrong branch or
a rewritten base — stop and check `git log`.

**With a subagent tool:** dispatch the reviewer on the most capable
approved model — the whole-branch review is a judgment task. On Claude Code
that is `opus`; a higher tier (Fable, or any tier above opus) only when your human partner has
approved it for this run, never on your own judgment of the stakes. Use
superpowers:requesting-code-review's
[code-reviewer.md](../../requesting-code-review/code-reviewer.md), with the
package path, a review file (`<workspace>/final-review.md`, as
`[REVIEW_FILE]`: the reviewer writes its full report there and returns a
verdict line, the severity counts, a `file:line — what` line per Critical or
Important finding and the path), `br show <epic-id>` for the spec and the plan's notes, the
Review Focus lines from the epic's `notes` verbatim if it has them (the
input classes and failure modes the plan's tests do not exercise — the
reviewer checks each deliberately), and a pointer to the `Ruling:` comments
on the epic and its tasks so it can weigh the calls you made. Specify the
model explicitly; an omitted model inherits the session's, which may be
weaker or a tier your partner did not approve. This is the one fresh context the whole run buys. Do not
skip it, and do not replace it with your own read of the diff.

**Without a subagent tool:** read code-reviewer.md and perform that review
yourself against the package, as a separate pass after the last task
closes. Record `br comments add <epic-id> "Final review: self-review (no subagent tool)"`,
and say so in your final message: a self-review by the author is weaker
than a fresh reviewer, and your human partner decides whether that is
enough before merge.

In Spec Kit mode (the epic's external ref starts with `speckit:`), also give the reviewer `<feature-dir>/spec.md` and `<feature-dir>/plan.md` as the requirements the branch must meet.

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

Sort the findings before you act on any of them: read them from the review
file — its Critical and Important findings, its Minor findings and its
Declined-to-judge list. The reviewer's severity
labels are advice; the gate is yours. Its "Declined to judge" list is
yours too: every line there is a ruling you make and record on the epic,
exactly like a plan conflict — `Ruling: <behavior the reviewer set aside> —
<what a reasonable person using this software gets, and why that stands
or why it is now a finding> — <cost if wrong>`. Re-grade first, by effect:
the spec is a vision document, and a finding's grade is what a reasonable
person using this software gets if it ships, not whether the spec names
the input that triggers it — a reviewer who set a finding at Minor
because the spec was silent has graded the spec, not the effect. Then:

- **Critical and Important** enter the fix pass.
- **Minor** becomes `br comments add <epic-id> "minor (deferred): <file:line> — <the finding, quoted in full>"`
  and goes to your final message under "Deferred minors". Minors never
  enter the fix pass, and never become rulings — a ruling is a decision
  about a conflict, not a note that you declined a polish suggestion.

Fix the Critical and Important findings yourself — you are the
implementer here — in ONE pass. Each fix is verified by TDD, not by a
second reviewer: write the test that reproduces the finding, watch it
fail, make it pass, then run the whole suite. Record each as
`br comments add <epic-id> "Final: fixed <file:line> — <the finding> — <test name> RED→GREEN, suite <N>/<N>"`.
A fix without a test that failed first is not verified; a suite that is not
green after the pass means the pass is not over. Do not dispatch a
re-review: it would re-read a diff whose covering tests already answer
"addressed" and whose suite run already answers "broke nothing". That fix
pass belongs to no single feature, so it takes one commit of its own — one
of the cases outside the one-commit-per-feature rule.

A finding you decide not to fix is a ruling — `Ruling: <the finding, quoted: file:line — what> —
<why the code stands> — <cost if wrong>`, on the epic — and reaches your
human partner in the rulings list. There is no second fix pass.

### Finish

Before you delete anything, collect every ruling you made — preflight rulings
on the epic, task rulings, final-review rulings, all of them — into your final
message under "Rulings I made", in the order you made them, each with what it
costs if wrong, and every `minor (deferred)` comment under "Deferred minors":

```bash
for id in <epic-id> $(br list --all --json | jq -r '.issues[].id | select(startswith("<epic-id>."))'); do
  br show "$id" --json | jq -c --arg id "$id" \
    '.[0].comments[]? | select(.text | startswith("Ruling:") or startswith("minor (deferred):")) | {at: (.created_at // ""), line: "\($id): \(.text)"}'
done | jq -rs 'sort_by(.at) | .[].line'
```

(`--all` is required: `br list` excludes closed issues by default, and by the
time Finish runs almost every task under the epic is closed.) Both lists are
exhaustive. Your final message is the only place the decisions you took on
your human partner's behalf — and the findings you chose not to act on —
reach them.

When the final review is clean and its fixes are committed, delete this
epic's workspace (`rm -rf <workspace>`) — beads and the git history are the
record now. Sibling directories belong to other epics; leave them alone.

Use superpowers:finishing-a-development-branch.
