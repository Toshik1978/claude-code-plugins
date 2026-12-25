#!/usr/bin/env bash
#
# Behaviour suite for superpowers' Spec Kit bridge (skills/using-spec-kit and the
# close-task tick). Hermetic: throwaway git repos under a temp dir and a fake `br`
# on PATH — CI has neither beads nor Spec Kit installed. Runs identically on
# Linux and macOS.

set -u

TEST_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$TEST_DIR/../../.." && pwd)"
. "$REPO_ROOT/tests/helpers.sh"

PLUGIN_DIR="$REPO_ROOT/plugins/superpowers"
SK="$PLUGIN_DIR/skills/using-spec-kit/scripts"

WORK="$(mktemp -d)"
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT

# A throwaway repo with a committer identity (a bare CI runner has none).
mkrepo() {
  local r="$WORK/$1"
  mkdir -p "$r"; r="$(cd "$r" && pwd -P)"
  git -C "$r" init -q
  git -C "$r" config user.email t@example.com
  git -C "$r" config user.name Test
  printf '%s' "$r"
}

# --- scripts ------------------------------------------------------------------
scripts_parse() {
  local f
  for f in "$SK"/*; do bash -n "$f" || { printf '       syntax: %s\n' "$f"; return 1; }; done
}
scripts_are_executable() {
  local f
  for f in "$SK"/*; do [ -x "$f" ] || { printf '       not executable: %s\n' "$f"; return 1; }; done
}
check "Spec Kit scripts parse (bash -n)"   scripts_parse
check "Spec Kit scripts are executable"    scripts_are_executable

# --- speckit-detect -----------------------------------------------------------
# Spec Kit mode needs both markers: .specify/ alone is a repo initialised for
# some other agent, where the /speckit-* skills superpowers drives do not exist.
DET_ON="$(mkrepo det-on)";     mkdir -p "$DET_ON/.specify" "$DET_ON/.claude/skills/speckit-specify"
mkdir -p "$DET_ON/sub/dir"
DET_OFF="$(mkrepo det-off)"
DET_HALF="$(mkrepo det-half)"; mkdir -p "$DET_HALF/.specify"

detect() { ( cd "$1" && "${BASH:-bash}" "$SK/speckit-detect" ); }
detect_is_silent() { [ -z "$(detect "$DET_ON" 2>&1)" ] && [ -z "$(detect "$DET_OFF" 2>&1)" ]; }

check     "speckit-detect: on with .specify/ and the speckit-specify skill" detect "$DET_ON"
check     "speckit-detect: resolves the repo root from a subdirectory"      detect "$DET_ON/sub/dir"
check_not "speckit-detect: off in a plain repo"                            detect "$DET_OFF"
check_not "speckit-detect: off with .specify/ but no speckit skills"       detect "$DET_HALF"
check     "speckit-detect: prints nothing either way"                      detect_is_silent

# --- speckit-tick -------------------------------------------------------------
TICK="$WORK/tick-tasks.md"
reset_tick() {
  printf '%s\n' '## Phase 1: Setup' '' \
    '- [ ] T001 Create structure' \
    '- [x] T002 Init project' \
    '- [ ] T003 [P] Lint' \
    '- [ ] T0031 Not T003' > "$TICK"
}
tick() { "${BASH:-bash}" "$SK/speckit-tick" "$@"; }

ticks_exactly_the_named_ids() {
  reset_tick
  tick "$TICK" T001 T003 || return 1
  grep -qxF -- '- [x] T001 Create structure' "$TICK" || { echo '       T001 not ticked'; return 1; }
  grep -qxF -- '- [x] T003 [P] Lint'         "$TICK" || { echo '       T003 not ticked'; return 1; }
  grep -qxF -- '- [ ] T0031 Not T003'        "$TICK" || { echo '       T0031 ticked by prefix';
  return 1; }
}
retick_is_a_no_op() {
  reset_tick
  local before; before="$(cat "$TICK")"
  tick "$TICK" T002 || return 1
  [ "$(cat "$TICK")" = "$before" ]
}
unknown_id_changes_nothing() {
  reset_tick
  local before; before="$(cat "$TICK")"
  if tick "$TICK" T001 T404 2>/dev/null; then echo '       accepted T404'; return 1; fi
  [ "$(cat "$TICK")" = "$before" ] || { echo '       file changed'; return 1; }
}
unknown_id_is_named() {
  reset_tick
  tick "$TICK" T404 2>&1 >/dev/null | grep -qF 'T404'
}

check     "speckit-tick: ticks exactly the named IDs"            ticks_exactly_the_named_ids
check     "speckit-tick: re-ticking a ticked line is a no-op"    retick_is_a_no_op
check     "speckit-tick: an unknown ID fails and changes nothing" unknown_id_changes_nothing
check     "speckit-tick: an unknown ID is named on stderr"       unknown_id_is_named
check_not "speckit-tick: rejects a missing ID argument"          tick "$TICK"
check_not "speckit-tick: rejects a non-T argument"               tick "$TICK" 001
check_not "speckit-tick: rejects an unreadable file"             tick "$WORK/nope.md" T001

# Indented detail lines under a task are part of it, but only the T-line ticks.
ticks_past_detail_lines() {
  printf '%s\n' '## Phase 1: Setup' '' \
    '- [ ] T001 Create structure' \
    '  - [ ] lay out src/ and tests/' \
    '  - see plan.md' \
    '- [ ] T002 Init project' > "$TICK"
  tick "$TICK" T001 T002 || return 1
  [ "$(cat "$TICK")" = "$(printf '%s\n' '## Phase 1: Setup' '' \
    '- [x] T001 Create structure' \
    '  - [ ] lay out src/ and tests/' \
    '  - see plan.md' \
    '- [x] T002 Init project')" ]
}
check     "speckit-tick: ticks a task with detail lines, not the details" ticks_past_detail_lines

# Spec Kit inserts tasks as T010a, T010b: they tick by their full ID, and T010
# does not tick them.
ticks_letter_suffixed_ids() {
  printf '%s\n' '## Phase 1: Setup' '' \
    '- [ ] T010 Base' \
    '- [ ] T010a Inserted' \
    '- [ ] T010b Inserted too' > "$TICK"
  tick "$TICK" T010a || { echo '       T010a refused'; return 1; }
  [ "$(cat "$TICK")" = "$(printf '%s\n' '## Phase 1: Setup' '' \
    '- [ ] T010 Base' \
    '- [x] T010a Inserted' \
    '- [ ] T010b Inserted too')" ] || { echo '       wrong lines ticked'; return 1; }
  tick "$TICK" T010 || return 1
  grep -qxF -- '- [ ] T010b Inserted too' "$TICK" || { echo '       T010 ticked T010b'; return 1; }
}
check     "speckit-tick: ticks letter-suffixed IDs (T010a)"      ticks_letter_suffixed_ids
check_not "speckit-tick: rejects an ID with regex characters"    tick "$TICK" 'T0.0'

# --- speckit-parse ------------------------------------------------------------
# A tasks.md shaped like Spec Kit's tasks-template: a Format section with a
# decoy task line, a Setup phase, a user-story phase with a "Tests for" block
# ahead of its "Implementation for" block (the template's order), an explicit
# dependency, a test task among the implementation tasks, a test task after the
# last implementation task, and a trailing non-phase section with another decoy.
write_tasks_fixture() {
  cat > "$1" <<'EOF'
# Tasks: Photo albums

**Input**: Design documents from `/specs/001-photo-albums/`

## Format: `[ID] [P?] [Story] Description`

- [ ] T999 not a real task (format section, outside any phase)

## Phase 1: Setup (Shared Infrastructure)

**Purpose**: Project initialization and basic structure

- [ ] T001 Create project structure per implementation plan
- [x] T002 Initialize Go project with chi dependencies
- [ ] T003 [P] Configure linting and formatting tools

---

## Phase 3: User Story 1 - Create album (Priority: P1) 🎯 MVP

**Goal**: A user can create an album

**Independent Test**: POST /albums returns 201 and the album is listed

### Tests for User Story 1 (OPTIONAL - only if tests requested) ⚠️

> **NOTE: Write these tests FIRST, ensure they FAIL before implementation**

- [ ] T010 [P] [US1] Contract test for POST /albums in tests/contract/albums_test.go
- [ ] T011 [P] [US1] Integration test for album creation in tests/integration/albums_test.go

### Implementation for User Story 1

- [ ] T012 [P] [US1] Create Album model in internal/models/album.go
- [ ] T014 [US1] Implement AlbumService in internal/services/album.go (depends on T012, T013)
- [ ] T014a [P] [US1] Unit test for album name validation in internal/services/album_test.go
- [ ] T015 [US1] Implement POST /albums handler in internal/http/albums.go
- [ ] T015a [US1] E2E test for album creation in tests/e2e/albums_test.go

**Checkpoint**: User Story 1 works on its own

---

## Dependencies & Execution Order

- [ ] T500 not a task either
EOF
}

PARSE_MD="$WORK/parse-tasks.md"
write_tasks_fixture "$PARSE_MD"
parse() { "${BASH:-bash}" "$SK/speckit-parse" "$@"; }
pq() { parse "$PARSE_MD" | jq -e "$1" > /dev/null; }

check     "speckit-parse: emits valid JSON"                               pq '.phases | type == "array"'
check     "speckit-parse: only Phase sections count (no T999/T500)"       pq '[.phases[].tasks[].ids[]] | (index("T999") == null and index("T500") == null)'
check     "speckit-parse: phases in file order with their numbers"        pq '[.phases[].n] == [1, 3]'
check     "speckit-parse: phase title"                                    pq '.phases[1].title == "User Story 1 - Create album (Priority: P1) 🎯 MVP"'
check     "speckit-parse: Purpose is the goal"                            pq '.phases[0].goal == "Project initialization and basic structure"'
check     "speckit-parse: Independent Test wins over Checkpoint"          pq '.phases[1].acceptance == "POST /albums returns 201 and the album is listed"'
check     "speckit-parse: no acceptance line gives empty acceptance"      pq '.phases[0].acceptance == ""'
check     "speckit-parse: [P] sets parallel and is stripped from text"    pq '.phases[0].tasks[2] | .parallel and .text == "Configure linting and formatting tools"'
check     "speckit-parse: a ticked line is checked"                       pq '.phases[0].tasks[1] | .ids == ["T002"] and .checked'
check     "speckit-parse: explicit depends-on becomes deps"               pq '.phases[1].tasks[1] | .ids == ["T014"] and .deps == ["T012","T013"]'
check     "speckit-parse: test tasks fold into the phase's last task"     pq '[.phases[1].tasks[].ids] == [["T012"],["T014"],["T010","T011","T014a","T015a","T015"]]'
check     "speckit-parse: the folded task keeps the last task's text"     pq '.phases[1].tasks[2] | .text == "[US1] Implement POST /albums handler in internal/http/albums.go" and (.parallel | not)'
check     "speckit-parse: a folded task's lines are tests then its own"   pq '.phases[1].tasks[2].lines | map(.[6:11]) == ["T010 ","T011 ","T014a","T015a","T015 "]'
check     "speckit-parse: the first implementation task folds nothing"    pq '.phases[1].tasks[0] | .ids == ["T012"] and (.lines | length) == 1'
check     "speckit-parse: checked map covers every phase task"            pq '.checked == {"T001":false,"T002":true,"T003":false,"T010":false,"T011":false,"T012":false,"T014":false,"T014a":false,"T015":false,"T015a":false}'
check_not "speckit-parse: rejects a missing argument"                     parse
check_not "speckit-parse: rejects an unreadable file"                     parse "$WORK/nope.md"

# Indented lines under a task are its details: they ride in .lines (relative to
# the task line's indent) and, dedented, in .detail. A blank line between them is
# fine; an unindented line ends them, and a nested T-line is a task of its own.
DETAIL_MD="$WORK/detail-tasks.md"
cat > "$DETAIL_MD" <<'EOF'
## Phase 1: Core

- [ ] T001 Short title in `a.py`
    - detail one
      - nested detail

    - detail two
Not a detail: an unindented paragraph.
- [ ] T002 [P] Unit test for parsing in `tests/a_test.py`
  - covers empty input
- [ ] T003 Implement parsing in `a.py`
  - [ ] T004 Nested task line
    - its own detail

**Checkpoint**: parsing works
  - not a detail either
EOF
dq() { parse "$DETAIL_MD" | jq -e "$1" > /dev/null; }

check "speckit-parse: detail lines ride in .lines"              dq '.phases[0].tasks[0].lines == ["- [ ] T001 Short title in `a.py`","    - detail one","      - nested detail","    - detail two"]'
check "speckit-parse: .detail is the details, dedented"         dq '.phases[0].tasks[0].detail == ["- detail one","  - nested detail","- detail two"]'
check "speckit-parse: details stay out of .text"                dq '.phases[0].tasks[0].text == "Short title in `a.py`"'
check "speckit-parse: a folded test task keeps its details"     dq '.phases[0].tasks[2] | .ids == ["T002","T004"] and .lines == ["- [ ] T002 [P] Unit test for parsing in `tests/a_test.py`","  - covers empty input","- [ ] T004 Nested task line","  - its own detail"] and .detail == ["- its own detail"]'
check "speckit-parse: a nested T-line is a task of its own"     dq '.phases[0].tasks[1] | .ids == ["T003"] and .detail == []'
check "speckit-parse: a task without details has empty .detail" pq '[.phases[].tasks[].detail] | all(. == [])'
check "speckit-parse: details do not cross a non-task line"     dq '[.phases[0].tasks[].lines[]] | map(select(test("Not a detail|not a detail"))) == []'

# Folding edge cases: a tests-only phase keeps each test as its own task; a
# folded task is ticked only when every folded line is; a same-phase task that
# depended on a folded test loses that edge (the test now lands after it),
# while a later phase's dependency on it still names the ID (import maps it to
# the folded bead); a [P] last task stays parallel.
FOLD_MD="$WORK/fold-tasks.md"
cat > "$FOLD_MD" <<'EOF'
## Phase 1: Contracts only

### Tests for User Story 1

- [ ] T001 [P] Contract test for GET /a
- [x] T002 [P] Contract test for GET /b

## Phase 2: User Story 2

### Tests for User Story 2

- [x] T003 [P] [US2] Contract test for GET /c (depends on T001)
- [x] T004 [P] [US2] Integration test for the c journey

### Implementation for User Story 2

- [x] T005 [US2] Create C model (depends on T003)
- [ ] T006 [P] [US2] Implement GET /c handler (depends on T004, T005)

## Phase 3: User Story 3

- [x] T007 [US3] Create D model
- [x] T008 [US3] Unit test for D validation
- [x] T009 [US3] Implement GET /d (depends on T003)
EOF
fq() { parse "$FOLD_MD" | jq -e "$1" > /dev/null; }
check "speckit-parse: a tests-only phase keeps each test its own task" fq '[.phases[0].tasks[].ids] == [["T001"],["T002"]] and (.phases[0].tasks[1].checked)'
check "speckit-parse: a folded task is ticked only if every line is"   fq '.phases[1].tasks[1] | .ids == ["T003","T004","T006"] and (.checked | not)'
check "speckit-parse: all lines ticked makes the folded task ticked"   fq '.phases[2].tasks[1] | .ids == ["T008","T009"] and .checked'
check "speckit-parse: a folded task merges deps, drops its own IDs"    fq '.phases[1].tasks[1].deps == ["T001","T005"]'
check "speckit-parse: a same-phase dep on a folded test is dropped"    fq '.phases[1].tasks[0] | .ids == ["T005"] and .deps == []'
check "speckit-parse: a later phase's dep on a folded test is kept"    fq '.phases[2].tasks[1].deps == ["T003"]'
check "speckit-parse: a folded task takes the last task's [P]"         fq '.phases[1].tasks[1].parallel'
check "speckit-parse: the checked map keeps folded IDs apart"          fq '.checked | .T003 and .T004 and (.T006 | not)'

# Real Spec Kit output inserts tasks as T010a; older templates number phases 3.1.
SUFFIX_MD="$WORK/suffix-tasks.md"
printf '%s\n' '## Phase 3.1: Setup' '' \
  '- [ ] T010 Base' \
  '- [ ] T010a Inserted (depends on T010)' \
  '- [x] T010b Inserted too' \
  '' '## Phase 3.10: Polish' '' \
  '- [ ] T011 Polish (depends on T010a, T010b)' > "$SUFFIX_MD"
sq() { parse "$SUFFIX_MD" | jq -e "$1" > /dev/null; }
check "speckit-parse: letter-suffixed task IDs are tasks"       sq '[.phases[].tasks[].ids[]] == ["T010","T010a","T010b","T011"]'
check "speckit-parse: depends on a letter-suffixed ID"          sq '.phases[0].tasks[1].deps == ["T010"] and .phases[1].tasks[0].deps == ["T010a","T010b"]'
check "speckit-parse: a letter-suffixed ID is in the checked map" sq '.checked.T010b == true and .checked.T010a == false'
check "speckit-parse: dotted phase numbers stay distinct"       sq '[.phases[].n | tostring] == ["3.1","3.10"]'

# --- speckit-import -----------------------------------------------------------
# A fake br with its own store, so these checks see only the beads they create.
BIN="$WORK/bin"
ISSUES="$WORK/issues"
make_fake_br "$BIN" "$ISSUES"
PATH="$BIN:$PATH"; export PATH

FD="specs/001-photo-albums"
IR="$(mkrepo import)"
mkdir -p "$IR/$FD"
write_tasks_fixture "$IR/$FD/tasks.md"
printf '%s\n' '# Feature Specification: Photo albums' '' \
  '**Input**: User description: "Let users group photos into albums"' > "$IR/$FD/spec.md"
: > "$IR/$FD/plan.md"; : > "$IR/$FD/data-model.md"
# An epic that was active before the import; it must lose the label.
printf '%s' '[{"id":"old-epic","issue_type":"epic","status":"open","labels":["sp-active"]}]' > "$ISSUES/old-epic.json"
# A closed epic that kept the label must lose it too.
printf '%s' '[{"id":"closed-epic","issue_type":"epic","status":"closed","labels":["sp-active"]}]' > "$ISSUES/closed-epic.json"

imp() { ( cd "$IR" && "${BASH:-bash}" "$SK/speckit-import" "$@" ); }
bead() { jq -r --arg r "speckit:$FD$1" 'select(.[0].external_ref == $r) | .[0].id' "$ISSUES"/*.json; }
field() { jq -r ".[0].$2" "$ISSUES/$1.json"; }
count() { ls "$ISSUES"/*.json | wc -l | tr -d ' '; }

EPIC=""
first_import_prints_the_epic() {
  EPIC="$(imp "$FD" 2>/dev/null)" || return 1
  [ -n "$EPIC" ] && [ "$EPIC" = "$(bead '')" ]
}
epic_is_the_only_active_one() {
  field "$EPIC" 'labels | index("sp-active") != null' | grep -qx true || { echo '       epic not sp-active'; return 1; }
  field old-epic 'labels | index("sp-active") == null' | grep -qx true || { echo '       old epic kept the label'; return 1; }
}
epic_fields_index_the_files() {
  field "$EPIC" design | grep -qF "\`$FD/data-model.md\`" || { echo '       data-model not indexed'; return 1; }
  ! field "$EPIC" design | grep -qF 'research.md' || { echo '       indexed a missing file'; return 1; }
  field "$EPIC" title | grep -qx 'Photo albums' || { echo '       title'; return 1; }
  field "$EPIC" notes | grep -qF '## Global Constraints' || { echo '       notes'; return 1; }
  field "$EPIC" notes | grep -qF "\`$FD/tasks.md\` is the contract" || { echo '       contract line'; return 1; }
}
phases_become_features_under_the_epic() {
  [ "$(field "$(bead /tasks.md#phase-1)" parent)" = "$EPIC" ] || return 1
  [ "$(field "$(bead /tasks.md#phase-3)" parent)" = "$EPIC" ] || return 1
  [ "$(field "$(bead /tasks.md#phase-3)" acceptance_criteria)" != "" ]
}
tasks_carry_their_refs() {
  [ "$(field "$(bead /tasks.md#T001)" parent)" = "$(bead /tasks.md#phase-1)" ] || { echo '       T001'; return 1; }
  [ -n "$(bead /tasks.md#T010,T011,T014a,T015a,T015)" ] || { echo '       folded group'; return 1; }
  [ -n "$(bead /tasks.md#T012)" ] || { echo '       T012 alone'; return 1; }
  [ -z "$(bead /tasks.md#T002)" ] || { echo '       imported a ticked line'; return 1; }
  field "$(bead /tasks.md#T010,T011,T014a,T015a,T015)" design | grep -qF 'T011 [P] [US1] Integration test' \
    || { echo '       folded design lost a line'; return 1; }
}
deps_follow_order_and_depends_on() {
  local t1 t3 t12 t14 grp
  t1="$(bead /tasks.md#T001)"; t3="$(bead /tasks.md#T003)"; t12="$(bead /tasks.md#T012)"
  t14="$(bead /tasks.md#T014)"; grp="$(bead /tasks.md#T010,T011,T014a,T015a,T015)"
  [ "$(field "$t1" 'deps | length')" = 0 ]  || { echo '       T001 has deps'; return 1; }
  [ "$(field "$t3" 'deps | length')" = 0 ]  || { echo '       [P] T003 has deps'; return 1; }
  [ "$(field "$t12" 'deps | length')" = 0 ] || { echo '       [P] T012 has deps'; return 1; }
  [ "$(field "$t14" 'deps | join(" ")')" = "$t12" ] || { echo '       T014 deps'; return 1; }
  [ "$(field "$grp" 'deps | join(" ")')" = "$t14" ] || { echo '       folded T015 deps'; return 1; }
}
warns_about_skips_and_unknown_deps() {
  local err; err="$(imp "$FD" 2>&1 >/dev/null)"
  printf '%s' "$err" | grep -qF 'T002' && printf '%s' "$err" | grep -qF 'T013'
}
closed_epic_lost_the_label() { field closed-epic 'labels | index("sp-active") == null' | grep -qx true; }
# ./specs/x, specs//x/ and an absolute path name the same feature as specs/x.
spelled_differently_is_the_same_feature() {
  local before spelling; before="$(count)"
  for spelling in "./$FD" "$(dirname "$FD")//$(basename "$FD")/" "$IR/$FD" "$IR/./$FD/"; do
    [ "$(imp "$spelling" 2>/dev/null)" = "$EPIC" ] || { printf '       %s: not the same epic\n' "$spelling"; return 1; }
  done
  [ "$(count)" = "$before" ] || { echo '       created beads'; return 1; }
}
rerun_creates_nothing() {
  local before; before="$(count)"
  [ "$(imp "$FD" 2>/dev/null)" = "$EPIC" ] || return 1
  [ "$(count)" = "$before" ]
}
convergence_phase_adds_one_feature() {
  local before; before="$(count)"
  printf '%s\n' '' '## Phase 4: Convergence' '' \
    '- [ ] T016 Validate album names per FR-003 in internal/services/album.go' \
    '- [ ] T017 [P] Return 409 on duplicate album in internal/http/albums.go' >> "$IR/$FD/tasks.md"
  imp "$FD" > /dev/null 2>&1 || return 1
  [ "$(count)" = "$((before + 3))" ] || { echo '       expected 1 feature + 2 tasks'; return 1; }
  [ "$(field "$(bead /tasks.md#T016)" parent)" = "$(bead /tasks.md#phase-4)" ]
}
new_task_under_a_closed_feature_is_refused() {
  local f1 before rc=0
  f1="$(bead /tasks.md#phase-1)"
  jq '.[0].status = "closed"' "$ISSUES/$f1.json" > "$ISSUES/$f1.t" && mv "$ISSUES/$f1.t" "$ISSUES/$f1.json"
  awk '{ print } /^- \[ \] T003 /{ print "- [ ] T004 Add CI workflow" }' "$IR/$FD/tasks.md" > "$WORK/t4" && mv "$WORK/t4" "$IR/$FD/tasks.md"
  before="$(count)"
  imp "$FD" > /dev/null 2>&1 || rc=$?
  [ "$rc" -eq 1 ] || { printf '       expected exit 1, got %s\n' "$rc"; return 1; }
  [ "$(count)" = "$before" ] || { echo '       created beads while refusing'; return 1; }
  # Put tasks.md back so the checks below see the imported shape.
  grep -v '^- \[ \] T004 ' "$IR/$FD/tasks.md" > "$WORK/t4" && mv "$WORK/t4" "$IR/$FD/tasks.md"
}
check_is_clean_when_in_sync() { imp --check "$FD" 2>/dev/null; }
check_reports_a_closed_unticked_task() {
  local t1 rc=0 err
  t1="$(bead /tasks.md#T001)"
  jq '.[0].status = "closed"' "$ISSUES/$t1.json" > "$ISSUES/$t1.t" && mv "$ISSUES/$t1.t" "$ISSUES/$t1.json"
  err="$(imp --check "$FD" 2>&1 >/dev/null)" || rc=$?
  [ "$rc" -eq 1 ] && printf '%s' "$err" | grep -qF "$t1 is closed but T001"
}
# A tick on any one line of a folded task is drift against its open bead.
check_maps_a_folded_tick_to_its_bead() {
  local grp rc=0 err
  grp="$(bead /tasks.md#T010,T011,T014a,T015a,T015)"
  cp "$IR/$FD/tasks.md" "$WORK/tasks.bak"
  sed 's/^- \[ \] T015a /- [x] T015a /' "$WORK/tasks.bak" > "$IR/$FD/tasks.md"
  err="$(imp --check "$FD" 2>&1 >/dev/null)" || rc=$?
  mv "$WORK/tasks.bak" "$IR/$FD/tasks.md"
  [ "$rc" -eq 1 ] || { printf '       expected exit 1, got %s\n' "$rc"; return 1; }
  printf '%s' "$err" | grep -qF "$grp is open but T010,T011,T014a,T015a,T015 is ticked" \
    || { printf '       %s\n' "$err"; return 1; }
}
missing_tasks_md_is_refused() { imp specs/nope; }
outside_path_is_refused() { imp /tmp; }

check     "speckit-import: first import prints the epic id"               first_import_prints_the_epic
check     "speckit-import: the epic is the only sp-active one"            epic_is_the_only_active_one
check     "speckit-import: a closed epic loses sp-active too"            closed_epic_lost_the_label
check     "speckit-import: epic fields index the feature files"           epic_fields_index_the_files
check     "speckit-import: phases become features under the epic"         phases_become_features_under_the_epic
check     "speckit-import: tasks carry refs; ticked lines are skipped"    tasks_carry_their_refs
check     "speckit-import: deps follow order, [P] and depends-on"         deps_follow_order_and_depends_on
check     "speckit-import: warns about skipped lines and unknown deps"    warns_about_skips_and_unknown_deps
check     "speckit-import: a re-run creates nothing"                      rerun_creates_nothing
check     "speckit-import: ./, // and a trailing / name the same feature" spelled_differently_is_the_same_feature
check     "speckit-import: re-runs leave one edge per dependency"         deps_follow_order_and_depends_on
check     "speckit-import: --check is clean when in sync"                 check_is_clean_when_in_sync
check     "speckit-import: a Convergence phase adds one feature"          convergence_phase_adds_one_feature
check     "speckit-import: a new task under a closed feature is refused"  new_task_under_a_closed_feature_is_refused
check     "speckit-import: --check reports a closed but unticked task"    check_reports_a_closed_unticked_task
check     "speckit-import: --check maps a folded line's tick to its bead" check_maps_a_folded_tick_to_its_bead
check_not "speckit-import: a feature dir without tasks.md is refused"     missing_tasks_md_is_refused
check_not "speckit-import: a path outside the repo is refused"            outside_path_is_refused
check_not "speckit-import: rejects a missing argument"                    imp

# Exit 2: a br failure after beads exist names what was created. A second
# feature dir, so its refs cannot collide with the import above in the shared store.
FD2="specs/002-partial"
PR="$(mkrepo partial)"
mkdir -p "$PR/$FD2"; write_tasks_fixture "$PR/$FD2/tasks.md"; cp "$IR/$FD/spec.md" "$PR/$FD2/spec.md"
partial_failure_exits_2_and_names_what_it_made() {
  local err rc=0
  : > "$ISSUES/.fail-dep"
  err="$( ( cd "$PR" && "${BASH:-bash}" "$SK/speckit-import" "$FD2" ) 2>&1 >/dev/null)" || rc=$?
  rm -f "$ISSUES/.fail-dep"
  [ "$rc" -eq 2 ] || { printf '       expected exit 2, got %s\n' "$rc"; return 1; }
  printf '%s' "$err" | grep -qF 'created before the failure:'
}
check "speckit-import: a failure after creating exits 2 and lists the beads" partial_failure_exits_2_and_names_what_it_made

# A re-run after an exit 2 that struck between the epic's create and its notes
# or label finds the epic by ref — and must still finish it, not skip it.
FD3="specs/003-repair"
RR="$(mkrepo repair)"
mkdir -p "$RR/$FD3"; write_tasks_fixture "$RR/$FD3/tasks.md"; cp "$IR/$FD/spec.md" "$RR/$FD3/spec.md"
printf '%s' "[{\"id\":\"half-epic\",\"issue_type\":\"epic\",\"status\":\"open\",\"external_ref\":\"speckit:$FD3\",\"labels\":[],\"deps\":[]}]" \
  > "$ISSUES/half-epic.json"
imp3() { ( cd "$RR" && "${BASH:-bash}" "$SK/speckit-import" "$@" ); }
rerun_repairs_a_half_made_epic() {
  local out prev
  prev="$(br list --type epic --label sp-active --json | jq -r '.issues[].id')"
  out="$(imp3 "$FD3" 2>/dev/null)" || { echo '       import failed'; return 1; }
  [ "$out" = half-epic ] || { printf '       printed %s, not half-epic\n' "$out"; return 1; }
  field half-epic 'labels | index("sp-active") != null' | grep -qx true || { echo '       no sp-active'; return 1; }
  field half-epic notes | grep -qF '## Global Constraints' || { echo '       no notes'; return 1; }
  field half-epic notes | grep -qF "\`$FD3/tasks.md\` is the contract" || { echo '       notes name the wrong dir'; return 1; }
  [ "$(br list --type epic --label sp-active --json | jq -r '.issues[].id')" = half-epic ] \
    || { printf '       sp-active not moved off %s\n' "$prev"; return 1; }
  [ "$(jq -r --arg r "speckit:$FD3" 'select(.[0].external_ref == $r) | .[0].id' "$ISSUES"/*.json | wc -l | tr -d ' ')" = 1 ] \
    || { echo '       a second epic was created'; return 1; }
}
rerun_leaves_a_whole_epic_alone() {
  local before after
  before="$(count)"
  : > "$ISSUES/.calls.log"
  [ "$(imp3 "$FD3" 2>/dev/null)" = half-epic ] || return 1
  [ "$(count)" = "$before" ] || { echo '       created beads'; return 1; }
  after="$(grep -cE '^(update|label|create) ' "$ISSUES/.calls.log")"
  [ "$after" = 0 ] || { printf '       %s writes on a complete re-run\n' "$after"; return 1; }
}
check "speckit-import: a re-run gives a half-made epic its label and notes" rerun_repairs_a_half_made_epic
check "speckit-import: a re-run of a complete epic writes nothing"          rerun_leaves_a_whole_epic_alone

# Spec Kit asks for self-contained task lines, so 500–1000 characters is normal;
# br refuses a title over 500. The title is shortened, never the text: that and
# the task's detail lines land in the description, acceptance and design.
FD5="specs/005-long"
LR="$(mkrepo long)"
mkdir -p "$LR/$FD5"; cp "$IR/$FD/spec.md" "$LR/$FD5/spec.md"
LONG="Validate the album name in \`internal/services/album.go\` — é $(printf 'quoting the data-model constraint verbatim %.0s' $(seq 16))and nothing else"
LONG_PHASE="$(printf 'Story %.0s' $(seq 100))"
printf '%s\n' "## Phase 1: $LONG_PHASE" '' \
  "- [ ] T001 $LONG" \
  '- [ ] T002 Short title in `a.py`' \
  '  - detail one' \
  '  - detail two' > "$LR/$FD5/tasks.md"
imp5() { ( cd "$LR" && "${BASH:-bash}" "$SK/speckit-import" "$@" ); }
bead5() { jq -r --arg r "speckit:$FD5$1" 'select(.[0].external_ref == $r) | .[0].id' "$ISSUES"/*.json; }
long_lines_import() {
  local err rc=0
  err="$(imp5 "$FD5" 2>&1 >/dev/null)" || rc=$?
  [ "$rc" -eq 0 ] || { printf '       exit %s: %s\n' "$rc" "$err"; return 1; }
}
long_title_is_shortened_not_the_text() {
  local t1 title
  t1="$(bead5 /tasks.md#T001)"; [ -n "$t1" ] || { echo '       no T001 bead'; return 1; }
  title="$(field "$t1" title)"
  case "$title" in "T001 Validate the album name"*…) ;; *) printf '       title: %s\n' "$title"; return 1 ;; esac
  [ "$(jq -rn --arg t "$title" '$t | length')" -le 205 ] || { echo '       title too long'; return 1; }
  field "$t1" description | grep -qF "$LONG" || { echo '       description lost the full text'; return 1; }
  field "$t1" acceptance_criteria | grep -qF "$LONG" || { echo '       acceptance lost the full text'; return 1; }
  [ "$(jq -rn --arg t "$(field "$(bead5 /tasks.md#phase-1)" title)" '$t | length')" -le 500 ] \
    || { echo '       feature title too long'; return 1; }
}
details_reach_the_bead() {
  local t2
  t2="$(bead5 /tasks.md#T002)"; [ -n "$t2" ] || { echo '       no T002 bead'; return 1; }
  [ "$(field "$t2" title)" = 'T002 Short title in `a.py`' ] || { echo '       title'; return 1; }
  field "$t2" description | grep -qxF -- '- detail two' || { echo '       description'; return 1; }
  field "$t2" acceptance_criteria | grep -qxF -- '  - detail one' || { echo '       acceptance'; return 1; }
  field "$t2" design | grep -qxF -- '      - detail one' || { echo '       design'; return 1; }
}
check "speckit-import: task lines over 500 characters import"         long_lines_import
check "speckit-import: a long line shortens the title, keeps the text" long_title_is_shortened_not_the_text
check "speckit-import: a task's detail lines reach its bead"          details_reach_the_bead
check "speckit-import: --check is clean with detail lines present"    imp5 --check "$FD5"

# Linux caps one argv string at 128 KB (MAX_ARG_STRLEN): a tasks.md whose parsed
# JSON is bigger must not travel through `jq --argjson`. Few tasks, long details,
# so the fake br is called rarely.
FD6="specs/006-big"
BR6="$(mkrepo big)"
mkdir -p "$BR6/$FD6"; cp "$IR/$FD/spec.md" "$BR6/$FD6/spec.md"
{
  printf '%s\n' '## Phase 1: Big' ''
  for n in 1 2 3 4 5 6 7 8; do
    printf -- '- [ ] T00%s Task %s in `big.py`\n' "$n" "$n"
    for d in $(seq 80); do
      printf -- '  - detail %s.%s %s\n' "$n" "$d" "$(printf 'padding%.0s' $(seq 30))"
    done
  done
} > "$BR6/$FD6/tasks.md"
imp6() { ( cd "$BR6" && "${BASH:-bash}" "$SK/speckit-import" "$@" ); }
big_fixture_exceeds_argv_limit() {
  [ "$(parse "$BR6/$FD6/tasks.md" | wc -c)" -gt 131072 ]
}
big_tasks_md_imports() {
  local err rc=0
  err="$(imp6 "$FD6" 2>&1 >/dev/null)" || rc=$?
  [ "$rc" -eq 0 ] || { printf '       exit %s: %s\n' "$rc" "$err"; return 1; }
  [ -n "$(jq -r --arg r "speckit:$FD6/tasks.md#T008" 'select(.[0].external_ref == $r) | .[0].id' "$ISSUES"/*.json)" ] \
    || { echo '       no T008 bead'; return 1; }
}
check "speckit-import: the big fixture parses to over 128 KB of JSON" big_fixture_exceeds_argv_limit
check "speckit-import: a tasks.md parsing to over 128 KB imports"     big_tasks_md_imports
big_check_reports_drift() {
  local t8 rc=0 err
  imp6 --check "$FD6" 2>/dev/null || { echo '       --check not clean after import'; return 1; }
  t8="$(jq -r --arg r "speckit:$FD6/tasks.md#T008" 'select(.[0].external_ref == $r) | .[0].id' "$ISSUES"/*.json)"
  jq '.[0].status = "closed"' "$ISSUES/$t8.json" > "$ISSUES/$t8.t" && mv "$ISSUES/$t8.t" "$ISSUES/$t8.json"
  err="$(imp6 --check "$FD6" 2>&1 >/dev/null)" || rc=$?
  [ "$rc" -eq 1 ] && printf '%s' "$err" | grep -qF "$t8 is closed but T008"
}
check "speckit-import: --check finds drift in a tasks.md over 128 KB" big_check_reports_drift

# Upgrade: beads made before test tasks folded into a phase's last task carry
# the old fold-forward anchors (#T010,T011,T012, then #T014a on its own). With
# T015 and T015a added since, the regrouped T010,T011,T014a,T015a,T015 is partly
# known: its unknown remainder gets a bead of its own, nothing is duplicated, the
# warning names the IDs already imported, and --check reads both anchor styles.
FD8="specs/008-upgrade"
UR="$(mkrepo upgrade)"
mkdir -p "$UR/$FD8"; write_tasks_fixture "$UR/$FD8/tasks.md"; cp "$IR/$FD/spec.md" "$UR/$FD8/spec.md"
seed_old() { printf '[{"id":"%s","issue_type":"%s","status":"open","external_ref":"speckit:%s%s","labels":[],"deps":[]}]' \
  "$1" "$2" "$FD8" "$3" > "$ISSUES/$1.json"; }
seed_old up-epic epic ''
seed_old up-f1 feature /tasks.md#phase-1
seed_old up-f3 feature /tasks.md#phase-3
seed_old up-t1 task /tasks.md#T001
seed_old up-t3 task /tasks.md#T003
seed_old up-g task /tasks.md#T010,T011,T012
seed_old up-t14 task /tasks.md#T014
seed_old up-t14a task /tasks.md#T014a
imp8() { ( cd "$UR" && "${BASH:-bash}" "$SK/speckit-import" "$@" ); }
bead8() { jq -r --arg r "speckit:$FD8$1" 'select(.[0].external_ref == $r) | .[0].id' "$ISSUES"/*.json; }
UP_ERR=""
upgrade_imports_the_remainder() {
  local before rc=0 rest
  before="$(count)"
  UP_ERR="$(imp8 "$FD8" 2>&1 >/dev/null)" || rc=$?
  [ "$rc" -eq 0 ] || { printf '       exit %s: %s\n' "$rc" "$UP_ERR"; return 1; }
  [ "$(count)" = "$((before + 1))" ] || { printf '       created %s beads, not 1\n' "$(($(count) - before))"; return 1; }
  rest="$(bead8 /tasks.md#T015a,T015)"; [ -n "$rest" ] || { echo '       no #T015a,T015 bead'; return 1; }
  [ "$(field "$rest" parent)" = up-f3 ] || { echo '       wrong parent'; return 1; }
  field "$rest" title | grep -q '^T015 \[US1\] Implement POST /albums handler' || { echo '       title'; return 1; }
  field "$rest" design | grep -qF 'T015a [US1] E2E test' || { echo '       design lost the test line'; return 1; }
  ! field "$rest" design | grep -qF 'T010 ' || { echo '       design repeats an imported line'; return 1; }
  [ "$(field "$rest" 'deps | join(" ")')" = up-t14 ] || { printf '       deps: %s\n' "$(field "$rest" 'deps | join(" ")')"; return 1; }
}
upgrade_warns_naming_the_imported_ids() {
  printf '%s' "$UP_ERR" | grep -F 'T015a,T015' | grep -qF 'T010,T011,T014a' || { printf '       %s\n' "$UP_ERR"; return 1; }
  ! printf '%s' "$UP_ERR" | grep -qF 'skipped: T010' || { echo '       still skipped'; return 1; }
}
upgrade_rerun_creates_nothing() {
  local before; before="$(count)"
  imp8 "$FD8" > /dev/null 2>&1 || return 1
  [ "$(count)" = "$before" ]
}
upgrade_check_reads_both_anchors() {
  local rc=0 err
  imp8 --check "$FD8" 2>/dev/null || { echo '       --check not clean'; return 1; }
  jq '.[0].status = "closed"' "$ISSUES/up-g.json" > "$ISSUES/up-g.t" && mv "$ISSUES/up-g.t" "$ISSUES/up-g.json"
  err="$(imp8 --check "$FD8" 2>&1 >/dev/null)" || rc=$?
  [ "$rc" -eq 1 ] && printf '%s' "$err" | grep -qF "up-g is closed but T010,T011,T012" || { printf '       %s\n' "$err"; return 1; }
}
check "speckit-import: an old-anchor group's unknown rest gets one bead" upgrade_imports_the_remainder
check "speckit-import: the upgrade warns which IDs already have beads"   upgrade_warns_naming_the_imported_ids
check "speckit-import: an upgraded re-run creates nothing"               upgrade_rerun_creates_nothing
check "speckit-import: --check reads old and new anchors"                upgrade_check_reads_both_anchors

# A dependency on a task with no bead (ticked before the import) is no edge; it
# must not become `br dep add <id> null`. A group partly imported before gets a
# bead for its rest (here T004), and a dependency on that rest lands on it.
FD7="specs/007-nobead"
NB="$(mkrepo nobead)"
mkdir -p "$NB/$FD7"; cp "$IR/$FD/spec.md" "$NB/$FD7/spec.md"
printf '%s\n' '## Phase 1: Core' '' \
  '- [x] T001 Done before the import' \
  '- [ ] T002 Next (depends on T001)' \
  '- [ ] T003 Unit test for the parser' \
  '- [ ] T004 Implement the parser' '' '## Phase 2: More' '' \
  '- [ ] T005 After (depends on T004)' > "$NB/$FD7/tasks.md"
printf '%s' "[{\"id\":\"half-t3\",\"issue_type\":\"task\",\"status\":\"open\",\"external_ref\":\"speckit:$FD7/tasks.md#T003\",\"labels\":[],\"deps\":[]}]" \
  > "$ISSUES/half-t3.json"
imp7() { ( cd "$NB" && "${BASH:-bash}" "$SK/speckit-import" "$@" ); }
bead7() { jq -r --arg r "speckit:$FD7$1" 'select(.[0].external_ref == $r) | .[0].id' "$ISSUES"/*.json; }
deps_on_beadless_tasks_are_skipped() {
  local err rc=0 t2 t4 t5
  err="$(imp7 "$FD7" 2>&1 >/dev/null)" || rc=$?
  [ "$rc" -eq 0 ] || { printf '       exit %s: %s\n' "$rc" "$err"; return 1; }
  t2="$(bead7 /tasks.md#T002)"; t4="$(bead7 /tasks.md#T004)"; t5="$(bead7 /tasks.md#T005)"
  [ "$(field "$t2" 'deps | length')" = 0 ] || { echo '       T002 has deps'; return 1; }
  [ -n "$t4" ] || { echo '       no bead for the rest T004'; return 1; }
  [ "$(field "$t4" 'deps | join(" ")')" = "$t2" ] || { echo '       T004 deps'; return 1; }
  [ "$(field "$t5" 'deps | join(" ")')" = "$t4" ] || { echo '       T005 deps'; return 1; }
}
check "speckit-import: a dep on a beadless task is skipped, on a rest kept" deps_on_beadless_tasks_are_skipped

# A re-run after an exit 2 in the creates must still add the edges of the
# tasks the failed run made.
FD8="specs/008-retry"
RT="$(mkrepo retry)"
mkdir -p "$RT/$FD8"; cp "$IR/$FD/spec.md" "$RT/$FD8/spec.md"
printf '%s\n' '## Phase 1: Core' '' '- [ ] T001 One' '- [ ] T002 Two' '- [ ] T003 Three (depends on T001)' > "$RT/$FD8/tasks.md"
imp8() { ( cd "$RT" && "${BASH:-bash}" "$SK/speckit-import" "$@" ); }
bead8() { jq -r --arg r "speckit:$FD8$1" 'select(.[0].external_ref == $r) | .[0].id' "$ISSUES"/*.json; }
rerun_after_a_failed_create_adds_every_edge() {
  local rc=0 t1 t2 t3
  printf '%s' "speckit:$FD8/tasks.md#T003" > "$ISSUES/.fail-create"
  imp8 "$FD8" > /dev/null 2>&1 || rc=$?
  rm -f "$ISSUES/.fail-create"
  [ "$rc" -eq 2 ] || { printf '       expected exit 2, got %s\n' "$rc"; return 1; }
  imp8 "$FD8" > /dev/null 2>&1 || { echo '       re-run failed'; return 1; }
  imp8 "$FD8" > /dev/null 2>&1 || { echo '       third run failed'; return 1; }
  t1="$(bead8 /tasks.md#T001)"; t2="$(bead8 /tasks.md#T002)"; t3="$(bead8 /tasks.md#T003)"
  [ "$(field "$t2" 'deps | join(" ")')" = "$t1" ] || { echo '       T002 -> T001 missing'; return 1; }
  [ "$(field "$t3" 'deps | sort | join(" ")')" = "$(printf '%s\n' "$t1" "$t2" | sort | tr '\n' ' ' | sed 's/ $//')" ] \
    || { printf '       T003 deps: %s\n' "$(field "$t3" 'deps | join(" ")')"; return 1; }
}
check "speckit-import: a re-run after a failed create adds every edge" rerun_after_a_failed_create_adds_every_edge

# Older templates number phases 3.1, 3.2: they import. A tasks.md whose task
# lines parse to no task at all is refused, not imported as an empty epic.
FD9="specs/009-dotted"
DT="$(mkrepo dotted)"
mkdir -p "$DT/$FD9"; cp "$IR/$FD/spec.md" "$DT/$FD9/spec.md"
printf '%s\n' '## Phase 3.1: Setup' '' '- [ ] T001 One' '' '## Phase 3.2: Core' '' '- [ ] T002 Two' > "$DT/$FD9/tasks.md"
imp9() { ( cd "$DT" && "${BASH:-bash}" "$SK/speckit-import" "$@" ); }
dotted_phases_import() {
  imp9 "$FD9" > /dev/null 2>&1 || { echo '       import failed'; return 1; }
  [ -n "$(jq -r --arg r "speckit:$FD9/tasks.md#phase-3.2" 'select(.[0].external_ref == $r) | .[0].id' "$ISSUES"/*.json)" ] \
    || { echo '       no phase-3.2 feature'; return 1; }
}
FD10="specs/010-unparsed"
UP="$(mkrepo unparsed)"
mkdir -p "$UP/$FD10"; cp "$IR/$FD/spec.md" "$UP/$FD10/spec.md"
printf '%s\n' '## Setup' '' '- [ ] T001 One' '- [ ] T002 Two' > "$UP/$FD10/tasks.md"
unparsed_tasks_are_refused() {
  local before rc=0 err; before="$(count)"
  err="$( ( cd "$UP" && "${BASH:-bash}" "$SK/speckit-import" "$FD10" ) 2>&1 >/dev/null)" || rc=$?
  [ "$rc" -eq 1 ] || { printf '       expected exit 1, got %s\n' "$rc"; return 1; }
  [ "$(count)" = "$before" ] || { echo '       created beads'; return 1; }
  printf '%s' "$err" | grep -qF 'no task' || { printf '       message: %s\n' "$err"; return 1; }
}
check "speckit-import: dotted phase numbers (Phase 3.1) import"        dotted_phases_import
check "speckit-import: task lines that parse to no task are refused"   unparsed_tasks_are_refused

# --- close-task ticks tasks.md ------------------------------------------------
# A Spec Kit task's checkbox must ride the same amend as its closed bead state —
# never a commit of its own. Beads without a speckit: ref behave exactly as before.
CLOSE_TASK="$PLUGIN_DIR/skills/subagent-driven-development/scripts/close-task"
CT_TASKS="specs/001-x/tasks.md"

mkclose_sk() {
  local r; r="$(mkrepo "$1")"
  mkdir -p "$r/.beads" "$r/specs/001-x"
  printf '{"id":"seed"}\n' > "$r/.beads/issues.jsonl"
  printf '%s\n' '## Phase 1: Setup' '' '- [ ] T001 One' '- [ ] T002 Two' '- [ ] T003 Three' > "$r/$CT_TASKS"
  git -C "$r" add -A
  git -C "$r" commit -qm "base"
  printf '%s' "$r"
}
add_task_commit_sk() {
  printf 'work\n' >> "$1/work.txt"
  git -C "$1" add -A
  git -C "$1" commit -qm "feat: task work"
  printf '{"id":"closed"}\n' >> "$1/.beads/issues.jsonl"
}
ct_sk() { local r="$1"; shift; ( cd "$r" && "${BASH:-bash}" "$CLOSE_TASK" "$@" ); }
seed_bead() { printf '[{"id":"%s","status":"open"%s}]' "$1" "${2:+,\"external_ref\":\"$2\"}" > "$ISSUES/$1.json"; }

# success: both IDs of a folded task ticked, inside the amended task commit
SK1="$(mkclose_sk ck1)"; SK1_BASE="$(git -C "$SK1" rev-parse HEAD)"; add_task_commit_sk "$SK1"
seed_bead sk-t1 "speckit:specs/001-x/tasks.md#T001,T002"
tick_rides_the_amend() {
  ct_sk "$SK1" sk-t1 "done" "$SK1_BASE" > /dev/null || return 1
  [ "$(git -C "$SK1" rev-list --count HEAD)" = "2" ] || { echo '       history grew'; return 1; }
  git -C "$SK1" show HEAD:"$CT_TASKS" | grep -qxF -- '- [x] T001 One' || { echo '       T001 not in HEAD'; return 1; }
  git -C "$SK1" show HEAD:"$CT_TASKS" | grep -qxF -- '- [x] T002 Two' || { echo '       T002 not in HEAD'; return 1; }
  git -C "$SK1" show HEAD:"$CT_TASKS" | grep -qxF -- '- [ ] T003 Three' || { echo '       T003 ticked'; return 1; }
  [ -z "$(git -C "$SK1" status --porcelain)" ] || { echo '       tree not clean'; return 1; }
}

# exit 2 (the task made no commit): the tick stays staged beside .beads/
SK2="$(mkclose_sk ck2)"; SK2_BASE="$(git -C "$SK2" rev-parse HEAD)"
printf '{"id":"closed"}\n' >> "$SK2/.beads/issues.jsonl"
seed_bead sk-t2 "speckit:specs/001-x/tasks.md#T003"
no_commit_leaves_the_tick_staged() {
  local rc=0
  ct_sk "$SK2" sk-t2 "done" "$SK2_BASE" > /dev/null 2>&1 || rc=$?
  [ "$rc" -eq 2 ] || { printf '       expected exit 2, got %s\n' "$rc"; return 1; }
  git -C "$SK2" diff --cached --name-only | grep -qxF "$CT_TASKS" || { echo '       tasks.md not staged'; return 1; }
  git -C "$SK2" show :"$CT_TASKS" | grep -qxF -- '- [x] T003 Three'
}

# a tick that cannot happen after the close: exit 2, bead closed, ID named
SK3="$(mkclose_sk ck3)"; SK3_BASE="$(git -C "$SK3" rev-parse HEAD)"; add_task_commit_sk "$SK3"
seed_bead sk-t3 "speckit:specs/001-x/tasks.md#T404"
failed_tick_is_exit_2_and_named() {
  local rc=0 err
  err="$(ct_sk "$SK3" sk-t3 "done" "$SK3_BASE" 2>&1 >/dev/null)" || rc=$?
  [ "$rc" -eq 2 ] || { printf '       expected exit 2, got %s\n' "$rc"; return 1; }
  [ "$(jq -r '.[0].status' "$ISSUES/sk-t3.json")" = closed ] || { echo '       bead not closed'; return 1; }
  printf '%s' "$err" | grep -qF 'T404'
}

# standalone: a non-speckit ref, and no ref at all, leave tasks.md alone
SK4="$(mkclose_sk ck4)"; SK4_BASE="$(git -C "$SK4" rev-parse HEAD)"; add_task_commit_sk "$SK4"
seed_bead sk-t4 "gh-123"
SK5="$(mkclose_sk ck5)"; SK5_BASE="$(git -C "$SK5" rev-parse HEAD)"; add_task_commit_sk "$SK5"
seed_bead sk-t5
untouched_without_a_speckit_ref() {
  local r="$1" id="$2" base="$3"
  ct_sk "$r" "$id" "done" "$base" > /dev/null || return 1
  ! git -C "$r" show --pretty=format: --name-only HEAD | grep -qxF "$CT_TASKS" || { echo '       tasks.md in the commit'; return 1; }
  ! grep -qF -- '- [x]' "$r/$CT_TASKS"
}

check "close-task: a speckit task's IDs are ticked inside the amended commit" tick_rides_the_amend
check "close-task: with no task commit the tick stays staged (exit 2)"       no_commit_leaves_the_tick_staged
check "close-task: a failed tick after the close is exit 2 and names the ID"  failed_tick_is_exit_2_and_named
check "close-task: a non-speckit ref leaves tasks.md alone"                  untouched_without_a_speckit_ref "$SK4" sk-t4 "$SK4_BASE"
check "close-task: no external ref leaves tasks.md alone"                    untouched_without_a_speckit_ref "$SK5" sk-t5 "$SK5_BASE"

# --- a staged tick does not block the next close -------------------------------
# close-task's exit-2 paths leave <dir>/tasks.md staged beside .beads/. The next
# close-task of the same feature, and close-feature, must accept exactly that one
# path — Spec Kit Polish tasks ("Run quickstart.md validation") often change no
# code — while every other staged path is still refused.
CLOSE_FEATURE="$PLUGIN_DIR/skills/subagent-driven-development/scripts/close-feature"
cf_sk() { local r="$1"; shift; ( cd "$r" && "${BASH:-bash}" "$CLOSE_FEATURE" "$@" ); }
seed_feature() {
  printf '[{"id":"%s","issue_type":"feature","status":"open","external_ref":"%s"}]' "$1" "$2" > "$ISSUES/$1.json"
}
staged_line() { git -C "$1" show :"$CT_TASKS" | grep -qxF -- "$2"; }

# The review's repro: T001 closes into its commit, T002 and T003 make none.
SK6="$(mkclose_sk ck6)"; SK6_BASE="$(git -C "$SK6" rev-parse HEAD)"
seed_feature sk-f6 "speckit:specs/001-x/tasks.md#phase-1"
seed_bead sk-f6.1 "speckit:specs/001-x/tasks.md#T001"
seed_bead sk-f6.2 "speckit:specs/001-x/tasks.md#T002"
seed_bead sk-f6.3 "speckit:specs/001-x/tasks.md#T003"
consecutive_no_commit_closes_are_exit_2() {
  local rc=0 base err
  add_task_commit_sk "$SK6"
  ct_sk "$SK6" sk-f6.1 "done" "$SK6_BASE" > /dev/null || { echo '       T001 close failed'; return 1; }
  base="$(git -C "$SK6" rev-parse HEAD)"
  ct_sk "$SK6" sk-f6.2 "done" "$base" > /dev/null 2>&1 || rc=$?
  [ "$rc" -eq 2 ] || { printf '       T002: expected exit 2, got %s\n' "$rc"; return 1; }
  rc=0
  err="$(ct_sk "$SK6" sk-f6.3 "done" "$base" 2>&1 >/dev/null)" || rc=$?
  [ "$rc" -eq 2 ] || { printf '       T003: expected exit 2, got %s\n' "$rc"; printf '%s\n' "$err" | sed 's/^/       /'; return 1; }
  [ "$(jq -r '.[0].status' "$ISSUES/sk-f6.3.json")" = closed ] || { echo '       T003 bead not closed'; return 1; }
  staged_line "$SK6" '- [x] T002 Two'   || { echo '       T002 tick not staged'; return 1; }
  staged_line "$SK6" '- [x] T003 Three' || { echo '       T003 tick not staged'; return 1; }
  printf '%s' "$err" | grep -qF "$CT_TASKS" || { echo '       exit-2 message does not name the staged tasks.md'; return 1; }
}
feature_close_carries_the_staged_ticks() {
  local rc=0 err
  err="$(cf_sk "$SK6" sk-f6 "done" "$SK6_BASE" "feat: phase 1" 2>&1 >/dev/null)" || rc=$?
  [ "$rc" -eq 0 ] || { printf '       expected exit 0, got %s\n' "$rc"; printf '%s\n' "$err" | sed 's/^/       /'; return 1; }
  [ "$(git -C "$SK6" rev-list --count HEAD)" = "2" ] || { echo '       not collapsed to one commit'; return 1; }
  local l
  for l in '- [x] T001 One' '- [x] T002 Two' '- [x] T003 Three'; do
    git -C "$SK6" show HEAD:"$CT_TASKS" | grep -qxF -- "$l" || { printf '       not in the feature commit: %s\n' "$l"; return 1; }
  done
  [ -z "$(git -C "$SK6" status --porcelain)" ] || { echo '       tree not clean'; return 1; }
}

# Only the task's own tasks.md is exempt: another staged path is still refused.
SK7="$(mkclose_sk ck7)"; SK7_BASE="$(git -C "$SK7" rev-parse HEAD)"
seed_bead sk-t7 "speckit:specs/001-x/tasks.md#T001"
seed_bead sk-t7b
seed_feature sk-f7 "speckit:specs/001-x/tasks.md#phase-1"
stage_tick_and() {
  "${BASH:-bash}" "$SK/speckit-tick" "$SK7/$CT_TASKS" T002 && git -C "$SK7" add -- "$CT_TASKS" || return 1
  [ -z "${1:-}" ] || { mkdir -p "$SK7/$(dirname "$1")"; printf 'x\n' > "$SK7/$1"; git -C "$SK7" add -- "$1"; }
}
unstage_all() { git -C "$SK7" reset -q; git -C "$SK7" checkout -q -- .; git -C "$SK7" clean -qfd; }
refused_with() {
  local rc=0 err
  err="$("$@" 2>&1 >/dev/null)" || rc=$?
  [ "$rc" -eq 1 ] || { printf '       expected exit 1, got %s\n' "$rc"; return 1; }
  printf '%s' "$err" | grep -qF "$STRANGER" || { printf '       stranger %s not named\n' "$STRANGER"; return 1; }
}
task_close_still_refuses_another_stranger() {
  add_task_commit_sk "$SK7"
  STRANGER="other.txt"; stage_tick_and "$STRANGER" || return 1
  refused_with ct_sk "$SK7" sk-t7 "done" "$SK7_BASE" || { unstage_all; return 1; }
  [ "$(jq -r '.[0].status' "$ISSUES/sk-t7.json")" = open ] || { echo '       closed while refusing'; unstage_all; return 1; }
  unstage_all
}
task_close_refuses_another_features_tasks_md() {
  STRANGER="specs/002-y/tasks.md"; stage_tick_and "$STRANGER" || return 1
  refused_with ct_sk "$SK7" sk-t7 "done" "$SK7_BASE" || { unstage_all; return 1; }
  unstage_all
}
non_speckit_task_refuses_a_staged_tasks_md() {
  STRANGER="$CT_TASKS"; stage_tick_and || return 1
  refused_with ct_sk "$SK7" sk-t7b "done" "$SK7_BASE" || { unstage_all; return 1; }
  unstage_all
}
feature_close_still_refuses_another_stranger() {
  STRANGER="other.txt"; stage_tick_and "$STRANGER" || return 1
  refused_with cf_sk "$SK7" sk-f7 "done" "$SK7_BASE" "feat: phase 1" || { unstage_all; return 1; }
  [ "$(jq -r '.[0].status' "$ISSUES/sk-f7.json")" = open ] || { echo '       closed while refusing'; unstage_all; return 1; }
  unstage_all
}

# Published HEAD: exit 2, and the tick stays staged beside .beads/.
SK8="$(mkclose_sk ck8)"; SK8_BASE="$(git -C "$SK8" rev-parse HEAD)"
seed_bead sk-t8 "speckit:specs/001-x/tasks.md#T001"
published_head_leaves_the_tick_staged() {
  local rc=0 err
  git init -q --bare "$WORK/ck8-remote.git"
  printf 'work\n' >> "$SK8/work.txt"; git -C "$SK8" add -A; git -C "$SK8" commit -qm "feat: task work"
  git -C "$SK8" remote add origin "$WORK/ck8-remote.git"
  git -C "$SK8" push -q origin HEAD:refs/heads/main 2>/dev/null || { echo '       push failed'; return 1; }
  git -C "$SK8" fetch -q origin
  err="$(ct_sk "$SK8" sk-t8 "done" "$SK8_BASE" 2>&1 >/dev/null)" || rc=$?
  [ "$rc" -eq 2 ] || { printf '       expected exit 2, got %s\n' "$rc"; return 1; }
  staged_line "$SK8" '- [x] T001 One' || { echo '       tick not staged'; return 1; }
  printf '%s' "$err" | grep -qF "$CT_TASKS" || { echo '       exit-2 message does not name the staged tasks.md'; return 1; }
}

check "close-task: two no-commit Spec Kit closes are both exit 2, ticks staged" consecutive_no_commit_closes_are_exit_2
check "close-feature: a staged Spec Kit tick rides the collapse commit"         feature_close_carries_the_staged_ticks
check "close-task: a staged tick does not excuse another staged path"           task_close_still_refuses_another_stranger
check "close-task: another feature's tasks.md is still a stranger"              task_close_refuses_another_features_tasks_md
check "close-task: without a speckit ref a staged tasks.md is refused"          non_speckit_task_refuses_a_staged_tasks_md
check "close-feature: a staged tick does not excuse another staged path"        feature_close_still_refuses_another_stranger
check "close-task: on a published HEAD the tick stays staged (exit 2)"          published_head_leaves_the_tick_staged

# --- the using-spec-kit skill and the Spec Kit extension ----------------------
USK="$PLUGIN_DIR/skills/using-spec-kit/SKILL.md"
EXT="$PLUGIN_DIR/speckit-extension"

skill_has_frontmatter() {
  [ "$(sed -n 2p "$USK")" = "name: using-spec-kit" ] && sed -n 3p "$USK" | grep -q '^description: Use when'
}
skill_names_its_steps() {
  local s
  for s in '## 1. Plan with Spec Kit' '## 2. Import' '## 3. Hand off' '## Setup: the Spec Kit extension' \
           'scripts/speckit-detect' 'scripts/speckit-import' '/speckit-converge' \
           'superpowers:subagent-driven-development' 'superpowers:executing-plans'; do
    grep -qF -- "$s" "$USK" || { printf '       missing: %s\n' "$s"; return 1; }
  done
}
# A small change that steps up is a planned epic with feature and task beads: the
# supersede path closes its open descendants (tasks, then features) before the epic.
skill_supersede_closes_descendants_before_the_epic() {
  local s
  s="$(tr '\n' ' ' < "$USK" | tr -s ' ')"
  printf '%s' "$s" | grep -qF 'close its open descendants, tasks first, then features, each with `br close <id> --reason="superseded by <new-epic-id>"`, then the small epic the same way' \
    || { echo '       using-spec-kit does not close descendants (tasks, then features) before the small epic'; return 1; }
}
check "using-spec-kit: supersede closes the small epic's descendants first" skill_supersede_closes_descendants_before_the_epic
# One executor: the skill must forbid Spec Kit's own implement step outright.
skill_forbids_speckit_implement() { grep -qF 'Never run `/speckit-implement`' "$USK"; }
# The tasks step must ask Spec Kit not to split tests out of the tasks they test.
skill_asks_for_no_test_tasks() { grep -qF 'Do not generate standalone test tasks' "$USK"; }
extension_manifest_is_complete() {
  local m="$EXT/extension.yml" s
  for s in 'schema_version: "1.0"' 'id: "superpowers"' 'name: "speckit.superpowers.execute"' \
           'file: "commands/execute.md"' 'after_tasks:' 'command: "speckit.superpowers.execute"' 'optional: true'; do
    grep -qF -- "$s" "$m" || { printf '       extension.yml missing: %s\n' "$s"; return 1; }
  done
}
extension_command_points_at_the_skill() {
  [ -f "$EXT/commands/execute.md" ] && grep -qF 'superpowers:using-spec-kit' "$EXT/commands/execute.md"
}

check "using-spec-kit: frontmatter names the skill"                skill_has_frontmatter
check "using-spec-kit: names its steps, scripts and executors"     skill_names_its_steps
check "using-spec-kit: forbids /speckit-implement"                  skill_forbids_speckit_implement
check "using-spec-kit: asks /speckit-tasks for no test-only tasks"  skill_asks_for_no_test_tasks
check "speckit-extension: manifest has the command and the hook"    extension_manifest_is_complete
check "speckit-extension: the command invokes using-spec-kit"       extension_command_points_at_the_skill

# --- the Spec Kit extension release -------------------------------------------
# CI publishes speckit-extension/ as a version-pinned release zip, which
# speckit-catalog.json points `specify extension add/update` at.
BUILD_EXT="$PLUGIN_DIR/scripts/build-speckit-extension"
RELEASE_URL='https://github.com/Toshik1978/claude-code-plugins/releases/download/superpowers-v'
plugin_version() { jq -r .version "$1/.claude-plugin/plugin.json"; }
extension_version() { sed -n 's/^  version: "\(.*\)"$/\1/p' "$1/speckit-extension/extension.yml"; }

extension_version_follows_the_plugin() {
  local p e; p="$(plugin_version "$PLUGIN_DIR")"; e="$(extension_version "$PLUGIN_DIR")"
  [ -n "$p" ] && [ "$p" = "$e" ] || { printf '       plugin %s, extension %s\n' "$p" "$e"; return 1; }
}
# Spec Kit's --from looks for extension.yml at the archive root (or in its one
# top-level directory); the root is the unambiguous layout.
build_puts_the_extension_at_the_zip_root() {
  local z="$WORK/ext.zip" names
  "$BUILD_EXT" "$z" > /dev/null || { echo '       build failed'; return 1; }
  names="$(unzip -Z1 "$z")"
  printf '%s\n' "$names" | grep -qx 'extension.yml' || { echo '       no extension.yml at root'; return 1; }
  printf '%s\n' "$names" | grep -qx 'commands/execute.md' || { echo '       no commands/execute.md'; return 1; }
}
build_refuses_a_version_mismatch() {
  local p="$WORK/mismatch"
  mkdir -p "$p"
  cp -R "$PLUGIN_DIR/.claude-plugin" "$PLUGIN_DIR/scripts" "$PLUGIN_DIR/speckit-extension" "$PLUGIN_DIR/speckit-catalog.json" "$p/"
  set_ext_version() { sed -i.bak "s/^  version: \".*\"$/  version: \"$1\"/" "$p/speckit-extension/extension.yml"; }
  # The same copy must build when the versions agree, so the refusal below is
  # the version check and not a broken copy.
  set_ext_version "$(plugin_version "$p")"
  "$p/scripts/build-speckit-extension" --update-catalog > /dev/null || { echo '       --update-catalog failed'; return 1; }
  "$p/scripts/build-speckit-extension" "$WORK/match.zip" > /dev/null || { echo '       matching copy did not build'; return 1; }
  set_ext_version 0.0.1
  ! "$p/scripts/build-speckit-extension" "$WORK/mismatch.zip" 2> /dev/null || { echo '       built a mismatch'; return 1; }
  [ ! -e "$WORK/mismatch.zip" ] || { echo '       left a zip behind'; return 1; }
}
sha256_of() {
  if command -v sha256sum > /dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
  else shasum -a 256 "$1" | cut -d' ' -f1; fi
}
# The catalog carries the zip's sha256, written before CI builds the release, so
# the same sources must always zip to the same bytes: checkout times, modes and
# file order must not leak in.
build_is_reproducible() {
  local p="$WORK/repro" a b
  rm -rf "$p"; mkdir -p "$p"
  cp -R "$PLUGIN_DIR/.claude-plugin" "$PLUGIN_DIR/scripts" "$PLUGIN_DIR/speckit-extension" "$PLUGIN_DIR/speckit-catalog.json" "$p/"
  "$p/scripts/build-speckit-extension" "$WORK/repro-a.zip" > /dev/null || { echo '       first build failed'; return 1; }
  find "$p/speckit-extension" -exec touch -t 202001020304.05 {} +
  chmod 600 "$p/speckit-extension/extension.yml"
  "$p/scripts/build-speckit-extension" "$WORK/repro-b.zip" > /dev/null || { echo '       second build failed'; return 1; }
  a="$(sha256_of "$WORK/repro-a.zip")"; b="$(sha256_of "$WORK/repro-b.zip")"
  [ "$a" = "$b" ] || { printf '       %s != %s\n' "$a" "$b"; return 1; }
}
catalog_sha256_matches_the_build() {
  local z="$WORK/sha.zip" want got
  "$BUILD_EXT" "$z" > /dev/null || { echo '       build failed'; return 1; }
  want="$(sha256_of "$z")"; got="$(jq -r '.extensions.superpowers.sha256' "$PLUGIN_DIR/speckit-catalog.json")"
  [ "$want" = "$got" ] || { printf '       catalog %s, build %s\n' "$got" "$want"; return 1; }
}
# A release whose zip the catalog does not describe would fail every install's
# digest check, so the build refuses it — and --update-catalog is the fix.
build_refuses_a_stale_catalog_until_updated() {
  local p="$WORK/stale" v
  rm -rf "$p"; mkdir -p "$p"
  cp -R "$PLUGIN_DIR/.claude-plugin" "$PLUGIN_DIR/scripts" "$PLUGIN_DIR/speckit-extension" "$PLUGIN_DIR/speckit-catalog.json" "$p/"
  printf '\n' >> "$p/speckit-extension/commands/execute.md"
  ! "$p/scripts/build-speckit-extension" "$WORK/stale.zip" 2> /dev/null || { echo '       built against a stale catalog'; return 1; }
  [ ! -e "$WORK/stale.zip" ] || { echo '       left a zip behind'; return 1; }
  "$p/scripts/build-speckit-extension" --update-catalog > /dev/null || { echo '       --update-catalog failed'; return 1; }
  "$p/scripts/build-speckit-extension" "$WORK/stale.zip" > /dev/null || { echo '       still refused after --update-catalog'; return 1; }
  v="$(plugin_version "$p")"
  jq -e --arg v "$v" --arg u "${RELEASE_URL}${v}/superpowers-speckit-extension.zip" --arg s "$(sha256_of "$WORK/stale.zip")" '
    .extensions.superpowers | .version == $v and .download_url == $u and .sha256 == $s' "$p/speckit-catalog.json" > /dev/null \
    || { echo '       --update-catalog wrote the wrong version, url or digest'; return 1; }
}

# Releasing is a job in the ci workflow: it runs only on a push to main, only
# after both test jobs passed (or macOS was skipped), only when the linux job found
# the version unreleased (a skipped job is not billed), and it releases the commit
# that was tested.
release_job_publishes_on_main_only() {
  local w="$REPO_ROOT/.github/workflows" s
  [ ! -e "$w/release.yml" ] || { echo '       release.yml still exists'; return 1; }
  s="$(sed -n '/^  release:/,$p' "$w/ci.yml")"
  [ -n "$s" ] || { echo '       no release job in ci.yml'; return 1; }
  for p in 'needs: [linux, macos]' "!cancelled() && needs.linux.result == 'success' && (needs.macos.result == 'success' || needs.macos.result == 'skipped')" "needs.linux.outputs.release-tag != ''" \
           'contents: write' 'plugins/superpowers/scripts/build-speckit-extension' '--latest=false'; do
    printf '%s' "$s" | grep -qF -- "$p" || { printf '       release job missing: %s\n' "$p"; return 1; }
  done
  s="$(sed -n '/^  linux:/,/^  macos:/p' "$w/ci.yml")"
  for p in "github.event_name == 'push' && github.ref == 'refs/heads/main'" 'superpowers-v' 'gh release view'; do
    printf '%s' "$s" | grep -qF -- "$p" || { printf '       linux release check missing: %s\n' "$p"; return 1; }
  done
}
# The extension is installed and updated through the catalog superpowers
# publishes. Spec Kit uses ONE catalog source — SPECKIT_CATALOG_URL, else the
# project's .specify/extension-catalogs.yml, else ~/.specify/'s, else its
# defaults — so the docs add superpowers' entry to whichever is active, and
# copy the shipped full stack only where there is none. No --from: that pins one
# version and cannot be updated.
docs_install_from_the_catalog() {
  local f
  for f in "$USK" "$PLUGIN_DIR/README.md"; do
    for p in '.specify/extension-catalogs.yml' 'speckit-extension-catalogs.yml' \
             '~/.specify/extension-catalogs.yml' 'SPECKIT_CATALOG_URL' \
             "specify extension catalog add --name superpowers --install-allowed $CATALOG_URL" \
             'specify extension add superpowers' 'specify extension update superpowers'; do
      grep -qF -- "$p" "$f" || { printf '       %s lacks: %s\n' "${f#"$PLUGIN_DIR"/}" "$p"; return 1; }
    done
    ! grep -qF -- '--from' "$f" || { printf '       still --from: %s\n' "${f#"$PLUGIN_DIR"/}"; return 1; }
    ! grep -qF 'extension add --dev' "$f" || { printf '       still --dev: %s\n' "${f#"$PLUGIN_DIR"/}"; return 1; }
  done
}

# --- the extension catalog ----------------------------------------------------
# speckit-catalog.json is what `specify extension update` reads: the catalog's
# version must be the plugin's, and its download_url that version's release zip.
CATALOG="$PLUGIN_DIR/speckit-catalog.json"
CATALOG_URL='https://raw.githubusercontent.com/Toshik1978/claude-code-plugins/main/plugins/superpowers/speckit-catalog.json'
CATALOGS_YML="$PLUGIN_DIR/speckit-extension-catalogs.yml"
catalog_follows_the_plugin() {
  local v; v="$(plugin_version "$PLUGIN_DIR")"
  jq -e --arg v "$v" --arg u "${RELEASE_URL}${v}/superpowers-speckit-extension.zip" --arg c "$CATALOG_URL" '
    .schema_version == "1.0" and .catalog_url == $c and
    (.extensions | keys) == ["superpowers"] and
    .extensions.superpowers.id == "superpowers" and
    .extensions.superpowers.version == $v and
    .extensions.superpowers.download_url == $u' "$CATALOG" > /dev/null \
    || { printf '       catalog does not name version %s and its release zip\n' "$v"; return 1; }
}
# The zip is built from speckit-extension/; the catalog must not ride inside it.
catalog_lives_outside_the_extension() { [ ! -e "$PLUGIN_DIR/speckit-extension/speckit-catalog.json" ]; }
# A project's extension-catalogs.yml replaces Spec Kit's built-in stack, so the
# shipped one keeps the default (installable) and community (discovery-only)
# catalogs and adds superpowers', installable.
catalogs_yml_keeps_the_defaults() {
  local y; y="$(cat "$CATALOGS_YML")" || return 1
  for p in 'https://raw.githubusercontent.com/github/spec-kit/main/extensions/catalog.json' \
           'https://raw.githubusercontent.com/github/spec-kit/main/extensions/catalog.community.json' \
           "$CATALOG_URL"; do
    printf '%s\n' "$y" | grep -qF -- "url: $p" || { printf '       no catalog: %s\n' "$p"; return 1; }
  done
  [ "$(printf '%s\n' "$y" | grep -c '^  - name:')" = 3 ] || { echo '       expected three catalogs'; return 1; }
  printf '%s\n' "$y" | awk '/name: community/{c=1} c && /install_allowed:/{print; exit}' | grep -qF 'false' \
    || { echo '       community catalog must be discovery-only'; return 1; }
  printf '%s\n' "$y" | awk '/name: superpowers/{c=1} c && /install_allowed:/{print; exit}' | grep -qF 'true' \
    || { echo '       superpowers catalog must allow installs'; return 1; }
}

# The release lives in a public repo: Spec Kit downloads it without a token, so
# the docs must not send a GH_TOKEN or ask for ~/.specify/auth.json setup.
docs_install_without_auth() {
  local f
  for f in "$USK" "$PLUGIN_DIR/README.md"; do
    ! grep -qF '~/.specify/auth.json' "$f" || { printf '       still auth.json: %s\n' "${f#"$PLUGIN_DIR"/}"; return 1; }
    ! grep -F 'specify extension ' "$f" | grep -qF 'GH_TOKEN' \
      || { printf '       install still sends GH_TOKEN: %s\n' "${f#"$PLUGIN_DIR"/}"; return 1; }
  done
}

check "speckit-extension: version follows plugin.json"              extension_version_follows_the_plugin
check "using-spec-kit and README: install needs no token"         docs_install_without_auth
check "build-speckit-extension: extension.yml at the zip root"      build_puts_the_extension_at_the_zip_root
check "build-speckit-extension: refuses a version mismatch"         build_refuses_a_version_mismatch
check "build-speckit-extension: the same sources zip to the same bytes" build_is_reproducible
check "speckit-catalog.json: sha256 is the built zip's"              catalog_sha256_matches_the_build
check "build-speckit-extension: refuses a stale catalog until --update-catalog" build_refuses_a_stale_catalog_until_updated
check "CI: release job publishes superpowers-v<version> from main"  release_job_publishes_on_main_only
check "using-spec-kit and README: install and update from the catalog" docs_install_from_the_catalog
check "speckit-catalog.json: names the plugin version and its zip"    catalog_follows_the_plugin
check "speckit-catalog.json: lives outside the extension zip"         catalog_lives_outside_the_extension
check "speckit-extension-catalogs.yml: keeps Spec Kit's catalogs"     catalogs_yml_keeps_the_defaults

# --- routing: brainstorming and using-superpowers -----------------------------
# Each hook is pinned to the section it modifies: a clause moved to the end of the
# file would still grep, but the agent reads the paragraph it is standing on.
BRAIN="$PLUGIN_DIR/skills/brainstorming/SKILL.md"
USING="$PLUGIN_DIR/skills/using-superpowers/SKILL.md"
section() { awk -v a="$2" -v b="$3" 'index($0, a) == 1 { on = 1 } on && index($0, b) == 1 && index($0, a) != 1 { exit } on' "$1"; }

size_the_work_routes_spec_kit_repos() {
  local s; s="$(section "$BRAIN" '## Size the Work' '<HARD-GATE>')"
  printf '%s' "$s" | grep -qF '**Spec Kit repos.**' || { echo '       no Spec Kit paragraph'; return 1; }
  printf '%s' "$s" | grep -qF 'bash ../using-spec-kit/scripts/speckit-detect' || { echo '       not gated on speckit-detect'; return 1; }
  printf '%s' "$s" | grep -qF 'invoke superpowers:using-spec-kit' || { echo '       no hand-off'; return 1; }
  printf '%s' "$s" | tr '\n' ' ' | tr -s ' ' | grep -qF 'In a Spec Kit repo, read [references/spec-kit.md](references/spec-kit.md) and follow it instead.' || { echo '       no upgrade clarification'; return 1; }
}
# The Spec Kit routing details live in brainstorming's references/spec-kit.md; the
# Spec Kit paragraph (read at sizing) and the step-up paragraph (read when a small
# change grows) each point at it.
BRAIN_SPEC_KIT="$PLUGIN_DIR/skills/brainstorming/references/spec-kit.md"
brain_points_at_spec_kit() {
  local s; s="$(section "$BRAIN" '## Size the Work' '<HARD-GATE>')"
  printf '%s' "$s" | awk '/^\*\*Spec Kit repos\.\*\*/' | grep -qF 'read [references/spec-kit.md](references/spec-kit.md)' \
    || { echo '       the Spec Kit paragraph does not point at references/spec-kit.md'; return 1; }
  printf '%s' "$s" | awk '/^If it grows mid-task/{p=1} p && /^$/{exit} p' | tr '\n' ' ' | tr -s ' ' | grep -qF 'read [references/spec-kit.md](references/spec-kit.md)' \
    || { echo '       the step-up paragraph does not point at references/spec-kit.md'; return 1; }
}
hard_gate_names_the_spec_kit_stage() {
  section "$BRAIN" '<HARD-GATE>' '</HARD-GATE>' | grep -qF 'A project in a Spec Kit repo'
}
terminal_state_names_using_spec_kit() {
  grep -F '**Terminal states are size-bound.**' "$BRAIN" | grep -qF 'superpowers:using-spec-kit'
}
# v7.0.1's ordered list ends at writing-plans; in a Spec Kit project, steps 2–4
# (the design doc, its approval, the plan) are using-spec-kit's.
ordered_list_names_the_spec_kit_exception() {
  section "$BRAIN" '## First: What Do You Actually Know?' '## Look Before You Ask' | tr '\n' ' ' | tr -s ' ' |
    grep -qF "In a Spec Kit project, steps 2–4 are superpowers:using-spec-kit's"
}
# The approaches are laid out before sizing, so they run in Spec Kit repos too;
# the pick and its trade-offs are /speckit-plan's input, so plan.md records them.
spec_kit_project_carries_the_approach() {
  tr '\n' ' ' < "$BRAIN_SPEC_KIT" | tr -s ' ' |
    grep -qF 'passing on the approach they picked and its trade-offs as input for `/speckit-plan`' &&
    brain_points_at_spec_kit
}
# A small change that steps up in a Spec Kit repo leaves nothing orphaned: its open
# descendants (tasks, then features) close as superseded before its epic does,
# matching using-spec-kit's supersede paragraph.
spec_kit_step_up_closes_descendants_first() {
  local s; s="$(tr '\n' ' ' < "$BRAIN_SPEC_KIT" | tr -s ' ')"
  printf '%s' "$s" | grep -qF 'Quick tasks, small changes and spikes stay superpowers-native in a Spec Kit repo too.' \
    || { echo '       quick tasks, small changes and spikes are not kept native'; return 1; }
  brain_points_at_spec_kit || return 1
  printf '%s' "$s" | grep -qF 'close the small change'"'"'s open descendants, tasks first, then features, each with `br close <id> --reason="superseded by <new-epic-id>"`, then the small epic the same way. They are the beads whose id starts with `<small-epic-id>.`' \
    || { echo '       the step-up does not close open descendants (tasks, then features) before the epic'; return 1; }
}
using_superpowers_mentions_spec_kit() {
  section "$USING" '## Skill Priority' '## Red Flags' | grep -qF 'superpowers:using-spec-kit'
}

