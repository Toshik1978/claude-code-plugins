#!/usr/bin/env bash
#
# Behaviour suite for the superpowers plugin's beads-backed helper scripts.
# Hermetic: builds throwaway git repos under a temp dir and puts a fake `br` on
# PATH — task-brief now shells out to beads, and CI has no beads installed.
# Runs identically on Linux and macOS.

set -u

TEST_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$TEST_DIR/../../.." && pwd)"
. "$REPO_ROOT/tests/helpers.sh"

TASK_BRIEF="$REPO_ROOT/plugins/superpowers/skills/subagent-driven-development/scripts/task-brief"

WORK="$(mktemp -d)"
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT
# Run from the scratch dir, with git barred from looking above it: a fixture that
# fails to build leaves an empty path, and `git -C ""` or `cd ""` must then land
# in throwaway space, never in the repository under test.
cd "$WORK" || exit 1
export GIT_CEILING_DIRECTORIES="$(dirname "$WORK")"

# --- fixtures -----------------------------------------------------------------
BIN="$WORK/bin"
ISSUES="$WORK/issues"
make_fake_br "$BIN" "$ISSUES"
PATH="$BIN:$PATH"; export PATH

printf '%s' '[{"id":"br-abc123","design":"### Task: do the thing\n\nfull steps here\n","notes":"the constraints\n"}]' > "$ISSUES/br-abc123.json"
printf '%s' '[{"id":"br-empty","design":""}]'          > "$ISSUES/br-empty.json"
printf '%s' '[{"id":"br-blank","design":"  \n\t\n"}]'  > "$ISSUES/br-blank.json"
printf '%s' '[{"id":"br-nonotes","design":"body\n"}]'  > "$ISSUES/br-nonotes.json"

# --- fake br: list / stateful close / comments --------------------------------
# close-feature asks the bead store which children are still open, and closes a
# bead whose state the next call must see. The stand-in has to model that much
# state or the guard it drives cannot be tested at all.
printf '%s' '[{"id":"br-openkid.1","status":"open"}]' > "$ISSUES/br-openkid.1.json"
printf '%s' '[{"id":"br-shut"}]'                      > "$ISSUES/br-shut.json"

list_open_returns_an_issues_object() {
  br list --status open --json | jq -e '.issues | type == "array"' > /dev/null
}
list_open_includes_a_statusless_issue() {
  br list --status open --json |
    jq -e '[.issues[].id] | index("br-nonotes") != null' > /dev/null
}
close_removes_an_issue_from_the_open_listing() {
  br close br-shut --reason "done" > /dev/null || return 1
  [ "$(jq -r '.[0].status' "$ISSUES/br-shut.json")" = "closed" ] || {
    echo '       close did not write the status'; return 1; }
  br list --status open --json |
    jq -e '[.issues[].id] | index("br-shut") == null' > /dev/null
}
close_of_an_unknown_id_still_succeeds() {
  br close br-never-written --reason "done" > /dev/null
}
comments_add_confirms_like_the_real_tool() {
  local out; out="$(br comments add br-openkid.1 "a note")" || return 1
  [ "$out" = "Comment added to br-openkid.1" ]
}

check "fake br list --status open --json returns {issues:[...]}" list_open_returns_an_issues_object
check "fake br list treats a status-less issue as open"          list_open_includes_a_statusless_issue
check "fake br close drops the issue from the open listing"      close_removes_an_issue_from_the_open_listing
check "fake br close still succeeds for an unknown id"           close_of_an_unknown_id_still_succeeds
check "fake br comments add exits 0 and confirms on stdout"      comments_add_confirms_like_the_real_tool

run() { "$TASK_BRIEF" "$@"; }

# --- assertions ---------------------------------------------------------------
# The controller runs task-brief to decide whether to dispatch. It must print
# nothing: anything it emits lands in the controller's context and stays
# resident for the rest of the session, which is exactly what handing over a
# `br show` command instead of the body is meant to avoid.
prints_nothing_on_success() {
  local out; out="$(run br-abc123)" || return 1
  [ -z "$out" ]
}
validates_a_named_field() { run br-abc123 notes; }

check     "accepts a task whose design is non-empty"      run br-abc123
check     "prints nothing on success"                     prints_nothing_on_success
check     "validates a named field (notes)"               validates_a_named_field
check_not "fails when the issue does not exist"           run br-missing
check_not "fails when design is empty"                     run br-empty
check_not "fails when design is only whitespace"           run br-blank
check_not "fails when the named field is absent"           run br-nonotes notes
check_not "rejects an unknown field name"                  run br-abc123 bogus
check_not "rejects a missing argument"                      run

# --- hook wiring --------------------------------------------------------------
# Every hooks.json command must name a file inside the plugin via
# ${CLAUDE_PLUGIN_ROOT}. A bare command name is resolved against PATH, where
# nothing the plugin ships exists, so the hook dies with "command not found" on
# every session start.
PLUGIN_DIR="$REPO_ROOT/plugins/superpowers"
HOOKS_JSON="$PLUGIN_DIR/hooks/hooks.json"

hook_commands() {
  jq -r '.hooks[][].hooks[] | select(.type == "command") | .command' "$HOOKS_JSON"
}

hook_commands_are_plugin_rooted() {
  local cmd found=0
  while IFS= read -r cmd; do
    found=1
    case "$cmd" in
      *'${CLAUDE_PLUGIN_ROOT}/'*) ;;
      *) printf '       not plugin-rooted: %s\n' "$cmd"; return 1 ;;
    esac
  done < <(hook_commands)
  [ "$found" -eq 1 ]
}

hook_commands_are_executable() {
  local cmd path
  while IFS= read -r cmd; do
    path="${cmd//\$\{CLAUDE_PLUGIN_ROOT\}/$PLUGIN_DIR}"
    # The command may quote its path (so a plugin root containing spaces still
    # dispatches as one argument); strip the quotes before resolving it.
    path="${path%\"}"; path="${path#\"}"
    if [ ! -x "$path" ]; then
      printf '       missing or not executable: %s\n' "$path"
      return 1
    fi
  done < <(hook_commands)
}

# Windows: Claude Code hands a hook command to PowerShell or cmd.exe unless the
# hook says otherwise, and both mangle a command string that starts with a
# quoted path. Declaring shell:bash routes it to Git Bash, which is what these
# scripts are written for. Older Claude Code ignores the unknown key.
hook_commands_declare_bash() {
  local n
  n=$(jq -r '[.hooks[][].hooks[] | select(.type == "command") | select(.shell != "bash")] | length' "$HOOKS_JSON")
  [ "$n" -eq 0 ]
}

check     "every hook command is rooted at \${CLAUDE_PLUGIN_ROOT}" hook_commands_are_plugin_rooted
check     "every hook command points at an executable file"        hook_commands_are_executable
check     "every hook command dispatches via bash (Windows safety)" hook_commands_declare_bash

# --- SDD script signatures ----------------------------------------------------
# The workspace is scoped per beads epic so a follow-up plan in the same working
# tree can never read or overwrite another epic's handoff artifacts.
SDD="$PLUGIN_DIR/skills/subagent-driven-development/scripts"

WT="$WORK/wt"
mkdir -p "$WT"
WT="$(cd "$WT" && pwd -P)"
git -C "$WT" init -q
# A bare CI runner has no global git identity, so the fixture commit would fail
# and leave HEAD unborn — review-package would then reject BASE. Set it locally.
git -C "$WT" config user.email t@example.com
git -C "$WT" config user.name Test
git -C "$WT" commit -q --allow-empty -m "base" || { echo "fixture: base commit failed" >&2; exit 1; }

ws() { ( cd "$WT" && "$SDD/sdd-workspace" "$@" ); }

workspace_is_epic_scoped() {
  local out; out="$(ws br-9a1f)" || return 1
  [ "$out" = "$WT/.superpowers/sdd/br-9a1f" ] && [ -d "$out" ]
}
workspace_self_ignores() {
  ws br-9a1f > /dev/null || return 1
  [ "$(cat "$WT/.superpowers/sdd/.gitignore")" = "*" ]
}
workspace_keeps_epics_apart() {
  local a b; a="$(ws br-aaa)" || return 1; b="$(ws br-bbb)" || return 1
  [ "$a" != "$b" ]
}

check     "sdd-workspace resolves a per-epic directory"        workspace_is_epic_scoped
check     "sdd-workspace writes a self-ignoring .gitignore"    workspace_self_ignores
check     "sdd-workspace keeps two epics apart"                workspace_keeps_epics_apart
check_not "sdd-workspace rejects a missing epic id"            ws
check_not "sdd-workspace rejects an id containing a slash"     ws "../../etc"

# Upstream v7.0.0: the .gitignore is create-only, so a repo that commits its
# own (say, to track something under .superpowers/sdd/) keeps it.
workspace_keeps_a_repos_own_gitignore() {
  mkdir -p "$WT/.superpowers/sdd"
  printf '!keep.md\n' > "$WT/.superpowers/sdd/.gitignore"
  ws br-own > /dev/null || return 1
  local got; got="$(cat "$WT/.superpowers/sdd/.gitignore")"
  printf '*\n' > "$WT/.superpowers/sdd/.gitignore"
  [ "$got" = '!keep.md' ]
}
check     "sdd-workspace keeps a repo's own .gitignore"        workspace_keeps_a_repos_own_gitignore

# --- SessionStart hook ----------------------------------------------------------
# Upstream v7.0.0: a SessionStart hook can be launched with a PATH that cannot
# resolve dirname or cat (anthropics/claude-code#43127); the bootstrap must
# still be injected. Run it by absolute bash with an empty PATH.
SESSION_START="$PLUGIN_DIR/hooks/session-start"
session_start_injects_with_an_empty_path() {
  local out bash_bin; bash_bin="$(command -v bash)"
  out="$(env -i PATH= CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" "$bash_bin" "$SESSION_START")" || return 1
  printf '%s' "$out" | jq -e '.hookSpecificOutput.additionalContext | contains("using-superpowers")' > /dev/null
}
check     "session-start injects the bootstrap with an empty PATH" session_start_injects_with_an_empty_path
# Upstream v7.0.2: no command substitution in the hook under bash — each one forks,
# and a fork costs tens of milliseconds under Git Bash. Since v7.1.0 the hook is POSIX
# sh, and the one substitution left is the carriage return for a shell without printf -v.
session_start_has_no_command_substitution() {
  ! grep -v '^[[:space:]]*#' "$SESSION_START" | grep -vF "cr=\$(printf '\\r' 2>/dev/null || true)" | grep -qF '$('
}
session_start_injects_under_posix_sh() {
  local sh_bin; sh_bin="$(command -v dash || command -v sh)"
  [ "$(sed -n 1p "$SESSION_START")" = '#!/bin/sh' ] || { echo '       not a sh script'; return 1; }
  env -i PATH= CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR" "$sh_bin" "$SESSION_START" \
    | jq -e '.hookSpecificOutput.additionalContext | contains("using-superpowers")' > /dev/null
}
check     "session-start injects the bootstrap under a POSIX sh"   session_start_injects_under_posix_sh
check     "session-start runs no command substitution"             session_start_has_no_command_substitution
# Upstream v7.0.2: a skill's pressure-test scenarios are not installed beside it,
# where an agent mid-task could find them.
no_dev_files_in_skills() {
  local hits; hits="$(find "$PLUGIN_DIR/skills" -name 'CREATION-LOG.md' -o -name 'test-academic.md' -o -name 'test-pressure-*.md')"
  [ -z "$hits" ] || { printf '       %s\n' $hits; return 1; }
}
check     "no skill ships its pressure-test scenarios"             no_dev_files_in_skills

rp() { ( cd "$WT" && "$SDD/review-package" "$@" ); }

# A real one-commit range: the range guards reject BASE == HEAD.
git -C "$WT" commit -q --allow-empty -m "second" || { echo "fixture: second commit failed" >&2; exit 1; }
WT_BASE="$(git -C "$WT" rev-parse HEAD~1)"
# A commit on a side branch: HEAD is then not a descendant of it.
git -C "$WT" checkout -q -b side "$WT_BASE"
git -C "$WT" commit -q --allow-empty -m "side"
WT_SIDE="$(git -C "$WT" rev-parse HEAD)"
git -C "$WT" checkout -q -
git -C "$WT" branch -q -D side

review_package_lands_in_epic_dir() {
  local out; out="$(rp br-9a1f "$WT_BASE" HEAD)" || return 1
  case "$out" in
    *"/.superpowers/sdd/br-9a1f/review-"*.diff*) ;;
    *) printf '       not in the epic dir: %s\n' "$out"; return 1 ;;
  esac
}

check     "review-package writes into its epic's workspace"    review_package_lands_in_epic_dir
check_not "review-package rejects the old 2-arg signature"     rp HEAD HEAD

# Upstream v6.4.1 range guards: an implementer that committed to the wrong
# branch must not yield a "clean" review of nothing. Exit 3, distinct from 2.
review_package_rejects_an_empty_range() {
  local err; err="$(rp br-9a1f HEAD HEAD 2>&1 >/dev/null)"; local rc=$?
  [ "$rc" -eq 3 ] || { printf '       expected exit 3, got %s\n' "$rc"; return 1; }
  printf '%s' "$err" | grep -qF 'empty commit range' || { echo "       stderr: $err"; return 1; }
}
review_package_rejects_a_non_descendant_head() {
  local err; err="$(rp br-9a1f "$WT_SIDE" HEAD 2>&1 >/dev/null)"; local rc=$?
  [ "$rc" -eq 3 ] || { printf '       expected exit 3, got %s\n' "$rc"; return 1; }
  printf '%s' "$err" | grep -qF 'HEAD is not a descendant of BASE' || { echo "       stderr: $err"; return 1; }
}
# Packagers that strip exec bits (upstream #2040) break a direct exec of the
# sibling; the call must go through the interpreter.
review_package_invokes_its_sibling_via_bash() {
  grep -qF '"${BASH:-bash}" "$here/sdd-workspace"' "$SDD/review-package"
}

check "review-package exits 3 on an empty range"             review_package_rejects_an_empty_range
check "review-package exits 3 when HEAD is not a descendant" review_package_rejects_a_non_descendant_head
check "review-package runs sdd-workspace through bash"       review_package_invokes_its_sibling_via_bash

# --- upstream v7.0.2: the helpers act on the cwd's repository, or -C DIR's -------
# Outside a working tree they used to write a workspace wherever the agent stood
# (often the plugin cache). sdd-repo names the repository once for all of them;
# outside one, or (--with-commit) in one with no commit, they stop with exit 2.
NOREPO="$WORK/norepo"; mkdir -p "$NOREPO"
UNBORN="$WORK/unborn"; mkdir -p "$UNBORN"; git -C "$UNBORN" init -q
# GIT_CEILING_DIRECTORIES keeps git from finding a repository above $WORK.
outside() { ( cd "$1" && shift && GIT_CEILING_DIRECTORIES="$WORK" "$@" ); }
stops_outside_a_repo() {
  local err rc=0; err="$(outside "$NOREPO" "$@" 2>&1 >/dev/null)" || rc=$?
  [ "$rc" -eq 2 ] || { printf '       expected exit 2, got %s\n' "$rc"; return 1; }
  printf '%s' "$err" | grep -qF 'SDD scripts must run from inside the git working tree' || { echo "       stderr: $err"; return 1; }
  [ ! -e "$NOREPO/.superpowers" ] || { echo '       wrote a workspace outside the repo'; return 1; }
}
sdd_repo_needs_a_commit() {
  local rc=0; outside "$UNBORN" bash "$SDD/sdd-repo" --with-commit >/dev/null 2>&1 || rc=$?
  [ "$rc" -eq 2 ] || { printf '       expected exit 2, got %s\n' "$rc"; return 1; }
  [ "$(outside "$UNBORN" bash "$SDD/sdd-repo")" = "$(cd "$UNBORN" && pwd -P)" ]
}
workspace_takes_dash_c() {
  local out; out="$(outside "$NOREPO" bash "$SDD/sdd-workspace" -C "$WT" br-dashc)" || return 1
  [ "$out" = "$WT/.superpowers/sdd/br-dashc" ] || { echo "       got: $out"; return 1; }
}
review_package_takes_dash_c() {
  local out; out="$(outside "$NOREPO" bash "$SDD/review-package" -C "$WT" br-9a1f "$WT_BASE" HEAD)" || return 1
  case "$out" in "$WT/.superpowers/sdd/br-9a1f/review-"*.diff) ;; *) echo "       got: $out"; return 1 ;; esac
}
inline_helpers_resolve_the_repo_through_sdd_repo() {
  local f
  for f in "$PLUGIN_DIR/skills/executing-plans/scripts/task-start" "$PLUGIN_DIR/skills/executing-plans/scripts/task-done"; do
    grep -qF '"${BASH:-bash}" "$sdd/sdd-repo" --with-commit' "$f" || { printf '       %s does not call sdd-repo\n' "${f##*/}"; return 1; }
  done
}
check "sdd-workspace stops outside a repository (exit 2)"     stops_outside_a_repo bash "$SDD/sdd-workspace" br-x
check "review-package stops outside a repository (exit 2)"    stops_outside_a_repo bash "$SDD/review-package" br-x HEAD HEAD
check "sdd-repo --with-commit refuses a repo with no commit"  sdd_repo_needs_a_commit
check "sdd-workspace -C DIR works from outside the repo"      workspace_takes_dash_c
check "review-package -C DIR works from outside the repo"     review_package_takes_dash_c
check "task-start and task-done resolve the repo via sdd-repo" inline_helpers_resolve_the_repo_through_sdd_repo

