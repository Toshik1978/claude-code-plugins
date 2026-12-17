// The run checkpoint: its settings, the executor tracking and the arming at a boundary, driven
// against a fake `br`, a fake `$.session.usage()` and `$.session.surfaces()`, and a Bash stand-in
// whose exit code and stderr each test sets. The plugin's own hooks run (a test file's copy of the module is apart from the plugin's,
// and a test's hooks cannot call `$`), so the run's state is read from the engine's store, where
// the plugin keeps it. The plugin's `userConfig` is declared in plugin.json; a test sets it with
// `test(name, { options }, body)`.
import { expect, mock, test } from 'claude-code/testing'
import type { AgentInfo, On, RenderSurface } from 'claude-code'
import type { Engine } from 'claude-code/testing'
import { CHECKPOINT_NOTE, COMPACT_RETRY_MS, checkpointOptions, compactInstructions, resumePrompt } from '../hooks/checkpoint'

type Bead = { id: string; status: string; type?: string; labels?: string[] }

type World = {
  tokens: number | undefined  // the context window's fill, as $.session.usage() reports it
  exitCode: number            // the Bash stand-in's exit code
  errored: boolean            // true: the Bash stand-in reports the errored result the real tool gives on a non-zero exit
  stderr: string              // the Bash stand-in's stderr
  surfaces: RenderSurface[]   // what $.session.surfaces() reports: `terminal` under the REPL, none headless
  skillErrored: boolean       // true: the Skill stand-in reports an error
  hasBr: boolean
  brFails: boolean
  beads: Bead[]
  written: Map<string, unknown>  // the last value the plugin wrote to each of its state keys
  // How $.session.compact answers: compacted, vetoed, or failed. A failing stand-in throws, is
  // skipped, and the engine's own bottom (no live conversation under test) rejects the call, as a
  // compaction refused mid-turn rejects. `failTimes` failures come first, whatever the mode.
  compaction: 'compacted' | 'skip' | 'fails'
  failTimes: number
  agents: AgentInfo[]            // what $.agent.list() reports
  calls: string[]                // `compact <instructions>` and `submit <text>`, in order
  logs: string[]                 // the plugin's $.ui.log lines
  debug: string[]                // the plugin's $.ui.log lines sent to the debug log
  store: Map<string, unknown>    // the plugin's $.store, kept between sessions
  files: Map<string, string>     // what $.fs.read finds: a background task's output file
  backgroundTask: string | undefined  // set: the Bash stand-in reports the call moved to the background under this id
}

const taskOutput = (id: string) => `/tmp/tasks/${id}.output`
const csv = (beads: Bead[]) => ['id,status', ...beads.map(b => `${b.id},${b.status}`)].join('\n') + '\n'
const ok = (stdout: string) => ({ value: { exitCode: 0, stdout, stderr: '', isStdoutTruncated: false, isStderrTruncated: false } })

// Beneath the checkpoint: the host's answers to every event the hooks pass through, and a fake br.
function world(on: On): World {
  const w: World = {
    tokens: 300000, exitCode: 0, errored: false, stderr: '', surfaces: ['terminal'], skillErrored: false, hasBr: true, brFails: false, beads: [], written: new Map(),
    compaction: 'compacted', failTimes: 0, agents: [], calls: [], logs: [], debug: [], store: new Map(), files: new Map(),
    backgroundTask: undefined,
  }
  on('session.start', ($, e) => ({ cwd: e.cwd }))
  // The plugin's state writes, observed on their way to the store.
  on('state.set', ($, e, next) => (w.written.set(e.key, e.value), next(e)))
  on('turn.complete', ($, e) => ({ text: e.answer }))
  on('turn.step', async function* (_$, e) {
    return { turnId: e.turnId, index: e.index, answer: '', toolUses: [], stopReason: 'end_turn', usage: null }
  })
  on('tool.call', (_$, e) => {
    if (e.tool === 'Skill' && w.skillErrored) return { isError: true, result: 'no such skill', text: 'no such skill' } as never
    if (e.tool === 'Bash' && (w.backgroundTask !== undefined || (e as { run_in_background?: boolean }).run_in_background === true)) {
      const id = w.backgroundTask ?? 'b-explicit'
      const text = `Command running in background with ID: ${id}. Output is being written to: ${taskOutput(id)}`
      return { result: { stdout: '', stderr: '', interrupted: false, backgroundTaskId: id }, text } as never
    }
    if (e.tool === 'Bash' && w.errored) return { isError: true, result: `Exit code ${w.exitCode}`, text: `Exit code ${w.exitCode}` } as never
    return { result: { stdout: 'abc1234\n', stderr: w.stderr, interrupted: false, exitCode: w.exitCode } as never }
  })
  on('session.compact', (_$, e) => {
    w.calls.push(`compact ${e.instructions}`)
    if (w.failTimes > 0 || w.compaction === 'fails') {
      w.failTimes--
      throw new Error('a turn is in flight; the conversation compacts between turns')
    }
    if (w.compaction === 'skip') return { skip: 'vetoed by a test hook' }
    return { messages: [{ role: 'user', text: 'the summary', toolUses: [] }] }
  })
  on('prompt.submit', (_$, e) => (w.calls.push(`submit ${e.text}`), { text: e.text }))
  on('agent.list', () => ({ value: w.agents }))
  on('ui.log', (_$, e) => ((e.to === 'debug' ? w.debug : w.logs).push(e.text), { value: undefined }))
  on('store.get', (_$, e) => ({ value: w.store.get(e.key) }))
  on('store.set', (_$, e) => (w.store.set(e.key, e.value), { value: undefined }))
  on('store.delete', (_$, e) => (w.store.delete(e.key), { value: undefined }))
  on('fs.read', (_$, e) => {
    const text = w.files.get(e.path)
    if (text === undefined) throw new Error(`ENOENT: ${e.path}`)
    return { value: text }
  })
  on('session.surfaces', () => ({ value: w.surfaces }))
  on('session.usage', () => ({ value: { startedAt: 0, context: { tokens: w.tokens, window: 1000000 }, rateLimits: [] } }))
  // The checkpoint hooks command.run unmatched, so the stand-in below it answers per command.
  for (const command of ['superpowers:subagent-driven-development', 'superpowers:brainstorming', 'compact', 'clear']) {
    on('command.run', { command }, () => ({ text: '' }))
  }
  on('process.run', (_$, e) => {
    const argv = [...e.argv]
    if (argv[0] !== 'br' || !w.hasBr) return { deny: `${argv[0]}: command not found` }
    if (w.brFails) return { value: { exitCode: 1, stdout: '', stderr: 'no .beads', isStdoutTruncated: false, isStderrTruncated: false } }
    const has = (flag: string, value: string) => argv.some((a, i) => a === flag && argv[i + 1] === value)
    if (has('--type', 'epic') && has('--label', 'sp-active')) {
      return ok(JSON.stringify({ issues: w.beads.filter(b => b.labels?.includes('sp-active')) }))
    }
    for (const type of ['feature', 'task']) {
      if (has('--type', type) && has('--format', 'csv') && has('--fields', 'id,status') && argv.includes('--all') && !argv.includes('--json')) {
        return ok(csv(w.beads.filter(b => b.type === type)))
      }
      if (has('--type', type) && has('--format', 'csv') && has('--fields', 'id,status') && !argv.includes('--all') && !argv.includes('--json')) {
        return ok(csv(w.beads.filter(b => b.type === type && b.status !== 'closed')))
      }
    }
    return { deny: `unexpected br call: ${argv.join(' ')}` }
  })
  current = w
  return w
}

