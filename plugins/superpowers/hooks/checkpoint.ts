// Fork-only: a run checkpoint. When a long subagent-driven or native run closes a feature (or a
// task), the mod can compact the conversation at the turn's end and resume the run from the beads
// state. This file holds the settings (the plugin's `userConfig`), the executor tracking (which of
// the two executor skills the main thread invoked last, which the checkpoint arms against), and the
// arming: in an interactive session, a boundary command whose bead br shows closed, at or above the
// threshold, with work still open, arms the checkpoint and tells the controller to end its turn. A
// boundary that ran in the background arms the same way at the first main-thread tool call after its
// task's notification said it finished. The executor is the one the main thread invoked last, or,
// in a session that never saw it (resumed, reloaded, compacted), the one stored for the epic.
// At that turn's end the checkpoint compacts the conversation and submits the prompt that resumes
// the run.
import { atom, read, update } from 'claude-code'
import type { AgentStatus, EngineInterface, On, PluginOptions, Timer, ToolCallResult, TurnCompleteInput } from 'claude-code'

import type { CheckpointArmed, CheckpointExecutor, CheckpointPending } from '../types'
import { listEpics, listIssues } from './br'

export type CheckpointOptions = { compactThreshold: number; checkpointAt: 'feature' | 'task' }

const DEFAULTS: CheckpointOptions = { compactThreshold: 250000, checkpointAt: 'feature' }

// A threshold given as a finite, non-negative number, or as a numeric string (option values may
// arrive as strings); undefined for anything else.
function threshold(value: unknown): number | undefined {
  const n = typeof value === 'string' && value.trim() !== '' ? Number(value) : value
  return typeof n === 'number' && Number.isFinite(n) && n >= 0 ? n : undefined
}

// The settings as register hands them over, defaults filled in; a value of the wrong type or out
// of range falls back to its default.
export function checkpointOptions(options: PluginOptions): CheckpointOptions {
  const { compactThreshold, checkpointAt } = options
  return {
    compactThreshold:
      threshold(compactThreshold) ?? DEFAULTS.compactThreshold,
    checkpointAt: checkpointAt === 'feature' || checkpointAt === 'task' ? checkpointAt : DEFAULTS.checkpointAt,
  }
}

export type Executor = CheckpointExecutor

const EXECUTORS: readonly string[] = ['subagent-driven-development', 'executing-plans']
// The superpowers skills that start new work, and so end a run. The ones a run invokes along the way
// (TDD, debugging, review, verification) leave the executor alone.
const NEW_WORK: readonly string[] = ['brainstorming', 'writing-plans']
const PREFIX = 'superpowers:'

// The run's state lives in the engine's store, not in module variables: a plugin and its tests
// load separate copies of this module, and a hook's `$` reaches the one store. A test reads it
// with `read($, executorAtom)` and `read($, armedAtom)`.

// The executor the main thread invoked last; null once a skill that starts new work followed it, or
// when none has been seen (a resumed or restarted session starts here).
export const executorAtom = atom({ plugin: 'superpowers', key: 'executor' } as const, null)

// The checkpoint, armed at a boundary and read back (and cleared) at the main thread's turn end.
export const armedAtom = atom({ plugin: 'superpowers', key: 'armed' } as const, null)

// A boundary close running in the background, until its task finished and the gates were run.
export const pendingAtom = atom({ plugin: 'superpowers', key: 'pending' } as const, null)

// The executor of each epic, in the plugin's store (kept between sessions): what a session that
// never saw the Skill call arms with.
const storeKey = (epicId: string): string => `executor:${epicId}`

async function activeEpic($: EngineInterface): Promise<string | undefined> {
  return (await listEpics($))?.find(e => e.status !== 'closed')?.id
}

// The executor recorded for the active epic (or forgotten, with null). A store or br that fails
// leaves it as it was.
async function storeExecutor($: EngineInterface, value: Executor | null): Promise<void> {
  try {
    const epicId = await activeEpic($)
    if (epicId === undefined) return
    if (value === null) await $.store.delete(storeKey(epicId))
    else if ((await $.store.get(storeKey(epicId))) !== value) await $.store.set(storeKey(epicId), value)
  } catch (err) {
    debug($, `could not record the executor: ${String(err)}`)
  }
}

