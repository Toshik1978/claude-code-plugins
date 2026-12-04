// Fork-only: the `br` plumbing the epic-status label and the run checkpoint share: the pattern for
// a script or `br` call inside a Bash command, and the listings of beads.
import type { EngineInterface } from 'claude-code'

// A Bash command that runs one of these names (as a command word, so also inside a compound
// command or behind a path).
export const scriptCall = (names: readonly string[]): RegExp =>
  new RegExp(`(^|[\\s/;&|(])(${names.join('|')})(\\s|$)`)

// A br stuck on a lock must not hold up the Bash result the caller rides on.
const BR_TIMEOUT_MS = 5000

export type Issue = { id: string; status: string }

// Runs one br listing and returns its stdout, or undefined when br is missing, fails, times out,
// or prints more than process.run keeps (a cut listing would miscount).
async function runBr($: EngineInterface, args: string[]): Promise<string | undefined> {
  try {
    const run = await $.process.run(['br', 'list', ...args], { timeoutMs: BR_TIMEOUT_MS })
    if (run.exitCode !== 0 || run.isStdoutTruncated) return undefined
    return run.stdout
  } catch {
    return undefined
  }
}

// The active epic, from a JSON listing (a handful of epics at most).
export async function listEpics($: EngineInterface): Promise<Issue[] | undefined> {
  const out = await runBr($, ['--type', 'epic', '--label', 'sp-active', '--json'])
  if (out === undefined) return undefined
  try {
    const parsed: { issues?: Issue[] } = JSON.parse(out)
    return parsed.issues ?? []
  } catch {
    return undefined
  }
}

// Every bead of one type with its id and status, as CSV: a JSON listing carries each bead's full
// body and can outgrow process.run's stdout cap on a large workspace. Without `all`, br leaves
// the closed ones out.
export async function listIssues($: EngineInterface, type: string, all: boolean): Promise<Issue[] | undefined> {
  const out = await runBr($, ['--type', type, ...(all ? ['--all'] : []), '--format', 'csv', '--fields', 'id,status'])
  if (out === undefined) return undefined
  const rows = out.split(/\r?\n/).filter(line => line !== '')
  if (rows[0] !== 'id,status') return undefined
  return rows.slice(1).map(line => {
    const [id = '', status = ''] = line.split(',').map(cell => cell.replace(/^"|"$/g, ''))
    return { id, status }
  })
}
