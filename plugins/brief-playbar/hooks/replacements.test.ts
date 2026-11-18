import { expect, test } from 'claude-code/testing'

import { parseReplacements } from './replacements'

test('reads an object of word to spoken text', () => {
  expect(parseReplacements('{ "wdyt?": "what do you think?" }')).toEqual({ 'wdyt?': 'what do you think?' })
})

test('refuses text that is not JSON, or JSON of another shape', () => {
  expect(parseReplacements('{ "wdyt?": ')).toBeUndefined()
  expect(parseReplacements('["wdyt?"]')).toBeUndefined()
  expect(parseReplacements('{ "wdyt?": 1 }')).toBeUndefined()
  expect(parseReplacements('null')).toBeUndefined()
})
