import { expect, mock, test } from 'claude-code/testing'
import type { Engine } from 'claude-code/testing'
import type { On, ProcessRunResult, TurnStepResult } from 'claude-code'

const TRANSCRIPT = '/Users/me/.claude/projects/-Users-me-app/abc.jsonl'
const BRIEF = '/Users/me/.claude/projects/-Users-me-app/abc/brief.md'

const PLUGIN = 'brief-playbar'
const SURFACES = ['terminal', 'desktop', 'mobile'] as const
const BAND_PROPS = {
  hasSurvey: false,
  isCollapsed: false,
  isWorking: false,
  maxRows: 10,
  bodyColumns: 80,
  scroll: { offset: 0, bodyRows: 10 },
  view: {},
}
const ENGINE_BAND = { type: 'engine' as const, ref: 0 }

const AUDIO = '/Users/me/.claude/projects/-Users-me-app/abc/brief.aiff'
const CONTROL = '/Users/me/.claude/projects/-Users-me-app/abc/brief.control'
const DATA = '/Users/me/.claude/plugins/data/brief-playbar'
const REPLACEMENTS = `${DATA}/replacements.json`
const NOW = Date.UTC(2026, 10, 18, 12, 0)
const MINUTE = 60_000
const STEP_MS = 1_000
const AUDIO_MS = 2 * STEP_MS
const PLAYER_ARGV = ['osascript', '-l', 'JavaScript', expect.stringMatching(/\/brief-playbar\/bin\/player\.js$/), AUDIO, CONTROL]

type Brief = { text: string; mtimeMs: number }
type Player = { argv: readonly string[]; playedMs: number; isEnded: boolean }
type Response = Pick<TurnStepResult, 'answer' | 'toolUses' | 'stopReason'>
type World = {
  transcriptPath: string
  brief?: Brief
  response?: Response
  replacements?: string
  control?: string
  events: string[]
  runs: { argv: readonly string[]; stdin?: string }[]
  players: Player[]
  toasts: string[]
  sayError?: string
  sayMs?: number
  audioMs?: number
  playerError?: string
  playerFailure?: string
}

function session(): World {
  return {
    transcriptPath: TRANSCRIPT,
    brief: { text: '> Done.\n', mtimeMs: NOW },
    events: [],
    runs: [],
    players: [],
    toasts: [],
  }
}

function ran(exitCode: number, stderr = ''): ProcessRunResult {
  return { exitCode, stdout: '', stderr, isStdoutTruncated: false, isStderrTruncated: false }
}

function say(world: World): ProcessRunResult {
  return world.sayError === undefined ? ran(0) : ran(1, `${world.sayError}\n`)
}

function seat(on: On, world: World) {
  const clock = mock.clock(on, { now: NOW })
  on('session.info', () => ({ value: { transcriptPath: world.transcriptPath } }))
  on('session.start', ($, e) => ({ cwd: e.cwd }))
  on('turn.complete', () => ({ text: '' }))
  on('turn.step', async function* ($, e) {
    const response = world.response ?? { answer: '', toolUses: [], stopReason: 'end_turn' }

    return { turnId: e.turnId, index: e.index, ...response, usage: null }
  })
  on('ui.render', { component: 'AbovePrompt' }, () => ENGINE_BAND)
  on('ui.toast', ($, e) => {
    world.toasts.push(e.text)

    return { value: undefined }
  })
  on('process.hookEnv', () => ({ value: { CLAUDE_PLUGIN_DATA: DATA } }))
  on('fs.read', ($, e) => {
    const text = e.path === BRIEF ? world.brief?.text : e.path === REPLACEMENTS ? world.replacements : undefined

    return text === undefined ? { deny: `ENOENT: no such file, ${e.path}` } : { value: text }
  })
  on('fs.stat', ($, e) =>
    e.path === BRIEF && world.brief !== undefined
      ? { value: { kind: 'file', size: world.brief.text.length, mtimeMs: world.brief.mtimeMs, isLink: false } }
      : { deny: `ENOENT: no such file, ${e.path}` },
  )
  on('fs.write', ($, e) => {
    if (e.path === CONTROL) {
      world.control = e.text
      world.events.push(`control ${e.text}`)
    } else if (e.path === BRIEF) {
      world.brief = { text: e.text, mtimeMs: clock.now() }
      world.events.push('brief written')
    }

    return { value: undefined }
  })
  on('process.run', async ($, e) => {
    world.runs.push(e.init?.stdin === undefined ? { argv: e.argv } : { argv: e.argv, stdin: e.init.stdin })
    world.events.push(e.argv[0] ?? '')
    if (world.sayMs !== undefined) {
      await clock.sleep(world.sayMs)
    }

    return { value: say(world) }
  })
  on('process.spawn', async function* (_, e) {
    if (world.playerError !== undefined) {
      return { deny: world.playerError }
    }

    const player: Player = { argv: e.argv, playedMs: 0, isEnded: false }
    world.players.push(player)
    world.events.push(`player ${world.players.length} started`)
    if (world.playerFailure !== undefined) {
      yield { stream: 'stderr' as const, text: `${world.playerFailure}\n` }
      player.isEnded = true

      return { value: { code: 1, signal: null } }
    }

    while (player.playedMs < (world.audioMs ?? AUDIO_MS)) {
      await clock.sleep(STEP_MS)
      if (world.control === undefined || world.control === 'stop') {
        break
      }

      player.playedMs += world.control === 'play' ? STEP_MS : 0
    }
    player.isEnded = true
    world.events.push(`player ${world.players.indexOf(player) + 1} ended`)

    return { value: { code: 0, signal: null } }
  })

  return clock
}