// The executor to arm with: the one invoked last in this session, else the epic's stored one.
async function executorFor($: EngineInterface, epicId: string): Promise<Executor | null> {
  const seen = await read($, executorAtom)
  if (seen !== null) return seen
  try {
    const stored = await $.store.get(storeKey(epicId))
    return typeof stored === 'string' && isExecutor(stored) ? stored : null
  } catch {
    return null
  }
}

const bare = (name: string): string => (name.startsWith(PREFIX) ? name.slice(PREFIX.length) : name)
const isExecutor = (name: string): name is Executor => EXECUTORS.includes(name)

// Writes only on a change: this runs on every main-thread tool call.
async function setExecutor($: EngineInterface, value: Executor | null): Promise<void> {
  if ((await read($, executorAtom)) !== value) await update($, executorAtom, () => value)
}

// A skill the main thread invoked, by Skill call or slash command: an executor records itself (for
// the session, and in the store for the active epic), a superpowers skill that starts new work
// clears it, and any other skill says nothing.
async function skillInvoked($: EngineInterface, name: string): Promise<void> {
  const skill = bare(name)
  if (isExecutor(skill)) {
    await setExecutor($, skill)
    await storeExecutor($, skill)
  } else if (name.startsWith(PREFIX) && NEW_WORK.includes(skill)) {
    await setExecutor($, null)
    await storeExecutor($, null)
  }
}

export function readArmed($: EngineInterface): Promise<CheckpointArmed | null> {
  return read($, armedAtom)
}

// Disarms, and cancels any compaction retry still waiting on the clock: a stale retry must never
// act on a later arm.
export async function clearArmed($: EngineInterface): Promise<void> {
  cancelRetry()
  if ((await readArmed($)) !== null) await update($, armedAtom, () => null)
}

// A main-thread call means the controller kept working, but only once it has read the note: the
// calls sent in the close's own message run after it armed and were chosen before its result came.
// The note is on its way to the model by then, so disarming would stop the run with nothing to
// resume it.
async function keptWorking($: EngineInterface): Promise<void> {
  if ((await readArmed($))?.noteRead === true) await clearArmed($)
}

// Whether a person is at the prompt: the session draws on a surface (`terminal` under the REPL). A
// headless (-p or SDK) session draws on none and cannot compact, so it never arms. Asked at the
// boundary rather than recorded at session.start, which a mod loaded mid-session never sees.
async function interactive($: EngineInterface): Promise<boolean> {
  return (await $.session.surfaces()).length > 0
}

// The note the boundary call's result carries: the one sanctioned "end your turn" instruction in a
// run. The skills tell the controller to obey it only when a close result carries it.
export const CHECKPOINT_NOTE =
  'superpowers checkpoint: the context is large enough to compact here. End your turn now with ' +
  'exactly one line, `Checkpoint: <epic-id>` (the active epic\'s id), and nothing else. The ' +
  'session will compact and resume on its own. Make no further tool call.'

// A shell command's segments, split at each unquoted `;`, `&&`, `||`, `|`, `&` or newline, as
// words with quotes and escapes taken off, each with the separator that ended it ('' at the line's
// end). A rough reading of the shell's, enough to tell what ran: a quoted separator does not split,
// a quoted word stays one word, and a redirect's `&` (`2>&1`, `&>file`, `<&3`) is part of its word.
type Segment = { words: string[]; end: string }

function segments(command: string): Segment[] {
  const out: Segment[] = []
  let words: string[] = []
  let word = ''
  let inWord = false
  let quote: string | undefined
  const close = (end: string): void => {
    if (inWord) words.push(word)
    out.push({ words, end })
    words = []
    word = ''
    inWord = false
  }
  for (let i = 0; i < command.length; i++) {
    const c = command.charAt(i)
    if (quote !== undefined) {
      if (c === quote) quote = undefined
      else if (c === '\\' && quote === '"' && i + 1 < command.length) word += command.charAt(++i)
      else word += c
    } else if (c === "'" || c === '"') {
      quote = c
      inWord = true
    } else if (c === '\\' && i + 1 < command.length) {
      word += command.charAt(++i)
      inWord = true
    } else if (c === ';' || c === '|' || c === '\n' || (c === '&' && !isRedirect(command, i))) {
      const doubled = c !== ';' && c !== '\n' && command[i + 1] === c
      if (doubled) i++
      close(doubled ? c + c : c)
    } else if (/\s/.test(c)) {
      if (inWord) words.push(word)
      word = ''
      inWord = false
    } else {
      word += c
      inWord = true
    }
  }
  close('')
  return out
}

