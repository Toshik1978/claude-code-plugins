#!/usr/bin/env bash
#
# Runs every test suite: each plugin's shell suites (plugins/<name>/tests/*.test.sh), the repo-level
# ones for maintainer tooling (tests/*.test.sh), and, for each plugin that ships a mod (a hooks
# module named under "modules" in hooks/hooks.json), `claude plugin validate` and then its *.test.ts
# under `claude plugin test`.
# Exits non-zero if any suite fails, or if a mod's suite cannot run because `claude` is missing.
# Run from anywhere: ./test.sh

set -u

ROOT="$(cd "$(dirname "$0")" && pwd)"

suites="$(find "$ROOT/plugins" "$ROOT/tests" -type f -name '*.test.sh' 2>/dev/null | sort)"
mods="$(grep -l '"modules"' "$ROOT"/plugins/*/hooks/hooks.json 2>/dev/null | sort)"
if [ -z "$suites" ] && [ -z "$mods" ]; then
    echo "No test suites found (plugins/*/tests/*.test.sh, tests/*.test.sh, mods)."
    exit 0
fi

failed=0
while IFS= read -r suite; do
    [ -n "$suite" ] || continue
    echo "== ${suite#"$ROOT"/} =="
    bash "$suite" || failed=$((failed + 1))
    echo
done <<< "$suites"

while IFS= read -r hooks; do
    [ -n "$hooks" ] || continue
    plugin="$(dirname "$(dirname "$hooks")")"
    echo "== ${plugin#"$ROOT"/} (claude plugin test) =="
    if ! command -v claude > /dev/null 2>&1; then
        echo "  FAIL claude is not installed, so this mod's suite cannot run"
        failed=$((failed + 1))
    else
        { claude plugin validate "$plugin" && claude plugin test "$plugin"; } || failed=$((failed + 1))
    fi
    echo
done <<< "$mods"

if [ "$failed" -eq 0 ]; then
    echo "ALL SUITES PASSED"
else
    echo "$failed SUITE(S) FAILED"
fi
[ "$failed" -eq 0 ]
