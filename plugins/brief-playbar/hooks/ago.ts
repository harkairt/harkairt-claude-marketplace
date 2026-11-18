const MINUTE = 60_000
const HOUR = 60 * MINUTE
const DAY = 24 * HOUR

export function ago(mtimeMs: number, nowMs: number): string {
  const elapsed = nowMs - mtimeMs
  if (elapsed < MINUTE) {
    return 'just now'
  }

  if (elapsed < HOUR) {
    return `${Math.floor(elapsed / MINUTE)} min ago`
  }

  return elapsed < DAY ? `${Math.floor(elapsed / HOUR)} h ago` : `${Math.floor(elapsed / DAY)} d ago`
}
