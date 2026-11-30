import SwiftUI
import PDFKit

struct NativeDocumentPreview: View {
    let document: LegalDocument
    @ObservedObject var runtime: WorkspaceRuntime
    @State private var pdfData: Data?
    @State private var checked = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: document.mime == "application/pdf" ? "doc.richtext" : "doc.plaintext")
                VStack(alignment: .leading) { Text(document.name).font(.headline); Text("Read-only source · hash-checked local copy").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Button("Save original") { saveOriginal() }.disabled(runtime.configuration.dataRoot == nil)
            }
            if document.mime == "application/pdf" {
                ZStack {
                    if let pdfData, let pdf = PDFDocument(data: pdfData) {
                        NativePDFView(document: pdf).frame(minHeight: 360)
                        VStack { Spacer(); Text("Native PDF preview · \(pdf.pageCount) supplied pages").font(.caption).padding(6).background(.bar) }
                    } else if checked {
                        VStack(spacing: 12) {
                            Image(systemName: "doc.text.image").font(.title).foregroundStyle(.secondary)
                            Text("No retained original preview is available for this import.")
                            Text("The extracted text and unreadable-page flags remain available. Re-import the original file if a source preview is required.").foregroundStyle(.secondary).multilineTextAlignment(.center)
                        }.padding(25)
                    } else { ProgressView("Checking the retained original…") }
                }
                .frame(maxWidth: .infinity, minHeight: 220)
                .background(Color(nsColor: .underPageBackgroundColor))
            }
            Text("Preview is not OCR. Pages marked unreadable still require supported recognition before they can be included in text review.").font(.caption).foregroundStyle(.secondary)
        }
        .task(id: document.id) {
            checked = false
            pdfData = nil
            guard document.mime == "application/pdf" else { checked = true; return }
            guard let root = runtime.configuration.dataRoot else { checked = true; return }
            let id = document.id, digest = document.sha256
            pdfData = await Task.detached { () -> Data? in
                let cache = NativeDocumentStore(dataRoot: root)
                guard let url = cache.url(documentId: id, expectedSHA256: digest) else { return nil }
                return try? Data(contentsOf: url)
            }.value
            checked = true
        }
    }

    private func saveOriginal() {
        guard let root = runtime.configuration.dataRoot else { return }
        let store = NativeDocumentStore(dataRoot: root)
        guard let source = store.url(documentId: document.id, expectedSHA256: document.sha256),
              let data = try? Data(contentsOf: source) else {
            runtime.present(error: NativeDocumentStoreError.conflictingCache)
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = document.name
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        do { try data.write(to: destination, options: .atomic) } catch { runtime.present(error: error) }
    }
}

private struct NativePDFView: NSViewRepresentable {
    let document: PDFDocument

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.document = document
        view.displayMode = .singlePageContinuous
        view.autoScales = true
        view.backgroundColor = .textBackgroundColor
        view.displaysPageBreaks = true
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        view.document = document
        view.autoScales = true
    }
}
