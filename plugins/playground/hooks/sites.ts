import type { EngineInterface } from 'claude-code'

export type Dollar = Pick<EngineInterface, 'state' | 'ui' | 'process' | 'command' | 'theme'>

export const MARK = '✦'

export const SITES = [
  { id: 'AbovePrompt', what: 'band row: git branch and tool calls' },
  { id: 'BesidePrompt', what: 'gauge of tool calls this turn' },
  { id: 'ContextMenu', what: 'right-click rows: quote, explain code' },
  { id: 'ToolUse', what: 'card under Bash rows: command, time, result' },
  { id: 'ToolResult', what: 'line under Bash results: output lines' },
  { id: 'ToolGroup', what: 'line under folded tool groups: call count' },
  { id: 'UserMessage', what: 'folds a message over 2000 chars' },
  { id: 'AssistantMessage', what: 'marker above the first block of a reply' },
  { id: 'CommandOutput', what: '/showcase output drawn as a tree' },
  { id: 'AskUserQuestion', what: 'header row above the question card' },
  { id: 'AgentRow', what: 'tokens and cost on subagent rows' },
  { id: 'SessionMode', what: 'adds a mode label' },
  { id: 'PromptHint', what: 'adds to the hint line' },
  { id: 'Spinner', what: 'marks the working word' },
  { id: 'Backdrop', what: 'theme scene behind the chat (off by default)' },
  { id: 'Toast', what: 'toast when a Bash call fails' },
  { id: 'Status', what: 'status line with the tool call count' },
  { id: 'ControlsBand', what: 'controls: mood Select and Run tests in the band row' },
  { id: 'ControlsGauge', what: 'controls: animated Client gauge beside the prompt' },
  { id: 'ControlsFixIt', what: 'controls: Fix it button on failed Bash rows' },
] as const

export type SiteId = (typeof SITES)[number]['id']

const OFF_BY_DEFAULT: ReadonlySet<string> = new Set(['Backdrop'])

export function isOn(map: Record<string, boolean>, id: SiteId): boolean {
  return map[id] ?? !OFF_BY_DEFAULT.has(id)
}