async function start($: Engine) {
  await $.session.start({ cwd: '/Users/me/app', surface: 'terminal', isInteractive: true })
}

const REPLY = '---\n# 🧭 Brief\n> Shipped.\n\n# 🎯 Goal\nMerge the PR.'

function complete($: Engine, answer: string, turn: { agentId?: string; isAborted?: boolean } = {}) {
  const isAborted = turn.isAborted ?? false
  const done = { answer, durationMs: 1, isAborted, turnId: 't1', reason: isAborted ? 'aborted' : 'answer' } as const

  return $.turn.complete(turn.agentId === undefined ? done : { ...done, agentId: turn.agentId })
}

const STEP = { turnId: 't1', index: 0, model: 'claude-opus-5-5', messageCount: 1 }

async function respond($: Engine, world: World, response: Partial<Response>, agentId?: string) {
  world.response = { answer: '', toolUses: [], stopReason: 'end_turn', ...response }
  for await (const chunk of $.turn.step(agentId === undefined ? STEP : { ...STEP, agentId })) {
    void chunk
  }
}

test('the final step of a reply writes its Brief before the turn ends, and the band shows it at once', async ($, on) => {
  const world: World = { ...session(), brief: undefined }
  seat(on, world)
  await start($)
  const ui = await mountBand($)

  await respond($, world, { answer: REPLY })

  expect(world.brief?.text).toBe('> Shipped.')
  expect(await ui.find({ type: 'Text', text: 'edited just now' })).toBeDefined()
  await ui.unmount()
})

test('a step that calls a tool or stops early, a subagent step and a step without a Brief keep the old file', async ($, on) => {
  const world = session()
  seat(on, world)
  await start($)

  await respond($, world, { answer: REPLY, toolUses: [{ name: 'Bash', input: { command: 'ls' } }] })
  await respond($, world, { answer: REPLY, stopReason: 'max_tokens' })
  await respond($, world, { answer: REPLY }, 'a1')
  await respond($, world, { answer: '# 🎯 Goal\nMerge the PR.' })

  expect(world.events).toEqual([])
  expect(world.brief?.text).toBe('> Done.\n')
})

test('a reply whose Brief the file holds already leaves the file and its edit time as they are', async ($, on) => {
  const world = { ...session(), brief: { text: '> Shipped.', mtimeMs: NOW - 5 * MINUTE } }
  seat(on, world)
  await start($)
  const ui = await mountBand($)

  await respond($, world, { answer: REPLY })
  await complete($, REPLY)

  expect(world.events).toEqual([])
  expect(await ui.find({ type: 'Text', text: 'edited 5 min ago' })).toBeDefined()
  await ui.unmount()
})

test('the end of the turn writes no brief the final step wrote already', async ($, on) => {
  const world: World = { ...session(), brief: undefined }
  seat(on, world)
  await start($)

  await respond($, world, { answer: REPLY })
  await complete($, REPLY)

  expect(world.events).toEqual(['brief written'])
})

