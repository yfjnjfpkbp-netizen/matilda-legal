import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ProjectsView: View {
    @EnvironmentObject private var runtime: WorkspaceRuntime
    @Binding var projectId: String?
    @Binding var selectedChatId: String?
    let filter: String
    let perform: NativeAction
    let newProjectChat: () async throws -> Void
    @State private var creating = false
    @State private var name = ""
    @State private var instructions = ""
    @State private var localOnly = true
    @State private var includeArchived = false

    private var projects: [LegalProject] {
        (runtime.snapshot?.projects ?? []).filter {
            (includeArchived || !$0.archived) && (filter.isEmpty || $0.name.lowercased().contains(filter.lowercased()))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NativePageHeading(title: "Projects", subtitle: "Keep instructions, files, skills and privacy choices together") {
                Button("New project") { creating = true }.buttonStyle(.borderedProminent)
            }
            if projects.isEmpty {
                NativeEmptyState(title: runtime.ready ? "Create a legal project" : "Preparing the local workspace", detail: "Projects are stored separately from ordinary Matilda chats. Nothing is uploaded merely by creating one.")
            } else {
                ScrollView {
                    VStack(spacing: 16) {
                        ForEach(projects) { project in ProjectCard(project: project, selectedChatId: $selectedChatId, perform: perform, newProjectChat: newProjectChat) }
                    }.padding(24)
                }
            }
        }
        .toolbar { Toggle("Include archived", isOn: $includeArchived).controlSize(.small) }
        .sheet(isPresented: $creating) {
            VStack(alignment: .leading, spacing: 18) {
                Text("New project").font(.title2.weight(.semibold))
                TextField("Name", text: $name).textFieldStyle(.roundedBorder)
                Toggle("Local-only project", isOn: $localOnly)
                Text(localOnly ? "Hosted Matilda and hosted Jev are kept out of this project. Public sources still require separate permitted URLs." : "Hosted turns still require your supported Matilda sign-in and permitted sources.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Instructions").font(.headline)
                TextEditor(text: $instructions).frame(minHeight: 200).border(.separator)
                HStack {
                    Button("Cancel") { creating = false }
                    Spacer()
                    Button("Create project") {
                        perform {
                            let id = try await runtime.createProject(name: name, privacy: localOnly ? .localOnly : .cloudEnabled)
                            projectId = id
                            if !instructions.isEmpty {
                                try await runtime.applyCommand(command: "project.update", fields: ["projectId": .string(id), "instructions": .string(instructions)])
                            }
                            creating = false
                        }
                    }.buttonStyle(.borderedProminent).disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(24).frame(width: 540)
        }
    }
}

private struct ProjectCard: View {
    let project: LegalProject
    @Binding var selectedChatId: String?
    let perform: NativeAction
    let newProjectChat: () async throws -> Void
    @EnvironmentObject private var runtime: WorkspaceRuntime
    @State private var editing = false

    var body: some View {
        let chats = (runtime.snapshot?.chats ?? []).filter { $0.projectId == project.id && !$0.archived }
        let files = (runtime.snapshot?.documents ?? []).filter { $0.projectId == project.id }
        let skills = (runtime.snapshot?.skills ?? []).filter { project.skillIds.contains($0.id) }
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(project.name).font(.title2.weight(.semibold))
                    Text(project.archived ? "Archived" : project.privacy == .localOnly ? "Local-only" : "Cloud-enabled project").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Edit instructions") { editing = true }
                Menu("Manage") {
                    Button("Rename") { rename() }
                    Button(project.archived ? "Restore project" : "Archive project") { setArchived() }
                }
            }
            Text(project.instructions.isEmpty ? "No custom instructions yet." : project.instructions)
                .foregroundStyle(.secondary).lineLimit(4)
            ViewThatFits(in: .horizontal) {
                HStack { Label("\(chats.count) chats", systemImage: "bubble.left"); Label("\(files.count) files", systemImage: "doc"); Label("\(skills.count) enabled skills", systemImage: "sparkles") }
                VStack(alignment: .leading) { Label("\(chats.count) chats", systemImage: "bubble.left"); Label("\(files.count) files", systemImage: "doc") }
            }
            .font(.callout).foregroundStyle(.secondary)
            if !skills.isEmpty { Text("Enabled skills: \(skills.map(\.name).joined(separator: ", "))").font(.caption) }
            Divider()
            HStack {
                Button("New project chat") { perform { try await newProjectChat() } }.disabled(project.archived)
                ForEach(chats.sorted(by: { $0.updatedAt > $1.updatedAt }).prefix(4)) { chat in
                    Button {
                        selectedChatId = chat.id
                        NotificationCenter.default.post(name: .matildaNewChat, object: nil, userInfo: ["chatId": chat.id])
                    } label: { Text(chat.title).lineLimit(1) }.buttonStyle(.borderless)
                }
            }
        }
        .padding(20)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .sheet(isPresented: $editing) { ProjectEditSheet(project: project, perform: perform) }
    }

    private func rename() {
        let alert = NSAlert()
        alert.messageText = "Rename project"
        let field = NSTextField(string: project.name)
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty else { return }
        perform {
            try await runtime.applyCommand(command: "project.update", fields: ["projectId": .string(project.id), "name": .string(field.stringValue)])
        }
    }

    private func setArchived() {
        let archived = !project.archived
        if archived {
            let alert = NSAlert()
            alert.messageText = "Archive \(project.name)?"
            alert.informativeText = "This preserves stored project, chat and file metadata. You can restore it later."
            alert.addButton(withTitle: "Archive")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        perform { try await runtime.applyCommand(command: "project.update", fields: ["projectId": .string(project.id), "archived": .bool(archived)]) }
    }
}

private struct ProjectEditSheet: View {
    let project: LegalProject
    let perform: NativeAction
    @EnvironmentObject private var runtime: WorkspaceRuntime
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var instructions = ""
    @State private var description = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Project instructions").font(.title2.weight(.semibold))
            TextField("Project name", text: $name).textFieldStyle(.roundedBorder)
            TextField("Description", text: $description).textFieldStyle(.roundedBorder)
            TextEditor(text: $instructions).frame(minHeight: 270).border(.separator)
            Picker("Privacy", selection: Binding(get: { project.privacy }, set: { mode in
                perform { try await runtime.applyCommand(command: "project.update", fields: ["projectId": .string(project.id), "privacy": .string(mode.rawValue)]) }
            })) {
                Text("Local-only").tag(PrivacyMode.localOnly)
                Text("Cloud-enabled").tag(PrivacyMode.cloudEnabled)
            }
            Text("Privacy changes apply through the same service used for chat and review. Existing files remain read-only at their source.")
                .font(.caption).foregroundStyle(.secondary)
            HStack { Button("Cancel") { dismiss() }; Spacer(); Button("Save") { save() }.buttonStyle(.borderedProminent) }
        }
        .padding(24).frame(width: 600)
        .onAppear { name = project.name; instructions = project.instructions; description = project.description }
    }

    private func save() {
        perform {
            try await runtime.applyCommand(command: "project.update", fields: ["projectId": .string(project.id), "name": .string(name), "instructions": .string(instructions), "description": .string(description)])
            dismiss()
        }
    }
}

