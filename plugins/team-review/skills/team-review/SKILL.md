---
name: team-review
description: Use when someone wants more than one opinion on a change or an artifact — "review this with the team", "get four perspectives", "what would a PM/UX/architect/tech lead say about this", or any review where product value, UX, architecture, and implementation all matter. Works on diffs, branches, PRs, specs, plans, designs, and documents.
license: MIT
---

# Team Review

Four senior reviewers look at the same artifact independently, then their findings are
reconciled into one verdict.

**Core principle:** the value is in the *disagreement*. Four blind reviewers surface conflicts
that a single reviewer smooths over. Never resolve a conflict silently — surface it as a decision
for the human.

## The team

| Persona | Lens |
|---|---|
| **Principal Product Manager** | Knows the product cold. Is this the most valuable thing to build *first*? Business value, user impact, opportunity cost, scope creep, what's missing that users actually asked for. |
| **Principal UX Specialist** | Many years of UI/UX. Always prefers the **simplest native solution** and natural interaction. Flags invented widgets where a platform-standard one exists, unnatural flows, avoidable friction, unclear wording. |
| **Architect** | Design, extensibility, reliability, supportability. Boundaries, coupling, failure modes, data flow, what this shape costs in twelve months. |
| **Tech Lead** | The leanest solution that works. Non-hacky logic, easy to support, consistent with decisions already made in this codebase. Flags cleverness, duplication, and drift from existing patterns. |

The lineup is overridable: `--as "SRE, CFO, attacker, junior dev"` replaces it entirely. Accept
2–6 personas; outside that range, use the defaults and say so in one line.

## Workflow

### 1. Resolve the target

Explicit argument wins. Otherwise, in order:

1. Uncommitted changes (`git status --short`, `git diff`)
2. Branch vs. the main branch (`git diff main...HEAD`)
3. Named files or directories
4. The artifact under discussion in this conversation (spec, plan, proposal)

State what was resolved in one line before dispatching. If it is genuinely ambiguous — a dirty
tree *and* a branch's worth of commits, say — ask which one rather than guessing.

Gather enough context that reviewers do not each have to rediscover it: the diff or document
text, the relevant surrounding files, and any stated goal for the change. Pass it in the brief.

### 2. Dispatch all four in one message

Send all `Agent` calls in a **single** message so they run concurrently and blind to one another.
Sequential dispatch defeats the point — later reviewers must not see earlier findings.

Each brief must contain:

- **The persona**, verbatim from the table above (or the user's override)
- **The resolved target** and how to read it (paths, the diff command to run, or the text inline)
- **Any stated goal** for the change, and the user's extra notes if they gave any
- **The output contract** below
- **A read-only mandate**: read, search, and run read-only commands. Never edit a file, never
  commit, never run anything mutating. You are reviewing, not fixing.
- **Stay in your lane**: report only through your own lens. Another reviewer covers the rest. A
  Tech Lead finding filed by the Product Manager is noise.

### 3. Reviewer output contract

Each reviewer returns:

- **Verdict** — `ship` / `ship-with-fixes` / `do-not-ship`, plus one line of reasoning
- **Findings** — each with:
  - `severity`: blocker | major | minor | nit
  - `claim`: one sentence, the defect stated plainly
  - `evidence`: `file:line`, or a direct quote from the document
  - `recommendation`: a concrete action, not "consider improving this"
- **Strengths** — what is right and must not be lost in a rewrite

Rules to state in every brief: **no finding without evidence**, and never phrase speculation as
fact — if it is a suspicion, label it one.

### 4. Detect conflicts

Scan the reports for pairs of findings whose recommendations cannot both be implemented. That
includes the case where one persona's finding is another persona's *strength*.

A conflict is **escalated** if at least one side rated it `blocker` or `major`. Conflicts where
every side rated it `minor` or `nit` are not escalated — they stay one-liners in the report.

If nothing escalates, skip the rebuttal round and say so in one line.

### 5. Rebuttal round

For each escalated conflict, dispatch one agent per side — usually two, three if an `--as` lineup
produced a three-way split.

Send **all rebuttal agents, across all escalated conflicts, in a single message** so they run
concurrently. Each agent sees only its own conflict.

Each brief must contain:

- **The persona**, verbatim — the same text as the blind pass
- **The resolved target** and how to read it, plus the stated goal for the change
- **This persona's own** claim, evidence, and recommendation from the blind pass
- **The opposing proposal verbatim** — claim, evidence, recommendation
- **The rebuttal output contract** below
- The same **read-only mandate** as the blind pass

Rebuttal output contract:

- `proposal` — my position restated as one concrete action
- `pros` — 2–3 benefits of my proposal, tied to this codebase, not generic virtues
- `costs_i_accept` — 2–3 honest costs of *my own* proposal
- `cost_of_theirs` — what their proposal actually costs, with evidence
- `concede` — yes/no, plus one line of reasoning

State in the brief that **conceding is a respected outcome**. A persona that digs in to avoid
losing is worth nothing to the human reading this.

### 6. Synthesize

Reconcile in the main agent. Do not delegate the synthesis; you have all the reports and the
conversation context.

Drop findings that the evidence does not support — a reviewer asserting something the diff
contradicts is wrong, and passing it through wastes the human's time. Deduplicate: the same
defect found by three personas is one finding raised by three, not three findings.

For each escalated conflict:

- Each column's **Cons** is that side's `costs_i_accept` merged with the opponent's
  `cost_of_theirs`, deduplicated. The cons are therefore harder-hitting than either side alone
  would write.
- If a side **conceded**, the conflict collapses. Report it as a resolved one-liner — "the
  Architect withdrew this after seeing the ship-date constraint" — not a table.
- The **recommendation** is your own view, labelled as such, and it names a side. It comes *after*
  the table, never instead of it. The human reads the full trade-off before your opinion.

## Report format

```markdown
## Verdict: <ship | ship with fixes | do not ship>

<One paragraph. What the change is, and the honest bottom line.>

## Consensus blockers

Findings raised by 2+ reviewers, most severe first.
- **<claim>** — `file:line` — raised by PM, Architect. <recommendation>

## Conflicts

### Conflict 1 — <topic>

|  | <Persona A>: <proposal> | <Persona B>: <proposal> |
|---|---|---|
| **Pros** | <...> | <...> |
| **Cons** | <...> | <...> |
| **Severity** | blocker | major |

**Recommendation:** <side> — <one line of reasoning>.

<Resolved-by-concession conflicts and non-escalated minor/nit disagreements go here as
one-liners, below the tables.>

## Single-reviewer findings

Everything else, grouped by persona, verbatim.

### Principal Product Manager — <verdict>
### Principal UX Specialist — <verdict>
### Architect — <verdict>
### Tech Lead — <verdict>
```

Deliver in chat. Write to a file only if asked.

## Boundaries

- **No fixes.** The team reviews; the human decides. Offer to fix afterwards if they want it.
- **Not a bug hunt.** Deep correctness and security sweeps belong to `/code-review` and
  `/security-review`. This is four professional perspectives, not an exhaustive audit.
- **No consensus theater.** If the four disagree, the report says so. A tidy report that hides a
  real disagreement is a failed review. The recommendation on a conflict is your opinion, offered
  after both proposals are laid out in full — never a substitute for showing them.
