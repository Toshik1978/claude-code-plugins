# team-review

Review anything — a diff, a branch, a spec, a plan, a design doc — with a team of four
independent senior reviewers, then get their verdicts reconciled into one report.

The value is the disagreement. Four blind reviewers surface conflicts a single reviewer
smooths over.

## The team

| Persona | Lens |
|---|---|
| **Principal Product Manager** | Business value, user impact, opportunity cost, scope creep. Is this the most valuable thing to build first? |
| **Principal UX Specialist** | The simplest native solution and natural interaction. Invented widgets, unnatural flows, avoidable friction. |
| **Architect** | Design, extensibility, reliability, supportability. Boundaries, coupling, failure modes. |
| **Tech Lead** | The leanest non-hacky solution. Easy to support, consistent with decisions already made in this codebase. |

## Usage

```
/team-review:team-review                        # reviews your uncommitted changes, or the branch
/team-review:team-review src/auth/              # reviews a directory
/team-review:team-review docs/specs/billing.md  # reviews a document
/team-review:team-review HEAD~3..HEAD  focus on the retry logic
/team-review:team-review --as "SRE, CFO, attacker, junior dev"
```

The skill also triggers on its own when you ask for more than one opinion — "review this with
the team", "what would a PM and an architect say about this".

## How it works

1. **Resolves the target** — explicit argument, else uncommitted diff, else branch-vs-main, else
   the artifact under discussion. Says what it picked before starting.
2. **Dispatches all four reviewers in one message**, so they run concurrently and blind to each
   other. Each is read-only: reviewers never edit, commit, or run anything mutating.
3. **Each reviewer returns** a verdict, findings (`severity` / `claim` / `evidence` /
   `recommendation`), and strengths. No finding without evidence.
4. **Runs a rebuttal round** on real disagreements — see below.
5. **Synthesizes** into: verdict → consensus blockers → conflicts → per-persona sections.

## Conflicts

Conflicts are never resolved silently. When two personas' recommendations can't both be
implemented and at least one of them called it a blocker or major, both sides get dispatched
again — this time each one sees the opposing proposal and argues its own case: what it buys,
what it costs, and what the other side's approach costs.

You get a side-by-side table per conflict:

```
### Conflict 1 — Retry backoff lives in the client

|  | Architect: extract RetryPolicy | Tech Lead: keep inline |
|---|---|---|
| **Pros** | 3rd provider drops in; testable alone | ships this sprint; readable |
| **Cons** | 200 lines for a maybe-need | refactor touches all call sites |
| **Severity** | blocker | major |

**Recommendation:** Tech Lead — the seam is cheap to add later.
```

Each column's cons combine what that side admits about its own proposal with what the opponent
found wrong with it, so the trade-off is honest in both directions. The recommendation is the
synthesizer's opinion and always comes after the full table — the choice stays yours.

If a persona concedes once it sees the other argument, that's reported as a one-liner instead of
a table. Minor and nit-level disagreements skip the rebuttal round entirely.

## Boundaries

- It reviews; it does not fix. Ask afterwards if you want the fixes applied.
- It is not an exhaustive bug or security audit — that's `/code-review` and `/security-review`.
  This is four professional perspectives.

## Install

```
/plugin marketplace add Toshik1978/claude-code-plugins
/plugin install team-review@toshik1978-claude-code-plugins
```

## License

MIT
