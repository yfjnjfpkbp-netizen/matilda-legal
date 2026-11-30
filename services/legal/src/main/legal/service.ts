import { WorkspaceHistory } from './file-persistence'
import { importLegalDocument } from './document-import'
import { LegalCoordinator, type LegalTurn } from './execution'
import { LegalMatildaCredentials } from './matilda-auth'
import { LegalUpdatesScheduler } from './updates'
import type { HostBridge } from '../../service/host-bridge'
import type { LegalConnection, LegalRequest, LegalUpdatesRequest } from '../../shared/legal/types'

export interface LegalServiceAdapters {
  history: WorkspaceHistory
  credentials?: LegalMatildaCredentials
  coordinator?: LegalCoordinator
  emit: (kind: 'notification' | 'stream-event', name: string, data: Record<string, unknown>) => void
}

type ObjectParams = Record<string, unknown>
type Command = Exclude<LegalRequest, { type: 'document.read' }>

const COMMANDS = new Set(['project.create', 'project.update', 'chat.create', 'chat.update', 'chat.move', 'draft.set', 'message.append', 'document.add', 'document.remove', 'agent.save', 'agent.duplicate', 'skill.save', 'project.skills', 'tasks.save', 'jev.save', 'watchlist.save', 'alert.add', 'delivery.save', 'updates.preferences.set', 'connection.save'])

function object(value: unknown): ObjectParams {
  if (!value || typeof value !== 'object' || Array.isArray(value)) throw new Error('Expected a parameter object')
  return value as ObjectParams
}

function text(value: unknown, label: string, max = 256): string {
  if (typeof value !== 'string' || !value.trim() || value.length > max) throw new Error(`Invalid ${label}`)
  return value
}

function updatesRequest(value: unknown): LegalUpdatesRequest {
  const params = object(value)
  const workspaceId = text(params.workspaceId, 'legal-updates workspace')
  const watchlistId = params.watchlistId === undefined ? undefined : text(params.watchlistId, 'watchlist')
  return { workspaceId, watchlistId }
}

export function sanitiseAuthEvent(event: unknown): { state: 'awaiting_user' | 'exchanging' | 'authenticated' | 'error' } | null {
  if (!event || typeof event !== 'object') return null
  const candidate = event as { type?: unknown; status?: unknown }
  if (candidate.type === 'authorize_url' || candidate.type === 'user_code') return { state: 'awaiting_user' }
  if (candidate.type !== 'state' || typeof candidate.status !== 'string') return null
  if (candidate.status === 'awaiting_user' || candidate.status === 'exchanging' || candidate.status === 'authenticated' || candidate.status === 'error') return { state: candidate.status }
  return null
}

export class LegalService {
  private readonly history: WorkspaceHistory
  private readonly credentials: LegalMatildaCredentials
  private readonly coordinator: LegalCoordinator
  private updates: LegalUpdatesScheduler | undefined
  private readonly activeRuns = new Map<string, string>()

  constructor(host: HostBridge, private readonly adapters: LegalServiceAdapters) {
    this.history = adapters.history
    this.credentials = adapters.credentials ?? new LegalMatildaCredentials(host)
    this.coordinator = adapters.coordinator ?? new LegalCoordinator(this.history, this.credentials, {
      onRunEvent: (event) => this.adapters.emit('stream-event', `run.${event.type}`, { ...event }),
    })
  }

  async dispatch(method: string, rawParams: unknown): Promise<unknown> {
    switch (method) {
      case 'workspace.snapshot': return this.history.snapshot(text(object(rawParams).workspaceId, 'workspace'))
      case 'workspace.fullState': return this.history.fullState()
      case 'workspace.apply': return this.apply(rawParams)
      case 'document.read': return this.readDocument(rawParams)
      case 'document.import': return this.importDocument(rawParams)
      case 'agent.execute': return this.execute(rawParams)
      case 'agent.resume': return this.resume(rawParams)
      case 'agent.stop': return this.stop(rawParams)
      case 'auth.restore': return this.restore(rawParams)
      case 'auth.signIn': return this.signIn(rawParams)
      case 'auth.logout': return this.logout(rawParams)
      case 'updates.start': return this.startUpdates(rawParams)
      case 'updates.check': return this.checkUpdates(rawParams)
      case 'updates.stop': this.updates?.stop(); return { running: false }
      case 'updates.digest': return this.updatesRuntime().digest(updatesRequest(rawParams))
      case 'updates.recover': return this.recoverUpdates(rawParams)
      case 'updates.test': return this.testUpdate(rawParams)
      case 'updates.preview': return this.previewUpdates(rawParams)
      default: throw new Error(`Unknown legal service method: ${method}`)
    }
  }

