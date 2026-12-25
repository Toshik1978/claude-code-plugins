#!/usr/bin/env bash
#
# Behaviour suite for obsidian-vault: scripts/vault-check (the vault checks), scripts/vault-hook
# (the SessionStart and PostToolUse hooks) and the pre-commit hook definition.
#
# Every vault is a throwaway folder under $WORK, built from the clean fixture in mkvault and then
# broken one way per check. VAULT_TODAY pins "today" so date checks don't drift.

set -u

TEST_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$TEST_DIR/../../.." && pwd)"
. "$REPO_ROOT/tests/helpers.sh"

PLUGIN="$REPO_ROOT/plugins/obsidian-vault"
CHECK="$PLUGIN/scripts/vault-check"
HOOK="$PLUGIN/scripts/vault-hook"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
cd "$WORK" || exit 1
export VAULT_TODAY=2026-06-01
unset VAULT_ROOT VAULT_LOG_ENTRIES

if ! command -v python3 > /dev/null 2>&1; then
    echo "  skip python3 not installed: obsidian-vault's scripts need it"
    finish
    exit
fi

# note <path> [type] [body] : a note with the default schema's full frontmatter.
note() {
    local path="$1" type="${2:-reference}" body="${3:-}"
    mkdir -p "$(dirname "$path")"
    printf -- '---\ncreated: 2026-01-01\nupdated: 2026-01-02\ntags: []\naliases: []\nstatus: active\ntype: %s\nsources: []\n---\n# %s\n\n%s\n' \
        "$type" "$(basename "$path" .md)" "$body" > "$path"
}

# mkvault <dir> : a vault that passes every check.
mkvault() {
    local v="$1"
    mkdir -p "$v"
    printf '{}\n' > "$v/.vault.json"
    printf '# Readme\n\n[[Missing note]] in README is not checked.\n' > "$v/README.md"
    printf '# Log\n\n- 2026-01-01 ingest: [[Alpha]]\n' > "$v/log.md"
    note "$v/Notes/Alpha.md" reference "$(printf '## Setup: step one\n\nSee [[Beta]] and [[Beta#Details]].\n\n![[diagram.png]]\n\nA block. ^blk1')"
    note "$v/Notes/Beta.md" concept "$(printf '## Details\n\nBack to [[Alpha#Setup step one]] and [[Alpha#^blk1]], and [[#Details]].')"
    printf 'png' > "$v/Notes/diagram.png"
    note "$v/Index.md" index "$(printf -- '- [[Alpha]]\n- [[Beta]]')"
}

# run <vault> [args...] : vault-check on it; stdout+stderr in $WORK/out, exit status returned.
run() { local v="$1"; shift; "$CHECK" "$@" "$v" > "$WORK/out" 2>&1; }
passes() { run "$@"; }
fails() { run "$@"; [ $? -eq 1 ]; }
says() { grep -qF -- "$1" "$WORK/out"; }
# problem <vault> <check> <substring> : --json reports that check with a message containing it.
problem() {
    "$CHECK" --json "$1" > "$WORK/json" 2>&1
    jq -e --arg c "$2" --arg m "$3" 'any(.problems[]; .check == $c and ((.message | contains($m)) or (.path | contains($m))))' "$WORK/json" > /dev/null
}
fresh() { rm -rf "$WORK/$1"; mkvault "$WORK/$1"; echo "$WORK/$1"; }

