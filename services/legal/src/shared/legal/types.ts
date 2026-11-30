export type LegalTab = 'chats' | 'projects' | 'files' | 'skills' | 'agents' | 'updates' | 'connections'
export type ExecutionLocation = 'local-only' | 'matilda-hosted'
export type PrivacyMode = 'local-only' | 'cloud-enabled'

export interface LegalProject {
  id: string
  workspaceId: string
  name: string
  instructions: string
  description: string
  privacy: PrivacyMode
  skillIds: string[]
  archived: boolean
  createdAt: string
  updatedAt: string
}

export interface LegalMessage {
  id: string
  role: 'user' | 'assistant'
  text: string
  createdAt: string
  status: 'complete' | 'streaming' | 'partial' | 'failed' | 'stopped'
  citations?: Citation[]
  streamId?: string
  cursor?: string
  usage?: Record<string, number>
  actual?: 'local' | 'hosted' | 'simulated'
}

export interface Citation {
  id: string
  title: string
  url: string
  excerpt: string
  links?: string[]
  pinpoint?: string
  versionOrDate?: string
  documentId?: string
  page?: number
  clause?: string
}

export interface LegalChat {
  id: string
  workspaceId: string
  projectId: string | null
  title: string
  agentId: string
  teamMode: 'single' | 'auto'
  /** Last selected Maincode hosted turn depth; independent of base Matilda model routing. */
  responseMode?: 'auto' | 'instant' | 'deep'
  executionLocation: ExecutionLocation
  pinned: boolean
  archived: boolean
  draft: string
  createdAt: string
  updatedAt: string
  messages: LegalMessage[]
  retainedMessages: LegalMessage[]
}

export interface DocumentPage {
  number: number
  status: 'extracted' | 'unreadable' | 'missing'
  text: string
}

export interface LegalDocument {
  id: string
  workspaceId: string
  projectId: string | null
  scope: 'chat' | 'project' | 'general'
  chatId?: string
  name: string
  mime: string
  version: string
  sha256: string
  importedAt: string
  pages: DocumentPage[]
  clauses: string[]
  paragraphs?: string[]
  sourceLayout?: 'paragraphs'
  ocrStatus?: string
  missingAttachments: string[]
  readonly: true
}

export interface LegalAgent {
  id: string
  workspaceId: string | null
  name: string
  kind: 'general-chat' | 'general-research' | 'legal-research' | 'document-review' | 'temporary' | 'custom'
  instructions: string
  sources: string[]
  readOnlyTools: string[]
  allowedPublicUrls?: string[]
  fileIds: string[]
  skillIds: string[]
  answerStyle: string
  useJev: boolean
  temporary: boolean
  createdAt: string
  updatedAt: string
}

export interface LegalSkill {
  id: string
  name: string
  instructions: string
  imported: boolean
}

export interface TeamTask {
  workspaceId: string
  id: string
  chatId: string
  runId: string
  agentName: string
  purpose: string
  assignedDocumentIds: string[]
  status: 'queued' | 'working' | 'complete' | 'failed' | 'stopped' | 'skipped'
  progress: string
  findings?: string
  instructions?: string
  readOnlyTools?: string[]
  agentId?: string
  allowedPublicUrls?: string[]
  citations: Citation[]
  temporary: boolean
  startedAt: string
  finishedAt?: string
}

export interface JevRun {
  workspaceId: string
  id: string
  chatId: string
  agentId: string
  projectId: string | null
  status: 'off' | 'unverified' | 'permission-denied' | 'unavailable' | 'completed' | 'partial' | 'failed'
  model: string | null
  modelVersion?: string
  evaluatedDocumentIds: string[]
  assessedPageNumbers: number[]
  uncheckedPageNumbers: number[]
  results: Array<{ documentId: string; passageId: string; choice: string; excerpt: string }>
  actualUsage?: Record<string, number>
  requestedAt: string
}

export interface WatchDestination {
  id: string
  kind: 'in-app' | 'email' | 'slack' | 'teams'
  target: string
}

export interface LegalWatchSource {
  id: string
  label: string
  kind: 'official' | 'test'
  url: string
  status: string
  /** Last actually retrieved source; retained unchanged when a later attempt fails. */
  lastCheckedAt?: string
  lastSuccessfulAt?: string
  /** Every permitted attempt, including failed and unavailable attempts. */
  lastAttemptAt?: string
  retrievedVersionOrDate?: string
  excerpt?: string
  excerptFingerprint?: string
  lastError?: string
  lastCoverage?: 'complete' | 'partial' | 'unavailable' | 'permission-denied' | 'failed'
  coverage: string
}

export interface LegalWatchlist {
  id: string
  workspaceId: string
  name: string
  topics: string[]
  jurisdictions: string[]
  keywords: string[]
  authorities: string[]
  instruments: string[]
  eventTypes: string[]
  destinations: WatchDestination[]
  frequency: 'immediate' | 'daily' | 'weekly'
  timeZone: string
  sendTime: string
  weekday: number
  enabled: boolean
  sources: LegalWatchSource[]
}

