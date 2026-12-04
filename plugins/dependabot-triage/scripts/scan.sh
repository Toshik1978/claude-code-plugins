#!/usr/bin/env bash
#
# dependabot-triage: classify open Dependabot PRs as safe/major/fixable/blocked.
#
# READ-ONLY BY CONSTRUCTION. This script never merges, comments, pushes, or mutates anything. All
# mutation lives in the skill, behind an explicit user approval. The test suite asserts no write
# verb appears in this file. Keep it that way.
#
# Classification is driven by Dependabot's own `updated-dependencies` commit metadata — an
# authoritative, structured, Dependabot-authored block in each commit message that names every
# updated dependency and its semver update-type. We deliberately do NOT parse the PR body: it
# embeds upstream-controlled release notes that can hide a breaking change.
#
# Usage:
#   scan.sh              Discover via `gh`: classify open Dependabot PRs and every open security alert;
#                        emit {prs, dependabot_alerts, code_scanning_alerts, secret_scanning_alerts,
#                        coverage, withdrawn_alerts}.
#   scan.sh --classify   Read a JSON array of PR objects on stdin, classify, emit JSON array.
#                        Pure function, no network — the seam the tests drive.
#   scan.sh --classify-alerts
#                        Read {prs, dependabot_alerts, code_scanning_alerts, secret_scanning_alerts}
#                        on stdin (PRs classified, alerts raw), emit the report sections. Pure.

set -u

