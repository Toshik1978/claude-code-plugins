#!/usr/bin/env bash
# Report what changed in obra/superpowers since the commit this fork is synced
# to, and which of those files the fork has modified.
#
# Backporting used to start with an archaeology problem: nothing recorded which
# upstream commit the vendored copy came from, so the base had to be recovered
# by matching blob hashes. plugins/superpowers/.upstream.json records it now,
# and this script turns it into the three lists a backport actually needs:
#
#   TAKE       upstream changed it, the fork has not touched it -> copy as-is
#   RECONCILE  both changed it -> take upstream, re-apply the fork's edit
#   UNCHANGED  the fork's own divergence, untouched upstream this cycle
#
# It also cross-checks .upstream.json's "divergent" map against reality, so the
# map cannot silently rot: a file that diverges without a documented reason, or
# a documented file that no longer diverges, is reported.
#
# Usage: scripts/superpowers-upstream.sh [--plugin NAME]
# Env:   UPSTREAM_CLONE=/path/to/clone   reuse an existing clone (also the
#                                        test seam) instead of cloning fresh
set -euo pipefail

# Every list here is sorted and then fed to comm, which requires both inputs to
# share one collation order. Pin it so a developer's locale cannot desync them.
export LC_ALL=C

plugin=superpowers
plugin_dir=""
while [ $# -gt 0 ]; do
  case "$1" in
    --plugin) plugin=${2:?--plugin needs a value}; shift 2 ;;
    # Point at a vendored tree outside plugins/ — the seam the test suite uses
    # to drive this script against throwaway fixtures.
    --plugin-dir) plugin_dir=${2:?--plugin-dir needs a value}; shift 2 ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

command -v jq > /dev/null 2>&1 || { echo "jq is required" >&2; exit 1; }

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
PLUGIN_DIR=${plugin_dir:-"$REPO_ROOT/plugins/$plugin"}
MANIFEST="$PLUGIN_DIR/.upstream.json"
[ -r "$MANIFEST" ] || { echo "no upstream manifest: $MANIFEST" >&2; exit 1; }

url=$(jq -r '.repo' "$MANIFEST")
base=$(jq -r '.commit' "$MANIFEST")
tag=$(jq -r '.tag' "$MANIFEST")
synced=$(jq -r '.synced' "$MANIFEST")
# No mapfile: macOS ships bash 3.2 and this must run there as well as in CI.
vendored=()
while IFS= read -r _p; do vendored+=("$_p"); done < <(jq -r '.vendored[]' "$MANIFEST")

# Reuse a clone when given one; otherwise cache under the system temp dir so
# repeated runs are cheap.
clone=${UPSTREAM_CLONE:-"${TMPDIR:-/tmp}/superpowers-upstream-$(basename "$plugin")"}
if [ -d "$clone/.git" ]; then
  git -C "$clone" fetch --quiet --tags origin 2>/dev/null || true
else
  echo "cloning $url -> $clone" >&2
  git clone --quiet "$url" "$clone"
fi

up() { git -C "$clone" "$@"; }

up cat-file -e "${base}^{commit}" 2>/dev/null || {
  echo "recorded base commit $base is not in $clone" >&2
  exit 1
}

head=$(up rev-parse HEAD)
head_desc=$(up log -1 --format='%h %ad %s' --date=short HEAD)
behind=$(up rev-list --count "$base..HEAD")

echo "fork:     $PLUGIN_DIR"
echo "base:     $tag ($base) synced $synced"
echo "upstream: $head_desc"
echo "behind:   $behind commit(s)"
echo

if [ "$behind" -eq 0 ] && [ "$base" = "$head" ]; then
  echo "Up to date with upstream."
fi

# Files upstream changed since the recorded base, restricted to vendored paths.
changed=$(up diff --name-only "$base..HEAD" -- "${vendored[@]}" | sort)

# Files this fork has modified relative to the recorded base. Computed from the
# trees themselves, so it stays true no matter how the fork's own history looks.
divergent=$(
  for path in "${vendored[@]}"; do
    if [ -d "$PLUGIN_DIR/$path" ]; then
      ( cd "$PLUGIN_DIR" && find "$path" -type f )
    elif [ -f "$PLUGIN_DIR/$path" ]; then
      echo "$path"
    fi
  done | sort | while IFS= read -r f; do
    ours=$(git -C "$PLUGIN_DIR" hash-object "$PLUGIN_DIR/$f")
    theirs=$(up rev-parse "$base:$f" 2>/dev/null) || theirs="ABSENT"
    # An `if` with no else yields 0 on a false test, so the loop — and this
    # command substitution — cannot inherit a failing status from the last
    # file simply because that file matched upstream.
    if [ "$ours" != "$theirs" ]; then echo "$f"; fi
  done
)

section() {
  local title="$1" body="$2"
  echo "## $title"
  if [ -z "$body" ]; then
    echo "  (none)"
  else
    printf '%s\n' "$body" | sed 's/^/  /'
  fi
  echo
}

if [ -n "$changed" ]; then
  section "TAKE — upstream changed, fork untouched" \
    "$(comm -23 <(printf '%s\n' "$changed") <(printf '%s\n' "$divergent"))"
  section "RECONCILE — changed on both sides" \
    "$(comm -12 <(printf '%s\n' "$changed") <(printf '%s\n' "$divergent"))"
fi

section "UNCHANGED — fork divergence upstream did not touch" \
  "$(comm -13 <(printf '%s\n' "$changed") <(printf '%s\n' "$divergent"))"

# Keep the manifest honest.
documented=$(jq -r '.divergent | keys[]' "$MANIFEST" | sort)
undocumented=$(comm -23 <(printf '%s\n' "$divergent") <(printf '%s\n' "$documented"))
stale=$(comm -13 <(printf '%s\n' "$divergent") <(printf '%s\n' "$documented"))

status=0
if [ -n "$undocumented" ]; then
  echo "WARNING: divergent but undocumented in .upstream.json 'divergent':"
  printf '%s\n' "$undocumented" | sed 's/^/  /'
  echo
  status=1
fi
if [ -n "$stale" ]; then
  echo "WARNING: documented as divergent but identical to upstream — drop these entries:"
  printf '%s\n' "$stale" | sed 's/^/  /'
  echo
  status=1
fi

exit "$status"