# --- the skills teach a safe write idiom ---------------------------------------
# brainstorming and writing-plans teach an agent to write a bead field from a
# scratch file. The unsafe form
#
#     design="$(cat file; printf x)"
#
# uses a SEMICOLON: `;` (not `&&`) makes the command substitution's exit status
# printf's — always 0 — so an unreadable or mistyped scratch path yields an empty
# value and `br update --design ""` overwrites the field with nothing. Markdown
# has no compiler; this check is the compiler.
#
# WHAT IT SCANS: every *.md under plugins/superpowers/, but only lines inside a
# ```bash or ```sh fenced block, and within those only non-comment lines. Prose
# and inline backticks are deliberately out of scope, which is what keeps
# `br show <id> --json | jq -r '.[0].design'` — the correct way to READ a field —
# from tripping the jq rule.
#
# WHAT IT REJECTS, per code line:
#   1. `$(cat …)` with no `printf x` sentinel — the capture silently drops every
#      trailing newline.
#   2. `; printf x` — the semicolon form; exit status masked.
#   3. `$(cat … printf x)` not joined by `&&` at all — same masking.
#   4. a `$(cat … && printf x)` capture not guarded by a leading `if !` — the
#      `&&` only makes the failure *visible*; something still has to refuse.
#   5. `jq -r` inside a VERIFICATION block — one whose body runs `cmp`, runs a
#      non-`git` `diff`, or names a `.readback` file. `-r` appends a newline,
#      re-supplying exactly the byte a bad write drops, so the check cannot fail
#      for the loss it exists to catch. Verifications must use `jq -j`.
#      `git diff` is excluded on purpose: a block may pair `git diff --stat` with
#      a `jq -r` read meant for human eyes, and that is correct — `jq -r` is only
#      wrong when a machine compares its output.
#
# WHAT IT DOES NOT CATCH (known, accepted): a capture split across several lines
# (each rule is single-line), a `jq -r` in a verification that runs the
# comparison none of those ways, and anything outside a fenced bash block.
skill_write_idioms_are_safe() {
  find "$PLUGIN_DIR" -name '*.md' | sort | tr '\n' '\0' | xargs -0 awk '
    function flush(   i, verify, txt, l, f) {
      verify = 0
      for (i = 1; i <= n; i++)
        if (buf[i] ~ /cmp[[:blank:]]/ || buf[i] ~ /readback/ ||
            (buf[i] ~ /diff[[:blank:]]/ && buf[i] !~ /git[[:blank:]]+diff/))
          verify = 1
      for (i = 1; i <= n; i++) {
        txt = buf[i]; l = lno[i]; f = fn[i]
        if (txt ~ /^[[:blank:]]*#/) continue
        if (txt ~ /\$\(cat/) {
          if (txt !~ /printf x/)
            report(f, l, "$(cat ...) with no `printf x` sentinel — trailing newlines are stripped")
          else if (txt ~ /;[[:blank:]]*printf x/)
            report(f, l, "`; printf x` — exit status is printf'"'"'s, so a failed cat is invisible; use `&& printf x`")
          else if (txt !~ /&&[[:blank:]]*printf x/)
            report(f, l, "`cat` and `printf x` are not joined by `&&` — a failed cat is invisible")
          else if (txt !~ /^[[:blank:]]*if[[:blank:]]+!/)
            report(f, l, "capture is not guarded by `if ! ...` — a visible failure still has to refuse")
        }
        if (verify && txt ~ /jq -r/)
          report(f, l, "`jq -r` in a round-trip verification — -r appends a newline and blinds cmp; use `jq -j`")
      }
      n = 0
    }
    function report(f, l, msg) { printf "       %s:%d: %s\n", f, l, msg; bad++ }
    BEGIN { inblk = 0; n = 0; bad = 0 }
    {
      if (!inblk) {
        if ($0 ~ /^[[:blank:]]*```[[:blank:]]*(bash|sh)[[:blank:]]*$/) inblk = 1
        next
      }
      if ($0 ~ /^[[:blank:]]*```[[:blank:]]*$/) { flush(); inblk = 0; next }
      n++; buf[n] = $0; lno[n] = FNR; fn[n] = FILENAME
    }
    END { if (inblk) flush(); exit (bad > 0) }
  '
}

check     "the skills' bash snippets teach the safe write idiom" skill_write_idioms_are_safe

# --- commit-discipline reference ----------------------------------------------
# One canonical statement of the commit rules, cited by every skill that
# commits. The headings are an interface: the skills cite them by name, so a
# rename here silently breaks those citations.
DISCIPLINE="$PLUGIN_DIR/skills/using-superpowers/references/commit-discipline.md"

discipline_exists() { [ -r "$DISCIPLINE" ]; }

discipline_states_every_rule() {
  local h missing=0
  while IFS= read -r h; do
    grep -qF "$h" "$DISCIPLINE" || { printf '       missing heading: %s\n' "$h"; missing=1; }
  done <<'HEADINGS'
## Rule 1 — The feature bead is the commit unit
## Rule 2 — Bead bookkeeping never earns its own commit
## Rule 3 — Amend when the bookkeeping lands after
## Rule 4 — Amend, don't stack
## The feature boundary
## What forbids an amend
## Granularity
HEADINGS
  [ "$missing" -eq 0 ]
}

# Both forbidding conditions must ship with the command that tests them, not
# as prose an agent has to infer a check from.
discipline_gives_the_published_test() {
  grep -qF 'git branch -r --contains HEAD' "$DISCIPLINE"
}
discipline_protects_the_fix_loop() {
  grep -qF 'FIX_BASE' "$DISCIPLINE" && grep -qF 'collapsed into each other' "$DISCIPLINE"
}

# ...but the prohibition is scoped, not blanket. "A fix-round commit is never
# amended" contradicts close-task, which always amends the task's *last* commit —
# and after a fix round that last commit is a fix-round commit. What must not
# happen is an amend *during* the loop, which would move FIX_BASE. The reference
# has to name that scope and say what happens once the loop ends.
discipline_scopes_the_no_amend_rule_to_the_loop() {
  grep -qF 'While the fix loop is running' "$DISCIPLINE" \
    && tr '\n' ' ' < "$DISCIPLINE" | grep -qF "the task's final commit takes the bead-close"
}

# The rule forbids status/comment churn, not the spec commit — which is prose
# that merely lives under .beads/. A reference that omits this carve-out reads
# as "never commit .beads/ alone" and would delete a legitimate commit.
discipline_exempts_prose_commits() {
  grep -qF 'is content, not bookkeeping' "$DISCIPLINE"
}

check "commit-discipline.md exists"                        discipline_exists
check "commit-discipline.md states all seven sections"     discipline_states_every_rule
check "commit-discipline.md gives the published-commit test" discipline_gives_the_published_test
check "commit-discipline.md protects fix-round commits"    discipline_protects_the_fix_loop
check "commit-discipline.md scopes the rule to the loop"   discipline_scopes_the_no_amend_rule_to_the_loop
check "commit-discipline.md exempts spec/plan prose"       discipline_exempts_prose_commits

# --- close-task ---------------------------------------------------------------
# Lands a task's bead state in git without creating a bookkeeping-only commit.
# The exit codes are the contract: 0 amended, 2 closed-but-not-amended, 1 refused.
CLOSE_TASK="$SDD/close-task"

# A throwaway git repo with a .beads/ directory and a test identity.
mkrepo() {
  local r="$1"
  mkdir -p "$r/.beads"; r="$(cd "$r" && pwd -P)"
  git -C "$r" init -q
  git -C "$r" config user.email t@example.com
  git -C "$r" config user.name Test
  printf '%s' "$r"
}

# A throwaway repo with a tracked .beads/issues.jsonl and one base commit.
mkclose() {
  local r; r="$(mkrepo "$WORK/$1")"
  printf 'seed\n' > "$r/file.txt"
  printf '{"id":"seed"}\n' > "$r/.beads/issues.jsonl"
  git -C "$r" add -A
  git -C "$r" commit -qm "base"
  printf '%s' "$r"
}

# Add the commit a task's implementer would have made, then dirty .beads/ the
# way a post-review `br close` does.
add_task_commit() {
  local r="$1"
  printf 'work\n' >> "$r/file.txt"
  git -C "$r" add -A
  git -C "$r" commit -qm "feat: task work"
  printf '{"id":"closed"}\n' >> "$r/.beads/issues.jsonl"
}

exits_with() {
  local want="$1"; shift
  "$@" > /dev/null 2>&1
  local got=$?
  [ "$got" -eq "$want" ] || { printf '       expected exit %s, got %s\n' "$want" "$got"; return 1; }
}

ct() { local r="$1"; shift; ( cd "$r" && "$CLOSE_TASK" "$@" ); }

# --- the success path: state lands, history does not grow ---
CR1="$(mkclose ct1)"
CR1_BASE="$(git -C "$CR1" rev-parse HEAD)"
add_task_commit "$CR1"

close_amends_without_a_new_commit() {
  local out; out="$(ct "$CR1" ccp-t1 "review clean" "$CR1_BASE")" || return 1
  # Two commits, not three: the close rode into the task's own commit.
  [ "$(git -C "$CR1" rev-list --count HEAD)" = "2" ] || { echo '       history grew'; return 1; }
  # The bead state is actually in that commit.
  git -C "$CR1" show --pretty=format: --name-only HEAD | grep -q '^\.beads/issues\.jsonl$' \
    || { echo '       .beads not in HEAD'; return 1; }
  # The implementer's subject survived the amend.
  [ "$(git -C "$CR1" log -1 --format=%s)" = "feat: task work" ] || { echo '       subject changed'; return 1; }
  # Stdout is the post-amend short SHA and nothing else — the caller records it.
  [ "$out" = "$(git -C "$CR1" rev-parse --short HEAD)" ] || { echo '       bad stdout'; return 1; }
}

close_leaves_a_clean_tree() {
  [ -z "$(git -C "$CR1" status --porcelain)" ]
}

# --- guard: HEAD is published ---
CR2="$(mkclose ct2)"
CR2_BASE="$(git -C "$CR2" rev-parse HEAD)"
add_task_commit "$CR2"
git init -q --bare "$WORK/remote.git"
git -C "$CR2" remote add origin "$WORK/remote.git"
git -C "$CR2" push -q origin HEAD:refs/heads/main
git -C "$CR2" fetch -q origin
CR2_HEAD="$(git -C "$CR2" rev-parse HEAD)"

published_head_is_not_amended() {
  exits_with 2 ct "$CR2" ccp-t2 "review clean" "$CR2_BASE" || return 1
  [ "$(git -C "$CR2" rev-parse HEAD)" = "$CR2_HEAD" ] || { echo '       amended a published commit'; return 1; }
}
published_head_leaves_beads_staged() {
  git -C "$CR2" diff --cached --name-only | grep -q '^\.beads/issues\.jsonl$'
}

# --- guard: the task produced no commit ---
CR3="$(mkclose ct3)"
CR3_BASE="$(git -C "$CR3" rev-parse HEAD)"
printf '{"id":"closed"}\n' >> "$CR3/.beads/issues.jsonl"
no_task_commit_is_not_amended() {
  exits_with 2 ct "$CR3" ccp-t3 "review clean" "$CR3_BASE" || return 1
  [ "$(git -C "$CR3" rev-parse HEAD)" = "$CR3_BASE" ] || { echo '       amended the base commit'; return 1; }
}

# --- guard: unrelated staged content would be swallowed ---
CR4="$(mkclose ct4)"
CR4_BASE="$(git -C "$CR4" rev-parse HEAD)"
add_task_commit "$CR4"
printf 'unrelated\n' > "$CR4/other.txt"
git -C "$CR4" add other.txt
CR4_HEAD="$(git -C "$CR4" rev-parse HEAD)"

staged_stranger_is_refused() {
  exits_with 1 ct "$CR4" ccp-t4 "review clean" "$CR4_BASE" || return 1
  [ "$(git -C "$CR4" rev-parse HEAD)" = "$CR4_HEAD" ]
}
# Refusal must be total: this guard runs before the close, so a caller can fix
# the index and re-run without the bead having already moved.
staged_stranger_does_not_close_the_bead() {
  ! grep -q '^close ccp-t4$' "$ISSUES/.calls.log"
}

# --- re-run: the task bead is already closed ---
# `br close` refuses a second close (exit 3), so a re-run stops at the close with
# exit 1 — refused, nothing moved — rather than reaching any later guard. It can
# never amend a second time, so it can never mint the new SHA that would strand
# the provenance comment written against the first one.
CR7="$(mkclose ct7)"
CR7_BASE="$(git -C "$CR7" rev-parse HEAD)"
add_task_commit "$CR7"
# The task itself is in the store, so the second call below hits the real tool's
# behaviour — `br close` on an already-closed issue exits 3 — instead of the
# fake's "an id I have never seen closes fine" shortcut, which is what let this
# case pass while the script's re-run path never ran at all.
printf '%s' '[{"id":"ccp-t7","status":"open"}]' > "$ISSUES/ccp-t7.json"

rerun_is_refused_without_amending() {
  ct "$CR7" ccp-t7 "review clean" "$CR7_BASE" > /dev/null || { echo '       first run failed'; return 1; }
  local first tree rc=0
  first="$(git -C "$CR7" rev-parse HEAD)"
  tree="$(git -C "$CR7" rev-parse HEAD^{tree})"
  # The distinct committer date is what would make an unwanted amend observable:
  # re-amending within the same second reproduces a byte-identical commit
  # object, which would leave this assertion unable to fail. Set inside the
  # command substitution's subshell so it cannot leak into later checks.
  ( GIT_COMMITTER_DATE='2030-01-01T00:00:00Z' \
    ct "$CR7" ccp-t7 "review clean" "$CR7_BASE" ) > /dev/null 2>&1 || rc=$?
  [ "$rc" -eq 1 ] || { printf '       expected exit 1, got %s\n' "$rc"; return 1; }
  [ "$(git -C "$CR7" rev-parse HEAD)" = "$first" ] || { echo '       re-run rewrote HEAD'; return 1; }
  [ "$(git -C "$CR7" rev-parse HEAD^{tree})" = "$tree" ] \
    || { echo '       re-run changed the tree'; return 1; }
  [ -z "$(git -C "$CR7" status --porcelain)" ] \
    || { echo '       re-run dirtied the working tree'; return 1; }
}
# A refusal at the close must say so. "br close failed" alone sends the caller
# looking for a broken tool; the likeliest cause is that an earlier run already
# closed this task and amended its state into the task's own commit.
close_task_rerun_stderr_names_the_already_closed_cause() {
  local err
  err="$(ct "$CR7" ccp-t7 "review clean" "$CR7_BASE" 2>&1 >/dev/null)"
  printf '%s' "$err" | tr '\n' ' ' | tr -s ' ' |
    grep -qF 'an earlier run may already have closed this task and amended'
}

check     "close-task amends instead of adding a commit"      close_amends_without_a_new_commit
check     "close-task re-run is refused and amends nothing"   rerun_is_refused_without_amending
check     "close-task re-run names the already-closed cause"  close_task_rerun_stderr_names_the_already_closed_cause
check     "close-task leaves the tree clean"                  close_leaves_a_clean_tree
check     "close-task refuses to amend a published HEAD"      published_head_is_not_amended
check     "close-task leaves .beads staged when published"    published_head_leaves_beads_staged
check     "close-task refuses to amend when no commit was made" no_task_commit_is_not_amended
check     "close-task refuses when a stranger is staged"      staged_stranger_is_refused
check     "close-task does not close the bead when refusing"  staged_stranger_does_not_close_the_bead
check_not "close-task rejects a missing argument"             ct "$CR1" ccp-t1 "review clean"
check_not "close-task rejects an id containing a slash"       ct "$CR1" "../../etc" "r" "$CR1_BASE"

# --- close-task: failures after the close ------------------------------------
# Everything after `br close` succeeds has already moved the bead. Exiting 1
# there would tell the caller nothing was closed, and it would re-run the close.
CR5="$(mkclose ct5)"
CR5_BASE="$(git -C "$CR5" rev-parse HEAD)"
add_task_commit "$CR5"

sync_failure_reports_closed_not_amended() {
  : > "$ISSUES/.fail-sync"
  exits_with 2 ct "$CR5" ccp-t5 "review clean" "$CR5_BASE"
  local rc=$?
  rm -f "$ISSUES/.fail-sync"
  return "$rc"
}
sync_failure_did_close_the_bead() {
  grep -q '^close ccp-t5$' "$ISSUES/.calls.log"
}

# A repo with no committer identity cannot amend, which exercises the last
# post-close failure path without mocking git.
CR6="$(mkclose ct6)"
CR6_BASE="$(git -C "$CR6" rev-parse HEAD)"
add_task_commit "$CR6"
git -C "$CR6" config --unset user.email
git -C "$CR6" config --unset user.name

amend_failure_reports_closed_not_amended() {
  GIT_AUTHOR_NAME= GIT_AUTHOR_EMAIL= GIT_COMMITTER_NAME= GIT_COMMITTER_EMAIL= \
    EMAIL= GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null \
    exits_with 2 ct "$CR6" ccp-t6 "review clean" "$CR6_BASE"
}
amend_failure_did_close_the_bead() {
  grep -q '^close ccp-t6$' "$ISSUES/.calls.log"
}

check "a failed flush reports closed-but-not-amended"  sync_failure_reports_closed_not_amended
check "a failed flush still closed the bead"           sync_failure_did_close_the_bead
check "a failed amend reports closed-but-not-amended"  amend_failure_reports_closed_not_amended
check "a failed amend still closed the bead"           amend_failure_did_close_the_bead

# --- close-feature ------------------------------------------------------------
# The feature bead is the commit unit. This collapses a feature's task and
# fix-round commits into one and lands the feature's closed state inside it.
# Exit codes mirror close-task's: 0 collapsed, 2 closed-but-not-collapsed,
# 1 refused before the close.
CLOSE_FEATURE="$SDD/close-feature"

mkfeat() {
  local r; r="$(mkrepo "$WORK/$1")"
  printf 'seed\n' > "$r/file.txt"
  printf '{"id":"seed"}\n' > "$r/.beads/issues.jsonl"
  git -C "$r" add -A
  git -C "$r" commit -qm "base"
  printf '%s' "$r"
}

# What a feature actually leaves behind: two task commits, a fix-round commit,
# and the dirty .beads/ of a close that has not been committed yet.
add_feature_commits() {
  local r="$1"
  printf 'work one\n' >> "$r/file.txt"
  git -C "$r" add -A && git -C "$r" commit -qm "feat: task one"
  printf 'work two\n' >> "$r/file.txt"
  git -C "$r" add -A && git -C "$r" commit -qm "feat: task two"
  printf 'fixed\n' >> "$r/file.txt"
  git -C "$r" add -A && git -C "$r" commit -qm "fix: review round 1"
  printf '{"id":"closed"}\n' >> "$r/.beads/issues.jsonl"
}

cf() { local r="$1"; shift; ( cd "$r" && "$CLOSE_FEATURE" "$@" ); }

# --- the success path: three commits become one, losing nothing ---
CF1="$(mkfeat cf1)"
CF1_BASE="$(git -C "$CF1" rev-parse HEAD)"
add_feature_commits "$CF1"
CF1_HEAD="$(git -C "$CF1" rev-parse HEAD)"
# The feature itself is in the store, so the second call below hits the real
# tool's behaviour — `br close` on an already-closed issue exits 3 — instead of
# the fake's "an id I have never seen closes fine" shortcut.
printf '%s' '[{"id":"ccp-f1","status":"open"}]' > "$ISSUES/ccp-f1.json"

collapse_makes_one_commit() {
  local out
  out="$(cf "$CF1" ccp-f1 "feature done" "$CF1_BASE" "feat: the whole feature")" || return 1
  [ "$(git -C "$CF1" rev-list --count "$CF1_BASE..HEAD")" = "1" ] \
    || { echo '       did not collapse to one commit'; return 1; }
  [ "$(git -C "$CF1" log -1 --format=%s)" = "feat: the whole feature" ] \
    || { echo '       wrong subject'; return 1; }
  [ "$out" = "$(git -C "$CF1" rev-parse --short HEAD)" ] \
    || { echo '       stdout is not the new short sha'; return 1; }
}
# The point of the guardrails: collapsing must not lose a byte of the work.
collapse_preserves_the_work() {
  [ -z "$(git -C "$CF1" diff "$CF1_HEAD" HEAD -- file.txt)" ]
}
collapse_lands_the_bead_state() {
  git -C "$CF1" show --pretty=format: --name-only HEAD | grep -q '^\.beads/issues\.jsonl$'
}
collapse_leaves_a_clean_tree() {
  [ -z "$(git -C "$CF1" status --porcelain)" ]
}
collapse_closed_the_feature() {
  grep -q '^close ccp-f1$' "$ISSUES/.calls.log"
}
# The forwarding comment is persisted, user-facing data — pin it so a message
# that wraps mid-sentence (a literal newline landing in the persisted text)
# fails the suite instead of only showing up on inspection.
collapse_writes_a_single_line_forwarding_comment() {
  local f="$ISSUES/ccp-f1.comments"
  [ "$(wc -l < "$f" | tr -d ' ')" = "1" ] \
    || { echo '       forwarding comment is not exactly one line'; return 1; }
  local base7 head7
  base7="$(git -C "$CF1" rev-parse --short "$CF1_BASE")"
  head7="$(git -C "$CF1" rev-parse --short "$CF1_HEAD")"
  grep -qF "$base7..$head7 collapsed into this feature's single commit" "$f"
}

# --- re-run: the feature bead is already closed ---
# `br close` refuses a second close (exit 3), so a re-run stops at the close
# with exit 1 — refused, nothing moved — rather than collapsing the already
# collapsed commit onto its own base and minting a new SHA.
rerun_is_refused_without_rewriting() {
  local first tree; first="$(git -C "$CF1" rev-parse HEAD)"
  tree="$(git -C "$CF1" rev-parse HEAD^{tree})"
  exits_with 1 cf "$CF1" ccp-f1 "feature done" "$CF1_BASE" "feat: the whole feature" \
    || return 1
  [ "$(git -C "$CF1" rev-parse HEAD)" = "$first" ] \
    || { echo '       re-run rewrote HEAD'; return 1; }
  [ "$(git -C "$CF1" rev-parse HEAD^{tree})" = "$tree" ] \
    || { echo '       re-run changed the tree'; return 1; }
  [ -z "$(git -C "$CF1" status --porcelain)" ] \
    || { echo '       re-run dirtied the working tree'; return 1; }
}
# A refusal at the close must say so: "run it again" is a loop for this cause,
# and the previous run having already collapsed the feature is the likeliest
# explanation an operator needs.
rerun_stderr_names_the_already_closed_cause() {
  local err
  err="$(cf "$CF1" ccp-f1 "feature done" "$CF1_BASE" "feat: the whole feature" 2>&1 >/dev/null)"
  printf '%s' "$err" | tr '\n' ' ' |
    grep -qF 'an earlier run may already have closed and collapsed this feature'
}

# --- guard: a child of the feature is still open ---
CF2="$(mkfeat cf2)"
CF2_BASE="$(git -C "$CF2" rev-parse HEAD)"
add_feature_commits "$CF2"
CF2_HEAD="$(git -C "$CF2" rev-parse HEAD)"
printf '%s' '[{"id":"ccp-f2.3","status":"open"}]' > "$ISSUES/ccp-f2.3.json"

open_child_is_refused() {
  exits_with 1 cf "$CF2" ccp-f2 "feature done" "$CF2_BASE" "feat: nope" || return 1
  [ "$(git -C "$CF2" rev-parse HEAD)" = "$CF2_HEAD" ] \
    || { echo '       rewrote history with a child open'; return 1; }
}
# Refusal must be total: the caller closes the child and runs again, so the
# feature bead must not already have moved.
open_child_does_not_close_the_feature() {
  ! grep -q '^close ccp-f2$' "$ISSUES/.calls.log"
}

# --- guard: a child of the feature is in_progress ---
# `in_progress` is exactly the status the controller sets before dispatching a
# task, so it is *the* mid-feature state. `br list --status open` matches the
# status "open" alone and cannot see it; the guard has to use the default
# listing, which excludes only closed.
CF8="$(mkfeat cf8)"
CF8_BASE="$(git -C "$CF8" rev-parse HEAD)"
add_feature_commits "$CF8"
CF8_HEAD="$(git -C "$CF8" rev-parse HEAD)"
printf '%s' '[{"id":"ccp-f8.2","status":"in_progress"}]' > "$ISSUES/ccp-f8.2.json"

in_progress_child_is_refused() {
  exits_with 1 cf "$CF8" ccp-f8 "feature done" "$CF8_BASE" "feat: nope" || return 1
  [ "$(git -C "$CF8" rev-parse HEAD)" = "$CF8_HEAD" ] \
    || { echo '       rewrote history with a child in_progress'; return 1; }
  ! grep -q '^close ccp-f8$' "$ISSUES/.calls.log" \
    || { echo '       closed the feature over an in_progress child'; return 1; }
}
# The refusal has to name the child, not fail vaguely: the operator's next move
# is to go and close that specific bead.
in_progress_child_is_named_in_the_refusal() {
  local err
  err="$(cf "$CF8" ccp-f8 "feature done" "$CF8_BASE" "feat: nope" 2>&1 >/dev/null)"
  printf '%s' "$err" | tr '\n' ' ' | grep -qF 'ccp-f8.2'
}

# --- guard: unrelated staged content would be swallowed ---
CF3="$(mkfeat cf3)"
CF3_BASE="$(git -C "$CF3" rev-parse HEAD)"
add_feature_commits "$CF3"
printf 'unrelated\n' > "$CF3/other.txt"
git -C "$CF3" add other.txt
CF3_HEAD="$(git -C "$CF3" rev-parse HEAD)"

staged_stranger_is_refused_by_close_feature() {
  exits_with 1 cf "$CF3" ccp-f3 "feature done" "$CF3_BASE" "feat: nope" || return 1
  [ "$(git -C "$CF3" rev-parse HEAD)" = "$CF3_HEAD" ]
}
staged_stranger_does_not_close_the_feature() {
  ! grep -q '^close ccp-f3$' "$ISSUES/.calls.log"
}

# --- guard: the base is not an ancestor of HEAD ---
# A mistyped base would send `git reset --soft` to an unrelated commit and drop
# every commit since the real fork point. Refuse before anything moves.
CF4="$(mkfeat cf4)"
add_feature_commits "$CF4"
CF4_HEAD="$(git -C "$CF4" rev-parse HEAD)"
CF4_ORPHAN="$(mkfeat cf4o)"
# A distinct commit, not just a second repo: mkfeat's base is deterministic, so
# two repos built in the same second produce the identical SHA and the "not an
# ancestor" case would silently become "is an ancestor".
printf 'alien\n' > "$CF4_ORPHAN/alien.txt"
git -C "$CF4_ORPHAN" add -A && git -C "$CF4_ORPHAN" commit -qm "alien history"
git -C "$CF4" fetch -q "$CF4_ORPHAN" HEAD
git -C "$CF4" update-ref refs/alien "$(git -C "$CF4" rev-parse FETCH_HEAD)"

non_ancestor_base_is_refused() {
  local alien; alien="$(git -C "$CF4" rev-parse refs/alien)"
  exits_with 1 cf "$CF4" ccp-f4 "feature done" "$alien" "feat: nope" || return 1
  [ "$(git -C "$CF4" rev-parse HEAD)" = "$CF4_HEAD" ] || { echo '       moved HEAD'; return 1; }
  ! grep -q '^close ccp-f4$' "$ISSUES/.calls.log"
}

# --- guard: the oldest commit in the range is published ---
# HEAD alone is not the test: a branch pushed mid-feature leaves an earlier
# commit of the same range published while HEAD is still private.
CF5="$(mkfeat cf5)"
CF5_BASE="$(git -C "$CF5" rev-parse HEAD)"
printf 'work one\n' >> "$CF5/file.txt"
git -C "$CF5" add -A && git -C "$CF5" commit -qm "feat: task one"
git init -q --bare "$WORK/remote-f.git"
git -C "$CF5" remote add origin "$WORK/remote-f.git"
git -C "$CF5" push -q origin HEAD:refs/heads/main
git -C "$CF5" fetch -q origin
printf 'work two\n' >> "$CF5/file.txt"
git -C "$CF5" add -A && git -C "$CF5" commit -qm "feat: task two"
printf '{"id":"closed"}\n' >> "$CF5/.beads/issues.jsonl"
CF5_HEAD="$(git -C "$CF5" rev-parse HEAD)"

published_range_is_not_collapsed() {
  exits_with 2 cf "$CF5" ccp-f5 "feature done" "$CF5_BASE" "feat: nope" || return 1
  [ "$(git -C "$CF5" rev-parse HEAD)" = "$CF5_HEAD" ] \
    || { echo '       rewrote a published commit'; return 1; }
}
published_range_leaves_beads_staged() {
  git -C "$CF5" diff --cached --name-only | grep -q '^\.beads/issues\.jsonl$'
}

# --- guard: origin/main merged into the feature brings published commits in ---
# The oldest commit in base..HEAD is the feature's own (private) first commit,
# so an oldest-only check passes — yet the range also holds an upstream commit
# that is on the remote, plus the merge. A collapse would squash published
# upstream work into the feature commit. Dates are pinned so the feature's
# first commit really is the oldest in rev-list's date order.
CF11="$(mkfeat cf11)"
CF11_BASE="$(git -C "$CF11" rev-parse HEAD)"
git init -q --bare "$WORK/remote-f11.git"
git -C "$CF11" remote add origin "$WORK/remote-f11.git"
git -C "$CF11" push -q origin HEAD:refs/heads/main
printf 'work one\n' >> "$CF11/file.txt"
git -C "$CF11" add -A
GIT_AUTHOR_DATE='2020-01-01T00:00:00Z' GIT_COMMITTER_DATE='2020-01-01T00:00:00Z' \
  git -C "$CF11" commit -qm "feat: task one"
git clone -q -b main "$WORK/remote-f11.git" "$WORK/cf11-upstream"
git -C "$WORK/cf11-upstream" config user.email t@example.com
git -C "$WORK/cf11-upstream" config user.name Test
printf 'upstream\n' > "$WORK/cf11-upstream/upstream.txt"
git -C "$WORK/cf11-upstream" add -A
GIT_AUTHOR_DATE='2021-01-01T00:00:00Z' GIT_COMMITTER_DATE='2021-01-01T00:00:00Z' \
  git -C "$WORK/cf11-upstream" commit -qm "upstream work"
git -C "$WORK/cf11-upstream" push -q origin HEAD:refs/heads/main
git -C "$CF11" fetch -q origin
git -C "$CF11" merge -q --no-edit origin/main > /dev/null
printf '{"id":"closed"}\n' >> "$CF11/.beads/issues.jsonl"
CF11_HEAD="$(git -C "$CF11" rev-parse HEAD)"

merged_upstream_range_is_not_collapsed() {
  exits_with 2 cf "$CF11" ccp-f11 "feature done" "$CF11_BASE" "feat: nope" || return 1
  [ "$(git -C "$CF11" rev-parse HEAD)" = "$CF11_HEAD" ] \
    || { echo '       squashed published upstream commits into the feature'; return 1; }
}

# --- guard: a merge in the range, nothing published ---
# Collapsing a merge flattens a second line of history into the feature commit;
# refuse it like a published range.
CF12="$(mkfeat cf12)"
CF12_BASE="$(git -C "$CF12" rev-parse HEAD)"
git -C "$CF12" checkout -q -b side
printf 'side\n' > "$CF12/side.txt"
git -C "$CF12" add -A && git -C "$CF12" commit -qm "side work"
git -C "$CF12" checkout -q -
printf 'work one\n' >> "$CF12/file.txt"
git -C "$CF12" add -A && git -C "$CF12" commit -qm "feat: task one"
git -C "$CF12" merge -q --no-edit side > /dev/null
printf '{"id":"closed"}\n' >> "$CF12/.beads/issues.jsonl"
CF12_HEAD="$(git -C "$CF12" rev-parse HEAD)"

merge_in_range_is_not_collapsed() {
  exits_with 2 cf "$CF12" ccp-f12 "feature done" "$CF12_BASE" "feat: nope" || return 1
  [ "$(git -C "$CF12" rev-parse HEAD)" = "$CF12_HEAD" ] \
    || { echo '       collapsed a range holding a merge'; return 1; }
}

# --- the forwarding comment fails: closed, not collapsed (exit 2) ---
# Exit 0 promises the forwarding comment was written. Without it a collapse
# strands every task SHA with no note, so the script must not collapse: the
# feature keeps its commits (the SHAs still resolve) and exits 2.
CF13="$(mkfeat cf13)"
CF13_BASE="$(git -C "$CF13" rev-parse HEAD)"
add_feature_commits "$CF13"
CF13_HEAD="$(git -C "$CF13" rev-parse HEAD)"

failed_forwarding_comment_does_not_collapse() {
  touch "$ISSUES/.fail-comments"
  local ok=0
  exits_with 2 cf "$CF13" ccp-f13 "feature done" "$CF13_BASE" "feat: nope" || ok=1
  rm -f "$ISSUES/.fail-comments"
  [ "$ok" -eq 0 ] || return 1
  [ "$(git -C "$CF13" rev-parse HEAD)" = "$CF13_HEAD" ] \
    || { echo '       collapsed without the forwarding comment'; return 1; }
  git -C "$CF13" diff --cached --name-only | grep -q '^\.beads/issues\.jsonl$' \
    || { echo '       .beads/ not left staged'; return 1; }
  grep -q '^close ccp-f13$' "$ISSUES/.calls.log"
}

# --- guard: the feature produced no commits ---
CF6="$(mkfeat cf6)"
CF6_BASE="$(git -C "$CF6" rev-parse HEAD)"
printf '{"id":"closed"}\n' >> "$CF6/.beads/issues.jsonl"

no_feature_commit_is_not_collapsed() {
  exits_with 2 cf "$CF6" ccp-f6 "feature done" "$CF6_BASE" "feat: nope" || return 1
  [ "$(git -C "$CF6" rev-parse HEAD)" = "$CF6_BASE" ]
}

# --- failures after the close report 2, never 1 ---
CF7="$(mkfeat cf7)"
CF7_BASE="$(git -C "$CF7" rev-parse HEAD)"
add_feature_commits "$CF7"

flush_failure_reports_closed_not_collapsed() {
  : > "$ISSUES/.fail-sync"
  exits_with 2 cf "$CF7" ccp-f7 "feature done" "$CF7_BASE" "feat: nope"
  local rc=$?
  rm -f "$ISSUES/.fail-sync"
  return "$rc"
}
flush_failure_did_close_the_feature() {
  grep -q '^close ccp-f7$' "$ISSUES/.calls.log"
}

# --- a failed collapse commit must not leave the feature's commits off the branch ---
# `reset --soft` succeeds and `commit` then fails — a pre-commit hook, a
# commitlint rule rejecting an agent-written subject, a gpgsign key that has
# expired. Without a rollback HEAD sits at the base with every commit of the
# feature gone, while exit 2 tells the caller "this feature keeps its task
# commits". The next feature's collapse would then swallow this one.
CF9="$(mkfeat cf9)"
CF9_BASE="$(git -C "$CF9" rev-parse HEAD)"
add_feature_commits "$CF9"
CF9_HEAD="$(git -C "$CF9" rev-parse HEAD)"
# Pin hooksPath: a dev machine with a global core.hooksPath would otherwise
# never run this hook and the assertion could not fail.
git -C "$CF9" config core.hooksPath "$CF9/.git/hooks"
mkdir -p "$CF9/.git/hooks"
printf '#!/bin/sh\nexit 1\n' > "$CF9/.git/hooks/pre-commit"
chmod +x "$CF9/.git/hooks/pre-commit"

failed_collapse_reports_closed_not_collapsed() {
  exits_with 2 cf "$CF9" ccp-f9 "feature done" "$CF9_BASE" "feat: rejected subject"
}
failed_collapse_keeps_the_feature_commits_on_the_branch() {
  [ "$(git -C "$CF9" rev-parse HEAD)" = "$CF9_HEAD" ] \
    || { printf '       HEAD is %s, want %s\n' \
           "$(git -C "$CF9" rev-parse HEAD)" "$CF9_HEAD"; return 1; }
  [ "$(git -C "$CF9" rev-list --count "$CF9_BASE..HEAD")" = "3" ] \
    || { echo '       the feature commits are off the branch'; return 1; }
}
# The exit-2 contract also promises .beads/ is staged for the next commit.
failed_collapse_leaves_beads_staged() {
  git -C "$CF9" diff --cached --name-only | grep -q '^\.beads/issues\.jsonl$'
}
failed_collapse_did_close_the_feature() {
  grep -q '^close ccp-f9$' "$ISSUES/.calls.log"
}

# --- the collapse leaves uncommitted work alone ---
# `reset --soft` touches neither the working tree nor untracked files, and the
# spec says so. Nothing pinned it, and the guidance the script used to print on
# a failed collapse (`git reset --hard`) would have destroyed exactly this.
CF10="$(mkfeat cf10)"
CF10_BASE="$(git -C "$CF10" rev-parse HEAD)"
add_feature_commits "$CF10"
printf 'work in progress\n' >> "$CF10/file.txt"
printf 'scratch\n' > "$CF10/untracked.txt"

collapse_leaves_uncommitted_work_alone() {
  cf "$CF10" ccp-f10 "feature done" "$CF10_BASE" "feat: whole feature" > /dev/null 2>&1 \
    || { echo '       collapse failed'; return 1; }
  [ "$(git -C "$CF10" rev-list --count "$CF10_BASE..HEAD")" = "1" ] \
    || { echo '       did not collapse to one commit'; return 1; }
  grep -q '^work in progress$' "$CF10/file.txt" \
    || { echo '       the unstaged edit was lost'; return 1; }
  [ "$(cat "$CF10/untracked.txt")" = "scratch" ] \
    || { echo '       the untracked file was lost'; return 1; }
  # Still uncommitted, not swept into the collapse commit.
  git -C "$CF10" show --pretty=format: --name-only HEAD | grep -q '^untracked\.txt$' \
    && { echo '       the untracked file was committed'; return 1; }
  git -C "$CF10" diff --quiet -- file.txt \
    && { echo '       the unstaged edit was committed'; return 1; }
  git -C "$CF10" status --porcelain | grep -q '^?? untracked\.txt$'
}

check     "close-feature collapses the range into one commit"  collapse_makes_one_commit
check     "close-feature loses none of the work"               collapse_preserves_the_work
check     "close-feature lands the bead state in that commit"  collapse_lands_the_bead_state
check     "close-feature leaves the tree clean"                collapse_leaves_a_clean_tree
check     "close-feature closed the feature bead"              collapse_closed_the_feature
check     "close-feature forwarding comment is one line naming the range" collapse_writes_a_single_line_forwarding_comment
check     "close-feature leaves uncommitted work alone"        collapse_leaves_uncommitted_work_alone
check     "close-feature re-run is refused and rewrites nothing" rerun_is_refused_without_rewriting
check     "close-feature re-run names the already-closed cause" rerun_stderr_names_the_already_closed_cause
check     "close-feature refuses while a child is open"        open_child_is_refused
check     "close-feature does not close over an open child"    open_child_does_not_close_the_feature
check     "close-feature refuses while a child is in_progress" in_progress_child_is_refused
check     "close-feature names the in_progress child"          in_progress_child_is_named_in_the_refusal
check     "close-feature refuses when a stranger is staged"    staged_stranger_is_refused_by_close_feature
check     "close-feature does not close when refusing"         staged_stranger_does_not_close_the_feature
check     "close-feature refuses a base that is not an ancestor" non_ancestor_base_is_refused
check     "close-feature refuses to rewrite a published range" published_range_is_not_collapsed
check     "close-feature leaves .beads staged when published"  published_range_leaves_beads_staged
check     "close-feature refuses a range with merged-in published commits" merged_upstream_range_is_not_collapsed
check     "close-feature refuses a range holding a merge"     merge_in_range_is_not_collapsed
check     "close-feature does not collapse when the forwarding comment fails" failed_forwarding_comment_does_not_collapse
check     "close-feature refuses to collapse an empty range"   no_feature_commit_is_not_collapsed
check     "a failed flush reports closed-but-not-collapsed"    flush_failure_reports_closed_not_collapsed
check     "a failed flush still closed the feature"            flush_failure_did_close_the_feature
check     "a failed collapse commit reports closed-but-not-collapsed" failed_collapse_reports_closed_not_collapsed
check     "a failed collapse commit keeps the feature's commits" failed_collapse_keeps_the_feature_commits_on_the_branch
check     "a failed collapse commit leaves .beads staged"      failed_collapse_leaves_beads_staged
check     "a failed collapse commit still closed the feature"  failed_collapse_did_close_the_feature
check_not "close-feature rejects a missing argument"           cf "$CF1" ccp-f1 "r" "$CF1_BASE"
check_not "close-feature rejects an id containing a slash"     cf "$CF1" "../../etc" "r" "$CF1_BASE" "s"

# --- close-epic ---------------------------------------------------------------
# Closing an epic used to be a block of prose in finishing-a-development-branch,
# so any close that did not go through that skill dropped a step — in practice
# `br label remove <epic-id> sp-active`, leaving a closed epic labelled active
# that every lookup then hides (plain `br list` excludes closed). The script
# makes the close one call: close, drop the label, forwarding comment, flush,
# and amend the unpublished tip (a plain commit once published).
CLOSE_EPIC="$SDD/close-epic"
ce() { local r="$1"; shift; ( cd "$r" && "$CLOSE_EPIC" "$@" ); }
mkepic() { printf '[{"id":"%s","issue_type":"epic","status":"in_progress","labels":["sp-active"]}]' "$1" > "$ISSUES/$1.json"; }
epic_labels() { jq -r '.[0].labels // [] | join(",")' "$ISSUES/$1.json"; }
epic_status() { jq -r '.[0].status' "$ISSUES/$1.json"; }

# success, private tip: amended, nothing new on the branch
CE1="$(mkfeat ce1)"; mkepic ccp-e1
printf '{"id":"closed"}\n' >> "$CE1/.beads/issues.jsonl"
CE1_HEAD="$(git -C "$CE1" rev-parse HEAD)"
CE1_N="$(git -C "$CE1" rev-list --count HEAD)"
ce1_rc=0; ce "$CE1" ccp-e1 "done" "epic closed on the branch tip" > "$WORK/ce1.out" 2>&1 || ce1_rc=$?
close_epic_succeeds()           { [ "$ce1_rc" = 0 ]; }
close_epic_closes_the_epic()    { [ "$(epic_status ccp-e1)" = closed ]; }
close_epic_drops_sp_active()    { ! epic_labels ccp-e1 | grep -qw sp-active; }
close_epic_writes_the_comment() { grep -qxF 'epic closed on the branch tip' "$ISSUES/ccp-e1.comments"; }
close_epic_amends_a_private_tip() {
  [ "$(git -C "$CE1" rev-list --count HEAD)" = "$CE1_N" ] || { echo '       added a commit'; return 1; }
  [ "$(git -C "$CE1" rev-parse HEAD)" != "$CE1_HEAD" ] || { echo '       HEAD did not move'; return 1; }
  [ "$(git -C "$CE1" log -1 --format=%s)" = base ] || { echo '       subject changed'; return 1; }
  [ -z "$(git -C "$CE1" status --porcelain)" ] || { echo '       tree not clean'; return 1; }
}

# success, published tip: a plain commit, history untouched
CE2="$(mkfeat ce2)"; mkepic ccp-e2
git init -q --bare "$WORK/remote-e.git"
git -C "$CE2" remote add origin "$WORK/remote-e.git"
git -C "$CE2" push -q origin HEAD:refs/heads/main
git -C "$CE2" fetch -q origin
printf '{"id":"closed"}\n' >> "$CE2/.beads/issues.jsonl"
CE2_HEAD="$(git -C "$CE2" rev-parse HEAD)"
close_epic_commits_on_a_published_tip() {
  ce "$CE2" ccp-e2 "done" > /dev/null 2>&1 || return 1
  [ "$(git -C "$CE2" rev-parse HEAD~1)" = "$CE2_HEAD" ] || { echo '       rewrote a published commit'; return 1; }
  [ "$(git -C "$CE2" log -1 --format=%s)" = "beads: close epic ccp-e2" ] || { echo '       wrong subject'; return 1; }
}
close_epic_comment_is_optional() { [ ! -e "$ISSUES/ccp-e2.comments" ]; }

# refusals: nothing closed, label kept
CE3="$(mkfeat ce3)"; mkepic ccp-e3
printf '%s' '[{"id":"ccp-e3.1","status":"in_progress"}]' > "$ISSUES/ccp-e3.1.json"
close_epic_refuses_an_open_child() {
  exits_with 1 ce "$CE3" ccp-e3 "done" || return 1
  [ "$(epic_status ccp-e3)" = in_progress ] && epic_labels ccp-e3 | grep -qw sp-active
}
CE4="$(mkfeat ce4)"; mkepic ccp-e4
printf 'stray\n' > "$CE4/stray.txt"; git -C "$CE4" add stray.txt
close_epic_refuses_a_staged_stranger() {
  exits_with 1 ce "$CE4" ccp-e4 "done" || return 1
  [ "$(epic_status ccp-e4)" = in_progress ]
}
close_epic_refuses_a_rerun() { exits_with 1 ce "$CE1" ccp-e1 "done"; }

# closed but not committed: exit 2, and the label is still gone
CE5="$(mkfeat ce5)"; mkepic ccp-e5
printf '{"id":"closed"}\n' >> "$CE5/.beads/issues.jsonl"
close_epic_sync_failure_is_exit_2() {
  touch "$ISSUES/.fail-sync"
  local rc=0; ce "$CE5" ccp-e5 "done" > /dev/null 2>&1 || rc=$?
  rm -f "$ISSUES/.fail-sync"
  [ "$rc" = 2 ] || { echo "       exit $rc"; return 1; }
  [ "$(epic_status ccp-e5)" = closed ] && ! epic_labels ccp-e5 | grep -qw sp-active
}

check     "close-epic succeeds on a private tip"            close_epic_succeeds
check     "close-epic closes the epic"                      close_epic_closes_the_epic
check     "close-epic drops sp-active"                      close_epic_drops_sp_active
check     "close-epic writes the forwarding comment"        close_epic_writes_the_comment
check     "close-epic amends a private tip"                 close_epic_amends_a_private_tip
check     "close-epic makes a plain commit on a published tip" close_epic_commits_on_a_published_tip
check     "close-epic's forwarding comment is optional"     close_epic_comment_is_optional
check     "close-epic refuses while a child is open"        close_epic_refuses_an_open_child
check     "close-epic refuses when a stranger is staged"    close_epic_refuses_a_staged_stranger
check     "close-epic refuses a re-run"                     close_epic_refuses_a_rerun
check     "close-epic reports a failed flush as exit 2"     close_epic_sync_failure_is_exit_2

# closed but still labelled: exit 2, the label survives and stderr says how to drop it
CE6="$(mkfeat ce6)"; mkepic ccp-e6
printf '{"id":"closed"}\n' >> "$CE6/.beads/issues.jsonl"
close_epic_label_failure_is_exit_2() {
  local rc=0 err
  touch "$ISSUES/.fail-label"
  err="$(ce "$CE6" ccp-e6 "done" 2>&1 >/dev/null)" || rc=$?
  rm -f "$ISSUES/.fail-label"
  [ "$rc" = 2 ] || { echo "       exit $rc"; return 1; }
  [ "$(epic_status ccp-e6)" = closed ] || { echo '       not closed'; return 1; }
  epic_labels ccp-e6 | grep -qw sp-active || { echo '       the label went anyway'; return 1; }
  printf '%s' "$err" | grep -qF "br label remove ccp-e6 sp-active" || { echo '       no recovery command'; return 1; }
}
check     "close-epic reports a failed label removal as exit 2" close_epic_label_failure_is_exit_2
check_not "close-epic rejects a missing argument"           ce "$CE1" ccp-e1
check_not "close-epic rejects an id containing a slash"     ce "$CE1" "../../etc" "done"

# --- executing-plans: task-start ------------------------------------------------
# Native execution's one-call task start: validate the brief and the done-test,
# mark the task in_progress, print BASE. It never prints the brief.
EP_SCRIPTS="$PLUGIN_DIR/skills/executing-plans/scripts"
TASK_START="$EP_SCRIPTS/task-start"

TS_REPO="$(mkclose ts1)"
printf '%s' '[{"id":"ccp-ts.1.1","status":"open","design":"### Task\nsteps\n","acceptance_criteria":"it works\n"}]' > "$ISSUES/ccp-ts.1.1.json"
printf '%s' '[{"id":"ccp-ts.1.2","status":"open","design":"","acceptance_criteria":"x\n"}]' > "$ISSUES/ccp-ts.1.2.json"
printf '%s' '[{"id":"ccp-ts.1.3","status":"open","design":"body\n","acceptance_criteria":""}]' > "$ISSUES/ccp-ts.1.3.json"

ts() { local r="$1"; shift; ( cd "$r" && bash "$TASK_START" "$@" ); }
updates_of() { grep -c "^update $1\$" "$ISSUES/.calls.log" || true; }

task_start_prints_only_the_base() {
  local out; out="$(ts "$TS_REPO" ccp-ts.1.1)" || return 1
  [ "$out" = "base: $(git -C "$TS_REPO" rev-parse HEAD)" ] || { printf '       stdout: %s\n' "$out"; return 1; }
}
task_start_marks_the_task_started() {
  [ "$(updates_of ccp-ts.1.1)" -ge 1 ]
}
task_start_refuses_an_empty_brief() {
  exits_with 3 ts "$TS_REPO" ccp-ts.1.2 || return 1
  [ "$(updates_of ccp-ts.1.2)" -eq 0 ] || { echo '       marked in_progress anyway'; return 1; }
}
task_start_refuses_an_empty_done_test() {
  exits_with 3 ts "$TS_REPO" ccp-ts.1.3 || return 1
  [ "$(updates_of ccp-ts.1.3)" -eq 0 ] || { echo '       marked in_progress anyway'; return 1; }
}
task_start_refuses_an_id_without_an_epic_root() {
  exits_with 2 ts "$TS_REPO" ccpts
}
task_start_invokes_siblings_via_bash() {
  grep -qF '"${BASH:-bash}" "$sdd/task-brief"' "$TASK_START"
}

check "task-start prints only base: <HEAD>"                task_start_prints_only_the_base
check "task-start marks the task in_progress"              task_start_marks_the_task_started
check "task-start refuses an empty brief, changing nothing"     task_start_refuses_an_empty_brief
check "task-start refuses an empty done-test, changing nothing" task_start_refuses_an_empty_done_test
check "task-start rejects an id with no epic root (exit 2)"     task_start_refuses_an_id_without_an_epic_root
task_start_rejects_a_missing_argument() { exits_with 2 ts "$TS_REPO"; }
check "task-start rejects a missing argument (exit 2)"   task_start_rejects_a_missing_argument
check "task-start runs task-brief through bash"            task_start_invokes_siblings_via_bash

# --- executing-plans: task-done -------------------------------------------------
# Native execution's one-call task finish: run the tests, and only on a pass
# close the task through close-task and record provenance on the bead. The
# exit codes are the contract: the test's own status on failure (nothing
# closed), close-task's 1 and 2 passed through, 2 for usage.
TASK_DONE="$EP_SCRIPTS/task-done"

td() { local r="$1"; shift; ( cd "$r" && bash "$TASK_DONE" "$@" ); }
comments_of() { cat "$ISSUES/$1.comments" 2>/dev/null || true; }

# --- the success path ---
TD1="$(mkclose td1)"; TD1_BASE="$(git -C "$TD1" rev-parse HEAD)"
printf '%s' '[{"id":"ccp-td.1.1","status":"in_progress"}]' > "$ISSUES/ccp-td.1.1.json"
add_task_commit "$TD1"
task_done_closes_and_records() {
  local out; out="$(td "$TD1" ccp-td.1.1 "$TD1_BASE" -- sh -c 'echo running; echo "3 passed"')" || return 1
  [ "$(jq -r '.[0].status' "$ISSUES/ccp-td.1.1.json" 2>/dev/null)" = "closed" ] || { echo '       not closed'; return 1; }
  [ "$(git -C "$TD1" rev-list --count HEAD)" = "2" ] || { echo '       history grew'; return 1; }
  local want; want="commits $(git -C "$TD1" rev-parse --short=7 "$TD1_BASE")..$(git -C "$TD1" rev-parse --short=7 HEAD), tests: sh -c 'echo running; echo \"3 passed\"' → exit 0 — 3 passed"
  [ "$(comments_of ccp-td.1.1)" = "$want" ] || { printf '       comment: %s\n       wanted:  %s\n' "$(comments_of ccp-td.1.1)" "$want"; return 1; }
  printf '%s' "$out" | grep -qF '3 passed' || { echo '       did not print the tail'; return 1; }
}
task_done_keeps_the_log_in_the_epic_workspace() {
  grep -qF '3 passed' "$TD1/.superpowers/sdd/ccp-td/ccp-td.1.1-tests.log"
}

# --- a failing test command changes nothing ---
TD2="$(mkclose td2)"; TD2_BASE="$(git -C "$TD2" rev-parse HEAD)"
add_task_commit "$TD2"
printf '%s' '[{"id":"ccp-td.1.2","status":"in_progress"}]' > "$ISSUES/ccp-td.1.2.json"
TD2_HEAD="$(git -C "$TD2" rev-parse HEAD)"
task_done_failing_tests_close_nothing() {
  exits_with 7 td "$TD2" ccp-td.1.2 "$TD2_BASE" -- sh -c 'echo boom; exit 7' || return 1
  [ "$(jq -r '.[0].status' "$ISSUES/ccp-td.1.2.json")" = "in_progress" ] || { echo '       closed anyway'; return 1; }
  [ "$(git -C "$TD2" rev-parse HEAD)" = "$TD2_HEAD" ] || { echo '       HEAD moved'; return 1; }
  [ -z "$(comments_of ccp-td.1.2)" ] || { echo '       commented anyway'; return 1; }
}

# --- close-task's exit 1 passes through: a staged stranger ---
TD3="$(mkclose td3)"; TD3_BASE="$(git -C "$TD3" rev-parse HEAD)"
add_task_commit "$TD3"
printf 'stray\n' > "$TD3/stray.txt"; git -C "$TD3" add stray.txt
task_done_passes_close_task_refusal_through() {
  exits_with 1 td "$TD3" ccp-td.1.3 "$TD3_BASE" -- true || return 1
  [ -z "$(comments_of ccp-td.1.3)" ] || { echo '       commented on a refused close'; return 1; }
}

# --- close-task's exit 2 passes through: the task made no commit ---
TD4="$(mkclose td4)"; TD4_BASE="$(git -C "$TD4" rev-parse HEAD)"
task_done_passes_close_task_exit_two_through() {
  exits_with 2 td "$TD4" ccp-td.1.4 "$TD4_BASE" -- true || return 1
  comments_of ccp-td.1.4 | grep -qF 'tests: true → exit 0 (no output)' \
    || { printf '       comment: %s\n' "$(comments_of ccp-td.1.4)"; return 1; }
}

# --- run from a subdirectory: the workspace is the repo root's ---
TD5="$(mkclose td5)"; TD5_BASE="$(git -C "$TD5" rev-parse HEAD)"
add_task_commit "$TD5"; mkdir -p "$TD5/sub/dir"
task_done_uses_the_repo_root_workspace() {
  ( cd "$TD5/sub/dir" && bash "$TASK_DONE" ccp-td.1.5 "$TD5_BASE" -- echo ok ) > /dev/null 2>&1 || return 1
  [ -f "$TD5/.superpowers/sdd/ccp-td/ccp-td.1.5-tests.log" ] || { echo '       log not under the repo root'; return 1; }
  [ ! -e "$TD5/sub/dir/.superpowers" ] || { echo '       workspace created under the cwd'; return 1; }
}

# --- the provenance comment itself fails: the task stays closed, exit 2 ---
TD6="$(mkclose td6)"; TD6_BASE="$(git -C "$TD6" rev-parse HEAD)"
add_task_commit "$TD6"
printf '%s' '[{"id":"ccp-td.1.6","status":"in_progress"}]' > "$ISSUES/ccp-td.1.6.json"
task_done_reports_a_failed_comment_as_exit_two() {
  touch "$ISSUES/.fail-comments"
  exits_with 2 td "$TD6" ccp-td.1.6 "$TD6_BASE" -- true || { rm -f "$ISSUES/.fail-comments"; return 1; }
  local ok=0
  [ "$(jq -r '.[0].status' "$ISSUES/ccp-td.1.6.json" 2>/dev/null)" = "closed" ] || { echo '       not closed'; ok=1; }
  rm -f "$ISSUES/.fail-comments"
  return "$ok"
}

# --- a \r-redrawn progress log: the comment stays short ---
# A test runner that redraws one progress line with \r writes a single
# "line" hundreds of KB long. Carried whole into `br comments add`, that hits
# the per-argument limit (E2BIG) and the task loses its provenance. The
# comment keeps the last non-blank redraw, ANSI-stripped, capped in length.
TD21="$(mkclose td21)"; TD21_BASE="$(git -C "$TD21" rev-parse HEAD)"
add_task_commit "$TD21"
printf '%s' '[{"id":"ccp-td.1.21","status":"in_progress"}]' > "$ISSUES/ccp-td.1.21.json"
task_done_bounds_a_carriage_return_progress_line() {
  exits_with 0 td "$TD21" ccp-td.1.21 "$TD21_BASE" -- \
    awk 'BEGIN { for (i = 0; i < 50000; i++) printf "progress %06d\r", i; printf "\033[32m5 passed\033[0m\r\n" }' \
    || return 1
  local c; c="$(comments_of ccp-td.1.21)"
  [ "${#c}" -lt 600 ] || { printf '       comment is %s chars\n' "${#c}"; return 1; }
  printf '%s' "$c" | grep -q '→ exit 0 — 5 passed$' || { printf '       comment: %.300s\n' "$c"; return 1; }
}
# One plain long last line is capped too.
TD22="$(mkclose td22)"; TD22_BASE="$(git -C "$TD22" rev-parse HEAD)"
add_task_commit "$TD22"
printf '%s' '[{"id":"ccp-td.1.22","status":"in_progress"}]' > "$ISSUES/ccp-td.1.22.json"
task_done_caps_a_long_last_line() {
  exits_with 0 td "$TD22" ccp-td.1.22 "$TD22_BASE" -- \
    awk 'BEGIN { for (i = 0; i < 5000; i++) printf "x"; printf "\n" }' || return 1
  local c; c="$(comments_of ccp-td.1.22)"
  [ "${#c}" -lt 600 ] || { printf '       comment is %s chars\n' "${#c}"; return 1; }
}

task_done_rejects_a_missing_separator() { exits_with 2 td "$TD1" ccp-td.1.9 "$TD1_BASE" true; }
task_done_rejects_a_bad_base()          { exits_with 2 td "$TD1" ccp-td.1.9 not-a-sha -- true; }
task_done_rejects_an_id_without_an_epic_root() { exits_with 2 td "$TD1" ccptd "$TD1_BASE" -- true; }
task_done_invokes_siblings_via_bash() {
  grep -qF '"${BASH:-bash}" "$sdd/close-task"' "$TASK_DONE" &&
  grep -qF '"${BASH:-bash}" "$sdd/sdd-workspace"' "$TASK_DONE"
}

check "task-done closes the task and records provenance"          task_done_closes_and_records
check "task-done keeps the test log in the epic workspace"        task_done_keeps_the_log_in_the_epic_workspace
check "task-done on failing tests closes and records nothing"     task_done_failing_tests_close_nothing
check "task-done passes close-task's refusal (exit 1) through"    task_done_passes_close_task_refusal_through
check "task-done passes close-task's exit 2 through, still recording" task_done_passes_close_task_exit_two_through
check "task-done from a subdirectory uses the repo-root workspace" task_done_uses_the_repo_root_workspace
check "task-done reports a failed provenance comment as exit 2 (task is closed)" task_done_reports_a_failed_comment_as_exit_two
check "task-done bounds a \\r-redrawn progress line in the comment" task_done_bounds_a_carriage_return_progress_line
check "task-done caps a long last output line in the comment"     task_done_caps_a_long_last_line
check "task-done rejects a missing -- separator (exit 2)"         task_done_rejects_a_missing_separator
check "task-done rejects a bad BASE (exit 2)"                     task_done_rejects_a_bad_base
check "task-done rejects an id with no epic root (exit 2)"        task_done_rejects_an_id_without_an_epic_root
check "task-done runs its siblings through bash"                  task_done_invokes_siblings_via_bash

# --- quiet on success -----------------------------------------------------------
# Every line a script prints stays in the controller's context for the rest of
# the session. On success each of the seven prints at most two lines, stdout and
# stderr together, and keeps its load-bearing line; the chatter of br and git is
# swallowed. (The fake br narrates like the real one: `update` on stderr, `comments
# add`, `sync` and `close` on stdout.) Failure output is pinned by the checks above.
lines_of() { printf '%s' "$1" | grep -c '' || true; }
at_most_two_lines() { # <label> <output>
  local n; n="$(lines_of "$2")"
  [ "$n" -le 2 ] || { printf '       %s printed %s lines:\n%s\n' "$1" "$n" "$2"; return 1; }
}

quiet_task_brief_prints_nothing() {
  local out; out="$(cd "$TS_REPO" && bash "$TASK_BRIEF" ccp-ts.1.1 2>&1)" || return 1
  [ -z "$out" ] || { printf '       printed: %s\n' "$out"; return 1; }
}
quiet_sdd_workspace_prints_the_path() {
  local out; out="$(cd "$WT" && "$SDD/sdd-workspace" br-quiet 2>&1)" || return 1
  at_most_two_lines sdd-workspace "$out" || return 1
  [ "$out" = "$WT/.superpowers/sdd/br-quiet" ] || { printf '       not the path: %s\n' "$out"; return 1; }
}
quiet_review_package_prints_the_path() {
  local out; out="$(cd "$WT" && "$SDD/review-package" br-quiet "$WT_BASE" HEAD 2>&1)" || return 1
  at_most_two_lines review-package "$out" || return 1
  [ -f "$out" ] || { printf '       not a file path: %s\n' "$out"; return 1; }
  case "$out" in "$WT"/.superpowers/sdd/br-quiet/review-*.diff) ;; *) printf '       unexpected path: %s\n' "$out"; return 1 ;; esac
}
QT_START="$(mkclose qts)"
printf '%s' '[{"id":"ccp-qt.1.1","status":"open","design":"body\n","acceptance_criteria":"ok\n"}]' > "$ISSUES/ccp-qt.1.1.json"
quiet_task_start_prints_the_base() {
  local out; out="$(ts "$QT_START" ccp-qt.1.1 2>&1)" || return 1
  at_most_two_lines task-start "$out" || return 1
  [ "$out" = "base: $(git -C "$QT_START" rev-parse HEAD)" ] || { printf '       output: %s\n' "$out"; return 1; }
}
QT_DONE="$(mkclose qtd)"; QT_DONE_BASE="$(git -C "$QT_DONE" rev-parse HEAD)"
add_task_commit "$QT_DONE"
printf '%s' '[{"id":"ccp-qt.1.2","status":"in_progress"}]' > "$ISSUES/ccp-qt.1.2.json"
quiet_task_done_prints_one_line() {
  local out; out="$(td "$QT_DONE" ccp-qt.1.2 "$QT_DONE_BASE" -- sh -c 'echo one; echo two; echo "3 passed"' 2>&1)" || return 1
  at_most_two_lines task-done "$out" || return 1
  printf '%s' "$out" | grep -qF '3 passed' || { printf '       no result line: %s\n' "$out"; return 1; }
}
quiet_task_done_failure_still_prints_the_tail() {
  local out rc=0
  out="$(td "$QT_DONE" ccp-qt.1.3 "$QT_DONE_BASE" -- sh -c 'echo boom-line; exit 7' 2>&1)" || rc=$?
  [ "$rc" -eq 7 ] && printf '%s' "$out" | grep -qF 'boom-line' &&
    printf '%s' "$out" | grep -qF 'NOT closed'
}
QT_CT="$(mkclose qct)"; QT_CT_BASE="$(git -C "$QT_CT" rev-parse HEAD)"
add_task_commit "$QT_CT"
quiet_close_task_prints_the_sha() {
  local out; out="$(ct "$QT_CT" ccp-qt.9 "review clean" "$QT_CT_BASE" 2>&1)" || return 1
  [ "$out" = "$(git -C "$QT_CT" rev-parse --short HEAD)" ] || { printf '       output: %s\n' "$out"; return 1; }
}
QT_CF="$(mkfeat qcf)"; QT_CF_BASE="$(git -C "$QT_CF" rev-parse HEAD)"
add_feature_commits "$QT_CF"
printf '%s' '[{"id":"ccp-qf","status":"open"}]' > "$ISSUES/ccp-qf.json"
quiet_close_feature_prints_the_sha() {
  local out; out="$(cf "$QT_CF" ccp-qf "feature done" "$QT_CF_BASE" "feat: quiet" 2>&1)" || return 1
  at_most_two_lines close-feature "$out" || return 1
  printf '%s' "$out" | grep -qxF "$(git -C "$QT_CF" rev-parse --short HEAD)" \
    || { printf '       no sha line: %s\n' "$out"; return 1; }
}
# A failure after the close still shows br's own words, not just ours.
QT_CT2="$(mkclose qct2)"; QT_CT2_BASE="$(git -C "$QT_CT2" rev-parse HEAD)"
add_task_commit "$QT_CT2"
quiet_close_task_failure_still_shows_brs_output() {
  local out rc=0
  touch "$ISSUES/.fail-sync"
  out="$(ct "$QT_CT2" ccp-qt.10 "review clean" "$QT_CT2_BASE" 2>&1)" || rc=$?
  rm -f "$ISSUES/.fail-sync"
  [ "$rc" -eq 2 ] && printf '%s' "$out" | grep -qF 'Error: sync failed' &&
    printf '%s' "$out" | grep -qF 'br sync --flush-only failed'
}

check "task-brief prints nothing on success"                      quiet_task_brief_prints_nothing
check "sdd-workspace prints only the path"                        quiet_sdd_workspace_prints_the_path
check "review-package prints only the file path"                  quiet_review_package_prints_the_path
check "task-start prints only base: <sha> (stderr included)"      quiet_task_start_prints_the_base
check "task-done prints one confirmation line on success"         quiet_task_done_prints_one_line
check "task-done still prints the test tail on failure"           quiet_task_done_failure_still_prints_the_tail
check "close-task prints only the short SHA (stderr included)"    quiet_close_task_prints_the_sha
check "close-feature prints at most two lines, the SHA among them" quiet_close_feature_prints_the_sha
check "close-task keeps br's own error text on failure"           quiet_close_task_failure_still_shows_brs_output

# --- task-done: quoting a rendered argument renders it retypeable --------------
# Only whitespace/"/;/|/& used to trigger quoting, and embedded single quotes
# were never escaped: `it's` rendered as `it's` (broken), `""` vanished, and
# `$HOME`/`tests/*.py`/`a>b` rendered bare (glob/expansion hazards if retyped).
# The fix quotes anything empty or containing a character outside
# [A-Za-z0-9_./:=@%+,-], escaping an embedded `'` as `'\''`.
TD7="$(mkclose td7)"; TD7_BASE="$(git -C "$TD7" rev-parse HEAD)"
printf '%s' '[{"id":"ccp-td.1.10","status":"in_progress"}]' > "$ISSUES/ccp-td.1.10.json"
add_task_commit "$TD7"
task_done_quotes_an_embedded_single_quote() {
  td "$TD7" ccp-td.1.10 "$TD7_BASE" -- echo -k "it's" > /dev/null || return 1
  local sq bs frag; sq="'"; bs='\'
  frag="tests: echo -k ${sq}it${sq}${bs}${sq}${sq}s${sq} →"
  comments_of ccp-td.1.10 | grep -qF "$frag" \
    || { printf '       comment: %s\n' "$(comments_of ccp-td.1.10)"; return 1; }
}

TD8="$(mkclose td8)"; TD8_BASE="$(git -C "$TD8" rev-parse HEAD)"
printf '%s' '[{"id":"ccp-td.1.11","status":"in_progress"}]' > "$ISSUES/ccp-td.1.11.json"
add_task_commit "$TD8"
task_done_quotes_an_empty_argument() {
  td "$TD8" ccp-td.1.11 "$TD8_BASE" -- true "" ok > /dev/null || return 1
  comments_of ccp-td.1.11 | grep -qF "tests: true '' ok →" \
    || { printf '       comment: %s\n' "$(comments_of ccp-td.1.11)"; return 1; }
}

TD9="$(mkclose td9)"; TD9_BASE="$(git -C "$TD9" rev-parse HEAD)"
printf '%s' '[{"id":"ccp-td.1.12","status":"in_progress"}]' > "$ISSUES/ccp-td.1.12.json"
add_task_commit "$TD9"
task_done_quotes_a_dollar_argument() {
  td "$TD9" ccp-td.1.12 "$TD9_BASE" -- echo '$HOME' > /dev/null || return 1
  comments_of ccp-td.1.12 | grep -qF "tests: echo '\$HOME' →" \
    || { printf '       comment: %s\n' "$(comments_of ccp-td.1.12)"; return 1; }
}

check "task-done quotes an embedded single quote (it's -> 'it'\\''s')" task_done_quotes_an_embedded_single_quote
check "task-done quotes an empty argument as ''"                       task_done_quotes_an_empty_argument
check "task-done quotes a \$-bearing argument"                          task_done_quotes_a_dollar_argument

# --- task-loop close wiring ---------------------------------------------------
# Both execution skills must route the post-review close through close-task, so
# the bead state lands inside the task's own commit rather than a chore: commit.
EXEC_PLANS="$PLUGIN_DIR/skills/executing-plans/SKILL.md"
SDD_SKILL="$PLUGIN_DIR/skills/subagent-driven-development/SKILL.md"
IMPL_PROMPT="$PLUGIN_DIR/skills/subagent-driven-development/implementer-prompt.md"
# SDD keeps its steps in SKILL.md and their mechanics in references/, read at the
# step. A check on moved text asserts the text in its reference AND the pointer
# to that reference in the step it belongs to: an agent on that step reads only
# what the step points at.
SDD_REFS="$PLUGIN_DIR/skills/subagent-driven-development/references"
# sdd_section <heading>: SKILL.md under that exact heading line, up to the next
# ##/### heading.
sdd_section() { awk -v h="$1" '$0 == h { p = 1; next } p && /^#{2,3} / { exit } p' "$SDD_SKILL"; }
# sdd_points_at <heading> <ref>: that step says to read references/<ref>.
sdd_points_at() {
  sdd_section "$1" | tr '\n' ' ' | tr -s ' ' | grep -qiF "read [references/$2](references/$2)" \
    || { printf '       no pointer to references/%s under %s\n' "$2" "$1"; return 1; }
}
# executing-plans does the same: its step mechanics (the pre-flight scan,
# task-done, close-feature, the Final Review and Finish) live in references/,
# and the step they belong to points at them.
EP_REFS="$PLUGIN_DIR/skills/executing-plans/references"
# ep_section <heading>: executing-plans' SKILL.md under that exact heading line,
# up to the next ##/### heading.
ep_section() { awk -v h="$1" '$0 == h { p = 1; next } p && /^#{2,3} / { exit } p' "$EXEC_PLANS"; }
# ep_points_at <heading> <ref>: that step says to read references/<ref>.
ep_points_at() {
  ep_section "$1" | tr '\n' ' ' | tr -s ' ' | grep -qiF "read [references/$2](references/$2)" \
    || { printf '       no pointer to references/%s under %s in executing-plans\n' "$2" "$1"; return 1; }
}
BRAINSTORMING="$PLUGIN_DIR/skills/brainstorming/SKILL.md"
# brainstorming keeps the sizes, the gates, the terminal states and the opt-out
# rule in SKILL.md; the beads mechanics and the judged plan skip's execution path
# live in references/, each read at the step that needs it.
BS_REFS="$PLUGIN_DIR/skills/brainstorming/references"
BS_BEADS="$BS_REFS/beads.md"
BS_SKIP="$BS_REFS/judged-plan-skip.md"
# bs_between <start-regex> <end-regex>: SKILL.md from the first line matching
# start up to (not including) the next line matching end.
bs_between() { BS_S="$1" BS_E="$2" awk 'BEGIN { s = ENVIRON["BS_S"]; e = ENVIRON["BS_E"] } !p && $0 ~ s { p = 1 } p && started && $0 ~ e { exit } p { started = 1; print }' "$BRAINSTORMING"; }
# bs_points_at <start-regex> <end-regex> <ref>: that stretch says to read
# references/<ref> (an #anchor on the link target is allowed).
bs_points_at() {
  bs_between "$1" "$2" | tr '\n' ' ' | tr -s ' ' | grep -qiF "read [references/$3](references/$3" \
    || { printf '       no pointer to references/%s at %s in brainstorming\n' "$3" "$1"; return 1; }
}
# The judged-plan-skip paragraph is where an agent learns the skip was approved.
bs_skip_points_at_its_reference() { bs_points_at '^\*\*The judged plan skip' '^$' judged-plan-skip.md; }

executing_plans_calls_close_task() {
  grep -qF '../subagent-driven-development/scripts/close-task' "$EP_REFS/completing-a-task.md" &&
    ep_points_at '### 4. Complete the task' completing-a-task.md
}
executing_plans_calls_close_feature() {
  grep -qF 'bash ../subagent-driven-development/scripts/close-feature <feature-id>' "$EP_REFS/closing-a-feature.md" &&
    ep_points_at '### 5. Close the feature' closing-a-feature.md
}
executing_plans_records_feature_base() { grep -qF 'FEATURE_BASE' "$EXEC_PLANS"; }
# The epic and the feature each get the started half of their lifecycle that
# only tasks had. Every one of these is pinned where it belongs rather than
# merely present in the file: the epic beside the lookup that finds it, the
# feature beside the FEATURE_BASE it shares a moment with. A bare-prose pattern
# passes just as well when the clause is moved to the end of the file, which is
# no assertion at all — the agent reads the line it is standing on.
executing_plans_marks_the_epic_started() {
  tr '\n' ' ' < "$EXEC_PLANS" | tr -s ' ' |
    grep -qF 'br list --type epic --label sp-active --json`, and mark it started: `br update <epic-id> --status in_progress`'
}
executing_plans_marks_the_feature_started() {
  tr '\n' ' ' < "$EXEC_PLANS" | tr -s ' ' |
    grep -qF 'FEATURE_BASE=$(git rev-parse HEAD) br update <feature-id> --status in_progress'
}
# Features 2..N start at the post-collapse reminder, not at the general rule
# further up the file: that reminder is the nearest instruction at the moment the
# next feature begins, so it has to carry the transition as well as the base.
# The pattern spans into the close-feature exit-code prose that immediately
# precedes the reminder, pinning it to that spot in the file rather than
# merely to its own text — a bare-prose pattern would pass just as happily on
# a paragraph moved to an appendix at the end of the file. Both live in step 5's
# reference, so step 5 must point at it.
executing_plans_marks_later_features_started() {
  tr '\n' ' ' < "$EP_REFS/closing-a-feature.md" | tr -s ' ' |
    grep -qF 'check `git log` before doing anything else. Then set `FEATURE_BASE=$(git rev-parse HEAD)` and mark the next feature started with `br update <feature-id> --status in_progress`' &&
    ep_points_at '### 5. Close the feature' closing-a-feature.md
}
brainstorming_skip_marks_the_epic_started() {
  tr '\n' ' ' < "$BS_SKIP" | tr -s ' ' |
    grep -qF 'for them to read. Instead: - mark the project started: `br update <epic-id> --status in_progress`' &&
    bs_skip_points_at_its_reference
}
brainstorming_skip_marks_the_feature_started() {
  tr '\n' ' ' < "$BS_SKIP" | tr -s ' ' |
    grep -qF 'one commit per feature, per [commit discipline](../../using-superpowers/references/commit-discipline.md). Record `FEATURE_BASE=$(git rev-parse HEAD)` and run `br update <feature-id> --status in_progress` before starting a feature' &&
    bs_skip_points_at_its_reference
}
# The skip's execution rules live only in the reference, so a session compacted
# mid-skip must be told to re-read it at each feature once the skip is approved.
brainstorming_skip_rereads_reference_at_each_feature() {
  bs_between '^\*\*The judged plan skip' '^$' | tr '\n' ' ' | tr -s ' ' \
    | grep -qF "Before you propose it, and again at each feature once it's approved, read [references/judged-plan-skip.md]" \
    || { echo '       the judged-skip pointer does not say to re-read the reference at each feature'; return 1; }
}
sdd_calls_close_task() {
  grep -qF 'bash scripts/close-task <task-id>' "$SDD_REFS/completing-a-task.md" &&
    sdd_points_at '### 5. Complete the task' completing-a-task.md
}
sdd_calls_close_feature() {
  grep -qF 'bash scripts/close-feature <feature-id>' "$SDD_REFS/closing-a-feature.md" &&
    sdd_points_at '### 6. Close the feature' closing-a-feature.md
}
sdd_records_a_feature_base() {
  grep -qF 'record the same value a second time as FEATURE_BASE' "$SDD_REFS/dispatching-the-implementer.md" &&
    sdd_points_at '### 1. Dispatch the implementer' dispatching-the-implementer.md
}

sdd_marks_the_epic_started() {
  tr '\n' ' ' < "$SDD_REFS/setup.md" | tr -s ' ' |
    grep -qF 'br list --type epic --label sp-active --json` → `<epic-id>`. Mark the project started: `br update <epic-id> --status in_progress`' &&
    sdd_points_at '## Setup' setup.md
}
sdd_marks_the_feature_started() {
  tr '\n' ' ' < "$SDD_REFS/dispatching-the-implementer.md" | tr -s ' ' |
    grep -qF 'mark the feature started in the same breath: `br update <feature-id> --status in_progress`' &&
    sdd_points_at '### 1. Dispatch the implementer' dispatching-the-implementer.md
}
# The same post-collapse reminder, in the skill that dispatches the next
# feature's first task. As above, the pattern spans into the preceding
# close-feature exit-code prose so it pins the reminder's position in the
# file, not just its text — proof: cutting this paragraph out and
# re-appending it under an `## Appendix` heading must fail this check. Both
# live in step 6's reference, so step 6 must point at it.
sdd_marks_later_features_started() {
  tr '\n' ' ' < "$SDD_REFS/closing-a-feature.md" | tr -s ' ' |
    grep -qF 'check `git log` before doing anything else. Then set `FEATURE_BASE` to the new HEAD and mark the next feature started with `br update <feature-id> --status in_progress`' &&
    sdd_points_at '### 6. Close the feature' closing-a-feature.md
}

WRITING_PLANS="$PLUGIN_DIR/skills/writing-plans/SKILL.md"

# The collapse range is FEATURE_BASE..HEAD. Interleaved features would put a
# neighbour's commits inside it, so the contiguity rule is what makes the
# executor's collapse safe — it has to be stated where plans are written.
writing_plans_requires_contiguous_features() {
  grep -qF 'contiguous' "$WRITING_PLANS"
}
writing_plans_names_the_feature_commit_unit() {
  grep -qF 'feature boundary' "$WRITING_PLANS"
}

COMMIT_DISCIPLINE="$PLUGIN_DIR/skills/using-superpowers/references/commit-discipline.md"

# The reference is what every other skill cites, so the vocabulary has to be
# there literally — a skill that says "collapse at the feature boundary" is
# pointing at words this file must actually contain.
discipline_names_the_feature_as_the_commit_unit() {
  grep -qF 'The feature bead is the commit unit' "$COMMIT_DISCIPLINE"
}
discipline_documents_close_feature() {
  grep -qF 'close-feature' "$COMMIT_DISCIPLINE"
}
# The fix-loop prohibition is load-bearing: amending FIX_BASE destroys the
# package the scoped re-review diffs against. The collapse must not have
# quietly repealed it.
discipline_keeps_the_fix_loop_prohibition() {
  grep -qF 'never an amend of the previous round' "$COMMIT_DISCIPLINE"
}

# The controller needs the base to hand to close-task; executing-plans never
# recorded one before, so the instruction to capture it has to be there too.
executing_plans_records_a_base() { grep -qF 'git rev-parse HEAD' "$EXEC_PLANS"; }

# Provenance must name the commit that exists after the amend, not the one the
# implementer reported before it.
sdd_records_the_post_amend_sha() {
  grep -qF 'post-amend' "$SDD_REFS/completing-a-task.md" &&
    sdd_points_at '### 5. Complete the task' completing-a-task.md
}

# A dispatched subagent's cwd is the project repo, not the plugin, so a path
# into the plugin resolves to nothing. The prompt template must carry the rules
# itself — including the published-history guard, with the command that tests it.
implementer_states_the_rules_inline() {
  ! grep -qF 'references/commit-discipline.md' "$IMPL_PROMPT" \
    || { echo '       still points at an unresolvable plugin path'; return 1; }
  grep -qF 'git branch -r --contains HEAD' "$IMPL_PROMPT" \
    || { echo '       no published-history guard'; return 1; }
}
implementer_is_told_not_to_amend_after_review() {
  grep -qF 'Never amend a commit the reviewer has already seen' "$IMPL_PROMPT"
}

# Observed in this very epic: an implementer closed its own task bead before the
# review ran, pre-empting the gate. The prompt has to say so out loud.
implementer_is_told_not_to_close_its_own_bead() {
  grep -qF 'Never close your own task bead' "$IMPL_PROMPT"
}

check "executing-plans closes via close-task"            executing_plans_calls_close_task
check "executing-plans records a base sha"               executing_plans_records_a_base
check "executing-plans collapses via close-feature" executing_plans_calls_close_feature
check "executing-plans records FEATURE_BASE"        executing_plans_records_feature_base
check "executing-plans marks the epic started"        executing_plans_marks_the_epic_started
check "executing-plans marks the feature started"     executing_plans_marks_the_feature_started
check "executing-plans marks features 2..N started"   executing_plans_marks_later_features_started
check "brainstorming's skip path marks the epic started" brainstorming_skip_marks_the_epic_started
check "brainstorming's skip path marks the feature started" brainstorming_skip_marks_the_feature_started
check "brainstorming's skip pointer re-reads the reference at each feature" brainstorming_skip_rereads_reference_at_each_feature
check "subagent-driven-development closes via close-task" sdd_calls_close_task
check "subagent-driven-development records the post-amend sha" sdd_records_the_post_amend_sha
check "subagent-driven-development collapses via close-feature" sdd_calls_close_feature
check "subagent-driven-development records FEATURE_BASE"        sdd_records_a_feature_base
check "subagent-driven-development marks the epic started"    sdd_marks_the_epic_started
check "subagent-driven-development marks the feature started" sdd_marks_the_feature_started
check "subagent-driven-development marks features 2..N started" sdd_marks_later_features_started
check "implementer-prompt states the commit rules inline" implementer_states_the_rules_inline
check "implementer-prompt forbids amending after review" implementer_is_told_not_to_amend_after_review
check "implementer-prompt forbids closing its own bead"  implementer_is_told_not_to_close_its_own_bead
check "commit-discipline names the feature as the commit unit" discipline_names_the_feature_as_the_commit_unit
check "commit-discipline documents close-feature"              discipline_documents_close_feature
check "commit-discipline keeps the fix-loop amend prohibition" discipline_keeps_the_fix_loop_prohibition
check "writing-plans requires each feature's tasks to be contiguous" writing_plans_requires_contiguous_features
check "writing-plans names the feature boundary"                     writing_plans_names_the_feature_commit_unit

# --- SDD's references: each read at its step -----------------------------------
# Upstream v7.0.1 moved SDD's single-step sections into references/ that the step
# points at; the fork's step mechanics (Setup, the implementer and reviewer
# dispatches, close-task, close-feature) went the same way to keep SKILL.md under
# the compaction cut. A pointer anywhere but
# its step is one an agent on that step never reads, and a reference nothing
# points at is never read at all.
sdd_references_are_read_at_their_step() {
  local f bad=0
  sdd_points_at '## Setup' setup.md                            || bad=1
  sdd_points_at '## Setup' resuming.md                         || bad=1
  sdd_points_at '## Setup' preflight.md                        || bad=1
  sdd_points_at '## The Task Loop' batching.md                 || bad=1
  sdd_points_at '### 1. Dispatch the implementer' dispatching-the-implementer.md || bad=1
  sdd_points_at '### 2. Handle the report' handling-reports.md || bad=1
  sdd_points_at '### 3. Review the task' reviewing-the-task.md || bad=1
  sdd_points_at '### 3. Review the task' cannot-verify.md      || bad=1
  sdd_points_at '### 4. The fix loop' fix-loop.md              || bad=1
  sdd_points_at '### 5. Complete the task' completing-a-task.md || bad=1
  sdd_points_at '### 6. Close the feature' closing-a-feature.md || bad=1
  sdd_points_at '## Final Review' final-review.md              || bad=1
  for f in "$SDD_REFS"/*.md; do
    grep -qF "(references/$(basename "$f"))" "$SDD_SKILL" \
      || { printf '       nothing in SKILL.md points at references/%s\n' "$(basename "$f")"; bad=1; }
  done
  grep -qF '"Fix loop: read references/fix-loop.md before every round"' "$SDD_SKILL" \
    || { echo '       the process graph does not send the fix loop to its reference'; bad=1; }
  grep -qF '"Final review and finish: read references/final-review.md"' "$SDD_SKILL" \
    || { echo '       the process graph does not send the final review to its reference'; bad=1; }
  # The fix loop's reference is re-read every round: compaction erases the cap.
  sdd_section '### 4. The fix loop' | tr '\n' ' ' | tr -s ' ' | grep -qF 'Read it again before every round' \
    || { echo '       step 4 does not re-read the fix loop every round'; bad=1; }
  [ "$bad" -eq 0 ]
}
# Each reference still states the rule it carried out of SKILL.md.
sdd_references_keep_their_rules() {
  local ref want bad=0
  while IFS='|' read -r ref want; do
    tr '\n' ' ' < "$SDD_REFS/$ref" | tr -s ' ' | grep -qF -- "$want" \
      || { printf '       %s lost: %s\n' "$ref" "$want"; bad=1; }
  done <<'RULES'
setup.md|Another epic's directory is never yours to read or write.
setup.md|you cannot rule without it
resuming.md|A feature with closed tasks but no closed status is mid-flight
preflight.md|"The scan is clean" without those rows is not a scan you ran.
batching.md|each task in the batch still gets its own bead status, provenance comment and `close-task`
dispatching-the-implementer.md|Never dispatch multiple implementation subagents in parallel (conflicts).
dispatching-the-implementer.md|the implementer never dispatches subagents
handling-reports.md|If the implementer said it's stuck, something needs to change.
reviewing-the-task.md|Never dispatch a task reviewer without a diff file.
reviewing-the-task.md|you are pre-judging, usually to spare yourself a review loop.
cannot-verify.md|treat it as a failed spec review
fix-loop.md|Five rounds maximum per task
fix-loop.md|minor (deferred): <file:line> — <the finding, quoted in full>
fix-loop.md|Adjudicate only at the cap.
completing-a-task.md|None of those commits reaches the branch.
final-review.md|There is no second fix wave
RULES
  [ "$bad" -eq 0 ]
}
# An approved review can still carry Minor findings. They never enter the fix
# loop, so the route that records them (fix-loop.md's first) needs a pointer
# where the review comes back, or a clean-with-Minors task discards them and the
# final reviewer is pointed at deferred-minor comments nobody wrote.
sdd_minor_findings_are_recorded_off_the_loop() {
  sdd_points_at '### 3. Review the task' fix-loop.md || return 1
  sdd_section '### 3. Review the task' | tr '\n' ' ' | tr -s ' ' |
    grep -qF 'Minor findings never enter the loop, even on an approved review: read [references/fix-loop.md](references/fix-loop.md)' \
    || { echo '       step 3 does not route Minor findings to fix-loop.md'"'"'s first route'; return 1; }
}
# A controller compacted mid-epic keeps SKILL.md but never re-runs Setup, so the
# recovery rules live in SKILL.md's Setup, and the resume pointer names compaction.
sdd_recovery_rules_survive_compaction() {
  local s bad=0
  s="$(sdd_section '## Setup' | tr '\n' ' ' | tr -s ' ')"
  printf '%s' "$s" | grep -qF 'After compaction, trust `br epic status` / `br show` and `git log` over your own recollection.' \
    || { echo '       the recovery map is not in SKILL.md'"'"'s Setup'; bad=1; }
  printf '%s' "$s" | grep -qF 'A task whose status is `closed` is DONE — never re-dispatch it' \
    || { echo '       closed-is-DONE is not in SKILL.md'"'"'s Setup'; bad=1; }
  printf '%s' "$s" | grep -qF 'a resumed session, or after compaction — read [references/resuming.md](references/resuming.md)' \
    || { echo '       the resume pointer does not cover compaction'; bad=1; }
  [ "$bad" -eq 0 ]
}
check "SDD reads each reference at its own step"     sdd_references_are_read_at_their_step
check "SDD records Minor findings off the fix loop, from step 3" sdd_minor_findings_are_recorded_off_the_loop
check "SDD's recovery rules stay in SKILL.md's Setup"           sdd_recovery_rules_survive_compaction
check "SDD's references keep the rules they carried" sdd_references_keep_their_rules

# --- executing-plans' references: each read at its step -------------------------
# The same split for the Native executor: a pointer anywhere but its step is one
# an agent on that step never reads, and a reference nothing points at is never
# read at all. Steps 4 and 5 run once per task and per feature, so their
# pointers say to read the reference every time.
ep_references_are_read_at_their_step() {
  local f bad=0
  ep_points_at '## Setup' preflight.md                         || bad=1
  ep_points_at '### 4. Complete the task' completing-a-task.md || bad=1
  ep_points_at '### 5. Close the feature' closing-a-feature.md || bad=1
  ep_points_at '## Final Review' final-review.md               || bad=1
  for f in "$EP_REFS"/*.md; do
    grep -qF "(references/$(basename "$f"))" "$EXEC_PLANS" \
      || { printf '       nothing in SKILL.md points at references/%s\n' "$(basename "$f")"; bad=1; }
  done
  ep_section '### 4. Complete the task' | tr '\n' ' ' | tr -s ' ' | grep -qF 'every time' \
    || { echo '       step 4 does not read its reference every time'; bad=1; }
  ep_section '### 5. Close the feature' | tr '\n' ' ' | tr -s ' ' | grep -qF 'every time' \
    || { echo '       step 5 does not read its reference every time'; bad=1; }
  [ "$bad" -eq 0 ]
}
# Each reference still states the rule it carried out of SKILL.md.
ep_references_keep_their_rules() {
  local ref want bad=0
  while IFS='|' read -r ref want; do
    tr '\n' ' ' < "$EP_REFS/$ref" | tr -s ' ' | grep -qF -- "$want" \
      || { printf '       %s lost: %s\n' "$ref" "$want"; bad=1; }
  done <<'RULES'
preflight.md|a plan whose tasks share nothing gets the single line `no shared interfaces`
preflight.md|Each task's own text is checked when you read its brief, not here.
completing-a-task.md|record provenance against the commit already there instead of running it again
closing-a-feature.md|A documented outcome, not something to retry.
final-review.md|Do not skip it, and do not replace it with your own read of the diff.
final-review.md|Minors never enter the fix pass, and never become rulings
final-review.md|There is no second fix pass.
final-review.md|Sibling directories belong to other epics; leave them alone.
RULES
  [ "$bad" -eq 0 ]
}
# A compacted session keeps SKILL.md but never re-runs Setup, so the recovery
# rules and the stops stay in SKILL.md.
ep_recovery_rules_survive_compaction() {
  local s norm bad=0
  s="$(ep_section '## Setup' | tr '\n' ' ' | tr -s ' ')"
  printf '%s' "$s" | grep -qF 'After compaction, trust `br epic status`, `br show` and `git log` over your own recollection.' \
    || { echo '       the recovery map is not in SKILL.md'"'"'s Setup'; bad=1; }
  printf '%s' "$s" | grep -qF 'A task whose bead is closed is done — do not redo it' \
    || { echo '       closed-is-done is not in SKILL.md'"'"'s Setup'; bad=1; }
  norm="$(tr '\n' ' ' < "$EXEC_PLANS" | tr -s ' ')"
  printf '%s' "$norm" | grep -qF 'Four things stop you, and only these' \
    || { echo '       the stop classes left SKILL.md'; bad=1; }
  printf '%s' "$norm" | grep -qF '**Rulings, not stalls.**' \
    || { echo '       the rulings block left SKILL.md'; bad=1; }
  [ "$bad" -eq 0 ]
}
# Upstream v7.0.1 dropped the Example Workflow; the fork's goes with it.
ep_has_no_example_workflow() { ! grep -qF '## Example Workflow' "$EXEC_PLANS"; }
check "executing-plans reads each reference at its own step"     ep_references_are_read_at_their_step
check "executing-plans' references keep the rules they carried"  ep_references_keep_their_rules
check "executing-plans' recovery rules and stops stay in SKILL.md" ep_recovery_rules_survive_compaction
check "executing-plans has no Example Workflow"                  ep_has_no_example_workflow

# --- executing-plans is Native execution on beads (v6.4.1) -----------------------
executing_plans_is_native() {
  local norm; norm="$(tr '\n' ' ' < "$EXEC_PLANS" | tr -s ' ')"
  grep -qF 'your human partner chose Native (inline) execution' "$EXEC_PLANS" \
    || { echo '       description does not name Native'; return 1; }
  printf '%s' "$norm" | grep -qF 'Do not pause to check in with your human partner between tasks.' \
    || { echo '       still pauses between tasks'; return 1; }
  ! grep -qiF 'batch execution with checkpoints' "$EXEC_PLANS" \
    || { echo '       still describes checkpointed batches'; return 1; }
}
executing_plans_uses_its_helpers() {
  grep -qF 'bash scripts/task-start <task-id>' "$EXEC_PLANS" &&
  grep -qF 'bash scripts/task-done <task-id> "$BASE" -- <test command>' "$EP_REFS/completing-a-task.md" &&
  ep_points_at '### 4. Complete the task' completing-a-task.md
}
executing_plans_final_review_is_gated() {
  ep_points_at '## Final Review' final-review.md || return 1
  local norm; norm="$(tr '\n' ' ' < "$EP_REFS/final-review.md" | tr -s ' ')"
  printf '%s' "$norm" | grep -qF 'the Review Focus lines from the epic'"'"'s `notes` verbatim' \
    || { echo '       reviewer is not handed the Review Focus'; return 1; }
  printf '%s' "$norm" | grep -qF 'Its "Declined to judge" list is yours too' \
    || { echo '       declined-to-judge lines are not ruled on'; return 1; }
  printf '%s' "$norm" | grep -qF 'in ONE pass' \
    || { echo '       fix pass is not bounded to one'; return 1; }
}
# The Finish roll-up is run, not just grepped: it must surface a ruling and a
# deferred minor from a closed child as well as the epic itself.
exec_finish_rollup_command() {
  ep_points_at '## Final Review' final-review.md > /dev/null || return 0
  sed -n '/^### Finish$/,$p' "$EP_REFS/final-review.md" |
    sed -n '/^```bash$/,/^```$/p' | sed '1d;$d'
}
printf '%s' '[{"id":"ccp-native","status":"open","comments":[{"text":"minor (deferred): README lacks an example"}]}]' > "$ISSUES/ccp-native.json"
printf '%s' '[{"id":"ccp-native.1.1","status":"closed","comments":[{"text":"commits a..b, tests: x → ok"},{"text":"Ruling: rename — typo — one rename"}]}]' > "$ISSUES/ccp-native.1.1.json"
exec_finish_rollup_finds_rulings_and_minors() {
  local cmd out
  cmd="$(exec_finish_rollup_command | sed 's/<epic-id>/ccp-native/g')"
  [ -n "$cmd" ] || { echo '       no roll-up command under ## Finish'; return 1; }
  out="$(bash -c "$cmd")" || return 1
  printf '%s\n' "$out" | grep -qF 'ccp-native.1.1: Ruling: rename — typo — one rename' \
    || { echo '       closed-child ruling missing'; return 1; }
  printf '%s\n' "$out" | grep -qF 'ccp-native: minor (deferred): README lacks an example' \
    || { echo '       deferred minor missing'; return 1; }
  ! printf '%s\n' "$out" | grep -qF 'commits a..b' \
    || { echo '       provenance leaked into the roll-up'; return 1; }
}
# task-done passes through the test command's own exit status on failure, which
# can collide with 1 or 2 — the same codes the bullets below use for close-task
# outcomes. The prose must tell the agent to read stderr first, before trusting
# either bullet.
executing_plans_reads_stderr_before_the_exit_code() {
  ep_points_at '### 4. Complete the task' completing-a-task.md || return 1
  local norm; norm="$(tr '\n' ' ' < "$EP_REFS/completing-a-task.md" | tr -s ' ')"
  printf '%s' "$norm" | grep -qF "Read task-done's stderr before its exit code." \
    || { echo '       does not say to read stderr before the exit code'; return 1; }
  printf '%s' "$norm" | grep -qF 'whatever N is' \
    || { echo '       does not say the codes below apply only absent that line'; return 1; }
}
check "executing-plans is Native execution"                     executing_plans_is_native
check "executing-plans drives task-start and task-done"         executing_plans_uses_its_helpers
check "executing-plans gates the final review"                  executing_plans_final_review_is_gated
check "executing-plans' roll-up finds rulings and deferred minors" exec_finish_rollup_finds_rulings_and_minors
check "executing-plans reads task-done's stderr before its exit code" executing_plans_reads_stderr_before_the_exit_code

# --- recorded start: MERGE_BASE, and review-package's exit 3 (final review) ----
# Work on this repo's own main branch, per its own workflow: MERGE_BASE = "git
# merge-base main HEAD" then equals HEAD, and review-package (correctly) exits 3
# "empty commit range". Setup now records the epic's start SHA once, and Final
# Review reads it back instead of assuming a feature branch; no skill prose may
# call review-package with BASE == HEAD on a normal path, and both skills say
# what review-package's exit 3 means.
START_COMMENT_PIN='Record where the work starts, once — unless the epic already carries a comment beginning `start:` (a resumed session reuses it): `br comments add <epic-id> "start: $(git rev-parse HEAD)"`. This is the Final Review'"'"'s MERGE_BASE.'
MERGE_BASE_EXIT3_PIN='Fall back to `git merge-base main HEAD` only for a feature branch whose epic predates the `start:` comment. `review-package` exits 3 for two distinct causes: `empty commit range` means BASE is HEAD — you are on the base branch without a recorded start, or the task made no commit (nothing to review; say so and move on); `HEAD is not a descendant of BASE` means the wrong branch or a rewritten base — stop and check `git log`.'

records_the_epic_start_comment() {
  local f norm bad=0
  for f in "$EXEC_PLANS" "$SDD_REFS/setup.md"; do
    norm="$(tr '\n' ' ' < "$f" | tr -s ' ')"
    printf '%s' "$norm" | grep -qF "$START_COMMENT_PIN" \
      || { printf '       Setup does not record the start: comment: %s\n' "${f#"$PLUGIN_DIR"/}"; bad=1; }
  done
  sdd_points_at '## Setup' setup.md || bad=1
  [ "$bad" -eq 0 ]
}
merge_base_reads_the_start_comment_and_exit3_is_documented() {
  local f norm bad=0
  for f in "$EP_REFS/final-review.md" "$SDD_REFS/final-review.md"; do
    norm="$(tr '\n' ' ' < "$f" | tr -s ' ')"
    printf '%s' "$norm" | grep -qF "$MERGE_BASE_EXIT3_PIN" \
      || { printf '       Final Review does not define MERGE_BASE from start:, or exit 3 is undocumented: %s\n' "${f#"$PLUGIN_DIR"/}"; bad=1; }
  done
  sdd_points_at '## Final Review' final-review.md || bad=1
  ep_points_at '## Final Review' final-review.md || bad=1
  [ "$bad" -eq 0 ]
}
check "executing-plans and subagent-driven-development record the epic's start SHA in Setup" records_the_epic_start_comment
check "both skills read MERGE_BASE from start: and document review-package's exit 3" merge_base_reads_the_start_comment_and_exit3_is_documented

# The jq expression is run, not just grepped — it has to actually resolve the
# epic's `start:` comment to the SHA, against the fake `br` both skills' own
# scripts are tested against.
extract_fenced_after() {
  local file="$1" marker="$2"
  awk -v marker="$marker" '
    index($0, marker) { found=1 }
    found && /^```bash$/ { incode=1; next }
    incode && /^```$/ { exit }
    incode { print }
  ' "$file"
}
printf '%s' '[{"id":"ccp-mb","comments":[{"text":"preflight scan clean"},{"text":"start: 0123456"}]}]' > "$ISSUES/ccp-mb.json"
start_comment_jq_prints_the_sha() {
  local f script out bad=0
  for f in "$EP_REFS/final-review.md" "$SDD_REFS/final-review.md"; do
    local cmd; cmd="$(extract_fenced_after "$f" "is the SHA in the epic" | sed 's/<epic-id>/ccp-mb/g')"
    [ -n "$cmd" ] || { printf '       no start: MERGE_BASE command found: %s\n' "${f#"$PLUGIN_DIR"/}"; bad=1; continue; }
    script="$cmd
printf '%s' \"\$MERGE_BASE\""
    out="$(bash -c "$script")" || { printf '       command failed: %s\n' "${f#"$PLUGIN_DIR"/}"; bad=1; continue; }
    [ "$out" = "0123456" ] || { printf '       got %s, wanted 0123456: %s\n' "$out" "${f#"$PLUGIN_DIR"/}"; bad=1; }
  done
  [ "$bad" -eq 0 ]
}
check "the start: MERGE_BASE expression resolves the epic's recorded SHA" start_comment_jq_prints_the_sha

# --- task-start's exit codes, and task-start/task-done's true working directory
# task-start/task-done must run with the repo as cwd (task-done runs the test
# command in it), not "from this skill's directory" as the prose used to claim.
# And task-start's non-zero exits are not only exit 3.
# task-start's wording sits at step 1 in SKILL.md; task-done's moved with step 4
# into completing-a-task.md, which step 4 points at.
task_start_and_task_done_run_from_the_repo_root() {
  local f norm n
  for f in "$EXEC_PLANS" "$EP_REFS/completing-a-task.md"; do
    norm="$(tr '\n' ' ' < "$f" | tr -s ' ')"
    n="$(printf '%s' "$norm" | grep -oF "the script lives in this skill's directory, but runs with the repository root as the working directory" | wc -l | tr -d ' ')"
    [ "$n" -ge 1 ] || { printf '       run-from-repo-root wording is missing: %s\n' "${f#"$PLUGIN_DIR"/}"; return 1; }
  done
  ep_section '### 1. Take the task' | tr '\n' ' ' | tr -s ' ' | grep -qF 'spelled out in full: `bash <this skill'"'"'s directory>/scripts/task-start <task-id>`' \
    || { echo '       task-start has no full path form an agent can use'; return 1; }
  tr '\n' ' ' < "$EP_REFS/completing-a-task.md" | tr -s ' ' | grep -qF 'spelled out in full: `bash <this skill'"'"'s directory>/scripts/task-done <task-id> "$BASE" -- <test command>`' \
    || { echo '       task-done has no full path form an agent can use'; return 1; }
  ep_points_at '### 4. Complete the task' completing-a-task.md
}
task_start_exit_codes_are_fully_documented() {
  local norm; norm="$(tr '\n' ' ' < "$EXEC_PLANS" | tr -s ' ')"
  printf '%s' "$norm" | grep -qF 'Any non-zero exit means nothing changed — read stderr; exit 3 is a missing issue or an empty brief/done-test (or unreadable `br` output), exit 2 a usage error, anything else comes from `br update` (e.g. a task already closed).' \
    || { echo '       task-start exit codes are not fully documented'; return 1; }
  ! printf '%s' "$norm" | grep -qF 'Exit 3 means the bead'"'"'s brief or done-test is empty: writing-plans did not fill it in, and nothing was changed.' \
    || { echo '       stale exit-3-only wording is still present'; return 1; }
}
check "task-start and task-done are run from the repository root, not this skill's directory" task_start_and_task_done_run_from_the_repo_root
check "task-start's exit codes are fully documented, not just exit 3" task_start_exit_codes_are_fully_documented

# --- prose and epic commits ---------------------------------------------------
BRAINSTORM="$PLUGIN_DIR/skills/brainstorming/SKILL.md"
WRITE_PLANS="$PLUGIN_DIR/skills/writing-plans/SKILL.md"
# writing-plans keeps the bead-shape rules in SKILL.md and the byte-exact write,
# read-back and commit mechanics in references/, read at the step that writes them.
WP_REFS="$PLUGIN_DIR/skills/writing-plans/references"
WP_STORING="$WP_REFS/storing-the-plan.md"
# wp_between <start-regex> <end-regex>: SKILL.md from the first line matching
# start up to (not including) the next line matching end.
wp_between() { WP_S="$1" WP_E="$2" awk 'BEGIN { s = ENVIRON["WP_S"]; e = ENVIRON["WP_E"] } !p && $0 ~ s { p = 1 } p && started && $0 ~ e { exit } p { started = 1; print }' "$WRITE_PLANS"; }
# wp_points_at <start-regex> <end-regex> <ref>: that stretch says to read references/<ref>.
wp_points_at() {
  wp_between "$1" "$2" | tr '\n' ' ' | tr -s ' ' | grep -qiF "read [references/$3](references/$3)" \
    || { printf '       no pointer to references/%s at %s in writing-plans\n' "$3" "$1"; return 1; }
}
FINISHING="$PLUGIN_DIR/skills/finishing-a-development-branch/SKILL.md"

# Every skill that commits points at the one canonical statement of the rules.
all_committing_skills_cite_the_reference() {
  local f missing=0
  for f in "$BS_BEADS" "$WRITE_PLANS" "$WP_STORING" \
           "$PLUGIN_DIR/skills/executing-plans/SKILL.md" \
           "$PLUGIN_DIR/skills/subagent-driven-development/SKILL.md" \
           "$FINISHING"; do
    grep -qF 'using-superpowers/references/commit-discipline.md' "$f" \
      || { printf '       no citation: %s\n' "${f#"$PLUGIN_DIR"/}"; missing=1; }
  done
  [ "$missing" -eq 0 ]
}

# The plan joins the spec commit instead of adding a second one.
plan_amends_the_spec_commit() {
  grep -qF 'git commit --amend -m "chore(plan):' "$WP_STORING" &&
    wp_points_at '^\*\*Commit:\*\*' '^The "Task Structure"' storing-the-plan.md
}
# ...but only while that commit is still private; the fallback must be spelled out.
plan_has_a_plain_commit_fallback() { grep -qF 'git branch -r --contains HEAD' "$WP_STORING"; }
# brainstorming must warn that its commit is about to be amended into.
brainstorming_flags_the_pending_amend() {
  grep -qF 'writing-plans amends' "$BS_BEADS" &&
    bs_points_at '^4\. \*\*Commit the carrier\*\*' '^5\. ' beads.md
}

# The task body commits and the executor closes: the template's own commit must
# still stage .beads/ so the in-progress state rides the work commit, which is
# what close-task's later amend folds the close into.
task_template_stages_beads_in_its_commit() {
  awk '/Step 5: Commit/{f=1} f && /git add/ && /\.beads\//{ok=1} END{exit !ok}' "$WRITE_PLANS"
}

# The epic close rides the branch tip, so the merge carries it.
epic_close_precedes_the_merge() { grep -qF 'before the merge' "$FINISHING"; }

# The *unconditional* bookkeeping commit must be gone. The guarded fallback
# inside the new if/else keeps the same subject on purpose — a published branch
# genuinely cannot be amended — so grep the old one-liner form, which pairs the
# stage and the commit on a single line, not the subject alone.
no_unconditional_epic_close_commit() {
  ! grep -rn 'git add .beads/ && git commit -m "beads: close epic' "$PLUGIN_DIR" --include='*.md'
}
epic_close_prefers_the_amend() {
  grep -qF 'git -C "$top" commit --amend --no-edit' "$CLOSE_EPIC"
}

# Step 7 tells you to close before the merge, but Step 7 is read after Step 5.
# Without a forward reference in Step 5, that instruction is unreachable.
finishing_forward_references_the_epic_close() {
  grep -qF "Step 7's Option 1 runs" "$FINISHING"
}

# The epic-close amend rewrites the branch tip, so the epic needs a forwarding
# note — and it only ever gets committed if it is written *before*
# `br sync --flush-only`, where the amend sweeps it up. Written after Step 5's
# merge (where it used to live) it is committed by nothing at all: Option 1 runs
# on to worktree cleanup and `git branch -d` and then ends. So: a comment on the
# epic before the first flush, and none after it.
# close-epic now owns that ordering: finishing hands it the note, and the
# script writes the comment before its flush.
epic_forwarding_note_precedes_the_flush() {
  tr '\n' ' ' < "$FINISHING" | tr -s ' ' | grep -qF 'close-epic <epic-id> "done" \ "epic closed on the feature branch;' \
    || { echo '       finishing does not hand close-epic the forwarding note'; return 1; }
  awk '/br comments add "\$epic_id"/{seen=1} /br sync --flush-only/{exit !seen}' "$CLOSE_EPIC"
}

# A PR used to leave the epic open "until the PR merges". After a merge there is
# no private tip left to amend, so the close could only land as a .beads-only
# commit on the base branch — which a PR-only repo forbids — and in practice the
# epic stayed sp-active over shipped work. The PR path closes before the push,
# exactly as the merge path closes before the merge.
option2_region() { sed -n '/^- \*\*Option 2 (PR):\*\*/,/^- \*\*Option 3/p' "$FINISHING"; }
epic_close_precedes_the_push() {
  option2_region | grep -qF 'before the push' \
    || { echo '       Step 7 Option 2 does not close before the push'; return 1; }
  ! grep -qF 'once the PR merges' "$FINISHING" \
    || { echo '       Option 2 still defers the close to the merge'; return 1; }
}
finishing_forward_references_the_pr_epic_close() {
  grep -qF "Step 7's Option 2 runs" "$FINISHING"
}
# The close ships before review, so an abandoned PR has to put the epic back the
# way a later session can find it — the same two-step reopen as a failed merge.
abandoned_pr_reopens_the_epic() {
  local r; r="$(option2_region)"
  printf '%s\n' "$r" | grep -qF 'br reopen <epic-id>' \
    && printf '%s\n' "$r" | grep -qF 'br update <epic-id> --status in_progress' \
    && printf '%s\n' "$r" | grep -qF 'br label add <epic-id> sp-active'
}
# --force must stay off the PR close too: it runs on every ordinary PR finish.
force_is_absent_from_the_pr_close_path() {
  option2_region | grep -q -- '--force'
}

# Every superpowers branch amends .beads/issues.jsonl into its commits, so a
# merge onto a base that moved meanwhile conflicts on that file line by line.
# br's merge driver merges it by issue id instead. brainstorming wires it in
# the fenced block right after the bootstrap bullets; this runs that exact
# block, twice, in a throwaway repo against a stub br, so the wiring is proven
# idempotent and staged rather than merely mentioned.
merge_driver_block() {
  sed -n '/^\*\*Merge `.beads\/issues.jsonl` by issue id/,/^```$/p' "$BS_BEADS" \
    | sed -n '/^```bash$/,/^```$/p' | sed '1d;$d'
}
brainstorming_wires_the_beads_merge_driver() {
  local cmd repo stub
  cmd="$(merge_driver_block)"
  [ -n "$cmd" ] || { echo '       no merge-driver block in brainstorming'; return 1; }
  repo="$(mktemp -d)"; stub="$(mktemp -d)"
  printf '#!/bin/sh\n[ "$1" = merge-driver ]\n' > "$stub/br"; chmod +x "$stub/br"
  git -C "$repo" init -q
  (cd "$repo" && PATH="$stub:$PATH" bash -c "$cmd" && PATH="$stub:$PATH" bash -c "$cmd") \
    || { rm -rf "$repo" "$stub"; echo '       the block failed to run'; return 1; }
  local lines driver staged
  lines="$(grep -cxF '.beads/issues.jsonl merge=beads' "$repo/.gitattributes")"
  driver="$(git -C "$repo" config merge.beads.driver)"
  staged="$(git -C "$repo" diff --cached --name-only)"
  rm -rf "$repo" "$stub"
  [ "$lines" = 1 ] || { echo "       .gitattributes has $lines driver lines"; return 1; }
  [ "$driver" = 'br merge-driver %O %A %B' ] || { echo "       driver is '$driver'"; return 1; }
  [ "$staged" = .gitattributes ] || { echo '       .gitattributes is not staged'; return 1; }
}
# The driver config is per clone and never committed, so a clone that did not
# brainstorm lacks it. Option 1 is the one merge superpowers runs itself; it
# sets the config (when the repo routes the file to it) before `git merge`.
finishing_sets_the_driver_before_the_merge() {
  awk '/git config merge.beads.driver "br merge-driver %O %A %B"/{seen=1} /^git merge <feature-branch>/{exit !seen}' "$FINISHING"
}

check "every committing skill cites commit-discipline"   all_committing_skills_cite_the_reference
check "writing-plans amends the spec commit"             plan_amends_the_spec_commit
check "writing-plans documents the plain-commit fallback" plan_has_a_plain_commit_fallback
check "brainstorming flags the pending amend"            brainstorming_flags_the_pending_amend
check "the task template stages .beads in its commit"    task_template_stages_beads_in_its_commit
check "the epic close precedes the merge"                epic_close_precedes_the_merge
check "the epic close prefers an amend"                  epic_close_prefers_the_amend
check "no unconditional epic-close commit remains"       no_unconditional_epic_close_commit
check "Step 5 forward-references the pre-merge epic close" finishing_forward_references_the_epic_close
check "the epic forwarding note is written before the flush" epic_forwarding_note_precedes_the_flush
check "brainstorming wires the beads merge driver"       brainstorming_wires_the_beads_merge_driver
check "Option 1 sets the merge driver before merging"    finishing_sets_the_driver_before_the_merge
check "the PR path closes the epic before the push"      epic_close_precedes_the_push
check "Step 5 forward-references the pre-push epic close" finishing_forward_references_the_pr_epic_close
check "an abandoned PR reopens the epic"                 abandoned_pr_reopens_the_epic
check_not "the PR close path never forces past children" force_is_absent_from_the_pr_close_path

# --- the forward gate ---------------------------------------------------------
# brainstorming's <HARD-GATE> forbids advancing too early; this is its inverse.
# Both halves have to exist or the chain stalls at a phase boundary instead.
USING_SP="$PLUGIN_DIR/skills/using-superpowers/SKILL.md"
# Every process skill in the chain carries the same gate, using-spec-kit included.
GATE_SKILLS="brainstorming writing-plans executing-plans subagent-driven-development using-spec-kit"

every_process_skill_states_the_gate() {
  local f missing=0
  for f in $GATE_SKILLS; do
    grep -qF '<FORWARD-GATE>' "$PLUGIN_DIR/skills/$f/SKILL.md" \
      || { printf '       no gate: %s\n' "$f"; missing=1; }
    grep -qF 'The only legitimate stops' "$PLUGIN_DIR/skills/$f/SKILL.md" \
      || { printf '       no stop list: %s\n' "$f"; missing=1; }
  done
  [ "$missing" -eq 0 ]
}

# The escape valve: skipping the plan is allowed, but only as a posed question.
brainstorming_offers_the_judged_skip() {
  grep -qF 'judged plan skip' "$PLUGIN_DIR/skills/brainstorming/SKILL.md"
}

# Red flags live in the always-injected file, which has a hard line budget.
using_superpowers_flags_stalling() {
  grep -qF "await direction" "$USING_SP"
}
using_superpowers_stays_within_budget() {
  local n; n="$(wc -l < "$USING_SP" | tr -d ' ')"
  [ "$n" -le 67 ] || { printf '       %s lines, budget is 67\n' "$n"; return 1; }
}

# The gate claims its list is exhaustive, so every stop a skill still instructs
# has to be on it. writing-plans' Execution Handoff is the one that was missing.
gate_lists_the_execution_mode_stop() {
  local f missing=0
  for f in $GATE_SKILLS; do
    grep -qF 'Plan review and execution method — writing-plans asks you to review the plan and choose Subagent-driven or Native' "$PLUGIN_DIR/skills/$f/SKILL.md" \
      || { printf '       stop list incomplete: %s\n' "$f"; missing=1; }
  done
  [ "$missing" -eq 0 ]
}

check "every process skill states the forward gate" every_process_skill_states_the_gate
check "brainstorming offers the judged plan skip"      brainstorming_offers_the_judged_skip
check "using-superpowers flags stalling"               using_superpowers_flags_stalling
check "using-superpowers stays within its line budget" using_superpowers_stays_within_budget
check "the gate's stop list includes plan review and the execution method" gate_lists_the_execution_mode_stop
# v6.4.1 renamed the handoff; the old stop wording must not linger in any copy.
gate_has_no_stale_execution_mode_stop() {
  ! grep -rnF 'Execution mode — writing-plans offers' "$PLUGIN_DIR/skills"
}
check "no skill keeps the pre-v6.4.1 stop-4 wording" gate_has_no_stale_execution_mode_stop

# The gate block is byte-identical across the process skills by design, so any
# cross-reference inside it has to resolve in each. "below" only resolved in
# brainstorming, where the paragraph actually follows.
gate_cross_reference_is_self_contained() {
  local f bad=0
  for f in $GATE_SKILLS; do
    grep -qF "brainstorming's judged plan skip" "$PLUGIN_DIR/skills/$f/SKILL.md" \
      || { printf '       cross-reference not self-contained: %s\n' "$f"; bad=1; }
    grep -qF 'the judged plan skip, below' "$PLUGIN_DIR/skills/$f/SKILL.md" \
      && { printf '       stale "below" cross-reference: %s\n' "$f"; bad=1; }
  done
  [ "$bad" -eq 0 ]
}

check "the gate's plan-skip cross-reference resolves everywhere" gate_cross_reference_is_self_contained

# The comment above only asserts the block is byte-identical "by design" — it
# drifted once already (stop 1, during the v6.3.0 backport) and had to be
# re-synced by hand. Hash the extracted block per file with cksum (POSIX,
# present on both macOS and Linux CI, unlike shasum/md5 which differ across
# them) and require exactly one distinct hash, so a future hand-edit to one
# copy fails loudly instead of drifting again unnoticed.
forward_gate_block_hash() {
  awk '/<FORWARD-GATE>/{p=1} p{print} /<\/FORWARD-GATE>/{p=0}' "$1" | cksum | awk '{print $1}'
}
forward_gate_blocks_are_byte_identical() {
  local f h list="" distinct
  for f in $GATE_SKILLS; do
    h="$(forward_gate_block_hash "$PLUGIN_DIR/skills/$f/SKILL.md")"
    list="$list$f $h
"
  done
  distinct="$(printf '%s' "$list" | awk '{print $2}' | sort -u | wc -l | tr -d ' ')"
  [ "$distinct" = "1" ] || {
    printf '       FORWARD-GATE block is not byte-identical across the process skills:\n'
    printf '%s' "$list" | while read -r ff hh; do
      [ -n "$ff" ] && printf '       %-32s %s\n' "$ff" "$hh"
    done
    return 1
  }
}

check "the FORWARD-GATE blocks are byte-identical" forward_gate_blocks_are_byte_identical
# v7.0.0 replaced the three paths with playback and sizes; v7.0.1 dropped the small
# change's in-chat description for the pick of an approach; stop 1 follows.
gate_stop_one_is_playback() {
  local f bad=0
  for f in $GATE_SKILLS; do
    tr '\n' ' ' < "$PLUGIN_DIR/skills/$f/SKILL.md" | tr -s ' ' | grep -qF "1. Intent — brainstorming's questions, playback and your pick of an approach, the builder check's one round of questions, and your yes to a spike (in Spec Kit mode," \
      || { printf '       stale stop 1: %s\n' "$f"; bad=1; }
    # since v7.0.1 a small change is planned like a project: no in-chat description stop
    ! { tr '\n' ' ' < "$PLUGIN_DIR/skills/$f/SKILL.md" | tr -s ' ' | grep -qF "small change's in-chat description"; } \
      || { printf '       in-chat description still in the gate: %s\n' "$f"; bad=1; }
  done
  [ "$bad" -eq 0 ]
}
check "the gate's stop 1 is playback, not the pre-v7 paths" gate_stop_one_is_playback
# using-spec-kit stops for /speckit-clarify, its artifact review and its
# execution-method question; the gate must name them or it contradicts that skill.
gate_names_the_spec_kit_stops() {
  local f bad=0 g
  for f in $GATE_SKILLS; do
    g="$(awk '/<FORWARD-GATE>/{p=1} p{print} /<\/FORWARD-GATE>/{p=0}' "$PLUGIN_DIR/skills/$f/SKILL.md" | tr '\n' ' ' | tr -s ' ')"
    printf '%s' "$g" | grep -qF "also \`/speckit-clarify\`'s questions" || { printf '       no clarify stop: %s\n' "$f"; bad=1; }
    printf '%s' "$g" | grep -qF "using-spec-kit's review of \`spec.md\`, \`plan.md\` and \`tasks.md\`" || { printf '       no artifact review stop: %s\n' "$f"; bad=1; }
    printf '%s' "$g" | grep -qF 'in Spec Kit mode, using-spec-kit does, after the import' || { printf '       no execution-method stop: %s\n' "$f"; bad=1; }
  done
  [ "$bad" -eq 0 ]
}
check "the gate names using-spec-kit's stops" gate_names_the_spec_kit_stops

# --- the epic close is mechanical, and finishing is not optional ------------------
# finishing closes the epic through close-epic on every path that closes it;
# no skill keeps an inline `br close <epic-id>` that could drop the label.
finishing_closes_through_close_epic() {
  grep -qF 'bash ../subagent-driven-development/scripts/close-epic <epic-id>' "$FINISHING" \
    || { echo '       finishing does not call close-epic'; return 1; }
  ! grep -rnF 'br close <epic-id> --reason="done"' "$PLUGIN_DIR/skills" \
    || { echo '       an inline epic close remains'; return 1; }
  tr '\n' ' ' < "$FINISHING" | tr -s ' ' | grep -qF 'close-epic` finds the repo and the bead store from the cwd' \
    || { echo '       finishing does not say close-epic runs from the repo root'; return 1; }
}
# Committing on the base branch is not the end: finishing closes the epic.
# In brainstorming the warning sits in the opt-out paragraph: since v7.0.1 a small
# change is planned and executed like a project, so the opt-out is the one path
# brainstorming builds inline and hands straight to finishing.
commit_is_not_the_end() {
  local bad=0
  tr '\n' ' ' < "$FINISHING" | tr -s ' ' | grep -qF 'Committing is not the end' \
    || { echo '       no warning: skills/finishing-a-development-branch/SKILL.md'; bad=1; }
  bs_between '^- \*\*They didn.t:\*\*' '^$' | tr '\n' ' ' | tr -s ' ' | grep -qF 'Committing is not the end' \
    || { echo '       no warning in brainstorming'"'"'s opt-out paragraph'; bad=1; }
  [ "$bad" -eq 0 ]
}
# The one-active-epic sweep also cleans a closed epic still holding the label.
sp_active_sweep_sees_closed_epics() {
  grep -qF 'br list --all --type epic --label sp-active --json' "$BS_BEADS"
}
# Since v7.0.1 a small change is planned and executed like a project; the inline,
# no-children case is the opt-out's. The downstream skills must say so.
downstream_wording_matches_the_small_change_flow() {
  local bad=0 fin disc
  fin="$(tr '\n' ' ' < "$FINISHING" | tr -s ' ')"
  disc="$(tr '\n' ' ' < "$DISCIPLINE" | tr -s ' ')"
  printf '%s' "$fin" | grep -qF 'small change is built inline' \
    && { echo '       finishing still says a small change is built inline'; bad=1; }
  printf '%s' "$fin" | grep -qF 'an opt-out is built inline' \
    || { echo '       finishing does not give the inline case to the opt-out'; bad=1; }
  printf '%s' "$disc" | grep -qF 'a small change amends its first implementation commit' \
    && { echo '       commit-discipline still has a small change amending inline'; bad=1; }
  printf '%s' "$disc" | grep -qF "folds it into the first feature's commit, for a small change as for a project; an opt-out, built inline, amends its first implementation commit onto it" \
    || { echo '       commit-discipline does not split the fold: feature commit vs opt-out'; bad=1; }
  [ "$bad" -eq 0 ]
}
check "downstream skills: the inline build is the opt-out's, a small change is planned" downstream_wording_matches_the_small_change_flow
check "finishing closes the epic through close-epic"   finishing_closes_through_close_epic
check "committing is not the end of an opt-out"        commit_is_not_the_end
check "the sp-active sweep sees closed epics"          sp_active_sweep_sees_closed_epics

# --- v6.4.1 verbatim takes ------------------------------------------------------
# The fork takes these files byte-for-byte; the sentences below are the
# behaviour v6.4.1 added, pinned so a later sync cannot silently drop them.
CODE_REVIEWER="$PLUGIN_DIR/skills/requesting-code-review/code-reviewer.md"
code_reviewer_judges_by_reasonable_user() {
  grep -qF '## The spec is a vision document' "$CODE_REVIEWER" &&
  grep -qF '## Declined to judge' "$CODE_REVIEWER"
}
tdd_runs_the_projects_suite() {
  grep -qF "\"Other tests\" means the project's suite, not just your file." \
    "$PLUGIN_DIR/skills/test-driven-development/SKILL.md"
}
review_base_uses_merge_base() {
  grep -qF '# or: git merge-base origin/main HEAD' \
    "$PLUGIN_DIR/skills/requesting-code-review/SKILL.md"
}
check "code-reviewer judges silent-spec behaviour and lists what it declined" code_reviewer_judges_by_reasonable_user
check "TDD defines green as the project's whole suite"                       tdd_runs_the_projects_suite
check "requesting-code-review's multi-commit BASE is a merge-base"           review_base_uses_merge_base

# --- scripts are invoked through their interpreter -------------------------------
# Upstream v6.4.1 (#2301/#2040): packagers that strip exec bits turn every
# bare `scripts/foo …` into "Permission denied". Prose names the interpreter.
# A bare path followed by arguments is an invocation; a bare path followed by
# a backtick, `|` or `)` is only naming the file and is allowed.
# anthropic-best-practices.md quotes third-party `python scripts/…` examples.
BARE_SCRIPT_RE='(^|[^A-Za-z0-9_/.-])(\.\./[a-z-]+/)?(\./)?(scripts/[a-z-]+(\.sh)?|find-polluter\.sh|render-graphs\.js) [^|)]'
bare_script_invocations() {
  grep -rnE "$BARE_SCRIPT_RE" --include='*.md' "$PLUGIN_DIR/skills" \
    | grep -vF 'anthropic-best-practices.md' \
    | grep -vE '(bash|node) (\.\./[a-z-]+/)?(\./)?(scripts/|find-polluter|render-graphs)' || true
}
no_bare_script_invocations() {
  local hits; hits="$(bare_script_invocations)"
  [ -z "$hits" ] || { printf '%s\n' "$hits" | sed "s|$PLUGIN_DIR/||; s/^/       /"; return 1; }
}
# The guard must actually see a bare invocation, or it passes vacuously.
guard_catches_a_bare_invocation() {
  printf '%s\n' '- `scripts/close-task <task-id> "done" <BASE>`' | grep -qE "$BARE_SCRIPT_RE"
}
writing_skills_states_the_interpreter_rule() {
  grep -qF 'Invoke bundled scripts through their interpreter in the prose' \
    "$PLUGIN_DIR/skills/writing-skills/SKILL.md"
}
check "no skill prose runs a bundled script by bare path" no_bare_script_invocations
check "the bare-invocation guard catches a bare call"     guard_catches_a_bare_invocation
check "writing-skills states the interpreter rule"        writing_skills_states_the_interpreter_rule

# --- brainstorming: playback, sizes and the staged gate (v7.0.0) ---------------
# section_of <file> <start> <end>: from the line starting with start up to the
# next line starting with end.
section_of() { awk -v a="$2" -v b="$3" 'index($0, a) == 1 { on = 1 } on && index($0, b) == 1 && index($0, a) != 1 { exit } on' "$1"; }
# Upstream v7.0.0 rebuilt brainstorming around drawing intent out and playing it
# back; sizing comes after understanding, not before it.
brainstorming_plays_it_back() {
  grep -qxF '## Play It Back' "$BRAINSTORM" &&
  tr '\n' ' ' < "$BRAINSTORM" | tr -s ' ' | grep -qF 'Anything you filled in goes in as your proposal, with your reason.' &&
  ! grep -qF "Mark anything you're guessing as your guess" "$BRAINSTORM"
}
# The gate is staged: each approval unlocks exactly the next artifact.
brainstorming_gate_is_staged() {
  local norm; norm="$(tr '\n' ' ' < "$BRAINSTORM" | tr -s ' ')"
  printf '%s' "$norm" | grep -qF 'Approving the playback only permits writing the spec; spec approval only permits invoking writing-plans — or, as the one alternative, an explicitly approved judged plan skip.' &&
  printf '%s' "$norm" | grep -qF 'A reply approves the stage actually presented.' &&
  # v7.0.1: a small change is staged too — approach, short design doc, plan.
  section_of "$BRAINSTORM" '<HARD-GATE>' '</HARD-GATE>' | tr '\n' ' ' | tr -s ' ' |
    grep -qF -- '- A small change: they pick an approach, then approve the short design doc stored in the epic (when your first message ended with the short design, their approval of it covers both), then review the plan and select its execution method, as for a project. Picking an approach only permits writing the short doc; its approval only permits invoking writing-plans.'
}
# Understanding comes before sizing, and sizing before the gate.
brainstorming_playback_precedes_sizing_and_gate() {
  awk '/^## Play It Back/{p=NR} /^## Size the Work/{z=NR} /^<HARD-GATE>/{g=NR} END{exit !(p && z && g && p < z && z < g)}' "$BRAINSTORM"
}
# The builder check replaces the spec self-review and the spec-document reviewer.
brainstorming_runs_the_builder_check() {
  grep -qF 'builder-check-prompt.md' "$BRAINSTORM" || { echo '       no builder check'; return 1; }
  [ ! -e "$PLUGIN_DIR/skills/brainstorming/spec-document-reviewer-prompt.md" ] || { echo '       the old reviewer prompt is back'; return 1; }
  ! grep -rqF 'spec-document-reviewer' "$PLUGIN_DIR/skills" || { echo '       a skill still names the old reviewer'; return 1; }
}
# A quick, clear task is just done: no epic, nothing to integrate.
brainstorming_quick_task_creates_no_epic() {
  section_of "$BRAINSTORM" '## First: What Do You Actually Know?' '## Look Before You Ask' | tr '\n' ' ' | grep -qF 'no epic'
}
# Opting out skips the questions, not the tracking downstream skills depend on.
# The rule sits in the opt-out paragraph itself, which points at the mechanics.
brainstorming_opt_out_keeps_the_epic() {
  local p; p="$(bs_between '^- \*\*They didn.t:\*\*' '^$' | tr '\n' ' ' | tr -s ' ')"
  printf '%s' "$p" | grep -qiF 'the opt-out skips the questions and the approvals, not the tracking' || { echo '       no tracking rule'; return 1; }
  printf '%s' "$p" | grep -qF 'still gets a minimal epic' || { echo '       no minimal epic'; return 1; }
  printf '%s' "$p" | grep -qF 'superpowers:test-driven-development' || { echo '       not built under TDD'; return 1; }
  printf '%s' "$p" | grep -qF 'superpowers:finishing-a-development-branch' || { echo '       no finishing'; return 1; }
  printf '%s' "$p" | grep -qF '(references/beads.md#beads-an-opt-out)' || { echo '       no link to the opt-out mechanics'; return 1; }
  bs_points_at '^- \*\*They didn.t:\*\*' '^$' beads.md || return 1
  grep -qxF '## Beads: an opt-out' "$BS_BEADS" || { echo '       beads.md has no "Beads: an opt-out" section'; return 1; }
}
# The old router's names must not survive as brainstorming routes anywhere.
no_prose_names_the_old_paths() {
  local hits
  hits="$(grep -rnE 'Three Paths|spike / bounded / architectural|[Bb]ounded (path|work|change|task|fix)|[Aa]rchitectural (path|work|route|terminal)|classified the work as architectural' \
            "$PLUGIN_DIR/skills" "$PLUGIN_DIR/README.md" "$PLUGIN_DIR/speckit-extension" 2>/dev/null || true)"
  [ -z "$hits" ] || { printf '%s\n' "$hits" | sed "s|$PLUGIN_DIR/||; s/^/       /"; return 1; }
}
check "brainstorming plays its understanding back"           brainstorming_plays_it_back
check "brainstorming's HARD-GATE is staged"                  brainstorming_gate_is_staged
check "playback precedes sizing, sizing precedes the gate"   brainstorming_playback_precedes_sizing_and_gate
check "brainstorming runs the builder check"                 brainstorming_runs_the_builder_check
check "a quick, clear task creates no epic"                  brainstorming_quick_task_creates_no_epic
check "opting out of the questions keeps the epic"           brainstorming_opt_out_keeps_the_epic
check "no prose names the pre-v7 brainstorming paths"        no_prose_names_the_old_paths

# --- writing-plans: Review Focus (v6.4.1) --------------------------------------
# The section lives in the epic's notes beside Global Constraints, and each line
# gets its pinning test inside the task bead that owns the code.
plans_carry_a_review_focus_section() {
  awk '/^## Plan Document Header/{h=1} h && /^## Global Constraints$/{g=NR} h && /^## Review Focus$/{r=NR} /^## Task Structure/{h=0} END{exit !(g && r && g < r)}' "$WRITE_PLANS" \
    || { echo '       no Review Focus after Global Constraints in the header template'; return 1; }
  tr '\n' ' ' < "$WRITE_PLANS" | tr -s ' ' |
    grep -qF 'add the test that pins it to the design of the task bead that owns the code' \
    || { echo '       Review Focus lines are not pinned into owning tasks'; return 1; }
}
plans_self_review_checks_review_focus() {
  grep -qF '**5. Review Focus:**' "$WRITE_PLANS"
}
notes_hold_review_focus_too() {
  tr '\n' ' ' < "$WRITE_PLANS" | tr -s ' ' |
    grep -qF 'write the project-wide Global Constraints and Review Focus blocks'
}
check "writing-plans puts Review Focus after Global Constraints" plans_carry_a_review_focus_section
check "writing-plans self-review checks Review Focus"            plans_self_review_checks_review_focus
check "the epic's notes hold the Review Focus block"             notes_hold_review_focus_too

# --- writing-plans: leaner plans (v6.4.2) ----------------------------------------
# A plan records decisions, not a transcript of the code: "What a Step Contains"
# replaces "No Placeholders", the self-review gains a proportion check (6, since
# the fork's 4 is field boundaries), and the unreferenced plan reviewer is gone.
plans_say_what_a_step_contains() {
  grep -qx '## What a Step Contains' "$WRITE_PLANS" \
    && ! grep -q 'No Placeholders' "$WRITE_PLANS" \
    && ! grep -qF 'complete code' "$WRITE_PLANS"
}
plans_self_review_checks_proportion() {
  grep -qF '**2. Step scan:**' "$WRITE_PLANS" && grep -qF '**6. Proportion:**' "$WRITE_PLANS"
}
plan_reviewer_prompt_is_gone() {
  [ ! -e "$PLUGIN_DIR/skills/writing-plans/plan-document-reviewer-prompt.md" ]
}
check "writing-plans says what a step contains"      plans_say_what_a_step_contains
check "writing-plans self-review checks proportion"  plans_self_review_checks_proportion
check "the unreferenced plan reviewer prompt is gone" plan_reviewer_prompt_is_gone

# --- the plan-review handoff (v6.4.1) --------------------------------------------
# Approving an idea is not approving a plan nobody has seen: the handoff asks for
# a review of the stored plan, then a method, with one recommendation and a reason.
handoff_asks_for_plan_review() {
  local norm; norm="$(tr '\n' ' ' < "$WRITE_PLANS" | tr -s ' ')"
  printf '%s' "$norm" | grep -qF 'Please review the plan.' &&
  printf '%s' "$norm" | grep -qF '**For this plan I recommend <one of the two>, because' &&
  printf '%s' "$norm" | grep -qF '**If Native chosen:**' &&
  ! printf '%s' "$norm" | grep -qF 'Inline Execution'
}
# A method the partner already named is kept, not re-asked.
handoff_preserves_a_supplied_method() {
  grep -qF '**When an execution method has already been supplied:**' "$WRITE_PLANS"
}
sdd_routes_inline_choice_to_executing_plans() {
  grep -qF '"Partner chose inline, or no subagent tool?" -> "executing-plans" [label="yes"];' "$SDD_SKILL" &&
  grep -qF '**vs. Executing Plans (inline):**' "$SDD_SKILL" &&
  ! grep -qF 'Stay in this session?' "$SDD_SKILL"
}
check "writing-plans asks for a plan review and a method"      handoff_asks_for_plan_review
check "writing-plans keeps an execution method already chosen" handoff_preserves_a_supplied_method
check "SDD's when-to-use routes an inline choice to executing-plans" sdd_routes_inline_choice_to_executing_plans

# --- diagnosing-superpowers (v6.4.1), retargeted at this fork ------------------
DIAG="$PLUGIN_DIR/skills/diagnosing-superpowers"
diagnosing_skill_is_vendored() {
  [ -f "$DIAG/SKILL.md" ] && [ -f "$DIAG/templates/issue.md" ] &&
  [ -f "$DIAG/prompts/analyst-common.md" ] && [ -f "$DIAG/references/context-safety.md" ]
}
# Beads-layer bugs belong on this fork's tracker; the fork has none of
# upstream's labels or issue templates, so neither may be referenced.
diagnosing_files_against_this_fork() {
  local gi="$DIAG/references/github-issues.md"
  ! grep -rnF 'obra/superpowers' "$DIAG" \
    || { echo '       still targets obra/superpowers'; return 1; }
  grep -qF 'gh issue create --repo Toshik1978/claude-code-plugins' "$gi" \
    || { echo '       gh issue create does not target this repo'; return 1; }
  ! grep -qE -- '--label|template=' "$gi" \
    || { echo '       references upstream-only labels or templates'; return 1; }
}
check "diagnosing-superpowers is vendored"              diagnosing_skill_is_vendored
check "diagnosing-superpowers files issues on this fork" diagnosing_files_against_this_fork
# v7.0.1: the issue must say who filed it and carry the partner's own words, and
# the approval gate must refuse an issue whose summary is still a placeholder.
diagnosing_issue_asks_for_a_human_summary() {
  local t="$DIAG/templates/issue.md"
  grep -qF "## Who's filing this report? (required)" "$t" \
    || { echo '       issue.md has no "Who'\''s filing this report" section'; return 1; }
  grep -qF '## Human-authored summary (required, under 200 words)' "$t" \
    || { echo '       issue.md has no human-authored summary section'; return 1; }
}
diagnosing_gate_refuses_placeholder_summary() {
  grep -qF 'none with a placeholder summary' "$DIAG/SKILL.md" \
    || { echo '       approval gate does not refuse a placeholder summary'; return 1; }
}
check "the issue template asks for a human-written summary" diagnosing_issue_asks_for_a_human_summary
check "the approval gate refuses a placeholder summary"     diagnosing_gate_refuses_placeholder_summary

# --- Claude Code nested orchestrator (v6.4.1) ------------------------------------
CC_TOOLS="$PLUGIN_DIR/skills/using-superpowers/references/claude-code-tools.md"
claude_code_tools_is_linked_and_epic_scoped() {
  grep -qF '](references/claude-code-tools.md)' "$USING_SP" \
    || { echo '       using-superpowers does not link the reference'; return 1; }
  local norm; norm="$(tr '\n' ' ' < "$CC_TOOLS" | tr -s ' ')"
  printf '%s' "$norm" | grep -qF "with the active epic's id" \
    || { echo '       orchestrator is not handed the epic id'; return 1; }
  ! grep -qiF 'plan path' "$CC_TOOLS" \
    || { echo '       still hands over a plan path'; return 1; }
}
check "using-superpowers links the epic-scoped Claude Code note" claude_code_tools_is_linked_and_epic_scoped

# --- release manifests --------------------------------------------------------
# The plugin manifest and the marketplace entry are two copies of one fact.
# They have drifted before; this is the ratchet.
MARKETPLACE="$REPO_ROOT/.claude-plugin/marketplace.json"
PLUGIN_JSON="$PLUGIN_DIR/.claude-plugin/plugin.json"

manifest_versions_match() {
  local p m
  p="$(jq -r '.version' "$PLUGIN_JSON")"
  m="$(jq -r '.plugins[] | select(.name == "superpowers") | .version' "$MARKETPLACE")"
  [ -n "$p" ] && [ "$p" != "null" ] || { echo '       plugin.json has no version'; return 1; }
  [ "$p" = "$m" ] || { printf '       plugin.json %s vs marketplace %s\n' "$p" "$m"; return 1; }
}

readme_documents_both_rule_sets() {
  grep -qF 'commit-discipline.md' "$PLUGIN_DIR/README.md" &&
  grep -qF 'close-task' "$PLUGIN_DIR/README.md" &&
  grep -qF 'close-feature' "$PLUGIN_DIR/README.md" &&
  grep -qF 'forward gate' "$PLUGIN_DIR/README.md"
}

check "plugin.json and the marketplace entry agree" manifest_versions_match
check "the README documents both rule sets"         readme_documents_both_rule_sets

# An overnight run dispatched its final review on Fable because the skills said
# "most capable available model". The guidance names an approved tier instead.
model_guidance_names_approved_tier() {
  local f
  if grep -rn 'most capable available' "$PLUGIN_DIR/skills" "$PLUGIN_DIR/README.md"; then return 1; fi
  for f in skills/subagent-driven-development/SKILL.md skills/executing-plans/references/final-review.md; do
    grep -qF '`opus`' "$PLUGIN_DIR/$f" && grep -q 'human partner' "$PLUGIN_DIR/$f" || { echo "       $f"; return 1; }
  done
}
check "final-review model guidance names opus, higher tiers need approval" model_guidance_names_approved_tier

# The sync is recorded in three places that must agree: the provenance file,
# the README's "Synced with" line, and the README's account of the divergences
# the fork keeps (brainstorming's sizes re-mapped onto beads, its small change planned like a project).
UPSTREAM_JSON="$PLUGIN_DIR/.upstream.json"
sync_is_recorded_as_v7_1_0() {
  [ "$(jq -r '.tag' "$UPSTREAM_JSON")" = "v7.1.0" ] || { echo '       .upstream.json tag'; return 1; }
  [ "$(jq -r '.commit' "$UPSTREAM_JSON")" = "522986dabe61efd8bee711a6ffe30df679cf6195" ] || { echo '       .upstream.json commit'; return 1; }
  [ "$(jq -r '.synced' "$UPSTREAM_JSON")" = "2026-12-17" ] || { echo '       .upstream.json synced'; return 1; }
  grep -qF 'Synced with upstream **v7.1.0**' "$PLUGIN_DIR/README.md" || { echo '       README sync line'; return 1; }
  grep -qF 'task-done' "$PLUGIN_DIR/README.md" && grep -qF 'diagnosing-superpowers' "$PLUGIN_DIR/README.md" \
    || { echo '       README does not describe Native-on-beads and the diagnosis skill'; return 1; }
  grep -qF "Brainstorming's sizes map onto beads" "$PLUGIN_DIR/README.md" \
    || { echo '       README does not describe the size mapping'; return 1; }
}
# The root README row and the marketplace entry describe the plugin identically.
root_readme_matches_the_marketplace() {
  local d; d="$(jq -r '.plugins[] | select(.name == "superpowers") | .description' "$MARKETPLACE")"
  grep -qF "| $d |" "$REPO_ROOT/README.md"
}
check "the sync is recorded as v7.1.0 everywhere"          sync_is_recorded_as_v7_1_0
check "the root README row matches the marketplace entry" root_readme_matches_the_marketplace
# The README's account of a small change follows brainstorming: planned like a
# project (short design doc, feature beads, writing-plans); only an opt-out keeps
# a minimal epic. The old "agreed in chat" / "only an epic" wording is gone, and
# the fork-only references moved out for the compaction cut are described.
readme_describes_the_v7_0_1_small_change() {
  local r="$PLUGIN_DIR/README.md" bad=0
  ! grep -qF 'agreed in chat' "$r" || { echo '       README still says a small change is agreed in chat'; bad=1; }
  ! grep -qF 'and only an epic' "$r" || { echo '       README still says a small change gets only an epic'; bad=1; }
  grep -qF 'A small change is planned like a project' "$r" || { echo '       README lacks the small-change bullet'; bad=1; }
  grep -qF 'minimal epic' "$r" || { echo '       README does not say the opt-out keeps a minimal epic'; bad=1; }
  grep -qF 'compaction cut' "$r" || { echo '       README lacks the compaction-cut references bullet'; bad=1; }
  grep -qF 'skills/using-spec-kit/references/converge.md' "$r" || { echo '       README does not name converge.md'; bad=1; }
  [ "$bad" -eq 0 ]
}
# Every divergent / not_vendored key names a file that exists (not_vendored: must
# be absent), so a move leaves no stale entry behind.
upstream_json_has_no_stale_keys() {
  local k bad=0
  while IFS= read -r k; do
    [ -e "$PLUGIN_DIR/$k" ] || { printf '       stale divergent entry: %s\n' "$k"; bad=1; }
  done < <(jq -r '.divergent | keys[]' "$UPSTREAM_JSON")
  return "$bad"
}
# Fork text moved into references/ keeps a recorded reason under its new path.
moved_references_have_reasons() {
  local k bad=0
  for k in skills/writing-skills/references/discovery.md skills/writing-skills/references/persuasion-principles.md \
           skills/writing-skills/references/testing-skills-with-subagents.md skills/writing-plans/references/storing-the-plan.md \
           skills/using-spec-kit/references/converge.md skills/subagent-driven-development/references/batching.md \
           skills/subagent-driven-development/references/resuming.md skills/executing-plans/references/preflight.md; do
    jq -e --arg k "$k" '.divergent[$k] | type == "string" and length > 0' "$UPSTREAM_JSON" > /dev/null \
      || { printf '       no reason for %s\n' "$k"; bad=1; }
  done
  # byte-identical to upstream v7.0.1: no reason needed, so none is kept
  for k in skills/diagnosing-superpowers/templates/issue.md skills/subagent-driven-development/references/cannot-verify.md; do
    jq -e --arg k "$k" '.divergent | has($k) | not' "$UPSTREAM_JSON" > /dev/null \
      || { printf '       %s is upstream verbatim; drop its reason\n' "$k"; bad=1; }
  done
  return "$bad"
}
check "the README describes the v7.0.1 small change"       readme_describes_the_v7_0_1_small_change
check ".upstream.json has no stale entry"                   upstream_json_has_no_stale_keys
check "moved references carry reasons, verbatim files none" moved_references_have_reasons

# A failing `br close` is itself an exit-1 cause — the bead has not moved yet,
# so it belongs beside the staged-stranger and wrong-argument causes, not the
# exit-2 sentence. Plain `grep -qF 'br close'` would pass vacuously in
# subagent-driven-development/SKILL.md: that file already says "br close" in
# its dispatch diagram and example commands, unrelated to the exit-1 sentence.
# Anchor on the exit-1 sentence's own wording instead.
#
# close-feature's exit 1 carries the identical cause, and an agent that reads
# "a still-open child, a staged stranger, or a bad base ... fix that and run it
# again" will loop on a br close that keeps failing. Pin that sentence's full
# cause list too — as one normalized read, because it wraps at a different
# column in each skill and three independent substring greps would pass on a
# file that never states them together.
#
# Both paragraphs end in the same clause, so a bare per-file grep for it is
# satisfied by whichever paragraph still has it and stops pinning the other.
# Each cause list is therefore matched whole, which anchors the clause inside
# its own paragraph: deleting it from either one fails this check on its own.
TASK_EXIT_ONE_CAUSES='something outside `.beads/` was staged, an argument was wrong, or the `br close` call itself failed'
FEATURE_EXIT_ONE_CAUSES='a still-open child, a staged stranger, a base that is not an ancestor of HEAD, or the `br close` call itself failed'

# Both executors keep each paragraph in its own step's reference: close-task's
# in SDD's step 5 and executing-plans' step 4, close-feature's in SDD's step 6
# and executing-plans' step 5.
exit_one_prose_names_the_close_failure() {
  local f norm bad=0
  for f in "$EP_REFS/completing-a-task.md" "$SDD_REFS/completing-a-task.md"; do
    norm="$(tr '\n' ' ' < "$f" | tr -s ' ')"
    printf '%s' "$norm" | grep -qF "$TASK_EXIT_ONE_CAUSES" \
      || { printf '       close-task exit-1 causes are incomplete: %s\n' "${f#"$PLUGIN_DIR"/}"; bad=1; }
  done
  for f in "$EP_REFS/closing-a-feature.md" "$SDD_REFS/closing-a-feature.md"; do
    norm="$(tr '\n' ' ' < "$f" | tr -s ' ')"
    printf '%s' "$norm" | grep -qF "$FEATURE_EXIT_ONE_CAUSES" \
      || { printf '       close-feature exit-1 causes are incomplete: %s\n' "${f#"$PLUGIN_DIR"/}"; bad=1; }
  done
  sdd_points_at '### 5. Complete the task' completing-a-task.md || bad=1
  sdd_points_at '### 6. Close the feature' closing-a-feature.md || bad=1
  ep_points_at '### 4. Complete the task' completing-a-task.md || bad=1
  ep_points_at '### 5. Close the feature' closing-a-feature.md || bad=1
  grep -qF 'or the `br close` call itself failed' "$COMMIT_DISCIPLINE" \
    || { echo '       commit-discipline exit-1 row omits the br close failure'; bad=1; }
  [ "$bad" -eq 0 ]
}

# A re-run is now the *only* way close-task's exit 1 shows up in practice —
# `br close` refuses the second close — so both execution skills have to say
# what it means rather than sending the caller to fix an index that is fine.
close_task_exit_one_names_the_rerun() {
  local f norm bad=0
  for f in "$EP_REFS/completing-a-task.md" "$SDD_REFS/completing-a-task.md"; do
    norm="$(tr '\n' ' ' < "$f" | tr -s ' ')"
    printf '%s' "$norm" |
      grep -qF 'because the task is already closed, which means an earlier run already closed it' \
      || { printf '       close-task exit-1 prose does not name the re-run: %s\n' "${f#"$PLUGIN_DIR"/}"; bad=1; }
  done
  ep_points_at '### 4. Complete the task' completing-a-task.md || bad=1
  [ "$bad" -eq 0 ]
}

check "the exit-1 prose names a failing br close" exit_one_prose_names_the_close_failure
check "close-task's exit-1 prose names the re-run" close_task_exit_one_names_the_rerun

# `br list` excludes closed issues unless you pass -a. Both execution skills
# print the feature listing and then say "a feature whose status is closed is
# already collapsed — skip it", which is unreachable advice without -a: the
# status column can never read `closed`.
feature_listing_shows_closed_features() {
  local f bad=0
  for f in "$EXEC_PLANS" "$SDD_REFS/setup.md"; do
    grep -qF 'br list --type feature -a --json' "$f" \
      || { printf '       feature listing cannot show a closed feature: %s\n' "${f#"$PLUGIN_DIR"/}"; bad=1; }
  done
  [ "$bad" -eq 0 ]
}
# The mirror image: the epic's open-children sweep must NOT filter on the status
# "open", which is an equality match that hides in_progress and blocked children
# while `br close <epic-id>` still refuses because of them.
epic_child_listing_sees_every_unclosed_status() {
  local f="$PLUGIN_DIR/skills/finishing-a-development-branch/SKILL.md"
  grep -qF 'br list --json |' "$f" \
    || { echo '       the epic child listing is not the default listing'; return 1; }
  ! grep -qF 'br list --status open --json |' "$f" \
    || { echo '       the epic child listing still filters on --status open'; return 1; }
}

# The same equality trap, in the final review's bug triage: a bug bead someone
# already started is `in_progress`, and `--status open` drops it out of the list
# the reviewer triages before merge.
final_review_bug_listing_sees_every_unclosed_status() {
  grep -qF 'br list --type bug --json |' "$SDD_REFS/final-review.md" \
    || { echo '       the final-review bug listing is not the default listing'; return 1; }
  ! grep -qF 'br list --type bug --status open' "$SDD_SKILL" "$SDD_REFS"/*.md \
    || { echo '       the final-review bug listing still filters on --status open'; return 1; }
}

# The worked transcript is what an agent imitates, so it cannot contradict the
# rule stated earlier in the same file: features are taken in creation order,
# because ids sort lexicographically and `<epic>.10` would precede `<epic>.2`.
sdd_example_agrees_with_the_feature_ordering_rule() {
  grep -qF 'never id order' "$SDD_REFS/setup.md" \
    || { echo '       the creation-order rule is gone'; return 1; }
  ! grep -qF 'in id order' "$SDD_SKILL" "$SDD_REFS"/*.md \
    || { echo '       the worked example still takes features in id order'; return 1; }
}

# The active-epic lookup has to survive the epic itself being in_progress.
# `--status` filters on equality, so the flag would make the epic invisible to
# every skill in the chain the moment execution marks it started — a fail-quiet
# that strands a project mid-flight. Bare `br list` excludes closed and includes
# every unclosed status.
# brainstorming is in the list for its `sp-active` sweep: it carries no status
# filter today, and adding one there would break the one-active-epic invariant
# the sweep exists to hold.
ACTIVE_EPIC_LOOKUP_FILES="$PLUGIN_DIR/skills/executing-plans/SKILL.md
$PLUGIN_DIR/skills/writing-plans/SKILL.md
$PLUGIN_DIR/skills/subagent-driven-development/references/setup.md
$PLUGIN_DIR/skills/finishing-a-development-branch/SKILL.md
$PLUGIN_DIR/skills/brainstorming/references/beads.md"

active_epic_lookup_sees_every_unclosed_status() {
  local f rc=0
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    # Positive form first: absence-only would pass just as happily on a file
    # whose lookup someone deleted outright.
    if ! grep -qF 'br list --type epic --label sp-active' "$f"; then
      printf '       the active-epic lookup is gone: %s\n' "$(basename "$(dirname "$f")")"
      rc=1
    fi
    if grep -qF 'label sp-active --status open' "$f"; then
      printf '       still filters the active epic on --status open: %s\n' "$(basename "$(dirname "$f")")"
      rc=1
    fi
  done <<EOF
$ACTIVE_EPIC_LOOKUP_FILES
EOF
  return "$rc"
}

# Suite-wide backstop for the same equality trap: `br list --status open` has
# turned up four times now (three fixed above, plus the plan-document reviewer
# prompt), each one hiding an in_progress or blocked bead from a listing that
# needs every unclosed status. Rather than adding a fifth named check for the
# next occurrence, forbid the literal everywhere under skills/ in one sweep.
# The three surviving `--status open` mentions there are prose warning against
# the flag, not the flag itself, so they do not contain this literal and do not
# trip the guard.
no_skill_filters_a_listing_to_status_open() {
  local hits
  hits="$(grep -rF 'br list --status open' "$PLUGIN_DIR/skills/" 2>/dev/null)"
  [ -z "$hits" ] || { printf '       equality-filtered listing found:\n%s\n' "$hits"; return 1; }
}

check "the feature listing shows closed features"      feature_listing_shows_closed_features
check "the epic child listing sees every open status"  epic_child_listing_sees_every_unclosed_status
check "the active-epic lookup sees every open status" active_epic_lookup_sees_every_unclosed_status
check "no skill under skills/ filters a listing to --status open" no_skill_filters_a_listing_to_status_open
check "the final-review bug listing sees every open status" final_review_bug_listing_sees_every_unclosed_status
check "the SDD example takes features in creation order"    sdd_example_agrees_with_the_feature_ordering_rule

# --- one fact, one field ------------------------------------------------------
# The spec used to land twice: brainstorming wrote the whole of spec.md into the
# epic's `design` — acceptance-criteria section and all — and then passed that
# same block again as --acceptance-criteria. Two copies of one list is two lists
# that drift, and the drift is invisible because `br show` prints both.
#
# The design write is verified byte-exact against spec.md, so the criteria
# cannot simply be stripped at write time: they have to be out of spec.md from
# the start, which means their own scratch file and their own guarded read.
brainstorming_reads_criteria_from_their_own_file() {
  grep -qF 'cat /path/to/scratch/acceptance.md' "$BS_BEADS" \
    || { echo '       criteria are not loaded from their own file'; return 1; }
  grep -qF -- '--acceptance-criteria="$acceptance"' "$BS_BEADS" \
    || { echo '       --acceptance-criteria is not fed from that read'; return 1; }
}
# The placeholder that used to re-inline the spec's own block must be gone.
brainstorming_does_not_reinline_the_spec_block() {
  ! grep -qF -- "--acceptance-criteria \"<the spec's acceptance criteria>\"" "$BRAINSTORM" "$BS_BEADS"
}
# ...and the rule itself has to be stated, or the next spec grows the section back.
brainstorming_forbids_the_criteria_section_in_design() {
  grep -qF 'no `## Acceptance criteria` heading' "$BS_BEADS"
}
# A feature bead has the same fields the epic does; cramming its criteria into
# the description is the same bug one level down.
features_use_the_criteria_field() {
  grep -qF -- '--acceptance-criteria="<how we know it is delivered>"' "$BS_BEADS" \
    || { echo '       feature criteria are not in their own field'; return 1; }
  ! grep -qF 'what it delivers + acceptance criteria' "$BRAINSTORM" "$BS_BEADS" \
    || { echo '       feature description still carries the criteria'; return 1; }
}
# Same rule for a task body, which is verified byte-exact the same way.
plans_forbid_a_done_section_in_the_task_body() {
  grep -qF 'carries no "Done when" or "Acceptance criteria" section' "$WRITE_PLANS"
}
# writing-plans owns the epic's `notes` and nothing else: brainstorming already
# wrote Goal/Architecture/Tech Stack into the description, so re-writing the
# same summary is a second copy of one fact.
plans_do_not_rewrite_the_epic_description() {
  ! grep -qF -- '--description="Goal: …' "$WRITE_PLANS" \
    || { echo '       still unconditionally rewrites the epic description'; return 1; }
  grep -qF 'brainstorming wrote them there' "$WRITE_PLANS" \
    || { echo '       does not say the description is already written'; return 1; }
}
# Both self-reviews are where a regrown duplicate gets caught before it ships.
both_self_reviews_check_field_boundaries() {
  local f bad=0
  for f in "$BRAINSTORM" "$WRITE_PLANS"; do
    grep -qF 'Field boundaries' "$f" \
      || { printf '       no field-boundary check: %s\n' "${f#"$PLUGIN_DIR"/}"; bad=1; }
  done
  [ "$bad" -eq 0 ]
}

check "brainstorming reads the criteria from their own file"  brainstorming_reads_criteria_from_their_own_file
check "brainstorming no longer re-inlines the spec's block"   brainstorming_does_not_reinline_the_spec_block
check "brainstorming forbids a criteria section in design"    brainstorming_forbids_the_criteria_section_in_design
check "feature beads use the acceptance_criteria field"       features_use_the_criteria_field
check "task bodies carry no done-test section of their own"   plans_forbid_a_done_section_in_the_task_body
check "writing-plans does not rewrite the epic description"   plans_do_not_rewrite_the_epic_description
check "both self-reviews check field boundaries"              both_self_reviews_check_field_boundaries

# --- br flag values that begin with `-` ---------------------------------------
# `br` parses a flag value beginning with `-` as another flag and aborts the
# whole update, writing neither field. Every Markdown bullet list begins with
# `- `, and an acceptance-criteria value is always a bullet list — so
# `--acceptance-criteria "$acceptance"` never worked, while
# `--acceptance-criteria="$acceptance"` always does. The fork documented BOTH
# forms at once: brainstorming's bounded path used `=` and stated the rule,
# and its architectural path four sections earlier still used the space form,
# as did writing-plans for the epic's `notes` — which hold the Global
# Constraints, i.e. a bullet list, i.e. the guaranteed failure. These are
# prose files; nothing but this check compiles them.
#
# Scoped to the flags whose values are caller-supplied free text. Flags with
# enumerated values (`--type`, `--status`, `--priority`, `--parent`) can never
# begin with `-` and are deliberately out of scope.
free_text_br_flags_use_the_equals_form() {
  local hits
  hits="$(grep -rnE -- '--(design|acceptance-criteria|notes|description|reason) +"' \
            "$PLUGIN_DIR/skills" "$PLUGIN_DIR/scripts" 2>/dev/null || true)"
  [ -z "$hits" ] || {
    printf '       space-separated br flag value (use --flag=value):\n%s\n' "$hits"
    return 1
  }
}
# ...and the reason has to be written down, or the next edit reverts it.
brainstorming_states_the_flag_form_rule() {
  grep -qF 'is otherwise parsed as another flag' "$BS_BEADS"
}

check "br free-text flag values use the --flag=value form"    free_text_br_flags_use_the_equals_form
check "brainstorming says why the = form is required"         brainstorming_states_the_flag_form_rule

# --- every consumer reads the whole bead --------------------------------------
# Storing a fact once only works if the readers fetch it. Every consumer used
# `jq -r '.[0].design'`, which returns exactly one field — so the moment the
# acceptance criteria stopped being duplicated into `design`, an implementer,
# a task reviewer and a spec reviewer would each have been handed a brief with
# its bar missing, and would have judged "is this done?" against a question
# they could not see. `br show <id>` prints every field; these are the reads
# that must use it.
#
# Three single-field reads are deliberate and must NOT be swept up: the `jq -j`
# round-trip verifications (which check one field byte-exactly), the epic's
# `notes` read (which exists precisely to fetch the constraints without
# dragging the whole spec into a context), and SDD Setup's `br show <epic-id>`
# read of the epic's own `design` (the spec) — that fetches the epic, not a
# task's brief, so no `acceptance_criteria` field is at risk of being dropped.
# So this greps for the brief-fetching form specifically, not for `jq` in
# general. The prose that *warns against* the old form necessarily quotes
# it, so lines also saying "not" / "never" / "drops" are excluded too. The
# epic's spec read is excluded on the exact contiguous command, not the
# bare substring `br show <epic-id>`. That narrows the evasion without
# closing it: a bare-substring exclusion would drop every line that so much
# as mentions the epic read, while the contiguous form drops only lines that
# actually carry it. The filter is still `grep -vF` over a whole line, so a
# line carrying both the epic-spec command AND a genuine `<task-id>`
# single-field read is still swallowed — line granularity is the limit of a
# grep-based guard, and the anchor buys the ordinary case, not the
# adversarial one. Both the real check and its regression probe
# below call this one function so the two can't drift apart.
single_field_design_hits() {
  grep -rn "jq -r '\.\[0\]\.design'" --include='*.md' "$1" \
    | grep -viE 'not |never |drops ' \
    | grep -vF "br show <epic-id> --json | jq -r '.[0].design'" || true
}
no_consumer_fetches_a_brief_by_single_field() {
  local hits bad=0
  hits="$(single_field_design_hits "$PLUGIN_DIR/skills")"
  if [ -n "$hits" ]; then
    printf '       still fetches a brief by single field:\n%s\n' "$hits"
    bad=1
  fi
  [ "$bad" -eq 0 ]
}
# The adversarial line the substring exclusion used to swallow, built as a
# hermetic fixture under $WORK (never in the repo tree) so a future
# re-widening of the exclusion trips this instead of shipping silently.
EVASION_DIR="$WORK/single-field-evasion/skills"
mkdir -p "$EVASION_DIR"
cat > "$EVASION_DIR/adversarial.md" <<'EOF'
Read the epic's design (`br show <epic-id> --json | jq -r '.[0].notes'`) and the task's brief (`br show <task-id> --json | jq -r '.[0].design'`).
EOF
guard_catches_the_substring_evasion() {
  local hits
  hits="$(single_field_design_hits "$EVASION_DIR")"
  [ -n "$hits" ]
}
# ...and the deliberate ones are still there, so the sweep above didn't overreach.
deliberate_single_field_reads_survive() {
  grep -qF "jq -j '.[0].design'" "$BS_BEADS" \
    || { echo '       lost the byte-exact spec round-trip check'; return 1; }
  grep -qF "jq -j '.[0].design'" "$WP_STORING" \
    || { echo '       lost the byte-exact task round-trip check'; return 1; }
  grep -qF "jq -r '.[0].notes'" "$EXEC_PLANS" \
    || { echo '       lost the constraints-only read of the epic'; return 1; }
  grep -qF "br show <epic-id> --json | jq -r '.[0].design'" "$SDD_REFS/setup.md" \
    || { echo '       lost SDD Setup'"'"'s read of the epic spec'; return 1; }
}
# Each dispatched reader's brief source, named individually — a repo-wide grep
# passes vacuously if a file simply stops mentioning the brief at all.
every_dispatched_reader_gets_the_whole_bead() {
  local f bad=0
  for f in subagent-driven-development/task-reviewer-prompt.md \
           subagent-driven-development/re-review-prompt.md; do
    grep -qF 'the command that fetches the task brief —' "$PLUGIN_DIR/skills/$f" \
      || { printf '       no brief source: %s\n' "$f"; bad=1; continue; }
    grep -qF '`br show <task-id>` — the same source' "$PLUGIN_DIR/skills/$f" \
      || { printf '       brief source is not the whole bead: %s\n' "$f"; bad=1; }
  done
  grep -qF '`br show <epic-id>` — the reviewer runs it' \
    "$PLUGIN_DIR/skills/brainstorming/builder-check-prompt.md" \
    || { echo '       the builder check does not read the whole epic'; bad=1; }
  [ "$bad" -eq 0 ]
}
# The judged plan skip has no task beads at all, so the epic's own criteria are
# the only bar that exists on that path — a design-only read leaves none.
plan_skip_reads_the_epics_criteria() {
  grep -qF 'the epic'"'"'s criteria are the only bar' "$BS_SKIP" && bs_skip_points_at_its_reference
}
# The done-test is validated before dispatch, using the field seam task-brief
# has always had but nothing ever passed.
sdd_validates_the_done_test_before_dispatch() {
  grep -qF 'scripts/task-brief <task-id> acceptance_criteria' "$SDD_REFS/dispatching-the-implementer.md" &&
    sdd_points_at '### 1. Dispatch the implementer' dispatching-the-implementer.md
}
# task-brief's allowlist is what makes that call legal, and its emptiness check
# is what gives it teeth; pin both so a change to the script can't silently turn
# the dispatch guard above into a no-op that always passes.
printf '%s' '[{"id":"br-ac","design":"body\n","acceptance_criteria":"the bar\n"}]' > "$ISSUES/br-ac.json"
printf '%s' '[{"id":"br-noac","design":"body\n","acceptance_criteria":""}]'        > "$ISSUES/br-noac.json"

task_brief_accepts_a_filled_criteria_field() { run br-ac acceptance_criteria; }
task_brief_rejects_an_empty_criteria_field() { run br-noac acceptance_criteria; }

check "no consumer fetches a brief by single field"        no_consumer_fetches_a_brief_by_single_field
check "the deliberate single-field reads survive"          deliberate_single_field_reads_survive
check "guard catches the substring-evasion adversarial line" guard_catches_the_substring_evasion
check "every dispatched reader gets the whole bead"        every_dispatched_reader_gets_the_whole_bead
check "the plan-skip path reads the epic's criteria"       plan_skip_reads_the_epics_criteria
check "SDD validates the done-test before dispatching"     sdd_validates_the_done_test_before_dispatch
check     "task-brief accepts a filled acceptance_criteria" task_brief_accepts_a_filled_criteria_field
check_not "task-brief rejects an empty acceptance_criteria" task_brief_rejects_an_empty_criteria_field

# --- priority, and the open children it turned up -----------------------------
# `priority` defaults to null. Bug beads were filed without it, so a Critical
# finding and a deferred Minor sat in the tree indistinguishable — the severity
# existed only inside the description prose, invisible to `br list --sort
# priority` and ranked identically by `br ready`'s hybrid sort (which puts
# P0/P1 first, then everything else by created_at).
bug_beads_carry_their_severity() {
  grep -qF -- '--type bug --parent <epic-id> --priority <P>' "$SDD_REFS/fix-loop.md" \
    || { echo '       bug beads are still filed without a priority'; return 1; }
  grep -qF 'Important → `1`, Minor → `3`' "$SDD_REFS/fix-loop.md" \
    || { echo '       no severity-to-priority mapping'; return 1; }
  sdd_points_at '### 4. The fix loop' fix-loop.md
}
# Setting it is only half the fix: the final review's triage list has to read it
# back, or the field is written and never used.
final_review_triages_by_priority() {
  grep -qF 'br list --type bug --json' "$SDD_REFS/final-review.md" \
    || { echo '       the final review has no bug triage listing'; return 1; }
  grep -qF '"P\(.priority // "?") \(.id) \(.title)"' "$SDD_REFS/final-review.md" \
    || { echo '       the triage listing never reads the priority back'; return 1; }
}
# `br list --json` returns {issues: [...]}; `br show --json` returns a bare
# array. Both jq expressions this repo now ships had better use the right one.
list_json_shape_is_documented() {
  grep -qF '`br list --json` returns `{issues: [...]}`' "$SDD_REFS/final-review.md" \
    || { echo '       the br list JSON shape is not stated'; return 1; }
  ! grep -n 'br list .*--json' "$SDD_SKILL" "$SDD_REFS"/*.md "$FINISHING" | grep -qF "jq -r '.[]" \
    || { echo '       a br list read uses the br show array shape'; return 1; }
}

# Following `priority` turned up a hard failure, not just an unused field: SDD
# parents its bug beads to the epic, and `br close <epic-id>` refuses outright
# while ANY child is open — "epic has N/M open children", exit non-zero,
# nothing closed. Step 7 listed only still-open *features*, so on any project
# where a bug was filed, the documented close sequence simply errored out.
finishing_lists_every_open_child() {
  grep -qF 'every** still-open child, not just its features' "$FINISHING" \
    || { echo '       Step 7 still lists features only'; return 1; }
  grep -qF 'makes `br close <epic-id>` refuse outright' "$FINISHING" \
    || { echo '       the refusal is not explained'; return 1; }
}
# The discard path is the one place --force is right: abandoning the epic
# abandons its children on purpose.
discard_forces_past_open_children() {
  grep -qF 'br close <epic-id> --force --reason="discarded"' "$FINISHING"
}
# ...and it must stay off the normal path, or the guard is decorative. Counting
# every mention would be wrong — the prose that tells you when to reach for
# --force necessarily names it — so this checks the region that matters: the
# Option 1 close block, which runs on every ordinary finish. A --force there
# closes the epic over the top of open children silently, every single time.
force_is_absent_from_the_normal_close_path() {
  sed -n '/Option 1 (merged locally)/,/Option 2 (PR)/p' "$FINISHING" | grep -q -- '--force'
}

# The Finish roll-up's child enumeration must include closed issues: by the
# time Finish runs, essentially every task under the epic is closed, and
# `br list` excludes closed issues unless told otherwise. A fix round on this
# task caught the shipped command using bare `br list --json`, which returned
# nothing against a real repo. This extracts and runs the actual fenced
# command from the skill — not a hand-copied stand-in — against a fixture
# epic with one closed child holding a Ruling comment, so a future edit that
# drops `--all` fails here instead of silently emptying the roll-up again.
finish_rollup_command() {
  sed -n '/^### Finish$/,$p' "$SDD_REFS/final-review.md" |
    sed -n '/^```bash$/,/^```$/p' | sed '1d;$d'
}
printf '%s' '[{"id":"ccp-rollup","status":"open"}]' > "$ISSUES/ccp-rollup.json"
printf '%s' '[{"id":"ccp-rollup.1","status":"closed","comments":[{"text":"Ruling: test ruling for the rollup"},{"text":"Ruling: parked — a contested finding — the code stands"}]}]' \
  > "$ISSUES/ccp-rollup.1.json"
finish_rollup_finds_closed_child_rulings() {
  local cmd out
  cmd="$(finish_rollup_command | sed 's/<epic-id>/ccp-rollup/g')"
  out="$(bash -c "$cmd")" || return 1
  printf '%s\n' "$out" | grep -qF 'ccp-rollup.1: Ruling: test ruling for the rollup' \
    || { echo '       the acted-on ruling did not reach the roll-up'; return 1; }
  # Two of the breaker's three outcomes park the finding. The park comment used
  # to read `parked — <finding> — Ruling: <why>`, with the marker mid-string,
  # so `startswith("Ruling:")` could not see it: the roll-up promised "breaker
  # adjudications, all of them" and delivered only the third kind. The park form
  # now opens with the marker, and this is what proves it survives the filter.
  printf '%s\n' "$out" | grep -qF 'ccp-rollup.1: Ruling: parked' \
    || { echo '       a parked ruling did not reach the roll-up'; return 1; }
}
# The invariant behind that: every ruling comment the skill documents opens
# with the marker, wherever in the skill it appears.
every_documented_ruling_opens_with_the_marker() {
  local hits
  hits="$(grep -n 'br comments add [^"]*"[^"]*Ruling:' "$SDD_SKILL" "$SDD_REFS"/*.md \
            | grep -v 'br comments add [^"]*"Ruling:' || true)"
  [ -z "$hits" ] || {
    printf '       ruling marker is not at the start of the comment:\n%s\n' "$hits"
    return 1
  }
}
# ...and the roll-up must keep filtering on that prefix, or the invariant above
# guards nothing.
rollup_filters_on_the_ruling_prefix() {
  grep -qF 'select(.text | startswith("Ruling:") or startswith("minor (deferred):"))' "$SDD_REFS/final-review.md" &&
    sdd_points_at '## Final Review' final-review.md
}

check "bug beads carry their severity as a priority"     bug_beads_carry_their_severity
check "the final review triages bugs by priority"        final_review_triages_by_priority
check "the br list JSON shape is documented and used"    list_json_shape_is_documented
check "Step 7 lists every open child, not just features" finishing_lists_every_open_child
check "the discard path forces past open children"       discard_forces_past_open_children
check_not "--force stays off the normal close path"      force_is_absent_from_the_normal_close_path
check "the Finish roll-up's enumeration finds closed-child rulings" finish_rollup_finds_closed_child_rulings
check "every documented ruling comment opens with the marker" every_documented_ruling_opens_with_the_marker
check "the Finish roll-up filters on the Ruling: prefix"      rollup_filters_on_the_ruling_prefix

# A refused `git worktree remove` means the tree holds files that exist nowhere
# else. The skill must show them and ask; --force there destroys uncommitted
# work permanently, which is the one worktree mistake with no undo.
refusal_is_handled_by_asking() {
  grep -qF 'git -C "$WORKTREE_PATH" status --porcelain -uall' "$FINISHING"
}
# Excluding the whole prohibition sentence would be wrong the same way
# counting every --force mention would be wrong elsewhere in this suite:
# the prose that tells the reader never to force removal necessarily names
# it. So this excludes exactly that contiguous phrase, verbatim, and checks
# the rest of the block for a --force it should never contain. Anchored on
# the full phrase rather than a bare "never" on purpose — a loose filter
# would also swallow a line like "never do X, so --force is fine", and a
# future reword of this sentence should re-trip the check, not sail past it.
refusal_block_never_forces() {
  sed -n '/If removal is refused/,/^\*\*Otherwise:\*\*/p' "$FINISHING" \
    | grep -vF 'Never `--force` on your own initiative.' \
    | grep -q -- '--force'
}

check     "a refused worktree removal is handled by asking" refusal_is_handled_by_asking
check_not "the refusal block never reaches for --force"     refusal_block_never_forces

# --- skill cross-references ---------------------------------------------------
# Skill files link to sibling files by relative path. A link to a file that does
# not exist is dead weight in a prompt: the agent is told to read a path that
# 404s. This suite is the only thing that would notice, because nothing renders
# these documents. Written for bash 3.2 — no mapfile, no associative arrays.
SKILLS_DIR="$REPO_ROOT/plugins/superpowers/skills"

# Emits one relative Markdown link target per line for one file.
#
# The first version of this matched only `](../`, `](./` and `](references/`,
# which made every same-directory link invisible — and the SDD skill alone
# carries three of them (implementer-prompt.md, task-reviewer-prompt.md, and
# re-review-prompt.md). requesting-code-review's code-reviewer.md is not one
# of them: from the SDD skill it is reached via `../`, already matched by the
# old pattern, and its own same-directory link lives in
# requesting-code-review/SKILL.md. The pattern is now shape-agnostic: any
# `](<target>.md`, which subsumes all three old cases. The caller still drops
# `http*` and absolute targets.
#
# Fenced blocks are skipped, and that exclusion is what makes the widening
# safe rather than noisy: writing-skills/anthropic-best-practices.md quotes
# fourteen example skill bodies containing links like `[FORMS.md](FORMS.md)`
# and `[reference/finance.md](reference/finance.md)`. Those are sample content
# illustrating progressive disclosure, not this fork's own cross-references,
# and no file that should resolve would ever have to. (Verified: every link
# this suite matched before the widening lives in prose, so nothing that was
# checked has stopped being checked.)
#
# A `#fragment` is cut with the target, since `[^)#]` stops at the `#`.
skill_link_targets() {
  awk '
    /^[[:blank:]]*```/ { fence = !fence; next }
    fence { next }
    {
      line = $0
      while (match(line, /\]\([^)#]*\.md/)) {
        print substr(line, RSTART + 2, RLENGTH - 2)
        line = substr(line, RSTART + RLENGTH)
      }
    }
  ' "$1"
}

every_skill_reference_link_resolves() {
  local bad=0 f target dir
  while IFS= read -r f; do
    dir=$(dirname "$f")
    # Markdown inline links whose target ends in .md and is a relative path.
    while IFS= read -r target; do
      [ -n "$target" ] || continue
      case "$target" in
        http*|/*) continue ;;
      esac
      if [ ! -e "$dir/$target" ]; then
        printf '    dead link: %s -> %s\n' "${f#"$REPO_ROOT"/}" "$target" >&2
        bad=1
      fi
    done <<EOF
$(skill_link_targets "$f")
EOF
  done <<EOF
$(find "$SKILLS_DIR" -name '*.md')
EOF
  [ "$bad" -eq 0 ]
}

check "every relative .md link in a skill file resolves" every_skill_reference_link_resolves

# --- render-graphs.js stays CommonJS -------------------------------------------
# render-graphs.js is vendored without a package.json, so Node parses it as
# CommonJS. Upstream's copy uses ESM (`import`) and only works because upstream
# ships `"type": "module"` at its repo root. `node --check` is the cheapest way
# to catch a future sync taking that conversion: an `import` here is a syntax
# error, not a runtime surprise. Skipped where node is unavailable.
#
# Node >= 20.19/22.7 auto-detects ESM syntax and silently parses a CommonJS
# file containing a top-level `import` as a module instead of raising a syntax
# error, which would make a plain `node --check` pass on exactly the
# regression this guard exists to catch. --no-experimental-detect-module
# restores the strict CommonJS parse; fall back to a plain --check on a Node
# too old to know the flag.
RENDER_GRAPHS="$REPO_ROOT/plugins/superpowers/skills/writing-skills/render-graphs.js"

render_graphs_parses_as_commonjs() {
  command -v node > /dev/null 2>&1 || return 0
  if node --help 2>&1 | grep -q -- '--no-experimental-detect-module'; then
    node --no-experimental-detect-module --check "$RENDER_GRAPHS"
  else
    node --check "$RENDER_GRAPHS"
  fi
}

check "render-graphs.js parses under CommonJS" render_graphs_parses_as_commonjs

# --- manifest consistency -------------------------------------------------------
# plugin.json's description is what `/plugin` shows; it must match the
# marketplace entry.
plugin_json_description_matches_the_marketplace() {
  local p m
  p="$(jq -r '.description' "$PLUGIN_JSON")"
  m="$(jq -r '.plugins[] | select(.name == "superpowers") | .description' "$MARKETPLACE")"
  [ "$p" = "$m" ] || { printf '       plugin.json: %s\n       marketplace: %s\n' "$p" "$m"; return 1; }
}
check "plugin.json's description matches the marketplace entry" plugin_json_description_matches_the_marketplace

# `br ready --type task` lists ready tasks from every epic in the tree, so a
# leftover task from an abandoned epic can surface as "next". Every instruction
# scopes it to the active epic with --epic.
no_unscoped_br_ready() {
  local hits
  hits="$(grep -rn 'br ready --type task' --include='*.md' "$PLUGIN_DIR/skills" || true)"
  [ -z "$hits" ] || { printf '%s\n' "$hits" | sed "s|$PLUGIN_DIR/||; s/^/       /"; return 1; }
  grep -qF 'br ready --epic <epic-id> --type task' "$EXEC_PLANS" &&
  grep -qF 'br ready --epic <epic-id> --type task' "$SDD_REFS/setup.md"
}
check "every br ready instruction is scoped to the epic" no_unscoped_br_ready

# The Finish roll-ups promise rulings "in the order you made them". Fixture: the
# epic's ruling was made AFTER the child's, so an epic-first walk gets it wrong.
printf '%s' '[{"id":"ccp-order","status":"open","comments":[{"text":"Ruling: second — on the epic","created_at":"2026-09-02T10:00:00Z"}]}]' > "$ISSUES/ccp-order.json"
printf '%s' '[{"id":"ccp-order.1","status":"closed","comments":[{"text":"Ruling: first — on the task","created_at":"2026-09-01T10:00:00Z"},{"text":"minor (deferred): third — a polish note","created_at":"2026-09-03T10:00:00Z"}]}]' > "$ISSUES/ccp-order.1.json"
rollup_is_chronological() {
  local cmd out
  cmd="$("$1" | sed 's/<epic-id>/ccp-order/g')"
  out="$(bash -c "$cmd")" || return 1
  printf '%s\n' "$out" | grep -F 'Ruling:' | head -n 1 | grep -qF 'ccp-order.1: Ruling: first — on the task' \
    || { printf '       not chronological:\n%s\n' "$out" | sed 's/^/       /'; return 1; }
}
sdd_rollup_is_chronological()  { rollup_is_chronological finish_rollup_command; }
exec_rollup_is_chronological() {
  rollup_is_chronological exec_finish_rollup_command || return 1
  # Deferred minors still reach the executing-plans roll-up, in time order too.
  bash -c "$(exec_finish_rollup_command | sed 's/<epic-id>/ccp-order/g')" | tail -n 1 |
    grep -qF 'ccp-order.1: minor (deferred): third — a polish note'
}
check "SDD's Finish roll-up lists rulings in the order they were made"            sdd_rollup_is_chronological
check "executing-plans' Finish roll-up lists rulings in the order they were made" exec_rollup_is_chronological

# writing-plans hand-wraps at ~80 columns; the Review Focus insertion left one
# 93-column line in the notes paragraph.
writing_plans_notes_paragraph_is_wrapped() {
  awk '/^\*\*Global Constraints → the epic.s `notes`:\*\*/{p=1} p && /^$/{exit} p && length > 82 {bad=1; print "       " length ": " $0} END{exit bad}' "$WRITE_PLANS"
}
check "writing-plans' notes paragraph stays within ~80 columns" writing_plans_notes_paragraph_is_wrapped

# --- diagnosing-superpowers: session-facts --------------------------------------
# The deterministic half of the repeated-work and cost-and-time analyses, done
# in code so an analyst model only makes the judgment calls. The fixture is a
# hand-built Claude Code transcript whose line numbers and totals are known.
SESSION_FACTS="$PLUGIN_DIR/skills/diagnosing-superpowers/scripts/session-facts"
SF="$WORK/sf"; mkdir -p "$SF/sess/subagents"
SF_T="$SF/sess.jsonl"
LONG_CMD="$(printf 'echo %0400d' 0)"
u() { printf '{"input_tokens":%s,"cache_creation_input_tokens":%s,"cache_read_input_tokens":%s,"output_tokens":%s}' "$@"; }
tu() { # line: assistant tool_use  <msg-id> <ts> <usage> <tool-id> <name> <input-json>
  printf '{"type":"assistant","timestamp":"%s","message":{"id":"%s","content":[{"type":"tool_use","id":"%s","name":"%s","input":%s}],"usage":%s}}\n' "$2" "$1" "$4" "$5" "$6" "$3"; }
tr_() { # line: user tool_result <tool-id> <ts> <bytes>
  printf '{"type":"user","timestamp":"%s","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"%s","content":"%s"}]}}\n' "$2" "$1" "$(head -c "$3" /dev/zero | tr '\0' x)"; }
{
  printf '{"type":"permission-mode","permissionMode":"default","sessionId":"s1"}\n'                                    #  1
  printf '{"type":"user","origin":{"kind":"human"},"timestamp":"2026-09-01T10:00:00.000Z","message":{"role":"user","content":"Fix the bug"}}\n' #  2
  printf '{"type":"assistant","timestamp":"2026-09-01T10:00:01.000Z","message":{"id":"m1","content":[{"type":"text","text":"Looking."}],"usage":%s}}\n' "$(u 10 100 1000 50)" # 3
  tu m1 2026-09-01T10:00:02.000Z "$(u 10 100 1000 50)" t1 Read '{"file_path":"/w/a.py"}'                              #  4
  tr_ t1 2026-09-01T10:00:03.000Z 300                                                                                  #  5
  tu m2 2026-09-01T10:00:04.000Z "$(u 5 0 1100 20)" t2 Read '{"file_path":"/w/a.py"}'                                  #  6
  tr_ t2 2026-09-01T10:00:05.000Z 10                                                                                   #  7
  tu m3 2026-09-01T10:00:06.000Z "$(u 5 0 1200 30)" t3 Edit '{"file_path":"/w/a.py","old_string":"a","new_string":"b"}' #  8
  tr_ t3 2026-09-01T10:00:07.000Z 10                                                                                   #  9
  tu m4 2026-09-01T10:00:08.000Z "$(u 5 0 1300 10)" t4 Read '{"file_path":"/w/a.py"}'                                  # 10
  tr_ t4 2026-09-01T10:00:09.000Z 5000                                                                                 # 11
  tu m5 2026-09-01T10:00:10.000Z "$(u 1 0 100 1)" t5 Bash '{"command":"git status"}'                                   # 12
  tr_ t5 2026-09-01T10:00:11.000Z 10                                                                                   # 13
  tu m6 2026-09-01T10:00:12.000Z "$(u 1 0 100 1)" t6 Bash '{"command":"git status"}'                                   # 14
  tr_ t6 2026-09-01T10:00:13.000Z 10                                                                                   # 15
  tu m7 2026-09-01T10:00:14.000Z "$(u 1 0 100 1)" t7 Bash '{"command":"make build  "}'                                 # 16
  tr_ t7 2026-09-01T10:00:15.000Z 10                                                                                   # 17
  printf '{"type":"system","subtype":"compact_boundary","timestamp":"2026-09-01T10:01:00.000Z","compactMetadata":{"trigger":"auto","preTokens":150000,"postTokens":9000}}\n' # 18
  printf '{"type":"system","subtype":"turn_duration","durationMs":125000,"timestamp":"2026-09-01T10:02:05.000Z"}\n'   # 19
  printf '{"type":"user","origin":{"kind":"task-notification"},"timestamp":"2026-09-01T10:03:00.000Z","message":{"role":"user","content":"<task-notification>done</task-notification>"}}\n' # 20
  printf '{"type":"user","origin":{"kind":"human"},"timestamp":"2026-09-01T10:20:00.000Z","message":{"role":"user","content":"Now review it"}}\n' # 21
  tu m8 2026-09-01T10:20:01.000Z "$(u 1 0 100 1)" t8 Bash '{"command":"make build"}'                                   # 22
  tr_ t8 2026-09-01T10:20:02.000Z 10                                                                                   # 23
  tu m9 2026-09-01T10:20:03.000Z "$(u 20 500 2000 100)" t9 Agent '{"description":"Review task","prompt":"Check the diff against the brief"}' # 24
  tr_ t9 2026-09-01T10:20:50.000Z 10                                                                                   # 25
  tu m10 2026-09-01T10:20:51.000Z "$(u 1 0 100 1)" t10 Agent '{"description":"Review task","prompt":"Check the diff against the brief"}' # 26
  tr_ t10 2026-09-01T10:20:52.000Z 10                                                                                  # 27
  tu m11 2026-09-01T10:20:53.000Z "$(u 1 0 100 1)" t11 Bash "{\"command\":\"$LONG_CMD\"}"                              # 28
  tr_ t11 2026-09-01T10:20:54.000Z 10                                                                                  # 29
  tu m12 2026-09-01T10:20:55.000Z "$(u 1 0 100 1)" t12 Bash "{\"command\":\"$LONG_CMD\"}"                              # 30
  tr_ t12 2026-09-01T10:20:56.000Z 10                                                                                  # 31
  printf '{"type":"system","subtype":"turn_duration","durationMs":40000,"timestamp":"2026-09-01T10:21:00.000Z"}\n'    # 32
} > "$SF_T"
{
  printf '{"type":"assistant","timestamp":"2026-09-01T10:20:10.000Z","message":{"id":"s1","content":[{"type":"text","text":"a"}],"usage":%s}}\n' "$(u 1 10 100 5)"
  printf '{"type":"assistant","timestamp":"2026-09-01T10:20:11.000Z","message":{"id":"s1","content":[{"type":"text","text":"b"}],"usage":%s}}\n' "$(u 1 10 100 5)"
  printf '{"type":"assistant","timestamp":"2026-09-01T10:20:40.000Z","message":{"id":"s2","content":[{"type":"text","text":"c"}],"usage":%s}}\n' "$(u 2 0 200 8)"
} > "$SF/sess/subagents/agent-abc.jsonl"
printf '{"agentType":"general-purpose","description":"Review task","toolUseId":"t9"}\n' > "$SF/sess/subagents/agent-abc.meta.json"
printf '{"foo":1}\n{"bar":2}\n' > "$SF/foreign.jsonl"

sf() { bash "$SESSION_FACTS" "$@" 2>/dev/null; }
has() { printf '%s\n' "$1" | grep -qF -- "$2" || { printf '       missing: %s\n' "$2"; return 1; }; }

sf_repeats_groups_reads_and_names_the_edit_between() {
  local out; out="$(sf repeats "$SF_T")" || return 1
  has "$out" 'human turns: 2' &&
  has "$out" 'GROUP read Read count=3 lines=4,6,10 turns=1-1 key=/w/a.py' &&
  has "$out" '  4→6: nothing in between' &&
  has "$out" '  6→10: edit of the same file @8'
}
sf_repeats_strips_whitespace_and_names_compaction_and_prompt() {
  local out; out="$(sf repeats "$SF_T")" || return 1
  has "$out" 'GROUP shell Bash count=2 lines=16,22 turns=1-2 key=make build' &&
  has "$out" '  16→22: compaction @18; human prompt @21'
}
sf_repeats_exempts_status_checks_and_skips_singletons() {
  local out; out="$(sf repeats "$SF_T")" || return 1
  ! printf '%s\n' "$out" | grep -qF 'key=git status' || { echo '       git status was not exempted'; return 1; }
  ! printf '%s\n' "$out" | grep -q '^GROUP edit' || { echo '       a single edit was grouped'; return 1; }
}
sf_repeats_groups_subagents_by_description() {
  has "$(sf repeats "$SF_T")" 'GROUP subagent Agent count=2 lines=24,26 turns=2-2 key=Review task'
}
sf_output_is_context_safe() {
  local out; out="$( { sf repeats "$SF_T"; sf cost "$SF_T"; } )" || return 1
  has "$out" 'GROUP shell Bash count=2 lines=28,30' || return 1
  ! printf '%s\n' "$out" | awk 'length > 300 {bad=1} END{exit !bad}' || { echo '       an output line exceeds 300 characters'; return 1; }
}
sf_cost_counts_each_message_once() {
  local out; out="$(sf cost "$SF_T")" || return 1
  has "$out" 'assistant messages: 12 (13 records; usage counted once per message.id)' &&
  has "$out" 'tokens: input=52 cache_creation=600 cache_read=7300 output=217 total=8169' &&
  has "$out" 'turn 1 (line 2) total=5141' &&
  has "$out" 'turn 2 (line 21) total=3028'
}
sf_cost_reports_durations_gaps_results_compactions() {
  local out; out="$(sf cost "$SF_T")" || return 1
  has "$out" 'turn 1 line 19 125.0s' &&
  has "$out" 'turn 2 line 32 40.0s' &&
  has "$out" 'line 20 -> line 21: 17m00s' &&
  printf '%s\n' "$out" | sed -n '/^LARGEST TOOL RESULTS/{n;p;}' | grep -qF 'line 11 bytes=' &&
  has "$out" 'tool=Read tool_use_line=10 turn=1' &&
  has "$out" 'line 18 trigger=auto preTokens=150000 postTokens=9000'
}
sf_cost_reports_subagents() {
  has "$(sf cost "$SF_T")" 'agent-abc.jsonl description="Review task" dispatched_line=24 turn=2 messages=2 total=326 duration=30.0s'
}
sf_rejects_a_foreign_format()  { exits_with 3 bash "$SESSION_FACTS" repeats "$SF/foreign.jsonl"; }
sf_rejects_usage_errors() {
  exits_with 2 bash "$SESSION_FACTS" &&
  exits_with 2 bash "$SESSION_FACTS" bogus "$SF_T" &&
  exits_with 2 bash "$SESSION_FACTS" cost "$SF/missing.jsonl"
}

check "session-facts groups repeated reads and names the edit between them"      sf_repeats_groups_reads_and_names_the_edit_between
check "session-facts strips command whitespace and names compactions and prompts" sf_repeats_strips_whitespace_and_names_compaction_and_prompt
check "session-facts exempts status checks and skips singletons"                  sf_repeats_exempts_status_checks_and_skips_singletons
check "session-facts groups subagent dispatches by description"                   sf_repeats_groups_subagents_by_description
check "session-facts output stays context-safe"                                   sf_output_is_context_safe
check "session-facts counts each assistant message's usage once"                  sf_cost_counts_each_message_once
check "session-facts reports durations, gaps, largest results and compactions"    sf_cost_reports_durations_gaps_results_compactions
check "session-facts reports each subagent's tokens, duration and dispatch"       sf_cost_reports_subagents
check "session-facts exits 3 on a transcript it does not recognise"               sf_rejects_a_foreign_format
check "session-facts exits 2 on usage errors"                                     sf_rejects_usage_errors

# The analysts can only use the script if the dispatch hands them its absolute
# path (their working directory is the project) and each prompt says to run it.
DIAG_SKILL="$PLUGIN_DIR/skills/diagnosing-superpowers"
diagnosing_wires_session_facts() {
  local norm
  norm="$(tr '\n' ' ' < "$DIAG_SKILL/SKILL.md" | tr -s ' ')"
  printf '%s' "$norm" | grep -qF "the absolute path of this skill's \`scripts/session-facts\`" \
    || { echo '       SKILL.md does not pass the script path'; return 1; }
  grep -qF 'SESSION_FACTS: absolute path' "$DIAG_SKILL/prompts/analyst-common.md" \
    || { echo '       analyst-common does not declare SESSION_FACTS'; return 1; }
  grep -qF 'bash "$SESSION_FACTS" repeats' "$DIAG_SKILL/prompts/repeated-work.md" \
    || { echo '       repeated-work does not run the script'; return 1; }
  grep -qF 'bash "$SESSION_FACTS" cost' "$DIAG_SKILL/prompts/cost-and-time.md" \
    || { echo '       cost-and-time does not run the script'; return 1; }
  [ -x "$SESSION_FACTS" ] || { echo '       session-facts is not executable'; return 1; }
}
check "diagnosing-superpowers wires session-facts into its analysts" diagnosing_wires_session_facts

# --- the spec/plan carrier folds into the first work commit --------------------
# brainstorming and writing-plans leave one unpublished spec:/plan: commit so a
# fresh worktree can see the epic; it must not survive onto the branch. Planned
# work folds it through the first feature's collapse, the bounded path amends it.
CARRIER_RULE='When HEAD is still the unpublished `chore(spec)`/`chore(plan)` carrier commit, use `HEAD~1` instead, so the carrier folds into the first feature'"'"'s commit'
carrier_rule_count() { tr '\n' ' ' < "$1" | tr -s ' ' | grep -oF "$CARRIER_RULE" | wc -l | tr -d ' '; }
carrier_rule_where_bases_are_recorded() {
  local n bad=0
  n="$(carrier_rule_count "$EXEC_PLANS")"; [ "$n" -ge 2 ] || { echo "       executing-plans states it $n time(s), wants start: and FEATURE_BASE"; bad=1; }
  # SDD records start: in its Setup reference and FEATURE_BASE in step 1's.
  n="$(carrier_rule_count "$SDD_REFS/setup.md")"; [ "$n" -ge 1 ] || { echo "       SDD's setup.md states it $n time(s), wants start:"; bad=1; }
  n="$(carrier_rule_count "$SDD_REFS/dispatching-the-implementer.md")"; [ "$n" -ge 1 ] || { echo "       SDD's dispatching-the-implementer.md states it $n time(s), wants FEATURE_BASE"; bad=1; }
  n="$(carrier_rule_count "$BS_SKIP")"; [ "$n" -ge 1 ] || { echo "       brainstorming's plan skip does not state it"; bad=1; }
  [ "$bad" -eq 0 ]
}
bounded_path_amends_the_spec_carrier() {
  tr '\n' ' ' < "$BS_BEADS" | tr -s ' ' |
    grep -qF 'Make your first implementation commit an amend of the carrier: `git commit --amend -m "<real subject>"`'
}
spec_commit_is_no_longer_a_keeper() {
  ! grep -qF 'content rather than bookkeeping and it stays' "$BRAINSTORM" "$BS_BEADS" \
    || { echo '       brainstorming still keeps the spec commit'; return 1; }
  grep -qF '**The `chore(spec)` / `chore(plan)` carrier.**' "$COMMIT_DISCIPLINE" \
    || { echo '       commit-discipline case 1 is not the carrier'; return 1; }
  ! grep -qF 'The `spec:` commit is legitimate' "$COMMIT_DISCIPLINE" \
    || { echo '       commit-discipline still blesses a standalone spec commit'; return 1; }
}
check "every recorded base folds the spec/plan carrier"   carrier_rule_where_bases_are_recorded
check "the opt-out amends its work onto the carrier"     bounded_path_amends_the_spec_carrier
check "no skill keeps the spec/plan commit on the branch" spec_commit_is_no_longer_a_keeper

# The mechanism itself: close-feature from the carrier's parent absorbs it.
CFC="$(mkfeat cfc)"
CFC_BASE="$(git -C "$CFC" rev-parse HEAD)"
printf '{"id":"ccp-plan"}\n' >> "$CFC/.beads/issues.jsonl"
git -C "$CFC" add -A && git -C "$CFC" commit -qm "chore(plan): the project"
add_feature_commits "$CFC"
printf '%s' '[{"id":"ccp-fc","status":"open"}]' > "$ISSUES/ccp-fc.json"
close_feature_absorbs_the_carrier() {
  cf "$CFC" ccp-fc "feature done" "$CFC_BASE" "feat: first feature" > /dev/null || return 1
  [ "$(git -C "$CFC" rev-list --count "$CFC_BASE..HEAD")" = "1" ] || { echo '       not one commit'; return 1; }
  ! git -C "$CFC" log --format=%s | grep -q '^chore(plan): ' || { echo '       the plan commit survived'; return 1; }
  git -C "$CFC" show HEAD:.beads/issues.jsonl | grep -qF '"ccp-plan"' || { echo '       the plan bead state was lost'; return 1; }
}
check "close-feature from the carrier's parent absorbs the plan commit" close_feature_absorbs_the_carrier

# --- the carrier leaves the base branch -----------------------------------------
# brainstorming commits the carrier on the checkout it runs in — usually main —
# because a fresh worktree branches from that HEAD. Once the worktree exists the
# carrier lives on the work branch, so release-carrier moves the base branch back
# off it; otherwise main keeps a chore(spec) commit nobody integrates.
RELEASE="$PLUGIN_DIR/skills/using-git-worktrees/scripts/release-carrier"
# mkcarrier <name> <subject> -> prints the main checkout; ./wt is its worktree on "work"
mkcarrier() {
  local r; r="$(mkfeat "$1")"
  printf '{"id":"ccp-epic"}\n' >> "$r/.beads/issues.jsonl"
  git -C "$r" add -A && git -C "$r" commit -qm "$2"
  git -C "$r" worktree add -q "$r.wt" -b work 2>/dev/null
  printf '%s' "$r"
}
rel() { ( cd "$1" && "${BASH:-bash}" "$RELEASE" ); }
tip_subject() { git -C "$1" log -1 --format=%s; }

RC1="$(mkcarrier rc1 "chore(spec): the project")"
release_moves_base_off_the_carrier() {
  rel "$RC1.wt" > /dev/null 2>&1 || { echo '       non-zero exit'; return 1; }
  [ "$(tip_subject "$RC1")" = base ] || { printf '       base tip is %s\n' "$(tip_subject "$RC1")"; return 1; }
  [ "$(tip_subject "$RC1.wt")" = "chore(spec): the project" ] || { echo '       the work branch lost the carrier'; return 1; }
  ! grep -qF ccp-epic "$RC1/.beads/issues.jsonl" || { echo '       base worktree still has the carrier content'; return 1; }
}
release_is_idempotent() { rel "$RC1.wt" > /dev/null 2>&1 && [ "$(tip_subject "$RC1")" = base ]; }
RC2="$(mkcarrier rc2 "chore(plan): the project")"
release_takes_a_plan_carrier() { rel "$RC2.wt" > /dev/null 2>&1 && [ "$(tip_subject "$RC2")" = base ]; }
RC3="$(mkcarrier rc3 "spec: not a carrier")"
release_leaves_a_bare_spec_subject() { rel "$RC3.wt" > /dev/null 2>&1 && [ "$(tip_subject "$RC3")" = "spec: not a carrier" ]; }
RC4="$(mkcarrier rc4 "feat: real work")"
release_leaves_other_commits() { rel "$RC4.wt" > /dev/null 2>&1 && [ "$(tip_subject "$RC4")" = "feat: real work" ]; }
RC5="$(mkcarrier rc5 "chore(spec): pushed")"
git init -q --bare "$WORK/rc5-remote.git"
git -C "$RC5" remote add origin "$WORK/rc5-remote.git" && git -C "$RC5" push -q origin HEAD:main 2>/dev/null
git -C "$RC5" fetch -q origin 2>/dev/null
release_leaves_a_published_carrier() { rel "$RC5.wt" > /dev/null 2>&1 && [ "$(tip_subject "$RC5")" = "chore(spec): pushed" ]; }
RC6="$(mkcarrier rc6 "chore(spec): moved on")"
printf 'later\n' >> "$RC6/file.txt"; git -C "$RC6" commit -qam "chore(spec): a newer one"
release_leaves_a_base_that_moved_on() { rel "$RC6.wt" > /dev/null 2>&1 && [ "$(tip_subject "$RC6")" = "chore(spec): a newer one" ]; }
RC7="$(mkcarrier rc7 "chore(spec): main checkout")"
release_is_a_no_op_outside_a_worktree() { rel "$RC7" > /dev/null 2>&1 && [ "$(tip_subject "$RC7")" = "chore(spec): main checkout" ]; }
RC8="$(mkcarrier rc8 "chore(spec): dirty base")"
printf 'mine\n' > "$RC8/notes.txt"; printf 'edited\n' >> "$RC8/file.txt"
release_keeps_unrelated_local_changes() {
  rel "$RC8.wt" > /dev/null 2>&1 || { echo '       non-zero exit'; return 1; }
  [ "$(tip_subject "$RC8")" = base ] || { echo '       not released'; return 1; }
  grep -qx edited "$RC8/file.txt" && [ -f "$RC8/notes.txt" ] || { echo '       local changes lost'; return 1; }
}
RC9="$(mkcarrier rc9 "chore(spec): conflicting base")"
printf '{"id":"local-edit"}\n' >> "$RC9/.beads/issues.jsonl"
release_refuses_over_conflicting_changes() {
  local rc=0 err
  err="$(rel "$RC9.wt" 2>&1 >/dev/null)" || rc=$?
  [ "$rc" -eq 2 ] || { printf '       exit %s, wanted 2\n' "$rc"; return 1; }
  [ "$(tip_subject "$RC9")" = "chore(spec): conflicting base" ] || { echo '       base moved anyway'; return 1; }
  grep -qF local-edit "$RC9/.beads/issues.jsonl" || { echo '       local edit lost'; return 1; }
  printf '%s' "$err" | grep -qF 'reset --keep' || { echo '       no hint of what to run'; return 1; }
}
RC10="$(mkcarrier rc10 "chore(spec): detached base")"
git -C "$RC10" checkout -q --detach
release_leaves_a_detached_base() { rel "$RC10.wt" > /dev/null 2>&1 && [ "$(tip_subject "$RC10")" = "chore(spec): detached base" ]; }
release_is_wired_into_worktree_setup() {
  local wt="$PLUGIN_DIR/skills/using-git-worktrees/SKILL.md"
  grep -qF 'scripts/release-carrier' "$wt" || { echo '       using-git-worktrees never runs it'; return 1; }
  grep -qF 'release-carrier' "$COMMIT_DISCIPLINE" || { echo '       commit-discipline does not name it'; return 1; }
}
check "release-carrier moves the base branch off the carrier"   release_moves_base_off_the_carrier
check "release-carrier is idempotent"                           release_is_idempotent
check "release-carrier takes a chore(plan) carrier"             release_takes_a_plan_carrier
check "release-carrier leaves a bare spec: subject alone"       release_leaves_a_bare_spec_subject
check "release-carrier leaves a non-carrier tip alone"          release_leaves_other_commits
check "release-carrier leaves a published carrier alone"        release_leaves_a_published_carrier
check "release-carrier leaves a base that moved on alone"       release_leaves_a_base_that_moved_on
check "release-carrier is a no-op outside a linked worktree"    release_is_a_no_op_outside_a_worktree
check "release-carrier keeps unrelated local changes"           release_keeps_unrelated_local_changes
check "release-carrier exits 2 over conflicting local changes"  release_refuses_over_conflicting_changes
check "release-carrier leaves a detached base alone"            release_leaves_a_detached_base
check "using-git-worktrees runs release-carrier"                release_is_wired_into_worktree_setup

# Carrier subjects follow Conventional Commits: chore(spec) / chore(plan).
carrier_subjects_are_conventional() {
  local bad=0 f
  for f in "$BRAINSTORM" "$BS_BEADS" "$WRITE_PLANS" "$WP_STORING" "$PLUGIN_DIR/skills/using-spec-kit/SKILL.md"; do
    if grep -nE 'commit (--amend )?-m "(spec|plan): ' "$f"; then bad=1; fi
  done
  grep -qF 'git commit -m "chore(spec): <project>"' "$BS_BEADS" || { echo '       brainstorming'; bad=1; }
  grep -qF '"chore(plan): <project>"' "$WP_STORING" || { echo '       writing-plans'; bad=1; }
  grep -qF '"chore(spec): <feature title>"' "$PLUGIN_DIR/skills/using-spec-kit/SKILL.md" || { echo '       using-spec-kit'; bad=1; }
  [ "$bad" -eq 0 ]
}
# A second carrier never stacks on the first (a small change stepping up, or a
# Spec Kit import after one): each carrier commit amends an unpublished carrier.
carrier_commits_amend_a_carrier() {
  local f bad=0
  for f in "$BS_BEADS" "$WP_STORING" "$PLUGIN_DIR/skills/using-spec-kit/SKILL.md"; do
    grep -qF "grep -qE '^(chore\((spec|plan)\)|spec|plan): '" "$f" || { printf '       no carrier test: %s\n' "${f#"$PLUGIN_DIR"/}"; bad=1; }
  done
  [ "$bad" -eq 0 ]
}
# No executor runs a task's child tasks, so the plan never makes them: a task too
# big for one TDD loop becomes sibling tasks under the same feature, ordered by deps.
no_subtasks_in_the_plan() {
  ! grep -rniF 'subtask' "$PLUGIN_DIR/skills" "$PLUGIN_DIR/README.md" || { echo '       subtasks still described'; return 1; }
  ! grep -qF -- '--parent <parent-task-id>' "$WRITE_PLANS" || { echo '       writing-plans parents a task on a task'; return 1; }
  grep -qF 'split it into sibling tasks under the same feature' "$WRITE_PLANS" || { echo '       no split rule'; return 1; }
}
check "the plan makes no subtasks"                        no_subtasks_in_the_plan
check "carrier subjects are chore(spec) / chore(plan)"   carrier_subjects_are_conventional
check "a carrier commit amends an unpublished carrier"    carrier_commits_amend_a_carrier

# A SKILL.md at or over 20000 bytes is cut by context compaction, so every skill
# stays under it.
SKILL_SIZE_LIMIT=20000
skills_are_under_the_compaction_cut() {
  local f name size bad=0
  for f in "$PLUGIN_DIR"/skills/*/SKILL.md; do
    name="$(basename "$(dirname "$f")")"; size="$(wc -c < "$f" | tr -d ' ')"
    [ "$size" -lt "$SKILL_SIZE_LIMIT" ] || { printf '       %s/SKILL.md is %s bytes (limit: under %s)\n' "$name" "$size" "$SKILL_SIZE_LIMIT"; bad=1; }
  done
  return "$bad"
}
# Every relative link in a skill's markdown (outside fenced code) names a file
# that exists, resolved against the linking file's directory.
skill_links_resolve() {
  local f target bad=0
  while IFS= read -r f; do
    while IFS= read -r target; do
      target="${target%%#*}"
      [ -n "$target" ] || continue
      [ -e "$(dirname "$f")/$target" ] || { printf '       %s -> %s\n' "${f#"$PLUGIN_DIR"/}" "$target"; bad=1; }
    done < <(awk '/^[[:space:]]*(```|~~~)/ { fence = !fence; next } !fence' "$f" |
             grep -oE '\]\([^)[:space:]]+\)' | sed -e 's/^](//' -e 's/)$//' |
             grep -vE '^#|://|^mailto:' || true)
  done < <(find "$PLUGIN_DIR/skills" -name '*.md' | sort)
  return "$bad"
}
# writing-plans' storage mechanics live in references/storing-the-plan.md, and the
# step that writes each thing points at it: an agent on that step reads only what
# the step points at.
wp_storage_mechanics_live_in_the_reference() {
  local bad=0
  grep -qF 'printf x' "$WP_STORING" || { echo '       no preserve idiom for the epic notes'; bad=1; }
  grep -qF 'refusing to write empty notes' "$WP_STORING" || { echo '       no unreadable-file guard for the notes'; bad=1; }
  grep -qF "jq -j '.[0].notes'" "$WP_STORING" || { echo '       no notes round-trip'; bad=1; }
  grep -qF 'refusing to write a truncated design' "$WP_STORING" || { echo '       no unreadable-file guard for the task body'; bad=1; }
  grep -qF '**`jq -j`, not `jq -r`.**' "$WP_STORING" || { echo '       lost the jq -j explanation'; bad=1; }
  grep -qF '../../using-superpowers/references/commit-discipline.md' "$WP_STORING" || { echo '       commit-discipline link not re-based for references/'; bad=1; }
  return "$bad"
}
wp_pointers_sit_at_the_step_that_writes() {
  local bad=0
  wp_points_at '^\*\*Global Constraints → the epic' '^\*\*One bead per task' storing-the-plan.md || bad=1
  wp_points_at '^2\. Write the task' '^3\. ' storing-the-plan.md || bad=1
  wp_points_at '^3\. Verify each body' '^4\. ' storing-the-plan.md || bad=1
  wp_points_at '^\*\*Commit:\*\*' '^The "Task Structure"' storing-the-plan.md || bad=1
  return "$bad"
}
# The bead-shape rules the self-review checks rely on stay in SKILL.md.
wp_bead_shape_rules_stay_in_skill() {
  local bad=0 t
  for t in 'One bead per task' '**contiguous**' '--parent <feature-id>' 'br dep add <this-task-id> <earlier-task-id>' \
           'A task never gets child tasks' 'one fact, one field' 'carries no "Done when"'; do
    grep -qF -- "$t" "$WRITE_PLANS" || { printf '       lost from SKILL.md: %s\n' "$t"; bad=1; }
  done
  return "$bad"
}
check "writing-plans' storage mechanics live in references/storing-the-plan.md" wp_storage_mechanics_live_in_the_reference
check "writing-plans points at the storage reference where beads are written"   wp_pointers_sit_at_the_step_that_writes
check "writing-plans keeps the bead-shape rules in SKILL.md"                     wp_bead_shape_rules_stay_in_skill
check "every SKILL.md is under 20000 bytes"               skills_are_under_the_compaction_cut
check "every relative markdown link in a skill resolves"  skill_links_resolve

# --- writing-skills: supporting docs live in references/ (v7.0.1) ---------------
# Upstream v7.0.1 moved the supporting docs into references/ and split the
# discovery, flowchart and bulletproofing guidance out of SKILL.md so it stays
# under the compaction cut. The fork's own edits to persuasion-principles.md and
# testing-skills-with-subagents.md moved with them; upstream's versions of those
# two are not taken. Each pointer sits at the step that needs the file.
WS_DIR="$PLUGIN_DIR/skills/writing-skills"
WS_SKILL="$WS_DIR/SKILL.md"
WS_REFS="$WS_DIR/references"
# ws_section <heading>: writing-skills' SKILL.md under that exact heading line, up
# to the next ##/### heading.
ws_section() { awk -v h="$1" '$0 == h { p = 1; next } p && /^#{2,3} / { exit } p' "$WS_SKILL"; }
# ws_top_section <heading>: the same, but through the section's ### subsections.
ws_top_section() { awk -v h="$1" '$0 == h { p = 1; next } p && /^## / { exit } p' "$WS_SKILL"; }
# ws_points_at <heading> <ref>: that section links references/<ref>. A ## heading
# takes in its ### subsections, so the testing-methodology pointer, which upstream
# put after the micro-test subsection, still counts as sitting in RED-GREEN-REFACTOR.
ws_points_at() {
  case "$1" in '## '*) ws_top_section "$1" ;; *) ws_section "$1" ;; esac | tr '\n' ' ' | tr -s ' ' | grep -qF "(references/$2)" \
    || { printf '       no link to references/%s under %s\n' "$2" "$1"; return 1; }
}
writing_skills_docs_live_in_references() {
  local f bad=0
  for f in anthropic-best-practices.md bulletproofing.md discovery.md flowcharts.md \
           graphviz-conventions.dot persuasion-principles.md testing-skills-with-subagents.md \
           CLAUDE_MD_TESTING.md; do
    [ -f "$WS_REFS/$f" ] || { printf '       references/%s is missing\n' "$f"; bad=1; }
    [ ! -e "$WS_DIR/$f" ] || { printf '       %s is still at the skill root\n' "$f"; bad=1; }
  done
  [ ! -e "$WS_DIR/examples" ] || { echo '       examples/ is still there'; bad=1; }
  [ -f "$WS_DIR/render-graphs.js" ] || { echo '       render-graphs.js left the skill root'; bad=1; }
  [ "$bad" -eq 0 ]
}
writing_skills_reads_each_reference_at_its_step() {
  local bad=0
  ws_points_at '## Writing SKILL.md' discovery.md                                || bad=1
  ws_points_at '## Flowcharts' flowcharts.md                                     || bad=1
  ws_points_at '## Bulletproofing Against Rationalization' bulletproofing.md     || bad=1
  ws_points_at '## RED-GREEN-REFACTOR for Skills' testing-skills-with-subagents.md || bad=1
  ws_section '## Writing SKILL.md' | tr '\n' ' ' | tr -s ' ' | grep -qF 'read [references/discovery.md]' \
    || { echo '       the discovery pointer does not say to read it'; bad=1; }
  ws_section '## Flowcharts' | tr '\n' ' ' | tr -s ' ' | grep -qF '[references/flowcharts.md]' || bad=1
  grep -qF '(references/anthropic-best-practices.md)' "$WS_SKILL" \
    || grep -qF 'see references/anthropic-best-practices.md' "$WS_SKILL" \
    || { echo '       the Overview does not name references/anthropic-best-practices.md'; bad=1; }
  for f in discovery flowcharts bulletproofing; do
    grep -qF "references/$f.md" "$WS_SKILL" || { printf '       nothing in SKILL.md points at references/%s.md\n' "$f"; bad=1; }
  done
  [ "$bad" -eq 0 ]
}
# The two path fixes upstream made inside testing-skills-with-subagents.md, applied
# to the fork's text, which keeps its own audit edits.
writing_skills_testing_doc_fixes_its_paths() {
  local f="$WS_REFS/testing-skills-with-subagents.md" bad=0
  grep -qF 'See CLAUDE_MD_TESTING.md in this directory for a full test campaign' "$f" \
    || { echo '       the CLAUDE_MD_TESTING.md path is not fixed'; bad=1; }
  grep -qF 'See persuasion-principles.md (in this directory) for research' "$f" \
    || { echo '       the persuasion-principles.md path is not fixed'; bad=1; }
  ! grep -qF 'examples/CLAUDE_MD_TESTING.md' "$f" || { echo '       the old examples/ path is still named'; bad=1; }
  grep -qiF 're-baseline' "$f" || { echo '       the fork'"'"'s re-baseline step was lost'; bad=1; }
  ! grep -qF '## Real-World Impact' "$f" || { echo '       the dated history section is back'; bad=1; }
  [ "$bad" -eq 0 ]
}
# The fork's wording survives the move: SKILL.md keeps the personal-skills path and
# the checklist edits, and the discovery reference keeps the frontmatter limits,
# the token-cost guidance and the @-link sentence.
writing_skills_keeps_the_fork_wording() {
  local bad=0 want ref
  while IFS='|' read -r ref want; do
    tr '\n' ' ' < "$ref" | tr -s ' ' | grep -qF -- "$want" \
      || { printf '       %s lost: %s\n' "${ref#"$PLUGIN_DIR"/}" "$want"; bad=1; }
  done <<RULES
$WS_SKILL|**Personal skills live in \`~/.claude/skills/\`.**
$WS_SKILL|## Before Moving to the Next Skill
$WS_SKILL|Batching untested skills hides which one caused a failure
$WS_SKILL|Track each checklist item below as a todo.
$WS_SKILL|- [ ] \`name\` uses only lowercase letters, digits, and hyphens
$WS_SKILL|(\`description\` max 1024 chars;
$WS_REFS/discovery.md|- \`name\`: Max 64 characters; lowercase letters, digits, and hyphens only
$WS_REFS/discovery.md|- \`description\`: Max 1,024 characters;
$WS_REFS/discovery.md|keep every \`SKILL.md\` under 20,000 bytes
$WS_REFS/discovery.md|name: skill-name-with-hyphens
$WS_REFS/discovery.md|### 4. Token Efficiency
$WS_REFS/discovery.md|Check \`wc -w\` before and after an edit.
$WS_REFS/discovery.md|don't cut words only to hit a count.
$WS_REFS/discovery.md|loads the file into context right away, whether or not the task ever needs it.
RULES
  ! grep -qF 'STOP: Before Moving to Next Skill' "$WS_SKILL" || { echo '       the shouted batching section is back'; bad=1; }
  ! grep -qF 'Real-World Impact' "$WS_REFS/discovery.md" || { echo '       discovery.md has the dated history slot'; bad=1; }
  ! grep -qF 'Target word counts' "$WS_REFS/discovery.md" || { echo '       discovery.md has word-count targets'; bad=1; }
  ! grep -qF 'consuming 200k+ context' "$WS_REFS/discovery.md" || { echo '       discovery.md has the old @-link claim'; bad=1; }
  ! grep -qF 'runtime'"'"'s skills directory' "$WS_SKILL" || { echo '       SKILL.md links the pruned harness references'; bad=1; }
  [ "$bad" -eq 0 ]
}
# .upstream.json keys follow the files that moved.
writing_skills_upstream_keys_follow_the_move() {
  local k bad=0
  for k in skills/writing-skills/references/persuasion-principles.md \
           skills/writing-skills/references/testing-skills-with-subagents.md; do
    [ "$(jq -r --arg k "$k" '.divergent[$k] // empty | length > 0' "$UPSTREAM_JSON")" = true ] \
      || { printf '       .upstream.json has no reason for %s\n' "$k"; bad=1; }
  done
  for k in skills/writing-skills/persuasion-principles.md skills/writing-skills/testing-skills-with-subagents.md; do
    [ "$(jq -r --arg k "$k" '.divergent | has($k)' "$UPSTREAM_JSON")" = false ] \
      || { printf '       .upstream.json still keys the old path %s\n' "$k"; bad=1; }
  done
  [ "$bad" -eq 0 ]
}
check "writing-skills' supporting docs live in references/"  writing_skills_docs_live_in_references
check "writing-skills reads each reference at its step"        writing_skills_reads_each_reference_at_its_step
check "testing-skills-with-subagents names its moved paths"    writing_skills_testing_doc_fixes_its_paths
check "writing-skills keeps the fork's wording"                writing_skills_keeps_the_fork_wording
check ".upstream.json keys follow the writing-skills move"     writing_skills_upstream_keys_follow_the_move

# --- brainstorming: the v7.0.1 retune on beads -----------------------------------
# Upstream v7.0.1 retuned brainstorming: look before asking, a first message that
# plays a detailed request back, the skip offer only when they didn't ask for
# brainstorming, approaches laid out in a message of their own, and a design doc
# for every size — a small change's short one included — then writing-plans. The
# fork maps that onto beads: the short doc lives in the epic's `design`, the
# opt-out keeps its minimal epic, and the storage mechanics and the judged plan
# skip's execution path live in references/, each read at its step.
bs_looks_before_it_asks() {
  grep -qxF '## Look Before You Ask' "$BRAINSTORM" || { echo '       no Look Before You Ask'; return 1; }
  awk '/^## Look Before You Ask/{l=NR} /^## Your First Message/{f=NR} END{exit !(l && f && l < f)}' "$BRAINSTORM" \
    || { echo '       Look Before You Ask does not precede the first message'; return 1; }
  tr '\n' ' ' < "$BRAINSTORM" | tr -s ' ' | grep -qF "Never ask what the project or their context already answers, or reopen what they've already decided."
}
bs_lays_out_the_approaches() {
  grep -qF '**Lay out the approaches.**' "$BRAINSTORM" || { echo '       no Lay out the approaches'; return 1; }
  grep -qF '| "I'"'"'ve answered their questions, so I'"'"'ll write the doc" | Lay out the approaches first, in a message of their own (or, when nothing was open from the start, in your first message'"'"'s short design). |' "$BRAINSTORM" \
    || { echo '       no Red Flag row for the approaches'; return 1; }
  ! grep -qF '**Think wide privately.**' "$BRAINSTORM" || { echo '       Think wide privately survived'; return 1; }
}
# Since v7.1.0 the way out is the agent's own design, offered whole, and it belongs to
# "They didn't" alone: someone who asked for the conversation gets the question only.
bs_skip_offer_only_when_they_didnt() {
  local offer="end with the design you'd build if it were your call"
  bs_between '^- \*\*They didn.t:\*\*' '^$' | tr '\n' ' ' | tr -s ' ' | grep -qF "$offer" \
    || { echo '       no skip offer under They didn'"'"'t'; return 1; }
  [ "$(tr '\n' ' ' < "$BRAINSTORM" | tr -s ' ' | grep -oF "$offer" | wc -l | tr -d ' ')" = 1 ] \
    || { echo '       the skip offer appears more than once'; return 1; }
  bs_between '^- \*\*They asked for it\*\*' '^- \*\*They didn' | grep -qF 'end there' \
    || { echo '       They asked for it does not end at the question'; return 1; }
  ! grep -rqF "I just dive in" "$PLUGIN_DIR/skills/brainstorming" || { echo '       the pre-v7.1 skip offer survives'; return 1; }
  bs_between '^- \*\*They didn.t:\*\*' '^$' | tr '\n' ' ' | tr -s ' ' | grep -qF 'write the short design doc into the epic as you stated it and go on to the plan' \
    || { echo '       their yes to that design does not lead to the epic and the plan'; return 1; }
  grep -qF '"If I were designing this myself, I would..."' "$BS_REFS/first-message.md" || { echo '       first-message.md does not say how to write it'; return 1; }
}
# Upstream's ordered list, with the fork's one alternative and Spec Kit exception.
bs_orders_the_steps_before_implementing() {
  local s; s="$(section_of "$BRAINSTORM" '## First: What Do You Actually Know?' '## Look Before You Ask' | tr '\n' ' ' | tr -s ' ')"
  printf '%s' "$s" | grep -qF 'Before you start implementing, you must, in order:' || { echo '       no ordered list'; return 1; }
  printf '%s' "$s" | grep -qF '4. Invoke the superpowers:writing-plans skill — or, for a project, the judged plan skip, if they explicitly approve it' \
    || { echo '       step 4 lacks the judged plan skip'; return 1; }
  printf '%s' "$s" | grep -qF "In a Spec Kit project, steps 2–4 are superpowers:using-spec-kit's" || { echo '       no Spec Kit exception'; return 1; }
  printf '%s' "$s" | grep -qF "Two things aren't implementing" || { echo '       no spike/opt-out exception'; return 1; }
}
bs_small_change_row_routes_to_writing_plans() {
  local row; row="$(grep -E '^\| A small change \|' "$BRAINSTORM")"
  [ -n "$row" ] || { echo '       no small-change row'; return 1; }
  printf '%s' "$row" | grep -qF 'a short one' || { echo '       not a short design doc'; return 1; }
  printf '%s' "$row" | grep -qF "the epic's \`design\`" || { echo '       not in the epic'"'"'s design'; return 1; }
  printf '%s' "$row" | grep -qF 'superpowers:writing-plans' || { echo '       does not route to writing-plans'; return 1; }
  ! printf '%s' "$row" | grep -qiE 'inline|in chat' || { echo '       still built inline / agreed in chat'; return 1; }
  grep -qE '^\| A quick, clear task \|.*no epic' "$BRAINSTORM" || { echo '       quick-task row lost'; return 1; }
  grep -E '^\| A project \|' "$BRAINSTORM" | grep -qF 'judged plan skip' || { echo '       project row lacks the judged plan skip'; return 1; }
}
bs_every_doc_has_approaches() {
  tr '\n' ' ' < "$BRAINSTORM" | tr -s ' ' | grep -qF 'Short or full, the design doc has an **Approaches** part' \
    || { echo '       no Approaches part'; return 1; }
  section_of "$BRAINSTORM" '## A Project' '**Where it goes:**' | grep -qxF -- '- approaches (above)' \
    || { echo '       the cover list lacks approaches'; return 1; }
}
# A small change: the same points, a line or two each, no builder check, feature beads.
bs_small_change_is_planned_like_a_project() {
  local s; s="$(section_of "$BRAINSTORM" '## A Project' '1. **Store the spec**' | tr '\n' ' ' | tr -s ' ')"
  printf '%s' "$s" | grep -qF 'For a small change, the short design covers the same points in a line or two each' || { echo '       no short-design rule'; return 1; }
  printf '%s' "$s" | grep -qF 'without the builder check' || { echo '       builder check not skipped'; return 1; }
  printf '%s' "$s" | grep -qF 'one is fine' || { echo '       no feature-bead rule'; return 1; }
  grep -qE '^3\. \*\*Builder check\*\* \(for a project\)' "$BRAINSTORM" || { echo '       builder check not marked project-only'; return 1; }
}
# The fork's inline small-change path is gone with its Red Flags.
bs_no_inline_small_change_path() {
  local bad=0
  ! grep -qxF '## A Small Change' "$BRAINSTORM" || { echo '       ## A Small Change survives'; bad=1; }
  ! grep -rqF 'no plan, no task beads' "$PLUGIN_DIR/skills/brainstorming" || { echo '       "no plan, no task beads" survives'; bad=1; }
  ! grep -rqF 'Beads: a small change' "$PLUGIN_DIR/skills/brainstorming" || { echo '       "Beads: a small change" survives'; bad=1; }
  ! grep -qF "It's a small change, so skip the epic too" "$BRAINSTORM" || { echo '       the skip-the-epic row survives'; bad=1; }
  grep -qF '"It'"'"'s a small change and the design doc is obvious — I'"'"'ll start while they read it"' "$BRAINSTORM" \
    || { echo '       the start-while-they-read row is gone'; bad=1; }
  [ "$bad" -eq 0 ]
}
# Stepping up: before the plan, the builder check; once task beads exist, re-plan.
bs_step_up_rule() {
  local s; s="$(section_of "$BRAINSTORM" '## Size the Work' '<HARD-GATE>' | tr '\n' ' ' | tr -s ' ')"
  printf '%s' "$s" | grep -qF 'Nothing steps down mid-task.' || { echo '       no step-down rule'; return 1; }
  printf '%s' "$s" | grep -qF '](references/stepping-up.md)' || { echo '       no pointer to stepping-up.md'; return 1; }
  s="$(tr '\n' ' ' < "$BS_REFS/stepping-up.md" | tr -s ' ')"
  printf '%s' "$s" | grep -qF 'the builder check included' || { echo '       step-up skips the builder check'; return 1; }
  printf '%s' "$s" | grep -qF 'Once task beads exist, stepping up also re-plans' || { echo '       no re-plan'; return 1; }
  printf '%s' "$s" | grep -qF -- '--reason="superseded by the stepped-up spec"' || { echo '       obsolete tasks not closed'; return 1; }
}
# A step-up that supersedes every open task of a feature must not strand the feature:
# close-epic refuses on an open child, so the step-up closes it, and writing-plans
# adds tasks only for the new scope when the epic already has task beads.
bs_step_up_closes_emptied_features() {
  local s; s="$(tr '\n' ' ' < "$BS_REFS/stepping-up.md" | tr -s ' ')"
  printf '%s' "$s" | grep -qF 'If that leaves a feature with no open task, close it with `close-feature` (`br close` if it has no commits).' \
    || { echo '       the step-up leaves an emptied feature open'; return 1; }
}
wp_adds_only_the_new_scope_to_an_existing_plan() {
  tr '\n' ' ' < "$WRITE_PLANS" | tr -s ' ' \
    | grep -qF 'On an epic that already has task beads, add tasks only for the new scope.' \
    || { echo '       writing-plans has no wording for adding tasks to an epic that already has some'; return 1; }
}
# Referents the move into references/ left stale: the breaker lives in fix-loop.md, and
# HEAD == base is not only an opt-out's state.
sdd_rulings_paragraph_names_the_breaker_file() {
  local f="$PLUGIN_DIR/skills/subagent-driven-development/SKILL.md"
  tr '\n' ' ' < "$f" | tr -s ' ' | grep -qF 'the breaker ([references/fix-loop.md](references/fix-loop.md)) is what happens at it' \
    || { echo '       "the breaker below" has no referent: name references/fix-loop.md'; return 1; }
  ! grep -qF 'the breaker below' "$f" || { echo '       "the breaker below" survives'; return 1; }
}
finishing_head_is_base_is_not_only_an_opt_out() {
  local s; s="$(tr '\n' ' ' < "$FINISHING" | tr -s ' ')"
  printf '%s' "$s" | grep -qF 'an opt-out is built inline, and planned work run on the base branch with your human partner'"'"'s consent lands here too' \
    || { echo '       HEAD == base is described as an opt-out-only state'; return 1; }
  ! printf '%s' "$s" | grep -qF 'an opt-out is built inline and never creates one' || { echo '       the opt-out-only wording survives'; return 1; }
}
bs_terminal_states_cover_every_path() {
  local t; t="$(grep -F '**Terminal states are size-bound.**' "$BRAINSTORM")"
  printf '%s' "$t" | grep -qF 'A small change: writing-plans too' || { echo '       no small-change terminal state'; return 1; }
  printf '%s' "$t" | grep -qF 'After an opt-out: the minimal epic, built inline, then finishing-a-development-branch.' || { echo '       no opt-out terminal state'; return 1; }
  printf '%s' "$t" | grep -qF 'A quick, clear task: done when it' || { echo '       no quick-task terminal state'; return 1; }
  ! printf '%s' "$t" | grep -qF 'no plan.' || { echo '       still says a small change has no plan'; return 1; }
}
# Rules a compacted session needs stay in SKILL.md.
bs_rules_stay_in_skill() {
  local bad=0 t
  for t in '<HARD-GATE>' '**Terminal states are size-bound.**' '| Size | The design doc | Then |' \
           'The opt-out skips the questions and the approvals, not the tracking' 'Nothing steps down mid-task.' \
           '**The judged plan skip.**' '2. **Field boundaries**' 'builder-check-prompt.md'; do
    tr '\n' ' ' < "$BRAINSTORM" | tr -s ' ' | grep -qF -- "$t" || { printf '       lost from SKILL.md: %s\n' "$t"; bad=1; }
  done
  [ "$bad" -eq 0 ]
}
# The epic is created at "A Project" step 1; its mechanics are in beads.md.
bs_pointers_sit_at_their_steps() {
  local bad=0
  bs_points_at '^## Your First Message' '^How the message ends' first-message.md || bad=1
  bs_points_at '^3\. \*\*Builder check\*\*' '^4\. ' builder-check.md || bad=1
  bs_points_at '^\*\*Spec Kit repos\.\*\*' '^$' spec-kit.md || bad=1
  bs_points_at '^1\. \*\*Store the spec\*\*' '^2\. ' beads.md || bad=1
  bs_points_at '^4\. \*\*Commit the carrier\*\*' '^5\. ' beads.md || bad=1
  bs_points_at '^- \*\*They didn.t:\*\*' '^$' beads.md || bad=1
  bs_skip_points_at_its_reference || bad=1
  [ "$bad" -eq 0 ]
}
# Each moved fork rule, pinned to the file it now lives in.
bs_moved_rules_survive() {
  local bad=0 f t
  while IFS='|' read -r f t; do
    [ -n "$f" ] || continue
    tr '\n' ' ' < "$f" | tr -s ' ' | grep -qF -- "$t" || { printf '       lost from %s: %s\n' "${f#"$PLUGIN_DIR"/}" "$t"; bad=1; }
  done <<RULES
$BS_BEADS|## Beads: Storing the Spec
$BS_BEADS|there is no Markdown fallback
$BS_BEADS|br init --prefix <short-project-slug>
$BS_BEADS|do not add your own \`.beads/*\` ignore lines
$BS_BEADS|| \`notes\` | Global Constraints | writing-plans |
$BS_BEADS|**\`--flag=value\`, never \`--flag value\`.**
$BS_BEADS|**\`jq -j\`, not \`jq -r\`.**
$BS_BEADS|Exactly one epic ever holds \`sp-active\`, so recovery is unambiguous.
$BS_BEADS|br create "<Feature>" --type feature --parent <epic-id> --silent
$BS_BEADS|The amend covers a small change stepping up: its carrier and this one become one commit.
$BS_BEADS|[commit discipline](../../using-superpowers/references/commit-discipline.md)
$BS_BEADS|**Reading it back:**
$BS_BEADS|Global Constraints (project-wide) are written later by writing-plans
$BS_BEADS|**An opt-out still gets an epic.**
$BS_BEADS|br list --type epic --label sp-active
$BS_BEADS|**No children is the point.**
$BS_BEADS|Nothing created here is thrown away.
$BS_BEADS|br update <epic-id> --status in_progress
$BS_REFS/first-message.md|**They've already said what they want** (a spec, a plan, a detailed request): aim for about 200 words for the whole message.
$BS_REFS/first-message.md|Specs are often incomplete, so confirm before you build on one.
$BS_REFS/first-message.md|**They haven't:** if there's a project to read, what you find usually turns a loose request into specific decisions
$BS_REFS/stepping-up.md|Once task beads exist, stepping up also re-plans
$BS_REFS/builder-check.md|Sort what the builder asks into three piles:
$BS_REFS/builder-check.md|**Theirs:** only your human partner can answer it, and the answer changes what gets built.
$BS_REFS/builder-check.md|That's the only round of questions the check produces. Without a subagent tool, read the spec as that builder yourself.
$BS_REFS/spec-kit.md|Quick tasks, small changes and spikes stay superpowers-native in a Spec Kit repo too.
$BS_SKIP|Make it a concrete proposal with your recommendation and wait for the answer; that is stop 3, and it is legitimate.
$BS_SKIP|Going quiet instead of either writing the plan or proposing the skip is the failure this gate exists to prevent.
$BS_SKIP|the epic already names every file to touch and there are only one or two
$BS_SKIP|Do NOT route it through executing-plans or subagent-driven-development
$BS_SKIP|bash ../subagent-driven-development/scripts/close-feature <feature-id> "done" "\$FEATURE_BASE" "<subject>"
$BS_SKIP|Exit 2 means the bead is closed but the collapse did not happen
$BS_SKIP|then invoke superpowers:finishing-a-development-branch, which closes the epic and presents the integration menu
RULES
  ! grep -qF '](../using-superpowers/' "$BS_SKIP" "$BS_BEADS" 2>/dev/null \
    || { echo '       a reference keeps the SKILL.md-relative commit-discipline link'; bad=1; }
  ! grep -qxF '## Beads: Storing the Spec' "$BRAINSTORM" || { echo '       Beads: Storing the Spec is still in SKILL.md'; bad=1; }
  ! grep -qF '**Where the skip goes.**' "$BRAINSTORM" || { echo '       Where the skip goes is still in SKILL.md'; bad=1; }
  [ "$bad" -eq 0 ]
}
# Every reference holding fork text has a recorded reason.
bs_upstream_reasons() {
  local k bad=0
  for k in skills/brainstorming/references/beads.md skills/brainstorming/references/judged-plan-skip.md \
           skills/brainstorming/references/first-message.md skills/brainstorming/references/builder-check.md \
           skills/brainstorming/references/spec-kit.md skills/brainstorming/references/stepping-up.md; do
    [ "$(jq -r --arg k "$k" '.divergent[$k] // empty | length > 0' "$UPSTREAM_JSON")" = true ] \
      || { printf '       .upstream.json has no reason for %s\n' "$k"; bad=1; }
  done
  jq -r '.divergent["skills/brainstorming/SKILL.md"]' "$UPSTREAM_JSON" | grep -qF 'v7.0.1' \
    || { echo '       the brainstorming reason does not name its v7.0.1 base'; bad=1; }
  [ "$bad" -eq 0 ]
}
check "brainstorming looks before it asks"                       bs_looks_before_it_asks
check "brainstorming lays out the approaches in their own message" bs_lays_out_the_approaches
check "the agent's own design is offered only when they didn't ask"         bs_skip_offer_only_when_they_didnt
check "brainstorming orders the steps before implementing"       bs_orders_the_steps_before_implementing
check "a small change is a short design doc, then writing-plans" bs_small_change_row_routes_to_writing_plans
check "every design doc has an Approaches part"                  bs_every_doc_has_approaches
check "a small change is planned like a project, minus the builder check" bs_small_change_is_planned_like_a_project
check "the inline small-change path is gone"                     bs_no_inline_small_change_path
check "stepping up runs the builder check and re-plans"          bs_step_up_rule
check "stepping up closes a feature left with no open task"      bs_step_up_closes_emptied_features
check "writing-plans adds only the new scope to an existing plan"  wp_adds_only_the_new_scope_to_an_existing_plan
check "subagent-driven-development: the rulings paragraph names fix-loop.md" sdd_rulings_paragraph_names_the_breaker_file
check "finishing: HEAD == base is not only an opt-out"            finishing_head_is_base_is_not_only_an_opt_out
check "the terminal states cover every path"                     bs_terminal_states_cover_every_path
check "brainstorming keeps its gates and sizes in SKILL.md"      bs_rules_stay_in_skill
check "brainstorming points at its references at their steps"    bs_pointers_sit_at_their_steps
check "brainstorming's moved rules survive in references/"       bs_moved_rules_survive
check ".upstream.json records brainstorming's references"        bs_upstream_reasons

# --- checkpoint settings --------------------------------------------------------
# The mod's checkpoint reads these two userConfig fields (hooks/checkpoint.ts holds the same
# defaults); a mod test cannot see the options the plugin itself receives, so the manifest is
# checked here.
checkpoint_userconfig_declared() {
  jq -e '.userConfig
    | (.compactThreshold | .type == "number" and .default == 250000 and .min == 0)
    and (.checkpointAt | .type == "string" and .default == "feature" and .options == ["feature", "task"])' \
    "$REPO_ROOT/plugins/superpowers/.claude-plugin/plugin.json" > /dev/null
}

check "plugin.json declares the checkpoint userConfig"              checkpoint_userconfig_declared

# --- reviewers report to files; fix rounds take paths -------------------------
# A reviewer's whole report used to be its final message, which then sat in the
# controller's context for the rest of the run. Every reviewer now writes the
# report to [REVIEW_FILE] and returns a short contract; fix rounds hand the
# implementer the file path instead of pasted findings.
SDD_DIR="$PLUGIN_DIR/skills/subagent-driven-development"
TASK_REVIEWER="$SDD_DIR/task-reviewer-prompt.md"
RE_REVIEW="$SDD_DIR/re-review-prompt.md"
# reviewer_reports_to_a_file <template> <verdict-line-fragment>: the template
# writes the full report to [REVIEW_FILE] and states the four-part contract.
reviewer_reports_to_a_file() {
  local f="$1" verdict="$2"
  grep -qF 'to [REVIEW_FILE]' "$f" \
    || { echo "       $(basename "$f") does not write its report to [REVIEW_FILE]"; return 1; }
  grep -qF '## Your Final Message' "$f" \
    || { echo "       $(basename "$f") has no final-message contract"; return 1; }
  grep -qF "$verdict" "$f" \
    || { echo "       $(basename "$f") lost its verdict line"; return 1; }
  grep -qF '`Critical N / Important N / Minor N`' "$f" \
    || { echo "       $(basename "$f") lost its severity-count line"; return 1; }
  grep -qF '`file:line — what`' "$f" \
    || { echo "       $(basename "$f") lost its per-finding line"; return 1; }
  grep -qF 'the review file path, [REVIEW_FILE]' "$f" \
    || { echo "       $(basename "$f") does not return the file path"; return 1; }
}
task_reviewer_reports_to_a_file() { reviewer_reports_to_a_file "$TASK_REVIEWER" 'Task quality: Approved | Needs fixes'; }
re_reviewer_reports_to_a_file()   { reviewer_reports_to_a_file "$RE_REVIEW" 'Fix round: All findings addressed | Findings remain open'; }
final_reviewer_reports_to_a_file() { reviewer_reports_to_a_file "$CODE_REVIEWER" 'Ready to merge: Yes | No | With fixes'; }
re_review_takes_a_findings_file() {
  grep -qF '[FINDINGS_FILE]' "$RE_REVIEW" || return 1
  ! grep -qF '[FINDINGS]' "$RE_REVIEW"
}
fix_loop_hands_over_paths() {
  local f="$SDD_REFS/fix-loop.md"
  grep -qF '**Hand over paths, not findings.**' "$f" \
    || { echo '       fix-loop lost its paths-not-findings rule'; return 1; }
  grep -qF 'Send it the review file' "$f" \
    || { echo '       fix-loop does not send the implementer the review file'; return 1; }
  grep -qF '`[FINDINGS_FILE]`' "$f" \
    || { echo '       fix-loop does not hand the re-reviewer a findings file'; return 1; }
  ! grep -qF 'Send it the open findings' "$f" \
    || { echo '       fix-loop still pastes findings into the implementer'; return 1; }
}
dispatchers_name_the_review_files() {
  grep -qF '<workspace>/<task-id>-review-<round>.md' "$SDD_REFS/reviewing-the-task.md" \
    && grep -qF '<workspace>/final-review.md' "$SDD_REFS/final-review.md" \
    && grep -qF '<workspace>/final-review.md' "$PLUGIN_DIR/skills/executing-plans/references/final-review.md"
}
implementer_done_message_is_five_lines() {
  grep -qF 'A DONE final message is at most five lines and repeats nothing the' "$IMPL_PROMPT" \
    && grep -qF 'report file holds' "$IMPL_PROMPT"
}
reviewer_upstream_reasons() {
  local f
  for f in subagent-driven-development/task-reviewer-prompt.md \
           subagent-driven-development/re-review-prompt.md \
           subagent-driven-development/implementer-prompt.md \
           requesting-code-review/code-reviewer.md \
           subagent-driven-development/references/reviewing-the-task.md \
           subagent-driven-development/references/fix-loop.md \
           subagent-driven-development/references/final-review.md \
           executing-plans/references/final-review.md; do
    jq -e --arg f "skills/$f" '.divergent[$f] | test("review file|REVIEW_FILE|FINDINGS_FILE|five lines")' \
      "$PLUGIN_DIR/.upstream.json" > /dev/null \
      || { echo "       .upstream.json says nothing about the review files for $f"; return 1; }
  done
}
check "task reviewer writes its report to [REVIEW_FILE] and returns the short contract"  task_reviewer_reports_to_a_file
check "re-reviewer writes its report to [REVIEW_FILE] and returns the short contract"    re_reviewer_reports_to_a_file
check "final reviewer writes its report to [REVIEW_FILE] and returns the short contract" final_reviewer_reports_to_a_file
check "re-review takes [FINDINGS_FILE], not pasted [FINDINGS]"                          re_review_takes_a_findings_file
check "the fix loop hands the implementer the review file path, not findings"           fix_loop_hands_over_paths
check "the dispatching references name the review files in the workspace"               dispatchers_name_the_review_files
check "implementer's DONE message is at most five lines"                                implementer_done_message_is_five_lines
check ".upstream.json records the review-file divergence"                               reviewer_upstream_reasons

# flat <file>: the file on one line, whitespace collapsed, so a phrase survives re-wrapping.
flat() { tr '\n' ' ' < "$1" | tr -s ' '; }
# Minor findings reach the controller only as a count; it must be told to read
# them from the review file, or the deferred-minor roll-up silently stops.
controller_reads_minors_from_the_review_file() {
  flat "$SDD_REFS/fix-loop.md" | grep -qF 'read the Minor section of the review file' \
    || { echo '       fix-loop does not send the controller to the Minor section'; return 1; }
  flat "$SDD_REFS/reviewing-the-task.md" | grep -qF 'to record its Minor findings' \
    || { echo '       reviewing-the-task does not list recording Minors as a reason to open the file'; return 1; }
}
# From round 2 on the previous review is a re-review file: its open items are
# NOT ADDRESSED verdicts plus Critical/Important new breakage, not "findings".
chained_rounds_read_re_review_open_items() {
  local f
  for f in "$RE_REVIEW" "$SDD_REFS/fix-loop.md"; do
    flat "$f" | grep -qF 'NOT ADDRESSED verdicts' \
      || { echo "       $(basename "$f") does not name a re-review file's NOT ADDRESSED verdicts"; return 1; }
    flat "$f" | grep -qF 'Critical/Important new breakage' \
      || { echo "       $(basename "$f") does not name a re-review file's new breakage"; return 1; }
  done
  flat "$RE_REVIEW" | grep -qF 'do not verdict them again' \
    || { echo '       re-review-prompt would re-verdict findings already ADDRESSED'; return 1; }
}
check "the controller reads Minor findings from the review file to record them" controller_reads_minors_from_the_review_file
check "chained fix rounds read a re-review file's open items"                  chained_rounds_read_re_review_open_items

# --- executors obey the checkpoint note ---------------------------------------
# The mod appends `superpowers checkpoint:` to a close result past the compaction threshold and
# compacts at turn end. The executors end the turn on it, only on it, and resume at br ready.
# cp_paragraph <file> <start>: the paragraph of <file> that begins with <start>, on one line.
cp_paragraph() { awk -v s="$2" 'index($0, s) == 1 { p = 1 } p && /^$/ { exit } p' "$1" | tr '\n' ' ' | tr -s ' '; }
executors_name_the_checkpoint_as_the_one_turn_end() {
  local f
  for f in "$SDD_SKILL" "$EXEC_PLANS"; do
    cp_paragraph "$f" '**Continuous execution:**' | grep -qF 'superpowers checkpoint:' \
      || { printf '       continuous-execution text in %s does not name the checkpoint note\n' "${f#"$PLUGIN_DIR/"}"; return 1; }
    cp_paragraph "$f" '**Continuous execution:**' | grep -qiF 'only when' \
      || { printf '       %s does not make the turn end conditional on the note\n' "${f#"$PLUGIN_DIR/"}"; return 1; }
  done
}
close_references_end_the_turn_on_the_note() {
  local f
  for f in "$SDD_REFS/closing-a-feature.md" "$SDD_REFS/completing-a-task.md" \
           "$EP_REFS/closing-a-feature.md" "$EP_REFS/completing-a-task.md"; do
    flat "$f" | grep -qF 'superpowers checkpoint:' \
      || { printf '       %s does not name the checkpoint note\n' "${f#"$PLUGIN_DIR/"}"; return 1; }
    flat "$f" | grep -qF 'exactly `Checkpoint: <epic-id>`' \
      || { printf '       %s does not give the one-line reply\n' "${f#"$PLUGIN_DIR/"}"; return 1; }
    flat "$f" | grep -qF 'no further tool call' \
      || { printf '       %s does not forbid a further tool call\n' "${f#"$PLUGIN_DIR/"}"; return 1; }
  done
}
executors_resume_a_checkpoint_at_br_ready() {
  local f
  for f in "$SDD_REFS/resuming.md" "$EXEC_PLANS"; do
    flat "$f" | grep -qF 'superpowers checkpoint:' \
      || { printf '       %s does not cover a checkpoint resume prompt\n' "${f#"$PLUGIN_DIR/"}"; return 1; }
    flat "$f" | grep -qF 'resume at `br ready' \
      || { printf '       %s does not resume a checkpoint at br ready\n' "${f#"$PLUGIN_DIR/"}"; return 1; }
    flat "$f" | grep -qF 'FEATURE_BASE is the current HEAD' \
      || { printf '       %s does not take the next FEATURE_BASE from HEAD\n' "${f#"$PLUGIN_DIR/"}"; return 1; }
  done
  # The resumed SDD controller reaches resuming.md only if Setup points at it for a checkpoint.
  sdd_section '## Setup' | tr '\n' ' ' | grep -qF 'superpowers checkpoint:' \
    || { echo '       SDD Setup does not route a checkpoint resume to resuming.md'; return 1; }
}
checkpoint_changes_are_documented_upstream() {
  local f
  for f in skills/subagent-driven-development/SKILL.md skills/executing-plans/SKILL.md; do
    jq -e --arg f "$f" '.divergent[$f] | test("checkpoint")' "$PLUGIN_DIR/.upstream.json" > /dev/null \
      || { echo "       .upstream.json does not mention the checkpoint for $f"; return 1; }
  done
}
check "both executors name the checkpoint as the one sanctioned turn end, only on the note" executors_name_the_checkpoint_as_the_one_turn_end
check "close/complete references end the turn with Checkpoint: <epic-id> on the note"      close_references_end_the_turn_on_the_note
check "a checkpoint resume goes to br ready and takes FEATURE_BASE from HEAD"               executors_resume_a_checkpoint_at_br_ready
check ".upstream.json records the checkpoint divergence"                                    checkpoint_changes_are_documented_upstream
# A task close that arms the checkpoint stops the SDD controller before that task's provenance
# comment, so the resume writes it first; the comment is also where a mid-feature FEATURE_BASE
# comes from, in both executors.
checkpoint_resume_records_missing_provenance() {
  flat "$SDD_REFS/resuming.md" | grep -qF 'has no `commits` provenance comment, add it first' \
    || { echo '       resuming.md does not add a missing provenance comment on a checkpoint resume'; return 1; }
  flat "$SDD_REFS/resuming.md" | grep -qF 'its commit is HEAD' \
    || { echo '       resuming.md does not say the missing comment ends at HEAD'; return 1; }
  flat "$SDD_REFS/completing-a-task.md" | grep -qF 'even before the provenance comment' \
    || { echo '       completing-a-task.md does not leave the provenance comment to the resume'; return 1; }
  flat "$EXEC_PLANS" | grep -qF "mid-feature, the feature's own, from its first task's provenance comment" \
    || { echo '       executing-plans Setup does not point a mid-feature FEATURE_BASE at the first task'"'"'s provenance'; return 1; }
}
check "a checkpoint resume records a missing provenance comment; FEATURE_BASE from the first task's" checkpoint_resume_records_missing_provenance