// Whether the `&` at i belongs to a redirect (`>&`, `<&`, `&>`) rather than separating commands.
const isRedirect = (command: string, i: number): boolean =>
  command[i - 1] === '>' || command[i - 1] === '<' || command[i + 1] === '>'

const basename = (path: string): string => path.slice(path.lastIndexOf('/') + 1)

type Script = { name: string; args: string[] }

// The script a segment runs, with its arguments: its command word, bare or behind a path, after any
// `NAME=value` assignments, optionally run through bash or sh.
function segmentScript(words: string[]): Script | undefined {
  let at = 0
  while (/^[A-Za-z_][A-Za-z0-9_]*=/.test(words[at] ?? '')) at++
  if (['bash', 'sh'].includes(basename(words[at] ?? ''))) at++
  const script = words[at]
  return script === undefined ? undefined : { name: basename(script), args: words.slice(at + 1) }
}

// A boundary script call, and whether it ends the line: only then is the Bash call's exit code its
// own. One piped on or followed by other commands still counts (br then says whether it closed);
// one backgrounded with `&` does not, since its result comes before the close ran. The last of
// several wins.
type BoundaryCall = Script & { endsLine: boolean }

function boundaryCall(command: string, names: readonly string[]): BoundaryCall | undefined {
  const segs = segments(command)
  let found: BoundaryCall | undefined
  segs.forEach((seg, i) => {
    const script = segmentScript(seg.words)
    if (script === undefined || !names.includes(script.name) || seg.end === '&') return
    const endsLine = ['', ';', '\n'].includes(seg.end) && segs.slice(i + 1).every(rest => rest.words.length === 0)
    found = { ...script, endsLine }
  })
  return found
}

// The scripts that close one task; each takes the task's id as its first argument.
const TASK_CLOSES: readonly string[] = ['close-task', 'task-done']

// The boundary commands, by what the checkpoint is set to follow. At `task`, a feature's close is
// one too: a task close that leaves its feature with no open task waits for it (see epicWithOpenWork).
const BOUNDARY: Record<CheckpointOptions['checkpointAt'], readonly string[]> = {
  feature: ['close-feature'],
  task: [...TASK_CLOSES, 'close-feature'],
}

// What the Bash call printed: the result as the model reads it, or a stand-in record's streams.
function output(ran: ToolCallResult): string {
  if (typeof ran.text === 'string') return ran.text
  const { stdout, stderr } = (ran.result ?? {}) as { stdout?: unknown; stderr?: unknown }
  return [stdout, stderr].filter(part => typeof part === 'string').join('\n')
}

// Whether a boundary script reported a problem: each prints `<name>: …` only when it refused or
// closed without finishing (close-task's lines come through task-done), wherever the line went on.
const REPORTED = /(^|\n)(close-feature|close-task|task-done): /

// Whether br shows the bead closed: a feature for close-feature, a task for the task closes.
async function beadClosed($: EngineInterface, script: string, id: string): Promise<boolean> {
  const beads = await listIssues($, script === 'close-feature' ? 'feature' : 'task', true)
  return beads?.some(b => b.id === id && b.status === 'closed') ?? false
}

// The background task a Bash call's result says it moved to: launched with run_in_background, or
// moved there when it outran the tool's timeout. Undefined for a call that ran to its end.
function backgroundTask(ran: ToolCallResult): string | undefined {
  const id = (ran.result as { backgroundTaskId?: unknown } | null | undefined)?.backgroundTaskId
  return typeof id === 'string' && id !== '' ? id : undefined
}

// Whether a Bash call ended with exit code 0. The Bash tool reports a non-zero exit as an errored
// result; a result record that carries an `exitCode` (a stand-in's) must read 0.
function exitedClean(ran: ToolCallResult): boolean {
  if (ran.deny !== undefined || ran.isError === true) return false
  const exitCode = (ran.result as { exitCode?: unknown } | null | undefined)?.exitCode
  return exitCode === undefined || exitCode === 0
}