// The run's state, as the plugin last wrote it to the engine's store (null before any write).
let current: World
const executor = (): unknown => current.written.get('executor') ?? null
const armed = (): unknown => current.written.get('armed') ?? null

const START = { cwd: '/work', surface: 'terminal', isInteractive: true } as const
const bash = (command: string, agentId?: string) => ({ tool: 'Bash', command, ...(agentId ? { agentId } : {}) }) as never
const skill = (name: string, agentId?: string) => ({ tool: 'Skill', skill: name, ...(agentId ? { agentId } : {}) }) as never
const slash = (command: string) => ({ command, args: '', origin: { kind: 'composer' }, presentation: { layout: 'main', width: 80 } }) as never

// The next model request goes out: the model reads what the calls before it returned, a note included.
async function step($: Engine, agentId?: string): Promise<void> {
  const request = { turnId: 't1', index: 1, model: 'opus', messageCount: 3, ...(agentId ? { agentId } : {}) } as never
  for await (const _ of $.turn.step(request)) { /* drained */ }
}

test('a Skill call to subagent-driven-development or executing-plans records the executor', async ($, on) => {
  world(on)
  await $.session.start(START)
  expect(executor()).toBe(null)
  await $.tool.call(skill('superpowers:subagent-driven-development'))
  expect(executor()).toBe('subagent-driven-development')
  await $.tool.call(skill('superpowers:executing-plans'))
  expect(executor()).toBe('executing-plans')
  await $.tool.call(skill('subagent-driven-development'))
  expect(executor()).toBe('subagent-driven-development')
})

test('a Skill call to brainstorming or writing-plans clears the executor: new work starts', async ($, on) => {
  world(on)
  await $.session.start(START)
  for (const next of ['superpowers:brainstorming', 'superpowers:writing-plans']) {
    await $.tool.call(skill('superpowers:subagent-driven-development'))
    await $.tool.call(skill(next))
    expect(executor(), next).toBe(null)
  }
})

test('the skills a run invokes along the way keep the executor', async ($, on) => {
  world(on)
  await $.session.start(START)
  await $.tool.call(skill('superpowers:executing-plans'))
  for (const along of [
    'superpowers:test-driven-development', 'superpowers:systematic-debugging', 'superpowers:requesting-code-review',
    'superpowers:receiving-code-review', 'superpowers:verification-before-completion', 'superpowers:finishing-a-development-branch',
  ]) {
    await $.tool.call(skill(along))
    expect(executor(), along).toBe('executing-plans')
  }
})

test("another plugin's skill leaves the executor alone, and never records one", async ($, on) => {
  world(on)
  await $.session.start(START)
  await $.tool.call(skill('other:subagent-driven-development'))   // another plugin's skill of that name
  expect(executor()).toBe(null)
  await $.tool.call(skill('superpowers:executing-plans'))
  await $.tool.call(skill('other:subagent-driven-development'))
  await $.tool.call(skill('pdf'))
  expect(executor()).toBe('executing-plans')
})

test('typing the slash command records the executor too', async ($, on) => {
  world(on)
  await $.session.start(START)
  await $.command.run(slash('superpowers:subagent-driven-development'))
  expect(executor()).toBe('subagent-driven-development')
  await $.command.run(slash('compact'))
  expect(executor()).toBe('subagent-driven-development')
  await $.command.run(slash('superpowers:brainstorming'))
  expect(executor()).toBe(null)
})

test("a subagent's Skill call changes nothing", async ($, on) => {
  world(on)
  await $.session.start(START)
  await $.tool.call(skill('superpowers:executing-plans'))
  await $.tool.call(skill('superpowers:brainstorming', 'agent-1'))
  expect(executor()).toBe('executing-plans')
  await $.tool.call(skill('superpowers:subagent-driven-development', 'agent-1'))
  expect(executor()).toBe('executing-plans')
})

test('options default to 250000 / feature, with a bad value falling back to its default', async () => {
  const fallback = { compactThreshold: 250000, checkpointAt: 'feature' }
  expect(checkpointOptions({})).toEqual(fallback)
  expect(checkpointOptions({ compactThreshold: -1, checkpointAt: 'sprint' })).toEqual(fallback)
  expect(checkpointOptions({ compactThreshold: 'lots', checkpointAt: true })).toEqual(fallback)
  expect(checkpointOptions({ compactThreshold: NaN })).toEqual(fallback)
})

test('options are read from userConfig', async () => {
  expect(checkpointOptions({ compactThreshold: 0, checkpointAt: 'task' })).toEqual({ compactThreshold: 0, checkpointAt: 'task' })
  expect(checkpointOptions({ compactThreshold: 1000 })).toEqual({ compactThreshold: 1000, checkpointAt: 'feature' })
})

test('a numeric string for compactThreshold counts; a blank or non-numeric one does not', async () => {
  expect(checkpointOptions({ compactThreshold: '250000' }).compactThreshold).toBe(250000)
  expect(checkpointOptions({ compactThreshold: ' 1000 ' }).compactThreshold).toBe(1000)
  expect(checkpointOptions({ compactThreshold: '0' }).compactThreshold).toBe(0)
  for (const bad of ['', '  ', 'lots', '-5', 'Infinity', '12abc']) {
    expect(checkpointOptions({ compactThreshold: bad }).compactThreshold, bad).toBe(250000)
  }
})