# The README documents the checkpoint: both settings with their defaults, the settings-file
# example under the plugin's id, the autoCompactWindow backstop and its per-model override pitfall,
# and the lean-dispatch change in the fork list.
readme_documents_the_checkpoint() {
  local r="$PLUGIN_DIR/README.md" flat_readme
  flat_readme="$(tr '\n' ' ' < "$r" | tr -s ' ')"
  local needle
  for needle in 'compactThreshold' '250000' 'checkpointAt' '`feature`' '`task`' \
                'pluginConfigs' 'superpowers@toshik1978-claude-code-plugins' '/config' \
                'autoCompactWindow' 'modelSettings' 'overrides'; do
    printf '%s' "$flat_readme" | grep -qF -- "$needle" \
      || { printf '       README does not mention %s\n' "$needle"; return 1; }
  done
  # The example is valid JSON under the confirmed key.
  awk '/^```json$/{b=""; on=1; next} /^```$/{ if (on && b ~ /pluginConfigs/) {print b; exit} on=0 } on{b=b $0 "\n"}' "$r" \
    | jq -e '.pluginConfigs["superpowers@toshik1978-claude-code-plugins"].options | .compactThreshold == 250000 and .checkpointAt == "feature"' > /dev/null \
    || { echo '       README has no valid pluginConfigs example'; return 1; }
  printf '%s' "$flat_readme" | grep -qF 'Lean dispatches' \
    || { echo '       README fork list does not mention lean dispatches'; return 1; }
  # The cases that never checkpoint: a headless session, and a turn the person interrupts.
  printf '%s' "$flat_readme" | grep -qF 'a headless session (`-p` or the SDK) never arms' \
    || { echo '       README does not say a headless session never arms'; return 1; }
  printf '%s' "$flat_readme" | grep -qF 'A turn the person interrupts (Esc) disarms it' \
    || { echo '       README does not say an interrupted turn disarms'; return 1; }
  # The note rides on the boundary call's tool result, not in the close scripts.
  printf '%s' "$flat_readme" | grep -qF "appends its note to the boundary call's tool result" \
    || { echo '       README does not say where the checkpoint note comes from'; return 1; }
  # At `task`, a close that leaves its feature with no open task waits for that feature's close.
  printf '%s' "$flat_readme" | grep -qF 'leaves its feature with no open task does not arm' \
    || { echo '       README does not say a feature'"'"'s last task close waits for close-feature'; return 1; }
  printf '%s' "$flat_readme" | grep -qF 'run_in_background' \
    || { echo '       README does not say a close run in the background never arms'; return 1; }
}
check "the README documents the checkpoint, its settings and the autoCompactWindow backstop" readme_documents_the_checkpoint


