#!/usr/bin/env bash
#
# Behaviour suite for scripts/superpowers-upstream.sh — the tool that tells a
# backport which upstream changes are safe to copy and which collide with the
# fork's own edits. Hermetic: it builds a throwaway "upstream" git repo and a
# throwaway vendored tree, so it never clones obra/superpowers and never reads
# the real plugin. Runs identically on Linux and macOS.

set -u

TEST_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$TEST_DIR/.." && pwd)"
. "$REPO_ROOT/tests/helpers.sh"

SCRIPT="$REPO_ROOT/scripts/superpowers-upstream.sh"

WORK="$(mktemp -d)"
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT

# --- fixtures -----------------------------------------------------------------
# An "upstream" with two releases. Between them it changes three skills:
#   untouched.md  -> the fork never edited it        (expect TAKE)
#   shared.md     -> the fork also edited it         (expect RECONCILE)
# and leaves forked-only.md alone, which the fork did edit (expect UNCHANGED).
UP="$WORK/upstream"
mkdir -p "$UP/skills"
git -C "$UP" init -q
git -C "$UP" config user.email t@example.com
git -C "$UP" config user.name Test

printf 'v1 untouched\n' > "$UP/skills/untouched.md"
printf 'v1 shared\n'    > "$UP/skills/shared.md"
printf 'v1 forkedonly\n' > "$UP/skills/forked-only.md"
git -C "$UP" add -A && git -C "$UP" commit -q -m "base release"
BASE="$(git -C "$UP" rev-parse HEAD)"

printf 'v2 untouched\n' > "$UP/skills/untouched.md"
printf 'v2 shared\n'    > "$UP/skills/shared.md"
git -C "$UP" add -A && git -C "$UP" commit -q -m "second release"

# The vendored tree: forked at BASE, with local edits to shared.md and
# forked-only.md.
VEND="$WORK/vendored"
mkdir -p "$VEND/skills"
printf 'v1 untouched\n'      > "$VEND/skills/untouched.md"
printf 'v1 shared + fork\n'  > "$VEND/skills/shared.md"
printf 'v1 forkedonly+fork\n' > "$VEND/skills/forked-only.md"

manifest() {
  # $1 = the "divergent" object, so a test can make the map lie on purpose.
  cat > "$VEND/.upstream.json" <<EOF
{
  "repo": "file://$UP",
  "tag": "vtest",
  "commit": "$BASE",
  "synced": "2026-01-01",
  "vendored": ["skills"],
  "divergent": $1
}
EOF
}
HONEST='{"skills/shared.md": "fork edit", "skills/forked-only.md": "fork edit"}'
manifest "$HONEST"

run() { UPSTREAM_CLONE="$UP" "$SCRIPT" --plugin-dir "$VEND" 2>&1; }

# Extract the indented entries under a "## <name>" heading.
section_of() {
  run | awk -v want="## $1" '
    $0 == want { grab = 1; next }
    grab && /^## / { exit }
    grab && /^  / { sub(/^  /, ""); print }
  '
}

# --- assertions ---------------------------------------------------------------
reports_behind_count() { run | grep -q "^behind:   1 commit"; }

take_lists_untouched()   { [ "$(section_of 'TAKE — upstream changed, fork untouched')" = "skills/untouched.md" ]; }
reconcile_lists_shared() { [ "$(section_of 'RECONCILE — changed on both sides')" = "skills/shared.md" ]; }
unchanged_lists_forked() { [ "$(section_of 'UNCHANGED — fork divergence upstream did not touch')" = "skills/forked-only.md" ]; }

# A file the fork edited must never be advertised as safe to copy over.
take_excludes_fork_edits() {
  ! section_of 'TAKE — upstream changed, fork untouched' | grep -q 'shared.md\|forked-only.md'
}

honest_manifest_exits_clean() { manifest "$HONEST"; UPSTREAM_CLONE="$UP" "$SCRIPT" --plugin-dir "$VEND" > /dev/null 2>&1; }

undocumented_divergence_warns() {
  manifest '{"skills/shared.md": "fork edit"}'   # forked-only.md omitted
  local out; out="$(run)"
  printf '%s' "$out" | grep -q "divergent but undocumented" &&
    printf '%s' "$out" | grep -q "forked-only.md"
}
undocumented_divergence_fails() {
  manifest '{"skills/shared.md": "fork edit"}'
  UPSTREAM_CLONE="$UP" "$SCRIPT" --plugin-dir "$VEND" > /dev/null 2>&1
}

stale_manifest_entry_warns() {
  manifest '{"skills/shared.md": "x", "skills/forked-only.md": "x", "skills/untouched.md": "not actually divergent"}'
  run | grep -q "documented as divergent but identical to upstream"
}

check     "reports how many commits upstream is ahead"      reports_behind_count
check     "TAKE lists the file only upstream changed"       take_lists_untouched
check     "RECONCILE lists the file both sides changed"     reconcile_lists_shared
check     "UNCHANGED lists fork-only divergence"            unchanged_lists_forked
check     "TAKE never includes a file the fork edited"      take_excludes_fork_edits
check     "an honest manifest exits 0"                      honest_manifest_exits_clean
check     "undocumented divergence is reported"             undocumented_divergence_warns
check_not "undocumented divergence fails the run"           undocumented_divergence_fails
check     "a stale manifest entry is reported"              stale_manifest_entry_warns

manifest "$HONEST"
finish
