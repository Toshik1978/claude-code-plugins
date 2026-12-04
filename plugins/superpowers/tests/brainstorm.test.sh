#!/usr/bin/env bash
#
# Behaviour suite for the superpowers plugin's standalone helper scripts that the
# beads suite doesn't cover: the brainstorming visual-companion server launcher,
# systematic-debugging's find-polluter.sh, and diagnosing-superpowers'
# session-facts key choice. Hermetic: throwaway dirs, a fake `npm` on PATH, and
# only the brainstorm servers this suite starts are stopped (by their own pids).

set -u

TEST_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$TEST_DIR/../../.." && pwd)"
. "$REPO_ROOT/tests/helpers.sh"

PLUGIN_DIR="$REPO_ROOT/plugins/superpowers"
START="$PLUGIN_DIR/skills/brainstorming/scripts/start-server.sh"
STOP="$PLUGIN_DIR/skills/brainstorming/scripts/stop-server.sh"
POLLUTER="$PLUGIN_DIR/skills/systematic-debugging/find-polluter.sh"
SESSION_FACTS="$PLUGIN_DIR/skills/diagnosing-superpowers/scripts/session-facts"

WORK="$(mktemp -d)"
STARTED="$WORK/started"   # session dirs of servers this suite started, one per line
: > "$STARTED"
# Stops only the servers this suite started: those it recorded, plus any whose
# session dir landed under $WORK. Each by the pid in its own session's pid file.
cleanup() {
  local dir pid
  { cat "$STARTED"; find "$WORK" -path '*/state/server.pid' 2>/dev/null | sed 's|/state/server.pid$||'; } |
    sort -u | while IFS= read -r dir; do
      [ -n "$dir" ] || continue
      pid="$(cat "$dir/state/server.pid" 2>/dev/null)"
      bash "$STOP" "$dir" > /dev/null 2>&1
      [ -n "$pid" ] && kill "$pid" 2> /dev/null
      case "$dir" in /tmp/brainstorm-*) rm -rf "$dir" ;; esac
    done
  rm -rf "$WORK"
}
trap cleanup EXIT

# --- brainstorming: start-server.sh -------------------------------------------
# The JSON field of a start-server.sh output line.
field() { printf '%s\n' "$1" | sed -n "s/.*\"$2\":\"\\([^\"]*\\)\".*/\\1/p"; }

# Starts a server with the given args from the given cwd; prints its output and
# records its session dir for cleanup.
start_in() {
  local cwd="$1"; shift
  local out state
  out="$(cd "$cwd" && bash "$START" "$@" 2>&1)"
  state="$(field "$out" state_dir)"
  [ -n "$state" ] && dirname "$state" >> "$STARTED"
  printf '%s\n' "$out"
}

relative_project_dir_starts() {
  mkdir -p "$WORK/proj"
  local out; out="$(start_in "$WORK/proj" --project-dir .)"
  printf '%s\n' "$out" | grep -q '"type":"server-started"' || { printf '       %s\n' "$out"; return 1; }
  case "$(field "$out" screen_dir)" in
    "$WORK/proj/.superpowers/brainstorm/"*) ;;
    *) printf '       screen_dir not under the project: %s\n' "$out"; return 1 ;;
  esac
}
missing_project_dir_is_an_error() {
  local out; out="$(start_in "$WORK" --project-dir "$WORK/nope")"
  printf '%s\n' "$out" | grep -q '"error"' &&
    ! printf '%s\n' "$out" | grep -q 'server-started' && [ ! -e "$WORK/nope" ]
}
tmp_session_dir_is_unpredictable_and_stoppable() {
  local out dir name
  out="$(start_in "$WORK" )"
  dir="$(dirname "$(field "$out" state_dir)")"
  name="$(basename "$dir")"
  case "$dir" in /tmp/brainstorm-*) ;; *) printf '       session dir not under /tmp: %s\n' "$dir"; return 1 ;; esac
  # Not the old pid-epoch name, which an attacker could pre-create.
  ! [[ "$name" =~ ^brainstorm-[0-9]+-[0-9]+$ ]] || { printf '       predictable name: %s\n' "$name"; return 1; }
  [ "$(stat -c %a "$dir" 2>/dev/null || stat -f %Lp "$dir")" = 700 ] || { echo '       session dir is not 0700'; return 1; }
  bash "$STOP" "$dir" | grep -q '"stopped"' && [ ! -e "$dir" ]
}

