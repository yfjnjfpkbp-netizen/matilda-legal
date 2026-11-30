import AppKit
import Combine
import Foundation

public enum LegalTransportError: LocalizedError, Equatable {
    case notRunning
    case alreadyStarting
    case disconnected
    case malformedMessage(String)
    case responseLineTooLarge
    case requestLineTooLarge
    case service(code: String, message: String)
    case nativeRequestFailed

    public var errorDescription: String? {
        switch self {
        case .notRunning: return "The legal service is not running."
        case .alreadyStarting: return "The legal service is already starting."
        case .disconnected: return "The legal service disconnected before completing the operation."
        case let .malformedMessage(detail): return "The legal service sent an invalid message: \(detail)"
        case .responseLineTooLarge: return "The legal service response exceeded the 2 MB protocol limit."
        case .requestLineTooLarge: return "The legal service request exceeded its bounded protocol size."
        case let .service(_, message): return message
        case .nativeRequestFailed: return "The native host operation failed."
        }
    }
}

public enum LegalRuntimeError: LocalizedError, Equatable {
    case snapshotUnavailable
    case chatUnavailable
    case emptyInput
    case invalidDocumentURL
    case documentNotRegularFile
    case documentTooLarge
    case browserNotPermitted
    case invalidBrowserURL
    case browserConfirmationPending
    case browserConfirmationRejected
    case browserOpenFailed
    case invalidNativeRequest
    case unsupportedNativeMethod(String)
    case invalidNativeKeychainValue

    public var errorDescription: String? {
        switch self {
        case .snapshotUnavailable: return "Connect to the legal workspace before performing this action."
        case .chatUnavailable: return "The selected legal chat is unavailable."
        case .emptyInput: return "Enter a message before sending."
        case .invalidDocumentURL: return "Choose an explicit local document file."
        case .documentNotRegularFile: return "The selected document is not a regular file."
        case .documentTooLarge: return "The selected document exceeds the 24 MB import limit."
        case .browserNotPermitted: return "A browser may only be opened during an explicit sign-in operation."
        case .invalidBrowserURL: return "The sign-in address must be HTTPS and contain no username or password."
        case .browserConfirmationPending: return "Another browser confirmation is already awaiting a decision."
        case .browserConfirmationRejected: return "Browser sign-in was cancelled."
        case .browserOpenFailed: return "The approved sign-in page could not be opened."
        case .invalidNativeRequest: return "The native host request is invalid."
        case let .unsupportedNativeMethod(method): return "Unsupported native host method: \(method)"
        case .invalidNativeKeychainValue: return "The scoped legal credential is not valid UTF-8."
        }
    }
}

public enum LegalServiceEventKind: String, Sendable, Codable {
    case streamEvent = "stream-event"
    case notification
}

public struct LegalServiceEvent: Sendable, Equatable {
    public let kind: LegalServiceEventKind
    public let name: String
    public let data: [String: JSONValue]

    public init(kind: LegalServiceEventKind, name: String, data: [String: JSONValue]) {
        self.kind = kind
        self.name = name
        self.data = data
    }
}

public struct LegalNativeRequest: Sendable, Equatable {
    public let id: String
    public let method: String
    public let params: [String: JSONValue]

    public init(id: String, method: String, params: [String: JSONValue]) {
        self.id = id
        self.method = method
        self.params = params
    }
}

public typealias LegalServiceEventHandler = @MainActor (LegalServiceEvent) -> Void
public typealias LegalNativeRequestHandler = @MainActor (LegalNativeRequest) async throws -> JSONValue
public typealias LegalServiceDisconnectionHandler = @MainActor (String) -> Void

@MainActor
public protocol LegalTransportProviding: AnyObject {
    var eventHandler: LegalServiceEventHandler? { get set }
    var nativeRequestHandler: LegalNativeRequestHandler? { get set }
    var disconnectionHandler: LegalServiceDisconnectionHandler? { get set }

    func start() async throws
    func request(method: String, params: JSONValue) async throws -> JSONValue
    func stop()
}

/// Raw-byte line framing. UTF-8 is decoded only after an entire newline-delimited
/// message has arrived, so split multi-byte scalars and partial lines are safe.
struct LegalLineFramer {
    private(set) var buffer = Data()
    let maximumLineBytes: Int

    init(maximumLineBytes: Int = 2 * 1_024 * 1_024) {
        self.maximumLineBytes = maximumLineBytes
    }

