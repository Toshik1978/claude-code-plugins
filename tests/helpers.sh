# Shared helpers for plugin shell-script test suites. Source this from a *.test.sh file:
#
#   . "$REPO_ROOT/tests/helpers.sh"
#   check "does a thing" some_predicate arg
#   check_not "does not do a thing" some_predicate arg
#   finish   # prints the summary and sets the suite's exit status
#
# A "predicate" is any command (incl. a shell function) whose exit status is the assertion:
# 0 = pass. Command substitutions in arguments are evaluated at call time, as usual.

set -u

_PASS=0
_FAIL=0

# check <description> <command...> : PASS when the command succeeds (exit 0).
check() {
    local desc="$1"; shift
    if "$@"; then
        printf '  ok   %s\n' "$desc"
        _PASS=$((_PASS + 1))
    else
        printf '  FAIL %s\n' "$desc"
        _FAIL=$((_FAIL + 1))
    fi
}

# check_not <description> <command...> : PASS when the command fails (non-zero exit).
check_not() {
    local desc="$1"; shift
    if "$@"; then
        printf '  FAIL %s\n' "$desc"
        _FAIL=$((_FAIL + 1))
    else
        printf '  ok   %s\n' "$desc"
        _PASS=$((_PASS + 1))
    fi
}

# wait_for <command...> : poll a predicate for up to ~3s, succeeding as soon as it does. Use it
# to assert on work a script kicks off asynchronously — the state is expected to arrive, just
# not necessarily by the time the script returns. Fails (non-zero) if it never arrives.
wait_for() {
    local i
    for i in $(seq 1 30); do
        "$@" && return 0
        sleep 0.1
    done
    return 1
}

# returns_within <max_seconds> <command...> : PASS when the command returns in under <max_seconds>.
# Uses bash's integer $SECONDS, so keep the margin between the expected and asserted durations
# wide (a 3s stall asserted against a 2s bound) — a one-second granularity error must not flip it.
returns_within() {
    local max="$1"; shift
    local start=$SECONDS
    "$@"
    [ $((SECONDS - start)) -lt "$max" ]
}

# finish : print the per-suite summary and return success only if nothing failed.
finish() {
    printf '  --- %d passed, %d failed ---\n' "$_PASS" "$_FAIL"
    [ "$_FAIL" -eq 0 ]
}

# make_fake_gh <dir> <repos-json> <prs-dir> : install a stand-in `gh` into <dir> so discovery
# tests are hermetic — no network, no auth, no real GitHub account touched. It answers the three
# queries scan.sh's two-step discovery makes, each backed by <prs-dir>/<owner__name>.json (a JSON
# array of full PR objects) or `[]` if that file is absent:
#   gh repo list ...                          -> the contents of <repos-json>
#   gh pr list --repo R ... --json number     -> that repo's PR objects, mapped to {number} only
#   gh pr view N --repo R --json ...          -> the one PR object from that repo whose
#                                                 .number == N (empty output if none matches)
# With an optional 4th argument <alerts-dir>, it also answers the alert reads:
#   gh api [flags] repos/O/N/<kind>/alerts?... -> if <alerts-dir>/O_N.<kind>.error exists, its contents
#                                                 on stdout and exit 1 (as `gh api` does on an HTTP
#                                                 error); else O_N.<kind>.json (several arrays back
#                                                 to back stand for pages); else `[]`. <kind> is
#                                                 dependabot, code-scanning or secret-scanning.
#   gh api repos/O/N/<kind>/alerts/<n>        -> O_N.<kind>.<n>.error (stdout, exit 1), else
#                                                 O_N.<kind>.<n>.json, else a 404 body and exit 1.
make_fake_gh() {
    local dir="$1" repos="$2" prs="$3" alerts="${4:-}"
    mkdir -p "$dir"
    cat > "$dir/gh" <<EOF
#!/usr/bin/env bash
set -u
REPOS_JSON="$repos"
PRS_DIR="$prs"
ALERTS_DIR="$alerts"
EOF
    cat >> "$dir/gh" <<'EOF'
case "${1:-}" in
  repo)
    cat "$REPOS_JSON"
    ;;
  api)
    path=""
    for a in "$@"; do case "$a" in repos/*) path="${a%%\?*}" ;; esac; done
    rest="${path#repos/}"; owner="${rest%%/*}"; rest="${rest#*/}"; name="${rest%%/*}"; rest="${rest#*/}"
    kind="${rest%%/*}"
    base="$ALERTS_DIR/${owner}_${name}.${kind}"
    one="${rest#"$kind"/alerts/}"
    if [ "$one" != "$rest" ] && [ -n "$one" ]; then     # a single alert: repos/O/N/<kind>/alerts/<n>
      if [ -n "$ALERTS_DIR" ] && [ -r "$base.$one.error" ]; then cat "$base.$one.error"; exit 1; fi
      if [ -n "$ALERTS_DIR" ] && [ -r "$base.$one.json" ]; then cat "$base.$one.json"; exit 0; fi
      printf '{"message":"Not Found","status":"404"}'; exit 1
    fi
    if [ -n "$ALERTS_DIR" ] && [ -r "$base.error" ]; then cat "$base.error"; exit 1; fi
    if [ -n "$ALERTS_DIR" ] && [ -r "$base.json" ]; then cat "$base.json"; else printf '[]'; fi
    ;;
  pr)
    sub="${2:-}"
    shift 2 2>/dev/null || shift $#
    repo=""
    number=""
    # Every flag this fake needs to understand (--repo, --state, --author, --limit, --json)
    # takes a value; the one bare positional argument `pr view` gets is the PR number.
    while [ $# -gt 0 ]; do
      case "$1" in
        --repo) repo="$2"; shift 2 ;;
        --*) shift 2 ;;
        *) number="$1"; shift ;;
      esac
    done
    f="$PRS_DIR/$(printf '%s' "$repo" | tr '/' '_').json"
    case "$sub" in
      list)
        if [ -r "$f" ]; then jq -c 'map({number})' "$f"; else printf '[]'; fi
        ;;
      view)
        if [ -r "$f" ]; then
          jq -c --argjson n "$number" '.[] | select(.number == $n)' "$f"
        fi
        ;;
      *)
        printf '[]'
        ;;
    esac
    ;;
  *)
    printf '[]'
    ;;