# The ?key= bootstrap page stores the session key and nothing else: a wrong or
# hostile key is refused (403) and never echoed into the page.
bootstrap_page_reflects_only_the_session_key() {
  local out url key base page bad
  out="$(start_in "$WORK")"
  url="$(field "$out" url)"
  key="${url##*key=}"
  base="${url%%\?*}"
  [ -n "$key" ] || { printf '       no key in url: %s\n' "$out"; return 1; }
  page="$(curl -s "$url")"
  printf '%s\n' "$page" | grep -q "sessionStorage.setItem('brainstorm-session-key', \"$key\")" ||
    { printf '       bootstrap page lacks the key: %s\n' "$page"; return 1; }
  bad="$(curl -s -o /dev/null -w '%{http_code}' "${base}?key=%3C%2Fscript%3E%3Cscript%3Ealert(1)%3C%2Fscript%3E")"
  [ "$bad" = 403 ] || { printf '       hostile key got HTTP %s, not 403\n' "$bad"; return 1; }
  ! curl -s "${base}?key=%3C%2Fscript%3Epwned" | grep -q pwned
}

# bootstrapPage escapes the key it embeds, so even a non-hex BRAINSTORM_TOKEN
# cannot close the inline <script> or inject markup.
bootstrap_page_escapes_the_key() {
  local page
  page="$(node -e 'process.stdout.write(require(process.argv[1]).bootstrapPage(process.argv[2]))' \
    "$PLUGIN_DIR/skills/brainstorming/scripts/server.cjs" '</script><b>pwned</b>')"
  [ "$(printf '%s\n' "$page" | grep -c '</script>')" = 1 ] ||
    { printf '       key closed the script early: %s\n' "$page"; return 1; }
  ! printf '%s\n' "$page" | grep -q '<b>' &&
    printf '%s\n' "$page" | grep -qF '"\u003c/script>\u003cb>pwned\u003c/b>"'
}

if command -v node > /dev/null 2>&1; then
  check "server: the bootstrap page escapes the key it embeds" bootstrap_page_escapes_the_key
  check "start-server: a relative --project-dir starts and stores under the project" relative_project_dir_starts
  check "server: the ?key= bootstrap page carries only the real session key" bootstrap_page_reflects_only_the_session_key
  check "start-server: a /tmp session dir is mktemp-made (0700) and stop-server removes it" tmp_session_dir_is_unpredictable_and_stoppable
else
  echo "  skip start-server live checks (node not installed)"
fi
check "start-server: a --project-dir that does not exist is a JSON error" missing_project_dir_is_an_error

# --- systematic-debugging: find-polluter.sh -----------------------------------
# A fake npm: `npm test <file>` creates the pollution when the file says so.
mkdir -p "$WORK/bin"
cat > "$WORK/bin/npm" <<'SH'
#!/usr/bin/env bash
[ "$1" = test ] && grep -q POLLUTE "$2" && mkdir -p polluted
exit 0
SH
chmod +x "$WORK/bin/npm"

polluter_project() { # <dir> : two tests, the second pollutes
  rm -rf "$1"; mkdir -p "$1/src"
  echo clean > "$1/src/a.test.ts"
  echo POLLUTE > "$1/src/b.test.ts"
}
polluter() { (cd "$1" && PATH="$WORK/bin:$PATH" bash "$POLLUTER" polluted 'src/*.test.ts' 2>&1); }

