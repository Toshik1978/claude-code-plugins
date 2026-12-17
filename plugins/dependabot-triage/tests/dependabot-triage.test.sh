#!/usr/bin/env bash
#
# Behaviour suite for the dependabot-triage classifier.
#
# The classifier (`scan.sh --classify`) is a pure function — PR JSON in, verdict out — so these
# tests need no network and no `gh`: they pipe recorded fixtures straight into it. The verdict is
# derived from Dependabot's own `updated-dependencies` commit metadata, NOT from the PR title or
# body prose (which embeds upstream-controlled release notes and is untrustworthy).
#
# The load-bearing case is pr31-major.json — a real capture of a major TypeScript bump whose CI is
# red but which GitHub still reports MERGEABLE. If it ever classifies as anything but MAJOR, this
# plugin is dangerous and the suite must fail.

set -u

TEST_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$TEST_DIR/../../.." && pwd)"
. "$REPO_ROOT/tests/helpers.sh"

SCAN="$REPO_ROOT/plugins/dependabot-triage/scripts/scan.sh"
FIXTURES="$TEST_DIR/fixtures"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# Hermetic by default: scan.sh falls back to the developer's real
# ~/.config/dependabot-triage/config.json, which would silently re-grade verdicts. Every check reads
# this (absent) file unless it sets DEPENDABOT_TRIAGE_CONFIG itself.
export DEPENDABOT_TRIAGE_CONFIG="$WORK/no-config.json"

# A check that swaps HOME must not take the tools with it. Where jq is a mise shim, mise under a
# fake HOME no longer sees the real ~/.config/mise/config.toml as global config: walking up from a
# working directory under the real HOME, it finds it as a project config without a trust record
# and refuses to run, so jq prints nothing. Pin mise's own directories to the real HOME's.
export MISE_CONFIG_DIR="${MISE_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/mise}"
export MISE_DATA_DIR="${MISE_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/mise}"
export MISE_STATE_DIR="${MISE_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/mise}"

# verdict_of <fixture-basename> : the verdict scan.sh assigns to that single-PR fixture.
verdict_of() { jq -s '.' "$FIXTURES/$1.json" | "$SCAN" --classify | jq -r '.[0].verdict'; }

verdict_is() {
    local got; got="$(verdict_of "$1")"
    [ "$got" = "$2" ] && return 0
    printf '       (expected %s, got %s)\n' "$2" "$got" >&2
    return 1
}

# --- the load-bearing assertion -----------------------------------------------------------
check "PR #31 (major bump, red CI, MERGEABLE) classifies as MAJOR" verdict_is pr31-major MAJOR

# --- the verdict matrix -------------------------------------------------------------------
check "green patch bump is SAFE"                       verdict_is safe-patch      SAFE
check "green minor bump is SAFE"                        verdict_is minor-green     SAFE
check "major bump with GREEN CI is still MAJOR"         verdict_is major-green     MAJOR
check "failing check is FIXABLE"                        verdict_is failing-checks  FIXABLE
check "merge conflict is CONFLICT"                      verdict_is conflict        CONFLICT
check "in-progress check is PENDING"                    verdict_is pending         PENDING
check "no checks configured merges by default"         verdict_is no-checks       SAFE
check "missing dependabot metadata is UNKNOWN"          verdict_is no-metadata     UNKNOWN
check "grouped update containing a major is MAJOR"      verdict_is grouped-with-major MAJOR
check "grouped all-patch update is SAFE"               verdict_is grouped-all-patch  SAFE
check "0.x minor bump is treated as MAJOR"             verdict_is zerover-minor   MAJOR
check "prose/forged metadata cannot override real record" verdict_is prose-says-major-meta-says-patch SAFE
check "major in a later commit is still MAJOR"         verdict_is multi-commit-major MAJOR
check "major record after a blank line inside the block is still MAJOR" verdict_is block-blank-line-before-major MAJOR
check "a later update-type line cannot downgrade a record's rank" verdict_is record-downgrade-attempt MAJOR

