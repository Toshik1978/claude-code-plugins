# Vault conventions

The shared rules every obsidian-vault skill follows. A vault's own files take precedence:

- **`.vault.json`**: the machine-checked schema. It sets the frontmatter fields and their order,
  the allowed `status` and `type` values, the indexes and what each covers, the inbox, the log, and
  how strict each check is. `vault-check` enforces it.
- **The vault's `CLAUDE.md`**: everything a script can't check. It covers the areas and folder
  layout, where `Wiki/` folders live, naming, languages, what each `type` means here, and the
  traps specific to this vault.

A vault is the folder holding `.vault.json`, found at or above the working folder. Where there is none, this is not a vault managed by obsidian-vault: say so and stop, and don't create one unless asked.

Read both before writing to a vault. Never assume a schema: take field names and enums from
`.vault.json` (or the defaults in `config.example.json` when it is absent).

## Notes and frontmatter

- Every note (a `*.md` file outside `exempt_files`, `external` and the inbox) starts with a YAML block. It
  holds exactly the fields `.vault.json` lists, **in that order**, no more and no fewer. No ad-hoc
  fields: metadata that doesn't fit goes in a body preamble, for example `**Participants**: …`.
- Use plain YAML: `key: value`, flow lists `[a, "b c"]`, or `- item` lines. Quote wikilinks in
  lists: `sources: ["[[Note]]"]`.
- `created` is set once and never edited. `updated` is refreshed whenever the body changes
  meaningfully. Both are `YYYY-MM-DD`, not in the future.
- `tags` and `aliases` must earn their place: don't pad them. `aliases` points other display names
  at one note.
- `sources` lists `[[wikilinks]]` to what informed the note. `[]` is fine.
- Preserve the frontmatter block on every edit.

Default `type`s, unless the vault's `CLAUDE.md` says otherwise:

| `type` | What it is |
| --- | --- |
| `reference` | Stable lookups: measurements, configs, procedures, findings. Usually most of the vault. |
| `source` | Raw or near-raw input: transcripts, clippings, meeting notes. Owned by the human; rarely edit the body. |
| `synthesis` | A living document compiling patterns across many sources. |
| `entity` | One person, company, product or technology. Lives in a `Wiki/` folder. |
| `concept` | One abstract theme, term or cross-cutting idea. Lives in a `Wiki/` folder. |
| `comparison` | An explicit A-vs-B page, only when the comparison is reused. Lives in a `Wiki/` folder. |
| `index` | A catalog of notes (`Index.md`). Maintained by the assistant. |

## Wikilinks

- Link by note name, `[[Note name]]`, or with display text, `[[Note name|shown text]]`. Links
  resolve by basename across the whole vault, so **basenames stay unique** (only `duplicate_ok`
  names, such as `Index`, may repeat).
- **In a table cell, escape the alias pipe**: `[[Note name\|shown text]]`. Unescaped, the `|`
  splits the cell.
- A heading link, `[[Note#Heading]]`, must name a heading that exists. Renaming a heading breaks
  its inbound links: search for `#Old heading` and fix them in the same change.
- When a note mentions another note that exists, link it. When renaming a note, search for its
  inbound links (and aliases) and update them.
- Attachments (images, PDFs, other files) sit beside the notes that use them, embedded as
  `![[file.png]]` or linked as `[[file.pdf]]`. They carry no frontmatter and no index entry of
  their own. A file nothing links to is an orphan.

## Indexes

Each index in `.vault.json` (`{path, covers}`) lists every note under its `covers` folder (`""`
means the whole vault) as a wikilink with a one-line summary. The assistant maintains indexes; the
human doesn't edit them. Read the relevant index first when looking for a note. Group a `Wiki`
section by type:

```markdown
## Wiki

### Entities
- [[Name]] — role or one-line description

### Concepts
- [[Concept]] — one-line description

## <Area>
- [[Note name]] — one-line summary
```

## Wiki layer

`Wiki/` folders hold durable cross-cutting pages (entities, concepts, comparisons) that outlive any
single project or period. The vault's `CLAUDE.md` says where they are.

- **Flat**: no subfolders. `type` categorises; the index groups.
- **Threshold**: create a Wiki page when the subject appears in **3+ sources**, or earlier when it
  clearly earns a page now. That means a recurring person, substantial standalone material already,
  or the user asks. The bar is "useful to look up on its own", not a mention count. Don't create
  pages to fill the Wiki.
- **Anatomy**: frontmatter, then a one-paragraph definition, then a required `## Sources` section
  listing the notes that mention it. After that, free form: `## Notes` by default, or the page's
  own topic headings once it has real structure. No empty placeholder sections.

## Inbox

The `inbox` folder (`.vault.json`) is a drop zone for unprocessed input. Its files need no
frontmatter, no index entry, and may be unlinked. Ingest moves material out of it. Links inside it
are still checked.

## External folders

Paths under `external` (`.vault.json`) belong to another tool that writes them itself.

- **Read-only**: never create, edit, move, rename or delete anything there, with the edit tools or
  from the shell. An outside change can break the owning tool. If something there is wrong, tell
  the user to change it in that tool.
- **Linkable**: link and cite these files like notes. When a link into one breaks, the file was
  renamed or removed there: fix the link in the vault's note.
- They need no index entry and follow no vault schema. When several share a name, link by full
  path: `[[folder/sub/name]]`.

## Log

`log.md` (`.vault.json` `log`) is append-only, one line per entry, oldest first:

```markdown
- 2026-03-14 ingest: interview transcript with a vendor; new entity page — [[Vendor X]], [[2026-03-14 Vendor X call]]
- 2026-03-15 lint: fixed 3 broken heading links, indexed 2 notes — [[Index]]
```

Each entry is a date, an action (`ingest`, `lint`, `query`, `edit`, `session`), a short summary,
and the notes it touched. Never rewrite or delete earlier entries. If one is wrong, a new entry
corrects it. The newest entries are shown at session start, so write them for the next session to
read.

## General

- Prefer extending an existing note over creating one when the subject overlaps. Ask before
  creating a new top-level folder.
- Match the language of the file being edited. Don't translate unless asked.
- Vaults often hold private material. Never send vault content to a web search, an external API or
  any third-party service unless the vault's `CLAUDE.md` allows it.
- Before committing, run `vault-check` (below). Its pre-commit hook will anyway.

```bash
python3 "${CLAUDE_PLUGIN_ROOT}/scripts/vault-check"          # human report, from the vault root
python3 "${CLAUDE_PLUGIN_ROOT}/scripts/vault-check" --json   # machine report
```
