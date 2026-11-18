export type Replacements = Readonly<Record<string, string>>

function plainMarkdown(line: string): string {
  return line
    .replace(/^\s*>\s?/, '')
    .replace(/^\s*#{1,6}\s+/, '')
    .replace(/\[([^\]]*)\]\([^)]*\)/g, '$1')
    .replace(/`([^`]*)`/g, '$1')
    .replace(/(\*\*|__)(.+?)\1/g, '$2')
    .replace(/(^|\W)[*_]([^*_\s][^*_]*?)[*_](?=\W|$)/g, '$1$2')
}

function plainSymbols(line: string): string {
  return line
    .replace(/\s*[→⇒⟶]\s*/g, ' to ')
    .replace(/[0-9#*]️?⃣/g, '')
    .replace(/[\p{Extended_Pictographic}️‍]/gu, '')
    .replace(/[ \t]{2,}/g, ' ')
    .trim()
}

const WORD_CHAR = String.raw`[\p{L}\p{N}_]`
const STARTS_WITH_WORD_CHAR = new RegExp(`^${WORD_CHAR}`, 'u')
const ENDS_WITH_WORD_CHAR = new RegExp(`${WORD_CHAR}$`, 'u')

function wholeWord(word: string): string {
  const before = STARTS_WITH_WORD_CHAR.test(word) ? `(?<!${WORD_CHAR})` : ''
  const after = ENDS_WITH_WORD_CHAR.test(word) ? `(?!${WORD_CHAR})` : ''

  return `${before}${word.replace(/[.*+?^${}()|[\]\\/]/g, '\\$&')}${after}`
}

function replaced(text: string, replacements: Replacements): string {
  const words = Object.keys(replacements)
    .filter(word => word !== '')
    .sort((a, b) => b.length - a.length)
  if (words.length === 0) {
    return text
  }

  const spoken = new Map(Object.entries(replacements).map(([word, said]) => [word.toLowerCase(), said]))

  return text.replace(new RegExp(words.map(wholeWord).join('|'), 'giu'), found => spoken.get(found.toLowerCase()) ?? found)
}

export function toSpeech(markdown: string, replacements: Replacements = {}): string {
  return markdown
    .split('\n')
    .map(line => plainSymbols(replaced(plainMarkdown(line), replacements)))
    .join('\n')
    .trim()
}
