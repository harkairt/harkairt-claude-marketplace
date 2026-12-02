import { expect, test } from 'claude-code/testing'

const PANE = {
  plugin: 'playground',
  component: 'Pane',
  requestId: 'showcase',
  props: {
    title: 'Showcase',
    isFocused: false,
    bodyColumns: 60,
    placement: 'dock',
    scroll: { offset: 0, bodyRows: 40 },
    view: {},
  },
} as const

const BASH_ROW = {
  plugin: 'playground',
  surface: 'desktop',
  component: 'ToolUse',
  requestId: 'tu-1',
  props: {
    tool_use_id: 'tu-1',
    tool: 'Bash',
    input: { command: 'git status --short' },
    isRunning: false,
    isErrored: false,
    isInterrupted: false,
  },
} as const

test('the control pane switches a site off, and the widget counts tool calls', async ($, on) => {
  on('command.register', () => ({ value: { command: 'showcase' } }))
  on('ui.open', () => ({ value: { isPlaced: true } }))
  on('process.run', () => ({
    value: {
      exitCode: 0,
      stdout: 'feat/demo\n',
      stderr: '',
      isStdoutTruncated: false,
      isStderrTruncated: false,
    },
  }))
  on('clock.now', () => ({ value: 1000 }))
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('tool.call', () => ({ result: {} }))

  await $.session.start({ cwd: '/', surface: 'desktop', isInteractive: true })
  const callTool: (e: { tool: 'Bash'; command: string }) => Promise<unknown> = $.tool.call as never
  await callTool({ tool: 'Bash', command: 'ls' })

  const widget = await $.ui.mount({
    ...PANE,
    surface: 'desktop',
    props: { ...PANE.props, placement: 'widget', anchoredEdges: [] },
  })
  expect((await widget.find({ type: 'Text', text: /tool calls/ }))?.text).toBe('✦ 1 tool calls')
  await widget.unmount()

  const card = await $.ui.mount(BASH_ROW)
  expect(await card.find({ type: 'Text', text: /✦ ToolUse/ })).toBeDefined()
  await card.unmount()

  const dock = await $.ui.mount({ ...PANE, surface: 'desktop' })
  expect(await dock.find({ type: 'Text', text: /AbovePrompt/ })).toBeDefined()
  await dock.press({ key: 'toggle-ToolUse' })
  await dock.unmount()

  const plain = await $.ui.mount(BASH_ROW)
  expect(await plain.find({ type: 'Text', text: /✦ ToolUse/ })).toBeUndefined()
  await plain.unmount()
})

test('a context menu on code offers both rows, and nothing without a selection', async ($, on) => {
  const filled: string[] = []
  on('prompt.fill', (_, e) => {
    filled.push(e.text)

    return { isFilled: true, text: e.text, cursor: e.text.length }
  })

  const menu = await $.ui.mount({
    plugin: 'playground',
    surface: 'desktop',
    component: 'ContextMenu',
    props: { selection: { text: 'a\nb' }, code: { text: 'x = 1', isBlock: false } },
  })
  await menu.press({ key: 'explain' })
  expect(filled).toEqual(['Explain this code:\n```\nx = 1\n```\n'])
  await menu.unmount()

  const empty = await $.ui.mount({
    plugin: 'playground',
    surface: 'desktop',
    component: 'ContextMenu',
    props: {},
  })
  expect(await empty.find({ type: 'Button' })).toBeUndefined()
  await empty.unmount()
})
