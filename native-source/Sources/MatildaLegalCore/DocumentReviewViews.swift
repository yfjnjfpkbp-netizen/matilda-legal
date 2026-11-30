import SwiftUI

struct VersionComparisonView: View {
    let documents: [LegalDocument]
    @Environment(\.dismiss) private var dismiss

    private var versions: [LegalDocument] { Array(documents.sorted { $0.importedAt < $1.importedAt }.prefix(2)) }
    private var oldText: String { versions.first.map(readableText) ?? "" }
    private var newText: String { versions.count > 1 ? readableText(versions[1]) : "" }
    private var changes: NativeTextChange {
        NativeTextChange(old: oldText.split(separator: "\n", omittingEmptySubsequences: false).map(String.init), new: newText.split(separator: "\n", omittingEmptySubsequences: false).map(String.init))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack { Text("Compare versions").font(.title2.bold()); Spacer(); Button("Close") { dismiss() } }
            if versions.count == 2 {
                Text("\(versions[0].name) · \(versions[0].version) → \(versions[1].name) · \(versions[1].version)")
                    .font(.subheadline)
                Text("Local text comparison only. Every supplied unreadable or missing page remains listed separately; it is not treated as reviewed.")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(versions, id: \.id) { version in
                    let unreadable = version.pages.filter { $0.status != .extracted }
                    Text("\(version.name): \(version.sourceLayout == .paragraphs ? "paragraph layout" : "\(version.pages.count) supplied pages"); unreadable: \(unreadable.count)")
                        .font(.caption).foregroundStyle(unreadable.isEmpty ? Color.secondary : Color.orange)
                    ForEach(unreadable, id: \.number) { Text("Page/flag \($0.number): \($0.status.rawValue)").font(.caption) }
                }
                HStack {
                    Text("Old wording").font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                    Text("New wording").font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(changes.rows) { row in
                            HStack(alignment: .top, spacing: 10) {
                                Text(row.old ?? "").font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(row.old == nil ? Color.clear : Color.red.opacity(0.1))
                                Text(row.new ?? "").font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(row.new == nil ? Color.clear : Color.green.opacity(0.1))
                            }
                        }
                    }
                }
                Text(changes.rows.isEmpty ? "No difference in the extracted text assigned to this comparison. Review unreadable-page flags before concluding that versions are legally identical." : "Changed extracted lines. The legal effect requires reviewing definitions, schedules and applicable law; a diff does not supply that conclusion.")
                    .font(.caption).foregroundStyle(.secondary)
            } else { NativeEmptyState(title: "Select two versions", detail: "Select exactly two imported documents in the file library. Original paths and files are not changed.") }
        }
        .padding(24)
    }

    private func readableText(_ document: LegalDocument) -> String {
        document.pages.filter { $0.status == .extracted }.map { "[Page \($0.number)]\n\($0.text)" }.joined(separator: "\n")
    }
}

struct NativeTextChange {
    struct Row: Identifiable { let id: Int; let old: String?; let new: String? }
    let rows: [Row]

    init(old: [String], new: [String]) {
        let difference = new.difference(from: old)
        var removes: [String?] = []
        var adds: [String?] = []
        for change in difference.removals {
            if case let .remove(offset, _, _) = change { while removes.count <= offset { removes.append(nil) }; removes[offset] = old[offset] }
        }
        for change in difference.insertions {
            if case let .insert(offset, _, _) = change { while adds.count <= offset { adds.append(nil) }; adds[offset] = new[offset] }
        }
        var rows: [Row] = []
        let ids = Array(Set(removes.compactMap { $0 == nil ? nil : 1 } + adds.compactMap { $0 == nil ? nil : 1 }))
        let offsets = Set((0..<max(removes.count, adds.count)).filter { removes[safe: $0] != nil || adds[safe: $0] != nil } + ids).sorted()
        for offset in offsets {
            if let oldText = removes[safe: offset] ?? nil { rows.append(Row(id: rows.count, old: oldText, new: nil)) }
            if let newText = adds[safe: offset] ?? nil { rows.append(Row(id: rows.count, old: nil, new: newText)) }
        }
        self.rows = rows
    }
}

