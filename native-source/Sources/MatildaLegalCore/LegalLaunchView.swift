import SwiftUI
import AppKit

public enum WorkspaceRoute: String, CaseIterable, Identifiable {
    case chats, projects, files, skills, agents, updates, settings
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .chats: "Chats"
        case .projects: "Projects"
        case .files: "Files"
        case .skills: "Skills"
        case .agents: "Agents"
        case .updates: "Legal Updates"
        case .settings: "Settings"
        }
    }
}

public extension Notification.Name {
    static let matildaNewChat = Notification.Name("matilda.legal.new-chat")
    static let matildaSearch = Notification.Name("matilda.legal.search")
}

typealias NativeOperation = @MainActor () async throws -> Void
typealias NativeAction = @MainActor (@escaping NativeOperation) -> Void

public struct LegalLaunchView: View {
    @EnvironmentObject private var runtime: WorkspaceRuntime
    @State private var route: WorkspaceRoute? = .chats
    @State private var selectedChatId: String?
    @State private var selectedProjectId: String?
    @State private var selectedDocumentId: String?
    @State private var selectedCitation: Citation?
    @State private var inspectorOpen = false
    @State private var inspectorTab = InspectorTab.documents
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var creatingAgent = false
    @State private var creatingWatchlist = false
    @State private var settingsConnections = false
    @State private var selectedRouteBeforeSettings: WorkspaceRoute?
    @State private var showArchived = false

    public init() {}

