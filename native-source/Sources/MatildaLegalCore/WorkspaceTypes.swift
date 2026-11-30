import Foundation

public enum LegalTab: String, Codable, Sendable, CaseIterable {
    case chats, projects, files, skills, agents, updates, connections
}

public enum ExecutionLocation: String, Codable, Sendable {
    case localOnly = "local-only"
    case matildaHosted = "matilda-hosted"
}

public enum PrivacyMode: String, Codable, Sendable {
    case localOnly = "local-only"
    case cloudEnabled = "cloud-enabled"
}

public enum TeamMode: String, Codable, Sendable {
    case single, auto
}

public enum ResponseMode: String, Codable, Sendable {
    case auto, instant, deep
}

public typealias LegalTeamMode = TeamMode
public typealias LegalResponseMode = ResponseMode

public enum LegalMessageRole: String, Codable, Sendable {
    case user, assistant
}

public enum LegalMessageStatus: String, Codable, Sendable {
    case complete, streaming, partial, failed, stopped
}

public enum LegalMessageActual: String, Codable, Sendable {
    case local, hosted, simulated
}

public struct Citation: Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var url: String
    public var excerpt: String
    public var links: [String]?
    public var pinpoint: String?
    public var versionOrDate: String?
    public var documentId: String?
    public var page: Int?
    public var clause: String?

    public init(id: String, title: String, url: String, excerpt: String, links: [String]? = nil, pinpoint: String? = nil, versionOrDate: String? = nil, documentId: String? = nil, page: Int? = nil, clause: String? = nil) {
        self.id = id; self.title = title; self.url = url; self.excerpt = excerpt
        self.links = links; self.pinpoint = pinpoint; self.versionOrDate = versionOrDate
        self.documentId = documentId; self.page = page; self.clause = clause
    }
}

public struct LegalMessage: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var role: LegalMessageRole
    public var text: String
    public var createdAt: String
    public var status: LegalMessageStatus
    public var citations: [Citation]?
    public var streamId: String?
    public var cursor: String?
    public var usage: [String: Double]?
    public var actual: LegalMessageActual?

    public init(id: String, role: LegalMessageRole, text: String, createdAt: String, status: LegalMessageStatus, citations: [Citation]? = nil, streamId: String? = nil, cursor: String? = nil, usage: [String: Double]? = nil, actual: LegalMessageActual? = nil) {
        self.id = id; self.role = role; self.text = text; self.createdAt = createdAt; self.status = status
        self.citations = citations; self.streamId = streamId; self.cursor = cursor; self.usage = usage; self.actual = actual
    }
}

public struct LegalProject: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var workspaceId: String
    public var name: String
    public var instructions: String
    public var description: String
    public var privacy: PrivacyMode
    public var skillIds: [String]
    public var archived: Bool
    public var createdAt: String
    public var updatedAt: String

    public init(id: String, workspaceId: String, name: String, instructions: String, description: String, privacy: PrivacyMode, skillIds: [String], archived: Bool, createdAt: String, updatedAt: String) {
        self.id = id; self.workspaceId = workspaceId; self.name = name; self.instructions = instructions; self.description = description
        self.privacy = privacy; self.skillIds = skillIds; self.archived = archived; self.createdAt = createdAt; self.updatedAt = updatedAt
    }
}

public struct LegalChat: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var workspaceId: String
    public var projectId: String?
    public var title: String
    public var agentId: String
    public var teamMode: TeamMode
    public var responseMode: ResponseMode?
    public var executionLocation: ExecutionLocation
    public var pinned: Bool
    public var archived: Bool
    public var draft: String
    public var createdAt: String
    public var updatedAt: String
    public var messages: [LegalMessage]
    public var retainedMessages: [LegalMessage]

    public init(id: String, workspaceId: String, projectId: String?, title: String, agentId: String, teamMode: TeamMode, responseMode: ResponseMode? = nil, executionLocation: ExecutionLocation, pinned: Bool, archived: Bool, draft: String, createdAt: String, updatedAt: String, messages: [LegalMessage], retainedMessages: [LegalMessage]) {
        self.id = id; self.workspaceId = workspaceId; self.projectId = projectId; self.title = title; self.agentId = agentId
        self.teamMode = teamMode; self.responseMode = responseMode; self.executionLocation = executionLocation; self.pinned = pinned; self.archived = archived
        self.draft = draft; self.createdAt = createdAt; self.updatedAt = updatedAt; self.messages = messages; self.retainedMessages = retainedMessages
    }
}

