#!/bin/sh
# Sourced by push-guard.sh; never registered as a hook itself.
#
# What lives here is the walker that turns a command line into the commands the shell will run:
# where one command ends and the next begins, how each token is spelled, and what stands in front
# of the command name. The hook judges those commands; it never sees the raw line.
command -v jq >/dev/null 2>&1 || exit 0 # Fail open: without jq the payload cannot be read.

# An operator inside quotes is text, not a command boundary: a commit message that quotes a push
# must not read as one. Walk the command tracking quote state and cut only on an unquoted ; & | or
# newline; each segment keeps its own arguments verbatim.
split='{ s = s sep $0; sep = "\n" }
END { for (i = 1; i <= length(s); i++) { c = substr(s, i, 1)
        if (q != "\047" && c == "\\") { c = substr(s, ++i, 1)
                                        if (c == "\n") continue   # a line continuation joins to nothing
                                        seg = seg "\\" }
        else if (q == "") { if (c == "\042" || c == "\047") q = c
                            else if (index(";&|\n", c)) { print seg; seg = ""; continue } }
        else if (c == q) q = ""
        if (c == "\n") c = " "   # quoted, or it would have been a cut: one segment, one line
        seg = seg c }
      print seg }'

# Quoting and escaping are how a token is SPELLED, not what it says: `\git`, `"git"`, `gi\t` and
# `git pu"sh"` all reach git and push, while a matcher comparing bare words sees strings that equal
# neither. Strip the spelling once: drop an unescaped " or ', drop a backslash outside single
# quotes, and keep the character it protected as itself.
#
# This runs AFTER [split], which needs the quotes to know where a segment ends, and before [norm],
# which needs the wrapper and the path already bare to strip them.
unquote='{ out = ""; q = ""
           for (i = 1; i <= length($0); i++) { c = substr($0, i, 1)
             if (q != "\047" && c == "\\") { c = substr($0, ++i, 1); if (c == "") continue }
             else if (q == "") { if (c == "\042" || c == "\047") { q = c; continue } }
             else if (c == q) { q = ""; continue }
             out = out c }
           print out }'

# Strip what stands between the start of a segment and the command name: leading space, a subshell
# or group opener, the shell keywords that run the next word as a command (`then git push …`),
# VAR=value prefixes, wrappers that hand the rest straight to another command (with their own
# options, and `timeout`'s duration), and any path the binary was reached through. Then drop the
# closer a subshell or group leaves on its last segment: `(git push origin main)` ends in `main)`.
# The prefixes are one repeated alternation rather than a clause each, because a sed `s` fires once
# and `timeout 9 env FOO=1 git push` interleaves three of them.
#
# A wrapper option in `-[nksuCIPLd]` takes the next word as its value (`nice -n 5`, `timeout -k 5`,
# `env -u VAR`, `xargs -I {}`); any other option stands alone (`env -i`, `xargs -n1`).
#
# `sh -c` is NOT a wrapper here: its argument is text, not the rest of the command line, so the hook
# judges that text on its own terms.
norm='s/^[[:space:]]+//; s#^([({][[:space:]]*|((!|if|then|do|else|elif|while|until|eval)|[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*|([^[:space:]]*/)?(sudo|env|command|exec|nice|timeout|time|nohup|xargs)([[:space:]]+(-[nksuCIPLd][[:space:]]+[^[:space:]]+|-[^[:space:]]+|[0-9][0-9.]*[smhd]?))*)[[:space:]]+)*##; s#[[:space:]]*[)}]+[[:space:]]*$##; s#^([^[:space:]]*/)([^[:space:]]+)#\2#'

# Set cmd from the payload on stdin, or leave the hook silently when it carries no command.
# Called plain, not in a substitution: the exit has to reach the hook, not a subshell.
hook_read_command() {
  cmd=$(jq -r '.tool_input.command // empty' 2>/dev/null)
  [ -n "$cmd" ] || exit 0
}

# Cut the command into segments, unquote each token, and normalise each segment to its bare command
# name: the words the shell will run, however they were spelled.
hook_segments() {
  printf '%s\n' "$cmd" | awk "$split" | awk "$unquote" | sed -E "$norm"
}

# Refuse the call outright, [reason] reaching Claude in place of the command's output. A denial holds
# in every permission mode, so it is kept for forms that never need the owner's approval.
hook_deny() {
  jq -nc --arg r "$1" \
    '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
  exit 0
}

# Put the call to the owner as a permission prompt, [reason] shown with it. The act goes ahead only
# if they approve; declining is an ordinary answer, not an error.
hook_ask() {
  jq -nc --arg r "$1" \
    '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"ask",permissionDecisionReason:$r}}'
  exit 0
}