  stopAll(): void {
    this.updates?.stop()
    for (const chatId of this.activeRuns.values()) this.coordinator.stop(chatId)
    this.activeRuns.clear()
  }

  private async apply(raw: unknown): Promise<unknown> {
    const request = object(raw) as unknown as Command
    if (typeof request.workspaceId !== 'string' || !request.workspaceId || !COMMANDS.has(request.type)) throw new Error('Unknown or unscoped legal command')
    const result = await this.history.apply(request)
    this.changed(request.workspaceId, request.type === 'watchlist.save' ? 'watchlist' : request.type === 'updates.preferences.set' ? 'notification-preferences' : 'workspace')
    if (this.updates && (request.type === 'watchlist.save' || request.type === 'updates.preferences.set')) this.updates.reconfigure()
    return result
  }

  private readDocument(raw: unknown): unknown {
    const params = object(raw)
    return this.history.withStore((store) => store.document(
      text(params.workspaceId, 'workspace'), text(params.documentId, 'document'),
      params.projectId === null ? null : text(params.projectId, 'project'),
      params.chatId === undefined ? undefined : text(params.chatId, 'chat'),
    ))
  }

  private async importDocument(raw: unknown): Promise<unknown> {
    const params = object(raw)
    if (typeof params.bytesBase64 !== 'string' || !/^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/.test(params.bytesBase64)) throw new Error('Document bytes must be canonical base64')
    const document = await importLegalDocument({
      workspaceId: text(params.workspaceId, 'workspace'),
      projectId: params.projectId === null ? null : text(params.projectId, 'project'),
      chatId: params.chatId === undefined ? undefined : text(params.chatId, 'chat'),
      name: text(params.name, 'document name'),
      bytes: new Uint8Array(Buffer.from(params.bytesBase64, 'base64')),
      version: params.version === undefined ? undefined : text(params.version, 'document version', 80),
    })
    await this.history.apply({ type: 'document.add', workspaceId: document.workspaceId, document })
    this.changed(document.workspaceId, 'document')
    return document
  }

  private async execute(raw: unknown): Promise<unknown> {
    const params = object(raw)
    const runId = this.runId(params.runId)
    if (!['single', 'auto'].includes(String(params.teamMode)) || typeof params.useJev !== 'boolean') throw new Error('Invalid team route or Jev selection')
    const turn: LegalTurn = {
      workspaceId: text(params.workspaceId, 'workspace'), chatId: text(params.chatId, 'chat'),
      input: text(params.input, 'turn input', 1_000_000), agentId: text(params.agentId, 'agent'),
      teamMode: params.teamMode as 'single' | 'auto', useJev: params.useJev,
      responseMode: params.responseMode as LegalTurn['responseMode'], jurisdictions: Array.isArray(params.jurisdictions) ? params.jurisdictions.filter((item): item is string => typeof item === 'string').slice(0, 32) : undefined,
      runId,
    }
    if (turn.responseMode !== undefined && !['auto', 'instant', 'deep'].includes(turn.responseMode)) throw new Error('Invalid response mode')
    return this.trackRun(runId, turn.chatId, turn.workspaceId, 'execute', () => this.coordinator.execute(turn))
  }

  private async resume(raw: unknown): Promise<unknown> {
    const params = object(raw)
    const runId = this.runId(params.runId)
    const workspaceId = text(params.workspaceId, 'workspace')
    const chatId = text(params.chatId, 'chat')
    const messageId = text(params.messageId, 'message')
    return this.trackRun(runId, chatId, workspaceId, 'resume', () => this.coordinator.resume(workspaceId, chatId, messageId, runId))
  }

  private stop(raw: unknown): { stopped: boolean } {
    const runId = this.runId(object(raw).runId)
    const chatId = this.activeRuns.get(runId)
    if (!chatId) return { stopped: false }
    this.coordinator.stop(chatId)
    this.adapters.emit('stream-event', 'run.stop.requested', { runId, chatId })
    return { stopped: true }
  }

  private async trackRun(runId: string, chatId: string, workspaceId: string, operation: 'execute' | 'resume', work: () => Promise<{ messageId: string; status: string }>): Promise<unknown> {
    if (this.activeRuns.has(runId)) throw new Error('Run identifier is already active')
    this.activeRuns.set(runId, chatId)
    this.adapters.emit('stream-event', 'run.started', { runId, chatId, workspaceId, operation })
    try {
      const result = await work()
      this.changed(workspaceId, 'run')
      this.adapters.emit('stream-event', 'run.finished', { runId, chatId, workspaceId, messageId: result.messageId, status: result.status })
      return { ...result, runId, mode: 'native-service' }
    } catch (error) {
      this.adapters.emit('stream-event', 'run.finished', { runId, chatId, workspaceId, status: 'failed' })
      throw error
    } finally {
      if (this.activeRuns.get(runId) === chatId) this.activeRuns.delete(runId)
    }
  }

