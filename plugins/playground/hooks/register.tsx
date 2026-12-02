import type { Register } from 'claude-code'

import { registerControls, startControls } from './controls'
import { registerShowcase, startShowcase } from './showcase'

export const register: Register = (on, options) => {
  on('session.start', async ($, e, next) => {
    await startShowcase($, e.cwd)
    await startControls($)

    return next(e)
  }).catch(($, e, next) => next(e))

  registerControls(on, options)
  registerShowcase(on, options)
}