test('a reply writes its Brief to the brief file, and the band shows it at once', async ($, on) => {
  const world: World = { ...session(), brief: undefined }
  seat(on, world)
  await start($)
  const ui = await mountBand($)

  await complete($, REPLY)

  expect(world.brief?.text).toBe('> Shipped.')
  expect(await ui.find({ type: 'Text', text: 'edited just now' })).toBeDefined()
  await ui.unmount()
})

test('a subagent reply, an aborted turn and a reply without a Brief keep the old file', async ($, on) => {
  const world = session()
  seat(on, world)
  await start($)

  await complete($, REPLY, { agentId: 'a1' })
  await complete($, REPLY, { isAborted: true })
  await complete($, '# 🎯 Goal\nMerge the PR.')

  expect(world.events).toEqual([])
  expect(world.brief?.text).toBe('> Done.\n')
})

test('the end of a turn shows a brief file that changed in another way', async ($, on) => {
  const world: World = { ...session(), brief: undefined }
  seat(on, world)
  await start($)
  const ui = await mountBand($)
  world.brief = { text: '> Done.\n', mtimeMs: NOW }

  await complete($, 'No brief here.')

  expect(await ui.find({ type: 'Button', key: 'play' })).toBeDefined()
  await ui.unmount()
})

test('a new brief leaves a running player as it is, and the next Play reads the new one', async ($, on) => {
  const world = { ...session(), audioMs: 10 * MINUTE }
  const clock = seat(on, world)
  await start($)
  const ui = await mountBand($)
  const first = ui.press({ key: 'play' })
  await clock.settle()

  await clock.advance(MINUTE)
  await complete($, REPLY)

  expect(world.control).toBe('play')
  expect(world.players[0]?.isEnded).toBe(false)
  expect(await ui.find({ type: 'Text', text: 'playing' })).toBeDefined()
  await ui.press({ key: 'pause' })
  const second = ui.press({ key: 'play' })
  await clock.advance(STEP_MS)
  expect(world.runs.map(run => run.stdin)).toEqual(['Done.', 'Shipped.'])
  world.control = 'stop'
  await clock.advance(STEP_MS)
  await Promise.all([first, second])
  await ui.unmount()
})

function mountBand($: Engine, surface: (typeof SURFACES)[number] = 'desktop', props = BAND_PROPS) {
  return $.ui.mount({ plugin: PLUGIN, surface, component: 'AbovePrompt', props })
}

test('draws a Play and a Pause button in the band above the prompt on the desktop', async ($, on) => {
  seat(on, session())
  await start($)

  const ui = await mountBand($, 'desktop')

  expect((await ui.find({ type: 'Button', key: 'play' }))?.text).toBe('▶ Play')
  expect((await ui.find({ type: 'Button', key: 'pause' }))?.text).toBe('⏸ Pause')
  await ui.unmount()
})

test('leaves the band to the engine on the terminal and on mobile', async ($, on) => {
  seat(on, session())
  await start($)

  for (const surface of ['terminal', 'mobile'] as const) {
    const ui = await mountBand($, surface)

    expect((await ui.drawn()).type).toBe('engine')
    await ui.unmount()
  }
})

test('says how long ago the brief file was edited', async ($, on) => {
  seat(on, { ...session(), brief: { text: '> Done.\n', mtimeMs: NOW - 5 * MINUTE } })
  await start($)

  const ui = await mountBand($)

  expect(await ui.find({ type: 'Text', text: 'edited 5 min ago' })).toBeDefined()
  await ui.unmount()
})

test('moves the label on and finds a new brief file every 30 s, with nothing else going on', async ($, on) => {
  const world: World = { ...session(), brief: undefined }
  const clock = seat(on, world)
  await start($)
  const ui = await mountBand($)
  world.brief = { text: '> Done.\n', mtimeMs: NOW }

  await clock.advance(30_000)
  expect(await ui.find({ type: 'Text', text: 'edited just now' })).toBeDefined()
  await clock.advance(30_000)
  expect(await ui.find({ type: 'Text', text: 'edited 1 min ago' })).toBeDefined()
  await ui.unmount()
})

