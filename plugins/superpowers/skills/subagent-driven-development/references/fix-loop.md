# The Fix Loop

Part of superpowers:subagent-driven-development. The task review reported spec
❌, a Critical or Important finding, or a ⚠️ item you confirmed as a real gap.
`bash scripts/…` paths here are relative to the skill's directory,
`subagent-driven-development/`; run each by its absolute path, from the working
tree you're executing in.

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

Before the loop starts, two routes leave it immediately:

- Record Minor findings on the task bead as you go
  (`br comments add <task-id> "minor (deferred): <file:line> — <the finding, quoted in full>"`), and point
  the final whole-branch review at that list so it can triage which must be
  fixed before merge. A finding that merits its own tracked work: file it as
  a bug bead — `br create "<finding>" --type bug --parent <epic-id> --priority <P> --description="symptom + repro + expected" --json`.
  A roll-up nobody reads is a silent discard. Minor findings never enter the
  loop. The reviewer's message carries only their count, so read the Minor
  section of the review file (a re-review file: its Minor new breakage and
  Out-of-Scope Observations) and copy each finding from it into its comment.

  **Always set `--priority` from the finding's severity:** Critical → `0`,
  Important → `1`, Minor → `3`. It defaults to null, and a null-priority bug
  is one whose severity exists only inside its description prose — invisible
  to `br list --sort priority`, and ranked by `br ready`'s hybrid sort exactly
  like the least important thing in the tree. The severity is the whole reason
  the bead was filed; put it in the field that carries it.
- A finding labeled plan-mandated — or any finding that conflicts with
  what the task's brief requires — is yours to rule on: weigh the finding
  against the brief, decide with the epic's `design` as the binding authority,
  and record the ruling
  (`br comments add <task-id> "Ruling: <what you decided> — <why> — <what it costs if wrong>"`)
  before you act on it. Do not dismiss the finding because the brief mandates
  it, and do not dispatch a fix that contradicts the brief without a recorded
  ruling.
Everything else enters the loop. A fix round is one fix dispatch plus one
scoped re-review. Five rounds maximum per task:

**Hand over paths, not findings.** The review file holds the findings in full;
never paste them into a dispatch. Tell the implementer which review file to
read (and, when you ruled on a finding or dropped one, which findings to
skip and why — a pointer to your `Ruling:` comment). The implementer
fixes the review file's open items: after a task review, its Critical and
Important findings and spec gaps; after a re-review, its NOT ADDRESSED
verdicts and Critical/Important new breakage (the ADDRESSED ones are done).

**Rounds 1-3 — resume the original implementer.** Send it the review file
path. Its context is intact: it knows the task, the code, and its own
choices. If your harness cannot send another message to a live subagent,
dispatch a fresh implementer carrying the brief command, the report-file
path, and the review file path — the report file is the persistent memory
either way.

**Rounds 4-5 — dispatch a fresh implementer on a more capable model** (per
SKILL.md's Model Selection), with the brief command, the report-file path,
the latest review file path (its open items, as above, are the ones to fix), and this
framing: "A prior implementer attempted this task
[N] times; you own it now. Read the report file for what was tried." A loop
that survives three resumes usually means the implementer cannot see its
own problem — fresh eyes and a capability bump in one move.

**Every round, either way:** the implementer fixes, re-runs the tests
covering the amended code, appends its fix report to the same report file,
and returns the short contract. Before re-dispatching the reviewer, confirm
the fix report contains the covering tests, the command run, and the
output; dispatch the re-review once all three are present. Name the
covering test files in the fix message — a one-line fix does not need the
whole suite.

**The re-review is scoped.** Run `bash scripts/review-package <epic-id> FIX_BASE HEAD`
where FIX_BASE is the head the previous review saw, and dispatch
[re-review-prompt.md](../re-review-prompt.md) with the previous review's file
as `[FINDINGS_FILE]`, a new `[REVIEW_FILE]`
(`<workspace>/<task-id>-review-<round>.md`, the next round's number), the
brief command, the report file, and the printed diff path. The re-reviewer
verdicts each finding ADDRESSED or NOT ADDRESSED and flags new breakage in
the fix diff only, writing the full report to the new review file and
returning the short contract. The next round's findings file is that new
file, whose open items are its NOT ADDRESSED verdicts and its
Critical/Important new breakage. New Critical/Important breakage in the fix diff joins the open
findings list. Out-of-scope observations (read that section of the new review file) become
deferred-minor comments on the task bead — they never extend the loop.

**After each round,** comment on the task bead:
`br comments add <task-id> "fix round <R>/5 (<X> addressed, <Y> open — <each open finding: file:line — what>; commits <a7>..<b7>)"`

Never fix findings yourself in the controller session — your context stays
clean for coordination, and controller fixes skip review.

**The breaker.** When round 5's re-review still leaves findings open, stop
dispatching. Adjudicate each open finding yourself — you hold the plan and
the cross-task context the reviewer lacks:

- **The reviewer is wrong, or the point is contestable:** park it —
  `br comments add <task-id> "Ruling: parked — <the finding, quoted: file:line — what> — <why the code stands>"`.
  The final review sees both sides.
- **Real, but nothing downstream builds on it:** park it the same way, with
  a ruling that says it's real and deferred. If it deserves tracked work of
  its own, file a bug bead under the epic as well — with `--priority` set from
  its severity, as above.
- **Real and load-bearing** — a later task builds on it, or it reveals a
  plan defect: rule on the smallest change that unblocks the dependent work,
  record it with
  `br comments add <task-id> "Ruling: <the finding, quoted: file:line — what> — <what you decided and why> — <what it costs if wrong>"`,
  and carry it into the next task's dispatch. Parking a structural failure
  silently lets every dependent task build on it and hands the final review a
  problem it cannot fix either. Stop only when the defect leaves every path
  forward a guess — the fourth stop class — and then
  `br update <task-id> --status blocked` (or leave it `in_progress` if your `br`
  has no blocked status), comment
  `br comments add <task-id> "BLOCKED — <reason>"`, and report with the finding,
  the task text it collides with, and the fix history.

Adjudicate only at the cap. Adjudicating earlier to end a loop is
pre-judging with a different name. Every adjudication is a bead comment —
a silent discard is forbidden.