# A project sized without running speckit-detect went straight into "A Project" and
# stored the spec in a pre-filed epic. Detection is therefore named where the agent
# stands: the sizing table's project row, a gate opening "A Project" itself (before
# step 1, even when the epic already exists), the ordered list, and a red flag.
size_table_routes_spec_kit_projects() {
  section "$BRAIN" '## Size the Work' '<HARD-GATE>' | grep -F '| A project |' | grep -qF 'superpowers:using-spec-kit'
}
a_project_opens_with_the_spec_kit_gate() {
  local s gate; s="$(section "$BRAIN" '## A Project' '**Terminal states are size-bound.**')"
  gate="$(printf '%s\n' "$s" | awk '/^1\. /{exit} 1' | grep -F '**Spec Kit gate.**')" || { echo '       no gate before step 1'; return 1; }
  for want in 'bash ../using-spec-kit/scripts/speckit-detect' 'superpowers:using-spec-kit' 'even when the epic already exists'; do
    printf '%s' "$gate" | grep -qF -- "$want" || { printf '       gate lacks: %s\n' "$want"; return 1; }
  done
}
ordered_list_says_when_to_detect() {
  section "$BRAIN" '## First: What Do You Actually Know?' '## Look Before You Ask' | tr '\n' ' ' | tr -s ' ' |
    grep -qF 'You find out by running `speckit-detect` when you size the work'
}
red_flag_store_spec_in_epic() {
  section "$BRAIN" '## Red Flags' '## A Project' | grep -qF "\"It's a project, so I'll store the spec in the epic\""
}
# The import always creates its own epic, so a pre-filed epic that was brainstormed
# is superseded once the import's epic is active, like a small change that stepped up.
spec_kit_supersedes_a_pre_filed_epic() {
  tr '\n' ' ' < "$BRAIN_SPEC_KIT" | tr -s ' ' | grep -qF 'An epic that already existed when you started — one filed ahead of the brainstorm — is superseded the same way'
}

