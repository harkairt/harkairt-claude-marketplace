import type { ClientModule } from 'claude-code'

type Props = { mark: string }
type State = { tick: number; isHovered: boolean }

const CELLS = 6
const TICK_MS = 500

const Gauge: ClientModule<Props, State> = (props, surface) => {
  const { Box, Text } = surface.elements
  if (surface.state === undefined) {
    let tick = 0
    let isHovered = false
    surface.setState({ tick, isHovered })
    surface.every(TICK_MS, () => {
      tick += 1
      surface.setState({ tick, isHovered })
    })
    surface.onPointer(event => {
      if (event.type !== 'enter' && event.type !== 'leave') return
      isHovered = event.type === 'enter'
      surface.setState({ tick, isHovered })
    })
  }
  const state = surface.state ?? { tick: 0, isHovered: false }
  const filled = surface.isMotionReduced ? CELLS : state.tick % (CELLS + 1)
  const bar = '▮'.repeat(filled) + '▯'.repeat(CELLS - filled)

  return (
    <Box>
      <Text color={state.isHovered ? 'magenta' : undefined} bold={state.isHovered} dimColor={!state.isHovered}>
        {props.mark} {bar}
      </Text>
    </Box>
  )
}

export default Gauge