# Review files live in the epic's workspace, which Finish deletes: a bead comment that
# cites one (a path, "Minor 6", "#36") points at nothing once the run ends. Every place
# that writes a finding into a bead states the stand-alone rule, identically, so it
# survives a compaction between reading one reference and the next.
STANDALONE_RULE='**A bead comment stands alone.** Finish deletes the workspace and every review file in it; the beads are the record.'
bead_comments_quote_findings() {
  local f
  for f in skills/subagent-driven-development/references/fix-loop.md \
           skills/subagent-driven-development/references/final-review.md \
           skills/executing-plans/references/final-review.md; do
    tr '\n' ' ' < "$PLUGIN_DIR/$f" | tr -s ' ' | grep -qF -- "$STANDALONE_RULE" \
      || { printf '       %s lacks the stand-alone bead comment rule\n' "$f"; return 1; }
    grep -qF -- '--file' "$PLUGIN_DIR/$f" \
      || { printf '       %s does not write long comments with --file\n' "$f"; return 1; }
    ! grep -qF 'minor (deferred): <one-liner>' "$PLUGIN_DIR/$f" \
      || { printf '       %s still records a minor as a bare one-liner\n' "$f"; return 1; }
  done
}
check "bead comments quote findings instead of citing workspace review files" bead_comments_quote_findings