struct DocumentReviewSheet: View {
    @EnvironmentObject private var runtime: WorkspaceRuntime
    @Environment(\.dismiss) private var dismiss
    let documents: [LegalDocument]
    let projectId: String?
    let chatId: String?
    let perform: NativeAction
    @State private var question = ""
    @State private var clause = ""
    @State private var wholeDocument = true
    @State private var useJev = false
    @State private var autoTeam = false
    @State private var validation = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text("Review documents").font(.title2.bold())
            Text("\(documents.map(\.name).joined(separator: ", "))").font(.headline)
            Text("\(documents.reduce(0) { $0 + $1.pages.count }) supplied page references · \(documents.reduce(0) { $0 + $1.missingAttachments.count }) missing-attachment flags")
                .foregroundStyle(.secondary)
            Picker("Scope", selection: $wholeDocument) {
                Text("Whole document review").tag(true)
                Text("One clause or question").tag(false)
            }
            .pickerStyle(.segmented)
            if wholeDocument {
                Text("Identifies document type first. Includes schedules, exceptions, definitions, cross-references, and Jev low-ranked and unreadable passages where actually readable.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                TextField("Clause or page, for example § 8", text: $clause).textFieldStyle(.roundedBorder)
            }
            Text("Question (optional for a whole-document review)")
            TextField("What should the reviewer answer?", text: $question, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(2...5)
            Toggle("Use official Maincode Jev", isOn: $useJev).toggleStyle(.switch)
            Text("Jev ranks passages; every finding must retain the exact excerpt, page/clause, qualification and independent review. Unchecked pages stay marked unchecked.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Auto team, keeping this reviewer as lead", isOn: $autoTeam).toggleStyle(.switch)
            if let file = documents.first, file.ocrStatus != nil && documents.contains(where: { $0.pages.contains { $0.status != .extracted } }) {
                Text("Unreadable or missing pages remain explicitly outside the text review until supported OCR succeeds.")
                    .font(.caption).foregroundStyle(.orange)
            }
            if !validation.isEmpty { Text(validation).foregroundStyle(.red) }
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Start review") { start() }.buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
    }

    private func start() {
        guard documents.allSatisfy({ $0.projectId == projectId }), !(!wholeDocument && clause.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) else {
            validation = "Choose documents in one project scope and identify the clause before starting a targeted review."
            return
        }
        perform {
            let now = ISO8601DateFormatter().string(from: Date())
            let id = "agent-\(UUID().uuidString.lowercased())"
            let agent = LegalAgent(id: id, workspaceId: runtime.workspaceId, name: "Selected document review", kind: .documentReview, instructions: "Review only assigned documents in the selected scope. Preserve exact passages, pages, clauses, qualifications, definitions, schedules and missing attachments. Distinguish document wording from external law and uncertainty. Account for every readable supplied page in whole-document review, including passages Jev ranks low.", sources: ["project-files"], readOnlyTools: [], fileIds: documents.map(\.id), skillIds: ["review-document-coverage"], answerStyle: "Direct answer, exact supporting passages, practical effect and explicit unresolved questions", useJev: useJev, temporary: false, createdAt: now, updatedAt: now)
            try await runtime.saveAgent(agent)
            let idOfChat: String
            if let chatId { idOfChat = chatId } else { idOfChat = try await runtime.newChat(projectId: projectId) }
            let prompt = question.isEmpty ? (wholeDocument ? "Review the complete supplied document or related set, including qualifications and schedules. State actual coverage." : "Answer this limited clause review: \(clause)") : question
            _ = try await runtime.sendChat(chatId: idOfChat, input: prompt, agentId: id, teamMode: autoTeam ? .auto : .single, useJev: useJev, responseMode: .auto)
            NotificationCenter.default.post(name: .matildaNewChat, object: nil, userInfo: ["chatId": idOfChat])
            dismiss()
        }
    }
}

private extension Collection {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
