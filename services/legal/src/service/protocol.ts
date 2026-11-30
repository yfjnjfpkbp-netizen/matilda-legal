import { randomUUID } from 'node:crypto'
import { createInterface } from 'node:readline'
import type { Readable, Writable } from 'node:stream'
import type { NativeHostMethod } from './host-bridge'

export type RequestId = string

type Pending = { resolve: (value: unknown) => void; reject: (error: Error) => void }

export function redactSecrets(message: string): string {
  return message
    .replace(/((?:access|refresh|id)[_-]?token|authorization|api[_-]?key|bearer)\s*[:=]\s*[^\s,;]+/gi, '$1=[redacted]')
    .replace(/\bBearer\s+[A-Za-z0-9._~+/-]+/gi, 'Bearer [redacted]')
    .replace(/\beyJ[A-Za-z0-9_-]{16,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b/g, '[redacted-token]')
    .slice(0, 2_000)
}

export function errorMessage(error: unknown): string {
  return redactSecrets(error instanceof Error ? error.message : 'The legal service operation failed')
}

export class LegalStdioTransport {
  private readonly pending = new Map<RequestId, Pending>()
  private dispatch: ((method: string, params: unknown) => Promise<unknown>) | undefined
  private eventSink: ((kind: 'notification' | 'stream-event', name: string, data: Record<string, unknown>) => void) | undefined
  private closed = false

  constructor(input: Readable, private readonly output: Writable) {
    const lines = createInterface({ input, crlfDelay: Infinity })
    lines.on('line', (line) => { void this.receive(line) })
    lines.on('close', () => this.close())
  }

  onRequests(dispatch: (method: string, params: unknown) => Promise<unknown>, eventSink: (kind: 'notification' | 'stream-event', name: string, data: Record<string, unknown>) => void): void {
    this.dispatch = dispatch
    this.eventSink = eventSink
  }

  emit(kind: 'notification' | 'stream-event', name: string, data: Record<string, unknown>): void {
    this.write({ kind, name, data })
  }

  request(method: NativeHostMethod, params: Record<string, unknown>): Promise<unknown> {
    if (this.closed) return Promise.reject(new Error('Native host transport is closed'))
    const id = `native-${randomUUID()}`
    return new Promise((resolve, reject) => {
      this.pending.set(id, { resolve, reject })
      this.write({ kind: 'native-request', id, method, params })
    })
  }

  close(): void {
    if (this.closed) return
    this.closed = true
    for (const pending of this.pending.values()) pending.reject(new Error('Native host disconnected'))
    this.pending.clear()
  }

  private async receive(line: string): Promise<void> {
    if (!line.trim()) return
    let message: Record<string, unknown>
    try {
      const parsed: unknown = JSON.parse(line)
      if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) throw new Error('Protocol message must be an object')
      message = parsed as Record<string, unknown>
    } catch (error) {
      this.write({ kind: 'response', id: null, error: { code: 'INVALID_MESSAGE', message: errorMessage(error) } })
      return
    }
    if (message.kind === 'native-response') {
      if (typeof message.id !== 'string') return
      const pending = this.pending.get(message.id)
      if (!pending) return
      this.pending.delete(message.id)
      if (message.error && typeof message.error === 'object') {
        const detail = (message.error as { message?: unknown }).message
        pending.reject(new Error(redactSecrets(typeof detail === 'string' ? detail : 'Native host request failed')))
      } else pending.resolve(message.result ?? null)
      return
    }
    if (message.kind !== 'request' || typeof message.id !== 'string' || !message.id || message.id.length > 256 || typeof message.method !== 'string') {
      this.write({ kind: 'response', id: typeof message.id === 'string' ? message.id : null, error: { code: 'INVALID_REQUEST', message: 'Expected an opaque request id and method' } })
      return
    }
    const { id } = message
    try {
      if (!this.dispatch) throw new Error('Legal service is not ready')
      const result = await this.dispatch(message.method, message.params)
      this.write({ kind: 'response', id, result: result ?? null })
    } catch (error) {
      this.write({ kind: 'response', id, error: { code: 'OPERATION_FAILED', message: errorMessage(error) } })
    }
  }

  private write(message: Record<string, unknown>): void {
    if (this.closed) return
    this.output.write(`${JSON.stringify(message)}\n`)
  }
}

export function notificationWriter(transport: LegalStdioTransport) {
  return (kind: 'notification' | 'stream-event', name: string, data: Record<string, unknown>) => transport.emit(kind, name, data)
}

export type EventSink = ReturnType<typeof notificationWriter>
