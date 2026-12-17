---
name: using-spec-kit
description: Use when the repo has Spec Kit (.specify/) and brainstorming sized the work as a project, when your human partner asks to execute a Spec Kit feature or its tasks.md with superpowers, or when /speckit-superpowers-execute runs
---

# Using Spec Kit

Spec Kit plans *what*; superpowers controls *how*. In a Spec Kit repo, a project is
specified and broken into tasks by Spec Kit; then `tasks.md` is imported into beads and
superpowers executes it — worktree, strict TDD per task, Subagent-driven or Native execution,
review, finish.

**`tasks.md` is the contract.** Do not re-plan it: never add, split, merge or reorder tasks
yourself. New work reaches it only through Spec Kit (`/speckit-tasks`, `/speckit-converge`).
**One executor.** Never run `/speckit-implement` — superpowers executes, or nothing does.

**Announce at start:** "I'm using the using-spec-kit skill to plan this with Spec Kit" — or
"… to import and execute `specs/NNN-name`".

## When this applies

Run `bash scripts/speckit-detect` — the path is relative to this skill's directory, but the
command runs with the repository root as the working directory (it finds the repo from the cwd).
Exit 0 is Spec Kit mode: the repo root has `.specify/` and `.claude/skills/speckit-specify/`.
Exit 1 means it is not — go back to superpowers:brainstorming's own "A Project" flow.

- brainstorming sized the work as a project in a Spec Kit repo → start at **1**.
- your human partner already ran the `/speckit-*` steps and asks superpowers to execute, or
  `/speckit-superpowers-execute` invoked you → start at **2**.

Quick tasks, small changes and spikes never come here: they stay superpowers-native in any repo.

## 1. Plan with Spec Kit