check "brainstorming: Size the Work routes Spec Kit repos, gated on speckit-detect" size_the_work_routes_spec_kit_repos
check "brainstorming: the sizing table routes a Spec Kit project"                 size_table_routes_spec_kit_projects
check "brainstorming: A Project opens with the Spec Kit gate"                     a_project_opens_with_the_spec_kit_gate
check "brainstorming: the ordered list says when speckit-detect runs"            ordered_list_says_when_to_detect
check "brainstorming: red flag for storing a project spec without detecting"     red_flag_store_spec_in_epic
check "brainstorming: a Spec Kit import supersedes a pre-filed epic"             spec_kit_supersedes_a_pre_filed_epic
check "brainstorming: the HARD-GATE names the Spec Kit project stage"            hard_gate_names_the_spec_kit_stage
check "brainstorming: the project terminal state names using-spec-kit"           terminal_state_names_using_spec_kit
check "brainstorming: the ordered list hands steps 2–4 to using-spec-kit"        ordered_list_names_the_spec_kit_exception
check "brainstorming: a Spec Kit project carries the approach to /speckit-plan"  spec_kit_project_carries_the_approach
check "brainstorming: a Spec Kit step-up closes open descendants before the epic" spec_kit_step_up_closes_descendants_first
check "using-superpowers: Skill Priority mentions using-spec-kit"                 using_superpowers_mentions_spec_kit