test('the /clear command forgets the executor and any armed checkpoint', async ($, on) => {
  const w = world(on)
  w.beads = [epic, feature('ccp-1.1', 'closed'), feature('ccp-1.2')]
  await $.session.start(START)
  await $.tool.call(skill('superpowers:subagent-driven-development'))
  await $.tool.call(bash(CLOSE_FEATURE))
  expect(armed()).not.toBe(null)
  await $.command.run(slash('compact'))
  expect(executor()).toBe('subagent-driven-development')
  await $.command.run(slash('clear'))
  expect(executor()).toBe(null)
  expect(armed()).toBe(null)
})

test('a failed Skill call does not change the executor', async ($, on) => {
  const w = world(on)
  await $.session.start(START)
  await $.tool.call(skill('superpowers:subagent-driven-development'))
  w.skillErrored = true
  await $.tool.call(skill('superpowers:brainstorming'))
  expect(executor()).toBe('subagent-driven-development')
  await $.tool.call(skill('superpowers:executing-plans'))
  expect(executor()).toBe('subagent-driven-development')
})

// ---- arming ----

const epic: Bead = { id: 'ccp-1', status: 'in_progress', labels: ['sp-active'] }
const feature = (id: string, status = 'open'): Bead => ({ id, status, type: 'feature' })
const task = (id: string, status = 'open'): Bead => ({ id, status, type: 'task' })
const CLOSE_FEATURE = 'bash skills/subagent-driven-development/scripts/close-feature ccp-1.1 done abc123 "feat: x"'
const CLOSE_TASK = 'bash skills/subagent-driven-development/scripts/close-task ccp-1.1.1 done'
const TASK_DONE = 'bash skills/executing-plans/scripts/task-done ccp-1.1.1'

// A run in flight: the executor skill invoked, an active epic with a second feature still open.
async function running($: Engine, on: On): Promise<World> {
  const w = world(on)
  w.beads = [epic, feature('ccp-1.1', 'closed'), feature('ccp-1.2'), task('ccp-1.2.1')]
  await $.session.start(START)
  await $.tool.call(skill('superpowers:subagent-driven-development'))
  return w
}

// What the model reads after the result.
const notes = (ran: unknown): string => ((ran as { context?: string[] }).context ?? []).join('\n')

test('CHECKPOINT_NOTE tells the controller to end its turn with one line and make no further call', () => {
  expect(CHECKPOINT_NOTE.startsWith('superpowers checkpoint:')).toBe(true)
  expect(CHECKPOINT_NOTE).toContain('`Checkpoint: <epic-id>`')
  expect(CHECKPOINT_NOTE).toContain('exactly one line')
  expect(CHECKPOINT_NOTE).toContain('compact and resume on its own')
  expect(CHECKPOINT_NOTE).toContain('no further tool call')
})

test('arms on a main-thread close-feature exiting 0 at or above the threshold, and appends CHECKPOINT_NOTE to the result', async ($, on) => {
  await running($, on)
  const ran = await $.tool.call(bash(CLOSE_FEATURE))
  expect(notes(ran)).toContain('superpowers checkpoint:')
  expect(notes(ran)).toContain(CHECKPOINT_NOTE)
  expect(notes(ran)).toContain('Epic: ccp-1.')
  expect((ran as { result: { stdout: string } }).result.stdout).toBe('abc1234\n')   // the collapsed SHA is untouched
  expect(armed()).toEqual({ epicId: 'ccp-1', executor: 'subagent-driven-development' })
})

test('arms when the boundary script ends a compound command, and under executing-plans', async ($, on) => {
  const w = await running($, on)
  await $.tool.call(skill('superpowers:executing-plans'))
  w.beads.push(task('ccp-1.2.2'))
  await $.tool.call(bash(`cd /work && ${CLOSE_FEATURE}`))
  expect(armed()).toEqual({ epicId: 'ccp-1', executor: 'executing-plans' })
})

test('arms on the script run bare, through bash or sh, or behind a path', async ($, on) => {
  await running($, on)
  for (const command of [
    'close-feature ccp-1.1 done abc123 "feat: x"',
    'bash /x/scripts/close-feature ccp-1.1 done abc123 "feat: x"',
    'sh ./scripts/close-feature ccp-1.1 done abc123',
    '/x/scripts/close-feature ccp-1.1 done abc123',
    'cd repo && bash /x/scripts/close-feature ccp-1.1 done abc123 "feat: a; b | c"',
    'git status; bash "/a dir/scripts/close-feature" ccp-1.1 done abc123',
    `${CLOSE_FEATURE} 2>&1`,       // a redirect's `&` is not a separator
    `${CLOSE_FEATURE} &>/dev/null`,
    `${CLOSE_FEATURE} >/tmp/log 2>&1`,
  ]) {
    await $.tool.call(bash('git status'))
    expect(notes(await $.tool.call(bash(command))), command).toContain('superpowers checkpoint:')
  }
})

test('arms when the close is piped on or followed by other commands, once br shows the bead closed', async ($, on) => {
  const w = await running($, on)
  w.exitCode = 1          // the exit code is the last command's, not the close's
  w.errored = true
  for (const command of [
    `${CLOSE_FEATURE} | tail -1`,
    `${CLOSE_FEATURE}; echo done`,
    `${CLOSE_FEATURE} && echo ok`,
    `${CLOSE_FEATURE} || true`,
    // As a run wrote them: filtered output, then more work in the same call.
    `export SKIP=$(cat ids) && cd /work && ${CLOSE_FEATURE} 2>&1 | grep -vE 'Skipped$'; echo "exit \${PIPESTATUS[0]}"; git log --oneline -3`,
    `${CLOSE_FEATURE} 2>&1 | grep -v Passed; git rev-parse HEAD > base; br update ccp-1.2 --status in_progress >/dev/null; bash /x/task-start ccp-1.2.1`,
    `SKIP=1 ${CLOSE_FEATURE} | cat`,
  ]) {
    await $.tool.call(bash('git status'))
    expect(notes(await $.tool.call(bash(command))), command).toContain('superpowers checkpoint:')
    expect(armed(), command).toEqual({ epicId: 'ccp-1', executor: 'subagent-driven-development' })
  }
})

