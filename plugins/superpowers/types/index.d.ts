// The values the superpowers mod keeps in $.state.

// The active epic's label in the footer's mode labels (`sp <epic-id> <closed>/<total>`), or null
// when there is no active epic.
export type EpicLabel = string | null

// The executor skill the main thread invoked last, which the run checkpoint arms against.
export type CheckpointExecutor = 'subagent-driven-development' | 'executing-plans'

// A checkpoint armed at a boundary: the active epic's id and the executor it armed under, and how
// many times its turn-end compaction has waited so far (absent before the first wait). `noteRead`
// once a model request went out after the arming: the model has read the note asking it to stop.
export type CheckpointArmed = { epicId: string; executor: CheckpointExecutor; deferred?: number; noteRead?: true }

// A boundary close that moved to the background (the Bash tool's run_in_background, or a call
// that outran its timeout): the script and the bead it closes, the background task it runs as,
// whether it ended its line (its exit code then is the close's), and, once the task's
// notification said it finished cleanly, `finished`.
export type CheckpointPending = { script: string; id: string; taskId: string; endsLine: boolean; finished?: true }

declare module 'claude-code' {
  interface PluginState {
    superpowers: {
      epic: EpicLabel
      executor: CheckpointExecutor | null
      armed: CheckpointArmed | null
      pending: CheckpointPending | null
    }
  }
}
