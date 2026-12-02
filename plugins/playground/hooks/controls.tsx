import { atom, read, update } from 'claude-code'
import type { Register, StateDollar } from 'claude-code'

import { isOn, MARK } from './sites'
import type { Dollar, SiteId } from './sites'

const PANE = 'controls'
const TITLE = 'Controls'
const GAUGE_COLUMNS = 8
const MAX_ERROR = 2000
const TEST_COMMAND = ['sh', '-c', 'sleep 2; echo ok']
const ASK_TEXT = 'Say hello from the playground Controls pane, in one sentence.'

const MOODS = ['calm', 'focus', 'party'] as const
type Mood = (typeof MOODS)[number]
const MOOD_COLOR: Record<Mood, string> = { calm: 'cyan', focus: 'yellow', party: 'magenta' }

const enabled = atom({ plugin: 'playground', key: 'enabled' } as const, {})
const mood = atom({ plugin: 'playground', key: 'mood' } as const, 'calm')
const run = atom({ plugin: 'playground', key: 'run' } as const, { state: 'idle', detail: '' })

function isMood(value: string): value is Mood {
  return (MOODS as readonly string[]).includes(value)
}

function isEngineNode(node: unknown): boolean {
  return typeof node === 'object' && node !== null && (node as { type?: unknown }).type === 'engine'
}

function commandOf(input: unknown): string {
  const command =
    typeof input === 'object' && input !== null && 'command' in input
      ? (input as { command: unknown }).command
      : undefined
  return typeof command === 'string' ? command : ''
}

function errorOf(output: unknown): string {
  const text = typeof output === 'string' ? output : JSON.stringify(output ?? '')
  return text.slice(0, MAX_ERROR)
}

async function isSiteOn($: StateDollar, id: SiteId): Promise<boolean> {
  return isOn(await read($, enabled), id)
}

async function pickMood($: Dollar, value: string): Promise<void> {
  if (!isMood(value)) return
  await update($, mood, () => value)
  $.ui.toast(`${MARK} Mood: ${value}`)
}

async function runTests($: Dollar): Promise<void> {
  await update($, run, () => ({ state: 'running', detail: '' }))
  try {
    const result = await $.process.run(TEST_COMMAND)
    const isPassed = result.exitCode === 0
    const detail = (isPassed ? result.stdout : result.stderr).trim().slice(0, 80)
    await update($, run, () => ({ state: isPassed ? 'ok' : 'failed', detail }))
  } catch (error) {
    await update($, run, () => ({ state: 'failed', detail: String(error).slice(0, 80) }))
  }
}

export async function startControls($: Dollar): Promise<void> {
  await $.command.register({
    name: 'controls',
    description: 'Open the playground Controls pane: Input, buttons, ask, hover card',
  })
}

