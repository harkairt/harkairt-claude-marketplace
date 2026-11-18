ObjC.import('AVFoundation')
ObjC.import('Foundation')

const POLL_SECONDS = 0.1

function readText(path) {
  const text = $.NSString.stringWithContentsOfFileEncodingError(path, $.NSUTF8StringEncoding, null)

  return text.isNil() ? undefined : text.js.trim()
}

function readRate(path) {
  const rate = Number(readText(path))

  return Number.isFinite(rate) && rate > 0 ? rate : 1
}

function run(argv) {
  const [audio, control, ratePath] = argv
  const player = $.AVAudioPlayer.alloc.initWithContentsOfURLError($.NSURL.fileURLWithPath(audio), null)
  if (player.isNil()) {
    throw new Error(`cannot play ${audio}`)
  }

  player.setEnableRate(true)
  let rate = readRate(ratePath)
  player.setRate(rate)
  if (!player.play) {
    throw new Error(`cannot play ${audio}`)
  }

  let isPaused = false
  for (;;) {
    const wanted = readText(control)
    if (wanted === undefined || wanted === 'stop') {
      player.stop
      return
    }

    if (wanted === 'pause' && !isPaused) {
      player.pause
      isPaused = true
    } else if (wanted === 'play' && isPaused) {
      player.play
      isPaused = false
    }

    const wantedRate = readRate(ratePath)
    if (wantedRate !== rate) {
      player.setRate(wantedRate)
      rate = wantedRate
    }

    if (!isPaused && !player.playing) {
      return
    }

    $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(POLL_SECONDS))
  }
}
