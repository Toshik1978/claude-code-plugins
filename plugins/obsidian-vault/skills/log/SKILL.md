---
name: log
description: Use when recording what happened in an Obsidian vault that has a .vault.json — appending to its log.md after an ingest, lint or edit, handing off at the end of a session, or reviewing the vault's recent history.
license: MIT
---

# Log

**Step 0: confirm this is a vault.** Find `.vault.json` at or above the working folder. If there is none, this is not a vault managed by obsidian-vault: say so and stop. Don't create one unless asked.

`log.md` (the `log` path in `.vault.json`) is the vault's append-only memory of what was done. At
session start the plugin shows its newest entries, so the next session picks up where this one
left off.

## Entry format

One line per entry, appended at the end, oldest first:

```markdown
- YYYY-MM-DD <action>: <what was done and why it matters> — [[Note]], [[Other note]]
```

- `<action>` is one of `ingest`, `lint`, `query` (only when an answer was filed back), `edit`,
  `session`.
- Name every note created or substantially changed, as wikilinks.
- Write for a reader with no context: "added the vendor's pricing tiers to [[Vendor X]]", not
  "updated note".

Never edit or delete earlier entries. A correction is a new entry. `log.md` is exempt from
frontmatter and link checks, so old entries may point at notes renamed since.

## When to write

- **After ingest and lint**: those skills end by appending an entry.
- **After a substantial manual edit** the user asked for.
- **Hand-off**: at session end, or when asked, append one `session` entry. It covers what was done,
  what is open (questions asked but not answered, proposed Wiki pages not yet created, inbox items
  left) and the next step. Keep it to one line; link the notes.

## Reading history

For more than the entries shown at session start, read the end of `log.md` directly (`tail`), or
search it for a note name to see when and why it changed.