# --- the converge loop in both executors --------------------------------------
# The loop text lives once, in using-spec-kit/references/converge.md. Each executor
# points to it directly before the Final Review — the step it gates — so an agent
# on that step reads it; a repo without Spec Kit reads straight past the pointer.
CONVERGE_MD="$PLUGIN_DIR/skills/using-spec-kit/references/converge.md"
CONVERGE_LINK='[../using-spec-kit/references/converge.md](../using-spec-kit/references/converge.md)'
executor_points_to_converge() {
  local f="$PLUGIN_DIR/skills/$1/SKILL.md" tl fr ln
  tl="$(grep -nF '## The Task Loop' "$f" | cut -d: -f1)"
  fr="$(grep -nxF '## Final Review' "$f" | cut -d: -f1)"
  ln="$(grep -nF "$CONVERGE_LINK" "$f" | head -1 | cut -d: -f1)"
  [ -n "$tl" ] && [ -n "$fr" ] || { echo '       heading missing'; return 1; }
  [ -n "$ln" ] || { echo '       no pointer to converge.md'; return 1; }
  [ "$ln" -gt "$tl" ] && [ "$ln" -lt "$fr" ] || { echo '       pointer not between the task loop and the Final Review'; return 1; }
  # No other "## " heading between the pointer's section and the Final Review.
  [ "$(sed -n "$((ln + 1)),$((fr - 1))p" "$f" | grep -c '^## ')" = 0 ] || { echo '       not adjacent'; return 1; }
  sed -n "1,$((ln - 1))p" "$f" | grep -qxF '## Spec Kit: converge before the Final Review' \
    || { echo '       pointer is not under the converge heading'; return 1; }
}
converge_md_holds_the_loop() {
  local s want
  [ -f "$CONVERGE_MD" ] || { echo '       converge.md missing'; return 1; }
  s="$(cat "$CONVERGE_MD")"
  for want in 'bash ../using-spec-kit/scripts/speckit-detect' '/speckit-converge' \
              'bash ../using-spec-kit/scripts/speckit-import' 'At most 3 convergence rounds' \
              'spec.md' 'plan.md'; do
    printf '%s' "$s" | grep -qF -- "$want" || { printf '       missing: %s\n' "$want"; return 1; }
  done
  # Read from references/, the loop's script paths and its Final Review are the executor's.
  printf '%s' "$s" | tr '\n' ' ' | tr -s ' ' | grep -qF "relative to the executing skill's directory" \
    || { echo '       script paths not tied to the executing skill'; return 1; }
  ! printf '%s' "$s" | grep -qF 'Final Review below' || { echo '       "Final Review below" has no referent here'; return 1; }
  printf '%s' "$s" | grep -qF "executor's Final Review" || { echo '       Final Review not tied to the executor'; return 1; }
}

