// Behaviour of the caffeinate mod, driven against stand-ins for the host: `process.run` answers
// the backend probe as macOS, Linux or neither would, `process.spawn` is a fake caffeinate or
// systemd-inhibit that lives until the mod ends its stream, `agent.list` reports whatever subagents
// a test sets, `classic.Stop` carries whatever background tasks a test hands it, and the footer's
// mode labels are drawn by a stand-in that records what the mod handed it. Nothing real is spawned, so the suite runs the same on Linux and macOS.
import { expect, mock, test } from 'claude-code/testing'
import type { AgentInfo, BackgroundTaskSummary, On } from 'claude-code'
import type { Engine, MockClock } from 'claude-code/testing'

const SESSION_PID = '4242'
const HEARTBEAT_MS = 1_000

type World = {
  argvs: string[][]    // every hold the mod started, in order
  live: Set<number>    // the ones still running
  modes: string[]       // the footer's mode labels as last drawn
  agents: AgentInfo[]
  sessionId: string     // what $.session.id() answers
}

// `linux-caffeine` is Linux with Ubuntu's `caffeine` package, whose `/usr/bin/caffeinate` is not
// macOS's and takes none of its flags.
type Platform = 'macos' | 'linux' | 'linux-caffeine' | 'none'

// What the backend probe prints on each platform: the session pid, the kernel name, then each hold
// command that works there.
const PROBE_STDOUT: Record<Platform, string> = {
  macos: `${SESSION_PID}\nDarwin\ncaffeinate\n`,
  linux: `${SESSION_PID}\nLinux\nsystemd-inhibit\n`,
  'linux-caffeine': `${SESSION_PID}\nLinux\ncaffeinate\nsystemd-inhibit\n`,
  none: `${SESSION_PID}\nLinux\n`,
}

// How `$.session.id()` answers: at once, only after SESSION_ID_DELAY_MS of the mock clock, or by
// failing.
type SessionIdAnswer = 'prompt' | 'slow' | 'fails'
const SESSION_ID_DELAY_MS = 100

// The host beneath the plugin. `exitsAtOnce` makes every hold's process end as soon as it starts,
// as a systemd-inhibit refused by logind does. On macOS nothing answers `session.id`: the mod must
// not ask for it there.
function world(
  on: On,
  clock: MockClock,
  { platform = 'macos', exitsAtOnce = false, sessionIdAnswer = 'prompt' }:
    { platform?: Platform; exitsAtOnce?: boolean; sessionIdAnswer?: SessionIdAnswer } = {},
): World {
  const w: World = { argvs: [], live: new Set(), modes: [], agents: [], sessionId: 'sess-1' }
  let next = 0
  on('session.start', ($, e) => ({ cwd: e.cwd }))
  if (platform !== 'macos') {
    on('session.id', async () => {
      if (sessionIdAnswer === 'fails') throw new Error('no session id')
      if (sessionIdAnswer === 'slow') await clock.sleep(SESSION_ID_DELAY_MS)
      return { value: w.sessionId }
    })
  }
  on('turn.start', ($, e) => ({ turnId: e.turnId }))
  on('turn.complete', ($, e) => ({ text: e.answer }))
  on('classic.Stop', () => ({}))
  on('process.run', () => ({
    value: {
      exitCode: 0,
      stdout: PROBE_STDOUT[platform],
      stderr: '',
      isStdoutTruncated: false,
      isStderrTruncated: false,
    },
  }))
  on('process.spawn', async function* (_, e) {
    const id = next++
    w.argvs.push([...e.argv])
    w.live.add(id)
    try {
      // A call on `$`: its result is `{ value }`, the child's exit, as for every other.
      if (exitsAtOnce) return { value: { code: 1, signal: null } }
      // Runs until the mod ends its stream. Unlike the real caffeinate it prints a heartbeat each
      // second of the mock clock: an async generator only sees return() at a yield, so a stand-in
      // that never yields could never be stopped.
      for (;;) {
        await clock.sleep(HEARTBEAT_MS)
        yield { stream: 'stdout', text: '.' }
      }
    } finally {
      w.live.delete(id)
    }
  })
  on('agent.list', () => ({ value: w.agents }))
  on('ui.render', { component: 'SessionMode' }, ($, e) => {
    w.modes = [...e.props.modes]
    return { type: 'Text', props: {}, children: [w.modes.join(' & ')] }
  })
  on('tool.call', () => ({ result: { stdout: '', stderr: '', interrupted: false } as never }))
  return w
}

// A released stand-in stops at its next heartbeat; the real caffeinate is killed at once.
const letStop = (clock: MockClock) => clock.advance(HEARTBEAT_MS)