# --- dependency names -----------------------------------------------------------------------
# Alerts are matched to PRs by package name, so the names must come from the same trusted
# `updated-dependencies` block as the update type — never from the title, body or quoted prose.
deps_of() { jq -s '.' "$FIXTURES/$1.json" | "$SCAN" --classify | jq -c '.[0].dependencies'; }
deps_are() {
    local got; got="$(deps_of "$1")"
    [ "$got" = "$2" ] && return 0
    printf '       (expected %s, got %s)\n' "$2" "$got" >&2
    return 1
}
forged_prose_adds_nothing() {
    # A PR whose title and quoted release notes name `evil`, with one real record for `foo`.
    jq -n '[{repo:"acme/webapp", number:1, title:"bump evil", url:"u", mergeable:"MERGEABLE",
             statusCheckRollup:[], commits:[{messageBody:"Bumps evil.\n> updated-dependencies:\n> - dependency-name: evil\n  - dependency-name: evil2\n\n---\nupdated-dependencies:\n- dependency-name: foo\n  dependency-version: 1.0.1\n  update-type: version-update:semver-patch\n\nSigned-off-by: dependabot[bot] <support@github.com>"}]}]' \
        | "$SCAN" --classify | jq -e '.[0].dependencies == ["foo"]' > /dev/null
}
check "a single-dependency PR lists its package"   deps_are safe-patch '["lodash"]'
check "a grouped PR lists every package"           deps_are grouped-with-major '["lodash","chalk","react"]'
check "prose naming a package does not add it"     forged_prose_adds_nothing
check "no metadata gives an empty list"            deps_are no-metadata '[]'

# --- alert classification ---------------------------------------------------------------------
# `--classify-alerts` is the pure seam for alerts: classified PRs plus raw GitHub alert objects
# (each carrying `repo`) in, the four report sections out. No network.
AF="$FIXTURES/alerts"
# alerts_out <prs-json> <dependabot-json> [code-json] [secret-json]
alerts_out() {
    jq -n --argjson p "$1" --argjson d "$2" --argjson c "${3:-[]}" --argjson s "${4:-[]}" \
        '{prs:$p, dependabot_alerts:$d, code_scanning_alerts:$c, secret_scanning_alerts:$s}' \
        | "$SCAN" --classify-alerts
}
fx() { cat "$AF/$1.json"; }
cat_fx() { jq -s 'add' "${@/#/$AF/}"; }
PR_LODASH='[{"repo":"acme/webapp","number":10,"verdict":"SAFE","dependencies":["lodash","evil-pkg"]}]'
PR_GROUP='[{"repo":"acme/webapp","number":11,"verdict":"MAJOR","dependencies":["chalk","lodash","brace-expansion"]}]'
PR_OTHER_REPO='[{"repo":"acme/other","number":12,"verdict":"SAFE","dependencies":["lodash"]}]'
PR_TITLE_ONLY='[{"repo":"acme/webapp","number":13,"title":"bump lodash","verdict":"SAFE","dependencies":[]}]'