converge_section() { cat "$CONVERGE_MD" 2>/dev/null; }
# The loop runs in a worktree, which lacks the gitignored .specify/feature.json
# that /speckit-converge needs; a standalone epic in a Spec Kit repo skips it.
converge_loop_works_in_a_worktree() {
  local s want
  s="$(converge_section | tr '\n' ' ' | tr -s ' ')"
  for want in "The epic's external ref starts with \`speckit:\`" \
              'jq -cn --arg fd "<feature-dir>" '"'"'{feature_directory: $fd}'"'"' > .specify/feature.json' \
              "grep -c '^## Phase [0-9]*: Convergence' <feature-dir>/tasks.md" \
              'at most 3 Convergence phases are imported and executed' \
              'do not import it' \
              'stands in for `/speckit-implement`' \
              'with the repository root as the working directory'; do
    printf '%s' "$s" | grep -qF -- "$want" || { printf '       missing: %s\n' "$want"; return 1; }
  done
}

check "subagent-driven-development: converge pointer gates the Final Review" executor_points_to_converge subagent-driven-development
check "executing-plans: converge pointer gates the Final Review"             executor_points_to_converge executing-plans
check "converge.md holds the loop"                                           converge_md_holds_the_loop
check "converge loop works in a worktree"                                    converge_loop_works_in_a_worktree

