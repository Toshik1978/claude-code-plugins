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
#
# Three things the shell does not read as quotes would otherwise swallow the rest of the command
# into one long "quoted" string, and any push after them with it:
# - A comment: an unquoted `#` at the start of a word runs to the end of its line. `# Let's go`
#   holds an apostrophe that opens nothing.
# - A heredoc body: the lines after `<<WORD` up to the line `WORD` are input, not shell syntax, so
#   an apostrophe there (`Don't …`) opens nothing either. Each body line is still cut on its own,
#   because a body fed to a shell (`bash <<EOF`) is commands.
# - A quote still open at the end: the shell would refuse the whole command, so reaching the end
#   inside a quote means this walk misread something. Cut the text again with quotes ignored.
#
# Command substitution runs its own command: `PR_URL=$(gh pr create)` opens a pull request whatever
# the outer word is. Each `$(` and backtick is cut once more from just inside it to its close, as
# extra segments beside the outer ones. The scan for them ignores quoting, so a substitution
# written inside single quotes is judged too: a false prompt at worst, never a missed push.
#
# awk strings here spell a double quote \042 and a single quote \047: this whole program sits
# inside single quotes in the shell.
split='
function strip(w,   o, k, ch) { o = ""
  for (k = 1; k <= length(w); k++) { ch = substr(w, k, 1); if (ch != "\042" && ch != "\047" && ch != "\\") o = o ch }
  return o }
function cut(t, stop, nq,   n, i, c, q, seg, depth, hq, hdash, hn, hd, body, j, line, d, k, w, dash, p) {
  n = length(t); q = ""; seg = ""; depth = 0; hn = 0; hd = 1; body = 0
  for (i = 1; i <= n; i++) {
    if (body) {
      j = index(substr(t, i), "\n"); line = j ? substr(t, i, j - 1) : substr(t, i)
      i += length(line)
      d = line; if (hdash[hd]) sub(/^\t+/, "", d)
      if (d == hq[hd]) { if (++hd > hn) body = 0; continue }
      cut(line, "", 0); continue }
    c = substr(t, i, 1)
    if (q != "\047" && c == "\\") { c = substr(t, ++i, 1)
                                    if (c == "\n") continue   # a line continuation joins to nothing
                                    seg = seg "\\" }
    else if (q == "") {
      if (stop == "`" && c == "`") break
      if (stop == ")" && c == "(") depth++
      if (stop == ")" && c == ")") { if (depth == 0) break; depth-- }
      if (!nq && (c == "\042" || c == "\047")) q = c
      else if (c == "#" && (seg == "" || substr(seg, length(seg), 1) ~ /[ \t(]/)) {
        j = index(substr(t, i), "\n"); if (!j) break; i += j - 2; continue }
      else if (c == "<" && substr(t, i, 2) == "<<" && substr(t, i + 2, 1) != "<") {
        k = i + 2; dash = 0; if (substr(t, k, 1) == "-") { dash = 1; k++ }
        while (substr(t, k, 1) ~ /[ \t]/) k++
        w = ""; while (k <= n && substr(t, k, 1) !~ /[ \t\n;&|<>()]/) w = w substr(t, k++, 1)
        w = strip(w); if (w != "") { hq[++hn] = w; hdash[hn] = dash }
        seg = seg "<<"; i++; continue }
      else if (index(";&|\n", c)) { print seg; seg = ""; if (c == "\n" && hd <= hn) body = 1; continue } }
    else if (c == q) q = ""
    if (c == "\n") c = " "   # quoted, or it would have been a cut: one segment, one line
    seg = seg c }
  print seg
  if (q != "" && stop == "" && !nq) cut(t, "", 1) }
{ s = s sep $0; sep = "\n" }
END { cut(s, "", 0)
      t = s; ticks = 0
      while ((p = match(t, /\$\(|`/)) > 0) {
        t = substr(t, p + RLENGTH)
        if (RLENGTH == 2) cut(t, ")", 0)
        else if (ticks++ % 2 == 0) cut(t, "`", 0) } }'

# Quoting and escaping are how a token is SPELLED, not what it says: `\git`, `"git"`, `gi\t` and
# `git pu"sh"` all reach git and push, while a matcher comparing bare words sees strings that equal
# neither. Strip the spelling once: drop an unescaped " or ', drop a backslash outside single
# quotes, and keep the character it protected as itself.
#
# A space inside a quoted assignment (`GIT_SSH_COMMAND="ssh -i key" git push`) is printed as `_`, so
# the assignment stays one word for [norm] to strip. w holds the current word as typed, a quote
# included, because only an unquoted `NAME=` assigns: `eval "A=1 git push"` keeps its spaces.
#
# This runs AFTER [split], which needs the quotes to know where a segment ends, and before [norm],
# which needs the wrapper and the path already bare to strip them.
unquote='{ out = ""; q = ""; w = ""
           for (i = 1; i <= length($0); i++) { c = substr($0, i, 1); lit = (q != "")
             if (q != "\047" && c == "\\") { c = substr($0, ++i, 1); if (c == "") continue; lit = 1 }
             else if (q == "") { if (c == "\042" || c == "\047") { q = c; w = w c; continue } }
             else if (c == q) { q = ""; continue }
             if (c ~ /[ \t]/) { if (!lit) w = ""
                                else if (w ~ /^[({]*[A-Za-z_][A-Za-z0-9_]*=/) c = "_" }
             else w = w (lit ? "\042" : c)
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
# The options that take the next word as their value are listed (`nice -n 5`, `timeout -k 5`,
# `env -u VAR`, `xargs -I {}`); any other option stands alone (`env -i`, `xargs -n1`). sudo has its
# own list: its `-n`, `-k`, `-s` and `-P` take no value, and reading `git` as one would hide the push.
#
# `mise exec` (alias `x`) runs what follows its first `--`; before that come its options and
# `tool@version` words. Its `-c` is a nested shell instead, so [mise_word] does not match `-c` or
# `--command`: a `--` inside that string must not be taken for mise's own.
#
# `sh -c` is NOT a wrapper here: its argument is text, not the rest of the command line, so the hook
# judges that text on its own terms.
sp='[[:space:]]+'
arg='[^[:space:]]+'
wrap_opt="-[nksuCIPLd]$sp$arg|--(signal|kill-after|adjustment|unset|chdir|max-args|max-procs|max-lines|max-chars|delimiter|arg-file)$sp$arg|-$arg|[0-9][0-9.]*[smhd]?"
sudo_opt="-[AbEeHiKknPSs]*[CDghpRrTtUu]$sp$arg|--(user|group|host|prompt|chdir|chroot|close-from|command-timeout|other-user|role|type)$sp$arg|-$arg"
mise_glob="-[CEj]$sp$arg|--(cd|env|jobs)$sp$arg|-$arg"
mise_word='[^-[:space:]][^[:space:]]*|-[CEj][^[:space:]]*|-[^-c[:space:]]+|--[^c[:space:]][^[:space:]]*|--c[^o[:space:]][^[:space:]]*'
wrapper="([^[:space:]]*/)?((env|command|exec|nice|timeout|time|nohup|xargs)($sp($wrap_opt))*|sudo($sp($sudo_opt))*|mise($sp($mise_glob))*$sp(exec|x)($sp($mise_word))*$sp--)"
norm="s/^[[:space:]]+//; s#^([({][[:space:]]*|((!|if|then|do|else|elif|while|until|eval)|[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*|$wrapper)$sp)*##; "'s#[[:space:]]*[)}]+[[:space:]]*$##; s#^([^[:space:]]*/)([^[:space:]]+)#\2#'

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