test('a close piped on or followed does not arm while br shows the bead open, or when the script reported a problem', async ($, on) => {
  const w = await running($, on)
  w.beads[1] = feature('ccp-1.1')   // refused: the bead is still open
  expect(notes(await $.tool.call(bash(`${CLOSE_FEATURE} | tail -3`)))).toBe('')
  w.beads[1] = feature('ccp-1.1', 'closed')
  // Closed without collapsing (exit 2): the script says so on stderr, however the line goes on.
  w.stderr = 'close-feature: closed ccp-1.1; the collapse commit failed — HEAD restored to abc1234.\n'
  expect(notes(await $.tool.call(bash(`${CLOSE_FEATURE}; git log -1`)))).toBe('')
  w.stderr = ''
  w.beads = w.beads.filter(b => b.id !== 'ccp-1.1')   // an id br does not know
  expect(notes(await $.tool.call(bash(`${CLOSE_FEATURE}; git log -1`)))).toBe('')
  expect(armed()).toBe(null)
})

test('does not arm on a command that only mentions the boundary script, or backgrounds it', async ($, on) => {
  await running($, on)
  for (const command of [
    'git log --grep close-feature',
    'echo close-feature',
    'git commit -m "wip; close-feature ccp-1.1"',
    `${CLOSE_FEATURE} &`,          // backgrounded: the shell's exit 0 comes before the close ran
    `${CLOSE_FEATURE} & wait`,
    `${CLOSE_FEATURE} &\n`,
  ]) {
    expect(notes(await $.tool.call(bash(command))), command).toBe('')
    expect(armed(), command).toBe(null)
  }
})

test("does not arm on a close run with the Bash tool's run_in_background: its result comes before the close ran", async ($, on) => {
  await running($, on)
  const ran = await $.tool.call({ tool: 'Bash', command: CLOSE_FEATURE, run_in_background: true } as never)
  expect(notes(ran)).toBe('')
  expect(armed()).toBe(null)
})

test('a headless session (-p or the SDK) never arms: it draws on no surface', async ($, on) => {
  const w = world(on)
  w.beads = [epic, feature('ccp-1.1', 'closed'), feature('ccp-1.2')]
  w.surfaces = []
  await $.session.start({ ...START, surface: null, isInteractive: false })
  await $.tool.call(skill('superpowers:subagent-driven-development'))
  expect(notes(await $.tool.call(bash(CLOSE_FEATURE)))).toBe('')
  expect(armed()).toBe(null)
})

test('a mod loaded mid-session (/reload-plugins: no session.start) still arms under the REPL', async ($, on) => {
  const w = world(on)
  w.beads = [epic, feature('ccp-1.1', 'closed'), feature('ccp-1.2')]
  await $.tool.call(skill('superpowers:subagent-driven-development'))
  expect(notes(await $.tool.call(bash(CLOSE_FEATURE)))).toContain('superpowers checkpoint:')
  expect(armed()).toEqual({ epicId: 'ccp-1', executor: 'subagent-driven-development' })
})

test('does not arm below the threshold', async ($, on) => {
  const w = await running($, on)
  w.tokens = 249999
  const ran = await $.tool.call(bash(CLOSE_FEATURE))
  expect(notes(ran)).toBe('')
  expect(armed()).toBe(null)
  w.tokens = 250000
  await $.tool.call(bash(CLOSE_FEATURE))
  expect(armed()).not.toBe(null)
})

test("does not arm on exit 1 or exit 2 when the close ends the command: its exit code is the close's", async ($, on) => {
  const w = await running($, on)
  for (const errored of [false, true]) {   // the exit code as a record field, and as the errored result the real tool gives
    for (const exitCode of [1, 2]) {
      w.exitCode = exitCode
      w.errored = errored
      const ran = await $.tool.call(bash(CLOSE_FEATURE))
      expect(notes(ran), `exit ${exitCode} errored ${errored}`).toBe('')
      expect(armed()).toBe(null)
    }
  }
})

test("does not arm on a subagent's call", async ($, on) => {
  await running($, on)
  const ran = await $.tool.call(bash(CLOSE_FEATURE, 'agent-1'))
  expect(notes(ran)).toBe('')
  expect(armed()).toBe(null)
})

test("a subagent's call does not disarm", async ($, on) => {
  await running($, on)
  await $.tool.call(bash(CLOSE_FEATURE))
  await $.tool.call(bash('git status', 'agent-1'))
  expect(armed()).not.toBe(null)
})

test('does not arm without a recorded executor, or once brainstorming followed it', async ($, on) => {
  const w = world(on)
  w.beads = [epic, feature('ccp-1.1', 'closed'), feature('ccp-1.2')]
  await $.session.start(START)
  expect(notes(await $.tool.call(bash(CLOSE_FEATURE)))).toBe('')
  expect(armed()).toBe(null)
  await $.tool.call(skill('superpowers:subagent-driven-development'))
  await $.tool.call(skill('superpowers:brainstorming'))
  expect(notes(await $.tool.call(bash(CLOSE_FEATURE)))).toBe('')
  expect(armed()).toBe(null)
})

test('does not arm without an active epic, or when no open feature remains', async ($, on) => {
  const w = await running($, on)
  w.beads = [feature('ccp-1.1', 'closed'), feature('ccp-1.2')]   // no active epic
  expect(notes(await $.tool.call(bash(CLOSE_FEATURE)))).toBe('')
  w.beads = [{ ...epic, status: 'closed' }, feature('ccp-1.2')]
  expect(notes(await $.tool.call(bash(CLOSE_FEATURE)))).toBe('')
  w.beads = [epic, feature('ccp-1.2', 'closed'), feature('ccp-9.1')]   // the last feature closed; another epic's is not ours
  expect(notes(await $.tool.call(bash(CLOSE_FEATURE)))).toBe('')
  expect(armed()).toBe(null)
})

test('threshold 0 arms at every boundary', { options: { compactThreshold: 0 } }, async ($, on) => {
  const w = await running($, on)
  w.tokens = 1
  expect(notes(await $.tool.call(bash(CLOSE_FEATURE)))).toContain('superpowers checkpoint:')
  w.tokens = undefined   // a fresh window has no reading yet
  await step($)
  await $.tool.call(bash('git status'))
  expect(armed()).toBe(null)
  expect(notes(await $.tool.call(bash(CLOSE_FEATURE)))).toContain('superpowers checkpoint:')
})