# The reviewer's spec.md and plan.md hand-off must survive a compaction between the
# converge loop and the Final Review: converge.md is read before the loop, so each
# executor's own final-review.md states it too, identically.
FR_SPEC_KIT_RULE='In Spec Kit mode (the epic'"'"'s external ref starts with `speckit:`), also give the reviewer `<feature-dir>/spec.md` and `<feature-dir>/plan.md` as the requirements the branch must meet.'
final_review_hands_the_reviewer_spec_and_plan() {
  local sk f
  for sk in subagent-driven-development executing-plans; do
    f="$PLUGIN_DIR/skills/$sk/references/final-review.md"
    tr '\n' ' ' < "$f" | tr -s ' ' | grep -qF -- "$FR_SPEC_KIT_RULE" \
      || { printf '       %s/references/final-review.md lacks the Spec Kit reviewer rule\n' "$sk"; return 1; }
  done
}
check "both executors' final-review.md hand the reviewer spec.md and plan.md" final_review_hands_the_reviewer_spec_and_plan

# --- working directory and command names ----------------------------------------
# speckit-detect resolves the repo from the cwd: run from the skill directory it
# is a silent false negative, so no prose may say to run it from there.
brainstorming_runs_detect_from_the_repo_root() {
  local s; s="$(section "$BRAIN" '## Size the Work' '<HARD-GATE>' | tr '\n' ' ' | tr -s ' ')"
  printf '%s' "$s" | grep -qF 'with the repository root as the working directory' || { echo '       no repo-root cwd'; return 1; }
  ! printf '%s' "$s" | grep -qF "speckit-detect\` from this skill's directory" || { echo '       still runs from the skill dir'; return 1; }
}
using_spec_kit_runs_detect_from_the_repo_root() {
  ! grep -qF "speckit-detect\` from this skill's directory" "$USK" || { echo '       still runs from the skill dir'; return 1; }
  section "$USK" '## When this applies' '## 1.' | tr '\n' ' ' | tr -s ' ' | grep -qF 'with the repository root as the working directory'
}
# Under Claude Code, Spec Kit installs the extension command as a skill whose
# dots become hyphens; the dotted form is only its Spec Kit id.
hand_off_command_uses_the_claude_name() {
  local f
  for f in "$USK" "$PLUGIN_DIR/README.md"; do
    grep -qF '/speckit-superpowers-execute' "$f" || { printf '       no /speckit-superpowers-execute: %s\n' "${f#"$PLUGIN_DIR"/}"; return 1; }
    ! grep -qF '/speckit.superpowers.execute' "$f" || { printf '       dotted slash command: %s\n' "${f#"$PLUGIN_DIR"/}"; return 1; }
    [ "$(grep -oF 'speckit.superpowers.execute' "$f" | wc -l | tr -d ' ')" = 1 ] || { printf '       Spec Kit id not named exactly once: %s\n' "${f#"$PLUGIN_DIR"/}"; return 1; }
  done
  sed -n 3p "$USK" | grep -qF '/speckit-superpowers-execute' || { echo '       description'; return 1; }
}
# using-git-worktrees still makes a worktree from the main checkout; the loop
# restores the gitignored feature.json there.
hand_off_does_not_promise_the_speckit_branch() {
  local s; s="$(section "$USK" '## 3. Hand off' '## Setup' | tr '\n' ' ' | tr -s ' ')"
  ! printf '%s' "$s" | grep -qF 'uses that branch as it finds it' || { echo '       stale branch promise'; return 1; }
  printf '%s' "$s" | grep -qF '.specify/feature.json' || { echo '       feature.json not mentioned'; return 1; }
}

