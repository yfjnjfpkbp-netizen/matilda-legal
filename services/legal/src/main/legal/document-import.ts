import { createHash, randomUUID } from 'node:crypto'
import type { LegalDocument } from '../../shared/legal/types'

async function preparePdfTextRuntime(): Promise<void> {
  if (globalThis.DOMMatrix) return
  const { DOMMatrix } = await import('@napi-rs/canvas/geometry')
  Object.assign(globalThis, { DOMMatrix })
}

export async function importLegalDocument(input: { workspaceId: string; projectId: string | null; chatId?: string; name: string; bytes: Uint8Array; version?: string }): Promise<LegalDocument> {
  const name = input.name.trim()
  if (!name || name.length > 255) throw new Error('Invalid document name')
  if (input.bytes.byteLength === 0 || input.bytes.byteLength > 40_000_000) throw new Error('Document must be 1–40 MB')
  const base = {
    id: randomUUID(), workspaceId: input.workspaceId, projectId: input.projectId, scope: input.chatId ? 'chat' as const : input.projectId ? 'project' as const : 'general' as const, chatId: input.chatId,
    name, version: input.version ?? '1', sha256: createHash('sha256').update(input.bytes).digest('hex'), importedAt: new Date().toISOString(), readonly: true as const,
  }
  const paragraphs: string[] = []
  const missingAttachments: string[] = []
  if (/\.(txt|md|markdown|json|csv)$/i.test(name)) {
    const text = new TextDecoder('utf-8', { fatal: false }).decode(input.bytes)
    if (/^PK\u0003\u0004/.test(text)) throw new Error('Text extension contains unexpected binary contents')
    return { ...base, mime: name.endsWith('.md') || name.endsWith('.markdown') ? 'text/markdown' : 'text/plain', pages: textPages(text), clauses: clauseLocations(text), missingAttachments, paragraphs: text.split(/\n\s*\n/).map((text) => text.trim()).filter(Boolean) }
  }
  if (/\.pdf$/i.test(name)) {
    await preparePdfTextRuntime()
    const pdf = await import('pdfjs-dist/legacy/build/pdf.mjs')
    const loading = pdf.getDocument({ data: new Uint8Array(input.bytes), useSystemFonts: true, isEvalSupported: false, disableFontFace: true })
    const document = await loading.promise
    const pages: LegalDocument['pages'] = []
    for (let number = 1; number <= document.numPages; number += 1) {
      try {
        const page = await document.getPage(number)
        const content = await page.getTextContent()
        const text = content.items.map((item) => {
          if ('str' in item) {
            let output = item.str
            if ('hasEOL' in item && item.hasEOL) output += '\n'
            else output += ' '
            return output
          }
          return ''
        }).join('').trim()
        pages.push({ number, status: text ? 'extracted' : 'unreadable', text })
      } catch {
        pages.push({ number, status: 'unreadable', text: '' })
      }
    }
    await document.destroy()
    const text = pages.map((page) => page.text).join('\n\n')
    return { ...base, mime: 'application/pdf', pages, clauses: clauseLocations(text), missingAttachments: detectReferencedSchedules(text, pages.map((page) => page.text).join('\n')), paragraphs: text.split(/\n\s*\n/).map((text) => text.trim()).filter(Boolean), ocrStatus: 'not-run; scanned or empty pages are marked unreadable, not inferred' }
  }
  if (/\.docx$/i.test(name)) {
    const mammoth = await import('mammoth')
    const extracted = await mammoth.extractRawText({ buffer: Buffer.from(input.bytes) })
    const text = extracted.value.trim()
    if (!text) throw new Error('Word document contains no readable text')
    const units = text.split(/\n\s*\n/).map((paragraph) => paragraph.trim()).filter(Boolean)
    return { ...base, mime: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document', pages: [{ number: 1, status: 'extracted', text }], sourceLayout: 'paragraphs', clauses: clauseLocations(text), missingAttachments: detectReferencedSchedules(text, text), paragraphs: units }
  }
  throw new Error('Document type not supported by this installer. PDF and DOCX are native extraction; text/Markdown is local; scanned OCR is off')
}

function textPages(text: string): LegalDocument['pages'] {
  const pages: LegalDocument['pages'] = []
  let page = 1
  let buffer: string[] = []
  const flush = () => {
    const cleaned = buffer.join('\n').trim()
    buffer = []
    if (!cleaned) return
    pages.push({ number: page, status: /\[\[(?:UNREADABLE|OCR_FAILED)\]\]/i.test(cleaned) ? 'unreadable' : /\[\[MISSING_PAGE\]\]/i.test(cleaned) ? 'missing' : 'extracted', text: /\[\[(?:UNREADABLE|OCR_FAILED|MISSING_PAGE)\]\]/i.test(cleaned) ? '' : cleaned })
  }
  for (const line of text.replace(/\r\n?/g, '\n').split('\n')) {
    const marker = /^===\s*Page\s+(\d+)\s*===\s*$/i.exec(line.trim())
    if (marker?.[1]) {
      flush()
      page = Number(marker[1])
    } else buffer.push(line)
  }
  flush()
  const highest = Math.max(0, ...pages.map((item) => item.number))
  for (let number = 1; number <= highest; number += 1) if (!pages.some((item) => item.number === number)) pages.push({ number, status: 'missing', text: '' })
  return (pages.length ? pages : [{ number: 1, status: 'extracted' as const, text: text.trim() }]).sort((a, b) => a.number - b.number)
}

function clauseLocations(text: string): string[] {
  return [...text.matchAll(/^\s*(\d+(?:\.\d+)*)\.?\s+\S/gm)].map((match) => match[1]!)
}

function detectReferencedSchedules(fullText: string, availableText: string): string[] {
  const referenced = new Set([...fullText.matchAll(/\b(?:Schedule|Annexure|Appendix)\s+([A-Z0-9])\b/g)].map((match) => match[1]!))
  const included = new RegExp(`(?:^|\\n)\\s*(?:Schedule|Annexure|Appendix)\\s+[A-Z0-9]\\b`, 'i').test(availableText)
  return included ? [] : [...referenced].map((id) => `Schedule/attachment ${id} referenced but not supplied`)
}
