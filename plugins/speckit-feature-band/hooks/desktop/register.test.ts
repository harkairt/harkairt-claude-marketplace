import { expect, mock, test } from 'claude-code/testing'
import type { Engine } from 'claude-code/testing'
import type { On, RenderElement } from 'claude-code'

declare module 'claude-code' {
  interface PluginState {
    'prepend-bypass': { skipped: string[] }
  }
}

const PLUGIN = 'speckit-feature-band'
const ROOT = '/repo'
const FEATURE_JSON = `${ROOT}/.specify/feature.json`
const FEATURE_DIR = `${ROOT}/specs/010-collapsible-sidebar`
const FEATURE = '{"feature_directory":"specs/010-collapsible-sidebar"}'
const SPEC = '# Feature Specification: Sidebar\n\n## User Scenarios\n'
const PLAN = '# Implementation Plan: Sidebar\n\n## Summary\n'
const TASKS = '- [x] T001 Set up\n- [X] T002 Add model\n- [ ] T003 Wire the view\n'
const NBSP = String.fromCharCode(0xa0)
const BETWEEN_STAGES = `•${NBSP}${NBSP}${NBSP}`
const OF = `of${NBSP}`
const DONE_SPANS = ['specified', 'planned', 'of', '010-']
const ONLY_FEATURE_DIM = ['of', '010-']
const IMPLEMENTING_DIM = [' out of 3', 'of', '010-']
const MARKDOWN_LINK = /\[([^\]]*)\]\(([^)]*)\)/g
const ENGINE_BAND = { type: 'engine' as const, ref: 0 }
const ENGINE_DRAWN = { type: 'engine', ref: expect.any(Number) }
const BAND_PROPS = {
  hasSurvey: false,
  isCollapsed: false,
  isWorking: false,
  maxRows: 10,
  bodyColumns: 80,
  scroll: { offset: 0, bodyRows: 10 },
  view: {},
}
const WRITE_RESULT = {
  result: { type: 'update' as const, filePath: `${FEATURE_DIR}/tasks.md`, content: '', structuredPatch: [] },
}
const SKILL_RESULT = { result: { success: true, commandName: 'skill' } }

function project(on: On, files: Record<string, string>, root = () => ROOT) {
  on('session.root', () => ({ value: root() }))
  on('fs.read', ($, e) => {
    const text = files[e.path]

    return text === undefined
      ? { deny: `ENOENT: no such file, ${e.path}` }
      : { value: text }
  })
  on('session.start', ($, e) => ({ cwd: e.cwd }))
  on('ui.render', { component: 'AbovePrompt' }, () => ENGINE_BAND)
  on('tool.call', { tool: 'Write' }, () => WRITE_RESULT)
  on('tool.call', { tool: 'Skill' }, () => SKILL_RESULT)
  on('skill.prompt', ($, e) => ({ text: e.text }))
  on('prompt.submit', ($, e) => ({ text: e.text }))

  return mock.clock(on)
}

function inProgress(): Record<string, string> {
  return {
    [FEATURE_JSON]: FEATURE,
    [`${FEATURE_DIR}/spec.md`]: SPEC,
    [`${FEATURE_DIR}/plan.md`]: PLAN,
    [`${FEATURE_DIR}/tasks.md`]: TASKS,
  }
}

const OTHER_BAND = { type: 'Text', props: {}, children: ['other band'] }
const WITH_OTHER_BAND = {
  plugins: [
    {
      name: 'other-band',
      tier: 'append' as const,
      register(on: On) {
        on('ui.render', { component: 'AbovePrompt' }, () => ({ type: 'Text', props: {}, children: ['other band'] }))
      },
    },
  ],
}

async function rowCount(ui: { drawn: () => Promise<RenderElement> }): Promise<number> {
  const drawn = await ui.drawn()

  return 'children' in drawn ? (drawn.children?.length ?? 0) : 0
}

type Texts = { findAll: (query: { type: string }) => Promise<{ text: string; props: Record<string, unknown> }[]> }

async function dimSpans(ui: Texts) {
  const texts = await ui.findAll({ type: 'Text' })

  return texts.filter(text => text.props.dimColor === true).map(text => text.text)
}

async function doneSpans(ui: Texts) {
  const texts = await ui.findAll({ type: 'Text' })

  return texts.filter(text => text.props.dimColor === true).map(text => text.text)
}

type Band = Awaited<ReturnType<typeof mountBand>>

