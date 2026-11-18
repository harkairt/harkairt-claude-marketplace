import { atom, read, update } from 'claude-code'
import type { EngineInterface, Register, Timer } from 'claude-code'

import type { Speed, Status } from '../types'
import { ago } from './ago'
import { briefOf } from './brief'
import { parseReplacements } from './replacements'
import { toSpeech } from './speech'
import type { Replacements } from './speech'
import { serviceNamed, synthesize } from './tts'
import type { Service } from './tts'

type Files = { folder: string; brief: string; control: string; rate: string }
type Playback = { mtimeMs: number; ended?: Promise<void> }
type Deck = { service: Service; files?: Files; playback?: Playback; timer?: Timer }

const REFRESH_MS = 30_000
const SPEEDS: readonly Speed[] = [1, 1.1, 1.2, 1.3]
const SPEED_KEY = 'speed'

const status = atom({ plugin: 'brief-playbar', key: 'status' } as const, 'idle')
const briefMtime = atom({ plugin: 'brief-playbar', key: 'mtimeMs' } as const, null)
const clockNow = atom({ plugin: 'brief-playbar', key: 'now' } as const, 0)
const speed = atom({ plugin: 'brief-playbar', key: 'speed' } as const, 1)

async function refresh($: EngineInterface, deck: Deck, files: Files) {
  const stat = await $.fs.stat(files.brief).catch(() => undefined)
  const mtimeMs = stat?.mtimeMs ?? null
  if (mtimeMs === null && deck.playback !== undefined) {
    void stop($, deck, files)
    await update($, status, () => 'idle')
  }
  const now = await $.clock.now()
  const [shownMtime, shownNow] = await Promise.all([read($, briefMtime), read($, clockNow)])
  const isMtimeNew = mtimeMs !== shownMtime
  if (isMtimeNew) {
    await update($, briefMtime, () => mtimeMs)
  }
  if (mtimeMs !== null && (isMtimeNew || ago(mtimeMs, now) !== ago(mtimeMs, shownNow))) {
    await update($, clockNow, () => now)
  }
}

async function keep($: EngineInterface, deck: Deck, files: Files, answer: string) {
  const brief = briefOf(answer)
  // A write moves the mtime, which play() and the "edited" label read.
  if (brief !== undefined && brief !== (await $.fs.read(files.brief).catch(() => undefined))) {
    await $.fs.write(files.brief, brief)
  }
  await refresh($, deck, files)
}

function filesOf(transcriptPath: string): Files | undefined {
  if (!transcriptPath.endsWith('.jsonl')) {
    return undefined
  }

  const folder = transcriptPath.slice(0, -'.jsonl'.length)

  return { folder, brief: `${folder}/brief.md`, control: `${folder}/brief.control`, rate: `${folder}/brief.rate` }
}

async function follow($: EngineInterface, deck: Deck, files: Files, audio: string, current: Playback) {
  // AVAudioPlayer behind a control file, as SIGSTOP on afplay does not hold the audio on macOS 26.
  const argv = ['osascript', '-l', 'JavaScript', `${$.plugin.root}/bin/player.js`, audio, files.control, files.rate]
  try {
    const player = $.process.spawn({ argv })
    let stderr = ''
    for await (const chunk of player) {
      stderr += chunk.stream === 'stderr' ? chunk.text : ''
    }
    const { code } = await player.result
    if (code !== 0 && code !== null) {
      $.ui.toast(`The brief did not play: ${stderr.trim()}`)
    }
  } catch (error) {
    $.ui.toast(`The brief did not play: ${error instanceof Error ? error.message : String(error)}`)
  }

  if (deck.playback === current) {
    deck.playback = undefined
    await update($, status, () => 'idle')
  }
}

async function pause($: EngineInterface, deck: Deck, files: Files) {
  if (deck.playback === undefined || (await read($, status)) !== 'playing') {
    return
  }

  await $.fs.write(files.control, 'pause')
  await update($, status, () => 'paused')
}

async function stop($: EngineInterface, deck: Deck, files: Files) {
  const held = deck.playback
  deck.playback = undefined
  if (held !== undefined) {
    await $.fs.write(files.control, 'stop')
    await held.ended
  }
}

async function readReplacements($: EngineInterface): Promise<Replacements> {
  const data = (await $.process.hookEnv().catch((): Record<string, string> => ({}))).CLAUDE_PLUGIN_DATA
  const path = `${data}/replacements.json`
  const text = data === undefined ? undefined : await $.fs.read(path).catch(() => undefined)
  if (text === undefined) {
    return {}
  }

  const replacements = parseReplacements(text)
  if (replacements === undefined) {
    $.ui.toast(`${path} is not a JSON object of word to spoken text.`)
  }

  return replacements ?? {}
}

function isPlayable(shown: Status): boolean {
  return shown === 'idle' || shown === 'paused'
}

