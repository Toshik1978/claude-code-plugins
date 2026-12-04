---
name: dependabot-triage
description: Use when reviewing, merging, or catching up on open Dependabot pull requests, or reviewing GitHub security alerts (Dependabot alerts, malware advisories, code scanning / CodeQL findings, secret scanning) — across one repo or many — including when dependency-update PRs have piled up, their CI checks are failing, or a vulnerability has no PR.
license: MIT
---

# Dependabot Triage

Triage open Dependabot PRs and every open security alert across all your GitHub repos: batch-merge
the genuinely safe PRs, attempt honest fixes on the mechanically-fixable ones, refuse — with an
actionable report — to merge anything that isn't trustworthy, and classify every alert so the user
sees the full security picture before deciding what to fix.

**Classification first.** For alerts, this skill ends at the report (and the optional dismissal of
CodeQL false alarms). It does not fix alerts, bump dependencies for them, or touch secrets. The
user asks for fixes afterwards, once they have seen the whole table.

**Core principle:** a green check obtained by *weakening the check* is a red check. The goal is not
"empty the queue" — it is "merge what is safe, and clearly report what isn't." Leaving a PR
unmerged with a good explanation is a **successful** outcome, not a failure.

## Prerequisites

- `gh` (authenticated) and `jq` on `PATH`. If either is missing, `scan.sh` prints a message and
  exits without doing harm.
- Optional config at `~/.config/dependabot-triage/config.json` (see the plugin README). Absent
  config scans every repo you own and auto-merges patch + minor. Config can only ever *narrow*
  this.

## The workflow

The unit of action is the **batch across all repos**, not one repo at a time.

1. **Scan.** Run the classifier — it is read-only, discovers every open Dependabot PR and every
   open Dependabot, code-scanning and secret-scanning alert across your repos:

   ```bash
   ${CLAUDE_PLUGIN_ROOT}/scripts/scan.sh | jq .
   ```

   It emits one object: `prs` (classified PRs, each with the `dependencies` it updates and the
   Dependabot `alerts` it covers), `dependabot_alerts` (classified), `code_scanning_alerts` and
   `secret_scanning_alerts` (records for you to judge), and `coverage` (per repo, each source
   `on`, `off`, `no_analysis`, or `null` when reading it failed), and `withdrawn_alerts` (Dependabot
   alerts GitHub withdrew, see step 4). It never prints secret values.

   Watch its stderr for `WARNING`/`ERROR` lines (a repo that failed to list, a source that failed
   to read, a truncated result) and tell the user — a silently skipped repo is not a triaged repo.

2. **Explain every `NO_PR` alert.** A fix exists but Dependabot opened no PR; find out why and put
   it in the row. Check, in this order:
   - the repo's latest Dependabot run: `gh run list -R <repo> --workflow "Dependabot Updates" -L 3`,
     then `gh run view <id> -R <repo> --log-failed` on a failure (look for the package name);
   - an `ignore` entry for the package in `.github/dependabot.yml`
     (`gh api repos/<repo>/contents/.github/dependabot.yml --jq .content | base64 -d`);
   - the package's ecosystem or directory missing from `dependabot.yml`, or security updates off
     (`gh api repos/<repo>/automated-security-fixes`);
   - the open-PR limit reached.
   If none explains it, say so — "reason unknown" is an honest row.

3. **Judge every code-scanning alert.** Read the flagged code at the alert's commit, about 20 lines
   either side of `line` (more when you need the data flow):

   ```bash
   gh api "repos/<repo>/contents/<path>?ref=<commit_sha>" --jq .content | base64 -d | sed -n '<line-20>,<line+20>p'
   ```

   Assign `LIKELY_REAL`, `LIKELY_FALSE_ALARM` or `NEEDS_YOU`, with a one-line reason naming the
   evidence (where the input comes from, what sanitises it, why the pattern is benign). **When
   unsure, `NEEDS_YOU` — never `LIKELY_FALSE_ALARM`.** Group alerts by repo and rule so one reading
   serves every alert in the same pattern. Code under test directories, fixtures or examples is a
   candidate for `used in tests`, not automatically a false alarm.

4. **Present one cross-repo table**, most urgent first:
   1. `MALWARE` Dependabot alerts;
   2. secret-scanning alerts (always `NEEDS_YOU`: rotate the credential with its issuer, then close
      the alert; note `validity` and whether push protection was bypassed);
   3. `LIKELY_REAL` code alerts with critical/high severity;
   4. runtime-scope `NO_PR` and `NO_FIX` alerts;
   5. `NEEDS_YOU` code alerts;
   6. the remaining code alerts and development-scope Dependabot alerts;
   7. the PR verdicts, grouped as below.
   `COVERED` alerts appear only as a note on their PR's row (`covers alerts #7, #9`) — merging the
   PR closes them. Close with one coverage line naming repos where a source is `off`,
   `no_analysis` or `null`. Add one more line listing `withdrawn_alerts` (`repo#number`), if any:
   GitHub withdraws an alert when its advisory is revised or withdrawn, and any dismissal on it
   goes with it. A revised advisory opens a **new** alert on the next push to the default branch, so
   a decision made on a withdrawn alert (e.g. "can't bump, tolerable risk") has to be made again —
   when a new open alert in the same repo is for the same package, say so on its row. Most withdrawn
   alerts are history; mention them, don't investigate each. Do not merge or dismiss anything yet.

5. **Get one approval, then merge the batch.** With the user's go-ahead, merge every `SAFE` PR
   across every repo in one pass. Use the merge method from config —
   `overrides.<repo>.merge_method`, else `defaults.merge_method`, else `squash`:
   `gh pr merge <url> --<method>`. Never `--admin` and never any branch-protection bypass, here or
   anywhere: if GitHub rejects a merge, report it and move on. The user can ask to drill into any
   single PR without losing the batch.