public enum DocumentPageStatus: String, Codable, Sendable {
    case extracted, unreadable, missing
}

public struct DocumentPage: Codable, Equatable, Sendable {
    public var number: Int
    public var status: DocumentPageStatus
    public var text: String

    public init(number: Int, status: DocumentPageStatus, text: String) {
        self.number = number; self.status = status; self.text = text
    }
}

public enum LegalDocumentScope: String, Codable, Sendable {
    case chat, project, general
}

public enum LegalDocumentSourceLayout: String, Codable, Sendable {
    case paragraphs
}

public struct LegalDocument: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var workspaceId: String
    public var projectId: String?
    public var scope: LegalDocumentScope
    public var chatId: String?
    public var name: String
    public var mime: String
    public var version: String
    public var sha256: String
    public var importedAt: String
    public var pages: [DocumentPage]
    public var clauses: [String]
    public var paragraphs: [String]?
    public var sourceLayout: LegalDocumentSourceLayout?
    public var ocrStatus: String?
    public var missingAttachments: [String]
    public var readonly: Bool

    public init(id: String, workspaceId: String, projectId: String?, scope: LegalDocumentScope, chatId: String? = nil, name: String, mime: String, version: String, sha256: String, importedAt: String, pages: [DocumentPage], clauses: [String], paragraphs: [String]? = nil, sourceLayout: LegalDocumentSourceLayout? = nil, ocrStatus: String? = nil, missingAttachments: [String], readonly: Bool = true) {
        self.id = id; self.workspaceId = workspaceId; self.projectId = projectId; self.scope = scope; self.chatId = chatId
        self.name = name; self.mime = mime; self.version = version; self.sha256 = sha256; self.importedAt = importedAt
        self.pages = pages; self.clauses = clauses; self.paragraphs = paragraphs; self.sourceLayout = sourceLayout; self.ocrStatus = ocrStatus
        self.missingAttachments = missingAttachments; self.readonly = readonly
    }
}

public enum LegalAgentKind: String, Codable, Sendable {
    case generalChat = "general-chat"
    case generalResearch = "general-research"
    case legalResearch = "legal-research"
    case documentReview = "document-review"
    case temporary, custom
}

public struct LegalAgent: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var workspaceId: String?
    public var name: String
    public var kind: LegalAgentKind
    public var instructions: String
    public var sources: [String]
    public var readOnlyTools: [String]
    public var allowedPublicUrls: [String]?
    public var fileIds: [String]
    public var skillIds: [String]
    public var answerStyle: String
    public var useJev: Bool
    public var temporary: Bool
    public var createdAt: String
    public var updatedAt: String

    public init(id: String, workspaceId: String?, name: String, kind: LegalAgentKind, instructions: String, sources: [String], readOnlyTools: [String], allowedPublicUrls: [String]? = nil, fileIds: [String], skillIds: [String], answerStyle: String, useJev: Bool, temporary: Bool, createdAt: String, updatedAt: String) {
        self.id = id; self.workspaceId = workspaceId; self.name = name; self.kind = kind; self.instructions = instructions
        self.sources = sources; self.readOnlyTools = readOnlyTools; self.allowedPublicUrls = allowedPublicUrls; self.fileIds = fileIds
        self.skillIds = skillIds; self.answerStyle = answerStyle; self.useJev = useJev; self.temporary = temporary
        self.createdAt = createdAt; self.updatedAt = updatedAt
    }
}

public struct LegalSkill: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var instructions: String
    public var imported: Bool

    public init(id: String, name: String, instructions: String, imported: Bool) {
        self.id = id; self.name = name; self.instructions = instructions; self.imported = imported
    }
}