test('writes no state while the label and the file stay the same', async ($, on) => {
  let writes = 0
  on('state.set', ($, e, next) => {
    writes += 1

    return next(e)
  })
  const clock = seat(on, session())
  await start($)
  const writesAtStart = writes

  await clock.advance(30_000)
  expect(writes).toBe(writesAtStart)
  await clock.advance(30_000)
  expect(writes).toBe(writesAtStart + 1)
})

for (const held of ['playing', 'paused'] as const) {
  test(`a brief file that goes away while ${held} stops the player and hides the band`, async ($, on) => {
    const world = { ...session(), audioMs: 10 * MINUTE }
    const clock = seat(on, world)
    await start($)
    const ui = await mountBand($)
    const pressed = ui.press({ key: 'play' })
    await clock.settle()
    if (held === 'paused') {
      await ui.press({ key: 'pause' })
    }

    world.brief = undefined
    await clock.advance(30_000)
    await pressed

    expect(world.control).toBe('stop')
    expect(world.players[0]?.isEnded).toBe(true)
    expect((await ui.drawn()).type).toBe('engine')
    world.brief = { text: '> New.\n', mtimeMs: clock.now() }
    await clock.advance(30_000)
    expect(await activeButtons(ui)).toEqual(['play'])
    expect(await ui.find({ type: 'Text', text: /playing|paused/ })).toBeUndefined()
    await ui.unmount()
  })
}

test('leaves the band to the engine while the session has no brief file', async ($, on) => {
  seat(on, { ...session(), brief: undefined })
  await start($)

  const ui = await mountBand($)

  expect((await ui.drawn()).type).toBe('engine')
  await ui.unmount()
})

test('leaves the band to a survey while one holds it', async ($, on) => {
  seat(on, session())
  await start($)

  const ui = await mountBand($, 'desktop', { ...BAND_PROPS, hasSurvey: true })

  expect((await ui.drawn()).type).toBe('engine')
  await ui.unmount()
})

test('writes no brief and draws no bar in a session that keeps no transcript', async ($, on) => {
  const world = { ...session(), transcriptPath: '' }
  seat(on, world)
  await start($)

  await complete($, REPLY)
  const ui = await mountBand($)

  expect(world.events).toEqual([])
  expect((await ui.drawn()).type).toBe('engine')
  await ui.unmount()
})

test('Play uses the service the tts option names', { options: { tts: 'apple' } }, async ($, on) => {
  const world = { ...session(), brief: { text: '> Done.\n', mtimeMs: 1 } }
  const clock = seat(on, world)
  await start($)
  const ui = await mountBand($)

  const pressed = ui.press({ key: 'play' })
  await clock.settle()

  expect(world.runs).toEqual([{ argv: ['say', '-o', AUDIO], stdin: 'Done.' }])
  await clock.advance(AUDIO_MS)
  await pressed
  await ui.unmount()
})

test('Play reads the brief aloud: say renders it, the player plays it', async ($, on) => {
  const world = { ...session(), brief: { text: '> Login fixed: `useAuth` → `useSession`.\n', mtimeMs: 1 } }
  const clock = seat(on, world)
  await start($)
  const ui = await mountBand($)

  const pressed = ui.press({ key: 'play' })
  await clock.settle()

  expect(world.runs).toEqual([{ argv: ['say', '-o', AUDIO], stdin: 'Login fixed: useAuth to useSession.' }])
  expect(world.events).toEqual(['say', 'control play', 'player 1 started'])
  expect(world.players.map(player => player.argv)).toEqual([PLAYER_ARGV])
  expect(await ui.find({ type: 'Text', text: 'playing' })).toBeDefined()
  await clock.advance(AUDIO_MS)
  await pressed
  await ui.unmount()
})

test('Play shows a progress element while the service prepares the audio', async ($, on) => {
  const world = { ...session(), brief: { text: '> Done.\n', mtimeMs: 1 }, sayMs: STEP_MS }
  const clock = seat(on, world)
  await start($)
  const ui = await mountBand($)

  const pressed = ui.press({ key: 'play' })
  await clock.settle()

  expect(await ui.find({ type: 'Text', text: /^preparing… Running…$/ })).toBeDefined()
  expect(world.players).toEqual([])
  await clock.advance(STEP_MS)
  expect(await ui.find({ type: 'Text', text: /preparing/ })).toBeUndefined()
  expect(await ui.find({ type: 'Text', text: 'playing' })).toBeDefined()
  await clock.advance(AUDIO_MS)
  await pressed
  await ui.unmount()
})