    mutating func append(_ data: Data) throws -> [Data] {
        buffer.append(data)
        var lines: [Data] = []
        while let newline = buffer.firstIndex(of: 0x0a) {
            let lineCount = buffer.distance(from: buffer.startIndex, to: newline)
            guard lineCount <= maximumLineBytes else { throw LegalTransportError.responseLineTooLarge }
            var line = Data(buffer[..<newline])
            buffer.removeSubrange(...newline)
            if line.last == 0x0d { line.removeLast() }
            if !line.isEmpty { lines.append(line) }
        }
        guard buffer.count <= maximumLineBytes else { throw LegalTransportError.responseLineTooLarge }
        return lines
    }
}

/// The concrete stdio transport for the supplied, host-independent Node service.
/// It launches no shell and implements no TCP listener or alternate Core.
@MainActor
public final class LegalServiceTransport: LegalTransportProviding {
    public var eventHandler: LegalServiceEventHandler?
    public var nativeRequestHandler: LegalNativeRequestHandler?
    public var disconnectionHandler: LegalServiceDisconnectionHandler?

    public let configuration: LegalAppConfiguration
    private var process: Process?
    private var outputHandle: FileHandle?
    private var pending: [String: CheckedContinuation<JSONValue, any Error>] = [:]
    private var framer = LegalLineFramer()
    private var readTask: Task<Void, Never>?
    private var readContinuation: AsyncStream<Data>.Continuation?
    private var isStarting = false
    private var startWaiters: [CheckedContinuation<Void, any Error>] = []
    private let writeQueue = DispatchQueue(label: "com.maincode.matilda-legal.stdio-writer", qos: .userInitiated)

    private static let maximumImportedDocumentBytes = 24 * 1_024 * 1_024
    private static let maximumRequestLineBytes = maximumImportedDocumentBytes * 4 / 3 + 128 * 1_024

    public init(configuration: LegalAppConfiguration) {
        self.configuration = configuration
    }

    public func start() async throws {
        if process?.isRunning == true { return }
        if isStarting { throw LegalTransportError.alreadyStarting }
        isStarting = true
        do {
            guard let node = configuration.nodeExecutable else { throw LegalConfigurationError.missingNode24 }
            let dataRoot = try configuration.validatedDataRoot()
            let service = try configuration.validatedServiceBundle()
            try await LegalAppConfiguration.requireNode24(at: node)
            try launch(node: node, service: service, dataRoot: dataRoot)
            isStarting = false
            finishStartWaiters(error: nil)
        } catch {
            isStarting = false
            finishStartWaiters(error: error)
            throw error
        }
    }

    private func finishStartWaiters(error: (any Error)?) {
        let waiters = startWaiters
        startWaiters.removeAll()
        for waiter in waiters {
            if let error { waiter.resume(throwing: error) } else { waiter.resume() }
        }
    }

