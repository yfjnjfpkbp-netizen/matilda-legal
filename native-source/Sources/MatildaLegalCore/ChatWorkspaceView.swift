import SwiftUI
import AppKit

struct ChatWorkspaceView: View {
    let chat: LegalChat?
    let perform: NativeAction
    let onCitation: (Citation) -> Void
    @EnvironmentObject private var runtime: WorkspaceRuntime
    @State private var draft = ""
    @State private var agentId = "general-chat"
    @State private var teamMode: TeamMode = .single
    @State private var responseMode: ResponseMode = .auto
    @State private var useJev = false
    @State private var draftTask: Task<Void, Never>?
    @FocusState private var composerFocused: Bool

    private var agents: [LegalAgent] {
        (runtime.snapshot?.agents ?? []).filter { !$0.temporary && $0.kind != .temporary }
    }
    private var selectedAgent: LegalAgent? { agents.first { $0.id == agentId } }

    var body: some View {
        Group {
            if let chat {
                VStack(spacing: 0) {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 18) {
                                if chat.messages.isEmpty {
                                    VStack(spacing: 14) {
                                        Spacer(minLength: 90)
                                        Image(systemName: chat.projectId == nil ? "bubble.left.and.bubble.right" : "folder.badge.questionmark")
                                            .font(.system(size: 34))
                                            .foregroundStyle(.secondary)
                                        Text(chat.projectId == nil ? "Start a general chat" : "Ask about this project")
                                            .font(.title2.weight(.semibold))
                                        Text("Ask across any field or jurisdiction, or review your permitted files. Sources and document coverage remain visible.")
                                            .multilineTextAlignment(.center)
                                            .foregroundStyle(.secondary)
                                            .frame(maxWidth: 510)
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                                ForEach(chat.messages) { message in
                                    MessageCard(message: message, perform: perform, onCitation: onCitation) { text in
                                        draft = text
                                        composerFocused = true
                                    }
                                    .id(message.id)
                                }
                            }
                            .padding(24)
                            .frame(maxWidth: .infinity)
                        }
                        .onChange(of: chat.messages.count) { _ in
                            if let id = chat.messages.last?.id { proxy.scrollTo(id, anchor: .bottom) }
                        }
                        .onChange(of: chat.messages.last?.text) { _ in
                            if let id = chat.messages.last?.id { proxy.scrollTo(id, anchor: .bottom) }
                        }
                    }
                    Divider()
                    composer(chat)
                        .padding(16)
                        .background(.regularMaterial)
                }
            } else {
                VStack(spacing: 15) {
                    Image(systemName: "square.and.pencil").font(.system(size: 32)).foregroundStyle(.secondary)
                    Text("Choose New chat").font(.title2.weight(.semibold))
                    Text("Global chats are independent. A project chat inherits that project's instructions, file permissions and skills.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 450)
                    Button("New general chat") {
                        perform {
                            let id = try await runtime.newChat()
                            NotificationCenter.default.post(name: .matildaNewChat, object: nil, userInfo: ["chatId": id])
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!runtime.ready)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { restore(chat) }
        .onChange(of: chat?.id) { _ in restore(chat) }
        .onDisappear { draftTask?.cancel() }
    }

    private func restore(_ chat: LegalChat?) {
        guard let chat else { return }
        draft = chat.draft
        agentId = chat.agentId
        teamMode = chat.teamMode
        responseMode = chat.responseMode ?? .auto
        useJev = agents.first { $0.id == chat.agentId }?.useJev ?? false
        composerFocused = chat.messages.isEmpty
    }

    private func composer(_ chat: LegalChat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack(alignment: .topLeading) {
                if draft.isEmpty {
                    Text("Ask a legal question or ask about this project's documents…")
                        .foregroundStyle(.secondary)
                        .padding(.top, 9)
                        .padding(.leading, 8)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $draft)
                    .font(.body)
                    .focused($composerFocused)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 2)
            }
            .frame(minHeight: 65, maxHeight: 180)
            .padding(6)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.separator))
            .onChange(of: draft) { value in
                draftTask?.cancel()
                draftTask = Task {
                    do {
                        try await Task.sleep(nanoseconds: 400_000_000)
                        if !Task.isCancelled { try await runtime.saveDraft(chatId: chat.id, draft: value) }
                    } catch {
                        if !(error is CancellationError) { runtime.present(error: error) }
                    }
                }
            }
            HStack(spacing: 12) {
                Picker("Agent", selection: $agentId) {
                    ForEach(agents) { agent in Text(agent.name).tag(agent.id) }
                }
                .labelsHidden()
                .frame(maxWidth: 200)
                Picker("Team", selection: $teamMode) {
                    Text("Single agent").tag(TeamMode.single)
                    Text("Auto team").tag(TeamMode.auto)
                }
                .labelsHidden()
                .frame(width: 112)
                Picker("Depth", selection: $responseMode) {
                    Text("Auto").tag(ResponseMode.auto)
                    Text("Instant").tag(ResponseMode.instant)
                    Text("Deep").tag(ResponseMode.deep)
                }
                .labelsHidden()
                .frame(width: 80)
                if selectedAgent?.kind != .generalChat {
                    Toggle("Use Jev", isOn: $useJev).toggleStyle(.switch)
                }
                Spacer()
                if runtime.activeRunId != nil {
                    Button("Stop") { perform { _ = try await runtime.stop() } }
                }
                Button { send() } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 28))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.return, modifiers: [.command])
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !runtime.ready || runtime.activeRunId != nil)
                .help("Send with ⌘↩")
            }
            .controlSize(.small)
            HStack {
                Text(selectedAgent?.name ?? "General chat")
                Text("·")
                Text(chat.executionLocation == .localOnly ? "local-only" : "Matilda hosted selection")
                if useJev { Text("· official Jev requested") }
                if !runtime.connectedMatilda && chat.executionLocation == .matildaHosted {
                    Text("· sign in before a hosted turn")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .task(id: chat.id) { if chat.messages.isEmpty { composerFocused = true } }
    }

    private func send() {
        guard let chat else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        perform {
            _ = try await runtime.sendChat(chatId: chat.id, input: text, agentId: agentId, teamMode: teamMode, useJev: useJev, responseMode: responseMode)
        }
    }
}