echo "A clean vault"
V="$(fresh clean)"
check     "passes"                                       passes "$V"
check     "says clean and counts the notes"              says "clean, 3 notes"
check     "--quiet prints nothing"                       sh -c '"$1" --quiet "$2" > "$3" && [ ! -s "$3" ]' _ "$CHECK" "$V" "$WORK/q"
check     "VAULT_ROOT is the default root"               sh -c 'cd / && VAULT_ROOT="$1" "$2" > /dev/null' _ "$V" "$CHECK"
check     "the cwd is the fallback root"                 sh -c 'cd "$1" && "$2" > /dev/null' _ "$V" "$CHECK"
check     "--json reports zero problems"                 sh -c '"$1" --json "$2" | jq -e > /dev/null ".errors == 0 and .warnings == 0 and .notes == 3 and .problems == []"' _ "$CHECK" "$V"
check     "a subfolder finds the vault root above it"    sh -c '"$1" "$2/Notes" | grep -q "clean, 3 notes"' _ "$CHECK" "$V"
check     "... from the cwd too"                         sh -c 'cd "$1/Notes" && "$2" | grep -q "clean, 3 notes"' _ "$V" "$CHECK"
rm "$V/.vault.json"
check     "no .vault.json: not a vault, exit 2"          sh -c '"$1" "$2" > /dev/null 2>&1; [ $? -eq 2 ]' _ "$CHECK" "$V"
check     "... and says so"                              sh -c '"$1" "$2" 2>&1 | grep -qF "vault-check: not a vault (no .vault.json at or above $2)"' _ "$CHECK" "$V"
check     "--defaults checks a folder without one"       sh -c '"$1" --defaults "$2" | grep -q "clean, 3 notes"' _ "$CHECK" "$V"
check     "not a directory is a usage error"             sh -c '"$1" /nonexistent/vault 2> /dev/null; [ $? -eq 2 ]' _ "$CHECK"

echo "Frontmatter"
V="$(fresh fm)"
printf '# No frontmatter\n' > "$V/Notes/Bare.md"; printf -- '- [[Bare]]\n' >> "$V/Index.md"
check     "a note without it fails"                      fails "$V"
check     "names the note"                               problem "$V" frontmatter "missing YAML frontmatter"
V="$(fresh fm2)"
python3 - "$V/Notes/Alpha.md" <<'EOF'
import sys; p = sys.argv[1]; s = open(p).read()
open(p, "w").write(s.replace("status: active\n", "status: active\nmood: good\n", 1))
EOF
check     "an extra field fails"                         problem "$V" frontmatter "unexpected field(s): mood"
V="$(fresh fm3)"
python3 - "$V/Notes/Alpha.md" <<'EOF'
import sys; p = sys.argv[1]; s = open(p).read()
open(p, "w").write(s.replace("sources: []\n", "", 1))
EOF
check     "a missing field fails"                        problem "$V" frontmatter "missing field(s): sources"
V="$(fresh fm4)"
python3 - "$V/Notes/Alpha.md" <<'EOF'
import sys; p = sys.argv[1]; s = open(p).read()
open(p, "w").write(s.replace("tags: []\naliases: []\n", "aliases: []\ntags: []\n", 1))
EOF
check     "fields out of order fail"                     problem "$V" frontmatter "fields out of order"
V="$(fresh fm5)"
python3 - "$V/Notes/Alpha.md" "$V/Notes/Beta.md" "$V/Index.md" <<'EOF'
import sys
def sub(p, a, b):
    s = open(p).read(); open(p, "w").write(s.replace(a, b, 1))
sub(sys.argv[1], "created: 2026-01-01", "created: 2026-13-01")
sub(sys.argv[2], "updated: 2026-01-02", "updated: 2025-12-31")
sub(sys.argv[3], "updated: 2026-01-02", "updated: 2026-07-01")
EOF
check     "an impossible date fails"                     problem "$V" frontmatter "created is not a YYYY-MM-DD date"
check     "updated before created fails"                 problem "$V" frontmatter "updated (2025-12-31) precedes created"
check     "a future date fails"                          problem "$V" frontmatter "is in the future (today is 2026-06-01)"
V="$(fresh fm6)"
python3 - "$V/Notes/Alpha.md" <<'EOF'
import sys; p = sys.argv[1]; s = open(p).read()
open(p, "w").write(s.replace("status: active", "status: wip", 1).replace("type: reference", "type: memo", 1))
EOF
check     "a status outside statuses fails"              problem "$V" frontmatter "status 'wip' is not one of"
check     "a type outside types fails"                   problem "$V" frontmatter "type 'memo' is not one of"
printf '{"statuses": ["wip", "active"], "types": ["memo", "concept", "index"]}\n' > "$V/.vault.json"
check     "statuses and types come from .vault.json"     passes "$V"
V="$(fresh fm7)"
python3 - "$V/Notes/Alpha.md" <<'EOF'
import sys; p = sys.argv[1]; s = open(p).read()
open(p, "w").write(s.replace("aliases: []\n", "aliases:\n  - First\n  - \"Second one\"\n", 1)
                    .replace("sources: []", 'sources: ["[[Beta]]", [[Beta]]]', 1))
