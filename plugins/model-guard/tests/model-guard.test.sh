#!/usr/bin/env bash
#
# Behaviour suite for model-guard's PreToolUse hook (scripts/guard.sh).
#
# The hook is a pure function — hook JSON on stdin, a deny decision (or nothing) on stdout — so the
# tests pipe crafted payloads straight into it. Every check runs with MODEL_GUARD_ALLOW and
# MODEL_GUARD_BASE unset unless it sets them itself, so a developer's own opt-in can't leak in.

set -u

TEST_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$TEST_DIR/../../.." && pwd)"
. "$REPO_ROOT/tests/helpers.sh"

GUARD="$REPO_ROOT/plugins/model-guard/scripts/guard.sh"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
unset MODEL_GUARD_ALLOW MODEL_GUARD_BASE

# run <payload-json> [VAR=value...] : feed the payload to the guard, capture stdout in $WORK/out.
run() {
    local payload="$1"; shift
    printf '%s' "$payload" | env "$@" "$GUARD" > "$WORK/out" 2> "$WORK/err"
}
denied() { run "$@" && jq -e '.hookSpecificOutput.permissionDecision == "deny"' "$WORK/out" > /dev/null; }
passed() { run "$@" && [ ! -s "$WORK/out" ]; }
reason_has() { jq -r '.hookSpecificOutput.permissionDecisionReason' "$WORK/out" | grep -q -- "$1"; }

agent() { jq -cn --arg m "$1" '{hook_event_name:"PreToolUse",tool_name:"Agent",tool_input:{description:"Final review",prompt:"review it",model:$m}}'; }
workflow() { jq -cn --arg s "$1" '{hook_event_name:"PreToolUse",tool_name:"Workflow",tool_input:{script:$s}}'; }

echo "Agent dispatches"
check     "denies model fable"                     denied "$(agent fable)"
check     "denies the full id claude-fable-5-1"    denied "$(agent claude-fable-5-1)"
check     "denies a context-suffixed fable[1m]"    denied "$(agent 'fable[1m]')"
check     "denies regardless of case"              denied "$(agent Fable)"
check     "the reason points at opus"              reason_has '"opus"'
check     "the reason names the opt-in"            reason_has MODEL_GUARD_ALLOW
check     "allows opus"                            passed "$(agent opus)"
check     "allows sonnet"                          passed "$(agent claude-sonnet-5-5)"
check     "allows a dispatch with no model"        passed '{"tool_name":"Agent","tool_input":{"prompt":"x"}}'
check     "the legacy Task tool is guarded too"    denied '{"tool_name":"Task","tool_input":{"prompt":"x","model":"fable"}}'
check_not "a prompt that merely mentions fable passes" \
          denied '{"tool_name":"Agent","tool_input":{"prompt":"use \"model\": \"fable\" here","model":"opus"}}'
check     "other tools pass"                       passed '{"tool_name":"Bash","tool_input":{"command":"echo fable"}}'

echo "Unknown models are denied by default (allowlist)"
check     "denies a future tier under a new name"  denied "$(agent saga)"
check     "denies its full id"                     denied "$(agent claude-saga-6-0)"
check     "the opt-in hint names its family"       reason_has "MODEL_GUARD_ALLOW=saga"
check     "denies a premium variant of an allowed family" denied "$(agent opus-max)"
check     "allows a versioned opus id"             passed "$(agent claude-opus-5-5)"
check     "allows a dated id"                      passed "$(agent claude-haiku-4-5-20251001)"
check     "allows opus[1m]"                        passed "$(agent 'opus[1m]')"
check     "allows haiku"                           passed "$(agent haiku)"

echo "Opt-in and base list"
check     "MODEL_GUARD_ALLOW=fable allows it"      passed "$(agent fable)" MODEL_GUARD_ALLOW=fable
check     "the opt-in adds to the base list"       passed "$(agent opus)" MODEL_GUARD_ALLOW=fable
check     "the opt-in takes a list"                passed "$(agent saga)" "MODEL_GUARD_ALLOW=fable, saga"
check     "an unrelated opt-in still denies"       denied "$(agent fable)" MODEL_GUARD_ALLOW=saga
check     "MODEL_GUARD_BASE replaces the base"     denied "$(agent opus)" "MODEL_GUARD_BASE=haiku sonnet"
check     "a replaced base still allows its own"   passed "$(agent sonnet)" "MODEL_GUARD_BASE=haiku sonnet"

echo "Workflow scripts"
# Built outside "$(...)": bash 3.2 (macOS) brace-expands {a, b} inside a quoted command substitution.
wf_fable="await agent('review', {label: 'r', model: 'fable'})"
check     "denies agent() with model 'fable'"      denied "$(workflow "$wf_fable")"
check     "a denied model after an allowed one on the same line" \
          denied "$(workflow "agent('a', {model: 'opus'}); agent('b', {model: \`fable\`})")"
check     "denies a double-quoted model"           denied "$(workflow 'agent("x", {"model": "claude-fable-5-1"})')"
check     "allows a script on opus"                passed "$(workflow "await agent('review', {model: 'opus'})")"
check     "allows a script with no model"          passed "$(workflow "await agent('review', {label: 'r'})")"
printf "agent('x', {model: \"fable\"})\n" > "$WORK/wf.js"
check     "reads scriptPath"                       denied "$(jq -cn --arg p "$WORK/wf.js" '{tool_name:"Workflow",tool_input:{scriptPath:$p}}')"
check     "scriptPath wins over script"            denied "$(jq -cn --arg p "$WORK/wf.js" '{tool_name:"Workflow",tool_input:{scriptPath:$p,script:"agent(1,{model:\"opus\"})"}}')"
check     "the workflow opt-in works too"          passed "$(workflow "agent('x', {model: 'fable'})")" MODEL_GUARD_ALLOW=fable

echo "Robustness"
check     "garbage input passes silently"          passed 'not json'
check     "empty input passes silently"            passed ''

finish