# --- upstream v7.0.2: brainstorming asks less, asks why first ---------------------
# A question only when its answer changes what gets built; why comes first, asked
# openly; named choices come as sketched options with a pick; recon is done, not
# offered; and a request that leaves nothing open gets the short design in the
# first message, whose approval covers the approach and the doc. In the fork that
# doc is stored in the epic like any short design, without a second review.
bs_v702_asks_less() {
  local s f; s="$(tr '\n' ' ' < "$BRAINSTORM" | tr -s ' ')"; f="$(tr '\n' ' ' < "$BS_REFS/first-message.md" | tr -s ' ')"
  local bad=0 t
  for t in 'Ask a question only when the answer would change what gets built and neither the request nor the project answers it.' \
           'Process steps are always your calls: writing things up, where files go, looking further, how to show something.' \
           'Until you know why they want it, ask open questions, with no example answers attached.' \
           'Read from how they talk which of those choices they want to make.' \
           '**Do recon.**' 'or reopen what they'"'"'ve already decided.' \
           'If nothing is open when you write your first message and there'"'"'s one sensible way, steps 1 to 3 happen in that message' \
           'sketch it in text: a few lines of what they'"'"'d see.' \
           'pick a sensible place and say where'; do
    printf '%s' "$s" | grep -qF -- "$t" || { printf '       SKILL.md lacks: %s\n' "$t"; bad=1; }
  done
  ! printf '%s' "$s" | grep -qF '**Offer recon.**' || { echo '       Offer recon survives'; bad=1; }
  ! printf '%s' "$s" | grep -qF 'Each message ends with one question' || { echo '       the one-question-per-message rule survives'; bad=1; }
  for t in 'say what you take it to be for in a line that starts "I think"' \
           'If you can'"'"'t tell from either, ask: one question in their own terms' \
           'end with the short design itself' \
           'write the short design doc into the epic as approved'; do
    printf '%s' "$f" | grep -qF -- "$t" || { printf '       first-message.md lacks: %s\n' "$t"; bad=1; }
  done
  [ "$bad" -eq 0 ]
}
check "brainstorming: v7.0.2 asks less and asks why first"   bs_v702_asks_less