public enum TeamTaskStatus: String, Codable, Sendable {
    case queued, working, complete, failed, stopped, skipped
}

public struct TeamTask: Codable, Equatable, Sendable, Identifiable {
    public var workspaceId: String
    public var id: String
    public var chatId: String
    public var runId: String
    public var agentName: String
    public var purpose: String
    public var assignedDocumentIds: [String]
    public var status: TeamTaskStatus
    public var progress: String
    public var findings: String?
    public var instructions: String?
    public var readOnlyTools: [String]?
    public var agentId: String?
    public var allowedPublicUrls: [String]?
    public var citations: [Citation]
    public var temporary: Bool
    public var startedAt: String
    public var finishedAt: String?

    public init(workspaceId: String, id: String, chatId: String, runId: String, agentName: String, purpose: String, assignedDocumentIds: [String], status: TeamTaskStatus, progress: String, findings: String? = nil, instructions: String? = nil, readOnlyTools: [String]? = nil, agentId: String? = nil, allowedPublicUrls: [String]? = nil, citations: [Citation], temporary: Bool, startedAt: String, finishedAt: String? = nil) {
        self.workspaceId = workspaceId; self.id = id; self.chatId = chatId; self.runId = runId; self.agentName = agentName; self.purpose = purpose
        self.assignedDocumentIds = assignedDocumentIds; self.status = status; self.progress = progress; self.findings = findings; self.instructions = instructions
        self.readOnlyTools = readOnlyTools; self.agentId = agentId; self.allowedPublicUrls = allowedPublicUrls; self.citations = citations
        self.temporary = temporary; self.startedAt = startedAt; self.finishedAt = finishedAt
    }
}

public enum JevRunStatus: String, Codable, Sendable {
    case off, unverified, permissionDenied = "permission-denied", unavailable, completed, partial, failed
}

public struct JevRunResult: Codable, Equatable, Sendable {
    public var documentId: String
    public var passageId: String
    public var choice: String
    public var excerpt: String

    public init(documentId: String, passageId: String, choice: String, excerpt: String) {
        self.documentId = documentId; self.passageId = passageId; self.choice = choice; self.excerpt = excerpt
    }
}

public struct JevRun: Codable, Equatable, Sendable, Identifiable {
    public var workspaceId: String
    public var id: String
    public var chatId: String
    public var agentId: String
    public var projectId: String?
    public var status: JevRunStatus
    public var model: String?
    public var modelVersion: String?
    public var evaluatedDocumentIds: [String]
    public var assessedPageNumbers: [Int]
    public var uncheckedPageNumbers: [Int]
    public var results: [JevRunResult]
    public var actualUsage: [String: Double]?
    public var requestedAt: String

    public init(workspaceId: String, id: String, chatId: String, agentId: String, projectId: String?, status: JevRunStatus, model: String?, modelVersion: String? = nil, evaluatedDocumentIds: [String], assessedPageNumbers: [Int], uncheckedPageNumbers: [Int], results: [JevRunResult], actualUsage: [String: Double]? = nil, requestedAt: String) {
        self.workspaceId = workspaceId; self.id = id; self.chatId = chatId; self.agentId = agentId; self.projectId = projectId
        self.status = status; self.model = model; self.modelVersion = modelVersion; self.evaluatedDocumentIds = evaluatedDocumentIds
        self.assessedPageNumbers = assessedPageNumbers; self.uncheckedPageNumbers = uncheckedPageNumbers; self.results = results
        self.actualUsage = actualUsage; self.requestedAt = requestedAt
    }
}

public enum WatchDestinationKind: String, Codable, Sendable {
    case inApp = "in-app", email, slack, teams
}

public struct WatchDestination: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var kind: WatchDestinationKind
    public var target: String

    public init(id: String, kind: WatchDestinationKind, target: String) {
        self.id = id; self.kind = kind; self.target = target
    }
}

public enum LegalWatchSourceKind: String, Codable, Sendable {
    case official, test
}

public enum LegalWatchCoverage: String, Codable, Sendable {
    case complete, partial, unavailable, permissionDenied = "permission-denied", failed
}