polluter_finds_the_polluter() {
  polluter_project "$WORK/p1"
  local out; out="$(polluter "$WORK/p1")"
  printf '%s\n' "$out" | grep -q 'FOUND POLLUTER' && printf '%s\n' "$out" | grep -q 'src/b.test.ts'
}
polluter_clean_run_exits_zero() {
  polluter_project "$WORK/p2"; echo clean > "$WORK/p2/src/b.test.ts"
  polluter "$WORK/p2" > /dev/null
}
polluter_refuses_preexisting_pollution() {
  polluter_project "$WORK/p3"; mkdir "$WORK/p3/polluted"
  local out rc; out="$(polluter "$WORK/p3")"; rc=$?
  [ "$rc" -ne 0 ] && ! printf '%s\n' "$out" | grep -q 'No polluter found' && printf '%s\n' "$out" | grep -qi 'already exists'
}
polluter_refuses_no_matching_tests() {
  rm -rf "$WORK/p4"; mkdir -p "$WORK/p4"
  local out rc; out="$(polluter "$WORK/p4")"; rc=$?
  [ "$rc" -ne 0 ] && ! printf '%s\n' "$out" | grep -q 'No polluter found' && printf '%s\n' "$out" | grep -qi 'no test files'
}
doc_runs_polluter_from_project_root() {
  local doc="$PLUGIN_DIR/skills/systematic-debugging/root-cause-tracing.md"
  ! grep -q 'bash \./find-polluter.sh' "$doc" && grep -q 'project root' "$doc"
}

check "find-polluter: names the test that creates the pollution" polluter_finds_the_polluter
check "find-polluter: a clean run exits 0" polluter_clean_run_exits_zero
check "find-polluter: pollution present before any test is an error, not 'clean'" polluter_refuses_preexisting_pollution
check "find-polluter: a pattern matching no test files is an error, not 'clean'" polluter_refuses_no_matching_tests
check "root-cause-tracing: runs find-polluter from the project root by its full path" doc_runs_polluter_from_project_root

# --- diagnosing-superpowers: session-facts repeats keys -----------------------
# Paginated reads and greps over different paths are not repeated work; the
# same page or the same search is.
SF_T="$WORK/sf.jsonl"
tu() { # <n> <name> <input-json>
  printf '{"type":"assistant","timestamp":"2026-09-01T10:00:%02d.000Z","message":{"id":"m%s","content":[{"type":"tool_use","id":"t%s","name":"%s","input":%s}],"usage":{"input_tokens":1,"output_tokens":1}}}\n' "$1" "$1" "$1" "$2" "$3"; }
{
  printf '{"type":"user","origin":{"kind":"human"},"timestamp":"2026-09-01T10:00:00.000Z","message":{"role":"user","content":"go"}}\n'
  tu 1 Read '{"file_path":"/w/big.py","offset":1,"limit":100}'
  tu 2 Read '{"file_path":"/w/big.py","offset":101,"limit":100}'
  tu 3 Read '{"file_path":"/w/big.py","offset":201,"limit":100}'
  tu 4 Grep '{"pattern":"TODO","path":"/w/a"}'
  tu 5 Grep '{"pattern":"TODO","path":"/w/b"}'
  tu 6 Grep '{"pattern":"TODO","glob":"*.md"}'
  tu 7 Read '{"file_path":"/w/x.py","offset":5,"limit":10}'
  tu 8 Read '{"file_path":"/w/x.py","offset":5,"limit":10}'
  tu 9 Read '{"file_path":"/w/x.py","offset":5,"limit":10}'
  tu 10 Grep '{"pattern":"FIXME","path":"/w"}'
  tu 11 Grep '{"pattern":"FIXME","path":"/w"}'
  tu 12 Grep '{"pattern":"FIXME","path":"/w"}'
} > "$SF_T"
sf_out="$(bash "$SESSION_FACTS" repeats "$SF_T" 2>&1)"

sf_paginated_reads_are_not_repeats() { ! printf '%s\n' "$sf_out" | grep -q 'lines=2,3,4'; }
sf_greps_over_different_paths_are_not_repeats() { ! printf '%s\n' "$sf_out" | grep -q 'lines=5,6,7'; }
sf_same_page_is_a_repeat() { printf '%s\n' "$sf_out" | grep -q 'GROUP read Read count=3 lines=8,9,10 .*key=/w/x.py offset=5 limit=10'; }
sf_same_search_is_a_repeat() { printf '%s\n' "$sf_out" | grep -q 'GROUP search Grep count=3 lines=11,12,13 .*key=FIXME path=/w'; }

check "session-facts: reads of different pages of one file are not grouped" sf_paginated_reads_are_not_repeats
check "session-facts: greps of one pattern over different paths/globs are not grouped" sf_greps_over_different_paths_are_not_repeats
check "session-facts: the same page read three times is grouped, keyed with offset/limit" sf_same_page_is_a_repeat
check "session-facts: the same grep three times is grouped, keyed with its path" sf_same_search_is_a_repeat

finish
