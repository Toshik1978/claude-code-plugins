# Storing the Plan

Part of superpowers:writing-plans. The byte-exact write, read-back and commit
mechanics for the plan's beads. What goes in each bead, and how the beads are
shaped, stays in SKILL.md.

## The epic's notes

Load the file with the preserve idiom — `$(cat file)` strips every trailing
newline, so a Markdown file ending in `\n` (i.e. all of them) would be stored
one byte short:

```bash
# $(...) strips ALL trailing newlines; the `printf x` sentinel, removed again
# with ${v%x}, is what keeps them. Never pass "$(cat file)" directly.
# `&&`, never `;`: with `;` the substitution's exit status is printf's —
# always 0 — so an unreadable or mistyped path would come back as an empty
# string and `br update --notes=""` would overwrite the field with nothing.
# `&&` makes the read failure visible; the `if !` is what refuses to act on it.
if ! notes="$(cat /path/to/scratch/constraints.md && printf x)"; then
  echo "could not read constraints.md — refusing to write empty notes" >&2
  exit 1
fi
notes="${notes%x}"

br update <epic-id> --notes="$notes"
```

Verify this round-trip too — constraints silently losing bytes are constraints
every task will then be built against wrong:

```bash
br show <epic-id> --json | jq -j '.[0].notes' > /path/to/scratch/notes.readback
cmp /path/to/scratch/notes.readback /path/to/scratch/constraints.md \
  && echo "notes round-tripped byte-exact"
```

## A task's body

The write:

```bash
# $(...) strips ALL trailing newlines; the `printf x` sentinel, removed
# again with ${v%x}, is what keeps them. Never pass "$(cat file)" directly.
# `&&`, never `;`: with `;` the substitution's exit status is printf's —
# always 0 — so an unreadable or mistyped path would come back as an empty
# string and `br update --design=""` would overwrite the field with nothing.
# `&&` makes the read failure visible; the `if !` is what refuses to act on it.
if ! design="$(cat /path/to/scratch/task-body.md && printf x)"; then
  echo "could not read task-body.md — refusing to write a truncated design" >&2
  exit 1
fi
design="${design%x}"

br update <task-id> \
  --design="$design" \
  --acceptance-criteria="<how a reviewer knows this task is done>"
```

Verify each body round-tripped — a silent truncation here hands an implementer an
incomplete brief:

```bash
br show <task-id> --json | jq -j '.[0].design' > /path/to/scratch/design.readback
cmp /path/to/scratch/design.readback /path/to/scratch/task-body.md \
  && echo "design round-tripped byte-exact"
```

**`jq -j`, not `jq -r`.** `-r` appends a trailing newline to its output, which
silently re-supplies exactly the byte a `$(cat …)` write drops — so the older
`jq -r … | diff - task-body.md` form reports "identical" on a value that lost
its trailing newline, i.e. it cannot fail for the loss it exists to catch.
`-j` writes the stored bytes and nothing else, so `cmp` compares the real
value. Byte-exact means this `cmp` is silent and exits 0.

## The commit

Run `br sync --flush-only`, then:

```bash
git add .beads/
# By path: nothing else already staged goes in with the plan.
# Amend only while the carrier is private and still on top; otherwise a plain
# commit is correct — see the reference below.
if [ -z "$(git branch -r --contains HEAD)" ] &&
   git log -1 --format=%s | grep -qE '^(chore\((spec|plan)\)|spec|plan): '; then
    git commit --amend -m "chore(plan): <project>" -- .beads/
else
    git commit -m "chore(plan): <project>" -- .beads/
fi
```

The rules are in
[commit discipline](../../using-superpowers/references/commit-discipline.md).
