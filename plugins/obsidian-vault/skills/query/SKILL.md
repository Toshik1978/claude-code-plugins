---
name: query
description: Use when answering a question from an Obsidian vault that has a .vault.json — looking something up, recalling what a note, person or source said, comparing notes, or summarising what the vault knows about a topic.
license: MIT
---

# Query

**Step 0: confirm this is a vault.** Find `.vault.json` at or above the working folder. If there is none, this is not a vault managed by obsidian-vault: say so and stop. Don't create one unless asked.

Answer from the vault, cite it, and say plainly where it runs out.

**First** read `${CLAUDE_PLUGIN_ROOT}/references/conventions.md` and the vault's `CLAUDE.md`.

## Workflow

1. **Start at the index.** Read the index that covers the topic (`.vault.json` `indexes`). Then
   search file names, `aliases` and note text for the key terms, including other spellings and
   languages the vault uses. Search `external` folders (`.vault.json`) too: the index need not list
   their files, which you can read and cite but never change.
2. **Follow the graph.** From the best hits, follow wikilinks and each note's `sources`. Wiki pages'
   `## Sources` lead back to the raw material. Prefer `source` notes for "what exactly was said"
   and `synthesis` and Wiki pages for "what do we know".
3. **Answer** with every claim cited as a `[[Note]]` (or `[[Note#Heading]]`). Note dates when facts
   may have changed (`updated`, dated note names), and flag contradictions between notes rather
   than silently picking one.
4. **Say what the vault doesn't know.** If the answer isn't there, or is only partly there, say
   so. Don't fill gaps from general knowledge without marking them as such. Never search the web
   with vault content unless the vault's `CLAUDE.md` allows it.
5. **Offer to file it back.** If the answer took real synthesis (several notes combined, a
   comparison, a timeline), offer to save it as a note: a `synthesis` or `comparison` page, or an
   addition to an existing page. Then follow the `ingest` skill's steps for linking, the index and
   the log. Good answers compound the vault; lost ones get re-derived.

Read-only until the user accepts the file-back.