async function markdownText(ui: Band) {
  const markdown = await ui.find({ type: 'Markdown' })

  return typeof markdown?.props.text === 'string' ? markdown.props.text : ''
}

async function shows(ui: Band, text: string) {
  return (await ui.find({ text })) !== undefined
}

async function fileLinks(ui: Band) {
  return [...(await markdownText(ui)).matchAll(MARKDOWN_LINK)].map(([, label, href]) => ({ href, label }))
}

async function fileButtons(ui: Texts) {
  const buttons = await ui.findAll({ type: 'Button' })

  return buttons.map(button => button.props)
}

async function mountBand($: Engine) {
  return $.ui.mount({ plugin: PLUGIN, surface: 'desktop', component: 'AbovePrompt', props: BAND_PROPS })
}

async function write($: Engine, path: string) {
  await $.tool.call({ tool: 'Write', file_path: path, content: '' })
}

async function runSkill($: Engine, skill: string) {
  await $.tool.call({ tool: 'Skill', skill })
}

async function typeCommand($: Engine, name: string) {
  await $.prompt.submit({ text: `/${name}`, command: { name, args: '' }, wait: false, origin: { kind: 'composer' } })
}

test('shows only implemented with the ticked count bright, the total in the inactive gray, with the feature', async ($, on) => {
  project(on, inProgress())
  await $.session.start({ cwd: ROOT, surface: 'terminal', isInteractive: true })
  const ui = await mountBand($)

  expect(await shows(ui, `implemented 2  out of 3 tasks.md${OF}010-collapsible-sidebar`)).toBe(true)
  expect(await dimSpans(ui)).toEqual(IMPLEMENTING_DIM)
  expect((await ui.findAll({ type: 'Text' })).find(span => span.text === ' out of 3')?.props).toEqual({
    dimColor: true,
    color: 'inactive',
  })
  expect(await rowCount(ui)).toBe(1)
  await ui.unmount()
})

test('lists the done phases dim, the feature bright, while nothing runs', async ($, on) => {
  project(on, { [FEATURE_JSON]: FEATURE, [`${FEATURE_DIR}/spec.md`]: SPEC, [`${FEATURE_DIR}/plan.md`]: PLAN })
  await $.session.start({ cwd: ROOT, surface: 'terminal', isInteractive: true })
  const ui = await mountBand($)

  expect(await shows(ui, `specified spec.md${BETWEEN_STAGES}planned plan.md${OF}010-collapsible-sidebar`)).toBe(true)
  expect(await doneSpans(ui)).toEqual(DONE_SPANS)
  expect(await dimSpans(ui)).toEqual(DONE_SPANS)
  await ui.unmount()
})

test('shows the feature alone, bright, while no phase has started', async ($, on) => {
  project(on, { [FEATURE_JSON]: FEATURE })
  await $.session.start({ cwd: ROOT, surface: 'terminal', isInteractive: true })
  const ui = await mountBand($)

  expect(await shows(ui, '010-collapsible-sidebar')).toBe(true)
  expect(await dimSpans(ui)).toEqual(['010-'])
  expect((await ui.findAll({ type: 'Text' })).find(span => span.text === '010-')?.props).toEqual({
    dimColor: true,
    color: 'inactive',
  })
  expect(await ui.find({ type: 'Text', text: /specif|plann|task|implement/ })).toBeUndefined()
  expect(await rowCount(ui)).toBe(1)
  await ui.unmount()
})

test('shows implemented alone, bright, once every task is ticked', async ($, on) => {
  project(on, { ...inProgress(), [`${FEATURE_DIR}/tasks.md`]: '- [x] T001 Set up\n' })
  await $.session.start({ cwd: ROOT, surface: 'terminal', isInteractive: true })
  const ui = await mountBand($)

  expect(await shows(ui, `implemented tasks.md${OF}010-collapsible-sidebar`)).toBe(true)
  expect(await dimSpans(ui)).toEqual(ONLY_FEATURE_DIM)
  await ui.unmount()
})

test('names the file of each done stage after its text with a dim button', async ($, on) => {
  project(on, { [FEATURE_JSON]: FEATURE, [`${FEATURE_DIR}/spec.md`]: SPEC, [`${FEATURE_DIR}/plan.md`]: PLAN })
  await $.session.start({ cwd: ROOT, surface: 'terminal', isInteractive: true })
  const ui = await mountBand($)

  expect(await shows(ui, `specified spec.md${BETWEEN_STAGES}planned plan.md${OF}010-collapsible-sidebar`)).toBe(true)
  expect(await dimSpans(ui)).toEqual(DONE_SPANS)
  expect(await fileLinks(ui)).toEqual([])
  expect(await fileButtons(ui)).toEqual([
    { key: 'open:spec.md', label: 'spec.md', plain: true, dimColor: true },
    { key: 'open:plan.md', label: 'plan.md', plain: true, dimColor: true },
  ])
  await ui.unmount()
})

