import { createHash, randomUUID } from 'node:crypto'
import { openPublicSource, PublicSourcePermission, type PublicSourceScope } from './public-source'
import type { WorkspaceHistory } from './file-persistence'
import { dueAlertDeliveries } from '../../shared/legal/store'
import type {
  Citation, DeliveryRecord, LegalAlert, LegalUpdateRunResult, LegalUpdatesDigest,
  LegalUpdatesRequest, LegalUpdateSourceResult, LegalUpdateWatchlistResult,
  LegalWatchlist, LegalWatchSource, LegalWorkspaceSnapshot,
} from '../../shared/legal/types'

const FEED_TARGET = 'Legal Updates feed'
const IMMEDIATE_INTERVAL_MS = 15 * 60_000

type SourceReadResult = Awaited<ReturnType<typeof openPublicSource>>
type Command = Exclude<import('../../shared/legal/types').LegalRequest, { type: 'document.read' }>

interface Candidate {
  alert: LegalAlert
  watchlistIds: Set<string>
}

export interface LegalUpdatesAdapters {
  readSource?: (url: string, scope: PublicSourceScope) => Promise<SourceReadResult>
  now?: () => string
  onChange?: () => void
  maxOpeningsPerRun?: number
  maxDeliveriesPerRun?: number
  maxAttempts?: number
  retryBaseMs?: number
}

function hash(value: string): string {
  return createHash('sha256').update(value).digest('hex')
}

function normalisedExcerpt(value: string): string {
  return value.replace(/\s+/g, ' ').trim()
}

function errorMessage(error: unknown): string {
  return error instanceof Error ? error.message : 'Source could not be opened'
}

function permissionFailure(error: unknown): boolean {
  return /permission|grant|credentials|public sources require|local, private|mapped-IP|destination/i.test(errorMessage(error))
}

function sourceStatus(payload: Record<string, unknown>): 'available' | 'unavailable' | 'permission-denied' {
  if (payload.status === 'permission-denied' || payload.status === 'permission-denied-or-failed') return 'permission-denied'
  return 'unavailable'
}

/** Deliberately narrow labels: only newly added text on an official source can qualify. */
function eventLabels(source: LegalWatchSource, previous: string, current: string): Array<Pick<LegalAlert, 'kind' | 'statusLabel' | 'effectiveText'>> {
  if (source.kind !== 'official') return [{ kind: 'source-change', statusLabel: 'unverified', effectiveText: 'Unverified source change; no enactment, commencement or current-law status inferred.' }]
  const patterns: Array<{ kind: string; statusLabel: LegalAlert['statusLabel']; expression: RegExp }> = [
    { kind: 'commencement', statusLabel: 'commencement', expression: /\b(?:commenc(?:es|ed) (?:on |from )?|came into force on |comes into force on |takes effect on )[^.!?\n]{0,160}[.!?]?/gi },
    { kind: 'enactment', statusLabel: 'binding', expression: /\b(?:received royal assent on |assented to(?: on)? |act [^.!?\n]{0,100} was enacted on )[^.!?\n]{0,160}[.!?]?/gi },
    { kind: 'correction', statusLabel: 'correction', expression: /\b(?:correction|corrigendum|erratum)\b[^.!?\n]{0,180}[.!?]?/gi },
  ]
  const labels: Array<Pick<LegalAlert, 'kind' | 'statusLabel' | 'effectiveText'>> = []
  for (const pattern of patterns) {
    const matches = [...current.matchAll(pattern.expression)]
    const added = matches.find((match) => match[0].trim().length >= 12 && !previous.includes(match[0].trim()))
    if (added) {
      const index = added.index ?? 0
      const sentenceStart = Math.max(current.lastIndexOf('.', Math.max(0, index - 1)), current.lastIndexOf('\n', Math.max(0, index - 1))) + 1
      const evidence = normalisedExcerpt(current.slice(sentenceStart, index + added[0].length))
      labels.push({ kind: pattern.kind, statusLabel: pattern.statusLabel, effectiveText: `Newly retrieved official-source wording: “${evidence}”. This does not establish the instrument's current force as a whole.` })
    }
  }
  return labels.length ? labels : [{ kind: 'source-change', statusLabel: 'unverified', effectiveText: 'Unverified source extract change; no enactment, commencement or current-law status inferred.' }]
}