  private runId(value: unknown): string {
    if (typeof value !== 'string' || !/^[A-Za-z0-9._:-]{1,160}$/.test(value)) throw new Error('An explicit safe run identifier is required')
    return value
  }

  private legalConnection(workspaceId: string, status: LegalConnection['status']): LegalConnection {
    const id = `matilda-legal-${workspaceId}`
    const existing = this.history.snapshot(workspaceId).connections.find((connection) => connection.id === id)
    return { id, displayName: 'Matilda Agent and official Jev', provider: 'matilda', status, workspaceId, workspaceOrTenant: 'Legal workspace SDK session; no user profile imported', notificationPermission: existing?.notificationPermission ?? false, readMessagesPermission: false, scopes: ['openid', 'offline_access'], capabilities: ['agent-runner', 'optional-system-one'] }
  }

  private async restore(raw: unknown): Promise<unknown> {
    const workspaceId = text(object(raw).workspaceId, 'workspace')
    const runner = await this.credentials.restore(workspaceId)
    const connection = this.legalConnection(workspaceId, runner ? 'connected' : 'disconnected')
    await this.history.apply({ type: 'connection.save', workspaceId, connection })
    this.changed(workspaceId, 'auth')
    return { state: connection.status, restored: Boolean(runner) }
  }

  private async signIn(raw: unknown): Promise<unknown> {
    const workspaceId = text(object(raw).workspaceId, 'workspace')
    this.adapters.emit('notification', 'auth.authority', { workspaceId, state: 'starting' })
    await this.credentials.signIn(workspaceId, (event) => {
      const safe = sanitiseAuthEvent(event)
      if (safe) this.adapters.emit('notification', 'auth.authority', { workspaceId, ...safe })
    })
    const connection = this.legalConnection(workspaceId, 'connected')
    await this.history.apply({ type: 'connection.save', workspaceId, connection })
    this.changed(workspaceId, 'auth')
    return { state: connection.status, label: 'Agent Runner restored; official Jev is assessed separately per run' }
  }

  private async logout(raw: unknown): Promise<unknown> {
    const workspaceId = text(object(raw).workspaceId, 'workspace')
    await this.credentials.disconnect(workspaceId)
    const connection = this.legalConnection(workspaceId, 'disconnected')
    await this.history.apply({ type: 'connection.save', workspaceId, connection })
    this.changed(workspaceId, 'auth')
    return { state: connection.status }
  }

  private updatesRuntime(): LegalUpdatesScheduler {
    this.updates ??= new LegalUpdatesScheduler(this.history, { onChange: () => this.adapters.emit('notification', 'updates.changed', {}) })
    return this.updates
  }

  private startUpdates(raw: unknown): { running: boolean; scheduled: boolean } {
    const workspaceId = text(object(raw).workspaceId, 'workspace')
    const scheduler = this.updatesRuntime()
    scheduler.start()
    return { running: true, scheduled: LegalUpdatesScheduler.requiresScheduling(this.history.snapshot(workspaceId)) }
  }

  private async checkUpdates(raw: unknown): Promise<unknown> {
    const request = updatesRequest(raw)
    const result = await this.updatesRuntime().check(request)
    this.changed(request.workspaceId, 'updates')
    return result
  }

  private async recoverUpdates(raw: unknown): Promise<unknown> {
    const request = updatesRequest(raw)
    const result = await this.updatesRuntime().recoverQueue(request)
    this.changed(request.workspaceId, 'updates')
    return result
  }

  private async testUpdate(raw: unknown): Promise<unknown> {
    const request = updatesRequest(raw)
    if (!request.watchlistId) throw new Error('An owned watchlist is required for an in-app feed test')
    const result = await this.updatesRuntime().testDelivery(request as LegalUpdatesRequest & { watchlistId: string })
    this.changed(request.workspaceId, 'updates')
    return result
  }

  private async previewUpdates(raw: unknown): Promise<unknown> {
    const request = updatesRequest(raw)
    const digest = await this.updatesRuntime().digest(request)
    return { workspaceId: request.workspaceId, previewOnly: true, liveResearch: false, notificationPreferences: this.history.snapshot(request.workspaceId).updatePreferences, digest }
  }

  private changed(workspaceId: string, reason: string): void {
    this.adapters.emit('notification', 'workspace.changed', { workspaceId, reason })
  }
}