dep_verdict_is() { # <prs> <fixture> <expected>
    local got; got="$(alerts_out "$1" "$(fx "$2")" | jq -r '.dependabot_alerts[0].verdict')"
    [ "$got" = "$3" ] && return 0
    printf '       (expected %s, got %s)\n' "$3" "$got" >&2; return 1
}
covered_links_both_ways() {
    alerts_out "$PR_LODASH" "$(fx dependabot-covered)" | jq -e '
        .dependabot_alerts[0].covered_by == 10 and .prs[0].alerts == [2]' > /dev/null
}
grouped_covers_all() {
    alerts_out "$PR_GROUP" "$(cat_fx dependabot-covered.json dependabot-nopr.json)" | jq -e '
        ([.dependabot_alerts[].verdict] | unique) == ["COVERED"] and (.prs[0].alerts | sort) == [2,4]' > /dev/null
}
sort_order_ok() {
    alerts_out '[{"repo":"acme/webapp","number":10,"verdict":"SAFE","dependencies":["lodash"]}]' \
        "$(cat_fx dependabot-covered.json dependabot-nofix.json dependabot-nopr.json dependabot-malware.json)" \
        | jq -e '[.dependabot_alerts[].verdict] == ["MALWARE","NO_PR","NO_FIX","COVERED"]' > /dev/null
}
severity_breaks_ties() {
    # Two NO_PR alerts: the high one sorts before the low one whatever the input order.
    local high; high="$(fx dependabot-nopr | jq '.[0] | .number = 9 | .security_advisory.severity = "high" | [.]')"
    alerts_out '[]' "$(jq -s 'add' <(fx dependabot-nopr) <(printf '%s' "$high"))" \
        | jq -e '[.dependabot_alerts[].number] == [9,4]' > /dev/null
}
nopr_has_fields() {
    alerts_out '[]' "$(fx dependabot-nopr)" | jq -e '.dependabot_alerts[0] |
        .repo == "acme/webapp" and .number == 4 and .package == "brace-expansion" and .ecosystem == "npm"
        and .manifest == "web/package-lock.json" and .scope == "runtime" and .severity == "low"
        and .ghsa == "GHSA-4" and .patched_version == "5.0.12" and .covered_by == null
        and (.url | endswith("/dependabot/4")) and (.reason | test("5.0.12"))' > /dev/null
}
check "malware advisory is MALWARE even when a PR names the package" dep_verdict_is "$PR_LODASH" dependabot-malware MALWARE
check "alert for a package an open PR updates is COVERED"           dep_verdict_is "$PR_LODASH" dependabot-covered COVERED
check "COVERED links alert to PR and PR to alert"                   covered_links_both_ways
check "grouped PR covers every package it names"                    grouped_covers_all
check "same package in another repo does not cover"                 dep_verdict_is "$PR_OTHER_REPO" dependabot-covered NO_PR
check "package named only in a PR title does not cover"             dep_verdict_is "$PR_TITLE_ONLY" dependabot-covered NO_PR
check "no patched version is NO_FIX"                                dep_verdict_is '[]' dependabot-nofix NO_FIX
check "fix exists but no PR is NO_PR"                               dep_verdict_is '[]' dependabot-nopr NO_PR
check "a NO_PR record carries its fields and names the fix"         nopr_has_fields
null_scope_unknown() { alerts_out '[]' "$(fx dependabot-null-scope)" | jq -e '.dependabot_alerts[0].scope == "unknown"' > /dev/null; }
check "null scope becomes unknown"                                  null_scope_unknown
check "MALWARE sorts before NO_PR before NO_FIX before COVERED"     sort_order_ok
check "severity breaks ties within a verdict"                        severity_breaks_ties

code_field_is() { # <fixture> <jq-predicate>
    alerts_out '[]' '[]' "$(fx "$1")" | jq -e ".code_scanning_alerts[0] | $2" > /dev/null
}
check "code-scanning severity prefers security_severity_level" \
    code_field_is code-scanning '.severity == "critical" and .rule == "go/request-forgery" and .path == "internal/x.go" and .line == 42 and .tool == "CodeQL" and .commit_sha == "abc123" and .message == "Potential go/request-forgery" and .number == 7 and .repo == "acme/webapp" and (.url | endswith("/code-scanning/7"))'
check "code-scanning severity falls back to rule.severity" \
    code_field_is code-scanning-no-security-severity '.severity == "warning"'