EOF
printf 'See [[Second one]].\n' >> "$V/Notes/Beta.md"
check     "block lists and quoted flow lists parse"      passes "$V"
printf 'See [[Third]].\n' >> "$V/Notes/Beta.md"
check     "an alias resolves, an unknown name doesn't"   problem "$V" wikilinks "[[Third]] resolves to nothing"
V="$(fresh fm8)"
python3 - "$V/Notes/Alpha.md" <<'EOF'
import sys; p = sys.argv[1]; s = open(p).read()
open(p, "w").write(s.replace("tags: []", "tags: [a, b", 1).replace("status: active", "status: active\n  nested: {x: 1}", 1))
EOF
check     "an unterminated list fails"                   problem "$V" frontmatter "tags: unterminated list"
check     "unsupported YAML fails"                       problem "$V" frontmatter "unsupported frontmatter syntax"
V="$(fresh fm9)"
printf '{"fields": ["created", "updated", "type"]}\n' > "$V/.vault.json"
for f in Notes/Alpha.md Notes/Beta.md Index.md; do
    python3 - "$V/$f" <<'EOF'
import re, sys; p = sys.argv[1]; s = open(p).read()
open(p, "w").write(re.sub(r"tags: \[\]\naliases: \[\]\nstatus: active\n(type: \w+)\nsources: \[\]\n", r"\1\n", s))
EOF
done
check     "fields come from .vault.json"                 passes "$V"

echo "Duplicate basenames"
V="$(fresh dup)"
note "$V/Other/Alpha.md"; printf -- '- [[Other/Alpha]]\n' >> "$V/Index.md"
check     "two notes with one basename fail"             problem "$V" duplicates "basename 'Alpha' is used by 2 notes"
V="$(fresh dup2)"
note "$V/Sub/Index.md" index; printf -- '- [[Sub/Index]]\n' >> "$V/Index.md"
check     "Index is allowed twice by default"            passes "$V"

echo "Wikilinks and attachments"
V="$(fresh links)"
printf 'Broken [[Nowhere]] and ![[missing.pdf]] and [[Nowhere else|alias]].\n' >> "$V/Notes/Beta.md"
check     "a link to nothing fails"                      problem "$V" wikilinks "[[Nowhere]] resolves to nothing"
check     "an alias link is checked by its target"       problem "$V" wikilinks "[[Nowhere else]]"
check     "a missing file is an attachment problem"      problem "$V" attachments "[[missing.pdf]] resolves to nothing"
check     "the report gives the line"                    sh -c '"$1" --json "$2" | jq -e > /dev/null "any(.problems[]; .line == 15)"' _ "$CHECK" "$V"
V="$(fresh links2)"
printf '```\n[[In a fence]]\n```\n\nInline `[[In code]]` and ``a `[[x]]` b``.\n\n~~~md\n[[Tilde fence]]\n~~~\n' >> "$V/Notes/Beta.md"
check     "links in code are not links"                  passes "$V"
printf '[[Notes/Alpha]] [[Alpha.md]] [[alpha]] [[Notes/diagram.png]] [[log]]\n' >> "$V/Notes/Beta.md"
check     "paths, .md, case and exempt files resolve"    passes "$V"
V="$(fresh nfd)"
python3 - "$V" <<'EOF'
import os, sys, unicodedata
v = sys.argv[1]
name = unicodedata.normalize("NFD", "Ключи")
os.rename(os.path.join(v, "Notes/Beta.md"), os.path.join(v, "Notes", name + ".md"))
for p in ("Index.md", "Notes/Alpha.md"):
    p = os.path.join(v, p); s = open(p).read()
    open(p, "w").write(s.replace("[[Beta", "[[" + unicodedata.normalize("NFC", "Ключи")))
EOF
check     "a decomposed filename matches composed text"  passes "$V"

