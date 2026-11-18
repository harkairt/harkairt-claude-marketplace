import { expect, test } from 'claude-code/testing'

import { ago } from './ago'

const NOW = Date.UTC(2026, 10, 18, 12, 0)
const SECOND = 1_000
const MINUTE = 60 * SECOND
const HOUR = 60 * MINUTE
const DAY = 24 * HOUR

test('says just now under a minute', () => {
  expect(ago(NOW, NOW)).toBe('just now')
  expect(ago(NOW - 59 * SECOND, NOW)).toBe('just now')
})

test('says the whole minutes, hours or days that passed, in one unit', () => {
  expect(ago(NOW - MINUTE, NOW)).toBe('1 min ago')
  expect(ago(NOW - (59 * MINUTE + 59 * SECOND), NOW)).toBe('59 min ago')
  expect(ago(NOW - HOUR, NOW)).toBe('1 h ago')
  expect(ago(NOW - (23 * HOUR + 59 * MINUTE), NOW)).toBe('23 h ago')
  expect(ago(NOW - DAY, NOW)).toBe('1 d ago')
  expect(ago(NOW - (12 * DAY + 5 * HOUR), NOW)).toBe('12 d ago')
})

test('says just now for a time ahead of the clock', () => {
  expect(ago(NOW + 5 * MINUTE, NOW)).toBe('just now')
})