test('names tasks.md after the running implement stage with a bright button', async ($, on) => {
  project(on, inProgress())
  await $.session.start({ cwd: ROOT, surface: 'terminal', isInteractive: true })
  const ui = await mountBand($)

  expect(await shows(ui, `implemented 2  out of 3 tasks.md${OF}010-collapsible-sidebar`)).toBe(true)
  expect(await dimSpans(ui)).toEqual(IMPLEMENTING_DIM)
  expect(await fileLinks(ui)).toEqual([])
  expect(await fileButtons(ui)).toEqual([{ key: 'open:tasks.md', label: 'tasks.md', plain: true, dimColor: false }])
  await ui.unmount()
})

test('shows a live stage without a file button until its file exists, then adds it', async ($, on) => {
  const files: Record<string, string> = { [FEATURE_JSON]: FEATURE }
  const clock = project(on, files)
  await $.session.start({ cwd: ROOT, surface: 'terminal', isInteractive: true })
  const ui = await mountBand($)

  await runSkill($, 'speckit-specify')
  await clock.settle()
  expect(await shows(ui, `specifying${OF}010-collapsible-sidebar`)).toBe(true)
  expect(await fileButtons(ui)).toEqual([])

  files[`${FEATURE_DIR}/spec.md`] = '# Feature Specification: [FEATURE NAME]'
  await write($, `${FEATURE_DIR}/spec.md`)
  await clock.settle()
  expect(await shows(ui, `specifying spec.md${OF}010-collapsible-sidebar`)).toBe(true)
  expect(await fileButtons(ui)).toEqual([{ key: 'open:spec.md', label: 'spec.md', plain: true, dimColor: false }])
  await ui.unmount()
})

type Host = { os?: string; uname?: string; exitCode?: number; deny?: string }

function host(on: On, { os, uname = 'Darwin\n', exitCode = 0, deny }: Host = {}) {
  const runs: string[][] = []
  const toasts: string[] = []
  mock.env(on, os === undefined ? {} : { OS: os })
  on('process.run', ($, e) => {
    runs.push([...e.argv])
    if (deny !== undefined) {
      return { deny }
    }
    const isUname = e.argv[0] === 'uname'

    return {
      value: {
        exitCode: isUname ? 0 : exitCode,
        stdout: isUname ? uname : '',
        stderr: '',
        isStdoutTruncated: false,
        isStderrTruncated: false,
      },
    }
  })
  on('ui.toast', ($, e) => {
    toasts.push(e.text)

    return { value: undefined }
  })

  return { runs, toasts }
}

async function pressSpec($: Engine) {
  const ui = await mountBand($)
  await ui.press({ key: 'open:spec.md' })
  await ui.unmount()
}

for (const [name, setup, opener] of [
  ['open on macOS', { uname: 'Darwin\n' }, ['open']],
  ['xdg-open on Linux', { uname: 'Linux\n' }, ['xdg-open']],
] as const) {
  test(`opens the file a desktop button names with ${name}, its absolute path one argument`, async ($, on) => {
    project(on, { [FEATURE_JSON]: FEATURE, [`${FEATURE_DIR}/spec.md`]: SPEC })
    const { runs, toasts } = host(on, setup)
    await $.session.start({ cwd: ROOT, surface: 'desktop', isInteractive: true })

    await pressSpec($)

    expect(runs).toEqual([['uname', '-s'], [...opener, `${FEATURE_DIR}/spec.md`]])
    expect(toasts).toEqual([])
  })
}

test('opens the file with start through cmd on Windows, asking no uname', async ($, on) => {
  project(on, { [FEATURE_JSON]: FEATURE, [`${FEATURE_DIR}/spec.md`]: SPEC })
  const { runs, toasts } = host(on, { os: 'Windows_NT' })
  await $.session.start({ cwd: ROOT, surface: 'desktop', isInteractive: true })

  await pressSpec($)

  expect(runs).toEqual([['cmd', '/c', 'start', '', `${FEATURE_DIR}/spec.md`]])
  expect(toasts).toEqual([])
})