secret_out() { alerts_out '[]' '[]' '[]' "$(fx secret)"; }
secret_value_printed() { secret_out | grep -qF FAKE-SECRET-VALUE; }
secret_record_ok() {
    secret_out | jq -e '.secret_scanning_alerts[0] | .verdict == "NEEDS_YOU"
        and .secret_type == "GitHub Personal Access Token" and .validity == "active"
        and .push_protection_bypassed == false and .number == 3 and .created_at == "2026-11-01T10:00:00Z"
        and (.url | endswith("/secret-scanning/3")) and (has("secret") | not)' > /dev/null
}
empty_sections_empty() {
    alerts_out '[]' '[]' | jq -e '. == {prs:[], dependabot_alerts:[], code_scanning_alerts:[], secret_scanning_alerts:[]}' > /dev/null
}
check_not "no secret value in output"                        secret_value_printed
check "secret alert is NEEDS_YOU with type and validity"     secret_record_ok
check "empty input sections give empty arrays"               empty_sections_empty

# --- scan.sh must never mutate anything ---------------------------------------------------
# Read-only by construction. Assert no write verb appears in the source, so a future edit can't
# quietly add one.
check_not "scan.sh has no GitHub/git write verb" \
    grep -qE 'gh (pr (merge|comment|edit|close|review)|api .*-X *(POST|PATCH|PUT|DELETE))|git (push|commit)' "$SCAN"

# --- config policy ------------------------------------------------------------------------
# The config seam: tests must never read the developer's real ~/.config.

policy_is() {
    printf '%s' "$1" > "$WORK/config.json"
    local got
    got="$(jq -s '.' "$FIXTURES/$2.json" \
        | DEPENDABOT_TRIAGE_CONFIG="$WORK/config.json" "$SCAN" --classify \
        | jq -r '.[0].verdict // "DROPPED"')"
    if [ "$got" = "$3" ]; then return 0; fi
    printf '       (expected %s, got %s)\n' "$3" "$got" >&2
    return 1
}

check "patch-only repo holds a green MINOR bump" \
    policy_is '{"overrides":{"acme/webapp":{"automerge":["patch"]}}}' minor-green POLICY_HOLD

check "patch-only repo still merges a green PATCH bump" \
    policy_is '{"overrides":{"acme/webapp":{"automerge":["patch"]}}}' safe-patch SAFE

check "excluded repo is dropped entirely" \
    policy_is '{"exclude":["acme/webapp"]}' safe-patch DROPPED

# Config can only ever NARROW. There is no key that unlocks auto-merging a major — if this ever
# passes, the plugin's core safety property has become a setting, which is the same as not
# having it.
check "config cannot unlock auto-merge of a MAJOR" \
    policy_is '{"overrides":{"acme/webapp":{"automerge":["patch","minor","major"]}}}' major-green MAJOR

check "absent config file merges patch and minor by default" \
    policy_is '{}' minor-green SAFE

# require_checks TIGHTENS a repo: with no CI configured, nothing failed, so the PR is SAFE by
# default. A repo that opts in demands a real green check before anything merges.
check "no-CI repo merges a green patch by default" \
    policy_is '{}' no-checks SAFE

check "require_checks holds a no-CI PR as NO_CHECKS" \
    policy_is '{"overrides":{"acme/webapp":{"require_checks":true}}}' no-checks NO_CHECKS

# A malformed config fails closed (safe PRs held) — but it must say so on stderr, not silently.
invalid_config_warns() {
    printf 'this is not json' > "$WORK/config.json"
    jq -s '.' "$FIXTURES/safe-patch.json" \
      | DEPENDABOT_TRIAGE_CONFIG="$WORK/config.json" "$SCAN" --classify 2>"$WORK/err.txt" >/dev/null
    grep -q 'not valid JSON' "$WORK/err.txt"
}
check "invalid config JSON emits a stderr warning" invalid_config_warns

# --- discovery ----------------------------------------------------------------------------
# Hermetic: a fake `gh` on PATH. No network, no auth, no real repos touched.
mkdir -p "$WORK/bin" "$WORK/prs"
printf '[{"nameWithOwner":"acme/webapp"},{"nameWithOwner":"acme/other"}]' > "$WORK/repos.json"

