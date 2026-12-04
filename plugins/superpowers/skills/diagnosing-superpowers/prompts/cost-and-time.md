Read `prompts/analyst-common.md` first; it gives your role, inputs,
context-safety rules, and the return format. This file adds the dimension.

Dimension: Cost and time

Account for where tokens and wall-clock went.

Run `bash "$SESSION_FACTS" cost <transcript>` on the main session file in
CASE first. It computes steps 1–5 from a Claude Code transcript: token totals
counted once per `message.id` (the transcript repeats a message's usage on
every content-block record, so summing records double-counts), the top turns
by tokens and by duration, gaps over ten minutes, the ten largest tool
results, compactions with their counters, and each subagent's tokens,
duration, and dispatching line. Cite its line numbers as evidence and do not
recompute its numbers. If it exits 3, do steps 1–5 by hand as written below.
Step 6 is yours either way.

1. Tokens. Use only the usage records and counter meanings established in the
   case file. State whether each counter is incremental or cumulative before
   calculating totals; difference cumulative observations without turning a
   missing observation into zero. Report the five turns with the largest
   supported totals and the supported totals per associated session.
2. Wall-clock. Use the evidenced timestamp fields, event boundaries, and units
   recorded in the case file. Report the five longest supported turns and any
   gap longer than ten minutes between consecutive events (idle, waiting on an
   associated session, or waiting on your human partner; say which only when
   the records show it).
3. Largest tool results: use the case file's evidenced tool-result records to
   report the ten largest results with their tool and turn. Measure records
   before extracting bounded content.
4. Compactions: count and locate records whose meaning as compaction events was
   established during discovery. Report available before/after counters and
   what the session was doing when each fired; mark unsupported fields absent.
5. Associated sessions: count them and report supported usage, duration, and
   dispatching turn for each.
6. Report the turns, subagents, tools, or repeats that dominate the
   totals, with numbers. Do not speculate about why a
   turn was expensive beyond what the transcript shows.