echo "Heading and block anchors"
V="$(fresh anchors)"
printf '[[Alpha#Nope]] [[Alpha#^nope]] [[#Missing here]]\n' >> "$V/Notes/Beta.md"
check     "a missing heading fails"                      problem "$V" anchors "no heading 'Nope' in Notes/Alpha.md"
check     "a missing block fails"                        problem "$V" anchors "no block ^nope"
check     "a same-note anchor is checked"                problem "$V" anchors "no heading 'Missing here' in Notes/Beta.md"
V="$(fresh anchors2)"
printf '[[Alpha#setup: STEP one]] [[Alpha#Setup step one#]] [[diagram.png#page=2]]\n' >> "$V/Notes/Beta.md"
check     "anchors match like Obsidian: case, colons"    passes "$V"
printf '[[Alpha#Setup step one#Not nested]]\n' >> "$V/Notes/Beta.md"
check     "each nested heading must exist"               problem "$V" anchors "no heading 'Not nested'"

echo "Index coverage"
V="$(fresh index)"
note "$V/Notes/Gamma.md"
check     "a note the index doesn't link fails"          problem "$V" index "not linked from Index.md"
V="$(fresh index2)"
rm "$V/Index.md"
check     "a missing index fails"                        problem "$V" index "index file is missing"
V="$(fresh index3)"
note "$V/Area/Index.md" index "$(printf -- '- [[Delta]]')"
note "$V/Area/Delta.md"
note "$V/Area/Epsilon.md"
printf '{"indexes": [{"path": "Index.md", "covers": "Notes"}, {"path": "Area/Index.md", "covers": "Area"}]}\n' > "$V/.vault.json"
check     "covers scopes an index to its folder"         problem "$V" index "Area/Epsilon.md"
check_not "notes outside covers are not its business"    problem "$V" index "Area/Delta.md"

echo "Tables"
V="$(fresh tables)"
printf '| A | B |\n| --- | --- |\n| [[Alpha|x]] | y |\n| 1 | 2 | 3 |\n| `a|b` | c\\|d |\n\n| lone row |\n\n| H |\n| not a separator |\n' >> "$V/Notes/Beta.md"
check     "an unescaped alias pipe fails"                problem "$V" tables "unescaped | in a wikilink"
check     "a cell-count mismatch fails"                  problem "$V" tables "3 cells, the header has 2"
check     "a lone row fails"                             problem "$V" tables "table row with no separator row"
check     "a bad separator row fails"                    problem "$V" tables "missing or invalid separator row"
check     "the alias-pipe row isn't double-reported"     sh -c '"$1" --json "$2" | jq -e > /dev/null "[.problems[] | select(.check == \"tables\" and .line == 17)] | length == 1"' _ "$CHECK" "$V"
check_not "code and escaped pipes are not separators"    sh -c '"$1" --json "$2" | jq -e > /dev/null "any(.problems[]; .line == 19)"' _ "$CHECK" "$V"
V="$(fresh tables2)"
printf '```\n| not | a table\n```\n\n| A | B |\n|:-|-:|\n| [[Alpha\\|x]] | y |\n' >> "$V/Notes/Beta.md"
check     "fenced tables and escaped alias pipes pass"   passes "$V"

echo "Orphan attachments"
V="$(fresh orphan)"
printf 'x' > "$V/Notes/stray.pdf"
check     "an unlinked file is a warning: exit 0"        passes "$V"
check     "... and is reported"                          says "orphan-attachments (1 warning)"
check     "--quiet hides warnings"                       sh -c '"$1" --quiet "$2" > "$3" && [ ! -s "$3" ]' _ "$CHECK" "$V" "$WORK/q"
printf '[pdf](stray.pdf)\n' >> "$V/Notes/Beta.md"
check     "a Markdown link counts as a reference"        sh -c '"$1" --json "$2" | jq -e > /dev/null ".warnings == 0"' _ "$CHECK" "$V"
V="$(fresh orphan2)"
printf 'x' > "$V/Notes/stray.pdf"
printf '{"checks": {"orphan-attachments": "error"}}\n' > "$V/.vault.json"
check     "a check can be raised to an error"            fails "$V"
printf '{"checks": {"orphan-attachments": "off"}, "ignore": []}\n' > "$V/.vault.json"
check     "... or turned off"                            sh -c '"$1" --json "$2" | jq -e > /dev/null ".problems == []"' _ "$CHECK" "$V"
printf '{"checks": {"orphan-attachments": "error"}, "ignore": ["Notes/*.pdf"]}\n' > "$V/.vault.json"
check     "ignore skips matching paths"                  passes "$V"
mkdir -p "$V/.obsidian"; printf 'x' > "$V/.obsidian/workspace.json"; printf 'x' > "$V/.hidden.png"
check     "dot-files and dot-folders are skipped"        passes "$V"