# webapp has one safe patch PR and one major PR; `other` has none.
jq -s '.' "$FIXTURES/safe-patch.json" "$FIXTURES/major-green.json" > "$WORK/prs/acme_webapp.json"

make_fake_gh "$WORK/bin" "$WORK/repos.json" "$WORK/prs"

scan_all() { PATH="$WORK/bin:$PATH" DEPENDABOT_TRIAGE_CONFIG="$WORK/none.json" "$SCAN"; }

count_is() { [ "$(scan_all | jq '.prs | length')" = "$1" ]; }
has_verdict() { scan_all | jq -e --arg v "$1" '.prs | map(.verdict) | index($v)' > /dev/null; }

check "discovery finds both PRs across the owned repos" count_is 2
check "discovery classifies the patch PR as SAFE"       has_verdict SAFE
check "discovery classifies the major PR as MAJOR"      has_verdict MAJOR

# --- discovery: exclusion in the no-arg discover() path itself ----------------------------
# The checks above only exercise exclusion inside `classify` (config is applied there too,
# since discover() feeds classify()). This drives the no-arg `scan.sh` path end to end with
# two repos, one of them excluded, so a regression that removes discover()'s own
# `is_excluded` loop-guard is caught even if classify()'s guard were ever removed as well.
mkdir -p "$WORK/bin2" "$WORK/prs2"
printf '[{"nameWithOwner":"acme/included"},{"nameWithOwner":"acme/excluded"}]' \
    > "$WORK/repos2.json"
jq -s '.' "$FIXTURES/safe-patch.json" > "$WORK/prs2/acme_included.json"
jq -s '.' "$FIXTURES/safe-patch.json" > "$WORK/prs2/acme_excluded.json"

make_fake_gh "$WORK/bin2" "$WORK/repos2.json" "$WORK/prs2"
printf '{"exclude":["acme/excluded"]}' > "$WORK/exclude-config.json"

scan_excl() {
    PATH="$WORK/bin2:$PATH" DEPENDABOT_TRIAGE_CONFIG="$WORK/exclude-config.json" "$SCAN"
}

count_excl_is() { [ "$(scan_excl | jq '.prs | length')" = "$1" ]; }
has_repo() { scan_excl | jq -e --arg r "$1" '.prs | map(.repo) | index($r)' > /dev/null; }

check "discover() no-arg path includes the non-excluded repo's PR" \
    has_repo acme/included
check_not "discover() no-arg path drops the excluded repo's PR entirely" \
    has_repo acme/excluded
check "discover() no-arg path yields exactly the one non-excluded PR" \
    count_excl_is 1


# --- discovery: security alerts and coverage --------------------------------------------------
# The fake gh answers `gh api repos/<o>/<n>/<kind>/alerts...` from <alerts-dir>/<o>_<n>.<kind>.json
# (several arrays back to back stand for pages) or, when <o>_<n>.<kind>.error exists, prints it and
# exits 1 the way `gh api` does on an HTTP error.
mkdir -p "$WORK/bin3" "$WORK/prs3" "$WORK/alerts3"
printf '%s' '[{"nameWithOwner":"acme/webapp"},{"nameWithOwner":"acme/private"},
  {"nameWithOwner":"acme/fresh"},{"nameWithOwner":"acme/broken"},
  {"nameWithOwner":"acme/excluded"}]' > "$WORK/repos3.json"
