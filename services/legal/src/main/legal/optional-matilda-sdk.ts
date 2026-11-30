// Hosted features load the recipient's own Matilda SDK packages on demand.
function load<T>(name: string, read: () => T): T {
  try {
    return read()
  } catch (error) {
    if (error instanceof Error && (error as NodeJS.ErrnoException).code === 'MODULE_NOT_FOUND'
        && error.message.startsWith(`Cannot find module '${name}'`)) {
      throw new Error(`Install your authorised copy of ${name} 1.0.0 to use hosted Matilda features.`)
    }
    throw error
  }
}

export function agentSdk(): typeof import('@maincode-ai/matilda-agent-sdk') {
  return load('@maincode-ai/matilda-agent-sdk', () => require('@maincode-ai/matilda-agent-sdk'))
}

export function clientSdk(): typeof import('@maincode-ai/matilda-client-sdk') {
  return load('@maincode-ai/matilda-client-sdk', () => require('@maincode-ai/matilda-client-sdk'))
}