for (const [name, setup] of [
  ['the opener exits non-zero', { exitCode: 1 }],
  ['the host runs no process', { deny: 'no process on this host' }],
] as const) {
  test(`raises a toast naming the file when ${name}`, async ($, on) => {
    project(on, { [FEATURE_JSON]: FEATURE, [`${FEATURE_DIR}/spec.md`]: SPEC })
    const { toasts } = host(on, setup)
    await $.session.start({ cwd: ROOT, surface: 'desktop', isInteractive: true })

    await pressSpec($)

    expect(toasts).toEqual(['Could not open spec.md'])
  })
}

test('leaves the band to the survey while one holds it', async ($, on) => {
  project(on, inProgress())
  await $.session.start({ cwd: ROOT, surface: 'terminal', isInteractive: true })
  const ui = await $.ui.mount({
    plugin: PLUGIN,
    surface: 'desktop',
    component: 'AbovePrompt',
    props: { ...BAND_PROPS, hasSurvey: true },
  })

  expect(await ui.drawn()).toEqual(ENGINE_DRAWN)
  expect(await ui.keepsBeneath()).toBe(true)
  expect(await ui.find({ text: /010-collapsible-sidebar/ })).toBeUndefined()
  await ui.unmount()
})

test('follows the feature files once a Write tool call returns', async ($, on) => {
  const files: Record<string, string> = { [FEATURE_JSON]: FEATURE, [`${FEATURE_DIR}/spec.md`]: SPEC }
  const clock = project(on, files)
  await $.session.start({ cwd: ROOT, surface: 'terminal', isInteractive: true })
  const ui = await mountBand($)
  expect(await shows(ui, `specified spec.md${OF}010-collapsible-sidebar`)).toBe(true)
  files[`${FEATURE_DIR}/plan.md`] = PLAN

  await write($, `${FEATURE_DIR}/plan.md`)
  await clock.settle()

  expect(await shows(ui, `specified spec.md${BETWEEN_STAGES}planned plan.md${OF}010-collapsible-sidebar`)).toBe(true)
  await ui.unmount()
})

test('follows files changed outside the session within a minute', async ($, on) => {
  const files: Record<string, string> = { [FEATURE_JSON]: FEATURE, [`${FEATURE_DIR}/spec.md`]: SPEC }
  const clock = project(on, files)
  await $.session.start({ cwd: ROOT, surface: 'terminal', isInteractive: true })
  const ui = await mountBand($)
  files[`${FEATURE_DIR}/plan.md`] = PLAN

  await clock.advance(59_000)
  expect(await shows(ui, `specified spec.md${OF}010-collapsible-sidebar`)).toBe(true)

  await clock.advance(1000)
  expect(await shows(ui, `specified spec.md${BETWEEN_STAGES}planned plan.md${OF}010-collapsible-sidebar`)).toBe(true)
  await ui.unmount()
})

test('follows the feature files once a prompt is submitted', async ($, on) => {
  const files: Record<string, string> = { [FEATURE_JSON]: FEATURE }
  const clock = project(on, files)
  await $.session.start({ cwd: ROOT, surface: 'terminal', isInteractive: true })
  const ui = await mountBand($)
  files[`${FEATURE_DIR}/spec.md`] = SPEC

  await $.prompt.submit({ text: 'go on', wait: false, origin: { kind: 'composer' } })
  await clock.settle()

  expect(await shows(ui, `specified spec.md${OF}010-collapsible-sidebar`)).toBe(true)
  await ui.unmount()
})

test('shows the phase a speckit skill runs as running until its done marker appears', async ($, on) => {
  const files: Record<string, string> = { [FEATURE_JSON]: FEATURE, [`${FEATURE_DIR}/spec.md`]: SPEC }
  const clock = project(on, files)
  await $.session.start({ cwd: ROOT, surface: 'terminal', isInteractive: true })
  const ui = await mountBand($)

  await runSkill($, 'foo:speckit-plan')
  await clock.settle()
  expect(await shows(ui, `specified spec.md${BETWEEN_STAGES}planning${OF}010-collapsible-sidebar`)).toBe(true)
  expect(await doneSpans(ui)).toEqual(['specified', 'of', '010-'])
  expect(await dimSpans(ui)).toEqual(['specified', 'of', '010-'])

  files[`${FEATURE_DIR}/plan.md`] = PLAN
  await write($, `${FEATURE_DIR}/plan.md`)
  await clock.settle()
  expect(await shows(ui, `specified spec.md${BETWEEN_STAGES}planned plan.md${OF}010-collapsible-sidebar`)).toBe(true)
  await ui.unmount()
})