test('checkpointAt task arms on close-task and task-done while their feature has an open task left', { options: { checkpointAt: 'task' } }, async ($, on) => {
  const w = await running($, on)
  w.beads = [epic, feature('ccp-1.1'), task('ccp-1.1.1', 'closed'), task('ccp-1.1.2')]
  for (const command of [CLOSE_TASK, TASK_DONE, 'close-task ccp-1.1.1 done', 'sh /x/task-done ccp-1.1.1 abc123 -- npm test']) {
    await $.tool.call(bash('git status'))
    expect(notes(await $.tool.call(bash(command))), command).toContain('superpowers checkpoint:')
    expect(armed()).toEqual({ epicId: 'ccp-1', executor: 'subagent-driven-development' })
  }
  await step($)
  await $.tool.call(bash('git status'))
  w.beads = [epic, feature('ccp-1.1'), task('ccp-1.1.1', 'closed')]   // no open task left
  expect(notes(await $.tool.call(bash(CLOSE_TASK)))).toBe('')
  expect(armed()).toBe(null)
})

test("checkpointAt task: a task close that leaves its feature with no open task waits for the feature's close-feature", { options: { checkpointAt: 'task' } }, async ($, on) => {
  const w = await running($, on)
  // ccp-1.1's last task just closed; the next feature still has work, but ccp-1.1 is not collapsed yet.
  w.beads = [epic, feature('ccp-1.1'), task('ccp-1.1.1', 'closed'), feature('ccp-1.2'), task('ccp-1.2.1')]
  for (const command of [CLOSE_TASK, TASK_DONE, 'close-task ccp-1.1.1 done', 'cd /work && bash "/a dir/close-task" ccp-1.1.1 done abc123']) {
    expect(notes(await $.tool.call(bash(command))), command).toBe('')
    expect(armed(), command).toBe(null)
  }
  w.beads[1] = feature('ccp-1.1', 'closed')
  expect(notes(await $.tool.call(bash(CLOSE_FEATURE)))).toContain('superpowers checkpoint:')
  expect(armed()).toEqual({ epicId: 'ccp-1', executor: 'subagent-driven-development' })
})

test('checkpointAt task: the last feature closing does not arm', { options: { checkpointAt: 'task' } }, async ($, on) => {
  const w = await running($, on)
  w.beads = [epic, feature('ccp-1.1', 'closed'), task('ccp-1.1.1', 'closed'), feature('ccp-1.2', 'closed'), task('ccp-1.2.1', 'closed'), task('ccp-9.1.1')]
  expect(notes(await $.tool.call(bash(CLOSE_FEATURE)))).toBe('')
  expect(notes(await $.tool.call(bash(CLOSE_TASK)))).toBe('')
  expect(armed()).toBe(null)
})

test('checkpointAt task: a task straight under the epic has no feature to wait for', { options: { checkpointAt: 'task' } }, async ($, on) => {
  const w = await running($, on)
  w.beads = [epic, task('ccp-1.1', 'closed'), task('ccp-1.2')]
  for (const command of ['close-task ccp-1.1 done', 'bash /x/task-done ccp-1.1 abc123 -- npm test']) {
    await $.tool.call(bash('git status'))
    expect(notes(await $.tool.call(bash(command))), command).toContain('superpowers checkpoint:')
  }
  await step($)
  await $.tool.call(bash('git status'))
  w.beads = [epic, task('ccp-1.1', 'closed')]   // the epic's last task
  expect(notes(await $.tool.call(bash('close-task ccp-1.1 done')))).toBe('')
  expect(armed()).toBe(null)
})

test("checkpointAt task: a task close that does not name one of the active epic's tasks does not arm", { options: { checkpointAt: 'task' } }, async ($, on) => {
  const w = await running($, on)
  w.beads = [epic, feature('ccp-1.1'), task('ccp-1.1.1', 'closed'), task('ccp-1.1.2')]
  for (const command of ['close-task "$TASK" done', 'close-task', 'close-task ccp-9.1.1 done', 'close-task ccp-1 done']) {
    expect(notes(await $.tool.call(bash(command))), command).toBe('')
    expect(armed(), command).toBe(null)
  }
})

test('checkpointAt task: does not arm when br is missing or fails', { options: { checkpointAt: 'task' } }, async ($, on) => {
  const w = await running($, on)
  w.beads = [epic, feature('ccp-1.1'), task('ccp-1.1.1', 'closed'), task('ccp-1.1.2')]
  w.hasBr = false
  expect(notes(await $.tool.call(bash(CLOSE_TASK)))).toBe('')
  w.hasBr = true
  w.brFails = true
  expect(notes(await $.tool.call(bash(CLOSE_TASK)))).toBe('')
  expect(notes(await $.tool.call(bash(CLOSE_FEATURE)))).toBe('')
  expect(armed()).toBe(null)
})

test('checkpointAt feature ignores close-task', async ($, on) => {
  await running($, on)
  expect(notes(await $.tool.call(bash(CLOSE_TASK)))).toBe('')
  expect(notes(await $.tool.call(bash(TASK_DONE)))).toBe('')
  expect(armed()).toBe(null)
})

test('a command that only has a boundary name inside a longer word does not arm', async ($, on) => {
  await running($, on)
  for (const command of ['cat notes-close-feature.md', 'ls close-features/']) {
    expect(notes(await $.tool.call(bash(command))), command).toBe('')
  }
})

test('a main-thread tool call made after the model read the note disarms', async ($, on) => {
  await running($, on)
  for (const further of [bash('git status'), skill('superpowers:subagent-driven-development'), { tool: 'Read', file_path: '/a' } as never, { tool: 'Agent', prompt: 'x' } as never]) {
    await $.tool.call(bash(CLOSE_FEATURE))
    expect(armed()).not.toBe(null)
    await step($)
    await $.tool.call(further)
    expect(armed()).toBe(null)
  }
})

// The calls of one message run one after the other, all chosen before any result is read: the note
// stands, so the checkpoint must too, or the controller ends its turn and nothing resumes it.
test("the calls sent in the close's own message do not disarm: the model has not read the note yet", async ($, on) => {
  const clock = mock.clock(on)
  const w = await running($, on)
  expect(notes(await $.tool.call(bash(CLOSE_FEATURE)))).toContain(CHECKPOINT_NOTE)
  await $.tool.call({ tool: 'Agent', prompt: 'the next task' } as never)
  await $.tool.call({ tool: 'Yield' } as never)
  await $.tool.call(bash('git status'))
  await $.tool.call(skill('superpowers:test-driven-development'))
  expect(armed()).not.toBe(null)
  await step($)                      // reads the note, answers `Checkpoint: ccp-1`
  await $.turn.complete(turnEnd())
  await clock.settle()
  expect(w.calls).toEqual([`compact ${compactInstructions('ccp-1', SDD)}`, `submit ${resumePrompt('ccp-1', SDD)}`])
  expect(armed()).toBe(null)
})

