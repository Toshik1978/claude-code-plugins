#!/usr/bin/env bash
#
# model-guard: PreToolUse hook that denies agent-chosen dispatches to models nobody approved.
#
# Reads the hook payload on stdin. For Agent/Task it checks tool_input.model; for Workflow it scans
# the script (scriptPath first, else script) for every `model: '<name>'` literal. It is an
# allowlist: a model outside it — Fable, or a tier released after this was written — gets a deny
# decision on stdout telling the agent to use opus; an allowed model or no model exits silently.
#
#   MODEL_GUARD_BASE   the approved families, comma/space separated (default: haiku sonnet opus).
#   MODEL_GUARD_ALLOW  families added on top — the user's opt-in (e.g. fable).
#
# A family matches its version ids only: `opus` matches opus, Opus, claude-opus-5-5,
# claude-opus-4-5-20251101 and opus[1m], but not a variant such as opus-max.
# Without jq, or on input it can't parse, the guard steps aside rather than break every dispatch.

set -u

command -v jq > /dev/null 2>&1 || { echo "model-guard: jq not found, guard disabled" >&2; exit 0; }

input="$(cat)"
tool="$(printf '%s' "$input" | jq -r '.tool_name // empty' 2> /dev/null)" || exit 0

allowed="${MODEL_GUARD_BASE-haiku sonnet opus} ${MODEL_GUARD_ALLOW-}"

# words <list> : one lowercase name per line from a comma/space separated list.
words() { printf '%s' "$1" | tr 'A-Z,' 'a-z ' | tr -s ' ' '\n' | sed '/^$/d'; }

# matches <model> <family> : the model is that family, optionally versioned and context-suffixed.
matches() { printf '%s' "$1" | grep -qiE "^(claude-)?$2(-[0-9][0-9.-]*)?(\\[[^]]*\\])?$"; }

# is_allowed <model> : the model belongs to an approved family.
is_allowed() {
    local a
    for a in $(words "$allowed"); do matches "$1" "$a" && return 0; done
    return 1
}

# family <model> : the model's family name, for the opt-in hint (claude-saga-6-0 -> saga).
family() { printf '%s' "$1" | tr 'A-Z' 'a-z' | sed -E 's/^claude-//; s/\[.*//; s/-[0-9].*//'; }

deny() {
    local reason="model-guard: model \"$1\" is not approved for agent-dispatched work in this session. \
Dispatch on \"opus\" instead (for a judgment task such as a final review, opus is the most capable \
approved model). Do not retry with $1 or an alias of it. Only the user can opt in, by setting \
MODEL_GUARD_ALLOW=$2 in the environment Claude Code starts with or in settings.json \"env\"."
    jq -cn --arg r "$reason" \
        '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
    exit 0
}

case "$tool" in
    Agent|Task)
        models="$(printf '%s' "$input" | jq -r '.tool_input.model // empty | strings')" ;;
    Workflow)
        path="$(printf '%s' "$input" | jq -r '.tool_input.scriptPath // empty')"
        if [ -n "$path" ] && [ -r "$path" ]; then script="$(cat "$path")"
        else script="$(printf '%s' "$input" | jq -r '.tool_input.script // empty')"; fi
        # jq's regex, not grep -o: BSD grep -o (macOS) drops matches after earlier quoted strings.
        models="$(printf '%s' "$script" | jq -Rrs \
            '[scan("[\"\u0027]?model[\"\u0027]?\\s*:\\s*[\"\u0027`]([^\"\u0027`]+)")] | .[][0]')" ;;
    *) exit 0 ;;
esac

while IFS= read -r m; do
    [ -n "$m" ] || continue
    is_allowed "$m" || deny "$m" "$(family "$m")"
done <<< "$models"
exit 0
