#!/usr/bin/env bash
#
# Behaviour suite for push-guard's PreToolUse hook (scripts/push-guard.sh).
#
# The hook is a pure function of the command text: a payload on stdin, a permission decision (or
# nothing) on stdout. It never reads the repository, so no repository is needed here. Each row feeds
# one command through the hook, run through its own shebang, and compares the decision; "allow"
# means the hook printed nothing.

set -u

TEST_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$TEST_DIR/../../.." && pwd)"
. "$REPO_ROOT/tests/helpers.sh"

HOOK="$REPO_ROOT/plugins/push-guard/scripts/push-guard.sh"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# payload <cmd> : a Bash PreToolUse payload carrying the command.
payload() { jq -nc --arg c "$1" '{tool_name:"Bash",tool_input:{command:$c}}'; }

# decide <payload-json> : run the hook on a raw payload, stdout to $WORK/out.
decide() { printf '%s' "$1" | "$HOOK" > "$WORK/out" 2> "$WORK/err"; }

# verdict_of <payload-json> : allow | ask | deny
verdict_of() {
    decide "$1" || { echo "exit:$?"; return; }
    if [ -s "$WORK/out" ]; then jq -r '.hookSpecificOutput.permissionDecision' "$WORK/out"; else echo allow; fi
}

# is <expected> <cmd>
is() { [ "$(verdict_of "$(payload "$2")")" = "$1" ]; }

# row <expected> <cmd> : one check named after the command.
row() { check "$2 -> $1" is "$1" "$2"; }

reason_has() { jq -r '.hookSpecificOutput.permissionDecisionReason' "$WORK/out" | grep -qF -- "$1"; }

echo "Not a publish"
row allow 'git status'
row allow 'git log --grep push'
row allow 'git commit -m "push to main later"'
row allow 'grep -r "git push" docs'
row allow 'gh pr view 3'
row allow 'gh pr list'

echo "Pushes, tags and pull requests ask"
row ask 'git push'
row ask 'git push origin feat/x'
row ask 'git push -u origin feat/x'
row ask 'git push origin HEAD'
row ask 'git push origin @'
row ask 'git push --force-with-lease origin feat/x'
row ask 'git push --force-with-lease=feat/x:abc123 origin feat/x'
row ask 'git push --force-if-includes --force-with-lease origin feat/x'
row ask 'git -C . push origin feat/x'
row ask 'git -c user.name=x push origin feat/x'
row ask 'git push origin v1.0.0'
row ask 'git push origin refs/tags/v1.0.0'
row ask 'git push --tags'
row ask 'git push origin main'
row ask 'git push origin HEAD:main'
row ask 'git push origin feat/x:main'
row ask 'git push origin refs/heads/main'
row ask 'git push origin feat/x:refs/heads/main'
row ask 'git push origin HEAD:heads/main'
row ask 'git push origin refs/tags/v1.0.0:refs/heads/main'
row ask 'git push origin v1.0.0:main'
row ask 'git push origin v1.0.0:refs/tags/v1.0.1'
row ask 'git push --dry-run origin feat/x'
row ask 'git push -o ci.skip origin feat/x'
row ask 'gh pr create --fill'
row ask 'gh pr ready 5'
row ask 'gh -R owner/repo pr merge 5 --rebase --delete-branch'
row ask 'git -c alias.p=push p origin feat/x'

echo "Nested shells ask on the words alone"
row ask 'sh -c "git push origin feat/x"'
row ask 'bash -xc "gh pr create --fill"'
row ask 'zsh -c "git push"'

echo "Wrappers and shell syntax do not hide a push"
row ask 'timeout 120 git push origin main'
row ask 'timeout -k 5 2m git push origin main'
row ask 'nohup git push origin main'
row ask 'env -i git push origin main'
row ask 'GIT_TRACE=1 git push origin main'
row ask 'nice -n 5 git push origin main'
row ask '/usr/bin/git push origin main'
row ask '\git push origin main'
row ask 'git pu"sh" origin main'
row ask '(git push origin main)'
row ask '{ git push origin main; }'
row ask '(cd . && git push origin main)'
row ask 'if true; then git push origin main; fi'
row ask 'eval git push origin main'
row ask '! git push origin main'
row ask 'echo main | xargs git push origin'
row ask 'echo x | xargs -n1 git push'
row ask 'git status; git push'
row ask 'cd sub/repo && git push -u origin HEAD'
row ask 'git -C sub/repo push'
row ask 'git -C sub -C repo push'
row ask "cd /tmp/elsewhere && git push"