test("a subagent's model request does not count as the note being read", async ($, on) => {
  await running($, on)
  await $.tool.call(bash(CLOSE_FEATURE))
  await step($, 'agent-1')
  await $.tool.call({ tool: 'Yield' } as never)
  expect(armed()).not.toBe(null)
})

test('does not arm when br is missing or fails', async ($, on) => {
  const w = await running($, on)
  w.hasBr = false
  expect(notes(await $.tool.call(bash(CLOSE_FEATURE)))).toBe('')
  w.hasBr = true
  w.brFails = true
  expect(notes(await $.tool.call(bash(CLOSE_FEATURE)))).toBe('')
  expect(armed()).toBe(null)
})

// ---- an executor recovered from the store ----

test("invoking an executor records it for the active epic in the plugin's store", async ($, on) => {
  const w = await running($, on)
  expect(w.store.get('executor:ccp-1')).toBe('subagent-driven-development')
  await $.tool.call(skill('superpowers:executing-plans'))
  expect(w.store.get('executor:ccp-1')).toBe('executing-plans')
})

test('a session that never saw the executor (resumed, reloaded, compacted) arms with the one stored for the epic', async ($, on) => {
  const w = world(on)
  w.beads = [epic, feature('ccp-1.1', 'closed'), feature('ccp-1.2')]
  w.store.set('executor:ccp-1', 'executing-plans')
  await $.session.start(START)
  expect(notes(await $.tool.call(bash(CLOSE_FEATURE)))).toContain('superpowers checkpoint:')
  expect(armed()).toEqual({ epicId: 'ccp-1', executor: 'executing-plans' })
})

test("another epic's stored executor does not count", async ($, on) => {
  const w = world(on)
  w.beads = [epic, feature('ccp-1.1', 'closed'), feature('ccp-1.2')]
  w.store.set('executor:ccp-9', 'executing-plans')
  await $.session.start(START)
  expect(notes(await $.tool.call(bash(CLOSE_FEATURE)))).toBe('')
  expect(armed()).toBe(null)
})

test("brainstorming or writing-plans forgets the active epic's stored executor", async ($, on) => {
  const w = await running($, on)
  await $.tool.call(skill('superpowers:brainstorming'))
  expect(w.store.has('executor:ccp-1')).toBe(false)
  expect(notes(await $.tool.call(bash(CLOSE_FEATURE)))).toBe('')
})

// ---- a close run in the background ----

const notification = (id: string, status = 'completed', exitCode = 0) =>
  `<task-notification>\n<task-id>${id}</task-id>\n<tool-use-id>toolu_1</tool-use-id>\n` +
  `<output-file>${taskOutput(id)}</output-file>\n<status>${status}</status>\n` +
  `<summary>Background command "close" ${status} (exit code ${exitCode})</summary>\n</task-notification>`
const notify = ($: Engine, id: string, status?: string, exitCode?: number) =>
  $.prompt.submit({ text: notification(id, status, exitCode) } as never)

test('a close moved to the background arms at the first main-thread call after its notification', async ($, on) => {
  const w = await running($, on)
  w.backgroundTask = 'b1'
  expect(notes(await $.tool.call(bash(CLOSE_FEATURE)))).toBe('')   // its result comes before the close ran
  w.backgroundTask = undefined
  expect(notes(await $.tool.call(bash('git status')))).toBe('')    // still running: br shows it closed mid-collapse
  expect(armed()).toBe(null)
  await notify($, 'b1')
  const ran = await $.tool.call({ tool: 'Read', file_path: taskOutput('b1') } as never)
  expect(notes(ran)).toContain(CHECKPOINT_NOTE)
  expect(notes(ran)).toContain('Epic: ccp-1.')
  expect(armed()).toEqual({ epicId: 'ccp-1', executor: 'subagent-driven-development' })
  await step($)
  expect(notes(await $.tool.call(bash('git status')))).toBe('')    // once: the next call disarms and does not re-arm
  expect(armed()).toBe(null)
})

test("a close run with the Bash tool's run_in_background arms after its notification too", async ($, on) => {
  await running($, on)
  expect(notes(await $.tool.call({ tool: 'Bash', command: CLOSE_FEATURE, run_in_background: true } as never))).toBe('')
  await notify($, 'b-explicit')
  expect(notes(await $.tool.call(bash('git log -1')))).toContain('superpowers checkpoint:')
})

test("another task's notification does not arm a backgrounded close", async ($, on) => {
  const w = await running($, on)
  w.backgroundTask = 'b1'
  await $.tool.call(bash(CLOSE_FEATURE))
  w.backgroundTask = undefined
  await notify($, 'b2')
  expect(notes(await $.tool.call(bash('git status')))).toBe('')
  await notify($, 'b1')
  expect(notes(await $.tool.call(bash('git status')))).toContain('superpowers checkpoint:')
})

test('a backgrounded close that failed, exited non-zero at the line end, or reported a problem does not arm', async ($, on) => {
  const w = await running($, on)
  const cases: [string, string, (id: string) => Promise<unknown>][] = [
    ['failed', CLOSE_FEATURE, id => notify($, id, 'failed', 1)],
    ['killed', CLOSE_FEATURE, id => notify($, id, 'killed')],
    ['exit 2', CLOSE_FEATURE, id => notify($, id, 'completed', 2)],
    ['reported', `${CLOSE_FEATURE}; echo exit=$?`, id => {
      w.files.set(taskOutput(id), 'close-feature: closed ccp-1.1; the collapse commit failed — HEAD restored to abc1234.\nexit=2\n')
      return notify($, id)
    }],
  ]
  for (const [name, command, finish] of cases) {
    w.backgroundTask = `b-${name}`
    await $.tool.call(bash(command))
    w.backgroundTask = undefined
    await finish(`b-${name}`)
    expect(notes(await $.tool.call(bash('git status'))), name).toBe('')
    expect(armed(), name).toBe(null)
  }
})