# --- upstream v7.1.0 ----------------------------------------------------------------
# A change shown whole is its own design: no doc, no plan, and so no epic.
bs_v710_change_shown_whole() {
  local s row; s="$(tr '\n' ' ' < "$BRAINSTORM" | tr -s ' ')"
  row="$(grep -E '^\| A change you showed whole \|' "$BRAINSTORM")"
  printf '%s' "$row" | grep -qF 'no epic' || { echo '       no size row, or it makes an epic'; return 1; }
  printf '%s' "$s" | grep -qF 'showing it is the design' || { echo '       no show-it-whole rule'; return 1; }
  printf '%s' "$s" | grep -qF 'A change you showed whole: they approve the change itself, as shown.' || { echo '       the HARD-GATE skips it'; return 1; }
  printf '%s' "$s" | grep -qF 'A new standalone thing that fits in one file' || { echo '       no one-file rule'; return 1; }
}
check "brainstorming: a change shown whole needs a yes, no epic"  bs_v710_change_shown_whole

# Both executors branch before the first edit; run the block they are given.
BRANCH_GUARD="$SDD_REFS/branch-guard.md"
executors_point_at_the_branch_guard() {
  grep -qF '](references/branch-guard.md)' "$PLUGIN_DIR/skills/subagent-driven-development/SKILL.md" &&
    grep -qF '](../subagent-driven-development/references/branch-guard.md)' "$PLUGIN_DIR/skills/executing-plans/SKILL.md"
}
guard_block() { awk '/^```bash$/{p=1;next} /^```$/{p=0} p' "$BRANCH_GUARD" | sed 's/<short-project-slug>/work/'; }
guard_repo() { # <name> <tip subject>
  local r="$WORK/$1"
  git init -q -b main "$r" && git -C "$r" config user.email t@example.com && git -C "$r" config user.name t &&
    git -C "$r" commit -q --allow-empty -m base && git -C "$r" commit -q --allow-empty -m "$2" && printf '%s\n' "$r"
}
branch_guard_takes_main_off_the_carrier() {
  local r; r="$(guard_repo guard1 'chore(plan): x')" || return 1
  ( cd "$r" && bash -c "$(guard_block)" ) > /dev/null 2>&1 || return 1
  [ "$(git -C "$r" branch --show-current)" = work ] || { echo '       not on the work branch'; return 1; }
  [ "$(git -C "$r" log -1 --format=%s work)" = 'chore(plan): x' ] || { echo '       the work branch lost the carrier'; return 1; }
  [ "$(git -C "$r" log -1 --format=%s main)" = base ] || { echo '       main keeps the carrier'; return 1; }
}
branch_guard_leaves_an_ordinary_tip() {
  local r; r="$(guard_repo guard2 'feat: y')" || return 1
  ( cd "$r" && bash -c "$(guard_block)" ) > /dev/null 2>&1 || true
  [ "$(git -C "$r" log -1 --format=%s main)" = 'feat: y' ]
}
check "both executors follow the branch guard"                    executors_point_at_the_branch_guard
check "the branch guard moves main back off the carrier"          branch_guard_takes_main_off_the_carrier
check "the branch guard leaves an ordinary commit on main"        branch_guard_leaves_an_ordinary_tip