// The active epic's id when the run has more of the boundary's unit left: another open feature
// (`feature`) or open task (`task`) under it. Undefined without br, without an active epic, or
// with nothing open: the final review and `close-epic` then run uninterrupted.
//
// After a task close (`closedTask`, its id), also undefined when the task is not the epic's, or
// when its feature has no open task left: that feature's close-feature, still owed, is then the
// boundary. Ids are hierarchical (`<epic>.<feature>.<task>`); a task straight under the epic
// (`<epic>.<task>`) has no feature to wait for.
async function epicWithOpenWork(
  $: EngineInterface, at: CheckpointOptions['checkpointAt'], closedTask?: string,
): Promise<string | undefined> {
  const epic = (await listEpics($))?.find(e => e.status !== 'closed')
  if (epic === undefined) return undefined
  const open = await listIssues($, at, false)
  if (open === undefined) return undefined
  const openUnder = (parent: string): boolean => open.some(i => i.id.startsWith(`${parent}.`) && i.status !== 'closed')
  if (!openUnder(epic.id)) return undefined
  if (closedTask === undefined) return epic.id
  if (!closedTask.startsWith(`${epic.id}.`)) return undefined
  const parent = closedTask.slice(0, closedTask.lastIndexOf('.'))
  return parent === epic.id || openUnder(parent) ? epic.id : undefined
}

// What the summary must keep for the run to go on after it: the epic and its executor, beads as
// the record of what is done, and the rulings.
export function compactInstructions(epicId: string, executor: Executor): string {
  return `superpowers checkpoint: this conversation is a superpowers:${executor} run of epic ` +
    `${epicId}, compacted at a checkpoint and resumed right after. Keep the epic id (${epicId}) and ` +
    `the executor (superpowers:${executor}). Beads (\`br\`) is the record of what is done: a closed ` +
    `bead is done, and its work is never dispatched again. Keep every ruling made so far; the ` +
    `rulings live on the beads as \`Ruling:\` comments.`
}

// The prompt that picks the run up again once the conversation is compacted. A task close that
// armed the checkpoint stopped the controller before it wrote that task's provenance comment. A
// task dispatched in the close's own message ran on, and may have committed on top of the close.
export function resumePrompt(epicId: string, executor: Executor): string {
  return `superpowers checkpoint: the conversation was compacted at a checkpoint of epic ${epicId}. ` +
    `Invoke \`superpowers:${executor}\` and resume epic ${epicId} from \`br\` per its recovery ` +
    `rules: first, the task closed last gets a missing \`commits\` provenance comment (its commit is ` +
    `HEAD). FEATURE_BASE for the next feature is the current HEAD. If a task is \`in_progress\`, it ` +
    `was started alongside the close and may have committed since (check \`git log\`): both are then ` +
    `the commit before its first one, and the task is picked up where it stands, not dispatched again.`
}

// How many times the checkpoint waits, on running background agents at a turn end or on a
// compaction that rejected, before it resumes the run without compacting.
const MAX_DEFERRALS = 3

// How long a compaction that rejected waits before it is tried again. The engine refuses one while
// a turn is in flight (at the turn's end it has been seen to accept it), so a retry once the
// session is idle can land.
export const COMPACT_RETRY_MS = 5000

// Agents that have not settled: a background subagent the controller is still waiting on.
const LIVE: readonly AgentStatus[] = ['pending', 'running', 'waiting']

// Whether a background agent is still at work. An agent list that fails counts as none.
async function agentsRunning($: EngineInterface): Promise<boolean> {
  try {
    return (await $.agent.list()).some(agent => LIVE.includes(agent.status))
  } catch {
    return false
  }
}

function log($: EngineInterface, text: string): void {
  $.ui.log(`superpowers checkpoint: ${text}`)
}

// The debug log alone: why a boundary did not arm, never in the transcript.
function debug($: EngineInterface, text: string): void {
  $.ui.log(`superpowers checkpoint: ${text}`, { to: 'debug' })
}

// The compaction retry waiting on the clock, if any. A turn end takes over from it, and a disarm
// cancels it.
let retry: Timer | undefined

function cancelRetry(): void {
  retry?.cancel()
  retry = undefined
}

// Counts one more wait against the bound; the checkpoint stays armed.
async function defer($: EngineInterface, armed: CheckpointArmed): Promise<void> {
  await update($, armedAtom, () => ({ ...armed, deferred: (armed.deferred ?? 0) + 1 }))
}

// Submits the resume prompt, then disarms: once per armed checkpoint. Not awaited: a plugin's
// prompt runs once the session is idle, after the turn this runs at the end of.
async function resume($: EngineInterface, armed: CheckpointArmed): Promise<void> {
  $.prompt.submit({ text: resumePrompt(armed.epicId, armed.executor) })
    .catch((err: unknown) => log($, `could not submit the resume prompt: ${String(err)}`))
  await clearArmed($)
}