function feedAllowed(snapshot: LegalWorkspaceSnapshot, watchlist: LegalWatchlist, destinationId?: string): boolean {
  if (!watchlist.enabled || !snapshot.updatePreferences?.some((item) => item.workspaceId === watchlist.workspaceId && item.inAppNotifications)) return false
  return watchlist.destinations.some((destination) => destination.kind === 'in-app' && destination.target === FEED_TARGET && (destinationId === undefined || destination.id === destinationId))
}

function eligibleWatchlist(snapshot: LegalWorkspaceSnapshot, watchlist: LegalWatchlist): boolean {
  return feedAllowed(snapshot, watchlist) && watchlist.sources.length > 0
}

function localParts(date: Date, timeZone: string) {
  const parts = new Intl.DateTimeFormat('en-AU', { timeZone, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).formatToParts(date)
  const values = Object.fromEntries(parts.map((part) => [part.type, part.value]))
  return { year: Number(values.year), month: Number(values.month), day: Number(values.day), hour: Number(values.hour), minute: Number(values.minute) }
}

function zonedCandidate(local: { year: number; month: number; day: number }, hour: number, minute: number, timeZone: string): number {
  const targetAsUtc = Date.UTC(local.year, local.month - 1, local.day, hour, minute)
  let candidate = targetAsUtc
  for (let pass = 0; pass < 2; pass += 1) {
    const actual = localParts(new Date(candidate), timeZone)
    const actualAsUtc = Date.UTC(actual.year, actual.month - 1, actual.day, actual.hour, actual.minute)
    candidate += targetAsUtc - actualAsUtc
  }
  return candidate
}

function nextCheckAt(watchlist: LegalWatchlist, after: Date): number | null {
  try {
    if (watchlist.frequency === 'immediate') return after.getTime() + IMMEDIATE_INTERVAL_MS
    const time = /^(\d{2}):(\d{2})$/.exec(watchlist.sendTime)
    if (!time || Number(time[1]) > 23 || Number(time[2]) > 59) return null
    const now = localParts(after, watchlist.timeZone)
    const limit = watchlist.frequency === 'daily' ? 2 : 8
    const candidates: number[] = []
    for (let offset = 0; offset < limit; offset += 1) {
      const date = new Date(Date.UTC(now.year, now.month - 1, now.day + offset))
      if (watchlist.frequency === 'weekly' && date.getUTCDay() !== watchlist.weekday) continue
      const local = { year: date.getUTCFullYear(), month: date.getUTCMonth() + 1, day: date.getUTCDate() }
      const candidate = zonedCandidate(local, Number(time[1]), Number(time[2]), watchlist.timeZone)
      if (candidate > after.getTime() + 1000) candidates.push(candidate)
    }
    return candidates.length ? Math.min(...candidates) : null
  } catch {
    return null
  }
}

export class LegalUpdatesScheduler {
  private readonly readSource: NonNullable<LegalUpdatesAdapters['readSource']>
  private readonly now: NonNullable<LegalUpdatesAdapters['now']>
  private readonly maxOpenings: number
  private readonly maxDeliveries: number
  private readonly maxAttempts: number
  private readonly retryBaseMs: number
  private readonly changed?: () => void
  private readonly timers = new Map<string, ReturnType<typeof setTimeout>>()
  private readonly serial = new Map<string, Promise<unknown>>()

  constructor(private readonly history: WorkspaceHistory, adapters: LegalUpdatesAdapters = {}) {
    this.readSource = adapters.readSource ?? ((url, scope) => openPublicSource(url, fetch, undefined, scope))
    this.now = adapters.now ?? (() => new Date().toISOString())
    this.maxOpenings = Math.max(1, Math.min(64, adapters.maxOpeningsPerRun ?? 8))
    this.maxDeliveries = Math.max(1, Math.min(64, adapters.maxDeliveriesPerRun ?? 16))
    this.maxAttempts = Math.max(1, Math.min(5, adapters.maxAttempts ?? 3))
    this.retryBaseMs = Math.max(0, Math.min(3_600_000, adapters.retryBaseMs ?? 60_000))
    this.changed = adapters.onChange
  }

  static requiresScheduling(snapshot: LegalWorkspaceSnapshot): boolean {
    return snapshot.watchlists.some((watchlist) => eligibleWatchlist(snapshot, watchlist) && nextCheckAt(watchlist, new Date()) !== null)
  }

  start(): void {
    this.reconfigure()
  }

  stop(): void {
    for (const timer of this.timers.values()) clearTimeout(timer)
    this.timers.clear()
  }

  reconfigure(): void {
    this.stop()
    const snapshot = this.history.fullState()
    for (const watchlist of snapshot.watchlists.filter((item) => eligibleWatchlist(snapshot, item))) {
      const next = nextCheckAt(watchlist, new Date(this.now()))
      if (next === null) continue
      const key = `${watchlist.workspaceId}:${watchlist.id}`
      const timer = setTimeout(() => {
        this.timers.delete(key)
        void this.check({ workspaceId: watchlist.workspaceId, watchlistId: watchlist.id }).then(() => this.changed?.()).catch(() => this.changed?.()).finally(() => {
          if (eligibleWatchlist(this.history.fullState(), watchlist)) this.reconfigure()
        })
      }, Math.max(1000, next - Date.now()))
      timer.unref?.()
      this.timers.set(key, timer)
    }
  }

  private async exclusive<T>(workspaceId: string, operation: () => Promise<T>): Promise<T> {
    const previous = this.serial.get(workspaceId) ?? Promise.resolve()
    const result = previous.then(operation, operation)
    const tracked = result.then(() => undefined, () => undefined)
    this.serial.set(workspaceId, tracked)
    try { return await result }
    finally { if (this.serial.get(workspaceId) === tracked) this.serial.delete(workspaceId) }
  }

  private selectedWatchlists(request: LegalUpdatesRequest): LegalWatchlist[] {
    if (!request || typeof request.workspaceId !== 'string' || !request.workspaceId || (request.watchlistId !== undefined && (typeof request.watchlistId !== 'string' || !request.watchlistId))) throw new Error('Invalid legal-updates workspace or watchlist')
    const snapshot = this.history.snapshot(request.workspaceId)
    if (!request.watchlistId) return snapshot.watchlists
    const selected = snapshot.watchlists.find((watchlist) => watchlist.id === request.watchlistId && watchlist.workspaceId === request.workspaceId)
    if (!selected) throw new Error('Watchlist unavailable in this workspace')
    return [selected]
  }

  async digest(request: LegalUpdatesRequest): Promise<LegalUpdatesDigest> {
    const watchlists = this.selectedWatchlists(request)
    const ids = new Set(watchlists.map((watchlist) => watchlist.id))
    return {
      workspaceId: request.workspaceId,
      watchlistIds: [...ids],
      alerts: this.history.snapshot(request.workspaceId).alerts.filter((alert) => alert.watchlistIds.some((id) => ids.has(id))),
      generatedAt: this.now(),
      basis: 'stored-feed-and-checkpoints-no-live-research',
    }
  }

  async check(request: LegalUpdatesRequest): Promise<LegalUpdateRunResult> {
    return this.exclusive(request.workspaceId, async () => {
      const result = await this.checkInternal(request)
      result.deliveries = await this.recoverInternal(request)
      return result
    })
  }

  private failure(watchlist: LegalWatchlist, source: LegalWatchSource, attemptedAt: string, status: 'unavailable' | 'permission-denied', message: string): void {
    source.lastAttemptAt = attemptedAt
    source.status = status
    source.lastCoverage = status
    source.lastError = message
    // Successful timestamp, source version/date, excerpt and fingerprint deliberately remain unchanged.
  }

  private async checkInternal(request: LegalUpdatesRequest): Promise<LegalUpdateRunResult> {
    const original = this.history.snapshot(request.workspaceId)
    const watchlists = this.selectedWatchlists(request).map((watchlist) => structuredClone(watchlist))
    const result: LegalUpdateRunResult = { workspaceId: request.workspaceId, watchlists: [], createdAlerts: [], deliveries: [] }
    const updates = new Map<string, LegalWatchlist>()
    const candidates = new Map<string, Candidate>()
    const opened = new Map<string, Promise<{ url: string; payload: Record<string, unknown>; excerpt: string; citation?: Citation; error?: string }>>()
    let remaining = this.maxOpenings

    for (const watchlist of watchlists) {
      const watchResult: LegalUpdateWatchlistResult = { watchlistId: watchlist.id, status: 'completed', sources: [] }
      result.watchlists.push(watchResult)
      if (!watchlist.enabled) {
        watchResult.status = 'paused'
        watchResult.message = 'Watchlist is paused; no source was opened and nothing was delivered.'
        continue
      }
      if (!feedAllowed(original, watchlist)) {
        const onlyExternal = watchlist.destinations.length > 0 && watchlist.destinations.every((destination) => destination.kind !== 'in-app')
        watchResult.status = onlyExternal ? 'unavailable' : 'permission-denied'
        watchResult.message = onlyExternal ? 'No real email, Slack or Teams provider is configured; no source was opened or delivery simulated.' : 'Enable this workspace’s exact Legal Updates feed destination and in-app notification permission first.'
        continue
      }
      updates.set(watchlist.id, watchlist)
      const attemptedAt = this.now()
      for (const source of watchlist.sources) {
        const sourceResult: LegalUpdateSourceResult = { watchlistId: watchlist.id, sourceId: source.id, url: source.url, status: 'unchanged' }
        watchResult.sources.push(sourceResult)
        if (remaining <= 0) {
          sourceResult.status = 'budget-exhausted'
          sourceResult.error = 'The bounded check opening budget is exhausted; this source was not checked.'
          watchResult.status = 'partial'
          continue
        }
        let parsedUrl: URL
        try {
          parsedUrl = new PublicSourcePermission({ privateDocuments: false, allowedUrls: [source.url], hosts: [new URL(source.url).hostname] }).assert(source.url)
        } catch (error) {
          const message = errorMessage(error)
          this.failure(watchlist, source, attemptedAt, 'permission-denied', message)
          sourceResult.status = 'permission-denied'
          sourceResult.error = message
          watchResult.status = 'partial'
          continue
        }
        const canonicalUrl = parsedUrl.toString()
        let read = opened.get(canonicalUrl)
        if (!read) {
          remaining -= 1
          const scope: PublicSourceScope = { privateDocuments: false, allowedUrls: [canonicalUrl], hosts: [parsedUrl.hostname] }
          read = (async () => {
            try {
              const response = await this.readSource(canonicalUrl, scope)
              const payload = JSON.parse(response.text) as Record<string, unknown>
              const excerpt = typeof payload.supportingText === 'string' ? payload.supportingText : response.citation?.excerpt
              if (response.error || !excerpt || !['fetched', 'partial'].includes(String(payload.status))) throw new Error(response.error ?? 'No actually retrieved source extract was available')
              return { url: response.citation?.url ?? canonicalUrl, payload, excerpt, citation: response.citation }
            } catch (error) {
              const payload: Record<string, unknown> = {}
              return { url: canonicalUrl, payload, excerpt: '', error: errorMessage(error), citation: undefined }
            }
          })()
          opened.set(canonicalUrl, read)
        }
        const response = await read
        if (response.error || !normalisedExcerpt(response.excerpt)) {
          const message = response.error ?? 'Source returned no usable extract'
          const permissionDenied = response.payload.status !== undefined ? sourceStatus(response.payload) === 'permission-denied' : permissionFailure(message)
          const status = permissionDenied ? 'permission-denied' : 'unavailable'
          this.failure(watchlist, source, attemptedAt, status, message)
          sourceResult.status = status
          sourceResult.error = message
          watchResult.status = 'partial'
          continue
        }
        const retrievedAt = typeof response.payload.retrievedAt === 'string' ? response.payload.retrievedAt : attemptedAt
        const excerpt = normalisedExcerpt(response.excerpt)
        const fingerprint = hash(excerpt)
        const previous = source.excerpt ?? ''
        const previousFingerprint = source.excerptFingerprint
        source.lastAttemptAt = attemptedAt
        source.lastCheckedAt = retrievedAt
        source.lastSuccessfulAt = retrievedAt
        source.retrievedVersionOrDate = response.citation?.versionOrDate ?? `Retrieved ${retrievedAt}`
        source.excerpt = excerpt
        source.excerptFingerprint = fingerprint
        source.lastError = undefined
        source.lastCoverage = response.payload.truncated === true || response.payload.status === 'partial' ? 'partial' : 'complete'
        source.status = source.lastCoverage === 'partial' ? 'partial' : 'retrieved'
        sourceResult.retrievedAt = retrievedAt
        if (!previousFingerprint) {
          sourceResult.status = 'baseline'
          continue
        }
        if (previousFingerprint === fingerprint) {
          sourceResult.status = 'unchanged'
          continue
        }
        sourceResult.status = 'changed'
        const citation: Citation = response.citation ?? { id: hash(canonicalUrl).slice(0, 24), title: source.label, url: response.url, excerpt, versionOrDate: `Retrieved ${retrievedAt}` }
        for (const label of eventLabels(source, previous, excerpt)) {
          const eventKey = `source-${hash(`${canonicalUrl}\0${previousFingerprint}\0${fingerprint}\0${label.kind}`)}`
          const existing = candidates.get(eventKey) ?? {
            watchlistIds: new Set<string>(),
            alert: {
              id: `update-${hash(eventKey).slice(0, 24)}`, workspaceId: request.workspaceId, watchlistIds: [], eventKey,
              kind: label.kind, statusLabel: label.statusLabel,
              title: label.kind === 'source-change' ? `Source extract changed: ${source.label}` : `Official source added ${label.kind} wording: ${source.label}`,
              body: 'A subsequent bounded public-source read materially changed the saved extract. This durable feed item records that change only; it is not a whole-instrument current-law review.',
              effectiveText: label.effectiveText,
              matchReason: `Enabled watchlist source ${source.id}; previous and current retrieved extracts differ.`,
              citation: { ...citation, excerpt }, affectedProvisions: [], createdAt: retrievedAt,
            },
          }
          existing.watchlistIds.add(watchlist.id)
          candidates.set(eventKey, existing)
        }
      }
      if (watchResult.sources.some((source) => ['unavailable', 'permission-denied', 'budget-exhausted'].includes(source.status))) watchResult.status = 'partial'
    }

    const projected = structuredClone(original)
    projected.watchlists = projected.watchlists.map((watchlist) => updates.get(watchlist.id) ?? watchlist)
    const commands: Command[] = [...updates.values()].map((watchlist): Command => ({ type: 'watchlist.save', workspaceId: request.workspaceId, watchlist }))
    const created: LegalAlert[] = []
    for (const candidate of candidates.values()) {
      candidate.alert.watchlistIds = [...candidate.watchlistIds]
      if (original.alerts.some((alert) => alert.eventKey === candidate.alert.eventKey)) continue
      created.push(candidate.alert)
      projected.alerts.push(candidate.alert)
      commands.push({ type: 'alert.add', workspaceId: request.workspaceId, alert: candidate.alert })
    }
    for (const alert of created) {
      for (const due of dueAlertDeliveries(projected, alert)) {
        const watchlist = projected.watchlists.find((item) => item.id === due.watchlistId)!
        const destination = watchlist.destinations.find((item) => item.id === due.destinationId)!
        const allowed = destination.kind === 'in-app' && feedAllowed(projected, watchlist, destination.id)
        commands.push({ type: 'delivery.save', workspaceId: request.workspaceId, delivery: {
          id: this.deliveryId(alert.id, due.watchlistId, due.destinationId), workspaceId: request.workspaceId,
          alertId: alert.id, ...due, status: allowed ? 'queued' : destination.kind === 'in-app' ? 'permission-denied' : 'unavailable', attempts: 0,
          error: allowed ? undefined : destination.kind === 'in-app' ? 'Exact in-app destination or workspace notification permission is not enabled.' : `No real ${destination.kind} provider adapter is configured; nothing was sent.`,
          updatedAt: this.now(),
        } })
      }
    }
    if (commands.length) await this.history.applyBatch(commands)
    result.createdAlerts = created
    return result
  }

  private deliveryId(alertId: string, watchlistId: string, destinationId: string): string {
    return `delivery-${hash(`${alertId}:${watchlistId}:${destinationId}`).slice(0, 24)}`
  }

  async recoverQueue(request: LegalUpdatesRequest): Promise<LegalUpdateRunResult> {
    return this.exclusive(request.workspaceId, async () => ({ workspaceId: request.workspaceId, watchlists: [], createdAlerts: [], deliveries: await this.recoverInternal(request) }))
  }

  private async recoverInternal(request: LegalUpdatesRequest): Promise<DeliveryRecord[]> {
    this.selectedWatchlists(request)
    let snapshot = this.history.snapshot(request.workspaceId)
    const selected = request.watchlistId
    const dueCommands: Command[] = []
    for (const alert of snapshot.alerts) {
      for (const due of dueAlertDeliveries(snapshot, alert)) {
        if (selected && due.watchlistId !== selected) continue
        // Never reconstruct an existing terminal/retrying record as a fresh attempt.
        if (snapshot.deliveries.some((delivery) => delivery.alertId === alert.id && delivery.watchlistId === due.watchlistId && delivery.destinationId === due.destinationId)) continue
        const watchlist = snapshot.watchlists.find((item) => item.id === due.watchlistId)!
        const destination = watchlist.destinations.find((item) => item.id === due.destinationId)!
        const allowed = destination.kind === 'in-app' && feedAllowed(snapshot, watchlist, destination.id)
        dueCommands.push({ type: 'delivery.save', workspaceId: request.workspaceId, delivery: {
          id: this.deliveryId(alert.id, due.watchlistId, due.destinationId), workspaceId: request.workspaceId,
          alertId: alert.id, ...due, status: allowed ? 'queued' : destination.kind === 'in-app' ? 'permission-denied' : 'unavailable', attempts: 0,
          error: allowed ? undefined : destination.kind === 'in-app' ? 'Exact in-app destination or workspace notification permission is not enabled.' : `No real ${destination.kind} provider adapter is configured; nothing was sent.`,
          updatedAt: this.now(),
        } })
        if (dueCommands.length >= this.maxDeliveries) break
      }
      if (dueCommands.length >= this.maxDeliveries) break
    }
    if (dueCommands.length) {
      await this.history.applyBatch(dueCommands)
      snapshot = this.history.snapshot(request.workspaceId)
    }
    const retryable = snapshot.deliveries.filter((delivery) => (!selected || delivery.watchlistId === selected) && (delivery.status === 'queued' || (delivery.status === 'failed' && delivery.attempts < this.maxAttempts))).slice(0, this.maxDeliveries)
    const outcomes: DeliveryRecord[] = []
    for (const queued of retryable) {
      let record = queued
      const now = Date.parse(this.now())
      if (record.nextAttemptAt && Number.isFinite(Date.parse(record.nextAttemptAt)) && Date.parse(record.nextAttemptAt) > now) { outcomes.push(record); continue }
      const current = this.history.snapshot(request.workspaceId)
      const watchlist = current.watchlists.find((item) => item.id === record.watchlistId)
      const destination = watchlist?.destinations.find((item) => item.id === record.destinationId)
      if (!watchlist?.enabled) { outcomes.push(record); continue }
      if (destination?.kind !== 'in-app') {
        record = { ...record, status: 'unavailable', error: `No real ${destination?.kind ?? 'configured'} provider adapter is available; no external delivery was attempted.`, nextAttemptAt: undefined, updatedAt: this.now() }
        await this.history.apply({ type: 'delivery.save', workspaceId: request.workspaceId, delivery: record })
        outcomes.push(record)
        continue
      }
      if (!feedAllowed(current, watchlist, destination.id)) {
        record = { ...record, status: 'permission-denied', error: 'Watchlist, exact feed destination or workspace in-app notification permission is off.', nextAttemptAt: undefined, updatedAt: this.now() }
        await this.history.apply({ type: 'delivery.save', workspaceId: request.workspaceId, delivery: record })
        outcomes.push(record)
        continue
      }
      record = { ...record, status: 'queued', error: undefined, nextAttemptAt: undefined, updatedAt: this.now() }
      await this.history.apply({ type: 'delivery.save', workspaceId: request.workspaceId, delivery: record })
      const attempts = record.attempts + 1
      try {
        const feed = this.history.snapshot(request.workspaceId).alerts.find((alert) => alert.id === record.alertId)
        if (!feed || !feed.watchlistIds.includes(watchlist.id)) throw new Error('Durable workspace feed event is unavailable; acceptance was not recorded')
        record = { ...record, status: 'provider-accepted', attempts, providerReference: `durable-legal-updates-feed:${feed.id}`, error: undefined, nextAttemptAt: undefined, updatedAt: this.now() }
        await this.history.apply({ type: 'delivery.save', workspaceId: request.workspaceId, delivery: record })
      } catch (error) {
        const retry = attempts < this.maxAttempts
        record = { ...record, status: 'failed', attempts, providerReference: undefined, error: `${errorMessage(error)}${retry ? '; retry is scheduled' : '; retry limit reached'}`, nextAttemptAt: retry ? new Date(now + this.retryBaseMs * 2 ** Math.max(0, attempts - 1)).toISOString() : undefined, updatedAt: this.now() }
        await this.history.apply({ type: 'delivery.save', workspaceId: request.workspaceId, delivery: record })
      }
      outcomes.push(record)
    }
    return outcomes
  }

  async testDelivery(request: LegalUpdatesRequest & { watchlistId: string }): Promise<LegalUpdateRunResult> {
    return this.exclusive(request.workspaceId, async () => {
      const [watchlist] = this.selectedWatchlists(request)
      const snapshot = this.history.snapshot(request.workspaceId)
      const result: LegalUpdateRunResult = { workspaceId: request.workspaceId, watchlists: [{ watchlistId: watchlist.id, status: 'completed', sources: [] }], createdAlerts: [], deliveries: [] }
      if (!watchlist.enabled || !feedAllowed(snapshot, watchlist)) {
        result.watchlists[0]!.status = watchlist.enabled ? 'permission-denied' : 'paused'
        result.watchlists[0]!.message = 'Test requires the enabled watchlist, exact in-app feed destination and workspace notification permission. No source or provider was called.'
        return result
      }
      const createdAt = this.now()
      const alert: LegalAlert = {
        id: `test-${randomUUID()}`, workspaceId: request.workspaceId, watchlistIds: [watchlist.id], eventKey: `test-${randomUUID()}`,
        kind: 'test', title: 'Test delivery — no legal update', body: 'Explicit user-triggered test only. No source was fetched and no legal change, commencement or provider send is claimed.',
        statusLabel: 'guidance', effectiveText: 'No legal event or commencement claim.', matchReason: 'Explicit test of the durable in-app feed queue.',
        citation: { id: 'local-test', title: 'Local test only', url: 'about:blank', excerpt: 'Not legal authority; no live research.' }, affectedProvisions: [], createdAt,
      }
      const due = dueAlertDeliveries({ ...snapshot, alerts: [...snapshot.alerts, alert] }, alert)
      const commands: Command[] = [{ type: 'alert.add', workspaceId: request.workspaceId, alert }]
      for (const destination of due) commands.push({ type: 'delivery.save', workspaceId: request.workspaceId, delivery: {
        id: this.deliveryId(alert.id, destination.watchlistId, destination.destinationId), workspaceId: request.workspaceId, alertId: alert.id, ...destination,
        status: destination.destinationId && feedAllowed(snapshot, watchlist, destination.destinationId) ? 'queued' : 'unavailable', attempts: 0, updatedAt: createdAt,
      } })
      await this.history.applyBatch(commands)
      result.createdAlerts = [alert]
      result.deliveries = await this.recoverInternal(request)
      return result
    })
  }
}
