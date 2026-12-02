import { atom, read, update } from 'claude-code'
import type { Register, StateDollar, ThemeSetArgs } from 'claude-code'

const PANE = 'showcase'
const TITLE = 'Showcase'
const MARK = '✦'
const LONG_MESSAGE = 2000
const KEPT_DURATIONS = 100

const SITES = [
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
] as const

type SiteId = (typeof SITES)[number]['id']

const OFF_BY_DEFAULT: ReadonlySet<string> = new Set(['Backdrop'])

const enabled = atom({ plugin: 'playground', key: 'enabled' } as const, {})
const toolCalls = atom({ plugin: 'playground', key: 'toolCalls' } as const, 0)
const turnCalls = atom({ plugin: 'playground', key: 'turnCalls' } as const, 0)
const lastEvent = atom({ plugin: 'playground', key: 'lastEvent' } as const, '')
const branch = atom({ plugin: 'playground', key: 'branch' } as const, '')
const durations = atom({ plugin: 'playground', key: 'durations' } as const, {})

const SCENE = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1600 1000" preserveAspectRatio="xMidYMid slice">
<style>
.star { fill: #8a7cff; opacity: 0.18; transform-origin: 1380px 180px; animation: turn 60s linear infinite; }
.label { fill: #8a7cff; opacity: 0.35; font-family: sans-serif; font-size: 28px; }
@keyframes turn { from { transform: rotate(0deg); } to { transform: rotate(360deg); } }
</style>
<defs><linearGradient id="sky" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#1d1b3a" stop-opacity="0.35"/><stop offset="1" stop-color="#3a2d5c" stop-opacity="0.15"/></linearGradient></defs>
<rect width="1600" height="1000" fill="url(#sky)"/>
<path class="star" d="M1380 60 L1410 150 L1500 180 L1410 210 L1380 300 L1350 210 L1260 180 L1350 150 Z"/>
<text class="label" x="1260" y="340">${MARK} Backdrop</text>
</svg>`

const LOOK: ThemeSetArgs = {
  backdrop: { scene: 'showcase', glass: { blur: 12, opacity: 0.6 } },
}

function isOn(map: Record<string, boolean>, id: SiteId): boolean {
  return map[id] ?? !OFF_BY_DEFAULT.has(id)
}

function firstWord(input: unknown): string {
  const command =
    typeof input === 'object' && input !== null && 'command' in input
      ? (input as { command: unknown }).command
      : undefined
  return typeof command === 'string' ? (command.trim().split(/\s+/)[0] ?? '') : ''
}

function stdoutLines(output: unknown): number | undefined {
  const stdout =
    typeof output === 'object' && output !== null && 'stdout' in output
      ? (output as { stdout: unknown }).stdout
      : undefined
  return typeof stdout === 'string' ? stdout.split('\n').filter(line => line !== '').length : undefined
}

function gauge(count: number, cells: number): string {
  const filled = Math.min(cells, count)
  return '▮'.repeat(filled) + '▯'.repeat(cells - filled)
}

async function isSiteOn($: StateDollar, id: SiteId): Promise<boolean> {
  return isOn(await read($, enabled), id)
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    await update($, lastEvent, () => 'session.start')
    await $.command.register({
      name: 'showcase',
      description: 'Open the UI showcase control pane',
    })
    void $.ui.open({ id: PANE, title: TITLE, placement: 'widget' })
    void (async () => {
      const run = await $.process.run(['git', 'rev-parse', '--abbrev-ref', 'HEAD'], { cwd: e.cwd })
      const name = run.exitCode === 0 ? run.stdout.trim() : ''
      await update($, branch, () => name)
    })().catch(() => undefined)
    if (await isSiteOn($, 'Backdrop')) {
      void $.theme.set(LOOK)
    }

    return next(e)
  }).catch(($, e, next) => next(e))

  on('command.run', { command: 'showcase' }, async $ => {
    await update($, lastEvent, () => '/showcase')
    await $.ui.open({ id: PANE, title: TITLE })
    const map = await read($, enabled)
    const lines = SITES.map(site => `- ${isOn(map, site.id) ? 'on ' : 'off'} ${site.id}`)

    return { text: [`${MARK} UI showcase`, ...lines].join('\n') }
  })

  on('prompt.submit', async ($, e, next) => {
    await update($, turnCalls, () => 0)
    await update($, lastEvent, () => 'prompt.submit')

    return next(e)
  }).catch(($, e, next) => next(e))

  on('turn.complete', async ($, e, next) => {
    await update($, lastEvent, () => 'turn.complete')

    return next(e)
  }).catch(($, e, next) => next(e))

  on('tool.call', async ($, e, next) => {
    const startedAt = await $.clock.now()
    await update($, toolCalls, n => n + 1)
    await update($, turnCalls, n => n + 1)
    await update($, lastEvent, () => `tool.call ${e.tool}`)
    const ran = await next(e)
    const ms = (await $.clock.now()) - startedAt
    await update($, durations, map => {
      const kept = Object.entries(map).slice(-(KEPT_DURATIONS - 1))
      return { ...Object.fromEntries(kept), [e.tool_use_id]: ms }
    })
    const map = await read($, enabled)
    const hasFailed = ran.deny === undefined && ran.isError === true
    if (hasFailed && e.tool === 'Bash' && isOn(map, 'Toast')) {
      $.ui.toast(`${MARK} Toast · Bash failed: ${firstWord(e)}`)
    }
    if (isOn(map, 'Status')) {
      $.ui.status(`${MARK} Status · ${await read($, toolCalls)} tool calls`)
    }

    return ran
  }).catch(($, e, next) => next(e))

  on('ui.render', { component: 'Pane', requestId: PANE }, async ($, e) => {
    const { Box, Button, Text } = $.ui.resolve(e)
    const map = await read($, enabled)
    const count = SITES.filter(site => isOn(map, site.id)).length

    if (e.props.placement === 'widget') {
      const last = await read($, lastEvent)
      return (
        <Box flexDirection="column">
          <Text bold>
            {MARK} {count}/{SITES.length} sites on
          </Text>
          <Text>
            {MARK} {await read($, toolCalls)} tool calls
          </Text>
          <Text dimColor>
            {MARK} last: {last || '—'}
          </Text>
        </Box>
      )
    }

    const toggle = async (id: SiteId) => {
      const now = await read($, enabled)
      const isNowOn = !isOn(now, id)
      await update($, enabled, current => ({ ...current, [id]: isNowOn }))
      if (id === 'Backdrop') {
        const result = isNowOn
          ? await $.theme.set(LOOK)
          : await $.theme.clear()
        if (isNowOn && !result.isDrawn) $.ui.toast(`${MARK} Backdrop not drawn: ${result.reason}`)
      }
      if (id === 'Status' && !isNowOn) $.ui.status(undefined)
    }

    return (
      <Box flexDirection="column" width={Math.max(20, e.props.bodyColumns)}>
        <Text bold>
          {MARK} Pane · UI showcase ({count}/{SITES.length} on)
        </Text>
        <Text dimColor>Pane (dock) and Pane (widget) are always on.</Text>
        {SITES.map(site => (
          <Box flexDirection="row">
            <Button
              key={`toggle-${site.id}`}
              label={isOn(map, site.id) ? 'on ' : 'off'}
              onPress={() => toggle(site.id)}
            />
            <Text bold> {site.id} </Text>
            <Text dimColor wrap="truncate">
              {site.what}
            </Text>
          </Box>
        ))}
      </Box>
    )
  }).catch(($, e, next) => next(e))

  on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
    if (e.props.hasSurvey || !(await isSiteOn($, 'AbovePrompt'))) return next(e)
    const { Text } = $.ui.resolve(e)
    const name = await read($, branch)

    return (
      <Text dimColor wrap="truncate">
        {MARK} AbovePrompt · ⎇ {name || '—'} · {await read($, toolCalls)} tool calls
      </Text>
    )
  }).catch(($, e, next) => next(e))

  on('ui.render', { component: 'BesidePrompt' }, async ($, e, next) => {
    if (!(await isSiteOn($, 'BesidePrompt'))) return next(e)
    const { Text } = $.ui.resolve(e)
    const count = await read($, turnCalls)
    const full = `${MARK} ${gauge(count, 5)} ${count}`
    const short = `${MARK}${count}`
    const text = full.length <= e.props.maxColumns ? full : short.length <= e.props.maxColumns ? short : ''
    if (text === '') return next(e)

    return <Text dimColor>{text}</Text>
  }).catch(($, e, next) => next(e))

  on('ui.render', { component: 'ContextMenu' }, async ($, e, next) => {
    if (!(await isSiteOn($, 'ContextMenu'))) return next(e)
    const selected = e.props.selection?.text
    const code = e.props.code?.text
    if (selected === undefined && code === undefined) return next(e)
    const { Box, Button, Text } = $.ui.resolve(e)
    const quote = async (surface: typeof e.surface) => {
      const text = `${(selected ?? '').replace(/^/gm, '> ')}\n`
      const copied = await $.ui.copy({ text, surface })
      $.ui.toast(copied.isCopied ? `${MARK} ContextMenu · quote copied` : `${MARK} ContextMenu · copy failed`)
    }
    const explain = () => $.prompt.fill({ text: `Explain this code:\n\`\`\`\n${code ?? ''}\n\`\`\`\n` })

    return (
      <Box flexDirection="column">
        {selected !== undefined && (
          <Button key="quote" onPress={press => quote(press.surface)}>
            {MARK} Copy selection as quote <Text dimColor>ContextMenu</Text>
          </Button>
        )}
        {code !== undefined && (
          <Button key="explain" onPress={explain}>
            {MARK} Explain this code <Text dimColor>Fills the prompt</Text>
          </Button>
        )}
      </Box>
    )
  }).catch(($, e, next) => next(e))

  on('ui.render', { component: 'ToolUse', props: { tool: 'Bash' } }, async ($, e, next) => {
    if (!(await isSiteOn($, 'ToolUse'))) return next(e)
    const { Box, Text } = $.ui.resolve(e)
    const row = await next(e)
    const ms = (await read($, durations))[e.props.tool_use_id]
    const time = ms === undefined ? '…' : `${(ms / 1000).toFixed(1)}s`
    const state = e.props.isRunning ? 'running' : e.props.isErrored ? 'failed' : 'ok'

    return (
      <Box flexDirection="column">
        {row}
        <Box borderStyle="round" paddingX={1}>
          <Text dimColor>
            {MARK} ToolUse · {firstWord(e.props.input) || '?'} · {time} · {state}
          </Text>
        </Box>
      </Box>
    )
  }).catch(($, e, next) => next(e))

  on('ui.render', { component: 'ToolResult', props: { tool: 'Bash' } }, async ($, e, next) => {
    const lines = stdoutLines(e.props.output)
    if (e.props.isErrored || lines === undefined || !(await isSiteOn($, 'ToolResult'))) return next(e)
    const { Box, Text } = $.ui.resolve(e)

    return (
      <Box flexDirection="column">
        {await next(e)}
        <Text dimColor>
          {MARK} ToolResult · {lines} lines of output
        </Text>
      </Box>
    )
  }).catch(($, e, next) => next(e))

  on('ui.render', { component: 'ToolGroup' }, async ($, e, next) => {
    if (e.props.isExpanded || !(await isSiteOn($, 'ToolGroup'))) return next(e)
    const { Box, Text } = $.ui.resolve(e)

    return (
      <Box flexDirection="column">
        {await next(e)}
        <Text dimColor>
          {MARK} ToolGroup · {e.props.calls.length} calls
        </Text>
      </Box>
    )
  }).catch(($, e, next) => next(e))

  on('ui.render', { component: 'UserMessage' }, async ($, e, next) => {
    if (e.props.isExpanded || e.props.text.length <= LONG_MESSAGE) return next(e)
    if (!(await isSiteOn($, 'UserMessage'))) return next(e)
    const { Text } = $.ui.resolve(e)
    const lines = e.props.text.split('\n').length

    return (
      <Text dimColor>
        {MARK} UserMessage · long paste, {lines} lines, {e.props.text.length} chars
      </Text>
    )
  }).catch(($, e, next) => next(e))

  on('ui.render', { component: 'AssistantMessage' }, async ($, e, next) => {
    if (!e.props.isFirstOfReply || !(await isSiteOn($, 'AssistantMessage'))) return next(e)
    const { Box, Text } = $.ui.resolve(e)

    return (
      <Box flexDirection="column">
        <Text dimColor>{MARK} AssistantMessage</Text>
        {await next(e)}
      </Box>
    )
  }).catch(($, e, next) => next(e))

  on('ui.render', { component: 'CommandOutput', props: { command: 'showcase' } }, async ($, e, next) => {
    if (e.props.isErrored || !(await isSiteOn($, 'CommandOutput'))) return next(e)
    const { Box, Text } = $.ui.resolve(e)
    const map = await read($, enabled)
    const onIds = SITES.filter(site => isOn(map, site.id)).map(site => site.id)
    const offIds = SITES.filter(site => !isOn(map, site.id)).map(site => site.id)
    const branchLines = (ids: readonly string[], isLast: boolean) =>
      ids.map((id, i) => `${isLast ? '   ' : '│  '}${i === ids.length - 1 ? '└─' : '├─'} ${id}`)
    const lines = [
      `${MARK} CommandOutput · /showcase`,
      `├─ on (${onIds.length})`,
      ...branchLines(onIds, false),
      `└─ off (${offIds.length})`,
      ...branchLines(offIds, true),
    ]

    return (
      <Box flexDirection="column">
        {lines.map(line => (
          <Text>{line}</Text>
        ))}
      </Box>
    )
  }).catch(($, e, next) => next(e))

  on('ui.render', { component: 'AskUserQuestion' }, async ($, e, next) => {
    if (!(await isSiteOn($, 'AskUserQuestion'))) return next(e)
    const { Box, Text } = $.ui.resolve(e)
    const count = e.props.questions.length

    return (
      <Box flexDirection="column">
        <Text dimColor>
          {MARK} AskUserQuestion · {count} {count === 1 ? 'question' : 'questions'}
        </Text>
        {await next(e)}
      </Box>
    )
  }).catch(($, e, next) => next(e))

  on('ui.render', { component: 'AgentRow' }, async ($, e, next) => {
    if (!(await isSiteOn($, 'AgentRow'))) return next(e)
    const tokens = `${(e.props.tokenCount / 1000).toFixed(1)}k tok`
    const cost = e.props.cost === undefined ? '' : ` · $${e.props.cost.usd.toFixed(2)}`
    const label = `${e.props.label} ${MARK} ${tokens}${cost}`.trim()

    return next({ ...e, props: { ...e.props, label } })
  }).catch(($, e, next) => next(e))

  on('ui.render', { component: 'SessionMode' }, async ($, e, next) => {
    if (!(await isSiteOn($, 'SessionMode'))) return next(e)

    return next({ ...e, props: { ...e.props, modes: [...e.props.modes, `${MARK} SessionMode`] } })
  }).catch(($, e, next) => next(e))

  on('ui.render', { component: 'PromptHint' }, async ($, e, next) => {
    if (!(await isSiteOn($, 'PromptHint'))) return next(e)
    const hint = e.props.hint === '' ? `${MARK} PromptHint` : `${e.props.hint} · ${MARK} PromptHint`

    return next({ ...e, props: { ...e.props, hint } })
  }).catch(($, e, next) => next(e))

  on('ui.render', { component: 'Spinner' }, async ($, e, next) => {
    if (!(await isSiteOn($, 'Spinner'))) return next(e)

    return next({ ...e, props: { ...e.props, word: `${MARK} ${e.props.word}` } })
  }).catch(($, e, next) => next(e))

  on('ui.render', { component: 'Backdrop' }, async ($, e, next) => {
    if (e.surface !== 'desktop' && e.surface !== 'mobile') return next(e)
    if (e.props.plugin !== 'playground' || e.props.scene !== 'showcase') return next(e)
    if (!(await isSiteOn($, 'Backdrop'))) return next(e)
    const { Svg } = $.ui.resolve(e)

    return <Svg source={SCENE} alt="A slow turning star in the corner" />
  }).catch(($, e, next) => next(e))
}