// At the main thread's turn end, with the checkpoint armed: compact, then resume the run. Running
// background agents put it off to a later turn end, and a compaction that rejects is tried again on
// the clock, both within one bound; whatever the compaction does (compacts, is vetoed, rejects,
// throws), the resume prompt goes out once. A turn the person interrupted is theirs: it disarms
// and does nothing else. Called from register's `turn.complete` hook (a plugin has one unmatched
// hook per event) for the main thread's turn ends only; the clock retry passes no turn.
export async function checkpointAtTurnEnd($: EngineInterface, turn?: TurnCompleteInput): Promise<void> {
  cancelRetry()
  const armed = await readArmed($)
  if (armed === null) return
  if (turn?.reason === 'aborted') {
    log($, 'the turn was interrupted; disarmed without compacting or resuming')
    return clearArmed($)
  }
  const canWait = (armed.deferred ?? 0) < MAX_DEFERRALS
  if (await agentsRunning($)) {
    if (canWait) return defer($, armed)
    log($, `background agents still running after ${MAX_DEFERRALS} turn ends; resuming without compacting`)
    return resume($, armed)
  }
  try {
    const compacted = await $.session.compact({ instructions: compactInstructions(armed.epicId, armed.executor) })
    if (compacted.skip !== undefined) log($, `compaction skipped (${compacted.skip}); resuming`)
  } catch (err) {
    const reason = err instanceof Error ? err.message : String(err)
    if (canWait) {
      $.ui.log(`superpowers checkpoint: compaction rejected (${reason}); retrying`, { to: 'debug' })
      await defer($, armed)
      retry = $.clock.after(COMPACT_RETRY_MS, () => {
        void checkpointAtTurnEnd($).catch((e: unknown) => log($, `retry failed: ${String(e)}`))
      })
      return
    }
    log($, `compaction failed (${reason}); resuming without it`)
  }
  await resume($, armed)
}

// Forgets the executor, any backgrounded close and any armed checkpoint (a `/clear` starts the
// session over). The store keeps the epic's executor: the run may be resumed.
async function reset($: EngineInterface): Promise<void> {
  await setExecutor($, null)
  await update($, pendingAtom, () => null)
  await clearArmed($)
}

// The gates a finished boundary close passes to arm: an interactive session, the context at or
// above the threshold, br showing the bead closed, work still open under the active epic, and an
// executor. The result carries CHECKPOINT_NOTE when it armed; each gate it failed is debug-logged.
async function arm(
  $: EngineInterface, ran: ToolCallResult, options: CheckpointOptions, script: string, id: string,
): Promise<ToolCallResult> {
  const skip = (why: string): ToolCallResult => (debug($, `${script} ${id} did not arm: ${why}`), ran)
  if (!(await interactive($))) return skip('a headless session')
  const tokens = (await $.session.usage()).context.tokens ?? 0
  if (tokens < options.compactThreshold) return skip(`context ${tokens} is below the threshold ${options.compactThreshold}`)
  if (!(await beadClosed($, script, id))) return skip('br does not show the bead closed')
  const closedTask = TASK_CLOSES.includes(script) ? id : undefined
  const epicId = await epicWithOpenWork($, options.checkpointAt, closedTask)
  if (epicId === undefined) return skip('no active epic with open work left at this boundary')
  const executor = await executorFor($, epicId)
  if (executor === null) return skip(`no executor invoked in this session or stored for ${epicId}`)

  await update($, armedAtom, () => ({ epicId, executor }))
  return { ...ran, context: [...(ran.context ?? []), `${CHECKPOINT_NOTE} Epic: ${epicId}.`] } as ToolCallResult
}

// A main-thread call after a backgrounded close: once the close's task finished, the gates run on
// this call's result, once.
async function armFinished($: EngineInterface, ran: ToolCallResult, options: CheckpointOptions): Promise<ToolCallResult> {
  const pending = await read($, pendingAtom)
  if (pending?.finished !== true) return ran
  await update($, pendingAtom, () => null)
  return arm($, ran, options, pending.script, pending.id)
}

// A background task's notification, in a prompt's text: its id, status, exit code and output file.
const tag = (text: string, name: string): string | undefined =>
  new RegExp(`<${name}>([^<]*)</${name}>`).exec(text)?.[1]

