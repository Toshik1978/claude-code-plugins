# Superpowers

A complete software-development methodology for Claude Code, delivered as a set of
composable skills plus a session-start hook that makes sure your agent actually uses them.

> This is a personal fork of [obra/superpowers](https://github.com/obra/superpowers) by
> Jesse Vincent and the folks at [Prime Radiant](https://primeradiant.com), adapted for
> [Anton Krivenko's marketplace](https://github.com/Toshik1978/claude-code-plugins).
> See [Fork changes](#fork-changes) and [Credits](#credits).

## How it works

From the moment you start building something, the agent *doesn't* jump straight to code.
It first draws out what you actually want, and why — open questions that get you describing it,
then its understanding played back in chunks short enough to actually read, so you can correct
it. Only once it understands does it size the work: a quick, clear task it just does; a small
change gets a short design doc and goes straight to an implementation plan; a project gets a spec
a builder could plan from, checked first by a fresh subagent playing that builder, and only then
an implementation plan detailed enough for a capable engineer to follow — emphasizing true red/green TDD, YAGNI, and DRY.

Once you've reviewed the plan and picked how to run it, it either runs a subagent-driven-development
loop — a fresh subagent per task, reviewed for spec compliance and code quality, then a
whole-branch review at the end — or Native execution: the session implements every task itself,
then one fresh reviewer on the most capable approved model (`opus` unless you approve more) checks the whole branch. Because
the skills trigger automatically, you don't need to do anything special — the agent just has
Superpowers.

## Install

Add the marketplace once (if you haven't already):

```
/plugin marketplace add Toshik1978/claude-code-plugins
```

Then install the plugin:

```
/plugin install superpowers@toshik1978-claude-code-plugins
```

The plugin's `SessionStart` hook injects the `using-superpowers` bootstrap at the start of
each session (and after `/clear` or `/compact`), which is what makes the skills auto-trigger
at the right moments.

## The workflow

1. **brainstorming** — Activates before building anything. Draws out what you actually
   want, and why, plays its understanding back for correction, then sizes the work: a quick
   task is just done, a small change gets a short design doc in beads and is planned like a
   project, and a project gets a spec in beads that a builder subagent checks before you review it.
2. **using-git-worktrees** — Creates an isolated workspace on a new branch, runs project
   setup, verifies a clean test baseline.
3. **writing-plans** — Breaks the approved design into bite-sized tasks with exact file
   paths, signatures, test assertions, and verification steps.
4. **subagent-driven-development** / **executing-plans** — Dispatches a fresh subagent per
   task with two-stage review, or implements every task natively in this session with one
   whole-branch review at the end.
5. **test-driven-development** — Enforces RED-GREEN-REFACTOR throughout implementation.
6. **requesting-code-review** / **receiving-code-review** — Reviews against the plan and
   responds to findings by severity.
7. **finishing-a-development-branch** — Verifies tests and presents merge/PR/keep/discard
   options.

**The agent checks for relevant skills before any task.** These are mandatory workflows,
not suggestions.

## What's inside

**Testing**
- **test-driven-development** — RED-GREEN-REFACTOR cycle (includes `writing-good-tests`, a
  positive catalog of six rules with a falsifiability discipline)

**Debugging**
- **systematic-debugging** — 4-phase root-cause process (root-cause-tracing,
  defense-in-depth, condition-based-waiting techniques)
- **verification-before-completion** — Confirm it's actually fixed
- **diagnosing-superpowers** — Figures out what went wrong in a session, citing `path:line`
  evidence; can build a scrubbed bundle or draft an issue for this repo

**Collaboration**
- **brainstorming** — Drawing out intent before building (with an optional local browser-based
  visual companion)
- **writing-plans** — Detailed implementation plans
- **executing-plans** — Native execution: every task in this session, one whole-branch review
- **dispatching-parallel-agents** — Concurrent subagent workflows
- **subagent-driven-development** — Fast iteration with two-stage review
- **requesting-code-review** / **receiving-code-review** — Review request and response
- **using-git-worktrees** — Parallel development branches
- **finishing-a-development-branch** — Merge/PR decision workflow
- **using-spec-kit** — Optional Spec Kit mode: plan with `/speckit-*`, import `tasks.md` into
  beads

**Meta**
- **writing-skills** — Create new skills following best practices
- **using-superpowers** — Introduction to the skills system (loaded at session start)

## Philosophy

- **Test-Driven Development** — Write tests first, always
- **Systematic over ad-hoc** — Process over guessing
- **Complexity reduction** — Simplicity as the primary goal
- **Evidence over claims** — Verify before declaring success

## Tracking with beads

This fork tracks its workflow artifacts in [**beads (`br`)**](https://github.com/Toshik1978/beads),
a local-first, git-friendly issue tracker (SQLite + JSONL, offline, agent-first).
`br` is a **hard dependency** — the skills stop with an install pointer if it is
missing. There is no Markdown-file or ledger fallback.

Beads is the single source of truth for structure, dependencies, status, *and*
prose. Rich text lives in the issue's own fields, and `.beads/` holds only
`issues.jsonl`, `config.yaml`, and `.gitignore`. The rule: a bead's
**description** carries enough to schedule the work; its **design** carries
enough to execute it; its **acceptance_criteria** carries the bar it is measured
against; its **notes** carry the constraints that bind every task. One fact, one
field — a spec whose `design` ends with an `## Acceptance criteria` section
duplicating `acceptance_criteria` is two lists that drift, so each of those
fields is written exactly once and never restated inside another.

**Reading it back:** `br show <id>` prints every field, `design`,
`acceptance_criteria`, and `notes` included. On a terminal it renders the
markdown; piped it emits the raw markdown source unchanged, so an agent reading
the pipe sees exactly what was stored. From a script, use
`br show <id> --json | jq -r '.[0].design'`.

| Superpowers concept | Beads |
| --- | --- |
| Spec | **Epic**, prose in its `design` |
| Spec acceptance criteria | **Epic**, in its `acceptance_criteria` — never a section of `design` |
| Global Constraints | **Epic**, in its `notes` |
| Feature in the spec | **Feature** (`--parent` the epic), criteria in its `acceptance_criteria` |
| Task in the plan | **Task**, body in its `design` (`--parent` its feature), done-test in its `acceptance_criteria` |
| Bug found during work | **Bug** |
| SDD progress ledger | issue **status** (`open` → `in_progress` → `closed`) — the ledger is removed |

Containment is native parent-child (`br create --parent`), which gives
hierarchical ids (`epic.1.2`) and `br epic` rollup; ordering is `br dep add`.
`br ready --type task` surfaces exactly the next executable tasks, and
`br epic status` shows rollup progress. Progress survives compaction because
status is committed in `.beads/issues.jsonl` — more durable than the old
git-ignored ledger.

Because every branch commits that file, brainstorming also wires br's merge driver
(`.beads/issues.jsonl merge=beads` in `.gitattributes`, plus the per-clone
`git config merge.beads.driver "br merge-driver %O %A %B"`), so merging a branch onto a base
that moved merges the issues by id instead of conflicting line by line. A `br` without
`merge-driver` skips it, and an unwired clone just falls back to git's ordinary text merge.

**Progress at a glance.** While an epic is active, the plugin's mod (`hooks/register.ts`) adds a
compact label to the footer's mode labels — right-aligned on the row with your status line, so no
extra row: `sp <epic-id> <closed>/<total>`, counting the epic's task beads (just `sp <epic-id>` for
an epic with none, such as an opted-out one). It refreshes at session start, when a turn ends, and right
after a Bash call that runs `br`, `close-task`, `close-feature`, `close-epic`, `task-done` or
`speckit-import`, so it counts up as
tasks close. It never touches your configured status line, and shows nothing without `br`,
`.beads/`, or an active epic. It needs a Claude Code version with mod support; on an older one only
the label is missing.

## Run checkpoints

A long subagent-driven or native run can grow past the point where the model works well. The
mod's **checkpoint** (`hooks/checkpoint.ts`) compacts the conversation at a safe boundary and
resumes the run on its own, from the beads state: beads is the record of what is done, so nothing
is lost and nothing is redone.

**How it works.** When a run closes a feature (or a task) and the context is at or above the
threshold, the boundary call's result carries a note telling the controller to end its turn with
one line, `Checkpoint: <epic-id>`. At the end of that turn the mod compacts the conversation, with
instructions to keep the epic, the executor and the rulings, then submits a prompt that re-invokes
the executor and resumes at `br ready`. The next feature's `FEATURE_BASE` is the current `HEAD`.
With `task`, a feature's `close-feature` is a boundary too, and a task close that leaves its feature
with no open task does not arm: the feature's `close-feature`, still owed, is the boundary there.
A task close that arms stops the subagent-driven controller before that task's provenance
comment, so the resumed run writes it first.

**When it never fires.** The checkpoint arms only when all of these hold, and does nothing
otherwise:

- the session is interactive, drawing on a surface such as the REPL's terminal: a headless
  session (`-p` or the SDK) never arms, since it cannot compact. It is asked at the boundary, so a
  mod picked up mid-session with `/reload-plugins` arms too;
- the call is the main thread's, not a subagent's;
- the main thread invoked `subagent-driven-development` or `executing-plans`, and neither
  `brainstorming` nor `writing-plans` came after it; the skills a run invokes along the way (TDD,
  debugging, code review, verification) leave it alone. Invoking an executor also records it for
  the active epic in the plugin's store, so a session that never saw the Skill call (resumed,
  restarted, or a controller that resumed from beads after a compaction) arms with the epic's
  stored executor; `brainstorming` and `writing-plans` forget it, and `/clear` forgets the
  session's but keeps the stored one;
- the Bash call runs a boundary command (`close-feature`, and with `task` also `close-task` or
  `task-done`), anywhere in the line, piped on or followed by other commands, but not backgrounded
  with `&`; `br` shows the bead it names closed; the script printed none of its `<name>: …`
  problem lines; and, when the close ends the line so the exit code is its own, it exited 0. A
  refused close (exit 1) or one that closed without collapsing (exit 2) never arms. A close that
  moved to the background (`run_in_background`, or a foreground call that outran the Bash tool's
  timeout, as a collapse running the pre-commit hooks often does) is checked when its task's
  notification arrives: `completed`, exit 0 when it ended the line, and no problem line in its
  output file. The note then rides the result of the next main-thread tool call;
- the active `sp-active` epic still has an open feature (`feature`) or open task (`task`), so the
  last boundary never checkpoints and the final review and `close-epic` run uninterrupted;
- the context is at or above the threshold.

Once the controller has read the note, any further main-thread tool call disarms it: a controller
that keeps working is not compacted at its next turn end. Calls sent in the same message as the
close do not count, since they were chosen before the note could be read. A turn the person interrupts (Esc) disarms it too: nothing
compacts and no resume prompt goes out, since the person has taken over. Compaction only ever
happens at a turn end, never mid-turn. Background agents still running put it off to a later turn
end; a compaction the engine rejects is retried a few seconds later. Both waits are bounded
(three), after which the run resumes without compacting. Whatever the compaction does (compacts,
is skipped, rejected or throws), the resume prompt goes out exactly once, so the run is never left
idle.

A boundary that does not arm says why in the debug log (`claude --debug`), one
`superpowers checkpoint: <script> <id> did not arm: …` line per failed gate, never in the transcript.

**Settings.** Two options, declared as the plugin's `userConfig` and drawn in `/config`, which is
the reliable way to set them:

| Option | Default | Meaning |
|---|---|---|
| `compactThreshold` | `250000` | Context size, in tokens, at or above which a boundary checkpoints. `0` checkpoints at every boundary. |
| `checkpointAt` | `feature` | Where a run may checkpoint: after each closed `feature`, or after each closed `task`. |

They live in `settings.json` under `pluginConfigs`, keyed by the plugin's id. For the plugin
installed from this marketplace that is `superpowers@toshik1978-claude-code-plugins`; a
`--plugin-dir` plugin uses its bare name, `superpowers`:

```json
{
  "pluginConfigs": {
    "superpowers@toshik1978-claude-code-plugins": {
      "options": {
        "compactThreshold": 250000,
        "checkpointAt": "feature"
      }
    }
  }
}
```

**The backstop, and a pitfall.** The checkpoint only reaches a boundary, and a feature or a task
can run long, so keep Claude Code's own `autoCompactWindow` set as the backstop that compacts when
a run gets too large between boundaries. Mind that a per-model entry,
`modelSettings["<model>"].autoCompactWindow`, overrides the global one: in one setup a model's
`"autoCompactWindow": "auto"` overrode a global `autoCompactWindow: 400000`, and a run reached 923k
tokens before anything compacted. Check the per-model entries when the backstop seems not to hold.

## Spec Kit mode (optional)

Superpowers works on its own, or together with [GitHub Spec Kit](https://github.com/github/spec-kit)
in the split "Spec Kit plans *what*, superpowers controls *how*". Nothing is configured: a repo is
in Spec Kit mode when it has `.specify/` and Spec Kit's Claude Code skills
(`specify init --integration claude`). Without them, nothing below applies.

- **Planning.** When brainstorming sizes the work as a project, superpowers:using-spec-kit drives
  `/speckit-specify` → `/speckit-clarify` → `/speckit-plan` → `/speckit-tasks` →
  `/speckit-analyze`. You review `spec.md`, `plan.md` and `tasks.md`. Quick tasks, small changes
  and spikes stay superpowers-native.
- **Import.** `speckit-import` turns `specs/NNN-name/` into beads: the feature is the epic, each
  `## Phase N` a feature (one commit), each `T###` a task. Every bead carries an external ref to
  its source line, so a re-run imports only what is new. Test-only tasks fold into the task they
  test — superpowers writes every task test-first.
- **Execution.** Subagent-driven or Native, as usual. `tasks.md` is the contract: never re-planned,
  and `/speckit-implement` is never used. Closing a task ticks its `tasks.md` checkbox inside the
  task's own commit.
- **Converge.** After the last feature, the executor runs `/speckit-converge`, imports any tasks it
  appends, and repeats — at most three rounds — before the final review.
- **Manual hand-off.** Ran the `/speckit-*` steps yourself? Ask superpowers to execute the feature,
  or install the extension once per repo and `/speckit-tasks` will offer
  `/speckit-superpowers-execute` (Spec Kit id `speckit.superpowers.execute`). Each plugin version
  publishes it as a release asset, listed in the extension catalog
  [`speckit-catalog.json`](./speckit-catalog.json) with its sha256, which Spec Kit verifies. Add that
  catalog to the one catalog source Spec Kit uses — `SPECKIT_CATALOG_URL`, else the project's
  `.specify/extension-catalogs.yml`, else `~/.specify/extension-catalogs.yml`, else its built-in
  defaults (`specify extension catalog list` shows which):

  - **The project has `.specify/extension-catalogs.yml`:**
    `specify extension catalog add --name superpowers --install-allowed https://raw.githubusercontent.com/Toshik1978/claude-code-plugins/main/plugins/superpowers/speckit-catalog.json`
  - **Only `~/.specify/extension-catalogs.yml` exists:** add the `superpowers` entry from
    [`speckit-extension-catalogs.yml`](./speckit-extension-catalogs.yml) to it.
  - **Neither:** copy [`speckit-extension-catalogs.yml`](./speckit-extension-catalogs.yml) to
    `.specify/extension-catalogs.yml` and commit it, so every clone can update. A project file
    replaces Spec Kit's built-in catalogs, so this one keeps them beside superpowers'.
  - **`SPECKIT_CATALOG_URL` is set:** it replaces every other source; superpowers' catalog has to be
    in the catalog it names.

  Then install once and update after each release — or ask superpowers to set it up:

  ```bash
  echo 'extensions/.cache/' >> .specify/.gitignore
  specify extension add superpowers
  specify extension update superpowers
  ```

The combined flow follows
[Spec Kit vs Superpowers](https://dev.to/truongpx396/spec-kit-vs-superpowers-a-comprehensive-comparison-practical-guide-to-combining-both-52jj)
by truongpx396.

## Fork changes

Synced with upstream **v7.1.0**. What differs here:

- **Optional Spec Kit mode.** Upstream has no Spec Kit integration. Here a repo with `.specify/`
  is planned by Spec Kit and executed by superpowers — see
  [Spec Kit mode](#spec-kit-mode-optional). New: the `using-spec-kit` skill with its
  `speckit-detect`, `speckit-parse`, `speckit-import` and `speckit-tick` scripts, and the
  `speckit-extension/` directory. Changed, each gated on `speckit-detect` or a `speckit:`
  external ref: brainstorming's project route, `close-task` (ticks `tasks.md`),
  `close-feature` (lets that staged tick ride the feature's commit), and the converge loop
  before both executors' final review.
- **An active-epic label.** A fork-only mod, `hooks/register.ts`, sits beside upstream's
  shell `SessionStart` hook (taken unchanged) and shows `sp <epic-id> <closed>/<total>` — see
  [Tracking with beads](#tracking-with-beads). Tested by `tests/epic-status.test.ts` under
  `claude plugin test`.
- **Run checkpoints.** A fork-only part of the mod, `hooks/checkpoint.ts`, compacts a long
  subagent-driven or native run at a feature (or task) boundary once the context passes a
  threshold, then resumes it from beads — see [Run checkpoints](#run-checkpoints). The mod
  appends its note to the boundary call's tool result, and the executors' skills tell the
  controller to obey it; tested by `tests/checkpoint.test.ts` under `claude plugin test`.
- **Lean dispatches.** Reviewers (task, re-review and whole-branch) write their full report to a
  file and return a short status: a verdict line, the severity counts, one line per Critical or
  Important finding and the file path. Implementers return at most five lines and keep the rest in
  their report file, so the controller's context holds verdicts, not reviews. `close-task`,
  `close-feature`, `task-done` and `task-start` are quiet on success, printing only what a
  controller needs (the collapsed SHA, the workspace and package paths) and every failure message
  in full.
- **Work is tracked in beads, not Markdown files.** See [Tracking with beads](#tracking-with-beads)
  above. Upstream stores the spec, the plan, and SDD progress as files under `docs/superpowers/`
  and `.superpowers/sdd/`; this fork stores them in beads issue fields, so
  status survives compaction *and* `git clean -fdx`. The SDD workspace keeps only disposable
  handoff artifacts, scoped per epic (`.superpowers/sdd/<epic-id>/`).
- **Bead bookkeeping never gets its own commit.** Upstream leaves each task's
  `br close` to land wherever it lands, which in practice means a `chore: close …`
  commit beside every real one. Here the rules are stated once in
  [`skills/using-superpowers/references/commit-discipline.md`](./skills/using-superpowers/references/commit-discipline.md)
  and enforced by
  [`skills/subagent-driven-development/scripts/close-task`](./skills/subagent-driven-development/scripts/close-task),
  which closes the bead and amends `.beads/` into the task's own commit — refusing
  before it closes anything whenever it cannot proceed safely (a path outside
  `.beads/` already staged, a bad argument, no git repo or no `.beads/`, an
  unresolvable base, an unborn HEAD, a failing `br close`); when the
  commit is published or the task produced no commit, it still closes the bead
  and leaves `.beads/` staged for the next commit to carry. The spec and plan
  share one carrier commit, `chore(spec)`/`chore(plan)` — there so a fresh worktree sees
  the epic — which folds into the first feature's commit; once the
  worktree exists, [`release-carrier`](./skills/using-git-worktrees/scripts/release-carrier)
  moves the base branch back off it, so it never lands on the base either. The epic close —
  through [`close-epic`](./skills/subagent-driven-development/scripts/close-epic), which also
  drops `sp-active` — rides the branch tip into the merge or the PR. Fix-round commits stay separate while the
  loop runs — the scoped re-review diffs `FIX_BASE..HEAD` — and are collapsed with
  the rest of the feature at its boundary.
- **One commit per feature.** The feature bead is the commit unit, not the task
  bead: task and fix-round commits are working state that the review machinery
  needs, and
  [`skills/subagent-driven-development/scripts/close-feature`](./skills/subagent-driven-development/scripts/close-feature)
  collapses them into a single commit and closes the feature bead into it when the
  feature's last task closes. It refuses while a child is still open, and never
  rewrites a range that has been published.
- **A forward gate, not just a hard gate.** Upstream forbids advancing before the
  design is approved but says nothing about stopping, so the chain could stall
  after brainstorming and wait. Each process skill now carries a `<FORWARD-GATE>`
  naming the only six legitimate stops; everything else must invoke the next
  skill in the same turn. Skipping the plan for a project whose spec is self-describing is
  one of those six — as a posed question, never as silence.
- **Brainstorming's sizes map onto beads.** Upstream v7.1.0's brainstorming
  is the base — look before asking, a first message that plays a detailed request back,
  a question only when its answer changes what gets built, the agent's own design offered whole when
  brainstorming wasn't asked for, approaches laid out in a message of their own — and its sizes are
  re-mapped: a quick, clear task, a one-file tool and a change shown whole create nothing; a project's spec goes into the epic's `design`
  (not `docs/superpowers/specs/`) with a feature bead per feature; and upstream's builder check,
  which replaces the spec reviewer, reads `br show <epic-id>` rather than a file, after a
  field-boundaries pre-check. The HARD-GATE stays staged, each approval unlocking only the next
  stage; a short design approved in the first message is written into the epic as approved. In a
  Spec Kit repo, "A Project" opens with a `speckit-detect` gate, so a project spec never lands in
  an epic there, even a pre-filed one. Opting out of the questions skips the questions and the
  approvals, not the tracking.
- **A small change is planned like a project.** Upstream v7.0.1 writes a short design doc for a
  small change and goes to writing-plans; here that doc is the epic's `design`, with a feature bead
  per feature (one is fine), and the builder check is skipped. Writing-plans then breaks it into
  task beads, and execution and `finishing-a-development-branch` are the same as for a project.
  Only opting out of the questions keeps a minimal epic (description, `design`,
  `acceptance_criteria`, `sp-active`, `in_progress`) with no feature or task beads, built inline
  under TDD: every downstream skill finds the project through that label, and
  finishing-a-development-branch has nothing to close without it. Having no children is the point —
  `close-epic` then succeeds immediately instead of refusing over open children.
- **Fork-only references moved out for the compaction cut.** Context compaction cuts a `SKILL.md`
  at 20000 bytes, so every one stays under it (the test suite checks), and the fork's step
  mechanics live in `references/`, each pointed at from the step that needs it: brainstorming's
  beads storage, builder-check sorting, judged plan skip and Spec Kit routing; the setup,
  dispatch, review, task-close and feature-close mechanics of subagent-driven-development and
  executing-plans (beside upstream v7.0.1's own references); writing-plans'
  `references/storing-the-plan.md`; and the Spec Kit converge loop, which both executors share
  from [`skills/using-spec-kit/references/converge.md`](./skills/using-spec-kit/references/converge.md).
  The text moved, not changed; writing-skills' supporting docs follow upstream's `references/`
  layout.
- **Rulings are bead comments, and they are read back.** Upstream's subagent-driven
  controller rules the same way, but records each decision in a ledger file inside the
  workspace it deletes at Finish. Here it rules, records the decision with `br comments add
  <id> "Ruling: …"`, and keeps going — only four things stop it, and a plan conflict is not
  one of them. Every ruling comment opens with that `Ruling:` marker, parked findings
  included, because the Finish step collects them all back out of beads into its final
  message: nothing decided on your behalf stays invisible. The comments are committed in
  `.beads/issues.jsonl`, which is what makes ruling instead of asking recoverable rather than
  reckless.
- **Native execution runs on beads.** Upstream v6.4.1 rebuilt `executing-plans` around a ledger
  file and helpers that read plan files. Here the same Native loop — no check-ins between tasks,
  TDD as the per-task gate, one whole-branch review on the most capable approved model at the end — runs on
  the epic's task beads: `scripts/task-start` validates the bead and marks it started, and
  `scripts/task-done` runs the tests and, only on a pass, closes the task through `close-task` and
  records provenance as a bead comment. Features still collapse through `close-feature`.
- **Plans carry a Review Focus in the epic's `notes`**, beside Global Constraints; each line's
  pinning test goes into the task bead that owns the code.
- **Diagnosis reports come here.** `diagnosing-superpowers` searches and files issues on
  [Toshik1978/claude-code-plugins](https://github.com/Toshik1978/claude-code-plugins/issues), not
  upstream's tracker: a bug in this fork's beads layer is this fork's to triage, and anything
  upstream-caused is forwarded from here.
- **Diagnosis counts in code, judges in prose.** Upstream's repeated-work and cost-and-time
  analysts group tool calls and total tokens by hand. Here
  [`skills/diagnosing-superpowers/scripts/session-facts`](./skills/diagnosing-superpowers/scripts/session-facts)
  does that from the Claude Code transcript — counting each message's usage once, since the
  transcript repeats it on every content-block record — and the analysts keep only the judgment
  calls. On a transcript format it does not know, it exits 3 and the analysts fall back to the
  manual steps.
- **`render-graphs.js` stays CommonJS.** Upstream's Windows fixes for it are taken; its ESM
  conversion is not. This fork vendors `skills/` without the repo-root `package.json` that carries
  upstream's `"type": "module"`, so Node parses the file as CommonJS and an `import` statement would
  be a syntax error rather than a runtime surprise. The test suite runs `node --check` over it so a
  later sync cannot take the conversion by accident.
- Focused on Claude Code. Upstream ships install paths and porting docs for a growing set of other
  harnesses; none of that is vendored here, and keeping an inventory of them is upstream's job, not
  this README's. The `SessionStart` hook invokes `hooks/session-start` directly rather than through
  upstream's `run-hook.cmd` dispatcher, keeping upstream's `shell: bash` fix so it still works
  under Git Bash on Windows.
- Removed the visual companion's telemetry: upstream loaded a remote Prime Radiant logo from
  `primeradiant.com` (with the version as a query parameter) as usage telemetry. This fork
  renders local text only — no remote asset, no phone-home. The visual companion itself still
  works, fully local.
- Removed upstream contributor guidelines and internal working docs that don't apply to this
  fork.

## Keeping up with upstream

`.upstream.json` records the upstream commit this fork is synced to, plus a reason for every
file that intentionally differs. To see what a new upstream release would mean here, run from the
repository root:

```
./scripts/superpowers-upstream.sh
```

It fetches upstream and sorts the changed files into three lists: **TAKE** (upstream changed it,
the fork never did — copy as-is), **RECONCILE** (both changed it — take upstream, re-apply the
fork's edit), and **UNCHANGED** (fork divergence upstream left alone). It exits non-zero if
`.upstream.json` has drifted from reality — a file that diverges with no recorded reason, or a
recorded reason for a file that now matches upstream.

After a backport, update `tag`, `commit`, and `synced` in `.upstream.json`.

## Credits

Superpowers was created by [Jesse Vincent](https://blog.fsck.com) and
[Prime Radiant](https://primeradiant.com). See the
[original release announcement](https://blog.fsck.com/2025/10/09/superpowers/) and the
[upstream repository](https://github.com/obra/superpowers). This fork is maintained by
Anton Krivenko.

## License

MIT — see [LICENSE](./LICENSE). Original work © 2025 Jesse Vincent; fork © 2026 Anton Krivenko.