    private func launch(node: URL, service: URL, dataRoot: URL) throws {
        let child = Process()
        let input = Pipe()
        let output = Pipe()
        let errors = Pipe()
        child.executableURL = node
        var arguments = [service.path, "--data-root=\(dataRoot.path)"]
        if let legacyWorkspace = configuration.legacyWorkspace {
            arguments.append("--legacy-workspace=\(legacyWorkspace.path)")
        }
        child.arguments = arguments
        child.standardInput = input
        child.standardOutput = output
        child.standardError = errors

        let (stream, continuation) = AsyncStream<Data>.makeStream()
        readContinuation = continuation
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { continuation.finish() } else { continuation.yield(data) }
        }
        // Drain diagnostics without persisting or printing their potentially sensitive content.
        errors.fileHandleForReading.readabilityHandler = { handle in _ = handle.availableData }
        child.terminationHandler = { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.processDidExit(message: "The legal service exited.")
            }
        }

        process = child
        outputHandle = input.fileHandleForWriting
        framer = LegalLineFramer()
        readTask = Task { @MainActor [weak self] in
            for await data in stream {
                guard let self else { return }
                do {
                    for line in try self.framer.append(data) { try self.receive(line: line) }
                } catch {
                    self.failTransport(message: (error as? LocalizedError)?.errorDescription ?? "The legal service protocol failed.")
                    return
                }
            }
        }

        do {
            try child.run()
        } catch {
            output.fileHandleForReading.readabilityHandler = nil
            errors.fileHandleForReading.readabilityHandler = nil
            continuation.finish()
            process = nil
            outputHandle = nil
            throw LegalTransportError.disconnected
        }
    }

    public func request(method: String, params: JSONValue) async throws -> JSONValue {
        guard process?.isRunning == true, outputHandle != nil else { throw LegalTransportError.notRunning }
        let id = "legal-\(UUID().uuidString.lowercased())"
        let message = JSONValue.object(["kind": .string("request"), "id": .string(id), "method": .string(method), "params": params])
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            do {
                try write(message, maximumBytes: Self.maximumRequestLineBytes)
            } catch {
                pending.removeValue(forKey: id)
                continuation.resume(throwing: error)
            }
        }
    }

    public func stop() {
        let child = process
        process = nil
        outputHandle = nil
        readTask?.cancel()
        readTask = nil
        readContinuation?.finish()
        readContinuation = nil
        failPending(with: LegalTransportError.disconnected)
        if child?.isRunning == true { child?.terminate() }
        child?.terminationHandler = nil
        readWaiterCleanup()
    }

    private func readWaiterCleanup() {
        finishStartWaiters(error: LegalTransportError.disconnected)
        isStarting = false
    }

    private func processDidExit(message: String) {
        process = nil
        outputHandle = nil
        readContinuation?.finish()
        readContinuation = nil
        readTask?.cancel()
        readTask = nil
        failPending(with: LegalTransportError.disconnected)
        disconnectionHandler?(message)
    }

    private func failTransport(message: String) {
        failPending(with: LegalTransportError.disconnected)
        disconnectionHandler?(message)
        if process?.isRunning == true { process?.terminate() }
        process = nil
        outputHandle = nil
    }

    private func failPending(with error: any Error) {
        let continuations = pending
        pending.removeAll()
        for continuation in continuations.values { continuation.resume(throwing: error) }
    }

    private func receive(line: Data) throws {
        let message = try JSONDecoder().decode(JSONValue.self, from: line)
        guard let object = message.objectValue, let kind = object["kind"]?.stringValue else {
            throw LegalTransportError.malformedMessage("missing message kind")
        }
        switch kind {
        case "response":
            guard let id = object["id"]?.stringValue, let continuation = pending.removeValue(forKey: id) else { return }
            if let error = object["error"]?.objectValue {
                let code = error["code"]?.stringValue ?? "OPERATION_FAILED"
                let detail = String((error["message"]?.stringValue ?? "The legal service operation failed").prefix(2_000))
                continuation.resume(throwing: LegalTransportError.service(code: code, message: detail))
            } else {
                continuation.resume(returning: object["result"] ?? .null)
            }
        case "stream-event", "notification":
            guard let name = object["name"]?.stringValue else { return }
            let data = object["data"]?.objectValue ?? [:]
            eventHandler?(LegalServiceEvent(kind: LegalServiceEventKind(rawValue: kind) ?? .notification, name: name, data: data))
        case "native-request":
            guard let id = object["id"]?.stringValue, let method = object["method"]?.stringValue else {
                throw LegalTransportError.malformedMessage("invalid native request")
            }
            let request = LegalNativeRequest(id: id, method: method, params: object["params"]?.objectValue ?? [:])
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    guard let handler = self.nativeRequestHandler else { throw LegalRuntimeError.unsupportedNativeMethod(method) }
                    let result = try await handler(request)
                    try? self.write(.object(["kind": .string("native-response"), "id": .string(id), "result": result]), maximumBytes: Self.maximumRequestLineBytes)
                } catch {
                    // Do not marshal arbitrary error text, which could contain credential material.
                    try? self.write(.object([
                        "kind": .string("native-response"), "id": .string(id),
                        "error": .object(["code": .string("NATIVE_HOST_FAILED"), "message": .string("Native host request failed")]),
                    ]), maximumBytes: Self.maximumRequestLineBytes)
                }
            }
        default:
            return
        }
    }

    private func write(_ message: JSONValue, maximumBytes: Int) throws {
        guard let outputHandle, process?.isRunning == true else { throw LegalTransportError.notRunning }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(message)
        guard data.count + 1 <= maximumBytes else {
            throw maximumBytes == 2 * 1_024 * 1_024 ? LegalTransportError.responseLineTooLarge : LegalTransportError.requestLineTooLarge
        }
        data.append(0x0a)
        let payload = data
        writeQueue.async { [weak self] in
            do {
                try outputHandle.write(contentsOf: payload)
            } catch {
                Task { @MainActor [weak self] in self?.failTransport(message: "The legal service input pipe closed.") }
            }
        }
    }
}

public enum LegalKeychainState: String, Sendable {
    case unknown, available, unavailable
}

public struct BrowserConfirmation: Identifiable {
    public let id: UUID
    public let url: URL
    public let host: String
    fileprivate let completion: @MainActor (Bool) -> Void
}