Invoke each Spec Kit skill with the Skill tool (they live in the project's `.claude/skills/`),
in this order:

1. `/speckit-specify` — pass your human partner's request plus the understanding you wrote back
   in brainstorming. It writes `specs/NNN-name/spec.md` and records the feature in
   `.specify/feature.json`.
2. `/speckit-clarify` — its questions replace brainstorming's. Put each to your human partner,
   one at a time, and feed the answers back.
3. `/speckit-plan` — writes `plan.md`, and `research.md`, `data-model.md`, `contracts/` and
   `quickstart.md` where the feature needs them.
4. `/speckit-tasks` — pass this argument: "Do not generate standalone test tasks: every task is
   implemented test-first, so each task writes its own tests." A tests-only task could never
   close green under superpowers' TDD; the import folds any that appear anyway into the last
   non-test task of their phase, whose TDD loop writes them first and makes them pass.
5. `/speckit-analyze` — read-only consistency check; it is the spec self-review. Fix what it
   flags through the Spec Kit skill that owns the artifact, never by hand-editing `tasks.md`.

Spec Kit skills run their own extension hooks. A mandatory hook runs as Spec Kit says; relay an
optional one to your human partner — except `/speckit-superpowers-execute` after tasks, which is
this skill: continue at **2** instead of invoking it.

**Review gate.** Ask your human partner to review `specs/NNN-name/spec.md`, `plan.md` and
`tasks.md`, and wait for approval. Changes go back through the owning Spec Kit skill. This is
the spec-review stop of the chain; apart from `/speckit-clarify`'s questions above, do not stop
anywhere else in this section.

## 2. Import

Find the feature directory: the one your human partner named, else
`jq -r '.feature_directory // empty' .specify/feature.json`. Then, from the repo root:

```bash
bash <this-skill-dir>/scripts/speckit-import specs/NNN-name
```

It prints the epic id and turns the feature into beads, every bead carrying an external ref back
to its source:

| Spec Kit | Bead |
| --- | --- |
| `specs/NNN-name/` | epic — labelled `sp-active`; `design` indexes the feature files, `notes` holds the Global Constraints (constitution, plan.md's Technical Context, "tasks.md is the contract") |
| `## Phase N: …` | feature under the epic — one phase, one commit |
| `- [ ] T012 …` | task under its phase's feature; a non-`[P]` task depends on the one before it. Its indented detail lines ride along into the bead; a title over 200 characters is cut, the full text kept in the description |

Exit 1 means it refused and created nothing — read its stderr (a missing file, task lines that
sit under no `## Phase N:` heading, or a new task under a phase that is already closed) and
resolve that with your human partner. Exit 2 means a
`br` call failed part-way; stderr lists what was created — fix the cause and re-run, which
creates only what is still missing. Warnings on stderr (a ticked line with no bead, an unknown
`depends on`) are not failures; mention them.

Commit the carrier — amending one already on top (a small change that stepped up) instead of
stacking a second:

```bash
br sync --flush-only && git add .beads/ specs/NNN-name/
# By path: nothing else already staged goes in with it.
# Amend an unpublished carrier instead of stacking a second one on it.
if [ -z "$(git branch -r --contains HEAD)" ] &&
   git log -1 --format=%s | grep -qE '^(chore\((spec|plan)\)|spec|plan): '; then
    git commit --amend -m "chore(spec): <feature title>" -- .beads/ specs/NNN-name/
else
    git commit -m "chore(spec): <feature title>" -- .beads/ specs/NNN-name/
fi
```

Leave it unpushed — the executor folds this carrier into the first feature's commit.

When this import supersedes a small change that stepped up, then once the new epic is the
active one, close its open descendants, tasks first, then features, each with
`br close <id> --reason="superseded by <new-epic-id>"`, then the small epic the same way. They
are the beads whose id starts with `<small-epic-id>.`; closing them is how nothing is orphaned.

A re-run is always safe: it creates only beads whose external ref does not exist yet, and
re-adds the dependency edges of every open task bead (an existing edge is left as it is).
`speckit-import --check specs/NNN-name` compares `tasks.md` checkboxes with bead status and
prints any drift; beads is authoritative, so fix drift by ticking closed tasks with
`bash scripts/speckit-tick <tasks.md> <T-ID>…`, never by reopening or closing beads.

## 3. Hand off

Present the plan and ask for the execution method — the plan-review stop of the chain:

**"Imported `specs/NNN-name`: <N> task beads under epic `<epic-id>` (`br epic status` to view).
Please review them. Which execution approach would you prefer?**

**1. Subagent-driven (recommended)** — a fresh subagent per task, reviewed between tasks.

**2. Native** — every task in this session, one whole-branch review at the end."

Then invoke superpowers:subagent-driven-development or superpowers:executing-plans. Everything
downstream is unchanged, with three Spec Kit touches that are already built in:

- `close-task` ticks each task's `tasks.md` line inside the task's own commit.
- After the last feature closes, the executor runs the `/speckit-converge` loop before the
  Final Review.
- The Final Review's reviewer reads `spec.md` and `plan.md` as the requirements.

Execution runs in a worktree as usual. Spec Kit gitignores `.specify/feature.json`, so the
worktree starts without it; the converge loop restores it there from the epic's ref before it
runs `/speckit-converge`.

## Setup: the Spec Kit extension

Optional, once per repo. It adds `/speckit-superpowers-execute` (Spec Kit id
`speckit.superpowers.execute`; under Claude Code the dots become hyphens) and an optional
`after_tasks` hook, so running `/speckit-tasks` by hand offers the hand-off to superpowers.
Offer it when your human partner drives Spec Kit manually. Each superpowers version publishes the
extension as a release asset, listed in superpowers' extension catalog. Install it only after your
human partner has agreed, from the repo root. Spec Kit reads ONE catalog source:
`SPECKIT_CATALOG_URL`, else the project's `.specify/extension-catalogs.yml`, else
`~/.specify/extension-catalogs.yml`, else its built-in defaults. Add superpowers' catalog to the
one in use, never replace it:

- **`SPECKIT_CATALOG_URL` is set:** stop; tell your human partner superpowers' catalog must be in
  the catalog it names.
- **`.specify/extension-catalogs.yml` exists:**
  `specify extension catalog add --name superpowers --install-allowed https://raw.githubusercontent.com/Toshik1978/claude-code-plugins/main/plugins/superpowers/speckit-catalog.json`
- **Only `~/.specify/extension-catalogs.yml` exists:** do not edit it; show your human partner the
  `superpowers` entry from `<this-skill-dir>/../../speckit-extension-catalogs.yml` to add.
- **Neither:** `cp <this-skill-dir>/../../speckit-extension-catalogs.yml .specify/extension-catalogs.yml`
  — a project file replaces Spec Kit's built-in catalogs, so the shipped one keeps them.

Then:

```bash
grep -qxF 'extensions/.cache/' .specify/.gitignore || echo 'extensions/.cache/' >> .specify/.gitignore
specify extension add superpowers
```

Later releases arrive with `specify extension update superpowers`. `specify` copies the extension
into the repo; commit it, with `.specify/extension-catalogs.yml` when you created it. Its command is a one-line pointer to this skill, so the copy does not go stale when
superpowers updates.

## Not part of this flow

`/speckit-implement` (superpowers executes), `/speckit-taskstoissues` (beads tracks the work),
and hand edits to `tasks.md` (see the contract above).

<FORWARD-GATE>
Ending your turn at a phase boundary is a process failure. When this skill's
checklist is complete you MUST either invoke the next skill in this same turn,
or be stopped at one of the gates below with the question actually posed.

**The only legitimate stops in the chain:**

1. Intent — brainstorming's questions, playback and your pick of an approach, the builder
check's one round of questions, and your yes to a spike (in Spec Kit mode, also
`/speckit-clarify`'s questions)
2. Spec review — brainstorming stores the spec, you read it (in Spec Kit mode, using-spec-kit's
review of `spec.md`, `plan.md` and `tasks.md`)
3. "Is a plan warranted?" — brainstorming's judged plan skip
4. Plan review and execution method — writing-plans asks you to review the plan and choose Subagent-driven or Native (in Spec Kit mode, using-spec-kit does, after the import)
5. A blocker or escalation that cannot be resolved without a decision
6. The integration menu — finishing-a-development-branch

Anything else is a stall. "The spec is written" is not a stopping point; it is
the input to the next skill. Neither is "the plan is complete", "the tasks are
all closed", or "I've finished the review".
</FORWARD-GATE>
