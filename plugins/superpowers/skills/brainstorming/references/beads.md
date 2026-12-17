# Beads

Part of superpowers:brainstorming. How the design doc goes into beads: "Beads:
Storing the Spec" is read at "A Project" step 1 (the epic, its fields and its
feature beads) and step 4 (the carrier commit), for a small change and a
project alike; "Beads: an opt-out" is read when your human partner opted out of
the questions.

## Beads: Storing the Spec

This skill records the spec in beads (`br`), not in a Markdown file under
`docs/`. Beads holds the structure and status; the prose lives in the epic's
own fields. There is no separate directory for spec prose — `.beads/` holds
`issues.jsonl`, `config.yaml`, and `.gitignore`, nothing else.

**Preconditions (run before the first `br` call, whatever the size):**
- Require the CLI: `command -v br >/dev/null 2>&1 || { echo "beads (br) is required — install it: https://github.com/Toshik1978/beads"; exit 1; }`. If it is missing, stop and tell your human partner — there is no Markdown fallback.
- Bootstrap if needed: if there is no `.beads/` directory, run `br init --prefix <short-project-slug>`.
- `br init` writes a `.beads/.gitignore` that already excludes the local DB, locks, and sync/daemon files — do not add your own `.beads/*` ignore lines. Commit `.beads/` as-is.

**Merge `.beads/issues.jsonl` by issue id**, not line by line. Every branch commits that
file, so a merge onto a base that moved meanwhile conflicts on it; br's merge driver merges
the records field by field instead. Run this every time, bootstrap or not. It is idempotent,
does nothing with a `br` that predates `merge-driver`, and stages `.gitattributes` so the
spec commit below carries it. The `git config` half is per clone and never committed, which
is why it runs on every project:

```bash
if br merge-driver --help >/dev/null 2>&1; then
  grep -qxF '.beads/issues.jsonl merge=beads' .gitattributes 2>/dev/null \
    || { echo '.beads/issues.jsonl merge=beads' >> .gitattributes && git add .gitattributes; }
  git config merge.beads.driver >/dev/null \
    || git config merge.beads.driver "br merge-driver %O %A %B"
fi
```

**One fact, one field.** The epic's fields do not overlap, and nothing is stored
twice:

| Field | Holds | Written by |
| --- | --- | --- |
| `description` | one-paragraph summary: goal + Architecture + Tech Stack — enough to schedule the work | brainstorming |
| `design` | the spec prose | brainstorming |
| `acceptance_criteria` | the acceptance criteria, and nowhere else | brainstorming |
| `notes` | Global Constraints | writing-plans |

So the spec you write into `design` ends at the last design section: it carries
**no `## Acceptance criteria` heading**, because those bytes are the
`acceptance_criteria` field's job. Two copies of one list is two lists that
drift, and the whole point of a named field is that a reader can fetch it alone
(`br show <epic-id> --json | jq -r '.[0].acceptance_criteria'`) without pulling
the spec into context. Keep the criteria in their own scratch file from the
start — that way there is nothing to delete from `spec.md` and nothing to
resynchronise later.

**Create the epic and write the spec:**
1. `br create "<Project title>" --type epic --silent --description="<one-paragraph goal + Architecture + Tech Stack>"` — this prints only the id; call it `<epic-id>`. Keep it a summary; the spec itself goes in `design` next.
2. Write the full design into the epic's `design` field, and the acceptance criteria into `acceptance_criteria`. `br create` has no `--design` flag, so this is always a second call. Write each to its own scratch file first and load it into a variable. The value is not re-scanned by the shell, so backticks, quotes, `$VAR`, and fenced code blocks all survive intact — but **`$(cat file)` strips every trailing newline**, so a Markdown file ending in `\n` (i.e. all of them) would be stored one byte short. Use the preserve idiom:

   ```bash
   # $(...) strips ALL trailing newlines; the `printf x` sentinel, removed
   # again with ${v%x}, is what keeps them. Never pass "$(cat file)" directly.
   # `&&`, never `;`: with `;` the substitution's exit status is printf's —
   # always 0 — so an unreadable or mistyped path would come back as an empty
   # string and `br update --design=""` would overwrite the field with nothing.
   # `&&` makes the read failure visible; the `if !` is what refuses to act on it.
   if ! design="$(cat /path/to/scratch/spec.md && printf x)"; then
     echo "could not read spec.md — refusing to write a truncated design" >&2
     exit 1
   fi
   design="${design%x}"

   # Same idiom, same reasons, for the criteria — a separate file because they
   # are a separate field, never a trailing section of spec.md.
   if ! acceptance="$(cat /path/to/scratch/acceptance.md && printf x)"; then
     echo "could not read acceptance.md — refusing to write empty criteria" >&2
     exit 1
   fi
   acceptance="${acceptance%x}"

   br update <epic-id> \
     --design="$design" \
     --acceptance-criteria="$acceptance"
   ```

   **`--flag=value`, never `--flag value`.** A value that begins with `-` — which
   every Markdown bullet list does, so every acceptance-criteria value — is
   otherwise parsed as another flag, and the whole `br update` aborts without
   writing either field. The `=` form cannot be mistaken for one.

