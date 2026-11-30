import SwiftUI
import AppKit

struct FileLibraryView: View {
    @EnvironmentObject private var runtime: WorkspaceRuntime
    @Binding var selectedDocumentId: String?
    let selectedProjectId: String?
    let chatId: String?
    let filter: String
    let perform: NativeAction
    @State private var scopeFilter: LegalDocumentScope?
    @State private var comparisonIds: Set<String> = []
    @State private var comparing = false
    @State private var reviewing = false

    private var documents: [LegalDocument] {
        (runtime.snapshot?.documents ?? []).filter {
            (scopeFilter == nil || $0.scope == scopeFilter) &&
            (filter.isEmpty || $0.name.lowercased().contains(filter.lowercased()) || $0.pages.contains { $0.text.lowercased().contains(filter.lowercased()) })
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            NativePageHeading(title: "Files", subtitle: "A scoped library of read-only originals and imported text") {
                Button("Import") { importDocument() }.buttonStyle(.borderedProminent)
            }
            HStack(alignment: .top, spacing: 0) {
                VStack(spacing: 0) {
                    Picker("Scope", selection: $scopeFilter) {
                        Text("All scopes").tag(LegalDocumentScope?.none)
                        Text("Chat").tag(LegalDocumentScope?.some(.chat))
                        Text("Project").tag(LegalDocumentScope?.some(.project))
                        Text("General library").tag(LegalDocumentScope?.some(.general))
                    }
                    .labelsHidden().padding(10)
                    List {
                        ForEach(documents) { document in
                            HStack(alignment: .top) {
                                Button { selectedDocumentId = document.id } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(document.name).font(.headline).lineLimit(2)
                                        Text("\(document.scope.rawValue) · \(document.version)").font(.caption).foregroundStyle(.secondary)
                                        Text(document.sourceLayout == .paragraphs ? "Paragraph layout" : "\(document.pages.count) pages").font(.caption2).foregroundStyle(.secondary)
                                    }
                                }.buttonStyle(.plain)
                                Spacer()
                                Toggle("Compare", isOn: comparisonBinding(document.id)).labelsHidden().font(.caption2)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    .listStyle(.plain)
                    .frame(minWidth: 235, idealWidth: 310, maxWidth: 370)
                }
                Divider()
                if let document = documents.first(where: { $0.id == selectedDocumentId }) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            Text(document.name).font(.title2.bold())
                            Text(document.sourceLayout == .paragraphs ? "Paragraph and clause references, not invented page numbers" : "Imported text, with page and unreadable-page flags")
                                .font(.caption).foregroundStyle(.secondary)
                            NativeDocumentPreview(document: document, runtime: runtime)
                            LabeledContent("Version", value: document.version)
                            LabeledContent("Scope", value: document.scope.rawValue)
                            LabeledContent("Read-only", value: document.readonly ? "Yes" : "No")
                            HStack {
                                Button("Review document") { reviewing = true }
                                Button("Compare selected versions") { comparing = true }
                                    .disabled(comparisonIds.count != 2)
                                Button("Export extracted text") { exportText(document) }
                            }
                            if !document.missingAttachments.isEmpty {
                                Text("Missing attachments: \(document.missingAttachments.joined(separator: ", "))")
                                    .foregroundStyle(.orange)
                            }
                            Divider()
                            ForEach(document.pages, id: \.number) { page in
                                GroupBox(label: Text("Page \(page.number) · \(page.status.rawValue)")) {
                                    if page.status == .extracted {
                                        Text(page.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                                    } else {
                                        Text("Unreadable or missing text. This passage has not been reviewed or OCR-recognised.")
                                            .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                            }
                            if document.sourceLayout == .paragraphs, let paragraphs = document.paragraphs {
                                ForEach(Array(paragraphs.enumerated()), id: \.offset) { index, paragraph in
                                    Text("Paragraph \(index + 1)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text(paragraph).textSelection(.enabled)
                                }
                            }
                        }.padding(24)
                    }
                } else {
                    NativeEmptyState(title: "No file selected", detail: "Import PDF, DOCX, text or Markdown, then inspect original clauses, page references, unreadable pages and versions.")
                }
            }
            HStack {
                Text("\(documents.count) files in view")
                Spacer()
                Text(chatId == nil ? "General chat context" : "Chat attachment context")
                if selectedProjectId != nil { Text("Project scope available") }
            }
            .font(.caption).foregroundStyle(.secondary).padding(12).background(.bar)
        }
        .sheet(isPresented: $comparing) {
            VersionComparisonView(documents: comparisonIds.compactMap { id in runtime.snapshot?.documents.first { $0.id == id } })
                .frame(minWidth: 900, minHeight: 680)
        }
        .sheet(isPresented: $reviewing) {
            let documents = selectedDocuments()
            if !documents.isEmpty {
                DocumentReviewSheet(documents: documents, projectId: documents.first?.projectId, chatId: documents.first?.chatId ?? chatId, perform: perform)
                    .environmentObject(runtime)
                    .frame(minWidth: 610, minHeight: 580)
            }
        }
    }

    private func selectedDocuments() -> [LegalDocument] {
        if let selectedDocumentId, let document = runtime.snapshot?.documents.first(where: { $0.id == selectedDocumentId }) { return [document] }
        return documents
    }

    private func comparisonBinding(_ id: String) -> Binding<Bool> {
        Binding<Bool>(get: { comparisonIds.contains(id) }, set: { checked in
            if checked { if comparisonIds.count < 2 { comparisonIds.insert(id) } }
            else { comparisonIds.remove(id) }
        })
    }

    private func importDocument() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.title = "Import legal documents (PDF, Word, text or Markdown)"
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        perform {
            for url in urls {
                let id = try await runtime.importDocument(fileURL: url, projectId: selectedProjectId, chatId: chatId)
                selectedDocumentId = id
            }
        }
    }

    private func exportText(_ document: LegalDocument) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = document.name + ".extracted.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let text = document.pages.map { "Page \($0.number) · \($0.status.rawValue)\n\n\($0.text)" }.joined(separator: "\n\n")
        do { try Data(text.utf8).write(to: url, options: .atomic) } catch { runtime.present(error: error) }
    }
}
