import { closeSync, existsSync, fsyncSync, mkdirSync, openSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { LegalStore, materialiseLegalSnapshot } from '../../shared/legal/store'
import type { LegalRequest, LegalWorkspaceSnapshot } from '../../shared/legal/types'

export interface LegalWorkspaceFile {
  load(): LegalWorkspaceSnapshot
  save(snapshot: LegalWorkspaceSnapshot): void
}

export class JsonWorkspaceFile implements LegalWorkspaceFile {
  constructor(readonly path: string) {}

  load(): LegalWorkspaceSnapshot {
    if (!existsSync(this.path)) return materialiseLegalSnapshot()
    try {
      return materialiseLegalSnapshot(JSON.parse(readFileSync(this.path, 'utf8')))
    } catch (error) {
      throw new Error(`Legal workspace state could not be loaded safely: ${error instanceof Error ? error.message : 'unknown format'}`, { cause: error })
    }
  }

  save(snapshot: LegalWorkspaceSnapshot): void {
    const temporary = `${this.path}.${process.pid}.tmp`
    mkdirSync(dirname(this.path), { recursive: true, mode: 0o700 })
    const handle = openSync(temporary, 'wx', 0o600)
    try {
      writeFileSync(handle, `${JSON.stringify(snapshot, null, 2)}\n`)
      fsyncSync(handle)
    } finally {
      closeSync(handle)
    }
    try { renameSync(temporary, this.path) }
    finally { if (existsSync(temporary)) rmSync(temporary) }
  }
}

export class WorkspaceHistory {
  private pending = Promise.resolve()

  constructor(readonly file: JsonWorkspaceFile, private store = new LegalStore()) {
    this.store = new LegalStore(file.load())
  }

  snapshot(workspaceId: string): LegalWorkspaceSnapshot {
    return this.store.snapshot(workspaceId)
  }

  fullState(): LegalWorkspaceSnapshot {
    return this.store.fullState()
  }

  async apply(request: Exclude<LegalRequest, { type: 'document.read' }>): Promise<LegalWorkspaceSnapshot> {
    return this.enqueue(() => {
      const result = this.store.apply(request)
      this.file.save(this.store.fullState())
      return result as LegalWorkspaceSnapshot
    })
  }

  /** Apply a related checkpoint/event/queue batch without exposing a partial durable transition. */
  async applyBatch(requests: Array<Exclude<LegalRequest, { type: 'document.read' }>>): Promise<LegalWorkspaceSnapshot> {
    return this.enqueue(() => {
      const next = new LegalStore(this.store.fullState())
      let result = next.snapshot(requests[0]?.workspaceId ?? '')
      for (const request of requests) result = next.apply(request) as LegalWorkspaceSnapshot
      if (requests.length) {
        this.file.save(next.fullState())
        this.store = next
      }
      return result
    })
  }

  async enqueue<T>(operation: () => Promise<T> | T): Promise<T> {
    const result = this.pending.then(operation, operation)
    this.pending = result.then(() => undefined, () => undefined)
    return result
  }

  withStore<T>(operation: (store: LegalStore) => T): T {
    return operation(this.store)
  }
}

export function defaultLegalWorkspaceFile(configDirectory: string): JsonWorkspaceFile {
  return new JsonWorkspaceFile(join(configDirectory, 'legal-workspace', 'workspace-v1.json'))
}