A3="$WORK/alerts3"
# webapp: Dependabot alerts across two pages, one code-scanning alert, secret scanning empty.
{ jq -c '.' "$AF/dependabot-nopr.json"; jq -c '.' "$AF/dependabot-nofix.json"; } > "$A3/acme_webapp.dependabot.json"
cp "$AF/code-scanning.json" "$A3/acme_webapp.code-scanning.json"
# private: every source unavailable, as on a private personal repo.
printf '%s' '{"message":"Dependabot alerts are disabled for this repository.","status":"403"}' > "$A3/acme_private.dependabot.error"
printf '%s' '{"message":"Advanced Security must be enabled for this repository to use code scanning.","status":"403"}' > "$A3/acme_private.code-scanning.error"
printf '%s' '{"message":"Secret scanning is disabled on this repository.","status":"404"}' > "$A3/acme_private.secret-scanning.error"
# fresh: code scanning on but never analysed.
printf '%s' '{"message":"no analysis found","status":"404"}' > "$A3/acme_fresh.code-scanning.error"
# broken: an unexpected server error on code scanning; its Dependabot alerts must still report.
printf '%s' '{"message":"Server Error","status":"500"}' > "$A3/acme_broken.code-scanning.error"
jq '.[0].number = 21' "$AF/dependabot-nopr.json" > "$A3/acme_broken.dependabot.json"
# excluded: has alerts, but config excludes it.
cp "$AF/dependabot-nopr.json" "$A3/acme_excluded.dependabot.json"
cp "$AF/secret.json" "$A3/acme_excluded.secret-scanning.json"
printf '{"exclude":["acme/excluded"]}' > "$WORK/exclude3.json"
make_fake_gh "$WORK/bin3" "$WORK/repos3.json" "$WORK/prs3" "$A3"

scan3() { PATH="$WORK/bin3:$PATH" DEPENDABOT_TRIAGE_CONFIG="$WORK/exclude3.json" "$SCAN" 2> "$WORK/scan3.err"; }
SCAN3="$(scan3)"
q3() { printf '%s' "$SCAN3" | jq -e "$1" > /dev/null; }
cov_is() { q3 ".coverage[] | select(.repo == \"acme/$1\") | .$2 == \"$3\""; }

check "no-arg output has all six sections" \
    q3 'has("prs") and has("dependabot_alerts") and has("code_scanning_alerts") and has("secret_scanning_alerts") and has("coverage") and has("withdrawn_alerts")'
check "two pages of alerts merge into one list" \
    q3 '[.dependabot_alerts[] | select(.repo == "acme/webapp")] | length == 2'
check "alerts are tagged with their repo and classified" \
    q3 '[.dependabot_alerts[] | select(.repo == "acme/webapp") | .verdict] | sort == ["NO_FIX","NO_PR"]'
check "code-scanning alerts come through"           q3 '[.code_scanning_alerts[] | select(.repo == "acme/webapp")] | length == 1'
check "a working source is coverage on"              cov_is webapp code_scanning on
check "disabled Dependabot alerts map to coverage off" cov_is private dependabot_alerts off
check "code scanning without GHAS maps to off"       cov_is private code_scanning off
check "disabled secret scanning maps to off"         cov_is private secret_scanning off
check "no analysis maps to no_analysis"              cov_is fresh code_scanning no_analysis
check "an unexpected API error warns on stderr"      grep -q 'dependabot-triage: WARNING:.*acme/broken' "$WORK/scan3.err"
check "the broken repo's other sources still report" q3 '[.dependabot_alerts[] | select(.repo == "acme/broken")] | length == 1'
check_not "disabled and unanalysed sources do not warn" grep -qE 'private|fresh' "$WORK/scan3.err"
check_not "excluded repo has alerts or a coverage entry" \
    q3 '([.dependabot_alerts[], .secret_scanning_alerts[], .coverage[]] | map(.repo) | index("acme/excluded")) != null'

