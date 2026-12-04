# Setup

Part of superpowers:subagent-driven-development. Run it at skill start, from
SKILL.md's Setup. `bash scripts/…` paths here are relative to the skill's
directory, `subagent-driven-development/`; run each by its absolute path, from
the working tree you're executing in.

- Find the active work: `br list --type epic --label sp-active --json`
  → `<epic-id>`. Mark the project started: `br update <epic-id> --status in_progress`
  — an epic runs `open → in_progress → closed` like any other bead, and
  finishing-a-development-branch closes it at integration. Re-running this on an
  epic already `in_progress` costs nothing, so a resumed session just repeats it.
  Record where the work starts, once — unless the epic already carries a
  comment beginning `start:` (a resumed session reuses it):
  `br comments add <epic-id> "start: $(git rev-parse HEAD)"`. This is the
  Final Review's MERGE_BASE. When HEAD is still the unpublished `chore(spec)`/`chore(plan)` carrier commit, use `HEAD~1` instead, so the carrier folds into the first feature's commit — and the
  recorded start survives that fold.
  Then `br epic status` shows what is done, and
  `br ready --epic <epic-id> --type task --json` shows what is executable next.
- List the features with
  `br list --type feature -a --json | jq -r '.issues | sort_by(.created_at) | .[] | select(.id | startswith("<epic-id>.")) | "\(.id) \(.status) \(.title)"'`
  — `-a` is what makes closed features appear at all, and `sort_by(.created_at)`
  puts them in the order the plan created them. Take them in that creation
  order, never id order: ids sort lexicographically, so `<epic-id>.10` would come
  before `<epic-id>.2`.
  An epic whose tasks hang off the epic itself has no feature tier;
  fall back to one commit per task and skip SKILL.md's step 6 entirely.
- Each epic owns a workspace: at skill start, run this skill's
  `bash scripts/sdd-workspace <epic-id>` — it prints the epic's git-ignored
  directory (`<repo-root>/.superpowers/sdd/<epic-id>/`), home to every
  disposable artifact for THIS epic: reports and review packages. Another
  epic's directory is never yours to read or write.
- The `.superpowers/sdd/` workspace is disposable scratch — `git clean -fdx`
  destroys it and that costs you nothing. Never keep state there.

Read the epic's spec (`br show <epic-id> --json | jq -r '.[0].design'`) and its
Global Constraints (`br show <epic-id> --json | jq -r '.[0].notes'`), and each
ready task's description. The spec is the authority a task's brief argues from,
and conflicts inside the plan resolve against it — you cannot rule without it.
An epic whose `design` is empty gets a comment saying so
(`br comments add <epic-id> "no spec in design — rulings on this epic are provisional"`),
and every ruling you make on it is provisional. Note the Global Constraints, and
create a todo per task bead plus one per feature, so the collapse is on your list
and not only in your head.