test('moves the live phase to the speckit skill that fires last', async ($, on) => {
  const clock = project(on, { [FEATURE_JSON]: FEATURE })
  await $.session.start({ cwd: ROOT, surface: 'terminal', isInteractive: true })
  const ui = await mountBand($)

  await runSkill($, 'speckit-specify')
  await typeCommand($, 'speckit-tasks')
  await clock.settle()

  expect(await shows(ui, `tasking${OF}010-collapsible-sidebar`)).toBe(true)
  await ui.unmount()
})

test('reads the phase of a speckit skill a plugin prefixes, run as a tool or typed', async ($, on) => {
  const clock = project(on, { [FEATURE_JSON]: FEATURE })
  await $.session.start({ cwd: ROOT, surface: 'terminal', isInteractive: true })
  const ui = await mountBand($)

  await runSkill($, 'foo:speckit-plan')
  await clock.settle()
  expect(await shows(ui, `planning${OF}010-collapsible-sidebar`)).toBe(true)

  await typeCommand($, 'foo:speckit-tasks')
  await clock.settle()
  expect(await shows(ui, `tasking${OF}010-collapsible-sidebar`)).toBe(true)
  await ui.unmount()
})

test('starts no phase for a skill that is not speckit, run as a tool or typed', async ($, on) => {
  const clock = project(on, { [FEATURE_JSON]: FEATURE })
  await $.session.start({ cwd: ROOT, surface: 'terminal', isInteractive: true })
  const ui = await mountBand($)

  await runSkill($, 'commit')
  await typeCommand($, 'speckit-clarify')
  await clock.settle()

  expect(await shows(ui, '010-collapsible-sidebar')).toBe(true)
  expect(await ui.find({ type: 'Text', text: /specif|plann|task|implement/ })).toBeUndefined()
  await ui.unmount()
})

for (const [name, answer] of [
  ['is denied', { deny: 'Skill speckit-plan is not allowed' }],
  ['fails', { result: 'Unknown skill: speckit-plan', text: 'Unknown skill: speckit-plan', isError: true as const }],
] as const) {
  test(`starts no phase when a speckit Skill tool call ${name}`, async ($, on) => {
    on('tool.call', { tool: 'Skill' }, () => answer)
    const clock = project(on, { [FEATURE_JSON]: FEATURE })
    await $.session.start({ cwd: ROOT, surface: 'terminal', isInteractive: true })
    const ui = await mountBand($)

    expect(await $.tool.call({ tool: 'Skill', skill: 'speckit-plan' })).toEqual(answer)
    await clock.settle()

    expect(await shows(ui, '010-collapsible-sidebar')).toBe(true)
    expect(await ui.find({ type: 'Text', text: /specif|plann|task|implement/ })).toBeUndefined()
    await ui.unmount()
  })
}

test('passes every Skill tool call and typed command through unchanged', async ($, on) => {
  project(on, { [FEATURE_JSON]: FEATURE })
  await $.session.start({ cwd: ROOT, surface: 'terminal', isInteractive: true })
  const typed = (name: string) => ({ text: `/${name}`, command: { name, args: '' }, wait: false, origin: { kind: 'composer' as const } })

  expect(await $.tool.call({ tool: 'Skill', skill: 'speckit-plan' })).toEqual(SKILL_RESULT)
  expect(await $.tool.call({ tool: 'Skill', skill: 'commit' })).toEqual(SKILL_RESULT)
  expect(await $.prompt.submit(typed('speckit-plan'))).toEqual({ text: '/speckit-plan' })
  expect(await $.prompt.submit(typed('commit'))).toEqual({ text: '/commit' })
})

const BYPASS_PLUGIN = 'prepend-bypass'
const WITH_BYPASS_ABOVE = {
  plugins: [
    {
      name: BYPASS_PLUGIN,
      tier: 'prepend' as const,
      register(on: On) {
        // The kit runs this in an environment of its own: it reads no constant of this file.
        on('skill.prompt', async ($, e, next) => {
          const result = await next.to(e, 'append')
          const skipped = next.trace.filter(entry => entry.outcome === 'skipped').map(entry => entry.plugin)
          await $.state.set({ plugin: 'prepend-bypass', key: 'skipped' }, skipped)

          return result
        })
      },
    },
  ],
}