finishing_keeps_never_committed_files() {
  local ref="$PLUGIN_DIR/skills/finishing-a-development-branch/references/uncommitted-files.md"
  grep -qxF '## Never-committed files are not yours to delete' "$FINISHING" || { echo '       no rule'; return 1; }
  grep -qF '](references/uncommitted-files.md)' "$FINISHING" || { echo '       no pointer at Step 6'; return 1; }
  grep -qF 'd. Leave the worktree as it is' "$ref" || { echo '       no keep option'; return 1; }
  tr '\n' ' ' < "$FINISHING" | grep -qF "A \`.beads/\` entry doesn't count" || { echo '       bead state blocks cleanup'; return 1; }
}
check "finishing never deletes never-committed files"             finishing_keeps_never_committed_files

worktree_checks_its_base_before_releasing_the_carrier() {
  local w="$PLUGIN_DIR/skills/using-git-worktrees/SKILL.md" a b
  a="$(grep -nF 'git merge --ff-only "<START_HEAD>"' "$w" | head -n 1 | cut -d: -f1)"
  b="$(grep -nF 'scripts/release-carrier' "$w" | head -n 1 | cut -d: -f1)"
  [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]
}
check "a native worktree is brought to the carrier before its release" worktree_checks_its_base_before_releasing_the_carrier

