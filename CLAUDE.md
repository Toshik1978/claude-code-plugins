# CLAUDE.md

Guidance for Claude Code when working in this repository.

## What this repo is

A personal **Claude Code plugin marketplace** owned by Anton Krivenko (`Toshik1978`).
It is a monorepo: the marketplace manifest and all plugins live here together.

- Marketplace id: `toshik1978-claude-code-plugins`
- Remote: `git@github.com:Toshik1978/claude-code-plugins.git`
- License: MIT

## Layout

```
.claude-plugin/marketplace.json   # marketplace manifest — the registry of all plugins
plugins/<name>/                   # one folder per plugin
  .claude-plugin/plugin.json      # plugin manifest (required)
  hooks/hooks.json                # settings hooks and/or a mod's module (optional)
  hooks/register.ts               # a mod: the hooks module hooks.json names (optional)
  commands/                       # slash commands (optional)
  agents/                         # subagents (optional)
  skills/                         # skills (optional)
  scripts/                        # supporting scripts referenced by hooks/commands (optional)
  README.md                       # per-plugin docs
```

## Adding or changing a plugin (the standard workflow)

When asked to build a plugin, do all of this — the user expects minimal manual work:

1. Create `plugins/<name>/.claude-plugin/plugin.json` with `name`, `description`, `version`
   (start at `0.1.0`), and `author` (name Anton Krivenko, url
   https://github.com/Toshik1978; no email).
2. Add the plugin's content (`hooks/`, `commands/`, `agents/`, `skills/`, `scripts/`).
   - In hooks/commands, reference files inside the plugin with `${CLAUDE_PLUGIN_ROOT}/...`.
   - Hooks go in `hooks/hooks.json` as `{ "hooks": { "<Event>": [ ... ] } }`.
   - A **mod** (function hooks, run in-process) is a TypeScript module named in the same file as
     `{ "modules": ["./register.ts"] }`; both keys may sit side by side. Prefer a mod when the
     behaviour needs state across events, owns a process, or draws UI (status line, toast, pane);
     keep a shell hook for one-shot work like injecting context. Check it with
     `claude plugin validate plugins/<name>`. For a small indicator, append to the footer's mode
     labels (a `ui.render` hook on `SessionMode`, the label kept in `$.state`), not `$.ui.status`,
     which draws a row of its own above the user's status line — see caffeinate.
3. Make any shell scripts executable: `chmod +x plugins/<name>/scripts/*.sh`. The executable
   bit must be committed (git mode `100755`) or hooks will fail to run.
4. Write `plugins/<name>/README.md` (what it does, how it works, install snippet, credits if the
   work is adapted from someone else).
5. Register the plugin in `.claude-plugin/marketplace.json` under `plugins`:
   ```json
   { "name": "<name>", "source": "./plugins/<name>", "description": "...", "version": "0.1.0" }
   ```
6. Update the **Plugins** table in the root `README.md`.
7. Commit. Do **not** push without the user's explicit OK (see **Conventions**).

Keep the `version` in `plugin.json` and the marketplace entry in sync. For `superpowers`, also
`speckit-extension/extension.yml` and `speckit-catalog.json` — after a version bump or any change
under `speckit-extension/`, run `plugins/superpowers/scripts/build-speckit-extension --update-catalog`
to refresh the catalog's version, release URL and sha256. The `release` job in
`.github/workflows/ci.yml` releases it as `superpowers-v<version>` once a new version passes the
tests on `main`, and refuses to build it on a mismatch. A separate `obsidian-vault-tag` job tags
each new `obsidian-vault` version `obsidian-vault-v<version>`: vaults pin that tag as the `rev` of the
`vault-check` pre-commit hook (`.pre-commit-hooks.yaml` at the repo root).

**Bump the version whenever a plugin's content changes** — skills, prompts, scripts, hooks,
anything the plugin ships — in the same commit as the change: patch for fixes, minor for new
behaviour. Bump once per unpushed change set: if the plugin's version already moved since
`origin/main`, later unpushed changes ride that bump (raise it from patch to minor if one of them
adds behaviour).

## Validate before committing

- JSON is well-formed: `python3 -m json.tool <file> > /dev/null` for each
  `marketplace.json`, `plugin.json`, and `hooks/hooks.json`.
- Shell scripts parse: `bash -n <script>`.
- Run the test suites: `./test.sh` (must exit 0). See **Testing** below.

## Testing

Plugins with non-trivial shell logic or a mod have automated behaviour tests. Pure-declarative
plugins (only commands/agents/skills, no scripts) don't need them.

- **Layout:** a shell suite lives at `plugins/<name>/tests/<name>.test.sh`; a mod's suite at
  `plugins/<name>/tests/*.test.ts`. The root runner `./test.sh` runs every `plugins/*/tests/*.test.sh`,
  then `claude plugin validate` and `claude plugin test` for each plugin whose `hooks/hooks.json`
  names `modules`, and exits non-zero if any fails (or if `claude` is missing for a mod).
- **Mod tests:** import `test`, `expect`, `mock` from `claude-code/testing`. The test's `on` hooks
  stand for the host beneath the plugin: answer every event the mod passes through (`$` calls
  answer `{ value }`), fake processes with a `process.spawn` generator, and use `mock.clock` for
  time. A fake child that never yields can't be stopped (an async generator only sees `return()` at
  a yield), so give it a heartbeat on the mock clock — see `plugins/caffeinate/tests/`. Test hooks
  can't call `$` themselves.
