import SwiftUI
import AppKit

enum InspectorTab: String, CaseIterable {
    case documents = "Documents"
    case sources = "Sources"
    case activity = "Agent activity"
}

struct InspectorView: View {
    @Binding var tab: InspectorTab
    let document: LegalDocument?
    let citation: Citation?
    let tasks: [TeamTask]
    let jevRuns: [JevRun]
    let documents: [LegalDocument]
    let chatId: String?
    @ObservedObject var runtime: WorkspaceRuntime
    let onSelectDocument: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            Picker("Inspector", selection: $tab) {
                ForEach(Array(InspectorTab.allCases), id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(10)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch tab {
                    case .documents:
                        if let document { DocumentInspector(document: document, highlight: citation?.excerpt) }
                        else { NativeEmptyState(title: "Choose a document", detail: "Clause and page citations open here alongside the imported wording.") }
                    case .sources:
                        if let citation { CitationInspector(citation: citation, runtime: runtime) }
                        else { NativeEmptyState(title: "Sources", detail: "Select a citation to inspect its supporting passage, version/date and permitted source link.") }
                    case .activity:
                        activityList
                    }
                }.padding(14)
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var activityList: some View {
        Group {
            Text("Agent activity").font(.headline)
            let visibleTasks = tasks.filter { chatId == nil || $0.chatId == chatId }
            if visibleTasks.isEmpty { Text("No team tasks have run in this chat yet. Hosted Auto-team work appears here with the reason, progress, sources and gaps.").foregroundStyle(.secondary) }
            ForEach(visibleTasks) { task in
                VStack(alignment: .leading, spacing: 7) {
                    HStack { Text(task.agentName).font(.headline); Spacer(); Text(task.status.rawValue).foregroundStyle(task.status == .failed ? .red : .secondary) }
                    Text(task.purpose).font(.callout)
                    Text(task.progress).font(.caption).foregroundStyle(.secondary)
                    if let instructions = task.instructions, !instructions.isEmpty { Text(instructions).font(.caption) }
                    if let finding = task.findings, !finding.isEmpty { Text(finding).font(.callout) }
                    Text("\(task.citations.count) sources · \(task.assignedDocumentIds.count) assigned files").font(.caption).foregroundStyle(.secondary)
                    if task.temporary { Text("Temporary specialist for this run").font(.caption) }
                }
                .padding(12).background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
            }
            Divider()
            ForEach(jevRuns.filter { chatId == nil || $0.chatId == chatId }) { run in JevCoverageCard(run: run, documents: documents, onSelectDocument: onSelectDocument) }
        }
    }
}

private struct DocumentInspector: View {
    let document: LegalDocument
    let highlight: String?

    var body: some View {
        Text(document.name).font(.title3.bold())
        LabeledContent("Version", value: document.version)
        LabeledContent("Scope", value: document.scope.rawValue)
        LabeledContent("SHA-256", value: String(document.sha256.prefix(16)) + "…")
        if let missing = document.missingAttachments.first {
            Label("Missing attachment: \(missing)", systemImage: "paperclip").foregroundStyle(.orange)
        }
        if let ocr = document.ocrStatus { Text("OCR: \(ocr)").font(.caption).foregroundStyle(.secondary) }
        Text("Imported, read-only extract. The original document is not modified.")
            .font(.caption).foregroundStyle(.secondary)
        Divider()
        if document.sourceLayout == .paragraphs {
            let paragraphs = document.paragraphs ?? document.pages.map(\.text)
            ForEach(Array(paragraphs.enumerated()), id: \.offset) { index, paragraph in
                Text("Paragraph \(index + 1)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                HighlightedPassage(text: paragraph, highlight: highlight)
            }
        } else {
            ForEach(document.pages, id: \.number) { page in
                Text("Page \(page.number) · \(page.status.rawValue)").font(.caption.weight(.semibold)).foregroundStyle(page.status == .extracted ? Color.secondary : Color.orange)
                if page.status == .extracted { HighlightedPassage(text: page.text, highlight: highlight) }
                else { Text("This page was not read as extractable text. It must not be treated as reviewed until readable text or OCR coverage is established.").font(.callout).foregroundStyle(.secondary) }
            }
        }
    }
}

private struct HighlightedPassage: View {
    let text: String
    let highlight: String?
    var body: some View {
        let range = highlight.flatMap { value in text.range(of: value) }
        if let range {
            Text(text[..<range.lowerBound]) + Text(text[range]).foregroundColor(.orange) + Text(text[range.upperBound...])
        } else { Text(text) }
    }
}

private struct CitationInspector: View {
    let citation: Citation
    @ObservedObject var runtime: WorkspaceRuntime

