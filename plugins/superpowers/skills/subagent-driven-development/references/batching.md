# Batching Small Same-Shape Work

Part of superpowers:subagent-driven-development.

**Batch small same-shape work.** When the plan lists several tasks that are
each a small, independent edit of the same kind — the same one-line fix,
constant change, or field addition repeated across files — do not dispatch
one subagent per task. Compose ONE dispatch brief listing every file and
its change, send the whole batch to a single subagent, and review its diff
as one unit. Reserve one-dispatch-per-task for work that needs its own
judgment, its own tests, or its own review surface.

Batching changes what you dispatch, not what you record: each task in the batch
still gets its own bead status, provenance comment and `close-task`, because the
beads are what a compacted controller recovers from.

One dispatch is one BASE and one review: record BASE once before the batch, run
`review-package` once over `BASE..HEAD`, and review that diff as a unit. Each
task's provenance comment then cites that same range — one package covers the
batch, so generating one per batched task re-reviews the identical diff.