async function activeButtons(ui: Awaited<ReturnType<typeof mountBand>>): Promise<string[]> {
  const buttons = await ui.findAll({ type: 'Button' })

  return buttons.filter(button => button.props.dimColor !== true).map(button => String(button.key))
}

test('only the buttons that act now are active, and a press on another does nothing', async ($, on) => {
  const world = { ...session(), brief: { text: '> Done.\n', mtimeMs: 1 }, sayMs: STEP_MS }
  const clock = seat(on, world)
  await start($)
  const ui = await mountBand($)
  expect(await activeButtons(ui)).toEqual(['play'])

  const pressed = ui.press({ key: 'play' })
  await clock.settle()
  expect(await activeButtons(ui)).toEqual([])
  await ui.press({ key: 'pause' })
  await clock.advance(STEP_MS)
  expect(await activeButtons(ui)).toEqual(['pause'])
  await ui.press({ key: 'play' })
  expect(world.runs).toHaveLength(1)
  await ui.press({ key: 'pause' })
  expect(await activeButtons(ui)).toEqual(['play'])

  world.control = 'stop'
  await clock.advance(STEP_MS)
  await pressed
  await ui.unmount()
})

test('the status clears once the brief has played to its end', async ($, on) => {
  const world = { ...session(), brief: { text: '> Done.\n', mtimeMs: 1 } }
  const clock = seat(on, world)
  await start($)
  const ui = await mountBand($)
  const pressed = ui.press({ key: 'play' })
  await clock.settle()

  await clock.advance(AUDIO_MS)
  await pressed

  expect(world.players[0]?.isEnded).toBe(true)
  expect(await ui.find({ type: 'Text', text: 'playing' })).toBeUndefined()
  await ui.unmount()
})

test('Pause holds the player where it is', async ($, on) => {
  const world = { ...session(), brief: { text: '> Done.\n', mtimeMs: 1 } }
  const clock = seat(on, world)
  await start($)
  const ui = await mountBand($)
  const pressed = ui.press({ key: 'play' })
  await clock.settle()

  await ui.press({ key: 'pause' })
  await clock.advance(AUDIO_MS)

  expect(world.control).toBe('pause')
  expect(world.players[0]).toMatchObject({ isEnded: false, playedMs: 0 })
  expect(await ui.find({ type: 'Text', text: 'paused' })).toBeDefined()
  world.control = 'stop'
  await clock.advance(STEP_MS)
  await pressed
  await ui.unmount()
})

test('Play goes on from the pause while the brief is the same', async ($, on) => {
  const world = { ...session(), brief: { text: '> Done.\n', mtimeMs: 1 } }
  const clock = seat(on, world)
  await start($)
  const ui = await mountBand($)
  const pressed = ui.press({ key: 'play' })
  await clock.settle()
  await clock.advance(STEP_MS)
  await ui.press({ key: 'pause' })

  await ui.press({ key: 'play' })

  expect(world.events).toEqual(['say', 'control play', 'player 1 started', 'control pause', 'control play'])
  expect(await ui.find({ type: 'Text', text: 'playing' })).toBeDefined()
  await clock.advance(STEP_MS)
  await pressed
  expect(world.players).toEqual([{ argv: PLAYER_ARGV, playedMs: AUDIO_MS, isEnded: true }])
  await ui.unmount()
})

test('Play reads a new brief from its start, once the old player has ended', async ($, on) => {
  const world: World = { ...session(), brief: { text: '> Done.\n', mtimeMs: 1 } }
  const clock = seat(on, world)
  await start($)
  const ui = await mountBand($)
  const first = ui.press({ key: 'play' })
  await clock.settle()
  await ui.press({ key: 'pause' })
  world.brief = { text: '> Shipped.\n', mtimeMs: 2 }
  world.events = []

  const second = ui.press({ key: 'play' })
  await clock.advance(STEP_MS)

  expect(world.events).toEqual(['control stop', 'player 1 ended', 'say', 'control play', 'player 2 started'])
  expect(world.runs.at(-1)).toEqual({ argv: ['say', '-o', AUDIO], stdin: 'Shipped.' })
  expect(await ui.find({ type: 'Text', text: 'playing' })).toBeDefined()
  await clock.advance(AUDIO_MS)
  await Promise.all([first, second])
  expect(await ui.find({ type: 'Text', text: /playing|paused/ })).toBeUndefined()
  await ui.unmount()
})

