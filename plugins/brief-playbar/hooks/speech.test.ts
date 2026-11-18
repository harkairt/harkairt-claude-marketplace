import { expect, test } from 'claude-code/testing'

import { toSpeech } from './speech'

test('reads a quoted brief without the quote markers', () => {
  expect(toSpeech('> The band works.\n> Tests pass.\n')).toBe('The band works.\nTests pass.')
})

test('reads markdown markup as its plain words', () => {
  expect(toSpeech('# Brief')).toBe('Brief')
  expect(toSpeech('It is **done** and _tested_.')).toBe('It is done and tested.')
  expect(toSpeech('Run `npm test` now.')).toBe('Run npm test now.')
  expect(toSpeech('See [the PR](https://github.com/o/r/pull/7) first.')).toBe('See the PR first.')
  expect(toSpeech('Keep snake_case_names.')).toBe('Keep snake_case_names.')
})

test('reads a word as its replacement', () => {
  expect(toSpeech('> wdyt? Ship it.', { 'wdyt?': 'what do you think?' })).toBe('what do you think? Ship it.')
})

test('finds a word in any case, and only as a whole word', () => {
  expect(toSpeech('WDYT? Yes.', { 'wdyt?': 'what do you think?' })).toBe('what do you think? Yes.')
  expect(toSpeech('PR open, see prs, april, pr.', { pr: 'pull request' })).toBe(
    'pull request open, see prs, april, pull request.',
  )
  expect(toSpeech('awdyt? no', { 'wdyt?': 'what do you think?' })).toBe('awdyt? no')
})

test('replaces after the markup goes and before the emoji go, once per word', () => {
  expect(toSpeech('**wdyt?**', { 'wdyt?': 'what do you think?' })).toBe('what do you think?')
  expect(toSpeech('Merged 🚀 today', { '🚀': 'and shipped' })).toBe('Merged and shipped today')
  expect(toSpeech('A pr.', { pr: 'pull request', request: 'ask' })).toBe('A pull request.')
})

test('drops emoji and reads an arrow as "to"', () => {
  expect(toSpeech('🧭 Coverage 95.98% → 96.04% ✅')).toBe('Coverage 95.98% to 96.04%')
  expect(toSpeech('`useAuth` → `useSession`, 1️⃣ done')).toBe('useAuth to useSession, done')
})
