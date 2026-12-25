---
name: lint
description: Use when checking or cleaning up an Obsidian vault that has a .vault.json — vault-check or its pre-commit hook failing, broken wikilinks or heading anchors, frontmatter errors, notes missing from the index, broken tables, orphan attachments — or for a periodic health pass over the vault's content.
license: MIT
---

# Lint

**Step 0: confirm this is a vault.** Find `.vault.json` at or above the working folder. If there is none, this is not a vault managed by obsidian-vault: say so and stop. Don't create one unless asked.

Two passes: the **mechanical** one `vault-check` reports, then a **semantic** one only a reader
can do. Report first; change what's safe; ask about the rest.

**First** read `${CLAUDE_PLUGIN_ROOT}/references/conventions.md`, the vault's `.vault.json`
and its `CLAUDE.md`.

## 1. Mechanical pass

From the vault root:

```bash
python3 "${CLAUDE_PLUGIN_ROOT}/scripts/vault-check" --json
```

It prints `{root, notes, errors, warnings, problems: [{check, severity, path, line, message}]}`
and exits 1 when there are errors, 2 when `.vault.json` is malformed (fix that first). Fix by
check:

| check | Fix |
| --- | --- |
| `frontmatter` | Add, remove or reorder fields to match `.vault.json`. Fix dates (`created` never moves; never set a future date). Map a bad `status` or `type` to an allowed one, and ask when it's unclear. Move ad-hoc fields into the body. |
| `duplicates` | Rename one note to a more specific name **after asking**, then update every inbound link. |
| `wikilinks` | Find the intended note (typo, rename, alias) and fix the link. If it never existed, ask: create the note, or unlink. |
| `attachments` | Find the moved or renamed file and fix the embed. Never delete the reference silently. |
| `anchors` | The heading was renamed or never existed: link the current heading, or the note itself. |
| `index` | Add the note to its index with a one-line summary, in the right section. |
| `tables` | Escape alias pipes (`[[Note\|alias]]`), add the separator row, or even up the cells. |
| `orphan-attachments` | Link the file from the note it belongs to. Ask before deleting it, or add it to `ignore` in `.vault.json`. |

**Never change a file in an `external` folder** (`.vault.json`): another tool owns it. When a link into
one breaks, fix the link in the vault's note. When a link is ambiguous between external files, write
the full path.

**Ask before deleting or renaming anything.** Re-run `vault-check` until it is clean, or until only
issues the user decided to keep remain.

## 2. Semantic pass

Read the indexes and the notes they point at, and look for what no script sees:

- **Orphan notes**: notes nothing links to except the index. Should a related note link them?
- **Contradictions** between notes: which is current? Ask, and record the resolution in both.
- **Stale facts**: a dated statement that is likely outdated, such as a role, a price, a status
  or a plan.
- **People who have left**, still described in the present tense. Rewrite in the past with a date,
  if known.
- **Wiki candidates**: subjects now mentioned in 3+ sources without a Wiki page. Propose them.
- **Thin pages**: empty or one-line notes and Wiki pages without real content. Expand them, merge
  them, or ask.
- **Missing `## Sources`** on Wiki pages, or sources lists that miss notes linking to them.

Report the findings grouped by kind, with `[[links]]`. Fix only what the user approves.
**Don't rewrite the body of a `type: source` note**: it's the human's record. Flag it instead.

## 3. Close

Append a log entry (`- <date> lint: <what was fixed> — [[…]]`). Summarise what was fixed, what is
waiting on the user, and anything deliberately left.