test('each Play reads the replacements file of the plugin data folder again', async ($, on) => {
  const world = { ...session(), brief: { text: '> wdyt?\n', mtimeMs: 1 }, replacements: '{ "wdyt?": "what do you think?" }' }
  const clock = seat(on, world)
  await start($)
  const ui = await mountBand($)

  const first = ui.press({ key: 'play' })
  await clock.settle()
  await clock.advance(AUDIO_MS)
  await first
  world.replacements = '{ "WDYT?": "your thoughts?" }'
  const second = ui.press({ key: 'play' })
  await clock.settle()

  expect(world.runs.map(run => run.stdin)).toEqual(['what do you think?', 'your thoughts?'])
  await clock.advance(AUDIO_MS)
  await second
  await ui.unmount()
})

test('a bad replacements file is told in a toast, and the brief plays without it', async ($, on) => {
  const world = { ...session(), brief: { text: '> wdyt?\n', mtimeMs: 1 }, replacements: '{ "wdyt?": ' }
  const clock = seat(on, world)
  await start($)
  const ui = await mountBand($)

  const pressed = ui.press({ key: 'play' })
  await clock.settle()

  expect(world.toasts).toEqual([`${REPLACEMENTS} is not a JSON object of word to spoken text.`])
  expect(world.runs.map(run => run.stdin)).toEqual(['wdyt?'])
  await clock.advance(AUDIO_MS)
  await pressed
  await ui.unmount()
})

test('Play says that there is no brief when the file went away since the band showed', async ($, on) => {
  const world = session()
  seat(on, world)
  await start($)
  const ui = await mountBand($)
  world.brief = undefined

  await ui.press({ key: 'play' })

  expect(world.toasts).toEqual(['No brief yet.'])
  expect(world.runs).toEqual([])
  expect(world.players).toEqual([])
  await ui.unmount()
})

test('Play says why say failed and starts no player', async ($, on) => {
  const world = { ...session(), brief: { text: '> Done.\n', mtimeMs: 1 }, sayError: 'Voice not found' }
  seat(on, world)
  await start($)
  const ui = await mountBand($)

  await ui.press({ key: 'play' })

  expect(world.toasts).toEqual(['The brief did not play: Voice not found'])
  expect(world.players).toEqual([])
  expect(await ui.find({ type: 'Text', text: /playing|paused/ })).toBeUndefined()
  await ui.unmount()
})

test('a status an earlier load left is cleared at the start, as its player is gone', async ($, on) => {
  let isSeeded = true
  on('state.get', ($, e, next) => (isSeeded ? { value: { value: 'paused', version: 1 } } : next(e)))
  on('state.set', ($, e, next) => {
    isSeeded = false

    return next(e)
  })
  seat(on, session())

  await start($)
  const ui = await mountBand($)

  expect(await ui.find({ type: 'Text', text: /playing|paused/ })).toBeUndefined()
  await ui.unmount()
})

test('Play says why the player did not start and shows no status', async ($, on) => {
  const world = { ...session(), brief: { text: '> Done.\n', mtimeMs: 1 }, playerError: 'osascript: not found' }
  seat(on, world)
  await start($)
  const ui = await mountBand($)

  await ui.press({ key: 'play' })

  expect(world.toasts).toEqual([expect.stringContaining('The brief did not play: ')])
  expect(await ui.find({ type: 'Text', text: /playing|paused/ })).toBeUndefined()
  await ui.unmount()
})

test('Play says why the player failed and shows no status', async ($, on) => {
  const failure = 'player.js: execution error: Error: cannot play brief.aiff (-2700)'
  const world = { ...session(), brief: { text: '> Done.\n', mtimeMs: 1 }, playerFailure: failure }
  seat(on, world)
  await start($)
  const ui = await mountBand($)

  await ui.press({ key: 'play' })

  expect(world.toasts).toEqual([`The brief did not play: ${failure}`])
  expect(await ui.find({ type: 'Text', text: /playing|paused/ })).toBeUndefined()
  await ui.unmount()
})