esac
EOF
    chmod +x "$dir/gh"
}

# make_fake_br <dir> <issues-dir> : install a stand-in `br` into <dir> so suites that exercise
# beads-calling scripts are hermetic — CI has no beads installed. Backing store is one file per
# issue at <issues-dir>/<id>.json, each holding a JSON array of one object, exactly the shape
# real `br show --json` returns. It answers the calls the plugin's scripts make:
#   br show <id> [--json]              -> that issue's JSON, or exit 3 if unknown
#   br update <id> --design=V ...      -> (narrates two lines on stderr, as the real tool does) merges --design / --notes / --acceptance-criteria,
#                                          accepting either the `--flag value` or `--flag=value`
#                                          form (real `br` accepts both; callers must use the
#                                          `=` form for free-text values, since a value beginning
#                                          with `-` makes the space form parse as another flag)
#   br close <id> --reason R           -> mirrors the real tool: prints a confirmation
#                                          line to stdout, exit 0, and sets .status to
#                                          "closed" in the store when the issue exists.
#                                          An issue already "closed" in the store is
#                                          refused with exit 3, exactly as the real tool
#                                          does ("already closed" / "Nothing to do").
#   br list [--status S] [-a] --json   -> {"issues":[...]} over the store. Mirrors the
#                                          real tool's filtering: with no flags, every
#                                          issue whose .status is not "closed" — so
#                                          "in_progress" and "blocked" are included;
#                                          with --status S, only issues whose status
#                                          equals S; with -a/--all, everything. An
#                                          issue with no .status counts as open
#   br comments add <id> <text>        -> exit 0, prints "Comment added to <id>", and appends <text> as one
#                                          line to <issues-dir>/<id>.comments — unless
#                                          <issues-dir>/.fail-comments exists, in which case
#                                          it errors and exits 1 without appending — a
#                                          sentinel a suite can touch/rm to drive the
#                                          provenance-comment-failed path hermetically
#   br label remove <id> <label>       -> drops the label, unless <issues-dir>/.fail-label
#                                          exists, in which case it errors and exits 1
#   br sync [...]                      -> no-op (prints "Nothing to export ..."), exit 0, unless <issues-dir>/.fail-sync
#                                          exists, in which case it errors and exits 1 —
#                                          a sentinel a suite can touch/rm to drive the
#                                          post-close sync-failure path hermetically
#   br create [TITLE] --type T [--parent P] [--silent] [--external-ref R]
#             [--description=D] [--acceptance-criteria=A]
#                                      -> writes a new open issue and prints its id:
#                                          <P>.<n> under a parent, else fk-<n>. A
#                                          duplicate external_ref is refused with
#                                          exit 7, and an empty title or one over 500
#                                          characters with exit 4, exactly as the real
#                                          tool does. When <issues-dir>/.fail-create
#                                          holds the external ref, it fails with exit 1
#   br label add|remove <id> <label>   -> edits .labels
#   br dep add <from> <to>             -> appends <to> to <from>'s .deps; an edge
#                                          that exists already is left as it is,
#                                          exit 0, as the real tool does ("Dependency
#                                          already exists"); exits 1 when
#                                          <issues-dir>/.fail-dep exists
#   br list also filters --type/-t T (.issue_type) and --label/-l L (.labels)
# Every invocation also appends "<cmd> <id>" to <issues-dir>/.calls.log, so a
# caller can assert a call count (e.g. exactly one `update` per issue) —
# nothing else here observes how many times it was invoked.
make_fake_br() {
    local dir="$1" issues="$2"
    mkdir -p "$dir" "$issues"
    cat > "$dir/br" <<EOF
#!/usr/bin/env bash
set -u
ISSUES_DIR="$issues"
EOF
    cat >> "$dir/br" <<'EOF'
cmd="${1:-}"; [ $# -gt 0 ] && shift
printf '%s %s\n' "$cmd" "${1:-}" >> "$ISSUES_DIR/.calls.log"
case "$cmd" in
  show)
    id="${1:-}"
    f="$ISSUES_DIR/$id.json"
    if [ ! -r "$f" ]; then echo "Error: Issue not found: $id" >&2; exit 3; fi
    cat "$f"
    ;;
  update)
    id="${1:-}"; [ $# -gt 0 ] && shift
    f="$ISSUES_DIR/$id.json"
    if [ ! -r "$f" ]; then echo "Error: Issue not found: $id" >&2; exit 3; fi
    while [ $# -gt 0 ]; do
      case "$1" in
        --design)              jq --arg v "$2" '.[0].design = $v'              "$f" > "$f.t" && mv "$f.t" "$f"; shift 2 ;;
        --notes)               jq --arg v "$2" '.[0].notes = $v'               "$f" > "$f.t" && mv "$f.t" "$f"; shift 2 ;;
        --acceptance-criteria) jq --arg v "$2" '.[0].acceptance_criteria = $v' "$f" > "$f.t" && mv "$f.t" "$f"; shift 2 ;;
        --design=*)              jq --arg v "${1#--design=}"              '.[0].design = $v'              "$f" > "$f.t" && mv "$f.t" "$f"; shift ;;
        --notes=*)               jq --arg v "${1#--notes=}"               '.[0].notes = $v'               "$f" > "$f.t" && mv "$f.t" "$f"; shift ;;
        --acceptance-criteria=*) jq --arg v "${1#--acceptance-criteria=}" '.[0].acceptance_criteria = $v' "$f" > "$f.t" && mv "$f.t" "$f"; shift ;;
        *) shift ;;
      esac
    done
    # The real tool narrates an update on stderr, two lines; a script that
    # stays quiet on success must swallow it.
    printf 'Updated %s: fixture\n  status: open → in_progress\n' "$id" >&2
    ;;
  close)
    id="${1:-}"
    f="$ISSUES_DIR/$id.json"
    # Closing an id the suite never wrote to the store is normal — the
    # close-task block does it — so a missing file is success, not an error.
    if [ -r "$f" ]; then
      if [ "$(jq -r '.[0].status // "open"' "$f")" = "closed" ]; then
        # The real tool refuses a second close with exit 3, which is what makes
        # a caller's re-run observable. A fake that says "closed" again would
        # let a script's re-run path pass without ever running.
        echo "Warning: Skipped $id: already closed" >&2
        echo "Error: Nothing to do: all 1 issue(s) skipped — $id: already closed" >&2
        exit 3
      fi
      jq '.[0].status = "closed"' "$f" > "$f.t" && mv "$f.t" "$f"
    fi
    printf '✓ Closed %s\n' "$id"
    ;;
  list)
    want=""
    all=""
    type=""
    label=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --status) want="${2:-}"; shift 2 ;;
        -a | --all) all=1; shift ;;
        --type | -t) type="${2:-}"; shift 2 ;;
        --label | -l) label="${2:-}"; shift 2 ;;
        *) shift ;;
      esac
    done
    # Mirrors the real `br list`: --status is an equality filter, the default
    # excludes only closed (so in_progress and blocked are listed), and -a
    # includes everything. A store issue with no .status is open: every fixture
    # in the suite that predates this arm is written without the field.
    jq -s --arg want "$want" --arg all "$all" --arg type "$type" --arg label "$label" \
      '{issues: [.[][0] | select(
          (if $want != "" then (.status // "open") == $want
           else $all != "" or (.status // "open") != "closed"
           end)
          and ($type == "" or .issue_type == $type)
          and ($label == "" or ((.labels // []) | index($label)) != null))]}' \
      "$ISSUES_DIR"/*.json 2>/dev/null || echo '{"issues":[]}'
    ;;
  comments)
    sub="${1:-}"; [ $# -gt 0 ] && shift
    if [ "$sub" = "add" ]; then
      id="${1:-}"; text="${2:-}"
      if [ -e "$ISSUES_DIR/.fail-comments" ]; then
        echo "Error: comment failed" >&2
        exit 1
      fi
      printf '%s\n' "$text" >> "$ISSUES_DIR/$id.comments"
      # The real tool confirms on stdout.
      printf 'Comment added to %s\n' "$id"
    fi
    ;;
  sync)
    # A sentinel lets a suite drive the post-close failure paths, which are
    # otherwise unreachable hermetically.
    if [ -e "$ISSUES_DIR/.fail-sync" ]; then
      echo "Error: sync failed" >&2
      exit 1
    fi
    # The real tool reports on stdout even when there is nothing to flush.
    echo "Nothing to export (no dirty issues)"
    ;;
  create)
    title=""; type="task"; parent=""; ext=""; desc=""; acc=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --type | -t) type="$2"; shift 2 ;;
        --type=*) type="${1#--type=}"; shift ;;
        --parent) parent="$2"; shift 2 ;;
        --parent=*) parent="${1#--parent=}"; shift ;;
        --external-ref) ext="$2"; shift 2 ;;
        --external-ref=*) ext="${1#--external-ref=}"; shift ;;
        --description | -d) desc="$2"; shift 2 ;;
        --description=*) desc="${1#--description=}"; shift ;;
        --acceptance-criteria) acc="$2"; shift 2 ;;
        --acceptance-criteria=*) acc="${1#--acceptance-criteria=}"; shift ;;
        -*) shift ;;
        *) title="$1"; shift ;;
      esac
    done
    # Characters, not bytes, as the real tool counts them; jq is locale-independent.
    if [ -n "$ext" ] && [ -r "$ISSUES_DIR/.fail-create" ] && [ "$(cat "$ISSUES_DIR/.fail-create")" = "$ext" ]; then
      echo "Error: create failed" >&2; exit 1
    fi
    tlen="$(jq -rn --arg t "$title" '$t | length')"
    if [ "$tlen" -eq 0 ]; then echo "Error: Validation failed: title: cannot be empty" >&2; exit 4; fi
    if [ "$tlen" -gt 500 ]; then echo "Error: Validation failed: title: exceeds 500 characters" >&2; exit 4; fi
    if [ -n "$ext" ] && jq -e --arg r "$ext" 'select(.[0].external_ref == $r)' "$ISSUES_DIR"/*.json > /dev/null 2>&1; then
      echo "Error: Configuration error: External reference '$ext' already exists" >&2
      exit 7
    fi
    seq="$ISSUES_DIR/.seq${parent:+.$parent}"
    n=$(( $(cat "$seq" 2>/dev/null || echo 0) + 1 ))
    printf '%s' "$n" > "$seq"
    if [ -n "$parent" ]; then id="$parent.$n"; else id="fk-$n"; fi
    jq -n --arg id "$id" --arg t "$title" --arg ty "$type" --arg p "$parent" \
          --arg x "$ext" --arg d "$desc" --arg a "$acc" \
      '[{id: $id, title: $t, issue_type: $ty, status: "open", description: $d,
         acceptance_criteria: $a, labels: [], deps: []}
        + (if $p != "" then {parent: $p} else {} end)
        + (if $x != "" then {external_ref: $x} else {} end)]' > "$ISSUES_DIR/$id.json"
    printf '%s\n' "$id"
    ;;
  label)
    sub="${1:-}"; id="${2:-}"; lab="${3:-}"
    f="$ISSUES_DIR/$id.json"
    if [ ! -r "$f" ]; then echo "Error: Issue not found: $id" >&2; exit 3; fi
    case "$sub" in
      add)    jq --arg l "$lab" '.[0].labels = (((.[0].labels // []) + [$l]) | unique)' "$f" > "$f.t" && mv "$f.t" "$f" ;;
      remove)
        if [ -e "$ISSUES_DIR/.fail-label" ]; then echo "Error: label remove failed" >&2; exit 1; fi
        jq --arg l "$lab" '.[0].labels = ((.[0].labels // []) - [$l])' "$f" > "$f.t" && mv "$f.t" "$f" ;;
    esac
    ;;
  dep)
    sub="${1:-}"; from="${2:-}"; to="${3:-}"
    if [ -e "$ISSUES_DIR/.fail-dep" ]; then echo "Error: dep failed" >&2; exit 1; fi
    f="$ISSUES_DIR/$from.json"
    if [ "$sub" != add ] || [ ! -r "$f" ] || [ ! -r "$ISSUES_DIR/$to.json" ]; then
      echo "Error: Issue not found" >&2; exit 3
    fi
    jq --arg t "$to" '.[0].deps = ((.[0].deps // []) | if index($t) then . else . + [$t] end)' "$f" > "$f.t" && mv "$f.t" "$f"
    ;;
  *) : ;;
esac
EOF
    chmod +x "$dir/br"
}
