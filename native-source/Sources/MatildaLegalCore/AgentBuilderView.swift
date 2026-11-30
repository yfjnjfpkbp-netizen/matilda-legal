import SwiftUI

struct AgentsView: View {
    @EnvironmentObject private var runtime: WorkspaceRuntime
    let projectId: String?
    let perform: NativeAction
    @State private var editor: AgentSelection?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            NativePageHeading(title: "Agents", subtitle: "Keep the lead agent in control, with explicit sources and read-only tools") {
                Button("New agent") { editor = AgentSelection(id: nil) }.buttonStyle(.borderedProminent)
            }
            if let agents = runtime.snapshot?.agents.filter({ !$0.temporary && $0.kind != .temporary }), !agents.isEmpty {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 16)], spacing: 16) {
                        ForEach(agents) { agent in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(agent.name).font(.title3.weight(.semibold))
                                Text(agent.instructions).font(.callout).foregroundStyle(.secondary).lineLimit(5)
                                if agent.useJev { Label("Use official Jev", systemImage: "checkmark.circle").font(.caption) }
                                Label("\(agent.fileIds.count) selected files · \(agent.skillIds.count) skills", systemImage: "folder").font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                HStack {
                                    Button(agent.workspaceId == nil ? "Duplicate & edit" : "Edit") { editor = AgentSelection(id: agent.id) }
                                    Button("Duplicate") { duplicate(agent.id) }.buttonStyle(.borderless)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(18)
                            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }.padding(24)
                }
            } else { NativeEmptyState(title: "Preparing agents", detail: "Built-in agents load from the durable workspace, not from a simulated model registry.") }
        }
        .sheet(item: $editor) { selection in
            AgentBuilderView(agent: runtime.snapshot?.agents.first { $0.id == selection.id }, workspaceId: runtime.workspaceId, projectId: projectId, perform: perform)
                .environmentObject(runtime)
                .frame(minWidth: 940, minHeight: 740)
        }
    }

    private func duplicate(_ id: String) {
        perform { let created = try await runtime.duplicateAgent(agentId: id); editor = AgentSelection(id: created) }
    }
}

struct AgentSelection: Identifiable { let id: String? }

struct AgentBuilderView: View {
    @EnvironmentObject private var runtime: WorkspaceRuntime
    @Environment(\.dismiss) private var dismiss
    let perform: NativeAction
    let projectId: String?
    @State private var model: LegalAgent
    @State private var readOnly: Bool
    @State private var publicURLs = ""
    @State private var projectFiles: Bool
    @State private var testChatId: String?
    @State private var testQuestion = ""

    init(agent: LegalAgent?, workspaceId: String, projectId: String?, perform: @escaping NativeAction, initialSkillId: String? = nil) {
        self.perform = perform
        self.projectId = projectId
        let now = ISO8601DateFormatter().string(from: Date())
        let template = agent ?? LegalAgent(id: "agent-\(UUID().uuidString.lowercased())", workspaceId: workspaceId, name: "", kind: .custom, instructions: "", sources: [], readOnlyTools: [], fileIds: [], skillIds: initialSkillId.map { [$0] } ?? [], answerStyle: "Direct answer, supporting passages, practical effect and remaining uncertainty", useJev: false, temporary: false, createdAt: now, updatedAt: now)
        _model = State(initialValue: template)
        _readOnly = State(initialValue: agent?.workspaceId == nil)
        _projectFiles = State(initialValue: agent?.sources.contains("project-files") ?? false)
        _publicURLs = State(initialValue: agent?.allowedPublicUrls?.joined(separator: "\n") ?? "")
    }

    private var testChat: LegalChat? { runtime.snapshot?.chats.first { $0.id == testChatId } }