// Draws the footer's mode labels as the engine would, beside a label of the host's own.
async function modes($: Engine, w: World): Promise<string[]> {
  await $.ui.render({ surface: 'terminal', component: 'SessionMode', requestId: 'modes', props: { modes: ['focus'] } })
  return w.modes
}

// A main loop that stops with background work in flight, as the engine raises it: `classic.Stop`
// first, then the turn's own `turn.complete`.
async function stopWith($: Engine, turnId: string, tasks: BackgroundTaskSummary[]) {
  await $.classic.Stop({ stop_hook_active: false, background_tasks: tasks })
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId, reason: 'answer' })
}

const shell = (id: string): BackgroundTaskSummary =>
  ({ id, type: 'shell', status: 'running', description: id, command: 'sleep 300' })

// An agent as $.agent.list() reports it: only `status` matters here, the rest fills the type.
const agentInfo = (id: string, status: AgentInfo['status']): AgentInfo => ({
  id, description: id, type: 'general-purpose', status, kind: 'local_agent',
  taskStatus: status === 'waiting' || status === 'idle' ? 'running' : status,
  label: id, startTime: 0, cwd: '/', tokenCount: 0, tokenSamples: [], hasRow: true,
})
const running = (id: string): AgentInfo => agentInfo(id, 'running')
const completed = (id: string): AgentInfo => agentInfo(id, 'completed')

// The Linux hold, exactly: an external reboot guard may read WHO and WHAT from it.
const INHIBIT = (id: string) => ['systemd-inhibit', '--what=sleep:shutdown', '--mode=delay', '--who=caffeinate',
  `--why=Claude Code session ${id} working`, 'tail', `--pid=${SESSION_PID}`, '-f', '/dev/null']


test('holds one caffeinate bound to the session during a turn', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, clock)
  await $.session.start({ cwd: '/work', surface: 'terminal', isInteractive: true })
  await $.turn.start({ text: 'hi', turnId: 't1' })
  expect(w.argvs).toEqual([['caffeinate', '-i', '-w', SESSION_PID]])
  expect(w.live.size).toBe(1)
  expect(await modes($, w)).toEqual(['focus', '☕'])
})

test('releases it when the turn ends', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, clock)
  await $.session.start({ cwd: '/work', surface: 'terminal', isInteractive: true })
  await $.turn.start({ text: 'hi', turnId: 't1' })
  await $.turn.complete({ answer: 'done', durationMs: 1, isAborted: false, turnId: 't1', reason: 'answer' })
  await letStop(clock)
  expect(w.live.size).toBe(0)
  expect(await modes($, w)).toEqual(['focus'])
})

test('a second turn reuses nothing stale and starts exactly one more', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, clock)
  await $.session.start({ cwd: '/work', surface: 'terminal', isInteractive: true })
  await $.turn.start({ text: 'a', turnId: 't1' })
  await $.turn.start({ text: 'b', turnId: 't1b' })   // a folded continuation: still one child
  expect(w.argvs.length).toBe(1)
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 't1b', reason: 'answer' })
  await letStop(clock)
  await $.turn.start({ text: 'c', turnId: 't2' })
  expect(w.argvs.length).toBe(2)
  expect(w.live.size).toBe(1)
})

test("a subagent's own turn ending does not release the main turn's hold", async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, clock)
  await $.session.start({ cwd: '/work', surface: 'terminal', isInteractive: true })
  await $.turn.start({ text: 'hi', turnId: 't1' })
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 's1', agentId: 'a1', reason: 'answer' })
  await letStop(clock)
  expect(w.live.size).toBe(1)
})

test('stays awake while a subagent outlives the turn, then releases', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, clock)
  await $.session.start({ cwd: '/work', surface: 'terminal', isInteractive: true })
  await $.turn.start({ text: 'hi', turnId: 't1' })
  w.agents = [running('a1')]
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 't1', reason: 'answer' })
  await letStop(clock)
  expect(w.live.size).toBe(1)
  await clock.advance(15_000)
  expect(w.live.size).toBe(1)
  w.agents = [completed('a1')]
  await clock.advance(15_000)
  await letStop(clock)
  expect(w.live.size).toBe(0)
  expect(await modes($, w)).toEqual(['focus'])
})

test('a background tool call after the turn holds again until its subagent finishes', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, clock)
  await $.session.start({ cwd: '/work', surface: 'terminal', isInteractive: true })
  await $.turn.start({ text: 'hi', turnId: 't1' })
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 't1', reason: 'answer' })
  await letStop(clock)
  expect(w.live.size).toBe(0)
  w.agents = [running('bg')]
  await $.tool.call({ tool: 'Bash', command: 'true', agentId: 'bg' } as never)
  await clock.settle()
  expect(w.live.size).toBe(1)
  w.agents = [completed('bg')]
  await clock.advance(15_000)
  await letStop(clock)
  expect(w.live.size).toBe(0)
})