function isHeld(shown: Status): boolean {
  return shown === 'playing' || shown === 'paused'
}

async function play($: EngineInterface, deck: Deck, files: Files) {
  let before = 'idle' as Status
  await update($, status, shown => {
    before = shown

    return isPlayable(shown) ? 'preparing' : shown
  })
  if (!isPlayable(before)) {
    return
  }

  const stat = await $.fs.stat(files.brief).catch(() => undefined)
  if (stat === undefined) {
    $.ui.toast('No brief yet.')
    await update($, status, () => before)

    return
  }

  const { mtimeMs } = stat
  const held = deck.playback
  if (before === 'paused' && held !== undefined && held.mtimeMs === mtimeMs) {
    await $.fs.write(files.control, 'play')
    await update($, status, () => 'playing')

    return
  }

  await stop($, deck, files)
  const text = toSpeech(await $.fs.read(files.brief), await readReplacements($))
  const synthesis = await synthesize($, deck.service, text, files.folder)
  if ('error' in synthesis) {
    $.ui.toast(`The brief did not play: ${synthesis.error}`)
    await update($, status, () => 'idle')

    return
  }

  const current: Playback = { mtimeMs }
  deck.playback = current
  await $.fs.write(files.rate, String(await read($, speed)))
  await $.fs.write(files.control, 'play')
  await update($, status, () => 'playing')
  current.ended = follow($, deck, files, synthesis.audio, current)
}

async function stopPlayback($: EngineInterface, deck: Deck, files: Files) {
  if (!isHeld(await read($, status))) {
    return
  }

  await stop($, deck, files)
  await update($, status, () => 'idle')
}

async function restoreSpeed($: EngineInterface) {
  const kept = await $.store.get(SPEED_KEY).catch(() => undefined)
  const restored = SPEEDS.find(step => step === kept) ?? 1
  if (restored !== (await read($, speed))) {
    await update($, speed, () => restored)
  }
}

async function cycleSpeed($: EngineInterface, deck: Deck, files: Files) {
  let chosen: Speed = 1
  await update($, speed, shown => (chosen = SPEEDS[(SPEEDS.indexOf(shown) + 1) % SPEEDS.length] ?? 1))
  if (deck.playback !== undefined) {
    await $.fs.write(files.rate, String(chosen))
  }
  await $.store.set(SPEED_KEY, chosen)
}

async function toggle($: EngineInterface, deck: Deck, files: Files) {
  if ((await read($, status)) === 'playing') {
    await pause($, deck, files)
  } else {
    await play($, deck, files)
  }
}

export const register: Register = (on, options) => {
  const deck: Deck = { service: serviceNamed(options.tts) }

  on('session.start', async ($, e, next) => {
    const started = await next(e)
    deck.files = filesOf((await $.session.info()).transcriptPath)
    if ((await read($, status)) !== 'idle') {
      await update($, status, () => 'idle')
    }
    await restoreSpeed($)
    const files = deck.files
    if (files !== undefined) {
      await refresh($, deck, files)
      deck.timer?.cancel()
      deck.timer = $.clock.every(REFRESH_MS, () => void refresh($, deck, files))
    }

    return started
  })

  on('turn.step', async function* ($, e, next) {
    if (e.agentId !== undefined) {
      return yield* next(e)
    }

    const result = yield* next(e)
    const files = deck.files
    if (files !== undefined && result.stopReason === 'end_turn' && result.toolUses.length === 0) {
      await keep($, deck, files, result.answer)
    }

    return result
  })

  on('turn.complete', async ($, e, next) => {
    const files = deck.files
    if (files !== undefined && e.agentId === undefined && !e.isAborted) {
      await keep($, deck, files, e.answer)
    }

    return next(e)
  })

  on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
    const files = deck.files
    if (files === undefined || e.surface !== 'desktop' || e.props.hasSurvey) {
      return next(e)
    }

    const mtimeMs = await read($, briefMtime)
    if (mtimeMs === null) {
      return next(e)
    }

    const [shown, now, rate] = await Promise.all([read($, status), read($, clockNow), read($, speed)])
    const { Box, Button, Text } = $.ui.resolve(e)

    return (
      <Box flexDirection="row" gap={1}>
        <Button key="stop" label="⏹" dimColor={!isHeld(shown)} onPress={() => void stopPlayback($, deck, files)} />
        <Button
          key="play-pause"
          label={shown === 'playing' ? '⏸ Pause' : '▶ Play'}
          dimColor={shown === 'preparing'}
          onPress={() => void toggle($, deck, files)}
        />
        <Button key="speed" label={`${rate}x`} onPress={() => void cycleSpeed($, deck, files)} />
        <Text dimColor>edited {ago(mtimeMs, now)}</Text>
      </Box>
    )
  })
}
