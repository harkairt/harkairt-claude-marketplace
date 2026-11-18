import { expect, test } from 'claude-code/testing'

import { serviceNamed } from './index'

test('names a known service, and falls back to apple for any other name', () => {
  expect(serviceNamed('apple')).toBe('apple')
  expect(serviceNamed('elevenlabs')).toBe('apple')
  expect(serviceNamed(undefined)).toBe('apple')
})
