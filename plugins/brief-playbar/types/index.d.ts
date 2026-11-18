export type Status = 'idle' | 'preparing' | 'playing' | 'paused'

declare module 'claude-code' {
  interface PluginState {
    'brief-playbar': {
      status: Status
      mtimeMs: number | null
      now: number
    }
  }
}
