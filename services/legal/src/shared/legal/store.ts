import type { LegalAlert, LegalChat, LegalDocument, LegalProject, LegalRequest, LegalWorkspaceSnapshot } from './types'

export const BUILTIN_AGENTS = [
  {
    id: 'general-chat', workspaceId: null, name: 'General chat', kind: 'general-chat' as const,
    instructions: 'Answer with Matilda through the selected legal conversation. Keep unsupported claims open.', sources: [], readOnlyTools: [], fileIds: [], skillIds: [], answerStyle: 'Direct and clear', useJev: false, temporary: false,
  },
  {
    id: 'general-research', workspaceId: null, name: 'General Research', kind: 'general-research' as const,
    instructions: 'Answer across any subject using permitted live public sources. Open relied-on sources, compare conflicting evidence and show clickable citations. Do not use private project material in public queries.', sources: ['public-web'], readOnlyTools: ['public-source'], fileIds: [], skillIds: [], answerStyle: 'Evidence-led', useJev: false, temporary: false,
  },
  {
    id: 'legal-research', workspaceId: null, name: 'Legal Research', kind: 'legal-research' as const,
    instructions: 'Lead with the direct answer. Prefer issuing authorities and record exact passages, pinpoints, versions and source coverage. Separate source wording, requirements, application and uncertainty. Keep jurisdictions separate and flag limited status checks.', sources: ['official-public-sources'], readOnlyTools: ['public-source', 'saved-sources'], fileIds: [], skillIds: ['verify-legal-authority', 'compare-jurisdictions'], answerStyle: 'Direct, then authority-by-authority', useJev: true, temporary: false,
  },
  {
    id: 'document-review', workspaceId: null, name: 'Document Review', kind: 'document-review' as const,
    instructions: 'Identify document type and question first. Show exact wording, practical effect, exceptions, definitions, schedules, deadlines and missing pages. Account for every supplied page in a whole review. Independently verify document text and law before legal conclusions. Jev prioritises reading only.', sources: ['assigned-project-files'], readOnlyTools: ['project-document', 'saved-sources', 'public-source'], fileIds: [], skillIds: ['review-document-coverage', 'compare-document-versions', 'evaluate-with-jev'], answerStyle: 'Finding beside exact excerpt', useJev: true, temporary: false,
  },
] as const

export const BUILTIN_SKILLS = [
  { id: 'verify-legal-authority', name: 'Verify legal authority', instructions: 'Open primary sources and preserve pinpoint, passage, version/date and working link.', imported: false },
  { id: 'compare-jurisdictions', name: 'Compare jurisdictions', instructions: 'Keep authorities and analysis separate for every selected jurisdiction.', imported: false },
  { id: 'review-document-coverage', name: 'Whole-document coverage', instructions: 'Account for pages, schedules, exceptions, definitions and unreadable material, including low-ranked passages.', imported: false },
  { id: 'compare-document-versions', name: 'Compare versions', instructions: 'Show old wording, new wording, location and effect of each material change.', imported: false },
  { id: 'review-ai-privacy-terms', name: 'AI and privacy terms', instructions: 'Trace incorporated terms, definitions, signed addenda, processing schedules and the distinction between promises, practice and law.', imported: false },
  { id: 'evaluate-with-jev', name: 'Jev-assisted reading', instructions: 'Use official Maincode System One choices to prioritise reading; never substitute rankings for review.', imported: false },
] as const

export function emptyLegalSnapshot(): LegalWorkspaceSnapshot {
  const now = new Date().toISOString()
  return {
    version: 1,
    projects: [], chats: [], documents: [],
    agents: BUILTIN_AGENTS.map((agent) => ({ ...agent, sources: [...agent.sources], readOnlyTools: [...agent.readOnlyTools], fileIds: [...agent.fileIds], skillIds: [...agent.skillIds], createdAt: now, updatedAt: now })),
    skills: BUILTIN_SKILLS.map((skill) => ({ ...skill })),
    tasks: [], jevRuns: [], watchlists: [], alerts: [], deliveries: [], updatePreferences: [], connections: [],
  }
}

