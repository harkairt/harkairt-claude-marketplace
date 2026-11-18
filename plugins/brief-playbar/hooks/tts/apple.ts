import type { EngineInterface } from 'claude-code'

import type { Synthesis } from './index'

const SAY_TIMEOUT_MS = 120_000

export async function synthesize($: EngineInterface, text: string, folder: string): Promise<Synthesis> {
  const audio = `${folder}/brief.aiff`
  const said = await $.process.run(['say', '-o', audio], { stdin: text, timeoutMs: SAY_TIMEOUT_MS })

  return said.exitCode === 0 ? { audio } : { error: said.stderr.trim() }
}
