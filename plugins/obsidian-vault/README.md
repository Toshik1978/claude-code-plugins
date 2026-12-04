# obsidian-vault

Keeps an LLM-maintained [Obsidian](https://obsidian.md) vault consistent. Claude gets skills to
**ingest** raw material, **query** the vault, **lint** it and **log** what it did. The plugin's
`vault-check` script checks the vault's mechanical rules the same way inside Claude Code, on every
commit (pre-commit) and in CI.

The plugin ships no schema. Each vault describes its own in `.vault.json` (machine-checked) and
its `CLAUDE.md` (areas, naming, languages, traps), so one plugin serves any number of vaults.

## What `vault-check` checks

It walks the whole vault. Dot-files and dot-folders such as `.obsidian/` and `.git/` are skipped.
Notes are the `*.md` files outside `exempt_files`.

| Check | Rule |
| --- | --- |
| `frontmatter` | A note starts with a `---` YAML block, whose keys are exactly `fields`, in order. `created`/`updated` are real `YYYY-MM-DD` dates, `updated ≥ created`, and neither is in the future. `status` ∈ `statuses`, `type` ∈ `types`. Supported YAML: scalars, flow lists `[a, "b", "[[Link]]"]` and `- item` lists. |
| `duplicates` | No two notes share a basename (links resolve by basename), except names in `duplicate_ok`. |
| `wikilinks` | `[[Note]]`, `[[Note\|alias]]`, `[[Folder/Note]]`, `![[…]]` resolve to a note, an `aliases` entry or a file. Links in fenced or inline code don't count. |
| `attachments` | The same, for a target with a file extension (`![[diagram.png]]`). |
| `anchors` | `[[Note#Heading]]`, `[[#Heading]]` and nested `#A#B` name existing headings, matched as Obsidian does (case and `: # ^ [ ] \|` don't matter). `[[Note#^id]]` names an existing block. |
| `index` | Every note under an index's `covers` folder is linked from that index. |
| `tables` | No unescaped `\|` inside a wikilink in a table row, a valid separator row, and every row has the header's cell count. Escaped pipes and pipes in inline code are not separators. |
| `orphan-attachments` | Every non-Markdown file is linked or embedded by some note, with a wikilink or a Markdown link. A warning by default. |

The inbox is exempt from `frontmatter`, `index` and `orphan-attachments`. `exempt_files` are not
notes: they are not checked, but their links still count as references.

```
vault-check [--json] [--quiet] [--defaults] [PATH]
```

`PATH` defaults to `$VAULT_ROOT`, then the current directory. The vault is the nearest folder
at or above it that holds `.vault.json`. Without one, `vault-check` refuses with "not a vault" and
exit 2, unless `--defaults` asks it to check `PATH` with the default conventions. Exit codes: 0 means no errors
(warnings may be printed), 1 means errors, 2 means bad usage or a malformed `.vault.json`.
`--json` gives `{root, notes, errors, warnings, problems: [{check, severity, path, line,
message}]}`, and `--quiet` prints nothing unless there is an error. It needs only `python3` (3.9+,
standard library).

## Configuration: `.vault.json`

At the vault root; its presence is what makes a folder a vault. Keys left out take the defaults
below. When it is malformed, or has an
unknown key, check or severity, `vault-check` exits 2 with a message rather than guessing. See
[`config.example.json`](./config.example.json):

| Key | Default | Meaning |
| --- | --- | --- |
| `fields` | `created, updated, tags, aliases, status, type, sources` | The frontmatter keys, in order. |
| `statuses` | `draft, active, archived` | Allowed `status` values (checked when `status` is a field). |
| `types` | `reference, source, synthesis, index, entity, concept, comparison` | Allowed `type` values. |
| `exempt_files` | `README.md, CLAUDE.md, log.md` | Vault-relative paths that are not notes. |
| `duplicate_ok` | `Index` | Basenames that may repeat. |
| `indexes` | `[{"path": "Index.md", "covers": ""}]` | Each index and the folder it must cover (`""` = the whole vault). |
| `inbox` | `Inbox` | Drop folder for unprocessed input (`""` for none). |
| `log` | `log.md` | The append-only log the skills write and the session-start hook reads. |
| `ignore` | `[]` | Globs of vault-relative paths to skip entirely (a folder name skips everything under it). |
| `checks` | all `error`, `orphan-attachments`: `warn` | Per check: `error`, `warn` or `off`. |

## Skills

Each skill first looks for `.vault.json` at or above the working folder, and stops if there is none.

| Skill | Use it to |
| --- | --- |
| `obsidian-vault:ingest` | File raw input (paste, link, inbox file): place it, link it, apply the Wiki threshold, update Wiki pages and the index, log it. |
| `obsidian-vault:query` | Answer from the vault with `[[citations]]`, say what it doesn't know, and offer to file the answer back. |
| `obsidian-vault:lint` | Fix `vault-check` findings, then a semantic pass: orphan notes, contradictions, stale facts, Wiki candidates, thin pages. |
| `obsidian-vault:log` | Append to `log.md`, write the session hand-off. |

They share [`references/conventions.md`](./references/conventions.md), which covers frontmatter,
wikilinks, indexes, the Wiki layer, the inbox and the log format.

## Hooks

- **SessionStart**: when the session's folder is in a vault, Claude is told where the vault root,
  indexes and inbox are, and sees the newest `log.md` entries (10; set `VAULT_LOG_ENTRIES` to
  change).
- **PostToolUse** on `Write`/`Edit`: after a note inside a vault changes, the checks run, and
  errors in *that* note (frontmatter, links, anchors, tables) go back to Claude. Index coverage and
  orphans wait for the workflow to finish.

Like `vault-check` and the skills, both treat the nearest `.vault.json` at or above a folder as
its vault. Both are silent outside a vault and step aside when `python3` is missing.

## Pre-commit and CI

This repository publishes `vault-check` as a [pre-commit](https://pre-commit.com) hook. In a
vault's `.pre-commit-config.yaml`:

```yaml
repos:
  - repo: https://github.com/Toshik1978/claude-code-plugins
    rev: obsidian-vault-v0.2.0
    hooks:
      - id: vault-check
```

**Bump `rev` by hand** to a newer `obsidian-vault-v<version>` tag. `pre-commit autoupdate` picks
the newest tag of *any* plugin in this monorepo (for example `superpowers-v…`). The tags are
created by this repository's CI when a new version lands on `main`.

In the vault's CI, run the same hooks so there is one definition of the checks:

```yaml
- uses: actions/checkout@v7
- run: pipx run pre-commit run --all-files
```

## Install

```
/plugin marketplace add Toshik1978/claude-code-plugins
/plugin install obsidian-vault@toshik1978-claude-code-plugins
```