public struct LegalWatchSource: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var label: String
    public var kind: LegalWatchSourceKind
    public var url: String
    public var status: String
    public var lastCheckedAt: String?
    public var lastSuccessfulAt: String?
    public var lastAttemptAt: String?
    public var retrievedVersionOrDate: String?
    public var excerpt: String?
    public var excerptFingerprint: String?
    public var lastError: String?
    public var lastCoverage: LegalWatchCoverage?
    public var coverage: String

    public init(id: String, label: String, kind: LegalWatchSourceKind, url: String, status: String, lastCheckedAt: String? = nil, lastSuccessfulAt: String? = nil, lastAttemptAt: String? = nil, retrievedVersionOrDate: String? = nil, excerpt: String? = nil, excerptFingerprint: String? = nil, lastError: String? = nil, lastCoverage: LegalWatchCoverage? = nil, coverage: String) {
        self.id = id; self.label = label; self.kind = kind; self.url = url; self.status = status
        self.lastCheckedAt = lastCheckedAt; self.lastSuccessfulAt = lastSuccessfulAt; self.lastAttemptAt = lastAttemptAt
        self.retrievedVersionOrDate = retrievedVersionOrDate; self.excerpt = excerpt; self.excerptFingerprint = excerptFingerprint
        self.lastError = lastError; self.lastCoverage = lastCoverage; self.coverage = coverage
    }
}

public enum LegalWatchFrequency: String, Codable, Sendable {
    case immediate, daily, weekly
}

public struct LegalWatchlist: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var workspaceId: String
    public var name: String
    public var topics: [String]
    public var jurisdictions: [String]
    public var keywords: [String]
    public var authorities: [String]
    public var instruments: [String]
    public var eventTypes: [String]
    public var destinations: [WatchDestination]
    public var frequency: LegalWatchFrequency
    public var timeZone: String
    public var sendTime: String
    public var weekday: Int
    public var enabled: Bool
    public var sources: [LegalWatchSource]

    public init(id: String, workspaceId: String, name: String, topics: [String], jurisdictions: [String], keywords: [String], authorities: [String], instruments: [String], eventTypes: [String], destinations: [WatchDestination], frequency: LegalWatchFrequency, timeZone: String, sendTime: String, weekday: Int, enabled: Bool, sources: [LegalWatchSource]) {
        self.id = id; self.workspaceId = workspaceId; self.name = name; self.topics = topics; self.jurisdictions = jurisdictions
        self.keywords = keywords; self.authorities = authorities; self.instruments = instruments; self.eventTypes = eventTypes; self.destinations = destinations
        self.frequency = frequency; self.timeZone = timeZone; self.sendTime = sendTime; self.weekday = weekday; self.enabled = enabled; self.sources = sources
    }
}

public enum LegalAlertStatusLabel: String, Codable, Sendable {
    case proposal, guidance, binding, commencement, correction, unverified
}

public struct LegalAlert: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var workspaceId: String
    public var watchlistIds: [String]
    public var eventKey: String
    public var kind: String
    public var title: String
    public var body: String
    public var statusLabel: LegalAlertStatusLabel
    public var effectiveText: String
    public var matchReason: String
    public var citation: Citation
    public var previousVersionUrl: String?
    public var affectedProvisions: [String]
    public var createdAt: String

    public init(id: String, workspaceId: String, watchlistIds: [String], eventKey: String, kind: String, title: String, body: String, statusLabel: LegalAlertStatusLabel, effectiveText: String, matchReason: String, citation: Citation, previousVersionUrl: String? = nil, affectedProvisions: [String], createdAt: String) {
        self.id = id; self.workspaceId = workspaceId; self.watchlistIds = watchlistIds; self.eventKey = eventKey; self.kind = kind
        self.title = title; self.body = body; self.statusLabel = statusLabel; self.effectiveText = effectiveText; self.matchReason = matchReason
        self.citation = citation; self.previousVersionUrl = previousVersionUrl; self.affectedProvisions = affectedProvisions; self.createdAt = createdAt
    }
}

