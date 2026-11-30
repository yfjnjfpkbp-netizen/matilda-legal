export interface HostBridge {
  getKeychain(scope: string, key: string): Promise<string | null>
  setKeychain(scope: string, key: string, value: string): Promise<void>
  removeKeychain(scope: string, key: string): Promise<void>
  openBrowser(url: string): Promise<void>
}

export type NativeHostMethod = 'host.getKeychain' | 'host.setKeychain' | 'host.removeKeychain' | 'host.openBrowser'

export interface NativeRequestSender {
  request(method: NativeHostMethod, params: Record<string, unknown>): Promise<unknown>
}

export class StdioHostBridge implements HostBridge {
  constructor(private readonly native: NativeRequestSender) {}

  async getKeychain(scope: string, key: string): Promise<string | null> {
    const value = await this.native.request('host.getKeychain', { scope, key })
    if (value !== null && typeof value !== 'string') throw new Error('Native host returned an invalid Keychain value')
    return value
  }

  async setKeychain(scope: string, key: string, value: string): Promise<void> {
    await this.native.request('host.setKeychain', { scope, key, value })
  }

  async removeKeychain(scope: string, key: string): Promise<void> {
    await this.native.request('host.removeKeychain', { scope, key })
  }

  async openBrowser(url: string): Promise<void> {
    const parsed = new URL(url)
    if (parsed.protocol !== 'https:' || parsed.username || parsed.password) throw new Error('Only an ordinary HTTPS Matilda sign-in URL may be opened')
    await this.native.request('host.openBrowser', { url: parsed.toString() })
  }
}