- **Harness:** plain bash, no dependencies. Source `tests/helpers.sh` for `check` / `check_not`
  (assert a predicate/command passes or fails) and `finish` (print the summary, set the suite's
  exit status). A suite must end with `finish` so its exit status reflects the results.
- **Design for testability:** give scripts a seam to redirect their target (e.g. a `PATH` prefix
  or an env var) so a test can drive them against throwaway processes. Test the *script's*
  behaviour, not the OS tool — `make_fake_gh` and `make_fake_br` in `helpers.sh` are the pattern
  for a hermetic stand-in so suites run identically on Linux and macOS.
- **Hygiene:** suites must clean up every process/file they spawn (an `EXIT` trap), and must never
  broadly `pkill` a tool — only kill the specific throwaway pids the test created, so a suite run
  on a dev machine can't touch a real session.
- **Test behaviours before changing them.** When fixing a bug or changing a script's behaviour,
  add/adjust the assertion that captures the intended behaviour first, then make it pass — this repo
  has regressed the same plugin more than once, and the suite is what catches it.
- **CI:** `.github/workflows/ci.yml` runs on pushes to `main` and on PRs. One Linux job scans for secrets
  (gitleaks), lints (JSON manifests, `bash -n`), installs the `claude` CLI (no login needed) and runs the suites;
  macOS runs the suites only when shipped shell code changed (a `*.sh`, an executable, anything
  under `scripts/` or `hooks/`, or the workflow — not `tests/` and not a mod's `*.ts`), or on a
  manual run (`gh workflow run ci.yml`), which always includes it. The repo
  is public, so Actions minutes are free, but macOS runners queue slower: still don't add jobs
  lightly.

## Conventions

- **No bookkeeping-only commits.** Version-bump changes ride in the
  feature or fix commit they belong to; never commit them on their own.
- **Work directly on `main`.** Don't create a feature branch or worktree for changes in this
  repo unless explicitly asked. Commit to `main`.
- **Never push without an explicit OK.** `git push` (or anything that pushes, like `gh pr create`)
  needs the user's explicit go-ahead for that change set, every time; an OK for one push does not
  carry over to the next.
- `.beads/` (the local issue tracker) is gitignored: never commit it and never suggest committing it.
- Plugins should be safe no-ops on platforms where they don't apply (e.g. guard macOS-only
  tools with `command -v <tool> > /dev/null 2>&1 || exit 0`).
- Credit prior work in the plugin README when adapting it.