test('a backgrounded close followed by other commands arms on a completed notification whatever the exit code', async ($, on) => {
  const w = await running($, on)
  w.backgroundTask = 'b1'
  await $.tool.call(bash(`${CLOSE_FEATURE}; git log -1 | grep nothing`))
  w.backgroundTask = undefined
  w.files.set(taskOutput('b1'), 'abc1234\n')
  await notify($, 'b1', 'completed', 1)
  expect(notes(await $.tool.call(bash('git status')))).toContain('superpowers checkpoint:')
})

test('a backgrounded close still runs the gates when it finishes: below the threshold it does not arm', async ($, on) => {
  const w = await running($, on)
  w.backgroundTask = 'b1'
  await $.tool.call(bash(CLOSE_FEATURE))
  w.backgroundTask = undefined
  w.tokens = 1000
  await notify($, 'b1')
  expect(notes(await $.tool.call(bash('git status')))).toBe('')
  w.tokens = 300000
  expect(notes(await $.tool.call(bash('git status')))).toBe('')   // checked once, then forgotten
  expect(armed()).toBe(null)
})

test("a subagent's call does not take a finished background close's note", async ($, on) => {
  const w = await running($, on)
  w.backgroundTask = 'b1'
  await $.tool.call(bash(CLOSE_FEATURE))
  w.backgroundTask = undefined
  await notify($, 'b1')
  expect(notes(await $.tool.call(bash('git status', 'agent-1')))).toBe('')
  expect(notes(await $.tool.call(bash('git status')))).toContain('superpowers checkpoint:')
})

test('/clear forgets a backgrounded close', async ($, on) => {
  const w = await running($, on)
  w.backgroundTask = 'b1'
  await $.tool.call(bash(CLOSE_FEATURE))
  w.backgroundTask = undefined
  await $.command.run(slash('clear'))
  await $.tool.call(skill('superpowers:subagent-driven-development'))
  await notify($, 'b1')
  expect(notes(await $.tool.call(bash('git status')))).toBe('')
})

// ---- why it did not arm ----

test('each gate a boundary fails is said in the debug log', async ($, on) => {
  const w = world(on)
  w.beads = [epic, feature('ccp-1.1', 'closed'), feature('ccp-1.2')]
  await $.session.start(START)
  await $.tool.call(bash(CLOSE_FEATURE))
  expect(w.debug.join('\n')).toContain('no executor')
  await $.tool.call(skill('superpowers:subagent-driven-development'))
  w.tokens = 1000
  await $.tool.call(bash(CLOSE_FEATURE))
  expect(w.debug.join('\n')).toContain('below the threshold')
  w.backgroundTask = 'b1'
  await $.tool.call(bash(CLOSE_FEATURE))
  expect(w.debug.join('\n')).toContain('background')
  expect(w.logs).toEqual([])   // never in the transcript
})

// ---- compacting and resuming at the turn's end ----

const SDD = 'subagent-driven-development'
const turnEnd = (agentId?: string) =>
  ({ answer: 'Checkpoint: ccp-1', durationMs: 1, isAborted: false, turnId: 't1', reason: 'answer', ...(agentId ? { agentId } : {}) }) as never
const interrupted = () =>
  ({ answer: '', durationMs: 1, isAborted: true, turnId: 't1', reason: 'aborted' }) as never
// An agent as $.agent.list() reports it: only `status` matters here, the rest fills the type.
const agentInfo = (id: string, status: AgentInfo['status']): AgentInfo => ({
  id, description: id, type: 'general-purpose', status, kind: 'local_agent',
  taskStatus: status === 'waiting' || status === 'idle' ? 'running' : status,
  label: id, startTime: 0, cwd: '/', tokenCount: 0, tokenSamples: [], hasRow: true,
})
const agent = (id: string, status: AgentInfo['status'] = 'running'): AgentInfo => agentInfo(id, status)
const submits = (w: World) => w.calls.filter(c => c.startsWith('submit '))
const compacts = (w: World) => w.calls.filter(c => c.startsWith('compact '))

// A run armed at a boundary, its controller about to end the turn.
async function armedRun($: Engine, on: On): Promise<World> {
  const w = await running($, on)
  await $.tool.call(bash(CLOSE_FEATURE))
  expect(armed()).not.toBe(null)
  return w
}

test('compactInstructions names the epic and executor, beads as the record, and the rulings', () => {
  const text = compactInstructions('ccp-1', SDD)
  expect(text).toContain('ccp-1')
  expect(text).toContain(`superpowers:${SDD}`)
  expect(text).toContain('`br`')
  expect(text).toContain('closed bead is done')
  expect(text).toContain('never dispatch')
  expect(text).toContain('`Ruling:`')
})

test('resumePrompt invokes the executor, resumes the epic from br, records missing provenance, and sets FEATURE_BASE to HEAD', () => {
  const text = resumePrompt('ccp-1', 'executing-plans')
  expect(text).toContain('Invoke `superpowers:executing-plans`')
  expect(text).toContain('resume epic ccp-1 from `br`')
  expect(text).toContain('recovery rules')
  expect(text).toContain('FEATURE_BASE for the next feature is the current HEAD')
  // A task close that armed it stopped the controller before the task's provenance comment.
  expect(text).toContain('a missing `commits` provenance comment')
  expect(text).toContain('its commit is HEAD')
  // A task sent in the close's own message may have committed on top before the compaction.
  expect(text).toContain('`in_progress`')
  expect(text).toContain('the commit before its first one')
  expect(text).toContain('not dispatched again')
})

test('an armed main-thread turn end compacts with compactInstructions, then submits resumePrompt', async ($, on) => {
  const clock = mock.clock(on)
  const w = await armedRun($, on)
  await $.turn.complete(turnEnd())
  await clock.settle()
  expect(w.calls).toEqual([`compact ${compactInstructions('ccp-1', SDD)}`, `submit ${resumePrompt('ccp-1', SDD)}`])
  expect(armed()).toBe(null)
  await $.turn.complete(turnEnd())   // the resumed turn's end: nothing armed, nothing more
  await clock.settle()
  expect(submits(w).length).toBe(1)
})

test("a subagent's turn end does nothing", async ($, on) => {
  const clock = mock.clock(on)
  const w = await armedRun($, on)
  await $.turn.complete(turnEnd('agent-1'))
  await clock.settle()
  expect(w.calls).toEqual([])
  expect(armed()).not.toBe(null)
})

test('an unarmed turn end does nothing', async ($, on) => {
  const clock = mock.clock(on)
  const w = await running($, on)
  await $.turn.complete(turnEnd())
  await clock.settle()
  expect(w.calls).toEqual([])
  // Armed, then the controller kept working: the later turn end does nothing either.
  await $.tool.call(bash(CLOSE_FEATURE))
  await step($)
  await $.tool.call(bash('git status'))
  await $.turn.complete(turnEnd())
  await clock.settle()
  expect(w.calls).toEqual([])
})

