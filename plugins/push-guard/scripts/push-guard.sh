#!/bin/sh
# PreToolUse hook on Bash: publishing is the owner's call, asked each time.
#
# Every push, tag push included, and opening, readying or merging a pull request raises a permission
# prompt; declining it keeps the work local. A few forms are refused outright, in every permission
# mode, because a safer spelling always does the same job: a force without a lease, and the bulk or
# delete forms.
#
# The owner approves in the prompt, so this must never refuse what it should ask: a refusal takes
# the decision out of the owner's hands.
#
# The hook judges the command's text alone. It never runs git or anything taken from the command,
# so it needs no repository, and a refspec is only ever data.
lib="$(dirname -- "$0")/_lib.sh"
[ -r "$lib" ] || exit 0 # Fail open: dash exits 2 on an unsourceable file, which would block every call.
. "$lib"
hook_read_command

# The SUBCOMMAND, not the word: `git log --grep push` names it and pushes nothing. Walk the tokens
# after `git`, stepping over the options that take a value and over flags, and test the first bare
# word, which is the subcommand wherever `-C dir` or `-c k=v` was threaded in front of it.
# `--dry-run` is deliberately not spared: it still opens a connection to the remote.
#
# The same step that walks past `-c user.name=x` walks past an alias that defines the push, so
# `git -c alias.p=push p` reaches the remote under a name no list can hold. Judge the definition
# instead: an `alias.<name>=` whose expansion names `push`. It is tested only over the options
# before the first bare word, the one place git reads a `-c`; over the whole segment it would also
# read the message of `git commit -m` and catch any commit describing this hook.
#
# Past `push`, each argument is an option, the remote (the first bare word) or a refspec. A leading
# `+` on a refspec forces that ref, and a refspec with an empty source (`:branch`) deletes it.
verdict=$(hook_segments | awk '
  $1 != "git" { next }
  { opt = ""; sub_at = 0
    for (i = 2; i <= NF; i++) {
      if ($i == "-c" || $i == "-C" || $i == "--git-dir" || $i == "--work-tree" || $i == "--namespace") { opt = opt " " $i " " $(i + 1); i++; continue }
      if (substr($i, 1, 1) == "-") { opt = opt " " $i; continue }
      if ($i == "push") sub_at = i
      break }
    if (!sub_at) { if (opt ~ /(^| )-c +alias\.[^= ]+=[^ ]*push/) print "ask"; next }
    remote = ""; force = 0; bulk = 0
    for (j = sub_at + 1; j <= NF; j++) {
      a = $j
      if (a ~ /^--force-with-lease/ || a == "--force-if-includes") continue
      if (a == "--force") { force = 1; continue }
      if (a == "--mirror" || a == "--all" || a == "--delete" || a == "--prune") { bulk = 1; continue }
      if (a == "-o" || a == "--push-option" || a == "--repo" || a == "--receive-pack" || a == "--exec") { j++; continue }
      if (a ~ /^--/) continue
      if (a ~ /^-/) { if (a ~ /f/) force = 1; if (a ~ /d/) bulk = 1; continue }
      if (remote == "") { remote = a; continue }
      if (substr(a, 1, 1) == "+") force = 1
      else if (substr(a, 1, 1) == ":") bulk = 1 }
    if (force) print "deny force"
    else if (bulk) print "deny bulk"
    else print "ask" }')

case "$verdict" in
  (*"deny force"*) hook_deny 'A force push needs a lease: use `git push --force-with-lease`, which refuses to overwrite a branch that moved since you last fetched it. A `+refspec` is a force too.' ;;
  (*"deny bulk"*) hook_deny '`--mirror`, `--all`, `--delete`, `--prune`, `-d` and `:branch` push or delete refs in bulk. Push the one branch you mean, by name.' ;;
esac

# Opening, readying or merging a pull request publishes too. `gh` takes its own options in front of
# the command (`gh -R owner/repo pr create` is the ordinary spelling), which shifts every position,
# so walk to the first two bare words instead of reading $2 and $3.
pr=$(hook_segments | awk '
  $1 != "gh" { next }
  { w = ""; n = 0
    for (i = 2; i <= NF && n < 2; i++) {
      if ($i == "-R" || $i == "--repo" || $i == "--hostname") { i++; continue }
      if (substr($i, 1, 1) == "-") { continue }
      w = w " " $i; n++ }
    if (w == " pr create" || w == " pr new" || w == " pr merge" || w == " pr ready") { print } }')

case "$verdict" in
  (*ask*) hook_ask 'Publishing to the remote. Approve to push; decline to keep working locally.' ;;
esac
[ -n "$pr" ] && hook_ask 'Opening, readying or merging a pull request. Approve to go ahead; decline to leave it as it is.'

# A nested shell is opaque to a text match: `sh -c "git push origin main"` is one argument to `sh`,
# and nothing short of a parser can say which of the words inside it will run. So the class is put
# to the owner on the words alone; the false prompts that buys (a grep or a commit message run
# through `sh -c` that merely mentions them) are the price of closing a spelling that would
# otherwise reach the remote unasked.
#
# `c` is matched anywhere in the flag bundle, not only at its end: `sh -cx`, `bash -cex` and
# `bash -xc` each take the next argument as a script. `mise exec -c` runs its string through a shell too.
nested=$(hook_segments | awk '
  (/^(sh|bash|zsh)([[:space:]]+-[^[:space:]]+)*[[:space:]]+-[a-z]*c[a-z]*([[:space:]]|$)/ ||
   /^mise[[:space:]]+(.*[[:space:]])?(exec|x)[[:space:]]+(.*[[:space:]])?(-[a-z]*c|--command)/) &&
    ((/git/ && /push/) || (/gh/ && /pr/)) { print }')
[ -n "$nested" ] || exit 0
hook_ask 'A nested shell (`sh -c`/`bash -c`/`zsh -c`/`mise exec -c`) whose text names git and push, or gh and pr: a hook cannot tell which words inside it will run, so this asks rather than judging. Check the command before approving.'
