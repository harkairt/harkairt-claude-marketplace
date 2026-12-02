import { expect, test } from 'claude-code/testing'

const BAND = {
  plugin: 'playground',
  surface: 'desktop',
  component: 'AbovePrompt',
  props: {
    hasSurvey: false,
    isCollapsed: false,
    isWorking: false,
    maxRows: 10,
    bodyColumns: 100,
    scroll: { offset: 0, bodyRows: 10 },
    view: {},
  },
} as const

test('the band row picks a mood, runs the tests and keeps the showcase text', async ($, on) => {
  on('process.run', () => ({
    value: { exitCode: 0, stdout: 'ok\n', stderr: '', isStdoutTruncated: false, isStderrTruncated: false },
  }))

  const band = await $.ui.mount(BAND)
  expect(await band.find({ type: 'Text', text: /AbovePrompt/ })).toBeDefined()
  expect(await band.find({ type: 'Select', key: 'mood' })).toBeDefined()

  await band.select({ key: 'mood', value: 'party' })
  expect(await band.find({ type: 'Text', text: /✦ party/ })).toBeDefined()

  await band.press({ key: 'run-tests' })
  expect(await band.find({ type: 'Text', text: /✦ tests passed/ })).toBeDefined()
  await band.unmount()
})

test('the Controls pane fills the prompt from its Input, and the gauge draws beside the prompt', async ($, on) => {
  const filled: string[] = []
  on('prompt.fill', (_, e) => {
    filled.push(e.text)

    return { isFilled: true, text: e.text, cursor: e.text.length }
  })

  const pane = await $.ui.mount({
    plugin: 'playground',
    surface: 'desktop',
    component: 'Pane',
    requestId: 'controls',
    props: {
      title: 'Controls',
      isFocused: false,
      bodyColumns: 60,
      placement: 'dock',
      scroll: { offset: 0, bodyRows: 40 },
      view: {},
    },
  })
  expect(await pane.drawn()).toBeDefined()
  expect(await pane.find({ type: 'Text', text: /hover me/ })).toBeDefined()
  await pane.input({ key: 'draft', text: 'hello' })
  expect(filled).toEqual(['hello'])
  await pane.unmount()

  const beside = await $.ui.mount({
    plugin: 'playground',
    surface: 'desktop',
    component: 'BesidePrompt',
    props: { maxColumns: 40, floatRows: 10, floatColumns: 80, isWorking: false, view: {} },
  })
  expect(await beside.find({ type: 'Text', text: /▯/, in: 'gauge' })).toBeDefined()
  await beside.unmount()
})

test('a failed Bash row offers Fix it, which submits the command and the error', async ($, on) => {
  const submitted: string[] = []
  on('prompt.submit', (_, e) => {
    submitted.push(e.text)

    return { text: e.text }
  })

  const row = await $.ui.mount({
    plugin: 'playground',
    surface: 'desktop',
    component: 'ToolUse',
    requestId: 'tu-9',
    props: {
      tool_use_id: 'tu-9',
      tool: 'Bash',
      input: { command: 'npm test' },
      isRunning: false,
      isErrored: true,
      isInterrupted: false,
      output: 'Exit code 1: 3 tests failed',
    },
  })
  await row.press({ key: 'fix-tu-9' })
  expect(submitted).toHaveLength(1)
  expect(submitted[0]).toContain('npm test')
  expect(submitted[0]).toContain('3 tests failed')
  await row.unmount()
})
