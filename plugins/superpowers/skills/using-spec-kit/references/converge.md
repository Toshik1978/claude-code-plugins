# Spec Kit: converge before the Final Review

Only when both hold — otherwise skip this section:

- `bash ../using-spec-kit/scripts/speckit-detect` exits 0. This path, and the `speckit-import` path
  below, are relative to the executing skill's directory (`subagent-driven-development/` or
  `executing-plans/`, whichever sent you here), but the command runs with the repository root as
  the working directory — as does every command in this section.
- The epic's external ref starts with `speckit:` —
  `br show <epic-id> --json | jq -r '.[0].external_ref'` prints `speckit:<feature-dir>`. An epic
  that did not come from `speckit-import` skips this section, even in a Spec Kit repo.

After the last feature closes, and before the Final Review, point Spec Kit at the feature. Spec
Kit gitignores `.specify/feature.json`, so the worktree this runs in has none, and
`/speckit-converge` would stop with "Feature directory not found". Write it from the epic's ref:

```bash
jq -cn --arg fd "<feature-dir>" '{feature_directory: $fd}' > .specify/feature.json
```

1. Invoke `/speckit-converge` with the Skill tool. It checks the code against `spec.md`,
   `plan.md` and `tasks.md`, and either reports the feature converged — leaving `tasks.md`
   byte-for-byte unchanged — or appends a `## Phase N: Convergence` section of new tasks.
   Superpowers' execution stands in for `/speckit-implement`, so converge's "run only after
   `/speckit-implement`" precondition is met; ignore its recommendation to run
   `/speckit-implement` — steps 3–5 handle the new tasks.
2. `git diff --quiet -- <feature-dir>/tasks.md` exits 0: converged — go to the Final Review.
3. Count the Convergence phases:
   `grep -c '^## Phase [0-9]*: Convergence' <feature-dir>/tasks.md`. Above 3, stop — see the
   cap below.
4. Otherwise run `bash ../using-spec-kit/scripts/speckit-import <feature-dir>`; the new phase
   becomes a new feature bead under the epic. Stage `git add <feature-dir>/tasks.md .beads/`
   and leave them staged: they ride that feature's first task commit, never a commit of
   their own.
5. Execute that feature exactly like every other — `FEATURE_BASE`, the task loop, the
   feature close — then go back to step 1.

At most 3 convergence rounds: at most 3 Convergence phases are imported and executed. The count
lives in `tasks.md`, so it survives compaction. If `/speckit-converge` appends a fourth, do not
import it — stop and escalate: it is a blocker that needs your human partner's decision. List
the tasks it appended.

In the executor's Final Review, also give the reviewer `<feature-dir>/spec.md` and
`<feature-dir>/plan.md` as the requirements the branch must meet.