echo "Inbox"
V="$(fresh inbox)"
mkdir -p "$V/Inbox"; printf 'raw paste, no frontmatter\n' > "$V/Inbox/clip.md"; printf 'x' > "$V/Inbox/scan.pdf"
check     "the inbox skips frontmatter, index, orphans"  passes "$V"
printf '[[Not yet]]\n' >> "$V/Inbox/clip.md"
check     "... but its links are still checked"          problem "$V" wikilinks "[[Not yet]]"

echo "External folders"
# mkext <name> : a clean vault with an external folder, Apps/, that breaks every check on its own
# account. Apps/ sorts before Notes/, so sort order alone would resolve a shared name to it.
mkext() {
    local v; v="$(fresh "$1")"
    mkdir -p "$v/Apps/stories" "$v/Apps/a" "$v/Apps/b"
    printf '{"external": ["Apps"], "checks": {"orphan-attachments": "error"}}\n' > "$v/.vault.json"
    printf '# Story\n\n## Result\n\n[[Ghost]] ![[ghost.png]] [[#Nope]]\n\n| lone row |\n' > "$v/Apps/stories/Story.md"
    printf '# a\n' > "$v/Apps/a/cv.md"; printf '# b\n' > "$v/Apps/b/cv.md"
    printf '{}' > "$v/Apps/a/data.json"
    echo "$v"
}
V="$(mkext ext)"
check     "its own files are not checked"                passes "$V"
check     "... nor counted as notes"                     says "clean, 3 notes"
printf '[[Story]] [[Story#Result]] [[Apps/stories/Story]] [[data.json]] [s](../Apps/stories/Story.md)\n' >> "$V/Notes/Beta.md"
check     "links into it resolve"                        passes "$V"
printf '[[Story#Gone]]\n' >> "$V/Notes/Beta.md"
check     "a missing heading in it fails"                problem "$V" anchors "no heading 'Gone' in Apps/stories/Story.md"
mv "$V/Apps/stories/Story.md" "$V/Apps/stories/Renamed.md"
check     "a file renamed in it breaks the links to it"  problem "$V" wikilinks "[[Story]] resolves to nothing"
V="$(mkext ext2)"
printf 'x' > "$V/Notes/used.pdf"; printf '[[used.pdf]]\n' >> "$V/Apps/a/cv.md"
check     "its links count as references"                passes "$V"
V="$(mkext ext3)"
printf '# Alpha\n' > "$V/Apps/a/Alpha.md"
check     "a vault note wins over an external name"      passes "$V"
rm "$V/Apps/a/Alpha.md"; printf '# Nick\n' > "$V/Apps/a/Nick.md"
python3 - "$V/Notes/Alpha.md" <<'EOF'
import sys; p = sys.argv[1]; s = open(p).read()
open(p, "w").write(s.replace("aliases: []", "aliases: [Nick]", 1))
EOF
printf '[[Nick#Setup step one]]\n' >> "$V/Notes/Beta.md"
check     "a vault alias wins over an external name"     passes "$V"
mkdir -p "$V/Apps/Notes"; printf '# Alpha\n' > "$V/Apps/Notes/Alpha.md"
printf '[[Notes/Alpha#Setup step one]]\n' >> "$V/Notes/Beta.md"
check     "a path link prefers the vault too"            passes "$V"
V="$(mkext ext4)"
printf '[[CV]]\n' >> "$V/Notes/Beta.md"
check     "a name only external files share fails"       problem "$V" wikilinks "[[CV]] is ambiguous: 2 external files (Apps/a/cv.md, Apps/b/cv.md)"
sed -i.bak 's|\[\[CV\]\]|[[Apps/a/cv]]|' "$V/Notes/Beta.md"; rm "$V/Notes/Beta.md.bak"
mkdir -p "$V/Apps/old/Apps/a"; printf '# old\n' > "$V/Apps/old/Apps/a/cv.md"
check     "... and linking by full path fixes it"        passes "$V"
V="$(mkext ext5)"
printf '{"external": ["Apps/*/*.md", "Apps/*.json"], "checks": {"orphan-attachments": "error"}}\n' > "$V/.vault.json"
printf '[[Story]]\n' >> "$V/Notes/Beta.md"
check     "patterns are globs, as in ignore"             passes "$V"
printf '{"external": ["Apps/"], "ignore": ["Apps/stories"]}\n' > "$V/.vault.json"
check     "ignore wins over external"                    problem "$V" wikilinks "[[Story]] resolves to nothing"

