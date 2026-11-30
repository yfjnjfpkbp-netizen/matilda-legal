import { createHash } from 'node:crypto'
import { agentSdk } from './optional-matilda-sdk'
import type { MatildaCore, Runner, StorageAdapter } from '@maincode-ai/matilda-agent-sdk'
import type { HostBridge } from '../../service/host-bridge'

export class HostKeychainTokenStore implements StorageAdapter {
  constructor(private readonly host: HostBridge, readonly scope: string) {}

  private key(key: string): string {
    if (key !== 'matilda.tokens') throw new Error('Unsupported legal credential key')
    return key
  }

  get(key: string): Promise<string | null> {
    return this.host.getKeychain(this.scope, this.key(key))
  }

  set(key: string, value: string): Promise<void> {
    return this.host.setKeychain(this.scope, this.key(key), value)
  }

  remove(key: string): Promise<void> {
    return this.host.removeKeychain(this.scope, this.key(key))
  }
}

export interface LegalSdkFactories {
  core(options: { baseUrl: string }): MatildaCore
  runner(options: { core: MatildaCore }): Runner
}

export class LegalMatildaCredentials {
  private readonly runners = new Map<string, Runner>()
  private readonly cores = new Map<string, MatildaCore>()
  private readonly stores = new Map<string, HostKeychainTokenStore>()

  constructor(private readonly host: HostBridge, private readonly sdk: LegalSdkFactories = {
    core: (options) => new (agentSdk().MatildaCore)(options),
    runner: (options) => new (agentSdk().Runner)(options),
  }) {}

  private setup(workspaceId: string): { runner: Runner; store: HostKeychainTokenStore } {
    if (!workspaceId || workspaceId.length > 256) throw new Error('Invalid legal workspace scope')
    const existing = this.runners.get(workspaceId)
    const store = this.stores.get(workspaceId)
    if (existing && store) return { runner: existing, store }
    const scope = `matilda-legal-${createHash('sha256').update(workspaceId).digest('hex').slice(0, 32)}`
    const tokenStore = new HostKeychainTokenStore(this.host, scope)
    const core = this.sdk.core({ baseUrl: 'https://matilda.com/api' })
    const runner = this.sdk.runner({ core })
    this.runners.set(workspaceId, runner)
    this.cores.set(workspaceId, core)
    this.stores.set(workspaceId, tokenStore)
    return { runner, store: tokenStore }
  }

  core(workspaceId: string): MatildaCore {
    const core = this.cores.get(workspaceId)
    if (!core) throw new Error('No restored legal workspace token provider exists')
    return core
  }

  async restore(workspaceId: string): Promise<Runner | null> {
    const { runner, store } = this.setup(workspaceId)
    const serialized = await store.get('matilda.tokens')
    if (!serialized) return null
    const token = await runner.auth.restore({ clientId: 'matilda-code', tokenStore: store })
    if (!token?.accessToken) return null
    return runner
  }

  async signIn(workspaceId: string, onEvent?: (event: unknown) => void): Promise<Runner> {
    const { runner, store } = this.setup(workspaceId)
    const token = await runner.auth.loginWithBrowser({
      clientId: 'matilda-code',
      tokenStore: store,
      openBrowser: (url) => this.host.openBrowser(url),
      onEvent,
    })
    if (!token.accessToken) throw new Error('Matilda sign-in returned no usable token')
    return runner
  }

  async disconnect(workspaceId: string): Promise<void> {
    const { runner, store } = this.setup(workspaceId)
    await runner.auth.logout()
    await store.remove('matilda.tokens')
    this.runners.delete(workspaceId)
    this.cores.delete(workspaceId)
    this.stores.delete(workspaceId)
  }
}
