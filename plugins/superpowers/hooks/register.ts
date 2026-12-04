// Fork-only: a compact label for the active beads epic, `sp <epic-id> <closed>/<total>`, added to
// the footer's mode labels and counting the epic's task beads. It refreshes at session start, when a turn ends, and right after
// a Bash call that can move a bead, so it counts up as tasks close. With no `br`, no `.beads/`, or
// no active epic it shows nothing.
import { atom, read, update } from 'claude-code'
import type { EngineInterface, Register } from 'claude-code'

import type { EpicLabel } from '../types'
import { listEpics, listIssues, scriptCall } from './br'
import { checkpointAtTurnEnd, checkpointOptions, registerCheckpoint } from './checkpoint'

// Bash commands that can change what the entry shows.
const MOVES_BEADS = scriptCall(['br', 'close-task', 'close-feature', 'close-epic', 'task-done', 'speckit-import'])

const label = atom({ plugin: 'superpowers', key: 'epic' } as const, null)

// Each refresh takes a number; only the latest one to finish may write the entry.
let latest = 0

async function refresh($: EngineInterface) {
  const mine = ++latest
  const [epics, tasks] = await Promise.all([
    listEpics($),
    listIssues($, 'task', true),
  ])
  if (mine !== latest) return
  const epic = epics?.find(e => e.status !== 'closed')
  let text: EpicLabel = null
  if (epic !== undefined) {
    const own = (tasks ?? []).filter(t => t.id.startsWith(`${epic.id}.`))
    const closed = own.filter(t => t.status === 'closed').length
    text = own.length === 0 ? `sp ${epic.id}` : `sp ${epic.id} ${closed}/${own.length}`
  }
  await update($, label, () => text)
}

export const register: Register = (on, options) => {
  registerCheckpoint(on, checkpointOptions(options))

  on('session.start', async ($, e, next) => {
    const started = await next(e)
    await refresh($)
    return started
  })

  on('turn.complete', async ($, e, next) => {
    const completed = await next(e)
    if (e.agentId === undefined) {
      // The run checkpoint's turn end rides here (one unmatched turn.complete hook per plugin), and
      // runs whatever the refresh does: an armed run must not be left idle.
      try {
        await refresh($)
      } finally {
        await checkpointAtTurnEnd($, e)
      }
    }
    return completed
  })

  on('ui.render', { component: 'SessionMode' }, async ($, e, next) => {
    const shown = await read($, label)
    return next(shown === null ? e : { ...e, props: { ...e.props, modes: [...e.props.modes, shown] } })
  })

  // Not a guard: should the refresh throw, the call's own result still stands (next(e) replays
  // it once next has run, and runs the call if it had not).
  on('tool.call', { tool: 'Bash' }, async ($, e, next) => {
    const ran = await next(e)
    if (MOVES_BEADS.test(e.command)) await refresh($)
    return ran
  }).catch(($, e, next) => next(e))
}
