// Keep the machine awake while this Claude Code session is working.
//
// One hold is kept while a main turn runs, and for as long after it as any subagent, background
// shell, monitor or workflow is still running: `caffeinate -i -w <session pid>` on macOS, a
// `systemd-inhibit` sleep/shutdown delay lock on Linux. The mod owns the child: ending its stream
// kills it, so release is exact — no pgrep/pkill, no shared state, nothing spawned per tool call.
// Unloading the mod kills it too, and `-w` (macOS) or `tail --pid` (Linux) releases the hold even
// if Claude Code itself is SIGKILLed.
import { atom, read, update } from 'claude-code'
import type { EngineInterface, HookStream, ProcessSpawnChunk, ProcessSpawnResult, Register } from 'claude-code'

// How often to look again for running subagents once the turn that started them has ended.
const POLL_MS = 15_000

// What the footer's mode labels show while held: `☕`, beside the engine's own labels.
const LABEL = '☕'
const label = atom({ plugin: 'caffeinate', key: 'label' } as const, null)

type Backend = 'caffeinate' | 'systemd-inhibit'

// Prints the Claude Code pid ($PPID of this shell), the kernel name, then each hold command that
// works here; the backend is picked from that in `pickBackend`. `systemd-inhibit --list` rather than
// `command -v`: the binary without a reachable logind (a container) can hold nothing.
const PROBE =
  'echo $PPID; uname -s; ' +
  'command -v caffeinate > /dev/null 2>&1 && echo caffeinate; ' +
  'systemd-inhibit --list > /dev/null 2>&1 && echo systemd-inhibit; true'

// Only macOS's caffeinate: on Linux, Ubuntu's `caffeine` package ships an unrelated `caffeinate`
// that would reject `-i -w` and leave the session unmarked.
function pickBackend(os: string, tools: readonly string[]): Backend | undefined {
  if (os === 'Darwin' && tools.includes('caffeinate')) return 'caffeinate'
  if (os === 'Linux' && tools.includes('systemd-inhibit')) return 'systemd-inhibit'
  return undefined
}

// Undefined where the probe found no backend, which makes every hold a no-op.
let backend: Backend | undefined
// The Claude Code process the hold watches.
let sessionPid = ''
// Named in the Linux hold's reason; read again at each turn, so it follows a /clear.
let sessionId = ''
let child: HookStream<ProcessSpawnChunk, ProcessSpawnResult> | undefined
let isTurnRunning = false
// Background shells, monitors and workflows in flight when the main loop last stopped, as its
// `classic.Stop` reported them; `$.agent.list()` sees none of these. Their finishing notification
// starts a main turn, whose own Stop reports afresh.
let backgroundTasks = 0
let poll: { cancel: () => void } | undefined

function holdArgv(backend: Backend, pid: string, sessionId: string): string[] {
  if (backend === 'caffeinate') return ['caffeinate', '-i', '-w', pid]
  // CONTRACT: an external reboot guard may treat a session as busy while
  // `systemd-inhibit --list` shows WHO `caffeinate` with `shutdown` in WHAT. Changing either is a major
  // version bump. `delay`, not `block`: polkit refuses `block` from a
  // tmux or ssh session, and logind takes `idle` with `block` alone.
  return [
    'systemd-inhibit', '--what=sleep:shutdown', '--mode=delay', '--who=caffeinate',
    `--why=Claude Code session ${sessionId} working`,
    'tail', `--pid=${pid}`, '-f', '/dev/null',
  ]
}

function hold($: EngineInterface) {
  if (backend === undefined || child !== undefined) return
  const stream = $.process.spawn({ argv: holdArgv(backend, sessionPid, sessionId) })
  child = stream
  void update($, label, () => LABEL)
  void watch($, stream)
}

// Drains the child (caffeinate writes nothing) so its end — released, or exited on its own —
// clears the hold.
async function watch($: EngineInterface, stream: HookStream<ProcessSpawnChunk, ProcessSpawnResult>) {
  try {
    for await (const _ of stream);
  } catch {
    // It could not start; stay released.
  }
  if (child === stream) {
    child = undefined
    // The stream also ends when the mod unloads, and then the label is gone with it.
    await update($, label, () => null).catch(() => {})
  }
}

function release($: EngineInterface) {
  poll?.cancel()
  poll = undefined
  const stream = child
  if (stream === undefined) return
  child = undefined
  void update($, label, () => null)
  void stream.return(undefined as never)
}

// Releases now if no subagent or background task is running. While a subagent runs it keeps holding
// and checks again every POLL_MS; background tasks need no polling, as the next Stop recounts them.
async function releaseWhenIdle($: EngineInterface) {
  if (isTurnRunning) return
  const agents = await $.agent.list()
  if (isTurnRunning) return
  if (agents.some(a => a.status === 'running')) {
    poll ??= $.clock.every(POLL_MS, () => void releaseWhenIdle($))
  } else if (backgroundTasks > 0) {
    poll?.cancel()
    poll = undefined
  } else {
    release($)
  }
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    const probe = await $.process.run(['/bin/sh', '-c', PROBE])
    const [pid = '', os = '', ...tools] = probe.stdout.trim().split('\n')
    const found = probe.exitCode === 0 && /^\d+$/.test(pid) ? pickBackend(os, tools) : undefined
    backend = found
    sessionPid = found === undefined ? '' : pid
    return next(e)
  })

  on('turn.start', async ($, e, next) => {
    isTurnRunning = true
    // An aborted turn raises no Stop: what an earlier one counted mustn't outlive it.
    backgroundTasks = 0
    poll?.cancel()
    poll = undefined
    if (backend === 'systemd-inhibit') {
      // An id that can't be read keeps the last one: the lock matters more than its reason.
      sessionId = await $.session.id().catch(() => sessionId)
      // The turn may have ended while the id was read; holding now would outlive it.
      if (!isTurnRunning) return next(e)
    }
    hold($)
    return next(e)
  })

  // A subagent's run ends with a turn.complete of its own, carrying its agentId: only the main
  // loop's turn ending is a reason to let go.
  on('turn.complete', async ($, e, next) => {
    if (e.agentId === undefined) {
      isTurnRunning = false
      await releaseWhenIdle($)
    }
    return next(e)
  })

  // The main loop's Stop lists the background work still in flight, and comes just before its
  // turn.complete. Subagents are left to $.agent.list(). Should it come after, it holds again.
  on('classic.Stop', async ($, e, next) => {
    if (e.agent_id === undefined) {
      backgroundTasks = (e.background_tasks ?? []).filter(t => t.type !== 'subagent').length
      if (!isTurnRunning && backgroundTasks > 0) hold($)
    }
    return next(e)
  })

  on('ui.render', { component: 'SessionMode' }, async ($, e, next) => {
    const shown = await read($, label)
    return next(shown === null ? e : { ...e, props: { ...e.props, modes: [...e.props.modes, shown] } })
  })

  // A background subagent still working after the turn ended wakes the session back up.
  on('tool.call', ($, e, next) => {
    if (!isTurnRunning && child === undefined && backend !== undefined) {
      hold($)
      void releaseWhenIdle($)
    }
    return next(e)
  })
}