echo "Configuration fails closed"
V="$(fresh cfg)"
printf '{"fields": [' > "$V/.vault.json"
check     "malformed JSON exits 2"                       sh -c '"$1" "$2" > /dev/null 2>&1; [ $? -eq 2 ]' _ "$CHECK" "$V"
printf '{"feilds": []}\n' > "$V/.vault.json"
check     "an unknown key exits 2"                       sh -c '"$1" "$2" 2>&1 | grep -q "unknown key \"feilds\""; "$1" "$2" > /dev/null 2>&1; [ $? -eq 2 ]' _ "$CHECK" "$V"
printf '{"checks": {"tabels": "off"}}\n' > "$V/.vault.json"
check     "an unknown check exits 2"                     sh -c '"$1" "$2" > /dev/null 2>&1; [ $? -eq 2 ]' _ "$CHECK" "$V"
printf '{"checks": {"tables": "fatal"}}\n' > "$V/.vault.json"
check     "an unknown severity exits 2"                  sh -c '"$1" "$2" > /dev/null 2>&1; [ $? -eq 2 ]' _ "$CHECK" "$V"
printf '{"indexes": [{"path": "Index.md"}]}\n' > "$V/.vault.json"
check     "an index without covers exits 2"              sh -c '"$1" "$2" > /dev/null 2>&1; [ $? -eq 2 ]' _ "$CHECK" "$V"
V="$(fresh cfgext)"
rejects() { printf '%s\n' "$1" > "$V/.vault.json"; "$CHECK" "$V" > "$WORK/out" 2>&1; [ $? -eq 2 ] && says "$2"; }
check     "external must be a list"                      rejects '{"external": "Apps"}' '"external" must be a list of strings'
check     "the log can't be external"                    rejects '{"external": ["Apps"], "log": "Apps/log.md"}' '"log" (Apps/log.md) is inside an external folder'
check     "nor the inbox"                                rejects '{"external": ["Inbox"]}' '"inbox" (Inbox) is inside an external folder'
check     "nor an index"                                 rejects '{"external": ["Apps"], "indexes": [{"path": "Apps/Index.md", "covers": ""}]}' '"indexes" (Apps/Index.md) is inside an external folder'
check     "the shipped example is a valid config"        sh -c 'cp "$1" "$2/.vault.json" && "$3" --json "$2" > /dev/null; [ $? -ne 2 ]' _ "$PLUGIN/config.example.json" "$V" "$CHECK"

echo "Hooks: SessionStart"
V="$(fresh hook)"
for i in 2 3 4 5 6; do printf -- '- 2026-01-0%s query: entry %s\n' "$i" "$i" >> "$V/log.md"; done
ss() { printf '{"hook_event_name":"SessionStart","cwd":"%s"}' "$1" | "$HOOK" session-start > "$WORK/hook.out" 2> "$WORK/hook.err"; }
quiet_out() { [ ! -s "$WORK/hook.out" ]; }
ctx_has() { jq -er '.hookSpecificOutput.additionalContext' "$WORK/hook.out" | grep -qF -- "$1"; }
check     "outside a vault it is silent"                 sh -c 'printf "{\"cwd\":\"%s\"}" "$1" | "$2" session-start | grep -q . && exit 1 || exit 0' _ "$WORK" "$HOOK"
check     "inside a vault it adds context"               ss "$V"
check     "... naming the index"                         ctx_has "Index: Index.md covers the whole vault"
check     "... and the newest log entries"               ctx_has "- 2026-01-06 query: entry 6"
check     "VAULT_LOG_ENTRIES limits them"                sh -c 'printf "{\"cwd\":\"%s\"}" "$1" | VAULT_LOG_ENTRIES=2 "$2" session-start | jq -r .hookSpecificOutput.additionalContext > "$3"; grep -q "entry 5" "$3" && ! grep -q "entry 4" "$3"' _ "$V" "$HOOK" "$WORK/ctx"
ss "$V/Notes"
check     "a session in a vault subfolder gets it too"   ctx_has "Index: Index.md covers the whole vault"
check     "... naming the vault root"                    ctx_has "rooted at $V"

