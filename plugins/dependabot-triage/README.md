# dependabot-triage

Triage open Dependabot PRs and every open security alert across all your GitHub repos in one
pass: batch-merge the genuinely safe PRs, attempt honest fixes on the mechanically-fixable ones,
refuse — with an actionable report — to merge anything that isn't trustworthy, and classify every
Dependabot, code-scanning (CodeQL) and secret-scanning alert, including the vulnerabilities that
never got a PR.

**Core principle:** a green check obtained by *weakening the check* is a red check. The goal is
not "empty the queue" — it's "merge what's safe, and clearly report what isn't." A PR left
unmerged with a good explanation is a **successful** outcome, not a failure.

## What's inside

```
scripts/scan.sh                          # read-only classifier: PRs + alerts, verdicts, coverage
skills/dependabot-triage/SKILL.md        # the workflow: scan, judge, present, approve, merge, dismiss, fix, report
config.example.json                      # copy to ~/.config/dependabot-triage/config.json
```

## Prerequisites

- `gh` (the GitHub CLI, authenticated) and `jq`, both on `PATH`. If either is missing, `scan.sh`
  prints a message to stderr and exits `0` — it never fails loudly or half-runs.

## Usage

```
/dependabot-triage:dependabot-triage
```

or ask Claude directly to "triage my Dependabot PRs" / "catch up on dependency PRs" / "review my
security alerts" — the skill
auto-activates. It runs the classifier read-only first, shows you one table across every repo,
and only merges after you approve the batch.

You can also run the classifier by hand:

```bash
${CLAUDE_PLUGIN_ROOT}/scripts/scan.sh | jq .
```

`scan.sh` is read-only by construction — it never merges, comments, pushes, dismisses, or mutates
anything. All mutation (merging, fixing, pushing, dismissing) happens in the skill, behind your
explicit approval.

## PR verdicts

| Verdict | Meaning | What happens |
|---|---|---|
| `SAFE` | patch/minor bump, no conflict, checks green (or none configured) | Merged in the batch, on your approval |
| `MAJOR` | a major bump, or a `0.x` minor (pre-1.0 minors may break, per semver) | **Never auto-merged.** Surfaced for an explicit human decision, even with green CI |
| `FIXABLE` | no conflict, but a check failed | Offered for the opt-in fix pass |
| `CONFLICT` | merge conflict with the base branch | Reported; comment `@dependabot rebase` and re-scan later |
| `PENDING` | checks still running (or mergeability not yet computed) | Reported; re-scan later |
| `NO_CHECKS` | no CI configured, and this repo's config sets `require_checks: true` | Reported; merge manually if you wish |
| `UNKNOWN` | no recognisable Dependabot update metadata found | Reported; never auto-merged |
| `POLICY_HOLD` | would otherwise be `SAFE`, but config narrows this repo below it | Reported |

Grouped Dependabot PRs (one PR bumping several dependencies) are judged by their **worst**
member — one major anywhere in the group makes the whole PR `MAJOR`.

## Security alerts

Not every vulnerability gets a Dependabot PR: no fixed version may exist yet, Dependabot's update
job may have failed, an `ignore` rule or the PR limit may block it, or it may be a malware advisory
whose only fix is removal. CodeQL and secret scanning raise alerts Dependabot never sees. So the
scan also reads every open alert, and `scan.sh` emits one object:

```json
{
  "prs": [ { "...": "as before", "dependencies": ["lodash"], "alerts": [7] } ],
  "dependabot_alerts": [ { "repo": "...", "number": 7, "package": "...", "scope": "runtime",
                           "severity": "high", "patched_version": "1.2.3", "verdict": "NO_PR",
                           "reason": "fixed in 1.2.3, no open Dependabot PR", "covered_by": null } ],
  "code_scanning_alerts": [ { "repo": "...", "number": 3, "rule": "go/request-forgery",
                              "severity": "critical", "path": "...", "line": 42, "commit_sha": "..." } ],
  "secret_scanning_alerts": [ { "repo": "...", "number": 1, "secret_type": "...", "validity": "active",
                                "verdict": "NEEDS_YOU" } ],
  "coverage": [ { "repo": "...", "dependabot_alerts": "on", "code_scanning": "off",
                  "secret_scanning": "no_analysis" } ],
  "withdrawn_alerts": [ { "repo": "...", "number": 6, "url": "https://github.com/.../security/dependabot/6" } ]
}
```

| Verdict | Source | Meaning |
|---|---|---|
| `MALWARE` | Dependabot | malware advisory — remove the package; always listed first |
| `COVERED` | Dependabot | an open Dependabot PR in the same repo updates the package; shown on that PR's row |
| `NO_FIX` | Dependabot | no patched version has been published |
| `NO_PR` | Dependabot | a fix exists but no PR carries it; the skill finds out why (failed Dependabot run, `ignore` rule, missing ecosystem, PR limit) |
| `LIKELY_REAL` / `LIKELY_FALSE_ALARM` / `NEEDS_YOU` | code scanning | judged by the session after reading the flagged code; unsure means `NEEDS_YOU` |
| `NEEDS_YOU` | secret scanning | always: only you can rotate a credential |

`COVERED` is matched from Dependabot's own `updated-dependencies` commit metadata, the same trusted
source the PR classifier reads — a package named only in a PR's title or body never covers an alert.