public enum DeliveryStatus: String, Codable, Sendable {
    case queued, providerAccepted = "provider-accepted", failed, uncertain, permissionDenied = "permission-denied", unavailable
}

public struct DeliveryRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var workspaceId: String
    public var alertId: String
    public var watchlistId: String
    public var destinationId: String
    public var status: DeliveryStatus
    public var attempts: Int
    public var providerReference: String?
    public var error: String?
    public var nextAttemptAt: String?
    public var updatedAt: String

    public init(id: String, workspaceId: String, alertId: String, watchlistId: String, destinationId: String, status: DeliveryStatus, attempts: Int, providerReference: String? = nil, error: String? = nil, nextAttemptAt: String? = nil, updatedAt: String) {
        self.id = id; self.workspaceId = workspaceId; self.alertId = alertId; self.watchlistId = watchlistId; self.destinationId = destinationId
        self.status = status; self.attempts = attempts; self.providerReference = providerReference; self.error = error; self.nextAttemptAt = nextAttemptAt; self.updatedAt = updatedAt
    }
}

public struct LegalUpdatePreference: Codable, Equatable, Sendable {
    public var workspaceId: String
    public var inAppNotifications: Bool
    public var updatedAt: String

    public init(workspaceId: String, inAppNotifications: Bool, updatedAt: String) {
        self.workspaceId = workspaceId; self.inAppNotifications = inAppNotifications; self.updatedAt = updatedAt
    }
}

public struct LegalUpdatesRequest: Codable, Equatable, Sendable {
    public var workspaceId: String
    public var watchlistId: String?

    public init(workspaceId: String, watchlistId: String? = nil) {
        self.workspaceId = workspaceId; self.watchlistId = watchlistId
    }
}

public enum LegalUpdateWatchlistStatus: String, Codable, Sendable {
    case completed, partial, paused, permissionDenied = "permission-denied", unavailable
}

public enum LegalUpdateSourceStatus: String, Codable, Sendable {
    case baseline, unchanged, changed, unavailable, permissionDenied = "permission-denied", budgetExhausted = "budget-exhausted"
}

public struct LegalUpdateSourceResult: Codable, Equatable, Sendable {
    public var watchlistId: String
    public var sourceId: String
    public var url: String
    public var status: LegalUpdateSourceStatus
    public var retrievedAt: String?
    public var error: String?

    public init(watchlistId: String, sourceId: String, url: String, status: LegalUpdateSourceStatus, retrievedAt: String? = nil, error: String? = nil) {
        self.watchlistId = watchlistId; self.sourceId = sourceId; self.url = url; self.status = status; self.retrievedAt = retrievedAt; self.error = error
    }
}

public struct LegalUpdateWatchlistResult: Codable, Equatable, Sendable {
    public var watchlistId: String
    public var status: LegalUpdateWatchlistStatus
    public var sources: [LegalUpdateSourceResult]
    public var message: String?

    public init(watchlistId: String, status: LegalUpdateWatchlistStatus, sources: [LegalUpdateSourceResult], message: String? = nil) {
        self.watchlistId = watchlistId; self.status = status; self.sources = sources; self.message = message
    }
}

public struct LegalUpdateRunResult: Codable, Equatable, Sendable {
    public var workspaceId: String
    public var watchlists: [LegalUpdateWatchlistResult]
    public var createdAlerts: [LegalAlert]
    public var deliveries: [DeliveryRecord]

    public init(workspaceId: String, watchlists: [LegalUpdateWatchlistResult], createdAlerts: [LegalAlert], deliveries: [DeliveryRecord]) {
        self.workspaceId = workspaceId; self.watchlists = watchlists; self.createdAlerts = createdAlerts; self.deliveries = deliveries
    }
}

public enum LegalUpdateDigestBasis: String, Codable, Sendable {
    case storedFeedAndCheckpointsNoLiveResearch = "stored-feed-and-checkpoints-no-live-research"
}

public struct LegalUpdatesDigest: Codable, Equatable, Sendable {
    public var workspaceId: String
    public var watchlistIds: [String]
    public var alerts: [LegalAlert]
    public var generatedAt: String
    public var basis: LegalUpdateDigestBasis

