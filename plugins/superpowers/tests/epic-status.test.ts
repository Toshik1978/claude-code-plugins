// The active-epic label in the footer's mode labels, driven against a fake `br`: `process.run`
// answers the two listings the mod makes from an in-memory bead set (epics as JSON, tasks as
// id,status CSV, as real br prints them), so no beads workspace or `br` binary is needed, and a
// stand-in draws the mode labels, recording what the mod handed it.
import { expect, test } from 'claude-code/testing'
import type { On } from 'claude-code'
import type { Engine } from 'claude-code/testing'

type Bead = { id: string; status: string; labels?: string[] }

type World = {
  beads: Bead[]
  hasBr: boolean       // false: the br binary is missing, so the run cannot start
  hasBeads: boolean    // false: no .beads/ here, so br exits non-zero
  truncate: boolean    // true: the task listing overflows process.run's stdout cap
  runs: string[][]
  timeouts: (number | undefined)[]  // each run's timeoutMs
  modes: string[]      // the footer's mode labels as last drawn
}

const json = (value: unknown) => ({
  value: { exitCode: 0, stdout: JSON.stringify(value), stderr: '', isStdoutTruncated: false, isStderrTruncated: false },
})

function world(on: On, beads: Bead[] = []): World {
  const w: World = { beads, hasBr: true, hasBeads: true, truncate: false, runs: [], timeouts: [], modes: [] }
  on('session.start', ($, e) => ({ cwd: e.cwd }))
  on('turn.complete', ($, e) => ({ text: e.answer }))
  on('tool.call', () => ({ result: { stdout: '', stderr: '', interrupted: false } as never }))
  on('ui.render', { component: 'SessionMode' }, ($, e) => {
    w.modes = [...e.props.modes]
    return { type: 'Text', props: {}, children: [w.modes.join(' & ')] }
  })
  on('process.run', ($, e) => {
    const argv = [...e.argv]
    w.runs.push(argv)
    w.timeouts.push(e.init?.timeoutMs)
    if (argv[0] !== 'br' || !w.hasBr) return { deny: `${argv[0]}: command not found` }
    if (!w.hasBeads) {
      return { value: { exitCode: 1, stdout: '', stderr: 'no .beads', isStdoutTruncated: false, isStderrTruncated: false } }
    }
    const has = (flag: string, value: string) => argv.some((a, i) => (a === flag && argv[i + 1] === value) || a === `${flag}=${value}`)
    if (has('--type', 'epic') && has('--label', 'sp-active')) {
      const issues = w.beads.filter(b => b.labels?.includes('sp-active') && b.status !== 'closed')
      return json({ issues })
    }
    if (has('--type', 'task') && (argv.includes('--all') || argv.includes('-a'))
        && has('--format', 'csv') && has('--fields', 'id,status') && !argv.includes('--json')) {
      const rows = w.beads.filter(b => !b.labels).map(b => `${b.id},${b.status}`)
      const stdout = ['id,status', ...rows].join('\n') + '\n'
      return { value: { exitCode: 0, stdout: w.truncate ? stdout.slice(0, -4) : stdout, stderr: '', isStdoutTruncated: w.truncate, isStderrTruncated: false } }
    }
    return { deny: `unexpected br call: ${argv.join(' ')}` }
  })
  return w
}

// The label the mod adds after the host's own, or undefined when it adds none.
async function label($: Engine, w: World): Promise<string | undefined> {
  await $.ui.render({ surface: 'terminal', component: 'SessionMode', requestId: 'modes', props: { modes: ['focus'] } })
  expect(w.modes[0]).toBe('focus')
  return w.modes.length > 2 ? `unexpected: ${w.modes.join(' & ')}` : w.modes[1]
}

const epic = (id: string): Bead => ({ id, status: 'in_progress', labels: ['sp-active'] })
const task = (id: string, status = 'open'): Bead => ({ id, status })
const START = { cwd: '/work', surface: 'terminal', isInteractive: true } as const
const DONE = { answer: '', durationMs: 1, isAborted: false, turnId: 't1', reason: 'answer' } as const
const bash = (command: string) => ({ tool: 'Bash', command }) as never