struct SkillsView: View {
    @EnvironmentObject private var runtime: WorkspaceRuntime
    let projectId: String?
    let perform: NativeAction
    @State private var selectedProjectId: String?
    @State private var editingSkillId: String?
    @State private var skillName = ""
    @State private var instructions = ""
    @State private var testingAgent: LegalAgent?

    private var projects: [LegalProject] { (runtime.snapshot?.projects ?? []).filter { !$0.archived } }
    private var effectiveProjectId: String? { selectedProjectId ?? projectId ?? projects.first?.id }
    private var selectedProject: LegalProject? { projects.first { $0.id == effectiveProjectId } }
    private var selectedSavedSkill: LegalSkill? { runtime.snapshot?.skills.first { $0.id == editingSkillId } }
    private var nameIsBlank: Bool { skillName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading) { Text("Skills").font(.largeTitle.bold()); Text("Reusable instructions with explicit project assignment").foregroundStyle(.secondary) }
                Spacer()
                Picker("Project", selection: Binding(get: { effectiveProjectId ?? "" }, set: { selectedProjectId = $0.isEmpty ? nil : $0 })) {
                    Text("Choose a project").tag("")
                    ForEach(projects) { Text($0.name).tag($0.id) }
                }.frame(width: 230)
            }
            HStack(alignment: .top, spacing: 20) {
                List {
                    if runtime.snapshot?.skills.isEmpty != false {
                        Text("No saved skills yet").foregroundStyle(.secondary)
                    }
                    ForEach(runtime.snapshot?.skills ?? []) { skill in
                        Button { load(skill) } label: {
                            HStack {
                                VStack(alignment: .leading) { Text(skill.name); Text(skill.imported ? "Imported" : "Reusable skill").font(.caption).foregroundStyle(.secondary) }
                                Spacer()
                                Image(systemName: "chevron.right")
                            }
                            .padding(6)
                            .background(skill.id == editingSkillId ? Color.accentColor.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                        }.buttonStyle(.plain)
                    }
                }.frame(minWidth: 230, maxWidth: 320)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        TextField("Skill name", text: $skillName).textFieldStyle(.roundedBorder)
                        TextEditor(text: $instructions).frame(minHeight: 300).border(.separator)
                        Text("Assignments").font(.headline)
                        if let project = selectedProject {
                            Text("Enable in \(project.name)").font(.subheadline).foregroundStyle(.secondary)
                            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 10) {
                                ForEach(runtime.snapshot?.skills ?? []) { skill in
                                    Toggle(skill.name, isOn: skillEnabledBinding(skill.id, project: project))
                                }
                            }
                        } else { Text("Create or select a project before assigning skills.").foregroundStyle(.secondary) }
                        HStack {
                            Button("Import instructions") { importSkill() }
                            Button("New Skill") { newSkill() }
                            Spacer()
                            Button("Test in agent") { testInAgent() }.disabled(selectedSavedSkill == nil || nameIsBlank)
                            Button("Save skill") { save() }.buttonStyle(.borderedProminent).disabled(nameIsBlank)
                        }
                    }.padding(4)
                }
            }
        }
        .padding(24)
        .sheet(item: $testingAgent) { agent in
            AgentBuilderView(agent: agent, workspaceId: runtime.workspaceId, projectId: selectedProject?.id, perform: perform)
                .environmentObject(runtime)
                .frame(minWidth: 940, minHeight: 740)
        }
    }

    private func load(_ skill: LegalSkill) {
        editingSkillId = skill.id
        skillName = skill.name
        instructions = skill.instructions
    }

    private func newSkill() {
        editingSkillId = nil
        skillName = ""
        instructions = ""
    }

    private func skillForSaving() -> LegalSkill? {
        let name = skillName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        return LegalSkill(id: selectedSavedSkill?.id ?? "skill-\(UUID().uuidString.lowercased())", name: name, instructions: instructions, imported: selectedSavedSkill?.imported ?? false)
    }

    private func save() {
        guard let skill = skillForSaving() else { return }
        perform { try await save(skill) }
    }

    private func save(_ skill: LegalSkill) async throws {
        try await runtime.saveSkill(skill, assignProjectId: selectedProject?.id)
        editingSkillId = skill.id
        skillName = skill.name
    }

    private func testInAgent() {
        guard selectedSavedSkill != nil, let skill = skillForSaving() else { return }
        perform {
            try await save(skill)
            let savedSkill = runtime.snapshot?.skills.first { $0.id == skill.id } ?? skill
            let now = ISO8601DateFormatter().string(from: Date())
            testingAgent = LegalAgent(
                id: "agent-\(UUID().uuidString.lowercased())",
                workspaceId: runtime.workspaceId,
                name: "Test \(savedSkill.name)",
                kind: .custom,
                instructions: "Apply the saved \(savedSkill.name) skill to the user's test request. Respect this agent's explicit source permissions and state any remaining uncertainty.",
                sources: [],
                readOnlyTools: [],
                allowedPublicUrls: nil,
                fileIds: [],
                skillIds: [savedSkill.id],
                answerStyle: "Direct answer, supporting passages, practical effect and remaining uncertainty",
                useJev: false,
                temporary: false,
                createdAt: now,
                updatedAt: now
            )
        }
    }

    private func importSkill() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            guard let text = String(data: data, encoding: .utf8) else { return }
            instructions = text
        } catch { runtime.present(error: error) }
    }

    private func skillEnabledBinding(_ id: String, project: LegalProject) -> Binding<Bool> {
        Binding(get: { project.skillIds.contains(id) }, set: { enabled in
            let ids = enabled ? project.skillIds + [id] : project.skillIds.filter { $0 != id }
            perform {
                try await runtime.applyCommand(command: "project.skills", fields: ["projectId": .string(project.id), "skillIds": .array(Array(Set(ids)).sorted().map(JSONValue.string))])
            }
        })
    }
}

private struct ProjectEditKey: Identifiable { let id: String }