export function materialiseLegalSnapshot(input?: Partial<LegalWorkspaceSnapshot> | null): LegalWorkspaceSnapshot {
  const empty = emptyLegalSnapshot()
  if (!input || input.version !== 1) return empty
  return {
    ...empty,
    ...input,
    agents: [...empty.agents.map((builtin) => input.agents?.find((agent) => agent.id === builtin.id) ?? builtin), ...(input.agents ?? []).filter((agent) => !BUILTIN_AGENTS.some((builtin) => builtin.id === agent.id) && !agent.temporary)],
    skills: [...empty.skills.map((builtin) => input.skills?.find((skill) => skill.id === builtin.id) ?? builtin), ...(input.skills ?? []).filter((skill) => !BUILTIN_SKILLS.some((builtin) => builtin.id === skill.id))],
  }
}

export class LegalStore {
  private state: LegalWorkspaceSnapshot

  constructor(initial?: Partial<LegalWorkspaceSnapshot> | null) {
    this.state = materialiseLegalSnapshot(initial)
  }

  snapshot(workspaceId: string): LegalWorkspaceSnapshot {
    const scoped = <T extends { workspaceId: string | null }>(items: T[]) => items.filter((item) => item.workspaceId === workspaceId || item.workspaceId === null)
    return structuredClone({
      ...this.state,
      projects: scoped(this.state.projects), chats: scoped(this.state.chats), documents: scoped(this.state.documents),
      agents: scoped(this.state.agents), skills: this.state.skills, tasks: scoped(this.state.tasks), jevRuns: scoped(this.state.jevRuns),
      watchlists: scoped(this.state.watchlists), alerts: scoped(this.state.alerts), deliveries: scoped(this.state.deliveries),
      updatePreferences: scoped(this.state.updatePreferences ?? []), connections: scoped(this.state.connections),
    })
  }

  fullState(): LegalWorkspaceSnapshot {
    return structuredClone(this.state)
  }

  private project(workspaceId: string, projectId: string): LegalProject {
    const project = this.state.projects.find((item) => item.id === projectId && item.workspaceId === workspaceId && !item.archived)
    if (!project) throw new Error('Project unavailable in this workspace')
    return project
  }

  document(workspaceId: string, documentId: string, projectId: string | null, expectedChatId?: string): LegalDocument {
    const document = this.state.documents.find((item) => item.id === documentId && item.workspaceId === workspaceId)
    if (!document || (document.projectId !== projectId && document.projectId !== null)) throw new Error('Document not accessible in the selected project')
    if (document.scope === 'chat' && document.chatId !== expectedChatId) throw new Error('Chat attachment not accessible in this chat')
    if (projectId !== null) this.project(workspaceId, projectId)
    return structuredClone(document)
  }

  chat(workspaceId: string, chatId: string): LegalChat {
    const chat = this.state.chats.find((item) => item.id === chatId && item.workspaceId === workspaceId)
    if (!chat) throw new Error('Chat unavailable in this workspace')
    if (chat.projectId) this.project(workspaceId, chat.projectId)
    return chat
  }

  private watchlist(workspaceId: string, watchlistId: string) {
    const watchlist = this.state.watchlists.find((item) => item.id === watchlistId && item.workspaceId === workspaceId)
    if (!watchlist) throw new Error('Watchlist unavailable')
    return watchlist
  }