all_off_is_quiet() {
    mkdir -p "$WORK/bin4"
    printf '[{"nameWithOwner":"acme/private"}]' > "$WORK/repos4.json"
    make_fake_gh "$WORK/bin4" "$WORK/repos4.json" "$WORK/prs3" "$A3"
    local out err
    out="$(PATH="$WORK/bin4:$PATH" "$SCAN" 2> "$WORK/scan4.err")"
    err="$(cat "$WORK/scan4.err")"
    [ -z "$err" ] || { printf '       (stderr: %s)\n' "$err" >&2; return 1; }
    printf '%s' "$out" | jq -e '(.dependabot_alerts + .code_scanning_alerts + .secret_scanning_alerts) == []
        and (.coverage | length) == 1' > /dev/null
}
check "all sources off: no stderr, zero alerts, one coverage entry" all_off_is_quiet
check_not "scan.sh never calls gh api with a write flag" \
    grep -qE 'gh api[^|]*(-X|--method|-f |-F |--input)' "$SCAN"

# --- discovery: withdrawn Dependabot alerts --------------------------------------------------
# GitHub withdraws an alert when its advisory is revised or withdrawn. The alert drops out of every
# listing (any state), so a dismissal recorded on it vanishes with no trace, and a revised advisory
# opens a NEW alert on the next push. Alert numbers are sequential per repo: a gap in the listing is
# probed with a single-alert GET, and a 410 "withdrawn" is reported — never silently skipped.
mkdir -p "$WORK/bin7" "$WORK/alerts7"
A7="$WORK/alerts7"
printf '%s' '[{"nameWithOwner":"acme/revised"},{"nameWithOwner":"acme/odd"},{"nameWithOwner":"acme/bare"}]' > "$WORK/repos7.json"
# revised: #1 fixed, #2 withdrawn (gap), #3 open.
jq -c '[(.[0] | .number = 1 | .state = "fixed"), (.[0] | .number = 3)]' "$AF/dependabot-nopr.json" \
    > "$A7/acme_revised.dependabot.json"
printf '%s' '{"message":"Alert number 2 has been withdrawn","status":"410"}' > "$A7/acme_revised.dependabot.2.error"
# revised: #4 and #5 withdrawn ABOVE the highest listed number — no gap reveals them (videokit, Nov 2026).
for n in 4 5; do printf '{"message":"Alert number %s has been withdrawn","status":"410"}' "$n" > "$A7/acme_revised.dependabot.$n.error"; done
# bare: no alert listed at all, yet #1 was withdrawn.
printf '%s' '[]' > "$A7/acme_bare.dependabot.json"
printf '%s' '{"message":"Alert number 1 has been withdrawn","status":"410"}' > "$A7/acme_bare.dependabot.1.error"
# odd: #1 missing from the listing, and probing it fails with a server error.
jq -c '[.[0] | .number = 2]' "$AF/dependabot-nopr.json" > "$A7/acme_odd.dependabot.json"
printf '%s' '{"message":"Server Error","status":"500"}' > "$A7/acme_odd.dependabot.1.error"
make_fake_gh "$WORK/bin7" "$WORK/repos7.json" "$WORK/prs3" "$A7"
SCAN7="$(PATH="$WORK/bin7:$PATH" "$SCAN" 2> "$WORK/scan7.err")"
q7() { printf '%s' "$SCAN7" | jq -e "$1" > /dev/null; }

check "output has a withdrawn_alerts section"          q7 'has("withdrawn_alerts")'
check "a gap answering 410 is reported as withdrawn" \
    q7 '.withdrawn_alerts | index({repo:"acme/revised", number:2,
          url:"https://github.com/acme/revised/security/dependabot/2"}) != null'
check "withdrawn alerts above the highest listed number are found" \
    q7 '[.withdrawn_alerts[] | select(.repo == "acme/revised") | .number] == [2,4,5]'
check "a repo with no listed alerts is probed from #1" \
    q7 '[.withdrawn_alerts[] | select(.repo == "acme/bare") | .number] == [1]'
