# caffeinate

Keeps the machine awake while Claude Code is actively working: the native macOS
[`caffeinate`](https://ss64.com/mac/caffeinate.html) on a **Mac**, and a
[`systemd-inhibit`](https://www.freedesktop.org/software/systemd/man/latest/systemd-inhibit.html)
lock on **Linux**. No commands to run — it works automatically.

It is a **mod**: a hooks module (`hooks/register.ts`) that Claude Code loads and runs in-process. It
needs a Claude Code version with mod support; on an older one it loads nothing.

## How it works

Each session holds at most **one** hold — `caffeinate -i -w <session pid>` on macOS, the
`systemd-inhibit` command below on Linux — started and owned by the mod:

| Event | Action |
| --- | --- |
| a main turn starts | Start the session's hold (if it isn't already running) |
| the main turn ends | Release it — unless a subagent or background task is still running (below) |
| a tool call while released | A background subagent is still working: hold again |

- **`caffeinate -i`** — prevents the system from idle-sleeping (the display may still turn off).
- **`-w <session pid>`** — ties the assertion to the Claude Code process; if that process dies,
  `caffeinate` exits on its own.
- A turn you interrupt with Esc ends like any other: the hold is released (or kept while subagents
  run; an interrupted turn reports no background tasks, so those don't keep it).
- While held, **`☕`** joins the footer's mode labels (right-aligned on the row with your status
  line), without adding a row.

### Idle sleep, subagents and background tasks

The hold covers the whole turn, however long and however many tool calls, with **no** timeout to cut
it off. When the turn ends the mod asks Claude Code which subagents are still running. If none are,
it releases at once; otherwise it checks again every 15 seconds and releases when the last one
finishes. A background subagent that makes a tool call after everything was released holds again.

Background **shells** (`Bash` with `run_in_background`), **monitors** and **workflows** count too:
none of them is a subagent, and a running shell makes no tool calls, so without this a turn that
started a long background command and ended to wait for it would let the Mac idle-sleep ~30 seconds
later. The main loop's `Stop` lists the background work still in flight; while
that list holds any, the hold stays. When a task finishes, its notification starts a new turn, and
that turn's own `Stop` reports the list afresh — empty, the hold is released as usual.

### Release is exact

The mod owns the child it spawned: releasing ends that child directly. There is no
`pgrep`/`pkill` scan of the process table, no shared state, and nothing on disk. Unloading the mod
(exit, reload) kills the child too, and `-w` (on Linux, `tail --pid`) covers the one case left:
Claude Code itself being `SIGKILL`ed. Each session owns its own child, so tabs and windows are fully
independent.

Nothing runs per tool call either: the mod only checks a flag in memory.

### Linux

On Linux, where `systemd-inhibit --list` works (systemd with logind), the hold is below. A
`caffeinate` there is ignored: Ubuntu's `caffeine` package ships an unrelated one.

```
systemd-inhibit --what=sleep:shutdown --mode=delay --who=caffeinate \
  --why="Claude Code session <session id> working" tail --pid=<session pid> -f /dev/null
```

- **`--mode=delay`, not `block`.** polkit refuses a `block` lock on sleep or shutdown to a session
  that isn't active and local (tmux, ssh: "Access denied as the requested operation requires
  interactive authentication"); a `delay` lock is granted to any session. So on Linux the hold
  **marks the session busy** and holds sleep and shutdown back by logind's `InhibitDelayMaxSec` (a
  few seconds) rather than preventing them.
- **No `idle`.** logind accepts `idle` only with `--mode=block`; it is left out, so the hold does
  not stop a desktop from idle-suspending. It suits always-on machines.
- **`tail --pid=<session pid>`** — the command the lock lives for; it exits when Claude Code does,
  which ends `systemd-inhibit` and drops the lock.

The session id is read when each hold starts, so it follows a `/clear`.

#### Contract

Other tools can read this lock: a reboot guard, for example, can treat a Claude Code session
as busy while `systemd-inhibit --list` shows **WHO `caffeinate`** with **`shutdown` in WHAT** (listed as
`shutdown:sleep`). Those two fields are kept stable; changing either is a major version bump.

### Elsewhere

Where neither macOS's `caffeinate` nor a working `systemd-inhibit` exists, every hold is a no-op, so
installing the plugin is harmless there.

## Testing

`tests/caffeinate.test.ts` runs under `claude plugin test` (and from the repo's `./test.sh`), against
stand-ins for the host: a probe that answers as macOS, Linux or neither, a fake `caffeinate` or
`systemd-inhibit` process, a scripted subagent list, scripted `Stop` events carrying background tasks, and a mock clock.
Nothing real is spawned, so it runs the same on Linux and macOS.

## Install

```
/plugin marketplace add Toshik1978/claude-code-plugins
/plugin install caffeinate@toshik1978-claude-code-plugins
```

## Credits

This plugin reuses and adapts prior work:

- Khuong Lam — [Preventing Mac Sleep During Claude Code Sessions](https://dev.ngockhuong.com/posts/preventing-mac-sleep-during-claude-code-sessions/)
- [vladolaru/claude-code-plugins · caffeinate-claude](https://github.com/vladolaru/claude-code-plugins/tree/main/plugins/caffeinate-claude)
- tngranados — [Preventing Mac sleep during Claude Code](https://tngranados.com/blog/preventing-mac-sleep-claude-code/)

## License

[MIT](../../LICENSE)