echo "Force without a lease, and bulk or delete forms, are refused"
row deny 'git push --force origin feat/x'
row deny 'git push -f'
row deny 'git push -fu origin feat/x'
row deny 'git push origin +feat/x'
row deny 'git push --mirror'
row deny 'git push --all origin'
row deny 'git push --prune origin'
row deny 'git push origin --delete feat/x'
row deny 'git push -d origin feat/x'
row deny 'git push origin :feat/x'

echo "A refusal anywhere in the command wins"
row deny 'git push origin feat/x && git push --force origin feat/x'
row deny 'git push origin main && git push -f'
row deny 'gh pr create --fill && git push -f'

echo "Reasons point at the safer form"
decide "$(payload 'git push -f')"
check "force refusal names --force-with-lease" reason_has '--force-with-lease'
decide "$(payload 'git push --mirror')"
check "bulk refusal names --mirror" reason_has '--mirror'
decide "$(payload 'git push origin feat/x')"
check "push ask names the remote" reason_has 'remote'

echo "Command substitution is judged on its own"
row ask 'PR_URL=$(gh pr create --fill)'
row ask 'out=$(git push origin main 2>&1); echo "$out"'
row ask 'echo "$(git push origin main 2>&1)"'
row ask 'echo `git push`'
row ask 'echo $(echo $(git push))'
row deny 'echo "$(git push -f)"'
row allow 'git commit -m "$(printf "fix: push later")"'

echo "Heredoc bodies and comments do not hide what follows"
row ask "$(printf 'git commit -F- <<%sEOF%s\nDon%st crash on empty input\nEOF\ngit push origin main' "'" "'" "'")"
row ask "$(printf 'cat > notes.md <<EOF\nIt%ss a note\nEOF\ngit push -u origin feat/x' "'")"
row ask "$(printf 'cat > notes.md <<-EOF\n\tIt%ss a note\n\tEOF\ngit push' "'")"
row ask "$(printf '# Let%ss publish now\ngit push origin main' "'")"
row ask "$(printf 'bash <<EOF\ngit status; git push\nEOF')"
row allow "$(printf 'git commit -F- <<%sEOF%s\nDon%st push yet\nEOF' "'" "'" "'")"
row allow 'true # ; git push'
row ask 'git push origin feat#1'

echo "gh aliases"
row ask 'gh pr new --fill'

echo "Every case pattern opens with ( so the script survives inside a \$( on bash 3.2"
check_not "no case pattern without its opening (" grep -nE '^[[:space:]]*\*.*\)[[:space:]]' "$HOOK"

echo "A refspec is data"
probe="$WORK/PWNED"
row ask "git push origin 'x;touch\${IFS}$probe;y:main'"
row ask "git push origin '\$(touch $probe)'"
check_not "nothing in a refspec ran" test -e "$probe"

echo "Payloads with nothing to judge pass"
check "an empty payload passes" [ "$(verdict_of '{}')" = allow ]
check "an empty command passes" [ "$(verdict_of '{"tool_input":{"command":""}}')" = allow ]
check "an Edit payload passes" [ "$(verdict_of '{"tool_name":"Edit","tool_input":{"file_path":"/x"}}')" = allow ]

echo "Without jq it fails open"
nojq="$WORK/nojq"
mkdir -p "$nojq"
for tool in sh awk sed dirname cat; do
    ln -s "$(command -v "$tool")" "$nojq/$tool"
done
nojq_allows() {
    payload 'git push' > "$WORK/p"
    PATH="$nojq" "$HOOK" < "$WORK/p" > "$WORK/out" 2> "$WORK/err" && [ ! -s "$WORK/out" ]
}
check "with no jq on PATH, a push is let through with exit 0" nojq_allows

finish
