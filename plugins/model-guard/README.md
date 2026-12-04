# model-guard

Stops agents from choosing an unapproved model on their own. It is an **allowlist**: an `Agent`
(or legacy `Task`) dispatch, or a `Workflow` script's `agent(...)`, may run on `haiku`, `sonnet` or
`opus` — or name no model. Anything else — Fable today, or a tier Anthropic releases tomorrow under
a name nobody has seen yet — is denied, and the agent is told to dispatch on `opus` instead.

It only guards models an *agent* picks. Your own `/model` choice for the main session is untouched.

## Why

The `Agent` tool offers every model the account can use, and a skill prompt that says "use the most
capable model" is enough for an agent to pick the most expensive one — that's how an overnight run
dispatched its final branch review on Fable without anyone approving it. A block list would have to
know every premium name in advance; an allowlist fails safe when a new one appears.

## How it works

A `PreToolUse` hook on `Agent|Task|Workflow` runs `scripts/guard.sh`, which reads the call's
`model` (or, for a workflow, every `model: '<name>'` literal in the script or `scriptPath` file) and
returns a `deny` decision for a model outside the allowlist.

A family covers its version ids, nothing more: `opus` matches `Opus`, `claude-opus-5-5`,
`claude-opus-4-5-20251101` and `opus[1m]`, but not a hypothetical premium variant like `opus-max`.

## Configuration

| Variable | Default | Meaning |
| --- | --- | --- |
| `MODEL_GUARD_BASE` | `haiku sonnet opus` | The approved families, comma or space separated. |
| `MODEL_GUARD_ALLOW` | — | Your opt-in: families added on top of the base. |

The deny message names the exact opt-in for the model it refused. Set it where Claude Code starts,
or per project in `.claude/settings.json`:

```json
{ "env": { "MODEL_GUARD_ALLOW": "fable" } }
```

A new family that is *cheaper* (a new small model) is denied too until you add it — the safe
direction to be wrong in.

## Limits

- A subagent type whose own definition pins a model (in `.claude/agents/*.md` frontmatter) isn't
  seen: the hook only sees the call's input.
- A saved workflow run by `name` isn't scanned; inline `script` and `scriptPath` are.
- Without `jq`, or on input it can't parse, the guard steps aside rather than break every dispatch.

## Install

```
/plugin marketplace add Toshik1978/claude-code-plugins
/plugin install model-guard@toshik1978-claude-code-plugins
```