@MainActor
public final class WorkspaceRuntime: ObservableObject {
    @Published public private(set) var snapshot: LegalWorkspaceSnapshot?
    @Published public private(set) var workspaceId = "local-legal"
    @Published public private(set) var statusText = "Not connected"
    @Published public private(set) var streamActivity: [String: String] = [:]
    @Published public private(set) var errorMessage: String?
    @Published public private(set) var ready = false
    @Published public private(set) var nativeAuthRequest: BrowserConfirmation?
    @Published public private(set) var authInProgress = false
    @Published public private(set) var connectedMatilda = false
    @Published public private(set) var keychainState: LegalKeychainState = .unknown

    public let configuration: LegalAppConfiguration
    private let transport: any LegalTransportProviding
    private let keychain: any NativeKeychainStoring
    private var refreshTask: Task<Void, Never>?
    private var browserAuthAllowed = false
    private var authenticatedWorkspaceIds: Set<String> = []
    private var activeRunOrder: [String] = []
    private var activeRunIDs: Set<String> = []
    private var streamTextBases: [String: String] = [:]
    private var streamMessageTargets: [String: (chatId: String, messageId: String)] = [:]

    public private(set) var activeRunId: String?

    public init(
        configuration: LegalAppConfiguration,
        transport: (any LegalTransportProviding)? = nil,
        keychain: (any NativeKeychainStoring)? = nil
    ) {
        self.configuration = configuration
        self.transport = transport ?? LegalServiceTransport(configuration: configuration)
        self.keychain = keychain ?? NativeKeychainStore.shared
        self.transport.eventHandler = { [weak self] event in self?.handle(event: event) }
        self.transport.nativeRequestHandler = { [weak self] request in
            guard let self else { throw LegalRuntimeError.invalidNativeRequest }
            return try await self.handle(nativeRequest: request)
        }
        self.transport.disconnectionHandler = { [weak self] message in
            guard let self else { return }
            self.ready = false
            self.statusText = "Legal service unavailable"
            self.errorMessage = message
            self.resolveBrowserConfirmation(accepted: false)
        }
    }

    public func connect() async throws {
        statusText = "Starting local legal service"
        errorMessage = nil
        do {
            try await transport.start()
            let full = try await transport.request(method: "workspace.fullState", params: .emptyObject)
            let fullSnapshot = try Self.decode(full, as: LegalWorkspaceSnapshot.self)
            if workspaceId == "local-legal", !fullSnapshot.projects.contains(where: { $0.workspaceId == workspaceId }),
               let existingWorkspace = fullSnapshot.projects.first?.workspaceId {
                workspaceId = existingWorkspace
            }
            try await refresh()
            ready = true
            statusText = "Workspace ready"
        } catch {
            ready = false
            record(error: error)
            transport.stop()
            throw error
        }
    }

    public func refresh() async throws {
        do {
            var next = try await requestSnapshot()
            if let projectWorkspace = next.projects.first?.workspaceId, projectWorkspace != workspaceId {
                workspaceId = projectWorkspace
                next = try await requestSnapshot()
            }
            apply(snapshot: next)
            statusText = ready ? "Workspace ready" : "Snapshot received"
            errorMessage = nil
        } catch {
            record(error: error)
            throw error
        }
    }

    public func createProject(name: String, privacy: PrivacyMode = .cloudEnabled) async throws -> String {
        let projectId = Self.id("project")
        try await perform("Creating project") {
            _ = try await self.persistCommand(command: "project.create", fields: ["projectId": .string(projectId), "name": .string(name), "privacy": try Self.encodeValue(privacy)])
        }
        return projectId
    }

    public func newChat(projectId: String? = nil) async throws -> String {
        let chatId = Self.id("chat")
        try await perform("Creating chat") {
            _ = try await self.persistCommand(command: "chat.create", fields: ["chatId": .string(chatId), "projectId": projectId.map(JSONValue.string) ?? .null])
        }
        return chatId
    }

    public func saveDraft(chatId: String, draft: String) async throws {
        try await perform("Saving draft") {
            _ = try await self.persistCommand(command: "draft.set", fields: ["chatId": .string(chatId), "draft": .string(draft)])
        }
    }

    @discardableResult
    public func sendChat(
        chatId: String,
        input: String,
        agentId: String? = nil,
        teamMode: TeamMode? = nil,
        useJev: Bool = true,
        responseMode: ResponseMode? = nil,
        jurisdictions: [String]? = nil
    ) async throws -> String {
        guard !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw LegalRuntimeError.emptyInput }
        guard let original = snapshot?.chats.first(where: { $0.id == chatId }) else { throw LegalRuntimeError.chatUnavailable }
        let selectedAgent = agentId ?? original.agentId
        let selectedTeam = teamMode ?? original.teamMode
        let selectedResponse = responseMode ?? original.responseMode
        let runId = Self.id("run")