    var body: some View {
        Text(citation.title).font(.headline)
        if let pinpoint = citation.pinpoint { LabeledContent("Pinpoint", value: pinpoint) }
        if let version = citation.versionOrDate { LabeledContent("Version/date", value: version) }
        Text("Supporting passage").font(.subheadline.bold())
        Text(citation.excerpt.isEmpty ? "The returned citation did not include an excerpt. Its claim remains unsupported until the source is opened and verified." : citation.excerpt)
            .textSelection(.enabled)
        if let url = URL(string: citation.url), url.scheme == "https" {
            Button("Open source in browser") {
                if !NSWorkspace.shared.open(url) { runtime.present(error: LegalRuntimeError.browserOpenFailed) }
            }.buttonStyle(.borderedProminent)
        } else { Text("No permitted HTTPS source link was returned.").font(.caption).foregroundStyle(.secondary) }
        if let links = citation.links {
            ForEach(links, id: \.self) { url in
                if let destination = URL(string: url), destination.scheme == "https" {
                    Button(url) { _ = NSWorkspace.shared.open(destination) }.buttonStyle(.link)
                }
            }
        }
    }
}

private struct JevCoverageCard: View {
    let run: JevRun
    let documents: [LegalDocument]
    let onSelectDocument: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Jev review").font(.headline)
            HStack { Text(run.status.rawValue).foregroundStyle(run.status == .completed ? .green : .orange); Spacer(); Text(run.model ?? "No model result") }
            if let version = run.modelVersion { Text("Actual model build: \(version)").font(.caption) }
            Text("Assessed pages: \(run.assessedPageNumbers.isEmpty ? "none listed" : run.assessedPageNumbers.map(String.init).joined(separator: ", "))")
                .font(.caption)
            Text("Unchecked pages: \(run.uncheckedPageNumbers.isEmpty ? "none listed — inspect supplied coverage" : run.uncheckedPageNumbers.map(String.init).joined(separator: ", "))")
                .font(.caption)
                .foregroundStyle(.secondary)
            ForEach(run.results, id: \.passageId) { result in
                Button { onSelectDocument(result.documentId) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(result.choice).font(.caption.weight(.semibold))
                        Text(result.excerpt).font(.caption).lineLimit(5)
                    }
                }.buttonStyle(.plain).padding(9).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
            }
            Text("Jev scores prioritise reading; the reviewing agent must independently check text, cross-references and relevant law.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .frame(width: 260, alignment: .leading)
    }
}

struct NativePageHeading<Actions: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder let actions: Actions
    init(title: String, subtitle: String, @ViewBuilder actions: () -> Actions) {
        self.title = title; self.subtitle = subtitle; self.actions = actions()
    }
    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 5) { Text(title).font(.largeTitle.bold()); Text(subtitle).font(.callout).foregroundStyle(.secondary) }
            Spacer(); actions
        }.padding(24)
    }
}

struct NativeEmptyState: View {
    let title: String
    let detail: String
    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "doc.text.magnifyingglass").font(.largeTitle).foregroundStyle(.secondary)
            Text(title).font(.title3.weight(.semibold))
            Text(detail).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Spacer()
        }.padding(24).frame(maxWidth: .infinity)
    }
}

extension View {
    public func errorBanner(_ message: String?) -> some View {
        overlay(alignment: .bottom) {
            if let message, !message.isEmpty {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(message).lineLimit(3).textSelection(.enabled)
                    Spacer(minLength: 0)
                }
                .font(.callout)
                .padding(12)
                .background(.orange.opacity(0.93), in: RoundedRectangle(cornerRadius: 8))
                .padding()
            }
        }
    }
}
