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

async function sessionsDir($: EngineInterface): Promise<string> {
  return `${(await $.env.get('USAGE_AWARENESS_STATE_DIR')) || DEFAULT_STATE_DIR}/sessions`
}

async function usageFile($: EngineInterface, sessionId: string): Promise<string | undefined> {
  return /^[A-Za-z0-9._-]+$/.test(sessionId) ? `${await sessionsDir($)}/${sessionId}.usage.json` : undefined
}

async function writeUsage($: EngineInterface, rateLimits: readonly SessionRateLimit[]) {
  const found = readings(rateLimits)
  const file = await usageFile($, await $.session.id())
  if (Object.keys(found).length === 0 || file === undefined) {
    return
  }

  const now = await $.clock.now()
  const usage = { fetched_at: Math.floor(now / 1000), source: 'mod', ...found }
  const tmp = `${file}.${now}.${Math.random().toString(36).slice(2)}.tmp`
  // $.fs has no rename, and the shell hook may read the file while it is written.
  await $.fs.write(tmp, JSON.stringify(usage))
  await $.process.run(['mv', '-f', tmp, file])
}

async function writeCurrentUsage($: EngineInterface) {
  const { rateLimits } = await $.session.usage()
  await writeUsage($, rateLimits)
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    const result = await next(e)
    await writeCurrentUsage($).catch(() => undefined)

    return result
  })

  on('session.measure', async ($, e, next) => {
    await writeUsage($, e.rateLimits).catch(() => undefined)

    return next(e)
  })

  on('turn.step', async function* ($, e, next) {
    const result = yield* next(e)
    if (e.agentId === undefined) {
      await writeCurrentUsage($).catch(() => undefined)
    }

    return result
  })

  on('session.end', async ($, e, next) => {
    const file = await usageFile($, e.sessionId).catch(() => undefined)
    if (file !== undefined) {
      await $.process.run(['rm', '-f', file]).catch(() => undefined)
    }

    return next(e)
  })
}