        statusText = "Submitting legal turn"
        errorMessage = nil
        do {
            if selectedAgent != original.agentId || selectedTeam != original.teamMode || selectedResponse != original.responseMode {
                var updates: [String: JSONValue] = ["chatId": .string(chatId), "agentId": .string(selectedAgent), "teamMode": try Self.encodeValue(selectedTeam)]
                if let selectedResponse { updates["responseMode"] = try Self.encodeValue(selectedResponse) }
                _ = try await persistCommand(command: "chat.update", fields: updates)
            }
            _ = try await persistCommand(command: "draft.set", fields: ["chatId": .string(chatId), "draft": .string("")])
            let message = LegalMessage(id: Self.id("message"), role: .user, text: input, createdAt: Self.timestamp(), status: .complete)
            _ = try await persistCommand(command: "message.append", fields: ["chatId": .string(chatId), "message": try Self.encodeValue(message)])
            var fields: [String: JSONValue] = [
                "runId": .string(runId), "chatId": .string(chatId), "input": .string(input),
                "agentId": .string(selectedAgent), "teamMode": try Self.encodeValue(selectedTeam), "useJev": .bool(useJev),
            ]
            if let selectedResponse { fields["responseMode"] = try Self.encodeValue(selectedResponse) }
            if let jurisdictions { fields["jurisdictions"] = .array(jurisdictions.map(JSONValue.string)) }
            let result = try await transport.request(method: "agent.execute", params: .object(try scoped(fields)))
            if let status = result["status"]?.stringValue { statusText = "Run \(status)" }
            try await refresh()
            return runId
        } catch {
            record(error: error)
            throw error
        }
    }

    public func saveAgent(_ agent: LegalAgent) async throws {
        try await perform("Saving agent") { _ = try await self.persistCommand(command: "agent.save", fields: ["agent": try Self.encodeValue(agent)]) }
    }

    public func duplicateAgent(agentId: String) async throws -> String {
        let newId = Self.id("agent")
        try await perform("Duplicating agent") {
            _ = try await self.persistCommand(command: "agent.duplicate", fields: ["agentId": .string(agentId), "newId": .string(newId)])
        }
        return newId
    }

    public func saveSkill(_ skill: LegalSkill, assignProjectId: String? = nil) async throws {
        try await perform("Saving skill") {
            var fields: [String: JSONValue] = ["skill": try Self.encodeValue(skill)]
            if let assignProjectId { fields["assignProjectId"] = .string(assignProjectId) }
            _ = try await self.persistCommand(command: "skill.save", fields: fields)
        }
    }

    public func saveWatchlist(_ watchlist: LegalWatchlist) async throws {
        try await perform("Saving watchlist") { _ = try await self.persistCommand(command: "watchlist.save", fields: ["watchlist": try Self.encodeValue(watchlist)]) }
    }

    public func toggleInAppNotifications(_ enabled: Bool) async throws {
        try await perform("Saving notification preference") {
            _ = try await self.persistCommand(command: "updates.preferences.set", fields: ["inAppNotifications": .bool(enabled)])
        }
    }

    @discardableResult
    public func importDocument(
        fileURL: URL,
        projectId: String? = nil,
        chatId: String? = nil,
        name: String? = nil,
        version: String? = nil
    ) async throws -> String {
        guard fileURL.isFileURL else { throw LegalRuntimeError.invalidDocumentURL }
        let resources = try fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard resources.isRegularFile == true else { throw LegalRuntimeError.documentNotRegularFile }
        if let size = resources.fileSize, (size < 0 || size > Self.maximumDocumentBytes) { throw LegalRuntimeError.documentTooLarge }
        let data = try Data(contentsOf: fileURL, options: [.mappedIfSafe])
        guard data.count <= Self.maximumDocumentBytes else { throw LegalRuntimeError.documentTooLarge }
        var fields: [String: JSONValue] = [
            "projectId": projectId.map(JSONValue.string) ?? .null,
            "name": .string(name ?? fileURL.lastPathComponent),
            "bytesBase64": .string(data.base64EncodedString()),
        ]
        if let chatId { fields["chatId"] = .string(chatId) }
        if let version { fields["version"] = .string(version) }
        let result = try await transport.request(method: "document.import", params: .object(try scoped(fields)))
        let document = try Self.decode(result, as: LegalDocument.self)
        guard let dataRoot = configuration.dataRoot else { throw LegalConfigurationError.missingDataRoot }
        let cache = NativeDocumentStore(dataRoot: dataRoot)
        _ = try await Task.detached { try cache.store(data: data, document: document) }.value
        try await refresh()
        return document.id
    }

    @discardableResult
    public func stop() async throws -> Bool {
        guard let runId = activeRunId else { return false }
        let result = try await transport.request(method: "agent.stop", params: .object(["runId": .string(runId)]))
        let stopped = result["stopped"]?.boolValue ?? false
        if stopped { statusText = "Stop requested" }
        return stopped
    }

    public func restoreAuthentication() async throws -> Bool {
        statusText = "Restoring legal authentication"
        errorMessage = nil
        do {
            let result = try await transport.request(method: "auth.restore", params: .object(["workspaceId": .string(workspaceId)]))
            let state = result["state"]?.stringValue.flatMap(LegalConnectionStatus.init(rawValue:)) ?? .disconnected
            if state == .connected { authenticatedWorkspaceIds.insert(workspaceId) } else { authenticatedWorkspaceIds.remove(workspaceId) }
            try await refresh()
            statusText = state == .connected ? "Stored Matilda session restored" : "Matilda is not signed in"
            return state == .connected
        } catch {
            record(error: error)
            throw error
        }
    }

    public func signIn() async throws {
        authInProgress = true
        browserAuthAllowed = true
        statusText = "Starting explicit Matilda sign-in"
        errorMessage = nil
        defer {
            authInProgress = false
            browserAuthAllowed = false
            resolveBrowserConfirmation(accepted: false)
        }
        do {
            let result = try await transport.request(method: "auth.signIn", params: .object(["workspaceId": .string(workspaceId)]))
            guard result["state"]?.stringValue == LegalConnectionStatus.connected.rawValue else { throw LegalTransportError.nativeRequestFailed }
            authenticatedWorkspaceIds.insert(workspaceId)
            try await refresh()
            statusText = connectedMatilda ? "Matilda signed in" : "Matilda sign-in was not confirmed"
        } catch {
            record(error: error)
            throw error
        }
    }

    public func signOut() async throws {
        authInProgress = true
        browserAuthAllowed = false
        defer { authInProgress = false }
        do {
            _ = try await transport.request(method: "auth.logout", params: .object(["workspaceId": .string(workspaceId)]))
            authenticatedWorkspaceIds.remove(workspaceId)
            try await refresh()
            connectedMatilda = false
            statusText = "Matilda signed out"
        } catch {
            record(error: error)
            throw error
        }
    }

    public func checkUpdates(watchlistId: String? = nil) async throws -> LegalUpdateRunResult {
        let result = try await transport.request(method: "updates.check", params: .object(try updatesFields(watchlistId)))
        let typed = try Self.decode(result, as: LegalUpdateRunResult.self)
        try await refresh()
        return typed
    }

    public func testUpdates(watchlistId: String) async throws -> LegalUpdateRunResult {
        let result = try await transport.request(method: "updates.test", params: .object(try updatesFields(watchlistId)))
        let typed = try Self.decode(result, as: LegalUpdateRunResult.self)
        try await refresh()
        return typed
    }

    public func previewUpdates(watchlistId: String? = nil) async throws -> JSONValue {
        try await transport.request(method: "updates.preview", params: .object(try updatesFields(watchlistId)))
    }

    public func digestUpdates(watchlistId: String? = nil) async throws -> LegalUpdatesDigest {
        let result = try await transport.request(method: "updates.digest", params: .object(try updatesFields(watchlistId)))
        return try Self.decode(result, as: LegalUpdatesDigest.self)
    }

    public func recoverUpdates(watchlistId: String? = nil) async throws -> LegalUpdateRunResult {
        let result = try await transport.request(method: "updates.recover", params: .object(try updatesFields(watchlistId)))
        let typed = try Self.decode(result, as: LegalUpdateRunResult.self)
        try await refresh()
        return typed
    }

    public func startUpdates() async throws -> Bool {
        let result = try await transport.request(method: "updates.start", params: .object(["workspaceId": .string(workspaceId)]))
        return result["running"]?.boolValue ?? false
    }

    public func stopUpdates() async throws {
        _ = try await transport.request(method: "updates.stop", params: .object(["workspaceId": .string(workspaceId)]))
    }

    public func requestNativeBrowserConfirmation(url: URL) async throws -> Bool {
        guard browserAuthAllowed && authInProgress else { throw LegalRuntimeError.browserNotPermitted }
        try Self.validateBrowserURL(url)
        guard nativeAuthRequest == nil else { throw LegalRuntimeError.browserConfirmationPending }
        return await withCheckedContinuation { continuation in
            nativeAuthRequest = BrowserConfirmation(id: UUID(), url: url, host: url.host ?? "") { accepted in
                continuation.resume(returning: accepted)
            }
        }
    }

    public func resolveBrowserConfirmation(accepted: Bool) {
        guard let request = nativeAuthRequest else { return }
        nativeAuthRequest = nil
        request.completion(accepted)
    }

    private func handle(nativeRequest request: LegalNativeRequest) async throws -> JSONValue {
        switch request.method {
        case "host.getKeychain":
            let (_, scope, key) = try Self.keychainParameters(request.params)
            let data = try await checkedKeychain { try await self.keychain.getData(scope: scope, key: key) }
            guard let data else { return .null }
            guard let value = String(data: data, encoding: .utf8) else { throw LegalRuntimeError.invalidNativeKeychainValue }
            return .string(value)
        case "host.setKeychain":
            let (params, scope, key) = try Self.keychainParameters(request.params)
            guard let encoded = params["value"]?.stringValue else { throw LegalRuntimeError.invalidNativeRequest }
            _ = try await checkedKeychain {
                try await self.keychain.setData(Data(encoded.utf8), scope: scope, key: key)
                return true
            }
            return .null
        case "host.removeKeychain":
            let (_, scope, key) = try Self.keychainParameters(request.params)
            _ = try await checkedKeychain {
                try await self.keychain.deleteData(scope: scope, key: key)
                return true
            }
            return .null
        case "host.openBrowser":
            guard browserAuthAllowed && authInProgress, let rawURL = request.params["url"]?.stringValue else { throw LegalRuntimeError.browserNotPermitted }
            // URLComponents permits URL validation without adding credentials or relaxing the HTTPS requirement.
            guard let url = URL(string: rawURL) else { throw LegalRuntimeError.invalidBrowserURL }
            try Self.validateBrowserURL(url)
            let accepted = try await requestNativeBrowserConfirmation(url: url)
            guard accepted else { throw LegalRuntimeError.browserConfirmationRejected }
            guard NSWorkspace.shared.open(url) else { throw LegalRuntimeError.browserOpenFailed }
            return .null
        default:
            throw LegalRuntimeError.unsupportedNativeMethod(request.method)
        }
    }

    private func handle(event: LegalServiceEvent) {
        let data = event.data
        switch event.name {
        case "workspace.changed", "updates.changed":
            scheduleRefresh()
        case "auth.authority":
            if let state = data["state"]?.stringValue { statusText = "Matilda sign-in: \(state)" }
        case "service.fatal":
            ready = false
            errorMessage = String((data["message"]?.stringValue ?? "The legal service failed").prefix(2_000))
            statusText = "Legal service failed"
        case "run.started":
            guard let runId = data["runId"]?.stringValue else { return }
            if !activeRunIDs.contains(runId) {
                activeRunIDs.insert(runId)
                activeRunOrder.append(runId)
            }
            activeRunId = runId
            streamActivity[runId] = ""
            statusText = "Legal turn running"
        case "run.message.delta":
            guard event.kind == .streamEvent, let runId = data["runId"]?.stringValue, let delta = data["delta"]?.stringValue,
                  let chatId = data["chatId"]?.stringValue, let messageId = data["messageId"]?.stringValue else { return }
            if streamMessageTargets[runId] == nil {
                let existingText = snapshot?.chats.first(where: { $0.id == chatId })?.messages.first(where: { $0.id == messageId })?.text ?? ""
                streamTextBases[runId] = existingText
                streamActivity[runId] = existingText
            }
            streamMessageTargets[runId] = (chatId, messageId)
            streamActivity[runId, default: streamTextBases[runId] ?? ""] += delta
            updateStreamingMessage(runId: runId)
        case "run.stop.requested":
            if data["runId"]?.stringValue == activeRunId { statusText = "Stop requested" }
        case "run.finished":
            guard let runId = data["runId"]?.stringValue else { return }
            activeRunIDs.remove(runId)
            activeRunOrder.removeAll { $0 == runId }
            activeRunId = activeRunOrder.last
            streamTextBases.removeValue(forKey: runId)
            streamMessageTargets.removeValue(forKey: runId)
            if let status = data["status"]?.stringValue { statusText = "Run \(status)" }
        default:
            return
        }
    }

    private func requestSnapshot() async throws -> LegalWorkspaceSnapshot {
        let value = try await transport.request(method: "workspace.snapshot", params: .object(["workspaceId": .string(workspaceId)]))
        return try Self.decode(value, as: LegalWorkspaceSnapshot.self)
    }

    private func persistCommand(command: String, fields: [String: JSONValue]) async throws -> LegalWorkspaceSnapshot {
        let result = try await transport.request(method: "workspace.apply", params: .object(try scoped(fields, type: command)))
        let next = try Self.decode(result, as: LegalWorkspaceSnapshot.self)
        apply(snapshot: next)
        return next
    }

    private func scoped(_ fields: [String: JSONValue], type: String? = nil) throws -> [String: JSONValue] {
        var scoped = fields
        scoped["workspaceId"] = .string(workspaceId)
        if let type { scoped["type"] = .string(type) }
        return scoped
    }

    private func updatesFields(_ watchlistId: String?) throws -> [String: JSONValue] {
        var fields = try scoped([:])
        if let watchlistId { fields["watchlistId"] = .string(watchlistId) }
        return fields
    }

    private func apply(snapshot next: LegalWorkspaceSnapshot) {
        var next = next
        // A late snapshot must not erase genuine deltas for a still-active stream.
        for (runId, target) in streamMessageTargets where activeRunIDs.contains(runId) {
            guard let partial = streamActivity[runId], let chatIndex = next.chats.firstIndex(where: { $0.id == target.chatId }),
                  let messageIndex = next.chats[chatIndex].messages.firstIndex(where: { $0.id == target.messageId }) else { continue }
            next.chats[chatIndex].messages[messageIndex].text = partial
            next.chats[chatIndex].messages[messageIndex].status = .streaming
        }
        snapshot = next
        connectedMatilda = authenticatedWorkspaceIds.contains(workspaceId) && next.connections.contains { $0.provider == .matilda && $0.status == .connected }
    }

    @discardableResult
    public func applyCommand(command: String, fields: [String: JSONValue]) async throws -> LegalWorkspaceSnapshot {
        try await persistCommand(command: command, fields: fields)
    }

    public func present(error: any Error) {
        record(error: error)
    }

    public func shutdown() {
        refreshTask?.cancel()
        transport.stop()
        resolveBrowserConfirmation(accepted: false)
    }

    private func updateStreamingMessage(runId: String) {
        guard var current = snapshot, let target = streamMessageTargets[runId], let text = streamActivity[runId],
              let chatIndex = current.chats.firstIndex(where: { $0.id == target.chatId }),
              let messageIndex = current.chats[chatIndex].messages.firstIndex(where: { $0.id == target.messageId }) else { return }
        current.chats[chatIndex].messages[messageIndex].text = text
        current.chats[chatIndex].messages[messageIndex].status = .streaming
        snapshot = current
    }

    private func scheduleRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do { try await self.refresh() } catch { self.record(error: error) }
        }
    }

    private func perform(_ activity: String, _ work: () async throws -> Void) async throws {
        statusText = activity
        errorMessage = nil
        do {
            try await work()
            statusText = "Workspace ready"
        } catch {
            record(error: error)
            throw error
        }
    }

    private func checkedKeychain<T>(_ operation: () async throws -> T) async throws -> T {
        do {
            let value = try await operation()
            keychainState = .available
            return value
        } catch {
            keychainState = .unavailable
            throw error
        }
    }

    private func record(error: any Error) {
        let description = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        errorMessage = String(description.prefix(2_000))
        statusText = "Legal operation failed"
    }

    private static func keychainParameters(_ params: [String: JSONValue]) throws -> ([String: JSONValue], String, String) {
        guard let scope = params["scope"]?.stringValue, let key = params["key"]?.stringValue,
              NativeKeychainStore.isValidScope(scope), key == NativeKeychainStore.tokensKey else { throw LegalRuntimeError.invalidNativeRequest }
        return (params, scope, key)
    }

    private static func validateBrowserURL(_ url: URL) throws {
        guard url.scheme?.lowercased() == "https", let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.host?.isEmpty == false, components.user == nil, components.password == nil else { throw LegalRuntimeError.invalidBrowserURL }
    }

    private static func encodeValue<T: Encodable>(_ value: T) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
    }

    private static func decode<T: Decodable>(_ value: JSONValue, as type: T.Type) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
    }

    nonisolated private static func id(_ prefix: String) -> String {
        "\(prefix)-\(UUID().uuidString.lowercased())"
    }

    private static func timestamp() -> String {
        ISO8601DateFormatter().string(from: Date())
    }

    private static let maximumDocumentBytes = 24 * 1_024 * 1_024
}
