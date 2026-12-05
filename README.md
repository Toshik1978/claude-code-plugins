# toshik1978-claude-code-plugins

Anton Krivenko's personal [Claude Code](https://claude.com/claude-code) plugin marketplace.

A marketplace is a git repository that lists plugins Claude Code can install. This repo holds the
marketplace manifest plus the plugins themselves (a monorepo layout).

## Plugins

| Plugin | Description |
| --- | --- |
| [`caffeinate`](./plugins/caffeinate) | Keeps the machine awake while Claude Code works, using macOS `caffeinate` or Linux `systemd-inhibit`. |
| [`dependabot-triage`](./plugins/dependabot-triage) | Triages Dependabot PRs and security alerts (Dependabot, CodeQL, secret scanning) across all your GitHub repos: merges the safe, fixes the fixable, classifies every alert. |
| [`team-review`](./plugins/team-review) | Reviews anything — a diff, a spec, a plan, a design — with a team of four independent reviewers (Product Manager, UX Specialist, Architect, Tech Lead) and reconciles their verdicts. |
| [`model-guard`](./plugins/model-guard) | Allows agent-chosen subagents and workflow agents only on approved models (`haiku`, `sonnet`, `opus`): Fable and any future tier are redirected to `opus` unless you opt in. |
| [`obsidian-vault`](./plugins/obsidian-vault) | Keeps an LLM-maintained Obsidian vault consistent: ingest, query, lint and log skills, plus `vault-check` (frontmatter, links, anchors, index coverage, tables) for Claude Code, pre-commit and CI. |
| [`push-guard`](./plugins/push-guard) | Asks you before every `git push` and every `gh pr create`, `ready` or `merge`, however the command is spelled, and refuses force pushes without a lease and bulk or delete pushes. |
| [`superpowers`](./plugins/superpowers) | A complete software-development methodology for Claude Code: auto-triggering skills for brainstorming, planning, TDD, systematic debugging, subagent-driven or native execution, code review, and session diagnosis — standalone or with an optional GitHub Spec Kit mode. |

## Install

In Claude Code, add this marketplace once:

```
/plugin marketplace add Toshik1978/claude-code-plugins
```

Then browse and install plugins from it:

```
/plugin
```

Update the marketplace later to pick up new or changed plugins:

```
/plugin marketplace update toshik1978-claude-code-plugins
```

## Repository layout

```
.
├── .claude-plugin/
│   └── marketplace.json   # marketplace manifest — lists all plugins
├── plugins/               # each plugin lives in its own folder here
│   └── <plugin-name>/
│       ├── .claude-plugin/
│       │   └── plugin.json
│       ├── commands/      # slash commands (optional)
│       ├── agents/        # subagents (optional)
│       ├── skills/        # skills (optional)
│       └── hooks/         # hooks (optional)
├── LICENSE
└── README.md
```

## Adding a plugin

1. Create `plugins/<name>/` with a `.claude-plugin/plugin.json` manifest and whatever
   `commands/`, `agents/`, `skills/`, or `hooks/` the plugin provides.
2. Register it in `.claude-plugin/marketplace.json` under `plugins`:

   ```json
   {
     "name": "<name>",
     "source": "./plugins/<name>",
     "description": "What the plugin does",
     "version": "0.1.0"
   }
   ```

3. Commit and push.

## License

[MIT](./LICENSE)