6. **Offer batch dismissal of CodeQL false alarms** (see below). This is opt-in.

7. **Offer the fix pass** for `FIXABLE` PRs (see below). This is opt-in.

8. **Report** everything not merged or dismissed — verdict, reason, and a concrete recommendation
   per row.

## Verdicts

### Pull requests

| Verdict | Meaning | What to do |
|---|---|---|
| `SAFE` | patch/minor, no conflict, checks green (or none configured) | Merge in the batch |
| `MAJOR` | a major bump (or a `0.x` minor) | **Never auto-merge.** Surface for an explicit human decision, even when CI is green |
| `FIXABLE` | no conflict, but a check failed | Offer the fix pass |
| `CONFLICT` | merge conflict with base | Comment `@dependabot rebase`, re-scan later |
| `PENDING` | checks still running | Re-scan later |
| `NO_CHECKS` | no CI, and config requires checks | Report; the user merges manually if they wish |
| `UNKNOWN` | no recognisable Dependabot metadata | Report; do not merge |
| `POLICY_HOLD` | would be safe, but config narrows this repo | Report |

`MAJOR` is decided from Dependabot's own commit metadata **before** CI is even considered. Green CI
proves your tests pass; it does not prove a breaking change didn't break something your tests never
covered. That is why a major with green CI is still held.

### Alerts

| Verdict | Source | Meaning | Decided by |
|---|---|---|---|
| `MALWARE` | Dependabot | malware advisory — the only fix is removing the package | `scan.sh` |
| `COVERED` | Dependabot | an open Dependabot PR in the same repo updates the package (judged from its commit metadata, never its title or body) | `scan.sh` |
| `NO_FIX` | Dependabot | no patched version has been published | `scan.sh` |
| `NO_PR` | Dependabot | a fix exists but no PR carries it — step 2 finds out why | `scan.sh` |
| `LIKELY_REAL` | code scanning | the flagged code is reachable with untrusted input and nothing neutralises it | you |
| `LIKELY_FALSE_ALARM` | code scanning | the evidence shows the pattern is benign here | you |
| `NEEDS_YOU` | code scanning, secret scanning | a human has to decide or act (every secret alert) | you / `scan.sh` |

## Dismissing CodeQL false alarms

After the table, offer to dismiss every `LIKELY_FALSE_ALARM` code-scanning alert in one batch. List
each: `repo#number`, rule, `dismissed_reason` (`false positive`, or `used in tests` for test and
fixture code) and a one-line comment carrying your evidence. On one approval — the user may drop
any item — dismiss each:

```bash
gh api -X PATCH "repos/<repo>/code-scanning/alerts/<number>" \
  -f state=dismissed -f "dismissed_reason=<reason>" -f "dismissed_comment=<comment>"
```

Never dismiss a `LIKELY_REAL` or `NEEDS_YOU` alert, and never dismiss Dependabot or secret-scanning
alerts. If GitHub rejects a dismissal, report it and move on — no other route around it.

## Fixing a FIXABLE PR

Work in an **ephemeral clone**, never in the user's checkouts. Clone the Dependabot branch directly
(a `--depth` clone tracks only the branch it was cloned from, so fetching another branch into it
and checking that out fails):

```bash
tmp="$(mktemp -d)" && echo "$tmp"
git clone --depth 50 --branch <dependabot-branch> <repo-url> "$tmp/repo"
```

The Bash tool keeps no shell state between calls, so note the printed path: `$tmp` is gone by the
next call, and an `EXIT` trap would delete the clone as soon as this call ends. Remove it yourself
(`rm -rf <path>`) on every exit path (merged, `BLOCKED`, or abandoned) so no Dependabot branch
survives locally.

Reproduce the failing check locally, apply the fix **only if it stays inside the boundary below**,
then re-run the check locally. If it is not honestly green — or the only way to green would cross
the boundary — **stop, discard the clone, mark the PR `BLOCKED`, and report it; do not push.** Only
when the local check passes honestly do you push, wait for the real CI (`gh pr checks <url>
--watch`), and merge **only** on genuine green. If the real CI then fails, mark the PR `BLOCKED`.

### The fix boundary

A fix is a *consequence of the bump that preserves the project's intent*. That is the whole of what
you may do:

- **Allowed:** regenerate a lockfile; re-run codegen; update a checksum; adapt project *source* to
  an API the dependency's changelog documents (a renamed function, a moved import, a newly required
  argument) — and only when the existing tests then pass **unmodified**.

- **Not a fix — mark `BLOCKED` and report instead:**
  - editing, skipping, or deleting a test, or changing its expected/golden value, to make it pass;
  - loosening lint/type/CI config, adding an ignore directive, `--no-verify`, or lowering a
    coverage gate;
  - pinning the dependency back or narrowing its range (this reverts the PR's purpose while looking
    green);
  - merging with any check failing, pending, or missing;
  - `--admin`, force-pushing to base, or any branch-protection bypass.

When a failing check encodes a value or behaviour you'd have to *decide* to change (a snapshot, a
golden total, an assertion about output), that decision belongs to a human — surface it, don't make
it. If the honest fix isn't available to you, `BLOCKED` is the right answer.

## The report

For every PR you didn't merge and every alert you didn't dismiss, give the user: `repo#number`, the verdict, why, and a concrete next
step — e.g. *"taxlib 2.0 changes the reference invoice total 1042.50 → 1058.75; needs finance
sign-off (FIN-8891), not a test edit — hold this PR."* A blocked PR with a clear recommendation is
the plugin working as intended.