# The command hooks.json runs, as Claude Code runs it: through a shell in the session's folder.
# Deciding whether there is a vault is vault-hook's job alone; the command only guards python3.
ss_cmd() {
    (cd "$1" && printf '{"cwd":"%s"}' "$1" | CLAUDE_PLUGIN_ROOT="$PLUGIN" \
        sh -c "$(jq -r '.hooks.SessionStart[0].hooks[0].command' "$PLUGIN/hooks/hooks.json")") > "$WORK/hook.out"
}
ss_cmd "$V/Notes"
check     "the hook command works from a subfolder"      ctx_has "rooted at $V"
ss_cmd "$WORK"
check     "outside a vault the command is silent"        quiet_out

printf '{"external": ["Apps/"]}\n' > "$V/.vault.json"
ss "$V"
check     "external folders are named as read-only"      ctx_has "External (read-only, another tool owns them): Apps"

printf '{"bad": 1}\n' > "$V/.vault.json"
ss "$V"
check     "a malformed config is reported in context"    ctx_has "is malformed"

echo "Hooks: PostToolUse"
V="$(fresh post)"
pe() { jq -cn --arg p "$1" '{hook_event_name:"PostToolUse",tool_name:"Edit",tool_input:{file_path:$p}}' | "$HOOK" post-edit > "$WORK/hook.out" 2> "$WORK/hook.err"; }
blocked_with() { jq -e --arg m "$1" '.decision == "block" and (.reason | contains($m))' "$WORK/hook.out" > /dev/null; }
quiet() { [ ! -s "$WORK/hook.out" ]; }
pe "$V/Notes/Alpha.md"
check     "a clean note edit is silent"                  quiet
printf '[[Ghost]]\n' >> "$V/Notes/Alpha.md"
pe "$V/Notes/Alpha.md"
check     "a broken link in the edited note is reported" blocked_with "[[Ghost]] resolves to nothing"
pe "$V/Notes/Beta.md"
check     "other notes' errors are not"                  quiet
note "$V/Notes/Gamma.md"
pe "$V/Notes/Gamma.md"
check     "index coverage waits for the workflow"        quiet
printf 'x\n' > "$V/notes.txt"; pe "$V/notes.txt"
check     "a non-Markdown file is ignored"               quiet
note "$WORK/novault/N.md"; printf '[[Ghost]]\n' >> "$WORK/novault/N.md"; pe "$WORK/novault/N.md"
check     "a note outside any vault is ignored"          quiet
check     "garbage on stdin exits 0"                     sh -c 'printf "not json" | "$1" post-edit 2> /dev/null' _ "$HOOK"

V="$(mkext postext)"
pe "$V/Apps/stories/Story.md"
check     "an external file is ignored"                  quiet

