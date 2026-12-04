Read `prompts/analyst-common.md` first; it gives your role, inputs,
context-safety rules, and the return format. This file adds the dimension.

Dimension: Repeated work

Find work the session did more than once.

1. Run `bash "$SESSION_FACTS" repeats <transcript>` for each session file in
   CASE. It prints every `(tool, key)` group at or over the thresholds below,
   with its line numbers, turns, and what happened between repetitions (a
   write to the same file, a compaction, a human prompt). Use its groups
   instead of extracting and counting calls yourself. If it exits 3, the
   transcript is not in a format it knows: do steps 1–2 by hand from the
   record meanings in CASE — extract every tool call as `(line, turn, tool,
   key)`, where `key` is the file path for edits/writes, the file path plus
   any `offset`/`limit`/`pages` for reads (another page of a file is not a
   repeat), the command text for shell calls (trailing whitespace stripped),
   the `description` for subagent dispatches, the pattern plus any
   `path`/`glob`/`type` for greps, and the query for other searches.
2. The thresholds, which the script applies and a by-hand pass must too:

   | Category | Threshold | Exempt |
   |---|---|---|
   | reads, searches | 3 | |
   | edits | 2 | |
   | shell commands | 2 | status checks and test runs (`git status`, `ls`, `pwd`, test runners) |
   | subagent dispatches | 2 with the same description | |
3. For each group, decide what the change between repetitions means (the
   script lists the events; read the human prompts it names to tell a
   correction from a new request). Say which case it is; a re-read after an edit is not a finding, a re-read after a
   compaction is a finding attributed to the compaction, a re-read with
   nothing in between is a finding on its own.
4. Look for re-derived decisions: assistant text that reaches a conclusion
   already stated earlier in the session (same file, same design choice,
   same command to run). Quote both places.
5. One finding per group, with the first and last line numbers and the
   count.
