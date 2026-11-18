ObjC.import('AVFoundation')
ObjC.import('Foundation')

const POLL_SECONDS = 0.1

function readControl(path) {
  const text = $.NSString.stringWithContentsOfFileEncodingError(path, $.NSUTF8StringEncoding, null)

  return text.isNil() ? undefined : text.js.trim()
}

function run(argv) {
  const [audio, control] = argv
  const player = $.AVAudioPlayer.alloc.initWithContentsOfURLError($.NSURL.fileURLWithPath(audio), null)
  if (player.isNil() || !player.play) {
    throw new Error(`cannot play ${audio}`)
  }

  let isPaused = false
  for (;;) {
    const wanted = readControl(control)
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

    if (!isPaused && !player.playing) {
      return
    }

    $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(POLL_SECONDS))
  }
}
