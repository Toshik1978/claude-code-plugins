# push-guard

Makes publishing your call, every time. Enable it in a project and Claude can't push, or open,
ready or merge a pull request, without you approving that exact command in a permission prompt.
Declining is an ordinary answer: the work stays local.

A rule in `CLAUDE.md` ("never push without asking") is something Claude can forget or talk itself
past. A hook can't be.

## What it asks about

- Any `git push`, including branch, tag, `--tags`, `--force-with-lease` and `--dry-run`. A dry run
  still contacts the remote.
- `gh pr create` (or its alias `gh pr new`), `gh pr ready` and `gh pr merge`, with or without `gh`'s
  own options in front (`gh -R owner/repo pr merge 5`).
- A push hidden in other spellings: wrappers (`timeout`, `env`, `nice`, `nohup`, `xargs`, `sudo`,
  `mise exec --`, …), `VAR=value` prefixes, subshells and groups, `if … then`, `eval`, a path to the binary, quoted
  or escaped words (`\git`, `git pu"sh"`), git options before the subcommand (`git -C dir push`), and
  an alias defined on the spot (`git -c alias.p=push p`).
- A push or PR inside command substitution (`PR_URL=$(gh pr create --fill)`, backticks), or after
  a heredoc or comment whose text holds an apostrophe.
- A nested shell (`sh -c`, `bash -c`, `zsh -c`, `mise exec -c`) whose text names git and push, or gh and pr. The
  hook can't tell which words inside it will run, so it asks.

Commands that only mention a push, like `git log --grep push`, `git commit -m "push later"`,
`gh pr view`, are left alone.

## What it refuses

You can't approve these in a prompt. Claude gets the reason and rewrites the command:

| Refused | Use instead |
| --- | --- |
| `--force`, `-f`, a `+refspec` | `git push --force-with-lease`, which won't overwrite a branch that moved since you last fetched it |
| `--mirror`, `--all`, `--prune` | push the one branch you mean, by name |
| `--delete`, `-d`, `:branch` | delete the branch through the PR merge (`gh pr merge --delete-branch`), or by hand |

If one part of a chained command (`a && b`) is refused, the whole command is refused.

## How it works

A `PreToolUse` hook on `Bash` runs `scripts/push-guard.sh`. It splits the command into the commands
the shell will run, strips quoting and wrappers, and returns `ask` or `deny`. It judges the text
alone: it never runs git or anything taken from the command, so it needs no repository.

A hook's `ask` shows the permission prompt **even in bypass-permissions mode**. In a session where
nobody can answer (`claude -p`), an `ask` acts as a deny.

## Limits

- **Without `jq` it steps aside** and lets every command through, rather than break every Bash call.
  Install `jq` wherever you rely on it.
- Only Bash commands are seen. GitHub actions taken through an MCP server or another tool aren't.
- The nested-shell check works on the words alone, so `sh -c` running a command that merely
  mentions push (a `grep`, a commit message) will prompt too.
- Wrappers are a fixed list. A push behind one the hook doesn't know (`setsid`, `stdbuf`, a task
  runner, your own script) isn't seen.

## Install

Add the marketplace once, then install the plugin with **project** scope in the repos you want
guarded:

```
/plugin marketplace add Toshik1978/claude-code-plugins
/plugin install push-guard@toshik1978-claude-code-plugins
```

Or enable it for everyone working in a repo by committing this to its `.claude/settings.json`:

```json
{
  "extraKnownMarketplaces": {
    "toshik1978-claude-code-plugins": {
      "source": { "source": "github", "repo": "Toshik1978/claude-code-plugins" }
    }
  },
  "enabledPlugins": { "push-guard@toshik1978-claude-code-plugins": true }
}
```