3. Verify the round-trip before moving on — a silent truncation here loses the spec:

   ```bash
   br show <epic-id> --json | jq -j '.[0].design' > /path/to/scratch/design.readback
   cmp /path/to/scratch/design.readback /path/to/scratch/spec.md \
     && echo "design round-tripped byte-exact"
   ```

   **`jq -j`, not `jq -r`.** `-r` appends a trailing newline to its output, which
   silently re-supplies exactly the byte a `$(cat …)` write drops — so the older
   `jq -r … | diff - spec.md` form reports "identical" on a value that lost its
   trailing newline, i.e. it cannot fail for the loss it exists to catch. `-j`
   writes the stored bytes and nothing else, so `cmp` compares the real value.
   Byte-exact means this `cmp` is silent and exits 0.

4. Mark it the active project — but first ensure it is the *only* active one: for every epic currently carrying the label (`br list --all --type epic --label sp-active --json` — `--all`, so a closed epic that kept the label is cleaned too), run `br label remove <that-epic-id> sp-active`; then `br label add <epic-id> sp-active`. Exactly one epic ever holds `sp-active`, so recovery is unambiguous.

**Create a feature per spec feature:**
- For each feature in the design: `br create "<Feature>" --type feature --parent <epic-id> --silent --description="<what it delivers>" --acceptance-criteria="<how we know it is delivered>"`. A feature has the same fields the epic does, so its criteria go in `acceptance_criteria` — not appended to its description. The `--parent` link makes the feature a child of the epic (hierarchical ids like `<epic-id>.1`), so `br epic status` tracks rollup and `br epic close-eligible` can close the epic once its children close.

**Commit:** once the builder check's answers are in (a small change has no builder check: once its short design and feature beads are stored):

```bash
br sync --flush-only && git add .beads/
# Commit by path: nothing else already staged goes in with the carrier.
set -- .beads/
git diff --cached --quiet -- .gitattributes || set -- "$@" .gitattributes
# Amend an unpublished carrier instead of stacking a second one on it.
if [ -z "$(git branch -r --contains HEAD)" ] &&
   git log -1 --format=%s | grep -qE '^(chore\((spec|plan)\)|spec|plan): '; then
    git commit --amend -m "chore(spec): <project>" -- "$@"
else
    git commit -m "chore(spec): <project>" -- "$@"
fi
```

The amend covers a small change stepping up: its carrier and this one become one commit.

This commit is a carrier, not a deliverable: it exists so a fresh worktree can
see the epic, and it does not survive onto the branch — the executor folds it
into the first feature's commit. Leave it unpushed: writing-plans amends the
plan into it rather than adding a second commit — see
[commit discipline](../../using-superpowers/references/commit-discipline.md).

**Reading it back:** `br show <id>` prints every field, `design`,
`acceptance_criteria`, and `notes` included — rendered as markdown on a
terminal, raw markdown when piped. Agents use `br show <id> --json` with `jq`.

Global Constraints (project-wide) are written later by writing-plans into the
epic's `notes`, not here.

## Beads: an opt-out

**An opt-out still gets an epic.** Every skill downstream of this one finds the active project with `br list --type epic --label sp-active`, and finishing-a-development-branch has no branch for an epic that does not exist — it would report a project that never started. That is why an opt-out creates one, for the price of two `br` calls, even though it writes no spec.

An opt-out writes no spec, but it still creates the epic that integration closes. Everything above about preconditions, field boundaries and the preserve idiom applies; what changes is that `design` holds the request and the choices you stated, and no feature or task beads are created at all.

```bash
# 1. Create the epic. The description is the one-paragraph summary.
br create "<Title>" --type epic --silent --description="<goal + approach in a paragraph>"
# → <epic-id>

# 2. Write the request and the bar it must meet. Use the preserve
#    idiom from above for both values.
br update <epic-id> --design="$design" --acceptance-criteria="$acceptance"

# 3. Make it the one active epic, and mark it started — there are no task beads
#    for an opt-out, so the epic's own status is the only signal work began.
br list --all --type epic --label sp-active --json | jq -r '.issues[].id' \
  | while read -r e; do br label remove "$e" sp-active; done
br label add <epic-id> sp-active
br update <epic-id> --status in_progress

# 4. Commit — a carrier the work replaces (below).
#    By path: nothing else already staged goes in with it.
br sync --flush-only && git add .beads/
set -- .beads/
git diff --cached --quiet -- .gitattributes || set -- "$@" .gitattributes
git commit -m "chore(spec): <title>" -- "$@"
```

**Fold the carrier into the work.** Make your first implementation commit an amend of the carrier: `git commit --amend -m "<real subject>"`, staging the work and `.beads/` — while `chore(spec): <title>` is still HEAD and unpublished (`git branch -r --contains HEAD` prints nothing). If it was published meanwhile, make a plain commit instead. Either way no `chore(spec)`-only commit is left to integrate.

**Write flag values with `--flag=value`, not `--flag value`** — same reason as the epic write above: a value that begins with `-` is otherwise parsed as another flag, and the whole `br update` aborts without writing either field.

**No children is the point.** With no feature or task beads under it, the epic has nothing open beneath it, so `close-epic` at integration succeeds immediately instead of refusing with `epic has N/M open children`.

If it turns out to be a project, this epic is the cheap half of the step up: expand its `design` into a real spec, add a feature bead per feature, run the builder check, and invoke writing-plans. Nothing created here is thrown away.