export const registerControls: Register = on => {
  on('command.run', { command: 'controls' }, async $ => {
    await $.ui.open({ id: PANE, title: TITLE })

    return { text: `${MARK} Controls pane opened` }
  })

  on('ui.render', { component: 'Pane', requestId: PANE }, async ($, e) => {
    const { Box, Button, Input, Link, Text } = $.ui.resolve(e)
    const askMood = async () => {
      try {
        const answer = await $.ui.ask('Which mood should the band take?', [...MOODS])
        await pickMood($, answer)
      } catch {
        $.ui.toast(`${MARK} No mood picked`)
      }
    }

    return (
      <Box flexDirection="column" width={Math.max(20, e.props.bodyColumns)}>
        <Text bold>{MARK} Pane · Controls</Text>
        <Input
          key="draft"
          label={`${MARK} Draft `}
          placeholder="Type, then Enter puts it in the prompt box"
          submitLabel="fill"
          onSubmit={text => void $.prompt.fill({ text })}
        />
        <Box flexDirection="row">
          <Button
            key="ask-claude"
            variant="primary"
            onPress={() =>
              $.prompt.submit({ text: ASK_TEXT, consent: `Pressed ${MARK} Ask Claude in the playground Controls pane` })
            }
          >
            {MARK} Ask Claude
          </Button>
          <Button key="ask-me" onPress={askMood}>
            {MARK} Ask me (ui.ask)
          </Button>
        </Box>
        <Text>
          <Link href="https://code.claude.com/docs/en/plugins">{MARK} Plugin docs (Link)</Link>
        </Text>
        <Box key="hover-me">
          <Text>{MARK} hover me</Text>
          <Box
            position="absolute"
            top={0}
            left={12}
            display="none"
            hover={{ display: 'flex' }}
            borderStyle="round"
            paddingX={1}
          >
            <Text>{MARK} Hover card: drawn by the surface, no hook ran</Text>
          </Box>
        </Box>
      </Box>
    )
  }).catch(($, e, next) => next(e))

  on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
    if (e.props.hasSurvey || !(await isSiteOn($, 'ControlsBand'))) return next(e)
    const { Box, Button, Progress, Select, Text } = $.ui.resolve(e)
    const inner = await next(e)
    const current = await read($, mood)
    const tests = await read($, run)

    return (
      <Box flexDirection="row">
        <Text color={MOOD_COLOR[isMood(current) ? current : 'calm']}>
          {MARK} {current}{' '}
        </Text>
        <Select
          key="mood"
          options={MOODS.map(value => ({ value }))}
          value={current}
          onSelect={value => pickMood($, value)}
        />
        <Text> </Text>
        {tests.state === 'running' ? (
          <Progress label={`${MARK} Running tests`} />
        ) : (
          <Button key="run-tests" hotkey="t" onPress={() => runTests($)}>
            {MARK} Run tests
          </Button>
        )}
        {tests.state === 'ok' && <Text color="green"> {MARK} tests passed {tests.detail}</Text>}
        {tests.state === 'failed' && <Text color="red"> {MARK} tests failed {tests.detail}</Text>}
        {!isEngineNode(inner) && <Text> </Text>}
        {!isEngineNode(inner) && inner}
      </Box>
    )
  }).catch(($, e, next) => next(e))

  on('ui.render', { component: 'BesidePrompt' }, async ($, e, next) => {
    if (e.surface !== 'terminal' && e.surface !== 'desktop') return next(e)
    if (e.props.maxColumns < GAUGE_COLUMNS || !(await isSiteOn($, 'ControlsGauge'))) return next(e)
    const { Box, Client, Text } = $.ui.resolve(e)
    const inner = await next(e)

    return (
      <Box flexDirection="row">
        {!isEngineNode(inner) && inner}
        {!isEngineNode(inner) && <Text> </Text>}
        <Client key="gauge" module="./gauge.tsx" props={{ mark: MARK }} width={GAUGE_COLUMNS} height={1} />
      </Box>
    )
  }).catch(($, e, next) => next(e))

  on('ui.render', { component: 'ToolUse', props: { tool: 'Bash' } }, async ($, e, next) => {
    const isFailed = e.props.isErrored && !e.props.isRunning && !e.props.isInterrupted
    if (!isFailed || !(await isSiteOn($, 'ControlsFixIt'))) return next(e)
    const { Box, Button } = $.ui.resolve(e)
    const row = await next(e)
    const text = [
      'This Bash command failed. Find the cause and fix it.',
      '```sh',
      commandOf(e.props.input),
      '```',
      'Error:',
      '```',
      errorOf(e.props.output),
      '```',
    ].join('\n')

    return (
      <Box flexDirection="column">
        {row}
        <Button
          key={`fix-${e.props.tool_use_id}`}
          onPress={() => $.prompt.submit({ text, consent: `Pressed ${MARK} Fix it on a failed Bash row` })}
        >
          {MARK} Fix it
        </Button>
      </Box>
    )
  }).catch(($, e, next) => next(e))
}
