// The values the caffeinate mod keeps in $.state.

// What the footer's mode labels show for this session: `☕` while awake, null while released.
export type Label = string | null

declare module 'claude-code' {
  interface PluginState {
    caffeinate: { label: Label }
  }
}