test('is a no-op where neither caffeinate nor systemd-inhibit works', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, clock, { platform: 'none' })
  await $.session.start({ cwd: '/work', surface: 'terminal', isInteractive: true })
  await $.turn.start({ text: 'hi', turnId: 't1' })
  await $.tool.call({ tool: 'Bash', command: 'true', agentId: 'bg' } as never)
  await clock.settle()
  expect(w.argvs).toEqual([])
  expect(await modes($, w)).toEqual(['focus'])
})

test('an interrupted turn releases it', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, clock)
  await $.session.start({ cwd: '/work', surface: 'terminal', isInteractive: true })
  await $.turn.start({ text: 'hi', turnId: 't1' })
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: true, turnId: 't1', reason: 'aborted' })
  await letStop(clock)
  expect(w.live.size).toBe(0)
  expect(await modes($, w)).toEqual(['focus'])
})

test('on Linux holds one systemd-inhibit bound to the session during a turn', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, clock, { platform: 'linux' })
  await $.session.start({ cwd: '/work', surface: 'terminal', isInteractive: true })
  await $.turn.start({ text: 'hi', turnId: 't1' })
  expect(w.argvs).toEqual([INHIBIT('sess-1')])
  expect(w.live.size).toBe(1)
  expect(await modes($, w)).toEqual(['focus', '☕'])
})

test('on Linux releases it when the turn ends', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, clock, { platform: 'linux' })
  await $.session.start({ cwd: '/work', surface: 'terminal', isInteractive: true })
  await $.turn.start({ text: 'hi', turnId: 't1' })
  await $.turn.complete({ answer: 'done', durationMs: 1, isAborted: false, turnId: 't1', reason: 'answer' })
  await letStop(clock)
  expect(w.argvs.length).toBe(1)
  expect(w.live.size).toBe(0)
  expect(await modes($, w)).toEqual(['focus'])
})

test('on Linux stays awake while a subagent outlives the turn, then releases', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, clock, { platform: 'linux' })
  await $.session.start({ cwd: '/work', surface: 'terminal', isInteractive: true })
  await $.turn.start({ text: 'hi', turnId: 't1' })
  w.agents = [running('a1')]
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 't1', reason: 'answer' })
  await letStop(clock)
  expect(w.argvs.length).toBe(1)
  expect(w.live.size).toBe(1)
  await clock.advance(15_000)
  expect(w.live.size).toBe(1)
  w.agents = [completed('a1')]
  await clock.advance(15_000)
  await letStop(clock)
  expect(w.live.size).toBe(0)
  expect(await modes($, w)).toEqual(['focus'])
})

test("on Linux each turn's hold names the current session id", async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, clock, { platform: 'linux' })
  await $.session.start({ cwd: '/work', surface: 'terminal', isInteractive: true })
  await $.turn.start({ text: 'a', turnId: 't1' })
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 't1', reason: 'answer' })
  await letStop(clock)
  w.sessionId = 'sess-2'   // a /clear started a new session in the same process
  await $.turn.start({ text: 'b', turnId: 't2' })
  expect(w.argvs).toEqual([INHIBIT('sess-1'), INHIBIT('sess-2')])
})

test('a hold whose process exits on its own clears the label', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, clock, { platform: 'linux', exitsAtOnce: true })
  await $.session.start({ cwd: '/work', surface: 'terminal', isInteractive: true })
  await $.turn.start({ text: 'a', turnId: 't1' })
  await clock.settle()
  expect(w.argvs.length).toBe(1)
  expect(await modes($, w)).toEqual(['focus'])
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 't1', reason: 'answer' })
  await $.turn.start({ text: 'b', turnId: 't2' })
  await clock.settle()   // let the second hold's end clear the label before the mod unloads
  expect(w.argvs.length).toBe(2)
  expect(await modes($, w)).toEqual(['focus'])
})

test("on Linux a caffeinate that isn't macOS's is passed over for systemd-inhibit", async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, clock, { platform: 'linux-caffeine' })
  await $.session.start({ cwd: '/work', surface: 'terminal', isInteractive: true })
  await $.turn.start({ text: 'hi', turnId: 't1' })
  expect(w.argvs).toEqual([INHIBIT('sess-1')])
})

test('on Linux a turn that ends while its session id is being read holds nothing', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, clock, { platform: 'linux', sessionIdAnswer: 'slow' })
  await $.session.start({ cwd: '/work', surface: 'terminal', isInteractive: true })
  const started = $.turn.start({ text: 'hi', turnId: 't1' })
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: true, turnId: 't1', reason: 'aborted' })
  await clock.advance(SESSION_ID_DELAY_MS)
  await started
  await letStop(clock)
  expect(w.live.size).toBe(0)
  expect(await modes($, w)).toEqual(['focus'])
})

