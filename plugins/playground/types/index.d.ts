declare module 'claude-code' {
  interface PluginState {
    playground: {
      enabled: Record<string, boolean>
      toolCalls: number
      turnCalls: number
      lastEvent: string
      branch: string
      durations: Record<string, number>
      mood: string
      run: { state: 'idle' | 'running' | 'ok' | 'failed'; detail: string }
    }
  }
}