  apply(request: Extract<LegalRequest, { type: 'document.read' }>): LegalDocument
  apply(request: Exclude<LegalRequest, { type: 'document.read' }>): LegalWorkspaceSnapshot
  apply(request: LegalRequest): LegalWorkspaceSnapshot | LegalDocument {
    if (request.type === 'document.read') return this.document(request.workspaceId, request.documentId, request.projectId, request.chatId)
    if (request.type === 'project.create') {
      if (this.state.projects.some((project) => project.id === request.projectId && project.workspaceId !== request.workspaceId)) throw new Error('Project identifier already exists')
      const now = new Date().toISOString()
      this.state.projects.push({ id: request.projectId, workspaceId: request.workspaceId, name: request.name.trim() || 'Untitled legal project', description: '', instructions: '', privacy: request.privacy ?? 'cloud-enabled', skillIds: [], archived: false, createdAt: now, updatedAt: now })
    } else if (request.type === 'project.update') {
      if (request.archived === false) {
        const archived = this.state.projects.find((item) => item.id === request.projectId && item.workspaceId === request.workspaceId && item.archived)
        if (archived) archived.archived = false
      }
      const project = this.project(request.workspaceId, request.projectId)
      if (request.privacy === 'local-only') this.state.tasks = this.state.tasks.filter((task) => this.chat(request.workspaceId, task.chatId).projectId !== project.id || task.status === 'complete')
      const { workspaceId: _workspaceId, projectId: _projectId, type: _type, ...updates } = request
      Object.assign(project, updates, { updatedAt: new Date().toISOString() })
    } else if (request.type === 'chat.create') {
      const projectPrivacy = request.projectId ? this.project(request.workspaceId, request.projectId).privacy : 'cloud-enabled'
      const now = new Date().toISOString()
      if (this.state.chats.some((chat) => chat.id === request.chatId)) throw new Error('Chat identifier already exists')
      this.state.chats.push({ id: request.chatId, workspaceId: request.workspaceId, projectId: request.projectId, executionLocation: projectPrivacy === 'local-only' ? 'local-only' : 'matilda-hosted', title: 'New chat', agentId: 'general-chat', teamMode: 'single', responseMode: 'auto', pinned: false, archived: false, draft: '', createdAt: now, updatedAt: now, messages: [], retainedMessages: [] })
    } else if (request.type === 'chat.update') {
      const chat = this.chat(request.workspaceId, request.chatId)
      if (request.agentId && !this.state.agents.some((agent) => agent.id === request.agentId && (agent.workspaceId === request.workspaceId || agent.workspaceId === null) && !agent.temporary)) throw new Error('Agent unavailable')
      const { workspaceId: _workspaceId, chatId: _chatId, type: _type, ...updates } = request
      Object.assign(chat, updates, { updatedAt: new Date().toISOString() })
    } else if (request.type === 'draft.set') {
      const chat = this.chat(request.workspaceId, request.chatId)
      chat.draft = request.draft
      chat.updatedAt = new Date().toISOString()
    } else if (request.type === 'chat.move') {
      const chat = this.chat(request.workspaceId, request.chatId)
      if (request.targetProjectId) this.project(request.workspaceId, request.targetProjectId)
      for (const documentId of request.carryDocumentIds) this.document(request.workspaceId, documentId, request.targetProjectId)
      chat.projectId = request.targetProjectId
      if (chat.projectId !== request.targetProjectId) chat.messages = [...chat.retainedMessages, ...chat.messages]
      chat.updatedAt = new Date().toISOString()
    } else if (request.type === 'message.append') {
      const chat = this.chat(request.workspaceId, request.chatId)
      const existing = chat.messages.find((message) => message.id === request.message.id)
      if (existing && existing.cursor && existing.cursor === request.message.cursor && existing.text === request.message.text && existing.status === request.message.status) return this.snapshot(request.workspaceId)
      if (request.preservePrevious && chat.messages.length) chat.retainedMessages.push(...chat.messages.splice(0))
      if (existing && existing.role === request.message.role) {
        const retainedCursor = existing.cursor
        if (request.expectedCursor && retainedCursor && request.expectedCursor !== retainedCursor) return this.snapshot(request.workspaceId)
        const text = existing.text && request.message.text.startsWith(existing.text) ? request.message.text : `${existing.text}${request.message.text}`
        Object.assign(existing, request.message, { cursor: request.message.cursor ?? retainedCursor, text })
      } else chat.messages.push({ ...request.message })
      if (chat.messages.length && request.message.role === 'user' && chat.title === 'New chat') chat.title = request.message.text.slice(0, 60) || 'New chat'
      chat.updatedAt = new Date().toISOString()
    } else if (request.type === 'document.add') {
      if (request.document.workspaceId !== request.workspaceId) throw new Error('Document workspace mismatch')
      if (request.document.projectId) this.project(request.workspaceId, request.document.projectId)
      if (request.document.scope === 'chat') {
        if (!request.document.chatId) throw new Error('Chat-scoped file requires a chat identifier')
        const chat = this.chat(request.workspaceId, request.document.chatId)
        if (chat?.projectId !== request.document.projectId) throw new Error('Chat attachment does not match its project')
      }
      if (this.state.documents.some((document) => document.id === request.document.id)) throw new Error('Document identifier already exists')
      this.state.documents.push({ ...request.document, readonly: true })
    } else if (request.type === 'document.remove') {
      this.document(request.workspaceId, request.documentId, request.projectId, request.chatId)
      this.state.documents = this.state.documents.filter((document) => document.id !== request.documentId)
      this.state.agents.forEach((agent) => { agent.fileIds = agent.fileIds.filter((id) => id !== request.documentId) })
    } else if (request.type === 'agent.save') {
      if (request.agent.workspaceId !== null && request.agent.workspaceId !== request.workspaceId) throw new Error('Agent project boundary mismatch')
      const index = this.state.agents.findIndex((agent) => agent.id === request.agent.id && (agent.workspaceId === request.workspaceId || agent.workspaceId === null))
      if (index >= 0 && this.state.agents[index]!.id !== request.agent.id) throw new Error('Built-in agents cannot be replaced by another identifier')
      if (index >= 0) this.state.agents[index] = { ...request.agent }
      else this.state.agents.push({ ...request.agent })
    } else if (request.type === 'agent.duplicate') {
      const agent = this.state.agents.find((item) => item.id === request.agentId && (item.workspaceId === request.workspaceId || item.workspaceId === null))
      if (!agent || this.state.agents.some((item) => item.id === request.newId)) throw new Error('Agent unavailable')
      const now = new Date().toISOString()
      this.state.agents.push({ ...agent, id: request.newId, workspaceId: request.workspaceId, name: `${agent.name} copy`, temporary: false, createdAt: now, updatedAt: now })
    } else if (request.type === 'skill.save') {
      const index = this.state.skills.findIndex((skill) => skill.id === request.skill.id)
      if (index >= 0) this.state.skills[index] = request.skill
      else this.state.skills.push(request.skill)
      if (request.assignProjectId) this.project(request.workspaceId, request.assignProjectId).skillIds = [...new Set([...this.project(request.workspaceId, request.assignProjectId).skillIds, request.skill.id])]
    } else if (request.type === 'project.skills') {
      for (const skillId of request.skillIds) if (!this.state.skills.some((skill) => skill.id === skillId)) throw new Error('Unknown skill')
      this.project(request.workspaceId, request.projectId).skillIds = [...new Set(request.skillIds)]
    } else if (request.type === 'tasks.save') {
      for (const task of request.tasks) {
        if (task.workspaceId !== request.workspaceId) throw new Error('Task workspace mismatch')
        if (this.chat(request.workspaceId, task.chatId).projectId) this.project(request.workspaceId, this.chat(request.workspaceId, task.chatId).projectId!)
        for (const documentId of task.assignedDocumentIds) this.document(request.workspaceId, documentId, this.chat(request.workspaceId, task.chatId).projectId, task.chatId)
        const index = this.state.tasks.findIndex((item) => item.id === task.id)
        if (index >= 0) this.state.tasks[index] = task
        else this.state.tasks.push(task)
      }
    } else if (request.type === 'jev.save') {
      if (request.run.workspaceId !== request.workspaceId || this.chat(request.workspaceId, request.run.chatId).id !== request.run.chatId) throw new Error('Jev run workspace mismatch')
      const index = this.state.jevRuns.findIndex((run) => run.id === request.run.id)
      if (index >= 0) this.state.jevRuns[index] = request.run
      else this.state.jevRuns.push(request.run)
    } else if (request.type === 'watchlist.save') {
      if (request.watchlist.workspaceId !== request.workspaceId) throw new Error('Watchlist boundary mismatch')
      if (this.state.watchlists.some((item) => item.id === request.watchlist.id && item.workspaceId !== request.workspaceId)) throw new Error('Watchlist identifier belongs to another workspace')
      if (new Set(request.watchlist.sources.map((source) => source.id)).size !== request.watchlist.sources.length || new Set(request.watchlist.destinations.map((destination) => destination.id)).size !== request.watchlist.destinations.length) throw new Error('Source and destination identifiers must be unique')
      const index = this.state.watchlists.findIndex((item) => item.id === request.watchlist.id && item.workspaceId === request.workspaceId)
      if (index >= 0) {
        const previous = this.state.watchlists[index]!
        const checkpointFields = ['status', 'lastCheckedAt', 'lastSuccessfulAt', 'lastAttemptAt', 'retrievedVersionOrDate', 'excerpt', 'excerptFingerprint', 'lastError', 'lastCoverage'] as const
        const sources = request.watchlist.sources.map((source) => {
          const current = previous.sources.find((item) => item.id === source.id && item.url === source.url)
          if (!current) return source
          const incomingTime = Date.parse(source.lastAttemptAt ?? source.lastCheckedAt ?? '')
          const currentTime = Date.parse(current.lastAttemptAt ?? current.lastCheckedAt ?? '')
          if ((Number.isFinite(currentTime) && !Number.isFinite(incomingTime)) || currentTime > incomingTime) return { ...source, ...Object.fromEntries(checkpointFields.map((field) => [field, current[field]])) }
          return source
        })
        this.state.watchlists[index] = { ...request.watchlist, sources }
      } else this.state.watchlists.push(request.watchlist)
    } else if (request.type === 'alert.add') {
      if (request.alert.workspaceId !== request.workspaceId || !request.alert.watchlistIds.length || request.alert.watchlistIds.some((id) => !this.state.watchlists.some((watchlist) => watchlist.id === id && watchlist.workspaceId === request.workspaceId))) throw new Error('Alert watchlist boundary mismatch')
      if (this.state.alerts.some((alert) => alert.eventKey === request.alert.eventKey && alert.workspaceId === request.workspaceId)) return this.snapshot(request.workspaceId)
      this.state.alerts.push(request.alert)
    } else if (request.type === 'delivery.save') {
      if (request.delivery.workspaceId !== request.workspaceId) throw new Error('Delivery workspace mismatch')
      this.watchlist(request.workspaceId, request.delivery.watchlistId)
      if (!this.state.alerts.some((alert) => alert.id === request.delivery.alertId && alert.workspaceId === request.workspaceId)) throw new Error('Alert unavailable')
      const watchlist = this.watchlist(request.workspaceId, request.delivery.watchlistId)
      const index = this.state.deliveries.findIndex((delivery) => delivery.workspaceId === request.workspaceId && delivery.alertId === request.delivery.alertId && delivery.destinationId === request.delivery.destinationId && delivery.watchlistId === request.delivery.watchlistId)
      if (index < 0 && !watchlist.destinations.some((destination) => destination.id === request.delivery.destinationId)) throw new Error('Destination not permitted')
      if (index >= 0) this.state.deliveries[index] = request.delivery
      else this.state.deliveries.push(request.delivery)
    } else if (request.type === 'updates.preferences.set') {
      const preference = { workspaceId: request.workspaceId, inAppNotifications: request.inAppNotifications, updatedAt: new Date().toISOString() }
      const preferences = this.state.updatePreferences ?? (this.state.updatePreferences = [])
      const index = preferences.findIndex((item) => item.workspaceId === request.workspaceId)
      if (index >= 0) preferences[index] = preference
      else preferences.push(preference)
    } else if (request.type === 'connection.save') {
      if (request.connection.workspaceId !== request.workspaceId) throw new Error('Connection workspace mismatch')
      const index = this.state.connections.findIndex((connection) => connection.id === request.connection.id && connection.workspaceId === request.workspaceId)
      if (index >= 0) this.state.connections[index] = request.connection
      else this.state.connections.push(request.connection)
    }
    return this.snapshot(request.workspaceId)
  }
}

export function dueAlertDeliveries(snapshot: LegalWorkspaceSnapshot, alert: LegalAlert): Array<{ watchlistId: string; destinationId: string }> {
  const destinations = new Map<string, { watchlistId: string; destinationId: string; kind: string; target: string }>()
  for (const watchlist of snapshot.watchlists.filter((item) => item.enabled && alert.watchlistIds.includes(item.id))) {
    for (const destination of watchlist.destinations) {
      const key = `${destination.kind}:${destination.target.toLowerCase()}`
      if (!destinations.has(key)) destinations.set(key, { watchlistId: watchlist.id, destinationId: destination.id, kind: destination.kind, target: destination.target.toLowerCase() })
    }
  }
  return [...[...destinations.values()].filter((candidate) => !snapshot.deliveries.some((delivery) => {
    if (delivery.alertId !== alert.id) return false
    const watchlist = snapshot.watchlists.find((item) => item.id === delivery.watchlistId)
    const destination = watchlist?.destinations.find((item) => item.id === delivery.destinationId)
    return destination !== undefined && destination.kind === candidate.kind && destination.target.toLowerCase() === candidate.target
  }))].map(({ watchlistId, destinationId }) => ({ watchlistId, destinationId }))
}
