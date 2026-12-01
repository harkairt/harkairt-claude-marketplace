import { expect, mock, test } from 'claude-code/testing'
import type { On, ProcessRunResult, SessionRateLimit } from 'claude-code'

const NOW = Date.UTC(2026, 11, 1, 12, 0, 0)
const CACHE = '/tmp/claude_usage_awareness/usage.json'
const FIVE = { kind: 'five_hour', percentUsed: 41.5, resetsAt: '2026-12-01T15:00:00Z' }
const SEVEN = { kind: 'seven_day', percentUsed: 23, resetsAt: '2026-12-05T07:00:00Z' }

type Disk = { files: Map<string, string> }

function ran(exitCode: number): ProcessRunResult {
  return { exitCode, stdout: '', stderr: '', isStdoutTruncated: false, isStderrTruncated: false }
}

function seat(on: On, rateLimits: SessionRateLimit[], env: Record<string, string> = {}): Disk {
  const disk: Disk = { files: new Map() }
  mock.env(on, env)
  mock.clock(on, { now: NOW })
  on('session.start', ($, e) => ({ cwd: e.cwd }))
  on('session.measure', ($, e) => ({ changed: e.changed }))
  on('session.usage', () => ({
    value: { startedAt: 0, context: { window: 200_000 }, rateLimits },
  }))
  on('fs.write', ($, e) => {
    disk.files.set(e.path, e.text)

    return { value: undefined }
  })
  on('process.run', ($, e) => {
    const [cmd, , from, to] = e.argv
    const text = from === undefined ? undefined : disk.files.get(from)
    if (cmd !== 'mv' || to === undefined || text === undefined) {
      return { value: ran(1) }
    }
    disk.files.delete(from as string)
    disk.files.set(to, text)

    return { value: ran(0) }
  })

  return disk
}

test('writes both limits to the shared cache at session start', async ($, on) => {
  const disk = seat(on, [FIVE, SEVEN])
  await $.session.start({ cwd: '/w', surface: 'terminal', isInteractive: true })

  expect(JSON.parse(disk.files.get(CACHE) ?? 'null')).toEqual({
    fetched_at: NOW / 1000,
    source: 'mod',
    five_hour: { utilization: 41.5, resets_at: '2026-12-01T15:00:00Z' },
    seven_day: { utilization: 23, resets_at: '2026-12-05T07:00:00Z' },
  })
  expect([...disk.files.keys()]).toEqual([CACHE])
})

test('writes again after each measurement, so the cache stays fresh', async ($, on) => {
  const disk = seat(on, [], { USAGE_AWARENESS_STATE_DIR: '/s' })
  await $.session.start({ cwd: '/w', surface: 'terminal', isInteractive: true })
  expect(disk.files.size).toBe(0)

  await $.session.measure({ context: { window: 200_000 }, rateLimits: [SEVEN], changed: ['context'] })

  expect(JSON.parse(disk.files.get('/s/usage.json') ?? 'null')).toEqual({
    fetched_at: NOW / 1000,
    source: 'mod',
    seven_day: { utilization: 23, resets_at: '2026-12-05T07:00:00Z' },
  })
})

test('skips the write when there is no 5-hour or 7-day reading', async ($, on) => {
  const disk = seat(on, [{ kind: 'spend_limit', percentUsed: 50 }])
  await $.session.start({ cwd: '/w', surface: 'terminal', isInteractive: true })
  await $.session.measure({ context: { window: 200_000 }, rateLimits: [], changed: ['context'] })

  expect(disk.files.size).toBe(0)
})