implementers_read_the_global_constraints() {
  grep -qF '[CONSTRAINTS_SOURCE]' "$PLUGIN_DIR/skills/subagent-driven-development/implementer-prompt.md" &&
    grep -qF "\`[CONSTRAINTS_SOURCE]\`" "$SDD_REFS/dispatching-the-implementer.md"
}
check "implementers read the epic's Global Constraints"           implementers_read_the_global_constraints

# The carrier is committed by path, so a file staged beforehand stays out of it.
carriers_are_committed_by_path() {
  local f bad=0
  for f in "$BS_BEADS" "$PLUGIN_DIR/skills/writing-plans/references/storing-the-plan.md" "$PLUGIN_DIR/skills/using-spec-kit/SKILL.md"; do
    ! grep -E 'git commit .*-m "chore\((spec|plan)\)' "$f" | grep -vqE -- '" -- ' \
      || { printf '       sweeps the index: %s\n' "${f#"$PLUGIN_DIR"/}"; bad=1; }
  done
  [ "$bad" -eq 0 ]
}
check "carriers are committed by path"                            carriers_are_committed_by_path

start_server_rejects_a_flag_without_a_value() {
  local out; ! out="$(bash "$PLUGIN_DIR/skills/brainstorming/scripts/start-server.sh" --project-dir --open 2>&1)" || return 1
  printf '%s' "$out" | grep -qF 'Missing value for --project-dir'
}
check "start-server.sh rejects a flag without its value"          start_server_rejects_a_flag_without_a_value

# The helpers act on the cwd's repository, so no prose may say to run them from the
# skill's directory; each preamble says to run them from the working tree.
sdd_helpers_run_from_the_working_tree() {
  local bad=0 hits
  hits="$(grep -rlF "commands here run from the skill's directory" "$PLUGIN_DIR/skills" || true)"
  [ -z "$hits" ] || { printf '       still says run from the skill dir: %s\n' $hits; bad=1; }
  hits="$(grep -rlE '(review-package|close-task)[^`]*`, from this skill'"'"'s' "$PLUGIN_DIR/skills" || true)"
  [ -z "$hits" ] || { printf '       still says from this skill'"'"'s directory: %s\n' $hits; bad=1; }
  local f
  for f in subagent-driven-development/references/fix-loop.md subagent-driven-development/references/closing-a-feature.md \
           subagent-driven-development/references/setup.md subagent-driven-development/references/reviewing-the-task.md \
           subagent-driven-development/references/final-review.md executing-plans/references/closing-a-feature.md \
           executing-plans/references/final-review.md; do
    tr '\n' ' ' < "$PLUGIN_DIR/skills/$f" | tr -s ' ' | grep -qF "from the working tree you're executing in" \
      || { printf '       %s does not say where to run from\n' "$f"; bad=1; }
  done
  [ "$bad" -eq 0 ]
}
check "SDD helpers are run from the working tree, not the skill directory" sdd_helpers_run_from_the_working_tree


finish