// The notification of the backgrounded close's task: finished cleanly marks it so, anything else
// forgets it. Clean is `completed`, with exit code 0 when the close ended its line, and no problem
// line from the script in the task's output.
async function taskNotified($: EngineInterface, text: string): Promise<void> {
  const pending = await read($, pendingAtom)
  if (pending === null || pending.finished === true || tag(text, 'task-id') !== pending.taskId) return
  const status = tag(text, 'status')
  const exitCode = /\(exit code (\d+)\)/.exec(tag(text, 'summary') ?? '')?.[1]
  let problem: string | undefined
  if (status !== 'completed') problem = `its task ${status ?? 'ended'}`
  else if (pending.endsLine && exitCode !== undefined && exitCode !== '0') problem = `it exited ${exitCode}`
  else {
    const file = tag(text, 'output-file')
    const out = file === undefined ? '' : await $.fs.read(file).catch(() => '')
    if (typeof out === 'string' && REPORTED.test(out)) problem = 'the script reported a problem'
  }
  if (problem === undefined) {
    await update($, pendingAtom, () => ({ ...pending, finished: true as const }))
    return
  }
  await update($, pendingAtom, () => null)
  debug($, `${pending.script} ${pending.id} did not arm: ${problem}`)
}

export function registerCheckpoint(on: On, options: CheckpointOptions): void {
  // The main thread's next model request carries the note of a checkpoint armed since the last one.
  on('turn.step', async function* ($, e, next) {
    if (e.agentId === undefined) {
      const armed = await readArmed($)
      if (armed !== null && armed.noteRead !== true) await update($, armedAtom, () => ({ ...armed, noteRead: true as const }))
    }
    return yield* next(e)
  })

  // A main-thread call made after the note was read disarms (see keptWorking). A subagent's calls
  // say nothing about the main thread's run. Three hooks cover every tool (the engine takes one
  // hook per matcher): Skill and Bash, which also do their own work, and the rest. Each main-thread
  // call also takes the note of a backgrounded close that finished since.
  on('tool.call', { tool: /^(?!Skill$|Bash$)/ }, async ($, e, next) => {
    if (e.agentId !== undefined) return next(e)
    await keptWorking($)
    return armFinished($, await next(e), options)
  })

  on('tool.call', { tool: 'Skill' }, async ($, e, next) => {
    if (e.agentId === undefined) await keptWorking($)
    const ran = await next(e)
    if (e.agentId !== undefined) return ran
    // A failed Skill call did not load the skill.
    if (ran.isError !== true && ran.deny === undefined) await skillInvoked($, e.skill)
    return armFinished($, ran, options)
  })

  on('tool.call', { tool: 'Bash' }, async ($, e, next) => {
    if (e.agentId === undefined) await keptWorking($)
    const ran = await next(e)
    if (e.agentId !== undefined) return ran
    const script = boundaryCall(e.command, BOUNDARY[options.checkpointAt])
    if (script === undefined) return armFinished($, ran, options)
    const id = script.args[0] ?? ''
    // Moved to the background, its result comes before the close ran: its task's notification
    // says when it finished.
    const taskId = backgroundTask(ran)
    if (taskId !== undefined) {
      await update($, pendingAtom, () => ({ script: script.name, id, taskId, endsLine: script.endsLine }))
      debug($, `${script.name} ${id} runs in the background (task ${taskId}); it can arm once that task finishes`)
      return ran
    }
    if (e.run_in_background === true) {
      debug($, `${script.name} ${id} did not arm: run in the background with no task id to wait on`)
      return ran
    }
    if (script.endsLine && !exitedClean(ran)) {
      debug($, `${script.name} ${id} did not arm: it exited non-zero`)
      return ran
    }
    if (REPORTED.test(output(ran))) {
      debug($, `${script.name} ${id} did not arm: the script reported a problem`)
      return ran
    }
    return arm($, ran, options, script.name, id)
  })

  // A background task's notification, idle or into a running turn: maybe the backgrounded close's.
  on('prompt.submit', async ($, e, next) => {
    const submitted = await next(e)
    if (e.text.includes('<task-notification>')) await taskNotified($, e.text)
    return submitted
  })

  // The same skill typed as a slash command; `/clear` starts the session over.
  on('command.run', async ($, e, next) => {
    const ran = await next(e)
    if (e.command === 'clear') await reset($)
    else await skillInvoked($, e.command)
    return ran
  })
}
