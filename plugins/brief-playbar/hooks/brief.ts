const BRIEF_HEADING = /^#\s.*\bBrief\s*$/
const TOP_HEADING = /^#\s/

export function briefOf(answer: string): string | undefined {
  const lines = answer.split('\n')
  const start = lines.findIndex(line => BRIEF_HEADING.test(line))
  if (start === -1) {
    return undefined
  }

  const rest = lines.slice(start + 1)
  const end = rest.findIndex(line => TOP_HEADING.test(line))
  const brief = (end === -1 ? rest : rest.slice(0, end)).join('\n').trim()

  return brief === '' ? undefined : brief
}
