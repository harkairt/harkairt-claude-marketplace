import { expect, mock, test } from 'claude-code/testing'
import type { On, ProcessRunResult, SessionRateLimit } from 'claude-code'

const NOW = Date.UTC(2026, 11, 1, 12, 0, 0)
const SESSION = '0b6f6c1e-5a43-4d1e-9a51-2b0c0d7e9f10'
const FILE = `/tmp/claude_usage_awareness/sessions/${SESSION}.usage.json`
const FIVE = { kind: 'five_hour', percentUsed: 41.5, resetsAt: '2026-12-01T15:00:00Z' }
const SEVEN = { kind: 'seven_day', percentUsed: 23, resetsAt: '2026-12-05T07:00:00Z' }
const STEP = { turnId: 't1', index: 0, model: 'claude-opus-5-5', messageCount: 1 }

type World = { files: Map<string, string>; rateLimits: SessionRateLimit[] }

function ran(exitCode: number): ProcessRunResult {
  return { exitCode, stdout: '', stderr: '', isStdoutTruncated: false, isStderrTruncated: false }
}

function seat(on: On, rateLimits: SessionRateLimit[], env: Record<string, string> = {}): World {
  const world: World = { files: new Map(), rateLimits }
  mock.env(on, env)
  mock.clock(on, { now: NOW })
  on('session.id', () => ({ value: SESSION }))
  on('session.start', ($, e) => ({ cwd: e.cwd }))
  on('session.measure', ($, e) => ({ changed: e.changed }))
  on('session.end', ($, e) => ({ sessionId: e.sessionId }))
  on('turn.step', async function* ($, e) {
    return { turnId: e.turnId, index: e.index, answer: '', toolUses: [], stopReason: null, usage: null }
  })
  on('session.usage', () => ({
    value: { startedAt: 0, context: { window: 200_000 }, rateLimits: world.rateLimits },
  }))
  on('fs.write', ($, e) => {
    world.files.set(e.path, e.text)

    return { value: undefined }
  })
  on('process.run', ($, e) => {
    const [cmd, , from, to] = e.argv
    if (cmd === 'rm' && from !== undefined) {
      world.files.delete(from)

      return { value: ran(0) }
    }
    const text = from === undefined ? undefined : world.files.get(from)
    if (cmd !== 'mv' || to === undefined || text === undefined) {
      return { value: ran(1) }
    }
    world.files.delete(from as string)
    world.files.set(to, text)

    return { value: ran(0) }
  })

  return world
}

async function drain(stream: AsyncIterable<unknown>) {
  for await (const chunk of stream) {
    void chunk
  }
}

const start = { cwd: '/w', surface: 'terminal', isInteractive: true } as const

test('writes both limits to the file of its own session at session start', async ($, on) => {
  const world = seat(on, [FIVE, SEVEN])
  await $.session.start(start)

  expect(JSON.parse(world.files.get(FILE) ?? 'null')).toEqual({
    fetched_at: NOW / 1000,
    source: 'mod',
    five_hour: { utilization: 41.5, resets_at: '2026-12-01T15:00:00Z' },
    seven_day: { utilization: 23, resets_at: '2026-12-05T07:00:00Z' },
  })
  expect([...world.files.keys()]).toEqual([FILE])
})

test('writes again after each measurement', async ($, on) => {
  const world = seat(on, [], { USAGE_AWARENESS_STATE_DIR: '/s' })
  await $.session.start(start)
  expect(world.files.size).toBe(0)

  await $.session.measure({ context: { window: 200_000 }, rateLimits: [SEVEN], changed: ['context'] })

  expect(JSON.parse(world.files.get(`/s/sessions/${SESSION}.usage.json`) ?? 'null')).toEqual({
    fetched_at: NOW / 1000,
    source: 'mod',
    seven_day: { utilization: 23, resets_at: '2026-12-05T07:00:00Z' },
  })
})

test('writes after each model response of the main loop, before its tools run', async ($, on) => {
  const world = seat(on, [])
  await $.session.start(start)
  world.rateLimits = [FIVE]

  await drain($.turn.step({ ...STEP, agentId: 'a1' }))
  expect(world.files.size).toBe(0)

  await drain($.turn.step(STEP))
  expect(JSON.parse(world.files.get(FILE) ?? 'null')?.five_hour?.utilization).toBe(41.5)
})

test('skips the write when there is no 5-hour or 7-day reading', async ($, on) => {
  const world = seat(on, [{ kind: 'spend_limit', percentUsed: 50 }])
  await $.session.start(start)
  await $.session.measure({ context: { window: 200_000 }, rateLimits: [], changed: ['context'] })

  expect(world.files.size).toBe(0)
})

test('deletes the file of the session when the session ends', async ($, on) => {
  const world = seat(on, [FIVE])
  await $.session.start(start)
  expect(world.files.has(FILE)).toBe(true)

  await $.session.end({ reason: 'prompt_input_exit', sessionId: SESSION, resume: { id: SESSION } } as never)

  expect(world.files.size).toBe(0)
})
