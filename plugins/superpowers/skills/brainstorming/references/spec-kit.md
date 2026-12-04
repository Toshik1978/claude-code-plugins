# Spec Kit Repos

Part of superpowers:brainstorming. Read when `speckit-detect` exited 0 at Size
the Work or at "A Project"'s Spec Kit gate (this repo plans projects with Spec
Kit), and again when a small change steps up in such a repo.

For a project, invoke superpowers:using-spec-kit instead of "A Project",
passing on the approach they picked and its trade-offs as input for
`/speckit-plan`, so `plan.md` records them — Spec Kit's `/speckit-clarify` asks
what is still open, `spec.md` and `plan.md` are the spec, and the import creates
the epic.

Quick tasks, small changes and spikes stay superpowers-native in a Spec Kit repo
too. A small change that steps up mid-way also goes to
superpowers:using-spec-kit; once its import has made the new epic the active
one, close the small change's open descendants, tasks first, then features,
each with `br close <id> --reason="superseded by <new-epic-id>"`, then the small
epic the same way. They are the beads whose id starts with `<small-epic-id>.`.

An epic that already existed when you started — one filed ahead of the
brainstorm — is superseded the same way: write nothing into it, and once the
import's epic is the active one, close its open descendants and then it with
`--reason="superseded by <new-epic-id>"`. Tell your human partner which ids you
closed.