**Coverage, not silence.** A source that is turned off (`off`) or has never been analysed
(`no_analysis`) is reported per repo, never as "0 alerts". Private repos on a personal account have
no code or secret scanning, so expect `off` there. Any other API failure is a stderr `WARNING`, that
source's coverage is `null`, and the repo's other sources still report.

**Withdrawn alerts don't vanish silently.** GitHub withdraws a Dependabot alert when its advisory
is revised or withdrawn: the alert drops out of every listing, and a dismissal recorded on it goes
with it. If the advisory was revised, a new alert opens on the next push to the default branch and
the old decision has to be made again. Alert numbers are sequential per repo, so the scan lists
Dependabot alerts in every state and probes each missing number, plus the numbers after the highest
one until the first 404; every alert answering `410` lands in `withdrawn_alerts`.

**Secrets never leave the script.** GitHub's API returns the matched secret value; secret records
are built from a whitelist of fields, so it is never printed.

**Classification first.** The skill presents one cross-repo table, most urgent first, and stops
there for alerts: fixing a finding, bumping a dependency for a `NO_PR` alert or rotating a secret is
something you ask for afterwards. The one alert action it offers is dismissing CodeQL alerts it
judged `LIKELY_FALSE_ALARM` — listed with a reason (`false positive` or `used in tests`) and a
comment, dismissed in one batch after your approval. Dependabot and secret-scanning alerts are never
dismissed.

## Why it refuses green majors

`MAJOR` is decided from Dependabot's own commit metadata **before** CI status is even looked at.
Green CI proves your tests pass; it does not prove a breaking change didn't break something your
tests never covered.

The motivating case is a real one (the `pr31-major` test fixture): a `typescript 6.0.3 →
7.0.2` major bump. GitHub reports it `MERGEABLE`, but its `lint` and `test` checks are both red.
A tool that classified on mergeability or on a shallow read of the PR would come dangerously
close to treating this as fine. This plugin holds it as `MAJOR` regardless of what CI says,
because a major version bump is exactly the kind of change where "all my tests still pass" is
not the same claim as "nothing broke."

The classifier also deliberately reads Dependabot's own `updated-dependencies:` block embedded in
each commit message — a structured, Dependabot-authored record of every dependency and its
semver update-type — and never parses the PR body or title. The PR body embeds upstream-supplied
release notes and prose, which is content the *dependency's maintainers* control, not Dependabot.
Trusting it would let an upstream project's release notes (accidentally or otherwise) understate
a breaking change and talk the classifier into a `SAFE` verdict it shouldn't give.

## Fixing a FIXABLE PR

The fix pass runs in an ephemeral clone (never your real checkout) and is bounded tightly:

- **Allowed:** regenerate a lockfile, re-run codegen, update a checksum, or adapt project *source*
  to an API the dependency's changelog documents (a renamed function, a moved import, a newly
  required argument) — and only when the existing tests then pass **unmodified**.
- **Not a fix — marked `BLOCKED` and reported instead:** editing/skipping/deleting a test or
  changing its expected value; loosening lint/type/CI config or adding an ignore directive;
  pinning the dependency back or narrowing its range; merging with any check failing, pending, or
  missing; `--admin` or any other branch-protection bypass.

If the honest fix isn't available, `BLOCKED` is the right answer — see
[`skills/dependabot-triage/SKILL.md`](./skills/dependabot-triage/SKILL.md) for the full workflow,
including the exact commands used for the ephemeral clone and re-verification.

## Configuration

Optional, at `~/.config/dependabot-triage/config.json` (override the path with
`DEPENDABOT_TRIAGE_CONFIG`). Absent config scans every repo you own and auto-merges patch + minor
bumps. A ready-to-copy starting point lives at
[`config.example.json`](./config.example.json):

```bash
mkdir -p ~/.config/dependabot-triage
cp config.example.json ~/.config/dependabot-triage/config.json
```

```json
{
  "exclude": ["acme/archived-project"],
  "defaults": {
    "automerge": ["patch", "minor"],
    "require_checks": false,
    "merge_method": "squash"
  },
  "overrides": {
    "acme/webapp": {
      "automerge": ["patch"],
      "require_checks": true,
      "merge_method": "rebase"
    }
  }
}
```

- **`exclude`** — repos to skip entirely; they never appear in the scan.
- **`defaults.automerge`** / **`overrides.<repo>.automerge`** — which update types this repo
  auto-merges when green. `"major"` is stripped unconditionally, even if you write it — see
  below.
- **`defaults.require_checks`** / **`overrides.<repo>.require_checks`** — when `true`, a repo
  with no CI configured is held as `NO_CHECKS` instead of merging on "no checks configured, no
  conflict." Defaults to `false`: a repo with no CI merges patch/minor like any other repo, since
  requiring checks everywhere by default would turn every CI-less repo into permanent manual
  review — noise, not safety.
- **`defaults.merge_method`** / **`overrides.<repo>.merge_method`** — `merge` / `squash` /
  `rebase`. Defaults to `squash`.

**Config can only ever narrow what auto-merges.** There is no key, default, or override that
unlocks auto-merging a major bump — `automerge` has `"major"` stripped out unconditionally before
it's ever consulted. If that key existed, the plugin's one hard safety guarantee would be a
preference, and a tired human at 3am would flip it. A typo in this file can make the plugin more
cautious than intended; it can never make it merge something it otherwise wouldn't.

## Install

```
/plugin marketplace add Toshik1978/claude-code-plugins
/plugin install dependabot-triage@toshik1978-claude-code-plugins
```

## License

[MIT](../../LICENSE)