function skippedByBypass(on: On): () => unknown {
  let skipped: unknown
  on('state.set', { plugin: BYPASS_PLUGIN }, ($, e, next) => {
    skipped = e.value

    return next(e)
  })

  return () => skipped
}

test('is no link a skill prompt bypass can skip, for a speckit skill or another', WITH_BYPASS_ABOVE, async ($, on) => {
  const skipped = skippedByBypass(on)
  project(on, { [FEATURE_JSON]: FEATURE })
  await $.session.start({ cwd: ROOT, surface: 'desktop', isInteractive: true })

  await $.skill.prompt({ skill: 'plugin-authoring', text: 'make a mod' })
  expect(skipped()).toEqual([])

  await $.skill.prompt({ skill: 'speckit-plan', text: 'plan it' })
  expect(skipped()).toEqual([])
})

test('keeps the band as drawn while the feature files stay the same', async ($, on) => {
  let writes = 0
  on('state.set', ($, e, next) => {
    if (e.key === 'desktopPhase' || e.key === 'desktopLive') {
      writes += 1
    }

    return next(e)
  })
  const clock = project(on, inProgress())
  await $.session.start({ cwd: ROOT, surface: 'terminal', isInteractive: true })
  const writesAtStart = writes

  await write($, `${FEATURE_DIR}/tasks.md`)
  await clock.advance(10_000)

  expect(writesAtStart).toBeGreaterThan(0)
  expect(writes).toBe(writesAtStart)
})

test('gives the band back to the engine once feature.json is removed', async ($, on) => {
  const files = inProgress()
  const clock = project(on, files)
  await $.session.start({ cwd: ROOT, surface: 'terminal', isInteractive: true })
  delete files[FEATURE_JSON]

  await write($, FEATURE_JSON)
  await clock.settle()
  const ui = await mountBand($)

  expect(await ui.drawn()).toEqual(ENGINE_DRAWN)
  expect(await ui.keepsBeneath()).toBe(true)
  await ui.unmount()
})

test('follows the project root when it moves', async ($, on) => {
  let root = ROOT
  const other = '/other'
  const files = {
    ...inProgress(),
    [`${other}/.specify/feature.json`]: '{"feature_directory":"specs/020-other"}',
    [`${other}/specs/020-other/spec.md`]: SPEC,
  }
  const clock = project(on, files, () => root)
  await $.session.start({ cwd: ROOT, surface: 'terminal', isInteractive: true })

  root = other
  await write($, `${other}/specs/020-other/spec.md`)
  await clock.settle()
  const ui = await mountBand($)

  expect(await shows(ui, `specified spec.md${OF}020-other`)).toBe(true)
  await ui.unmount()
})

for (const [name, text] of [
  ['missing', undefined],
  ['blank', ' \n\t \n'],
  ['not JSON', 'specs/010-x, not json'],
  ['without a feature_directory string', '{"feature_directory":10}'],
] as const) {
  test(`leaves the band to the engine when feature.json is ${name}`, async ($, on) => {
    project(on, text === undefined ? {} : { [FEATURE_JSON]: text })
    await $.session.start({ cwd: ROOT, surface: 'terminal', isInteractive: true })
    const ui = await mountBand($)

    expect(await ui.drawn()).toEqual(ENGINE_DRAWN)
    expect(await ui.keepsBeneath()).toBe(true)
    await ui.unmount()
  })
}

test('keeps the row another plugin draws in the band beside its own', WITH_OTHER_BAND, async ($, on) => {
  project(on, inProgress())
  await $.session.start({ cwd: ROOT, surface: 'terminal', isInteractive: true })
  const ui = await mountBand($)

  const drawn = await ui.drawn()
  const rows = 'children' in drawn ? (drawn.children ?? []) : []
  expect(rows).toHaveLength(2)
  expect(rows).toContainEqual({ ...OTHER_BAND, part: { plugin: 'other-band' } })
  expect(rows).toContainEqual(expect.objectContaining({ type: 'Box', part: { plugin: PLUGIN } }))
  expect(await shows(ui, `implemented 2  out of 3 tasks.md${OF}010-collapsible-sidebar`)).toBe(true)
  await ui.unmount()
})

test('hands the band beneath on unchanged with nothing of its own to show', WITH_OTHER_BAND, async ($, on) => {
  project(on, {})
  await $.session.start({ cwd: ROOT, surface: 'terminal', isInteractive: true })
  const ui = await mountBand($)

  expect(await ui.drawn()).toEqual(expect.objectContaining(OTHER_BAND))
  await ui.unmount()
})
