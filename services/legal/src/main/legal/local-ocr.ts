import { execFile } from 'node:child_process'
import { mkdtemp, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { promisify } from 'node:util'

const executeFile = promisify(execFile)

export interface VisionOcrResult {
  status: 'extracted' | 'unreadable' | 'unavailable' | 'failed'
  text: string
  provider: 'macOS Vision'
  languages: string[]
  frameworkConfidence: number | null
  diagnostic?: string
}

export interface VisionOcrInput { bytes: Uint8Array; pageNumber: number; languages?: string[]; timeoutMs?: number }
export interface VisionOcrExecutorInput { scriptPath: string; pdfPath: string; pageNumber: number; languages: string[]; workDirectory: string; timeoutMs: number }
export type VisionOcrExecutor = (input: VisionOcrExecutorInput) => Promise<{ stdout: string; stderr: string }>

const SWIFT_SOURCE = String.raw`import Foundation
import Vision
import PDFKit
import AppKit

enum OcrError: LocalizedError {
  case invalidArguments
  case pageNotFound
  case noImage
  case noRecognisedText

  var errorDescription: String? {
    switch self {
    case .invalidArguments: return "Expected PDF path, page number, and OCR languages"
    case .pageNotFound: return "Requested PDF or PDF page is not available"
    case .noImage: return "Could not render this PDF page"
    case .noRecognisedText: return "Vision completed without text on this page"
    }
  }
}

func emit(status: String, text: String = "", confidence: Double? = nil, diagnostic: String? = nil) {
  var output: [String: Any] = ["status": status, "text": text]
  if let confidence { output["confidence"] = confidence }
  if let diagnostic { output["message"] = diagnostic }
  guard let data = try? JSONSerialization.data(withJSONObject: output) else { return }
  FileHandle.standardOutput.write(data)
}

struct VisionCommand {
  static func recognise() throws {
    let args = CommandLine.arguments
    guard args.count == 4 else { throw OcrError.invalidArguments }
    guard let page = Int(args[2]), page >= 1 else { throw OcrError.invalidArguments }
    let languages = args[3].split(separator: ",").map(String.init)
    guard let pdf = PDFDocument(url: URL(fileURLWithPath: args[1])), page <= pdf.pageCount else { throw OcrError.pageNotFound }
    guard let sourcePage = pdf.page(at: page - 1) else { throw OcrError.pageNotFound }
    let bounds = sourcePage.bounds(for: .mediaBox)
    let ratio = CGFloat(1800) / bounds.width
    let image = sourcePage.thumbnail(of: NSSize(width: bounds.width * ratio, height: bounds.height * ratio), for: .mediaBox)
    guard let tiff = image.tiffRepresentation,
          let representation = NSBitmapImageRep(data: tiff),
          let png = representation.representation(using: .png, properties: [:]) else { throw OcrError.noImage }
    let handler = VNImageRequestHandler(data: png)
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = false
    request.recognitionLanguages = languages
    try handler.perform([request])
    let observations = request.results as? [VNRecognizedTextObservation] ?? []
    let lines = observations.compactMap { observation in
      observation.topCandidates(1).first?.string
    }
    var confidence: Double? = nil
    if !observations.isEmpty { confidence = observations.reduce(0.0) { $0 + Double($1.confidence) } / Double(observations.count) }
    emit(status: lines.isEmpty ? "unreadable" : "extracted", text: lines.joined(separator: "\n"), confidence: confidence)
  }

  static func main() {
    do { try recognise() }
    catch { emit(status: "failed", diagnostic: error.localizedDescription) }
  }
}
VisionCommand.main()`

async function systemVisionExecutor(input: VisionOcrExecutorInput): Promise<{ stdout: string; stderr: string }> {
  const deadline = Date.now() + input.timeoutMs
  const options = { cwd: input.workDirectory, timeout: input.timeoutMs, maxBuffer: 8_000_000, killSignal: 'SIGTERM' as const, env: { HOME: input.workDirectory, TMPDIR: input.workDirectory, PATH: '/usr/bin:/bin:/usr/sbin:/sbin', LANG: 'en_US.UTF-8', SWIFT_MODULECACHE_PATH: join(input.workDirectory, 'module-cache'), CLANG_MODULE_CACHE_PATH: join(input.workDirectory, 'module-cache') } }
  try {
    const binaryPath = join(input.workDirectory, 'vision-command')
    if (process.platform !== 'darwin') throw new Error('macOS Vision is available only on macOS')
    await executeFile('/usr/bin/swiftc', [input.scriptPath, '-Onone', '-o', binaryPath], options)
    const remaining = Math.max(1, deadline - Date.now())
    return await executeFile(binaryPath, [input.pdfPath, String(input.pageNumber), input.languages.join(',')], { ...options, timeout: remaining })
  } catch (error) {
    return { stdout: JSON.stringify({ status: 'failed', message: error instanceof Error ? error.message.slice(0, 700) : 'Native Vision compile or launch failed' }), stderr: '' }
  }
}

export async function runLocalVisionOcr(input: VisionOcrInput, executor: VisionOcrExecutor = systemVisionExecutor): Promise<VisionOcrResult> {
  if (!Number.isInteger(input.pageNumber) || input.pageNumber < 1) throw new Error('OCR requires a valid one-based page number')
  if (input.bytes.byteLength === 0 || input.bytes.byteLength > 40_000_000) throw new Error('OCR source must be a non-empty PDF within the document size limit')
  const languages = [...new Set(input.languages?.length ? input.languages : ['en-AU', 'en-US', 'en-GB'])]
  if (languages.length > 4 || languages.some((language) => !/^[a-z]{2,3}(?:-[A-Za-z]{2,8})?$/i.test(language))) throw new Error('OCR languages must be bounded BCP-47 identifiers')
  const timeoutMs = Math.max(1_000, Math.min(input.timeoutMs ?? 30_000, 60_000))
  const workDirectory = await mkdtemp(join(tmpdir(), 'matilda-legal-ocr-'))
  try {
    const pdfPath = join(workDirectory, 'input.pdf')
    const scriptPath = join(workDirectory, 'main.swift')
    await Promise.all([
      writeFile(pdfPath, input.bytes, { flag: 'wx', mode: 0o600 }),
      writeFile(scriptPath, SWIFT_SOURCE, { flag: 'wx', mode: 0o600 }),
    ])
    const output = await executor({ scriptPath, pdfPath, pageNumber: input.pageNumber, languages, workDirectory, timeoutMs })
    let parsed: { status?: string; text?: string; confidence?: number; message?: string }
    try { parsed = JSON.parse(output.stdout) }
    catch { return { status: 'failed', text: '', provider: 'macOS Vision', languages, frameworkConfidence: null } }
    if (!['extracted', 'unreadable', 'failed'].includes(parsed.status ?? '') || (parsed.text !== undefined && typeof parsed.text !== 'string') || (parsed.confidence !== undefined && parsed.confidence !== null && typeof parsed.confidence !== 'number')) {
      return { status: 'failed', text: '', provider: 'macOS Vision', languages, frameworkConfidence: null }
    }
    const confidence = typeof parsed.confidence === 'number' && Number.isFinite(parsed.confidence) ? parsed.confidence : null
    return { status: parsed.status as VisionOcrResult['status'], text: parsed.text ?? '', provider: 'macOS Vision', languages, frameworkConfidence: confidence, diagnostic: typeof parsed.message === 'string' ? parsed.message.slice(0, 600).replace(/\/[^\s,;:"']+/g, '[local path]') : undefined }
  } catch {
    return { status: 'unavailable', text: '', provider: 'macOS Vision', languages, frameworkConfidence: null }
  } finally {
    await rm(workDirectory, { recursive: true, force: true })
  }
}