# worst_update_type : read all commit message bodies (concatenated) on stdin, parse every
# `updated-dependencies` block, and echo the worst update type across all dependency records:
# major | unknown | minor | patch, or `unknown` when no record is found at all.
#
# Only the structured block is trusted. We enter parsing at a line matching `^updated-dependencies:`
# and leave it at the next line that is neither blank, a list item, nor an indented field (e.g.
# `Signed-off-by:` or a commit separator). A blank line WITHIN the block does not end it — real
# Dependabot output never has one there, but nothing guarantees that stays true, and treating a
# blank line as a terminator would silently drop every record that follows it. Prose and
# quoted/indented forgeries elsewhere in the message are never in this region, so they can't
# inject a record.
#
# Ranks: patch=1  minor=2  unknown=3  major=4  (worst wins; unknown outranks minor/patch).
# A semver-minor whose target version is 0.x is escalated to major (pre-1.0 minors may break).
#
# A record's rank is the MAX rank across every `update-type:` line it contains, not just the
# last one seen. A well-formed record has exactly one, but a record with more than one (malformed
# or adversarial input) must never let a later, milder line downgrade an already-seen major/minor.
worst_update_type() {
    awk '
        function flush() {
            if (have_rec) {
                # cur_ut_rank is 0 ("no update-type line seen for this record") until an
                # update-type line sets it; a record with none is unknown (3), same as before.
                rec_rank = (cur_ut_rank == 0) ? 3 : cur_ut_rank
                if (rec_rank > best) best = rec_rank
                seen = 1
            }
            have_rec = 0; cur_ut_rank = 0; cur_ver = ""
        }
        function rank(ut, ver) {
            if (ut ~ /semver-major/) return 4
            if (ut ~ /semver-minor/) { if (ver ~ /^"?0\./) return 4; return 2 }
            if (ut ~ /semver-patch/) return 1
            return 3
        }
        BEGIN { inblk = 0; best = 0; seen = 0; have_rec = 0; cur_ut_rank = 0 }
        {
            line = $0
            sub(/\r$/, "", line)                      # tolerate CRLF
            if (line ~ /^updated-dependencies:[[:space:]]*$/) { flush(); inblk = 1; next }
            if (inblk) {
                if (line ~ /^[[:space:]]*-[[:space:]]+dependency-name:/) { flush(); have_rec = 1; next }
                if (line ~ /^[[:space:]]+/) {          # an indented field of the current record
                    if (line ~ /update-type:/) {
                        r = rank(line, cur_ver)
                        if (r > cur_ut_rank) cur_ut_rank = r
                    }
                    else if (line ~ /dependency-version:/) {
                        cur_ver = line
                        sub(/^.*dependency-version:[[:space:]]*/, "", cur_ver)
                    }
                    next
                }
                if (line ~ /^[[:space:]]*$/) { next }  # blank line inside the block: stay in it
                # a non-indented, non-blank, non-list line ends the block
                flush(); inblk = 0
            }
        }
        END {
            flush()
            if (!seen)      { print "unknown"; exit }
            if (best == 4)  { print "major";   exit }
            if (best == 3)  { print "unknown"; exit }
            if (best == 2)  { print "minor";   exit }
            print "patch"
        }'
}

# dependency_names : read all commit message bodies (concatenated) on stdin and print every
# `dependency-name` from their `updated-dependencies` blocks, one per line, de-duplicated in order of
# appearance. Same block entry/exit rules as worst_update_type, for the same reason: only Dependabot's
# structured record is trusted, so a package named in the title, body or quoted release notes can't
# make a PR look like it covers a security alert.
dependency_names() {
    awk '
        {
            line = $0
            sub(/\r$/, "", line)
            if (line ~ /^updated-dependencies:[[:space:]]*$/) { inblk = 1; next }
            if (inblk) {
                if (line ~ /^[[:space:]]*-[[:space:]]+dependency-name:/) {
                    name = line
                    sub(/^[[:space:]]*-[[:space:]]+dependency-name:[[:space:]]*/, "", name)
                    sub(/[[:space:]]+$/, "", name)
                    gsub(/^["\x27]|["\x27]$/, "", name)
                    if (name != "" && !(name in seen)) { seen[name] = 1; print name }
                    next
                }
                if (line ~ /^[[:space:]]+/ || line ~ /^[[:space:]]*$/) next
                inblk = 0
            }
        }'
}

# --- config -------------------------------------------------------------------------------
#
# Optional. Absent config = scan everything, auto-merge patch+minor.
#
# Config may only ever NARROW what is auto-merged. There is deliberately no key that permits
# auto-merging a major bump: if that key existed, the plugin's one hard safety guarantee would
# be a preference, and a tired human at 3am would flip it.

CONFIG_PATH="${DEPENDABOT_TRIAGE_CONFIG:-$HOME/.config/dependabot-triage/config.json}"

config_json() {
    if [ -r "$CONFIG_PATH" ]; then cat "$CONFIG_PATH"; else printf '{}'; fi
}

# warn_if_config_invalid : one-time stderr warning when the config file exists but isn't valid
# JSON. Such a config fails closed (the jq calls below error out, so every SAFE PR is held), which
# is the safe direction — but the user deserves to know WHY everything is suddenly held rather than
# watch it happen silently.
warn_if_config_invalid() {
    if [ -r "$CONFIG_PATH" ] && ! jq empty "$CONFIG_PATH" > /dev/null 2>&1; then
        echo "dependabot-triage: WARNING: config at $CONFIG_PATH is not valid JSON — narrowing rules can't be read, so safe PRs will be held. Fix or remove it." >&2
    fi
}

# is_excluded <repo> : succeed when config excludes that repo.
is_excluded() {
    config_json | jq -e --arg r "$1" '(.exclude // []) | index($r)' > /dev/null 2>&1
}

# automerge_set <repo> : echo the space-separated update types auto-mergeable in that repo.
automerge_set() {
    config_json | jq -r --arg r "$1" '
        ((.overrides[$r].automerge // .defaults.automerge // ["patch","minor"])
         # "major" is stripped unconditionally — config narrows, never widens.
         | map(select(. != "major")) | join(" "))'
}

# require_checks <repo> : succeed when that repo demands at least one passing check before a
# merge. Defaults to FALSE — a repo with no CI auto-merges patch/minor like any other. Setting
# it TIGHTENS the repo (no CI -> NO_CHECKS), so it, too, only ever narrows.
require_checks() {
    config_json | jq -e --arg r "$1" \
        '(.overrides[$r].require_checks // .defaults.require_checks // false)' > /dev/null 2>&1
}

classify() {
    warn_if_config_invalid
    jq -c '.[]' | while IFS= read -r pr; do
        local repo number title url mergeable bodies deps checks n_checks n_fail n_pend utype verdict reason
        repo="$(printf '%s' "$pr"      | jq -r '.repo // ""')"
        if is_excluded "$repo"; then continue; fi
        number="$(printf '%s' "$pr"    | jq -r '.number // 0')"
        title="$(printf '%s' "$pr"     | jq -r '.title // ""')"
        url="$(printf '%s' "$pr"       | jq -r '.url // ""')"
        mergeable="$(printf '%s' "$pr" | jq -r '.mergeable // "UNKNOWN"')"

        # Concatenate every commit message body; parse update type from the structured metadata.
        bodies="$(printf '%s' "$pr" | jq -r '[.commits[]?.messageBody // empty] | join("\n")')"
        utype="$(printf '%s' "$bodies" | worst_update_type)"
        deps="$(printf '%s' "$bodies" | dependency_names | jq -R . | jq -cs .)"

        checks="$(printf '%s' "$pr" | jq -c '
            (.statusCheckRollup // []) | map(
              if .__typename == "StatusContext" then
                (.state // "") as $s
                | { outcome: (if $s == "SUCCESS" then "ok" elif $s == "PENDING" then "pending" else "fail" end) }
              else
                (.conclusion // "") as $c
                | { outcome: (if .status != "COMPLETED" then "pending"
                              elif (["SUCCESS","SKIPPED","NEUTRAL"] | index($c)) then "ok"
                              else "fail" end) }
              end)' 2>/dev/null)"
        [ -n "$checks" ] || checks='[]'
        n_checks="$(printf '%s' "$checks" | jq 'length')"
        n_fail="$(printf '%s' "$checks"   | jq '[.[] | select(.outcome == "fail")]    | length')"
        n_pend="$(printf '%s' "$checks"   | jq '[.[] | select(.outcome == "pending")] | length')"

        # ORDER IS THE SAFETY PROPERTY: update type is judged BEFORE CI status.
        if [ "$utype" = "unknown" ]; then
            verdict="UNKNOWN"; reason="no recognisable Dependabot update metadata"
        elif [ "$utype" = "major" ]; then
            verdict="MAJOR"; reason="major (or 0.x-minor) bump — needs a human decision regardless of CI"
        elif [ "$mergeable" = "CONFLICTING" ]; then
            verdict="CONFLICT"; reason="merge conflict with the base branch"
        elif [ "$n_pend" -gt 0 ]; then
            verdict="PENDING"; reason="$n_pend check(s) still running"
        elif [ "$n_fail" -gt 0 ]; then
            verdict="FIXABLE"; reason="$n_fail check(s) failed"
        elif [ "$mergeable" = "MERGEABLE" ]; then
            verdict="SAFE"
            if [ "$n_checks" -eq 0 ]; then reason="$utype bump, no conflict, no checks configured"
            else reason="$utype bump, no conflict, all $n_checks check(s) green"; fi
        else
            verdict="PENDING"; reason="mergeability not yet known (mergeable=$mergeable)"
        fi

        # Narrowing steps. Both can only ever turn SAFE into something stricter; no branch here
        # can turn a non-SAFE verdict into SAFE. That invariant is what makes the config safe to
        # hand-edit — a typo can make the plugin more cautious, never less.
        if [ "$verdict" = "SAFE" ] && [ "$n_checks" -eq 0 ] && require_checks "$repo"; then
            verdict="NO_CHECKS"; reason="no checks configured, and this repo sets require_checks"
        fi
        if [ "$verdict" = "SAFE" ]; then
            case " $(automerge_set "$repo") " in
                *" $utype "*) : ;;
                *) verdict="POLICY_HOLD"
                   reason="$utype bump is green, but config limits this repo to: $(automerge_set "$repo")" ;;
            esac
        fi

        jq -n --arg repo "$repo" --argjson number "$number" --arg title "$title" \
              --arg url "$url" --arg update_type "$utype" --arg verdict "$verdict" \
              --arg reason "$reason" --argjson dependencies "$deps" \
          '{repo:$repo, number:$number, title:$title, url:$url,
            update_type:$update_type, verdict:$verdict, reason:$reason, dependencies:$dependencies}'
    done | jq -s '.'
}

# classify_alerts : read {prs, dependabot_alerts, code_scanning_alerts, secret_scanning_alerts} on
# stdin — PRs already classified (each with `dependencies`), alerts raw from the GitHub REST API with
# a `repo` field added — and emit the same four keys as report records. Pure: no network.
#
# Dependabot alert verdicts, in this order:
#   MALWARE  the advisory is a malware advisory (its only fix is removal; always listed first)
#   COVERED  an open Dependabot PR in the SAME repo names the package in its updated-dependencies
#            metadata (PR.dependencies — never the title or body)
#   NO_FIX   no patched version has been published
#   NO_PR    a fix exists, but no open Dependabot PR carries it
#
# Secret records are built from a whitelist of fields. The API returns the matched secret itself in
# `.secret`; building rather than deleting means a field GitHub adds later can't leak either.
classify_alerts() {
    jq '
        def sev_rank: {"critical":0, "high":1, "medium":2, "low":3}[. // ""] // 4;
        def verdict_rank: {"MALWARE":0, "NO_PR":1, "NO_FIX":2, "COVERED":3}[.];

        (.prs // []) as $prs
        | (reduce $prs[] as $p ({}; reduce ($p.dependencies // [])[] as $d (.;
              if .[$p.repo][$d] == null then .[$p.repo][$d] = $p.number else . end))) as $cover
        | ((.dependabot_alerts // []) | map(
              (.security_vulnerability.first_patched_version.identifier // null) as $fix
              | (.dependency.package.name // "") as $pkg
              | ($cover[.repo][$pkg] // null) as $pr
              | (if .security_advisory.classification == "malware" then
                    {verdict:"MALWARE", reason:"malware advisory: remove the package, there is no safe version"}
                 elif $pr != null then
                    {verdict:"COVERED", reason:"open Dependabot PR #\($pr) updates \($pkg)"}
                 elif $fix == null then
                    {verdict:"NO_FIX", reason:"no patched version published"}
                 else
                    {verdict:"NO_PR", reason:"fixed in \($fix), no open Dependabot PR"}
                 end) as $v
              | {repo, number,
                 package: $pkg,
                 ecosystem: (.dependency.package.ecosystem // null),
                 manifest: (.dependency.manifest_path // null),
                 scope: (.dependency.scope // "unknown"),
                 severity: (.security_advisory.severity // .security_vulnerability.severity // null),
                 ghsa: (.security_advisory.ghsa_id // null),
                 summary: (.security_advisory.summary // null),
                 patched_version: $fix,
                 url: (.html_url // null),
                 verdict: $v.verdict, reason: $v.reason,
                 covered_by: (if $v.verdict == "COVERED" then $pr else null end)})
            | sort_by((.verdict | verdict_rank), (.severity | sev_rank), .repo, .number)) as $dep
        | {
            prs: ($prs | map(. as $p | . + {alerts: [$dep[] | select(.covered_by == $p.number and .repo == $p.repo) | .number]})),
            dependabot_alerts: $dep,
            code_scanning_alerts: ((.code_scanning_alerts // []) | map({
                repo, number,
                rule: (.rule.id // null),
                severity: (.rule.security_severity_level // .rule.severity // null),
                path: (.most_recent_instance.location.path // null),
                line: (.most_recent_instance.location.start_line // null),
                message: (.most_recent_instance.message.text // null),
                tool: (.tool.name // null),
                commit_sha: (.most_recent_instance.commit_sha // null),
                url: (.html_url // null)})),
            secret_scanning_alerts: ((.secret_scanning_alerts // []) | map({
                repo, number,
                secret_type: (.secret_type_display_name // .secret_type // null),
                validity: (.validity // null),
                push_protection_bypassed: (.push_protection_bypassed // false),
                created_at: (.created_at // null),
                url: (.html_url // null),
                verdict: "NEEDS_YOU"}))
          }'
}

command -v jq > /dev/null 2>&1 || { echo "dependabot-triage: jq is required." >&2; exit 0; }

if [ "${1:-}" = "--classify" ]; then
    classify
    exit 0
fi
if [ "${1:-}" = "--classify-alerts" ]; then
    classify_alerts
    exit $?
fi

command -v gh > /dev/null 2>&1 || { echo "dependabot-triage: the GitHub CLI (gh) is required." >&2; exit 0; }

# list_repos : the JSON array of the user's non-archived repos ({nameWithOwner}). Fatal on failure:
# without the repo list there is nothing to scan. Listed once; PRs and alerts share it.
#
# --limit 1000: gh's own max page size for `repo list`. If we get back exactly 1000, the real repo
# count may be higher and some repos were silently left off — warn, don't hide it.
list_repos() {
    local repos
    repos="$(gh repo list --limit 1000 --no-archived --json nameWithOwner)"
    if [ $? -ne 0 ]; then
        echo "dependabot-triage: ERROR: could not list repositories (gh repo list failed)" >&2
        return 1
    fi
    if [ "$(printf '%s' "$repos" | jq 'length')" -eq 1000 ]; then
        echo "dependabot-triage: WARNING: gh repo list returned exactly 1000 repos — the repo list may be truncated" >&2
    fi
    printf '%s' "$repos"
}

# discover <repo-names> : emit a JSON array of every open Dependabot PR across the given repos,
# each object carrying the `repo` field the classifier needs.
#
# Two-step per repo, not one heavy query. A single `gh pr list ... --limit 100 --json
# ...,commits` (the `commits` field nests an `authors` connection) blows GitHub's GraphQL
# node-cost ceiling on every repo ("requesting up to 1,000,000 possible nodes which exceeds
# the maximum limit of 500,000") — so it must never be requested at bulk `--limit`. Instead:
#   1. list PR numbers only (cheap, well under the node budget), then
#   2. fetch each PR's full object one at a time via `gh pr view` (a single PR is far under
#      the ceiling that a 100-PR batch with `commits` would blow).
#
# No silent caps: a failure or a hit-the-cap result is always reported on stderr, never just
# dropped. A single repo's PR-number listing failing, or a single PR's `gh pr view` failing,
# must not abort the whole batch (one bad repo or one bad PR — rate limit, permissions, a
# transient network blip — shouldn't hide every other repo's or PR's data).
discover() {
    local repo pr_numbers n_prs number pr

    for repo in $1; do
        is_excluded "$repo" && continue

        # Step 1: numbers only. --limit 100: a repo with >100 open Dependabot PRs would
        # otherwise have the overflow vanish with no trace.
        pr_numbers="$(gh pr list --repo "$repo" --state open --author "app/dependabot" --limit 100 \
            --json number \
            2>/dev/null)"
        if [ $? -ne 0 ]; then
            echo "dependabot-triage: WARNING: could not list PRs for $repo (skipped)" >&2
            continue
        fi

        n_prs="$(printf '%s' "$pr_numbers" | jq 'length' 2>/dev/null)"
        if [ "$n_prs" = "100" ]; then
            echo "dependabot-triage: WARNING: gh pr list for $repo returned exactly 100 PRs — its PR list may be truncated" >&2
        fi

        for number in $(printf '%s' "$pr_numbers" | jq -r '.[].number'); do
            # Step 2: the full PR object for just this one PR.
            pr="$(gh pr view "$number" --repo "$repo" \
                --json number,title,url,mergeable,mergeStateStatus,statusCheckRollup,commits \
                2>/dev/null)"
            if [ $? -ne 0 ]; then
                echo "dependabot-triage: WARNING: could not fetch PR $repo#$number (skipped)" >&2
                continue
            fi
            printf '%s' "$pr" | jq -c --arg repo "$repo" '. + {repo: $repo}'
        done
    done | jq -s '.'
}

# coverage_of <gh-api-output> : map an alert endpoint's error response to coverage — `off` when the
# feature is disabled or unavailable (a private personal repo has no code or secret scanning),
# `no_analysis` when code scanning is on but has never uploaded results. Prints nothing for any
# other failure: that is a real error, and the caller warns about it.
coverage_of() {
    case "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')" in
        *"no analysis found"*) echo no_analysis ;;
        *"advanced security must be enabled"*|*"is disabled"*|*"are disabled"*|*"not enabled"*) echo off ;;
    esac
}

# probe_withdrawn <repo> <listing-file> <out-dir> : find Dependabot alerts GitHub has withdrawn and
# append them to <out-dir>/withdrawn.jsonl as {repo, number, url}.
#
# GitHub withdraws an alert when its advisory is revised or withdrawn. The alert then drops out of
# every listing, whatever its state, and a dismissal recorded on it goes with it; a revised advisory
# opens a NEW alert on the next push to the default branch, and the earlier decision has to be made
# again. Alert numbers are sequential per repo, so two kinds of number are probed with a single-alert
# GET (410 = withdrawn, 404 = no alert, anything else = WARNING):
#   - every number missing between 1 and the highest listed one;
#   - the numbers after the highest listed one (from #1 when nothing is listed), until the first 404:
#     a withdrawn alert numbered above every visible one leaves no gap to find it by.
# Probes are capped so a pathological repo can't stall the scan.
MAX_WITHDRAWN_PROBES=50

# probe_alert <repo> <n> : echo withdrawn | absent | present | error for Dependabot alert <repo>#<n>.
probe_alert() {
    local body
    if body="$(gh api "repos/$1/dependabot/alerts/$2" 2>&1)"; then echo present; return; fi
    case "$(printf '%s' "$body" | tr '[:upper:]' '[:lower:]')" in
        *withdrawn*|*'"status":"410"'*|*"http 410"*) echo withdrawn ;;
        *'not found'*|*'"status":"404"'*|*"http 404"*) echo absent ;;
        *) echo error ;;
    esac
}

probe_withdrawn() {
    local repo="$1" listing="$2" out_dir="$3" top gaps n probes=0 result
    top="$(jq -s 'add // [] | map(.number) | max // 0' "$listing" 2> /dev/null)"
    gaps="$(jq -rs 'add // [] | map(.number) as $seen | ($seen | max // 0) as $top
        | range(1; $top + 1) | select(. as $n | $seen | index($n) | not)' "$listing" 2> /dev/null)"
    record() {
        jq -cn --arg repo "$repo" --argjson n "$1" \
            '{repo:$repo, number:$n, url:"https://github.com/\($repo)/security/dependabot/\($n)"}' \
            >> "$out_dir/withdrawn.jsonl"
    }
    for n in $gaps; do
        probes=$((probes + 1))
        [ "$probes" -le "$MAX_WITHDRAWN_PROBES" ] || break
        case "$(probe_alert "$repo" "$n")" in
            withdrawn) record "$n" ;;
            error) echo "dependabot-triage: WARNING: could not probe Dependabot alert $repo#$n (skipped)" >&2 ;;
        esac
    done
    n="${top:-0}"
    while :; do
        n=$((n + 1)); probes=$((probes + 1))
        if [ "$probes" -gt "$MAX_WITHDRAWN_PROBES" ]; then
            echo "dependabot-triage: WARNING: stopped probing $repo for withdrawn Dependabot alerts after $MAX_WITHDRAWN_PROBES requests" >&2
            break
        fi
        result="$(probe_alert "$repo" "$n")"
        case "$result" in
            withdrawn) record "$n" ;;
            present) : ;;                      # opened since the listing was read
            absent) break ;;
            error) echo "dependabot-triage: WARNING: could not probe Dependabot alert $repo#$n (skipped)" >&2; break ;;
        esac
    done
}

# discover_alerts <repo-names> <out-dir> : read the three alert sources for every non-excluded repo
# and write them as JSON lines to <out-dir>/{dependabot,code-scanning,secret-scanning}.jsonl (raw
# open alerts with `repo` added), <out-dir>/coverage.jsonl (one entry per repo) and
# <out-dir>/withdrawn.jsonl (withdrawn Dependabot alerts, see probe_withdrawn).
#
# Dependabot alerts are listed in every state, not just open: the full listing is what exposes the
# numbering gaps a withdrawn alert leaves. Only open ones go on to classification. GETs only — this
# script never writes to GitHub.
#
# Files, not variables: alert JSON grows with the account, and anything handed to jq as a
# command-line argument is capped (128 KiB per argument on Linux) and world-readable via ps.
#
# Secret-scanning alerts are requested with hide_secret=true and whitelisted as they are read, so
# the matched credential never reaches a variable, a file or an argv. classify_alerts whitelists
# again as a second guard.
#
# A disabled or never-analysed source is coverage, not an error: it is reported once per repo and
# never as "0 alerts". Anything else (rate limit, 5xx, unparsable output) is a WARNING, that source's
# coverage is null, and the repo's other sources still report.
discover_alerts() {
    local out_dir="$2" repo kind key query filter page errf cov dep_st code_st sec_st
    errf="$out_dir/gh.err"; page="$out_dir/page.json"
    : > "$out_dir/dependabot.jsonl"; : > "$out_dir/code-scanning.jsonl"
    : > "$out_dir/secret-scanning.jsonl"; : > "$out_dir/coverage.jsonl"; : > "$out_dir/withdrawn.jsonl"
    for repo in $1; do
        is_excluded "$repo" && continue
        dep_st=null; code_st=null; sec_st=null
        for kind in dependabot code-scanning secret-scanning; do
            query="state=open&per_page=100"
            filter='.[]'
            if [ "$kind" = "dependabot" ]; then
                query="per_page=100"
                filter='.[] | select(.state == "open")'
            fi
            if [ "$kind" = "secret-scanning" ]; then
                query="$query&hide_secret=true"
                filter='.[] | {number, secret_type, secret_type_display_name, validity,
                               push_protection_bypassed, created_at, html_url}'
            fi
            if gh api --paginate "repos/$repo/$kind/alerts?$query" > "$page" 2> "$errf" \
                && jq -cs --arg repo "$repo" "add // [] | $filter | . + {repo: \$repo}" "$page" \
                       >> "$out_dir/$kind.jsonl.part" 2> /dev/null; then
                cat "$out_dir/$kind.jsonl.part" >> "$out_dir/$kind.jsonl"
                cov='"on"'
                [ "$kind" = "dependabot" ] && probe_withdrawn "$repo" "$page" "$out_dir"
            else
                cov="$(coverage_of "$(cat "$page" "$errf" 2> /dev/null)")"
                if [ -n "$cov" ]; then cov="\"$cov\""
                else
                    echo "dependabot-triage: WARNING: could not read $kind alerts for $repo (skipped)" >&2
                    cov=null
                fi
            fi
            rm -f "$out_dir/$kind.jsonl.part"
            case "$kind" in
                dependabot) dep_st="$cov" ;;
                code-scanning) code_st="$cov" ;;
                secret-scanning) sec_st="$cov" ;;
            esac
        done
        printf '{"repo":"%s","dependabot_alerts":%s,"code_scanning":%s,"secret_scanning":%s}\n' \
            "$repo" "$dep_st" "$code_st" "$sec_st" >> "$out_dir/coverage.jsonl"
    done
    rm -f "$errf" "$page"
}

# Each stage is captured, not piped: a fatal `gh repo list` failure must abort the whole script, not
# just the left side of a pipe whose exit status the shell would discard in favour of the right's —
# the failure would be reported on stderr but the script would still exit 0 with an empty-looking
# result. Bulk data moves through files in a private temp dir, never through argv.
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
repos_json="$(list_repos)" || exit 1
repo_names="$(printf '%s' "$repos_json" | jq -r '.[].nameWithOwner')"
discover "$repo_names" | classify > "$work/prs.json"
discover_alerts "$repo_names" "$work"
jq -n --slurpfile p "$work/prs.json" --slurpfile d "$work/dependabot.jsonl" \
      --slurpfile c "$work/code-scanning.jsonl" --slurpfile s "$work/secret-scanning.jsonl" \
    '{prs:$p[0], dependabot_alerts:$d, code_scanning_alerts:$c, secret_scanning_alerts:$s}' \
    | classify_alerts \
    | jq --slurpfile v "$work/coverage.jsonl" --slurpfile w "$work/withdrawn.jsonl" \
        '. + {coverage: $v, withdrawn_alerts: $w}'
