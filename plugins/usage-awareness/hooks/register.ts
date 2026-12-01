import type { EngineInterface, Register, SessionRateLimit } from 'claude-code'

const DEFAULT_STATE_DIR = '/tmp/claude_usage_awareness'
const WINDOWS = ['five_hour', 'seven_day'] as const

type Reading = { utilization: number; resets_at: string | null }

function readings(rateLimits: readonly SessionRateLimit[]): Partial<Record<(typeof WINDOWS)[number], Reading>> {
  const found: Partial<Record<(typeof WINDOWS)[number], Reading>> = {}
  for (const kind of WINDOWS) {
    const limit = rateLimits.find(candidate => candidate.kind === kind)
    if (limit !== undefined) {
      found[kind] = { utilization: limit.percentUsed, resets_at: limit.resetsAt ?? null }
    }
  }

  return found
}

async function configKey($: EngineInterface): Promise<string> {
  const configDir = (await $.env.get('CLAUDE_CONFIG_DIR')) || `${(await $.env.get('HOME')) ?? ''}/.claude`
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(configDir))

  return [...new Uint8Array(digest)]
    .slice(0, 4)
    .map(byte => byte.toString(16).padStart(2, '0'))
    .join('')
}

async function writeCache($: EngineInterface, rateLimits: readonly SessionRateLimit[]) {
  const found = readings(rateLimits)
  if (Object.keys(found).length === 0) {
    return
  }

  const base = (await $.env.get('USAGE_AWARENESS_STATE_DIR')) || DEFAULT_STATE_DIR
  const dir = `${base}/${await configKey($)}`
  const now = await $.clock.now()
  const cache = { fetched_at: Math.floor(now / 1000), source: 'mod', ...found }
  const tmp = `${dir}/.usage.mod.${now}.${Math.random().toString(36).slice(2)}`
  // $.fs has no rename, and the shell hook may read the cache while it is written.
  await $.fs.write(tmp, JSON.stringify(cache))
  await $.process.run(['mv', '-f', tmp, `${dir}/usage.json`])
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    const result = await next(e)
    const { rateLimits } = await $.session.usage()
    await writeCache($, rateLimits).catch(() => undefined)

    return result
  })

  on('session.measure', async ($, e, next) => {
    await writeCache($, e.rateLimits).catch(() => undefined)

    return next(e)
  })
}
