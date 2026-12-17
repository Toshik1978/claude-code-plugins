# Stepping Up

Part of superpowers:brainstorming. Read when a small change grows into a
project mid-task, outside a Spec Kit repo.

Stepping up from a small change is cheap: the epic already exists, so before
the plan you flesh out its `design` into a full spec and add feature beads for
the new scope, following "A Project" in SKILL.md from step 1 on that epic, the
builder check included.

Once task beads exist, stepping up also re-plans: writing-plans adds task beads
for the new scope, and any open task the new spec makes obsolete is closed with
`br close <task-id> --reason="superseded by the stepped-up spec"`. If that
leaves a feature with no open task, close it with `close-feature` (`br close`
if it has no commits).

A change you showed whole has no epic yet: start "A Project" from step 1, as a
small change or a project, whichever it has become.