struct MessageCard: View {
    let message: LegalMessage
    let perform: NativeAction
    let onCitation: (Citation) -> Void
    let repeatQuestion: (String) -> Void
    @EnvironmentObject private var runtime: WorkspaceRuntime

    var body: some View {
        VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 8) {
            HStack {
                if message.role == .assistant {
                    Image(systemName: "sparkles")
                    Text("Matilda")
                } else { Spacer(); Text("You") }
                if message.status != .complete {
                    Text(message.status.rawValue).foregroundStyle(message.status == .failed ? .red : .orange)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            NativeMarkdownText(message.text)
                .textSelection(.enabled)
                .padding(message.role == .user ? 14 : 0)
                .background(message.role == .user ? Color.accentColor.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 12))
            HStack(spacing: 8) {
                Button { copy(message.text) } label: { Image(systemName: "doc.on.doc") }
                    .buttonStyle(.plain).help("Copy answer")
                if message.role == .user {
                    Button { repeatQuestion(message.text) } label: { Image(systemName: "pencil.line") }
                        .buttonStyle(.plain).help("Edit and resend")
                }
                if message.role == .assistant {
                    Button { saveAnswer() } label: { Image(systemName: "square.arrow.down") }
                        .buttonStyle(.plain).help("Save answer as Markdown")
                    Text(actualLabel).font(.caption).foregroundStyle(.secondary)
                }
            }
            if let citations = message.citations, !citations.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(citations, id: \.id) { citation in
                        Button { onCitation(citation) } label: {
                            HStack {
                                Image(systemName: citation.documentId == nil ? "link" : "doc.text")
                                Text(citationLabel(citation)).lineLimit(2)
                            }
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
        }
        .frame(maxWidth: 780, alignment: message.role == .user ? .trailing : .leading)
        .frame(maxWidth: .infinity, alignment: message.role == .user ? .trailing : .leading)
        .contextMenu {
            Button("Copy") { copy(message.text) }
            if message.role == .user { Button("Edit and resend") { repeatQuestion(message.text) } }
        }
    }

    private var actualLabel: String {
        switch message.actual {
        case .hosted: "Hosted Matilda response"
        case .local: "Local extractive review"
        case .simulated: "Simulated response"
        case nil: "Response status not inferred"
        }
    }

    private func citationLabel(_ citation: Citation) -> String {
        var parts = [citation.title]
        if let pinpoint = citation.pinpoint { parts.append(pinpoint) }
        if let clause = citation.clause { parts.append(clause) }
        if let page = citation.page { parts.append("Page \(page)") }
        if let version = citation.versionOrDate { parts.append(version) }
        return parts.joined(separator: " · ")
    }

    private func copy(_ text: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
    }

    private func saveAnswer() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Matilda legal review.md"
        panel.allowedContentTypes = [.plainText]
        panel.begin { result in
            guard result == .OK, let url = panel.url else { return }
            do { try message.text.data(using: .utf8)?.write(to: url, options: .atomic) }
            catch { Task { @MainActor in runtime.present(error: error) } }
        }
    }
}

struct NativeMarkdownText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                if section.hasPrefix("```") {
                    ScrollView(.horizontal) {
                        Text(section).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                    }
                    .padding(12)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                } else {
                    Text(markdown(section)).font(.body)
                }
            }
        }
    }

    private var sections: [String] {
        var output: [String] = []
        var current: [String] = []
        var inCode = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if line.hasPrefix("```") {
                current.append(line)
                if inCode || current.count > 1 {
                    if inCode { output.append(current.joined(separator: "\n")); current = [] }
                    inCode.toggle()
                } else { inCode = true }
            } else if inCode || !line.trimmingCharacters(in: .whitespaces).isEmpty { current.append(line) }
            else if !current.isEmpty { output.append(current.joined(separator: "\n")); current = [] }
        }
        if !current.isEmpty { output.append(current.joined(separator: "\n")) }
        return output
    }

    private func markdown(_ value: String) -> AttributedString {
        (try? AttributedString(markdown: value)) ?? AttributedString(value)
    }
}