check "nothing else is reported withdrawn"             q7 '.withdrawn_alerts | length == 4'
check "only open alerts are classified"                q7 '[.dependabot_alerts[] | select(.repo == "acme/revised") | .number] == [3]'
check "a gap failing otherwise warns on stderr"        grep -q 'dependabot-triage: WARNING:.*acme/odd#1' "$WORK/scan7.err"
check_not "a withdrawn alert is not a warning"         grep -q 'revised' "$WORK/scan7.err"
check "gaps answering 404 are neither withdrawn nor warned" \
    q3 '[.withdrawn_alerts[] | select(.repo == "acme/webapp")] == []'
check_not "webapp's 404 gaps stay off stderr"           grep -q 'webapp' "$WORK/scan3.err"

# --- discovery: volume and secret hygiene ---------------------------------------------------
# Alert JSON grows with the account. Linux caps one argv string at 128 KiB, so nothing that grows
# with input may travel as a command-line argument — 40 alerts of ~5 KB each must still scan.
volume_scan_survives() {
    mkdir -p "$WORK/bin5" "$WORK/alerts5"
    printf '[{"nameWithOwner":"acme/big"}]' > "$WORK/repos5.json"
    jq --arg pad "$(head -c 5000 /dev/zero | tr '\0' x)" \
        '[range(1; 41) as $i | .[0] | .number = $i | .security_advisory.description = $pad]' \
        "$AF/dependabot-nopr.json" > "$WORK/alerts5/acme_big.dependabot.json"
    make_fake_gh "$WORK/bin5" "$WORK/repos5.json" "$WORK/prs3" "$WORK/alerts5"
    local out
    out="$(PATH="$WORK/bin5:$PATH" "$SCAN" 2> "$WORK/scan5.err")" || { cat "$WORK/scan5.err" >&2; return 1; }
    printf '%s' "$out" | jq -e '(.dependabot_alerts | length) == 40 and has("prs")' > /dev/null
}
check "40 large alerts scan without hitting the argument limit" volume_scan_survives

# The secret value must never reach any process's argv (world-readable via ps or /proc/*/cmdline),
# not only stay out of stdout. A wrapping jq logs every argv it is given.
secret_never_in_argv() {
    mkdir -p "$WORK/bin6"
    local realjq; realjq="$(command -v jq)"
    printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s"\nexec "%s" "$@"\n' "$WORK/jq-argv.log" "$realjq" > "$WORK/bin6/jq"
    chmod +x "$WORK/bin6/jq"
    printf '[{"nameWithOwner":"acme/leaky"}]' > "$WORK/repos6.json"
    mkdir -p "$WORK/alerts6"
    cp "$AF/secret.json" "$WORK/alerts6/acme_leaky.secret-scanning.json"
    make_fake_gh "$WORK/bin6" "$WORK/repos6.json" "$WORK/prs3" "$WORK/alerts6"
    : > "$WORK/jq-argv.log"
    PATH="$WORK/bin6:$PATH" "$SCAN" > /dev/null 2>&1
    [ -s "$WORK/jq-argv.log" ] || { echo "       (jq wrapper never ran)" >&2; return 1; }
    ! grep -qF FAKE-SECRET-VALUE "$WORK/jq-argv.log"
}
check "the secret value never appears in any jq argv" secret_never_in_argv

# --- hermeticity ------------------------------------------------------------------------------
# The suite must not read the developer's real config: a ~/.config/dependabot-triage/config.json
# with `require_checks: true` once turned "no checks configured merges by default" red on the one
# machine that runs the plugin for real, while CI (which has no config) stayed green.
hostile_home_does_not_leak() {
    local home="$WORK/hostile-home"
    mkdir -p "$home/.config/dependabot-triage"
    printf '{"defaults":{"require_checks":true,"automerge":[]}}' > "$home/.config/dependabot-triage/config.json"
    local got; got="$(HOME="$home" verdict_of no-checks)"
    [ "$got" = "SAFE" ] || { printf '       (a config under HOME leaked in: got %s)\n' "$got" >&2; return 1; }
}
check "a config under HOME never reaches the suite" hostile_home_does_not_leak

finish