test('on Linux a session id that cannot be read still holds', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, clock, { platform: 'linux', sessionIdAnswer: 'fails' })
  await $.session.start({ cwd: '/work', surface: 'terminal', isInteractive: true })
  await $.turn.start({ text: 'hi', turnId: 't1' })
  expect(w.live.size).toBe(1)
  expect(w.argvs[0]?.slice(0, 4)).toEqual(INHIBIT('').slice(0, 4))
})

test('stays awake while a background shell outlives the turn', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, clock)
  await $.session.start({ cwd: '/work', surface: 'terminal', isInteractive: true })
  await $.turn.start({ text: 'run the gate', turnId: 't1' })
  await stopWith($, 't1', [shell('b1')])
  await letStop(clock)
  expect(w.live.size).toBe(1)
  expect(w.argvs.length).toBe(1)
  expect(await modes($, w)).toEqual(['focus', '☕'])
})

test("the turn its notification starts releases it once the shell's done", async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, clock)
  await $.session.start({ cwd: '/work', surface: 'terminal', isInteractive: true })
  await $.turn.start({ text: 'run the gate', turnId: 't1' })
  await stopWith($, 't1', [shell('b1')])
  await $.turn.start({ text: '<task-notification>', turnId: 't2' })
  expect(w.argvs.length).toBe(1)
  await stopWith($, 't2', [])
  await letStop(clock)
  expect(w.live.size).toBe(0)
  expect(await modes($, w)).toEqual(['focus'])
})

test('a monitor or workflow in flight holds as a shell does', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, clock)
  await $.session.start({ cwd: '/work', surface: 'terminal', isInteractive: true })
  await $.turn.start({ text: 'watch', turnId: 't1' })
  await stopWith($, 't1', [{ ...shell('m1'), type: 'monitor', command: undefined }])
  await letStop(clock)
  expect(w.live.size).toBe(1)
  await $.turn.start({ text: 'flow', turnId: 't2' })
  await stopWith($, 't2', [{ ...shell('w1'), type: 'workflow', command: undefined }])
  await letStop(clock)
  expect(w.live.size).toBe(1)
})

test('a background subagent is left to agent.list, not held twice', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, clock)
  await $.session.start({ cwd: '/work', surface: 'terminal', isInteractive: true })
  await $.turn.start({ text: 'hi', turnId: 't1' })
  w.agents = [running('a1')]
  await stopWith($, 't1', [{ ...shell('a1'), type: 'subagent', command: undefined }])
  await letStop(clock)
  expect(w.live.size).toBe(1)
  w.agents = [completed('a1')]
  await clock.advance(15_000)
  await letStop(clock)
  expect(w.live.size).toBe(0)
})

test('a shell and a subagent both outliving the turn hold until both are done', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, clock)
  await $.session.start({ cwd: '/work', surface: 'terminal', isInteractive: true })
  await $.turn.start({ text: 'hi', turnId: 't1' })
  w.agents = [running('a1')]
  await stopWith($, 't1', [shell('b1')])
  w.agents = [completed('a1')]
  await clock.advance(15_000)
  await letStop(clock)
  expect(w.live.size).toBe(1)
  await $.turn.start({ text: '<task-notification>', turnId: 't2' })
  await stopWith($, 't2', [])
  await letStop(clock)
  expect(w.live.size).toBe(0)
})

test('a Stop raised after the turn ended holds again', async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, clock)
  await $.session.start({ cwd: '/work', surface: 'terminal', isInteractive: true })
  await $.turn.start({ text: 'hi', turnId: 't1' })
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 't1', reason: 'answer' })
  await $.classic.Stop({ stop_hook_active: false, background_tasks: [shell('b1')] })
  await letStop(clock)
  expect(w.live.size).toBe(1)
  expect(await modes($, w)).toEqual(['focus', '☕'])
})

test("an aborted turn, which raises no Stop, doesn't keep an earlier Stop's shells", async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, clock)
  await $.session.start({ cwd: '/work', surface: 'terminal', isInteractive: true })
  await $.turn.start({ text: 'hi', turnId: 't1' })
  await stopWith($, 't1', [shell('b1')])
  await $.turn.start({ text: 'again', turnId: 't2' })
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: true, turnId: 't2', reason: 'aborted' })
  await letStop(clock)
  expect(w.live.size).toBe(0)
})

test("a subagent's own Stop doesn't count as the main loop's", async ($, on) => {
  const clock = mock.clock(on)
  const w = world(on, clock)
  await $.session.start({ cwd: '/work', surface: 'terminal', isInteractive: true })
  await $.turn.start({ text: 'hi', turnId: 't1' })
  await $.classic.Stop({ stop_hook_active: false, agent_id: 'a1', background_tasks: [shell('b1')] })
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 't1', reason: 'answer' })
  await letStop(clock)
  expect(w.live.size).toBe(0)
})
