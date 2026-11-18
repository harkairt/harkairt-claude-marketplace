export type Status = 'idle' | 'preparing' | 'playing' | 'paused'
export type Speed = 1 | 1.1 | 1.2 | 1.3

declare module 'claude-code' {
  interface PluginState {
    'brief-playbar': {
      status: Status
      mtimeMs: number | null
      now: number
      speed: Speed
    }
  }
}
