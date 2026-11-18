import { expect, test } from 'claude-code/testing'

import { briefOf } from './brief'

test('takes the Brief section up to the next top heading, quote markers kept', () => {
  const answer = [
    '---',
    '# 🔑 Key',
    '- ✏️ The band hides.',
    '# 🧭 Brief',
    '> The band hides without a brief.',
    '> Play reads it.',
    '',
    '# 🎯 Goal',
    'Merge the PR.',
  ].join('\n')

  expect(briefOf(answer)).toBe('> The band hides without a brief.\n> Play reads it.')
})

test('takes the Brief section to the end of the reply, with its subheadings', () => {
  expect(briefOf('# 🧭 Brief\n> Done.\n## Detail\n> More.\n')).toBe('> Done.\n## Detail\n> More.')
})

test('finds no Brief in a reply without that section, or with an empty one', () => {
  expect(briefOf('# 🎯 Goal\nMerge the PR.')).toBeUndefined()
  expect(briefOf('The brief is short.')).toBeUndefined()
  expect(briefOf('# 🧭 Brief\n\n# 🎯 Goal\nMerge.')).toBeUndefined()
})
