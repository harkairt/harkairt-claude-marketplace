import type { EngineInterface } from 'claude-code'

import { synthesize as apple } from './apple'

export type Synthesis = { audio: string } | { error: string }

export const SERVICES = ['apple'] as const
export type Service = (typeof SERVICES)[number]
export const DEFAULT_SERVICE: Service = 'apple'

export function serviceNamed(name: unknown): Service {
  return SERVICES.find(service => service === name) ?? DEFAULT_SERVICE
}

export async function synthesize($: EngineInterface, service: Service, text: string, folder: string): Promise<Synthesis> {
  switch (service) {
    case 'apple':
      return apple($, text, folder)
  }
}