test("shows the active epic's id and closed/total tasks at session start", async ($, on) => {
  const w = world(on, [
    epic('ccp-1'),
    task('ccp-1.1.1', 'closed'),
    task('ccp-1.1.2'),
    task('ccp-1.2.1', 'in_progress'),
    task('ccp-9.1.1', 'closed'),   // another epic's task: not counted
  ])
  await $.session.start(START)
  expect(await label($, w)).toBe('sp ccp-1 1/3')
})

test('counts up right after a Bash call closes a task', async ($, on) => {
  const w = world(on, [epic('ccp-1'), task('ccp-1.1.1', 'closed'), task('ccp-1.1.2')])
  await $.session.start(START)
  expect(await label($, w)).toBe('sp ccp-1 1/2')
  w.beads[2] = task('ccp-1.1.2', 'closed')
  await $.tool.call(bash('bash skills/subagent-driven-development/scripts/close-task ccp-1.1.2 done'))
  expect(await label($, w)).toBe('sp ccp-1 2/2')
})

test('refreshes after br, close-feature, task-done, close-epic and speckit-import calls too', async ($, on) => {
  const w = world(on, [epic('ccp-1'), task('ccp-1.1.1')])
  await $.session.start(START)
  for (const command of [
    'br close ccp-1.1.1',
    'bash scripts/close-feature ccp-1.1 done abc "x"',
    'bash scripts/task-done ccp-1.1.1',
    'bash skills/finishing-a-development-branch/scripts/close-epic ccp-1',
    'bash skills/using-spec-kit/scripts/speckit-import specs/001-x',
  ]) {
    w.beads[1] = task('ccp-1.1.1', w.beads[1]!.status === 'closed' ? 'open' : 'closed')
    await $.tool.call(bash(command))
    expect(await label($, w), command).toBe(`sp ccp-1 ${w.beads[1]!.status === 'closed' ? 1 : 0}/1`)
  }
})

test('leaves unrelated Bash calls alone', async ($, on) => {
  const w = world(on, [epic('ccp-1'), task('ccp-1.1.1')])
  await $.session.start(START)
  const runs = w.runs.length
  await $.tool.call(bash('ls -la brand/'))
  expect(w.runs.length).toBe(runs)
})

test('clears when the epic stops being active', async ($, on) => {
  const w = world(on, [epic('ccp-1'), task('ccp-1.1.1', 'closed')])
  await $.session.start(START)
  expect(await label($, w)).toBe('sp ccp-1 1/1')
  w.beads[0] = { id: 'ccp-1', status: 'closed', labels: ['sp-active'] }
  await $.turn.complete(DONE)
  expect(await label($, w)).toBe(undefined)
})

test('an epic with no task beads shows just its id', async ($, on) => {
  const w = world(on, [epic('ccp-2')])
  await $.session.start(START)
  expect(await label($, w)).toBe('sp ccp-2')
})

test('shows nothing without an active epic, without .beads, or without br', async ($, on) => {
  const w = world(on, [task('ccp-1.1.1')])
  await $.session.start(START)
  expect(await label($, w)).toBe(undefined)
  w.hasBeads = false
  await $.turn.complete(DONE)
  expect(await label($, w)).toBe(undefined)
  w.hasBr = false
  await $.turn.complete(DONE)
  expect(await label($, w)).toBe(undefined)
})

test('bounds each br listing with a short timeout', async ($, on) => {
  const w = world(on, [epic('ccp-1'), task('ccp-1.1.1')])
  await $.session.start(START)
  expect(w.timeouts.length).toBe(2)
  for (const t of w.timeouts) expect(t !== undefined && t <= 10000).toBe(true)
})

test('a truncated task listing counts as a failed listing, not a short one', async ($, on) => {
  const w = world(on, [epic('ccp-1'), task('ccp-1.1.1', 'closed'), task('ccp-1.1.2', 'closed')])
  w.truncate = true
  await $.session.start(START)
  expect(await label($, w)).toBe('sp ccp-1')
})