check "brainstorming: speckit-detect runs with the repo root as cwd"      brainstorming_runs_detect_from_the_repo_root
check "using-spec-kit: speckit-detect runs with the repo root as cwd"     using_spec_kit_runs_detect_from_the_repo_root
check "using-spec-kit and README: /speckit-superpowers-execute"           hand_off_command_uses_the_claude_name
check "using-spec-kit: hand-off says the worktree gets feature.json back" hand_off_does_not_promise_the_speckit_branch

# --- docs and provenance ------------------------------------------------------
UPSTREAM_JSON="$PLUGIN_DIR/.upstream.json"
readme_documents_spec_kit_mode() {
  grep -qxF '## Spec Kit mode (optional)' "$PLUGIN_DIR/README.md" &&
    grep -qF 'superpowers:using-spec-kit' "$PLUGIN_DIR/README.md"
}
# scripts/superpowers-upstream.sh flags any divergent file without a recorded
# reason; it needs the network, so the suite checks the manifest side directly.
every_spec_kit_file_has_a_reason() {
  local f
  for f in skills/using-spec-kit/SKILL.md skills/using-spec-kit/scripts/speckit-detect \
           skills/using-spec-kit/references/converge.md \
           skills/using-spec-kit/scripts/speckit-parse skills/using-spec-kit/scripts/speckit-import \
           skills/using-spec-kit/scripts/speckit-tick; do
    jq -e --arg k "$f" '.divergent[$k] | type == "string" and length > 0' "$UPSTREAM_JSON" > /dev/null \
      || { printf '       no reason for %s\n' "$f"; return 1; }
  done
  for f in skills/brainstorming/SKILL.md skills/brainstorming/references/spec-kit.md skills/using-superpowers/SKILL.md \
           skills/subagent-driven-development/SKILL.md skills/executing-plans/SKILL.md \
           skills/subagent-driven-development/scripts/close-task \
           skills/subagent-driven-development/scripts/close-feature; do
    jq -e --arg k "$f" '.divergent[$k] | contains("Spec Kit")' "$UPSTREAM_JSON" > /dev/null \
      || { printf '       reason for %s does not mention Spec Kit\n' "$f"; return 1; }
  done
}
descriptions_stay_in_sync() {
  local d
  d="$(jq -r .description "$PLUGIN_DIR/.claude-plugin/plugin.json")"
  printf '%s' "$d" | grep -qF 'Spec Kit' || { echo '       plugin.json'; return 1; }
  [ "$(jq -r '.plugins[] | select(.name == "superpowers") | .description' "$REPO_ROOT/.claude-plugin/marketplace.json")" = "$d" ] \
    || { echo '       marketplace.json differs'; return 1; }
  grep -F '[`superpowers`]' "$REPO_ROOT/README.md" | grep -qF 'Spec Kit' || { echo '       root README'; return 1; }
}

check "README documents Spec Kit mode"                    readme_documents_spec_kit_mode
check ".upstream.json records every Spec Kit change"     every_spec_kit_file_has_a_reason
check "plugin, marketplace and README descriptions agree" descriptions_stay_in_sync

finish