test('an interrupted turn end (Esc) disarms and does nothing else: no compaction, no resume, logged', async ($, on) => {
  const clock = mock.clock(on)
  const w = await armedRun($, on)
  await $.turn.complete(interrupted())
  await clock.settle()
  expect(w.calls).toEqual([])
  expect(armed()).toBe(null)
  expect(w.logs.join('\n')).toContain('interrupted')
  await $.turn.complete(turnEnd())   // the person's next turn ends: nothing armed, nothing happens
  await clock.advance(COMPACT_RETRY_MS * 5)
  expect(w.calls).toEqual([])
})

test('an interrupt while a compaction retry is pending cancels it', async ($, on) => {
  const clock = mock.clock(on)
  const w = await armedRun($, on)
  w.failTimes = 1
  await $.turn.complete(turnEnd())
  await clock.settle()
  expect(compacts(w).length).toBe(1)
  await $.turn.complete(interrupted())
  await clock.advance(COMPACT_RETRY_MS * 5)
  expect(compacts(w).length).toBe(1)
  expect(submits(w)).toEqual([])
  expect(armed()).toBe(null)
})

test('a vetoed compaction ({ skip }) still submits the resume prompt once and disarms', async ($, on) => {
  const clock = mock.clock(on)
  const w = await armedRun($, on)
  w.compaction = 'skip'
  await $.turn.complete(turnEnd())
  await clock.settle()
  expect(compacts(w).length).toBe(1)
  expect(submits(w)).toEqual([`submit ${resumePrompt('ccp-1', SDD)}`])
  expect(armed()).toBe(null)
  expect(w.logs.join('\n')).toContain('vetoed by a test hook')
})

test('a rejected or throwing compaction still submits the resume prompt once and disarms', async ($, on) => {
  const clock = mock.clock(on)
  const w = await armedRun($, on)
  w.compaction = 'fails'
  await $.turn.complete(turnEnd())
  await clock.settle()
  expect(submits(w)).toEqual([])   // the first rejection is retried, not given up on
  // Tried again every COMPACT_RETRY_MS, up to the bound of 3 retries; then the run resumes uncompacted.
  for (let retry = 1; retry <= 3; retry++) {
    await clock.advance(COMPACT_RETRY_MS)
    expect(compacts(w).length, `retry ${retry}`).toBe(1 + retry)
  }
  expect(submits(w)).toEqual([`submit ${resumePrompt('ccp-1', SDD)}`])
  expect(armed()).toBe(null)
  expect(w.logs.join('\n')).toContain('compaction failed')
  await clock.advance(COMPACT_RETRY_MS * 5)
  expect(compacts(w).length).toBe(4)
  expect(submits(w).length).toBe(1)
})

test('a compaction refused at the turn end is retried on the clock, then resumes', async ($, on) => {
  const clock = mock.clock(on)
  const w = await armedRun($, on)
  w.failTimes = 1
  await $.turn.complete(turnEnd())
  await clock.settle()
  expect(compacts(w).length).toBe(1)
  expect(submits(w)).toEqual([])
  expect(armed()).not.toBe(null)
  await clock.advance(COMPACT_RETRY_MS)
  expect(w.calls).toEqual([
    `compact ${compactInstructions('ccp-1', SDD)}`,
    `compact ${compactInstructions('ccp-1', SDD)}`,
    `submit ${resumePrompt('ccp-1', SDD)}`,
  ])
  expect(armed()).toBe(null)
})

test('a retry pending when the controller starts working again does nothing', async ($, on) => {
  const clock = mock.clock(on)
  const w = await armedRun($, on)
  w.failTimes = 1
  await $.turn.complete(turnEnd())
  await clock.settle()
  await step($)
  await $.tool.call(bash('git status'))
  await clock.advance(COMPACT_RETRY_MS * 5)
  expect(compacts(w).length).toBe(1)
  expect(submits(w)).toEqual([])
})

test('a retry pending when the checkpoint disarms is cancelled, and never acts on a later arm', async ($, on) => {
  const clock = mock.clock(on)
  const w = await armedRun($, on)
  w.failTimes = 1
  await $.turn.complete(turnEnd())
  await clock.settle()
  expect(compacts(w).length).toBe(1)
  await step($)
  await $.tool.call(bash('git status'))   // disarms
  await $.tool.call(bash(CLOSE_FEATURE))  // arms again, mid-turn, within the retry's wait
  expect(armed()).toEqual({ epicId: 'ccp-1', executor: SDD })
  await clock.advance(COMPACT_RETRY_MS * 5)
  expect(w.calls).toEqual([`compact ${compactInstructions('ccp-1', SDD)}`])
  expect(armed()).toEqual({ epicId: 'ccp-1', executor: SDD })   // the new arm is untouched: no retry spent
})

test('running background agents defer the checkpoint', async ($, on) => {
  const clock = mock.clock(on)
  const w = await armedRun($, on)
  w.agents = [agent('bg-1'), agent('done-1', 'completed')]
  await $.turn.complete(turnEnd())
  await clock.settle()
  expect(w.calls).toEqual([])
  expect(armed()).not.toBe(null)
  w.agents = [agent('bg-1', 'completed')]
  await $.turn.complete(turnEnd())
  await clock.settle()
  expect(w.calls).toEqual([`compact ${compactInstructions('ccp-1', SDD)}`, `submit ${resumePrompt('ccp-1', SDD)}`])
  expect(armed()).toBe(null)
})

test('the running-agent deferral is bounded: after 3 deferred turn ends it resumes without compacting', async ($, on) => {
  const clock = mock.clock(on)
  const w = await armedRun($, on)
  w.agents = [agent('bg-1')]
  for (let end = 1; end <= 3; end++) {
    await $.turn.complete(turnEnd())
    await clock.settle()
    expect(w.calls, `deferred turn end ${end}`).toEqual([])
    expect(armed(), `deferred turn end ${end}`).not.toBe(null)
  }
  await $.turn.complete(turnEnd())
  await clock.settle()
  expect(w.calls).toEqual([`submit ${resumePrompt('ccp-1', SDD)}`])
  expect(armed()).toBe(null)
  expect(w.logs.join('\n')).toContain('background agents')
})