    var body: some View {
        VStack(spacing: 0) {
            HStack { Text(model.name.isEmpty ? "New legal agent" : model.name).font(.title2.bold()); Spacer(); Button("Close") { dismiss() } }.padding(18)
            Divider()
            HStack(alignment: .top, spacing: 0) {
                editorPane.frame(width: 390)
                Divider()
                VStack(alignment: .leading, spacing: 16) {
                    Text("Test chat").font(.title2.bold())
                    if let testChat {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                ForEach(testChat.messages) { message in
                                    NativeMarkdownText(message.text)
                                        .textSelection(.enabled)
                                        .padding(12)
                                        .frame(maxWidth: .infinity, alignment: message.role == .user ? .trailing : .leading)
                                        .background(message.role == .user ? Color.accentColor.opacity(0.08) : Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                                }
                            }
                        }
                    } else {
                        Spacer()
                        Text("Test the saved role with the same permissions and execution path as ordinary chat. No answer is pre-filled.")
                            .foregroundStyle(.secondary)
                    }
                    TextEditor(text: $testQuestion).frame(height: 70).border(.separator)
                    HStack {
                        Text("Project: \(runtime.snapshot?.projects.first { $0.id == projectId }?.name ?? "none selected")").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Save & test") { startTest(alsoSend: !testQuestion.isEmpty) }.buttonStyle(.borderedProminent)
                    }
                }
                .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var editorPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if readOnly {
                    Text("Built-in template. Duplicate it before changing its instructions or grants.").font(.caption).foregroundStyle(.secondary)
                    Button("Duplicate this agent") {
                        perform {
                            let id = try await runtime.duplicateAgent(agentId: model.id)
                            model.id = id
                            model.workspaceId = runtime.workspaceId
                            model.name = "Copy of \(model.name)"
                            readOnly = false
                        }
                    }
                }
                Group {
                    Text("Name").font(.headline)
                    TextField("Agent name", text: $model.name).textFieldStyle(.roundedBorder)
                    Text("Instructions").font(.headline)
                    TextEditor(text: $model.instructions).frame(minHeight: 150).border(.separator)
                    Text("Sources").font(.headline)
                    Toggle("Project files", isOn: $projectFiles)
                    Text(projectId == nil && projectFiles ? "A project is selected before execution; only the supplied executable role's permissions are used." : "Project files are scoped to the project and role's selected files.")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("Select individual files (blank grants only the permitted project scope).").font(.caption).foregroundStyle(.secondary)
                    ForEach((runtime.snapshot?.documents ?? []).filter { $0.projectId == projectId }) { document in
                        Toggle(document.name, isOn: fileBinding(document.id))
                    }
                    Text("Public sources").font(.headline)
                    TextField("One permitted HTTPS source URL per line", text: $publicURLs, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(4)
                    Toggle("Read-only open_public_source tool", isOn: toolBinding("open_public_source"))
                    Text("Skills").font(.headline)
                    ForEach(runtime.snapshot?.skills ?? []) { skill in Toggle(skill.name, isOn: skillBinding(skill.id)) }
                    Text("Answer style").font(.headline)
                    TextField("Direct answer with passages and trans­itions", text: $model.answerStyle, axis: .vertical).textFieldStyle(.roundedBorder)
                    Toggle("Use Jev", isOn: $model.useJev)
                        .toggleStyle(.switch)
                    Text("Ask Maincode System One structured questions. Results remain partial where Jev is unavailable and never replace agent review.")
                        .font(.caption).foregroundStyle(.secondary)
                }.disabled(readOnly)
                Divider()
                Button("Save agent") { perform { _ = try await saveAgent() } }
                    .buttonStyle(.borderedProminent).disabled(readOnly || model.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.padding(20)
        }
    }

    private func saveAgent() async throws -> String {
        var candidate = model
        candidate.updatedAt = ISO8601DateFormatter().string(from: Date())
        if projectFiles && !(candidate.sources.contains("project-files")) { candidate.sources.append("project-files") }
        if !projectFiles { candidate.sources.removeAll { $0 == "project-files" } }
        let urls = publicURLs.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if urls.isEmpty {
            candidate.allowedPublicUrls = nil
            candidate.readOnlyTools.removeAll { $0 == "open_public_source" }
            candidate.sources.removeAll { $0 == "public-sources" }
        } else {
            candidate.allowedPublicUrls = urls
            if candidate.readOnlyTools.contains("open_public_source") && !candidate.sources.contains("public-sources") { candidate.sources.append("public-sources") }
            if !candidate.readOnlyTools.contains("open_public_source") { candidate.sources.removeAll { $0 == "public-sources" } }
        }
        try await runtime.saveAgent(candidate)
        model = candidate
        return candidate.id
    }

    private func startTest(alsoSend: Bool) {
        guard !model.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        perform {
            let id = try await saveAgent()
            let testId = try await runtime.newChat(projectId: projectId)
            testChatId = testId
            if alsoSend {
                _ = try await runtime.sendChat(chatId: testId, input: testQuestion, agentId: id, teamMode: .single, useJev: model.useJev, responseMode: .auto)
                testQuestion = ""
            }
        }
    }

    private func fileBinding(_ id: String) -> Binding<Bool> {
        binding(for: id, in: $model.fileIds)
    }
    private func skillBinding(_ id: String) -> Binding<Bool> { binding(for: id, in: $model.skillIds) }
    private func toolBinding(_ id: String) -> Binding<Bool> { binding(for: id, in: $model.readOnlyTools) }

    private func binding(for id: String, in selection: Binding<[String]>) -> Binding<Bool> {
        Binding(get: { selection.wrappedValue.contains(id) }, set: { enabled in
            if enabled && !selection.wrappedValue.contains(id) { selection.wrappedValue.append(id) }
            else if !enabled { selection.wrappedValue.removeAll { $0 == id } }
        })
    }
}