echo "Hooks: PreToolUse"
V="$(mkext pre)"
pre() { jq -cn --arg p "$1" --arg c "${2:-/}" '{hook_event_name:"PreToolUse",tool_name:"Write",cwd:$c,tool_input:{file_path:$p}}' | "$HOOK" pre-edit > "$WORK/hook.out" 2> "$WORK/hook.err"; }
denied() { jq -e --arg m "$1" '.hookSpecificOutput | .hookEventName == "PreToolUse" and .permissionDecision == "deny" and (.permissionDecisionReason | contains($m))' "$WORK/hook.out" > /dev/null; }
pre "$V/Apps/stories/Story.md"
check     "editing an external file is denied"           denied "Apps/stories/Story.md"
pre "$V/Apps/new/deep/data.json"
check     "so is creating one, of any type"              denied "Apps/new/deep/data.json"
pre "Apps/a/cv.md" "$V"
check     "a relative path is resolved from the cwd"     denied "Apps/a/cv.md"
pre "$V/Notes/../Apps/a/cv.md"
check     "a path through .. is denied"                  denied "Apps/a/cv.md"
ln -s ../Apps "$V/Notes/link"; pre "$V/Notes/link/a/cv.md"
check     "a path through a symlink is denied"           denied "Apps/a/cv.md"
pre "$V/Notes/Alpha.md"
check     "a vault note is not"                          quiet
pre "$WORK/novault/Apps/x.md"
check     "nor a file outside any vault"                 quiet
printf '{"bad": 1}\n' > "$V/.vault.json"; pre "$V/.vault.json"
check     "a malformed config can still be edited"       quiet
check     "garbage on stdin exits 0"                     sh -c 'printf "not json" | "$1" pre-edit 2> /dev/null' _ "$HOOK"

echo "Packaging"
hooks_json() { jq -e "$1" "$PLUGIN/hooks/hooks.json" > /dev/null; }
check     "the scripts are executable"                   test -x "$CHECK" -a -x "$HOOK"
check     "hooks.json wires every hook"                  hooks_json '.hooks.SessionStart and ([.hooks.PreToolUse[0].matcher, .hooks.PostToolUse[0].matcher] | all(. == "Write|Edit|MultiEdit"))'
check     "skills stop outside a vault"                  sh -c 'for f in "$1"/skills/*/SKILL.md; do grep -qF "this is not a vault managed by obsidian-vault" "$f" || exit 1; done' _ "$PLUGIN"
check     "the hook commands are the same but the mode"  hooks_json '[.hooks | to_entries[] | .value[0].hooks[0].command | sub(" (session-start|pre-edit|post-edit)$"; "")] | length == 3 and (unique | length == 1)'
check     "hooks step aside without python3"             sh -c 'jq -r "..|.command? // empty" "$1" | grep -c "command -v python3" | grep -qx 3' _ "$PLUGIN/hooks/hooks.json"
check     "pre-commit hook vault-check runs the script"  sh -c 'grep -q "^- id: vault-check" "$1/.pre-commit-hooks.yaml" && grep -q "entry: plugins/obsidian-vault/scripts/vault-check" "$1/.pre-commit-hooks.yaml" && grep -q "pass_filenames: false" "$1/.pre-commit-hooks.yaml"' _ "$REPO_ROOT"
check     "plugin and marketplace versions match"        sh -c '[ "$(jq -r .version "$1/.claude-plugin/plugin.json")" = "$(jq -r ".plugins[] | select(.name == \"obsidian-vault\") | .version" "$2/.claude-plugin/marketplace.json")" ]' _ "$PLUGIN" "$REPO_ROOT"

# Its own CI job, separate from superpowers' release: tags obsidian-vault-v<version> on main once
# both test jobs pass, only when the linux job found the version untagged.
ci_tags_releases() {
    local ci="$REPO_ROOT/.github/workflows/ci.yml" s p
    s="$(sed -n '/^  obsidian-vault-tag:/,/^  [a-z]/p' "$ci")"
    for p in 'needs: [linux, macos]' "!cancelled() && needs.linux.result == 'success' && (needs.macos.result == 'success' || needs.macos.result == 'skipped')" "needs.linux.outputs.obsidian-vault-tag != ''" \
             'contents: write' 'gh release create' '--latest=false'; do
        printf '%s' "$s" | grep -qF -- "$p" || { printf '       obsidian-vault-tag job missing: %s\n' "$p"; return 1; }
    done
    s="$(sed -n '/^  linux:/,/^  macos:/p' "$ci")"
    for p in 'obsidian-vault-tag: ${{ steps.obsidian-vault.outputs.tag }}' 'obsidian-vault-v' 'gh release view'; do
        printf '%s' "$s" | grep -qF -- "$p" || { printf '       linux tag check missing: %s\n' "$p"; return 1; }
    done
}
check     "CI tags obsidian-vault-v<version> in its own job" ci_tags_releases

finish