export interface LegalAlert {
  id: string
  workspaceId: string
  watchlistIds: string[]
  eventKey: string
  kind: string
  title: string
  body: string
  statusLabel: 'proposal' | 'guidance' | 'binding' | 'commencement' | 'correction' | 'unverified'
  effectiveText: string
  matchReason: string
  citation: Citation
  previousVersionUrl?: string
  affectedProvisions: string[]
  createdAt: string
}

export type DeliveryStatus = 'queued' | 'provider-accepted' | 'failed' | 'uncertain' | 'permission-denied' | 'unavailable'

export interface DeliveryRecord {
  id: string
  workspaceId: string
  alertId: string
  watchlistId: string
  destinationId: string
  status: DeliveryStatus
  attempts: number
  providerReference?: string
  error?: string
  nextAttemptAt?: string
  updatedAt: string
}

export interface LegalUpdatePreference {
  workspaceId: string
  inAppNotifications: boolean
  updatedAt: string
}

export interface LegalUpdatesRequest {
  workspaceId: string
  watchlistId?: string
}

export type LegalUpdateWatchlistStatus = 'completed' | 'partial' | 'paused' | 'permission-denied' | 'unavailable'
export type LegalUpdateSourceStatus = 'baseline' | 'unchanged' | 'changed' | 'unavailable' | 'permission-denied' | 'budget-exhausted'

export interface LegalUpdateSourceResult {
  watchlistId: string
  sourceId: string
  url: string
  status: LegalUpdateSourceStatus
  retrievedAt?: string
  error?: string
}

export interface LegalUpdateWatchlistResult {
  watchlistId: string
  status: LegalUpdateWatchlistStatus
  sources: LegalUpdateSourceResult[]
  message?: string
}

export interface LegalUpdateRunResult {
  workspaceId: string
  watchlists: LegalUpdateWatchlistResult[]
  createdAlerts: LegalAlert[]
  deliveries: DeliveryRecord[]
}

export interface LegalUpdatesDigest {
  workspaceId: string
  watchlistIds: string[]
  alerts: LegalAlert[]
  generatedAt: string
  basis: 'stored-feed-and-checkpoints-no-live-research'
}

export interface LegalConnection {
  id: string
  workspaceId: string
  provider: 'gmail' | 'microsoft' | 'slack' | 'teams' | 'smtp' | 'matilda'
  displayName: string
  workspaceOrTenant?: string
  status: 'connected' | 'token-expired' | 'disconnected' | 'unsupported'
  notificationPermission: boolean
  readMessagesPermission: boolean
  scopes: string[]
  capabilities: string[]
}

export interface LegalWorkspaceSnapshot {
  version: 1
  projects: LegalProject[]
  chats: LegalChat[]
  documents: LegalDocument[]
  agents: LegalAgent[]
  skills: LegalSkill[]
  tasks: TeamTask[]
  jevRuns: JevRun[]
  watchlists: LegalWatchlist[]
  alerts: LegalAlert[]
  deliveries: DeliveryRecord[]
  /** Optional for version-1 snapshots written before Legal Updates; absent always means off. */
  updatePreferences?: LegalUpdatePreference[]
  connections: LegalConnection[]
}

export type LegalRequest =
  | { type: 'project.create'; workspaceId: string; projectId: string; name: string; privacy?: PrivacyMode }
  | { type: 'project.update'; workspaceId: string; projectId: string; name?: string; instructions?: string; description?: string; privacy?: PrivacyMode; archived?: boolean }
  | { type: 'chat.create'; workspaceId: string; chatId: string; projectId: string | null }
  | { type: 'chat.update'; workspaceId: string; chatId: string; title?: string; draft?: string; pinned?: boolean; archived?: boolean; agentId?: string; teamMode?: 'single' | 'auto'; responseMode?: 'auto' | 'instant' | 'deep' }
  | { type: 'chat.move'; workspaceId: string; chatId: string; targetProjectId: string | null; carryDocumentIds: string[] }
  | { type: 'draft.set'; workspaceId: string; chatId: string; draft: string }
  | { type: 'message.append'; workspaceId: string; chatId: string; message: LegalMessage; preservePrevious?: boolean; expectedCursor?: string }
  | { type: 'document.add'; workspaceId: string; document: LegalDocument }
  | { type: 'document.read'; workspaceId: string; documentId: string; projectId: string | null; chatId?: string }
  | { type: 'document.remove'; workspaceId: string; documentId: string; projectId: string | null; chatId?: string }
  | { type: 'agent.save'; workspaceId: string; agent: LegalAgent }
  | { type: 'agent.duplicate'; workspaceId: string; agentId: string; newId: string }
  | { type: 'skill.save'; workspaceId: string; skill: LegalSkill; assignProjectId?: string | null }
  | { type: 'project.skills'; workspaceId: string; projectId: string; skillIds: string[] }
  | { type: 'tasks.save'; workspaceId: string; tasks: TeamTask[] }
  | { type: 'jev.save'; workspaceId: string; run: JevRun }
  | { type: 'watchlist.save'; workspaceId: string; watchlist: LegalWatchlist }
  | { type: 'alert.add'; workspaceId: string; alert: LegalAlert }
  | { type: 'delivery.save'; workspaceId: string; delivery: DeliveryRecord }
  | { type: 'updates.preferences.set'; workspaceId: string; inAppNotifications: boolean }
  | { type: 'connection.save'; workspaceId: string; connection: LegalConnection }