    public init(workspaceId: String, watchlistIds: [String], alerts: [LegalAlert], generatedAt: String, basis: LegalUpdateDigestBasis) {
        self.workspaceId = workspaceId; self.watchlistIds = watchlistIds; self.alerts = alerts; self.generatedAt = generatedAt; self.basis = basis
    }
}

public enum LegalConnectionProvider: String, Codable, Sendable {
    case gmail, microsoft, slack, teams, smtp, matilda
}

public enum LegalConnectionStatus: String, Codable, Sendable {
    case connected, tokenExpired = "token-expired", disconnected, unsupported
}

public struct LegalConnection: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var workspaceId: String
    public var provider: LegalConnectionProvider
    public var displayName: String
    public var workspaceOrTenant: String?
    public var status: LegalConnectionStatus
    public var notificationPermission: Bool
    public var readMessagesPermission: Bool
    public var scopes: [String]
    public var capabilities: [String]

    public init(id: String, workspaceId: String, provider: LegalConnectionProvider, displayName: String, workspaceOrTenant: String? = nil, status: LegalConnectionStatus, notificationPermission: Bool, readMessagesPermission: Bool, scopes: [String], capabilities: [String]) {
        self.id = id; self.workspaceId = workspaceId; self.provider = provider; self.displayName = displayName; self.workspaceOrTenant = workspaceOrTenant
        self.status = status; self.notificationPermission = notificationPermission; self.readMessagesPermission = readMessagesPermission
        self.scopes = scopes; self.capabilities = capabilities
    }
}

public struct LegalWorkspaceSnapshot: Codable, Equatable, Sendable {
    public var version: Int
    public var projects: [LegalProject]
    public var chats: [LegalChat]
    public var documents: [LegalDocument]
    public var agents: [LegalAgent]
    public var skills: [LegalSkill]
    public var tasks: [TeamTask]
    public var jevRuns: [JevRun]
    public var watchlists: [LegalWatchlist]
    public var alerts: [LegalAlert]
    public var deliveries: [DeliveryRecord]
    /// Missing is a supported version-1 representation and means notifications are off.
    public var updatePreferences: [LegalUpdatePreference]?
    public var connections: [LegalConnection]

    public init(version: Int = 1, projects: [LegalProject], chats: [LegalChat], documents: [LegalDocument], agents: [LegalAgent], skills: [LegalSkill], tasks: [TeamTask], jevRuns: [JevRun], watchlists: [LegalWatchlist], alerts: [LegalAlert], deliveries: [DeliveryRecord], updatePreferences: [LegalUpdatePreference]? = nil, connections: [LegalConnection]) {
        self.version = version; self.projects = projects; self.chats = chats; self.documents = documents; self.agents = agents; self.skills = skills
        self.tasks = tasks; self.jevRuns = jevRuns; self.watchlists = watchlists; self.alerts = alerts; self.deliveries = deliveries
        self.updatePreferences = updatePreferences; self.connections = connections
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        guard version == 1 else {
            throw DecodingError.dataCorruptedError(forKey: .version, in: container, debugDescription: "Only legal workspace version 1 is supported")
        }
        projects = try container.decode([LegalProject].self, forKey: .projects)
        chats = try container.decode([LegalChat].self, forKey: .chats)
        documents = try container.decode([LegalDocument].self, forKey: .documents)
        agents = try container.decode([LegalAgent].self, forKey: .agents)
        skills = try container.decode([LegalSkill].self, forKey: .skills)
        tasks = try container.decode([TeamTask].self, forKey: .tasks)
        jevRuns = try container.decode([JevRun].self, forKey: .jevRuns)
        watchlists = try container.decode([LegalWatchlist].self, forKey: .watchlists)
        alerts = try container.decode([LegalAlert].self, forKey: .alerts)
        deliveries = try container.decode([DeliveryRecord].self, forKey: .deliveries)
        updatePreferences = try container.decodeIfPresent([LegalUpdatePreference].self, forKey: .updatePreferences)
        connections = try container.decode([LegalConnection].self, forKey: .connections)
    }
}