    private var snapshot: LegalWorkspaceSnapshot? { runtime.snapshot }
    private var searchPhrase: String { search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    private var activeChat: LegalChat? {
        guard let snapshot else { return nil }
        if let chat = snapshot.chats.first(where: { $0.id == selectedChatId && !$0.archived }) { return chat }
        return snapshot.chats.filter { !$0.archived }.last
    }
    private var activeProject: LegalProject? {
        let id = activeChat?.projectId ?? selectedProjectId
        return snapshot?.projects.first { $0.id == id && !$0.archived }
    }
    private var selectedDocument: LegalDocument? {
        snapshot?.documents.first { $0.id == selectedDocumentId }
    }
    private var perform: NativeAction {
        { operation in
            Task { @MainActor in
                do { try await operation() } catch { runtime.present(error: error) }
            }
        }
    }

    public var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                .navigationSplitViewColumnWidth(min: 220, ideal: 258, max: 330)
        } detail: {
            HStack(spacing: 0) {
                mainView
                    .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
                if inspectorOpen {
                    Divider()
                    InspectorView(
                        tab: $inspectorTab, document: selectedDocument, citation: selectedCitation,
                        tasks: snapshot?.tasks ?? [], jevRuns: snapshot?.jevRuns ?? [],
                        documents: snapshot?.documents ?? [], chatId: activeChat?.id,
                        runtime: runtime, onSelectDocument: { id in selectedDocumentId = id }
                    )
                    .frame(width: 310)
                }
            }
            .navigationTitle(activeChat?.title ?? "Matilda Legal")
            .toolbar {
                ToolbarItemGroup {
                    Button { newChat() } label: { Label("New chat", systemImage: "square.and.pencil") }
                    Button { importDocument() } label: { Label("Import document", systemImage: "plus") }
                    Button { inspectorOpen.toggle() } label: { Label("Documents and activity", systemImage: "sidebar.trailing") }
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Image(systemName: runtime.ready ? "internaldrive" : "exclamationmark.circle")
                    Text(runtime.statusText)
                    Spacer()
                    Text(activeProject?.name ?? "General chat")
                    Text(activeChat?.executionLocation == .localOnly ? "Local review" : "Matilda hosted selection")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(.bar)
            }
        }
        .frame(minWidth: 860, minHeight: 560)
        .background(Color(nsColor: .windowBackgroundColor))
        .task { perform { try await runtime.connect() } }
        .focusedValue(\.nativeSearchFocus, Binding(get: { searchFocused }, set: { searchFocused = $0 }))
        .onReceive(NotificationCenter.default.publisher(for: .matildaNewChat)) { notification in
            route = .chats
            if let id = notification.userInfo?["chatId"] as? String {
                selectedChatId = id
                selectedProjectId = snapshot?.chats.first { $0.id == id }?.projectId
            } else { newChat() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .matildaSearch)) { _ in searchFocused = true }
        .errorBanner(runtime.errorMessage)
        .sheet(item: Binding(get: { runtime.nativeAuthRequest }, set: { value in
            if value == nil { runtime.resolveBrowserConfirmation(accepted: false) }
        })) { request in
            VStack(alignment: .leading, spacing: 18) {
                Label("Open Matilda sign-in?", systemImage: "person.badge.key")
                    .font(.title2.weight(.semibold))
                Text("Use the supported Maincode sign-in flow. The browser opens on \(request.host); your credentials are not shown in this workspace.")
                    .fixedSize(horizontal: false, vertical: true)
                Text("A separate Keychain credential is used for this legal workspace. Existing Matilda credentials are not read.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Cancel") { runtime.resolveBrowserConfirmation(accepted: false) }
                    Spacer()
                    Button("Open Matilda sign-in") { runtime.resolveBrowserConfirmation(accepted: true) }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(24)
            .frame(width: 440)
        }
        .sheet(isPresented: $creatingAgent) {
            AgentBuilderView(agent: nil, workspaceId: runtime.workspaceId, projectId: activeProject?.id, perform: perform)
                .environmentObject(runtime)
                .frame(minWidth: 930, minHeight: 700)
        }
        .sheet(isPresented: $creatingWatchlist) {
            WatchlistEditorView(watchlist: nil, perform: perform)
                .environmentObject(runtime)
                .frame(minWidth: 820, minHeight: 720)
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                MatildaBrandMark().frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Matilda").font(.headline)
                    Text("Legal workspace").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Label("Native", systemImage: "macwindow").font(.caption2).foregroundStyle(.secondary)
            }
            .padding(16)
            List(selection: $route) {
                Button("New chat") { newChat() }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.primary)
                ForEach(WorkspaceRoute.allCases) { item in
                    Label(item.title, systemImage: item.icon).tag(Optional(item))
                }
                let projects = (snapshot?.projects ?? []).filter {
                    !$0.archived && (searchPhrase.isEmpty || $0.name.lowercased().contains(searchPhrase))
                }
                if !projects.isEmpty {
                    Section("Projects") {
                        ForEach(projects) { project in
                            Button {
                                selectedProjectId = project.id
                                route = .projects
                            } label: { Label(project.name, systemImage: "folder") }
                                .buttonStyle(.plain)
                        }
                    }
                }
                let recentChats = (snapshot?.chats ?? []).filter {
                    !$0.archived && (searchPhrase.isEmpty || $0.title.lowercased().contains(searchPhrase))
                }.sorted { $0.updatedAt > $1.updatedAt }
                let pinned = recentChats.filter { $0.pinned }
                let unpinned = recentChats.filter { !$0.pinned }
                if !pinned.isEmpty {
                    Section("Pinned") { ForEach(pinned) { chatRow($0) } }
                }
                if !unpinned.isEmpty {
                    Section("Recent chats") { ForEach(unpinned) { chatRow($0) } }
                }
                Toggle("Show archived chats", isOn: $showArchived)
                let archivedChats = (snapshot?.chats ?? []).filter {
                    $0.archived && (searchPhrase.isEmpty || $0.title.lowercased().contains(searchPhrase))
                }.sorted { $0.updatedAt > $1.updatedAt }
                if showArchived && !archivedChats.isEmpty {
                    Section("Archived chats") { ForEach(archivedChats) { chatRow($0) } }
                }
                if !searchPhrase.isEmpty && projects.isEmpty && recentChats.isEmpty && (!showArchived || archivedChats.isEmpty) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("No chat or project titles match your search")
                        Text("Only chat and project titles are searched.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .listStyle(.sidebar)
            .searchable(text: $search, placement: .sidebar, prompt: "Search chat and project titles")
            .focused($searchFocused)
            HStack {
                Image(systemName: runtime.connectedMatilda ? "checkmark.circle" : "person.crop.circle.badge.questionmark")
                Text(runtime.connectedMatilda ? "SDK session available" : "Matilda sign-in optional")
                    .font(.caption)
                Spacer()
                Button { route = .settings; settingsConnections = true } label: { Image(systemName: "gearshape") }
                    .buttonStyle(.plain)
                    .help("Settings and Connections")
            }
            .padding(14)
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    @ViewBuilder private var mainView: some View {
        let matching = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch route ?? .chats {
        case .chats:
            ChatWorkspaceView(chat: activeChat, perform: perform, onCitation: { citation in
                selectedCitation = citation
                selectedDocumentId = citation.documentId
                inspectorTab = citation.documentId == nil ? .sources : .documents
                inspectorOpen = true
            })
        case .projects:
            ProjectsView(projectId: $selectedProjectId, selectedChatId: $selectedChatId, filter: matching, perform: perform) {
                let id = try await runtime.newChat(projectId: selectedProjectId)
                selectedChatId = id
                route = .chats
            }
        case .files:
            FileLibraryView(selectedDocumentId: $selectedDocumentId, selectedProjectId: activeProject?.id, chatId: activeChat?.id, filter: matching, perform: perform)
        case .skills:
            SkillsView(projectId: activeProject?.id, perform: perform)
        case .agents:
            AgentsView(projectId: activeProject?.id, perform: perform)
        case .updates:
            LegalUpdatesView(createWatchlist: { creatingWatchlist = true }, openConnections: { route = .settings; settingsConnections = true }, perform: perform)
        case .settings:
            SettingsView(openConnections: $settingsConnections, perform: perform)
        }
    }

    private func chatRow(_ chat: LegalChat) -> some View {
        Button {
            guard !chat.archived else { return }
            selectedChatId = chat.id
            selectedProjectId = chat.projectId
            route = .chats
        } label: {
            HStack {
                Image(systemName: chat.archived ? "archivebox" : chat.pinned ? "pin.fill" : "bubble.left")
                Text(chat.title).lineLimit(1)
                Spacer()
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Rename") { rename(chat) }
            Button(chat.pinned ? "Unpin" : "Pin") { setPinned(chat) }
            Menu("Move to") {
                Button("General") { move(chat, to: nil) }.disabled(chat.projectId == nil)
                ForEach((snapshot?.projects ?? []).filter { !$0.archived && $0.id != chat.projectId }) { project in
                    Button(project.name) { move(chat, to: project.id) }
                }
            }
            Divider()
            if chat.archived {
                Button("Restore chat") { setArchived(chat, archived: false) }
            } else {
                Button("Archive chat") { setArchived(chat, archived: true) }
            }
        }
    }

    private func rename(_ chat: LegalChat) {
        let alert = NSAlert()
        alert.messageText = "Rename chat"
        let field = NSTextField(string: chat.title)
        field.frame.size.width = 280
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let title = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            let validation = NSAlert()
            validation.alertStyle = .warning
            validation.messageText = "Chat name cannot be blank"
            validation.runModal()
            return
        }
        perform {
            try await runtime.applyCommand(command: "chat.update", fields: ["chatId": .string(chat.id), "title": .string(title)])
        }
    }

    private func setPinned(_ chat: LegalChat) {
        perform {
            try await runtime.applyCommand(command: "chat.update", fields: ["chatId": .string(chat.id), "pinned": .bool(!chat.pinned)])
        }
    }

    private func move(_ chat: LegalChat, to projectId: String?) {
        perform {
            // Empty carry list changes chat membership without moving files or widening document access.
            try await runtime.applyCommand(command: "chat.move", fields: [
                "chatId": .string(chat.id),
                "targetProjectId": projectId.map(JSONValue.string) ?? .null,
                "carryDocumentIds": .array([]),
            ])
            selectedProjectId = projectId
        }
    }

    private func setArchived(_ chat: LegalChat, archived: Bool) {
        perform {
            try await runtime.applyCommand(command: "chat.update", fields: ["chatId": .string(chat.id), "archived": .bool(archived)])
            if !archived {
                selectedChatId = chat.id
                selectedProjectId = chat.projectId
                route = .chats
            }
        }
    }

    private func newChat() {
        perform {
            let id = try await runtime.newChat(projectId: selectedProjectId ?? activeChat?.projectId)
            selectedChatId = id
            selectedProjectId = selectedProjectId ?? activeChat?.projectId
            route = .chats
        }
    }

    private func importDocument() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.data]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.title = "Import a legal document"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        perform {
            let id = try await runtime.importDocument(fileURL: url, projectId: activeProject?.id, chatId: activeChat?.id)
            selectedDocumentId = id
            inspectorTab = .documents
            inspectorOpen = true
        }
    }
}

private extension WorkspaceRoute {
    var icon: String {
        switch self {
        case .chats: "bubble.left.and.bubble.right"
        case .projects: "folder"
        case .files: "doc.on.doc"
        case .skills: "sparkles"
        case .agents: "person.2"
        case .updates: "bell"
        case .settings: "gearshape"
        }
    }
}

private struct NativeSearchFocusKey: FocusedValueKey { typealias Value = Binding<Bool> }
extension FocusedValues {
    var nativeSearchFocus: Binding<Bool>? {
        get { self[NativeSearchFocusKey.self] }
        set { self[NativeSearchFocusKey.self] = newValue }
    }
}
