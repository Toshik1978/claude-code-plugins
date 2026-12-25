---
name: ingest
description: Use when adding raw material to an Obsidian vault that has a .vault.json — a pasted transcript, article, message, meeting recap or link, or a file waiting in the vault's inbox — so it becomes a filed, linked, indexed note instead of a loose leaf.
license: MIT
---

# Ingest

**Step 0: confirm this is a vault.** Find `.vault.json` at or above the working folder. If there is none, this is not a vault managed by obsidian-vault: say so and stop. Don't create one unless asked.

Turn raw input into a note that is filed, linked and indexed, and enrich the pages around it. The
vault should compound: each ingest strengthens existing pages, not just adds a leaf.

**First** read `${CLAUDE_PLUGIN_ROOT}/references/conventions.md`, the vault's `.vault.json`
and its `CLAUDE.md` (areas, naming, languages, vault-specific traps). Never hard-code a schema.

## Workflow

1. **Propose a location.** Suggest the folder (and file name, following the vault's naming rules)
   from the vault's `CLAUDE.md`. **Confirm before creating.** Ask before creating a new top-level
   folder. If the subject overlaps an existing note, propose extending it instead.
2. **Create the note** with the full frontmatter, the fields from `.vault.json` in order. Use
   `type: source` for transcripts and clippings and `type: reference` for facts and lookups,
   unless the vault defines better types. Put meeting metadata (participants, recording, origin) in
   a body preamble, not in new fields. Keep a `source` body close to the original.
3. **Extract entities and concepts.** Search the vault (file names, `aliases`, Wiki folders and the
   index) for each. List what already exists and what doesn't.
4. **Link.** Wikilink every mention of an existing note. For a new entity or concept, count the
   sources that mention it, this one included:
   - **3+ sources**, or it clearly earns a page now: propose a `type: entity` / `concept` page in
     the relevant `Wiki/` folder (definition paragraph and `## Sources`).
   - Otherwise just mention it in prose; the page can wait.
5. **Update existing Wiki pages.** Add this note to each linked page's `## Sources`, and append new
   facts under `## Notes` (or the page's own headings). Bump their `updated`.
6. **Update the index** that covers the new note: a wikilink and a one-line summary, in the right
   section.
7. **Empty the inbox.** If the input came from the inbox, move or delete the raw file once it's
   filed (ask before deleting anything the user may want to keep).
8. **Log it.** Append one entry to the log (see the `log` skill): `- <date> ingest: <summary> —
   [[Note]], …`.
9. **Check.** Run `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/vault-check"` from the vault root and fix
   what this ingest caused.
10. **Offer synthesis.** Ask whether an existing `synthesis` note should take this in, or whether a
    pattern across sources now deserves one.

## Two traps when recording facts

- **Third-party design language is not our change.** When a partner, vendor or other team says "we
  no longer need X" or describes "the earlier design", it is usually *their* internal evolution.
  Check the vault's own notes before recording it as a change on our side. If unsure, record it
  verbatim as their context.
- **A shared first name is not a shared identity.** When a bare name could match more than one
  person in the vault, **ask, don't link.** Record departures and role changes with a date, and
  don't describe people who have left in the present tense.

## Don'ts

- Don't file anything in an `external` folder (`.vault.json`) or edit what's there: another tool owns it.
- Don't create Wiki pages just to fill the Wiki, or pad `tags` and `aliases`.
- Don't invent frontmatter fields; don't leave the frontmatter out of order.
- Don't send the content to any external service (search, APIs) unless the vault's `CLAUDE.md`
  allows it.
