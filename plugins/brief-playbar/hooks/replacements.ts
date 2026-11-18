import type { Replacements } from './speech'

function isReplacements(value: unknown): value is Replacements {
  return (
    typeof value === 'object' &&
    value !== null &&
    !Array.isArray(value) &&
    Object.values(value).every(spoken => typeof spoken === 'string')
  )
}

export function parseReplacements(text: string): Replacements | undefined {
  try {
    const value: unknown = JSON.parse(text)

    return isReplacements(value) ? value : undefined
  } catch {
    return undefined
  }
}
