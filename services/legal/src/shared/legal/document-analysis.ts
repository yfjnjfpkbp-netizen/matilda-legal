import type { LegalDocument } from './types'

export function documentDigest(text: string): string {
  let hash = 2166136261
  for (let index = 0; index < text.length; index += 1) hash = Math.imul(hash ^ text.charCodeAt(index), 16777619)
  return `text-${(hash >>> 0).toString(16)}`
}

export function textDocument(input: { id: string; workspaceId: string; projectId: string | null; name: string; text: string; version?: string; scope?: 'chat' | 'project' | 'general'; chatId?: string }): LegalDocument {
  const pages: LegalDocument['pages'] = []
  const lines = input.text.replace(/\r\n?/g, '\n').split('\n')
  let currentPage = 1
  let buffer: string[] = []
  const flush = () => {
    const text = buffer.join('\n').trim()
    buffer = []
    if (!text) return
    pages.push({ number: currentPage, status: /\[\[(UNREADABLE|OCR_FAILED)\]\]/i.test(text) ? 'unreadable' : /\[\[MISSING_PAGE\]\]/i.test(text) ? 'missing' : 'extracted', text: /UNREADABLE|OCR_FAILED|MISSING_PAGE/.test(text) ? '' : text })
  }
  for (const line of lines) {
    const page = /^===\s*Page\s+(\d+)\s*===\s*$/i.exec(line.trim())
    if (page?.[1]) { flush(); currentPage = Number(page[1]); continue }
    buffer.push(line)
  }
  flush()
  const highestPage = Math.max(1, ...pages.map((page) => page.number))
  for (let page = 1; page <= highestPage; page += 1) if (!pages.some((item) => item.number === page)) pages.push({ number: page, status: 'missing', text: '' })
  pages.sort((left, right) => left.number - right.number)
  return {
    id: input.id, workspaceId: input.workspaceId, projectId: input.projectId, scope: input.scope ?? (input.chatId ? 'chat' : input.projectId ? 'project' : 'general'), chatId: input.chatId, name: input.name,
    mime: 'text/plain', version: input.version ?? '1', sha256: documentDigest(input.text), importedAt: new Date().toISOString(), pages,
    clauses: [...input.text.matchAll(/^\s*(\d+(?:\.\d+)*)\.?\s+\S/gm)].map((match) => match[1]!),
    missingAttachments: [...input.text.matchAll(/(?:(?:refer|see|attached)(?:\w*\s+){0,4}(?:Schedule|Appendix|Annex)\s+[A-Z])\b/gi)].map((match) => match[0]).filter((reference) => {
      const label = /(?:Schedule|Appendix|Annex)\s+[A-Z]\b/.exec(reference)?.[0]
      return label ? !input.text.split(/\r?\n/).some((line) => new RegExp(`^\\s*${label}(?:\\s|$)`, 'i').test(line)) : false
    }), readonly: true,
  }
}

export interface TextChange { oldWording: string; newWording: string }

export function compareExactWording(original: string, revised: string): TextChange[] {
  const oldLines = original.split(/\r?\n/)
  const newLines = revised.split(/\r?\n/)
  const max = Math.max(oldLines.length, newLines.length)
  const changes: TextChange[] = []
  for (let index = 0; index < max; index += 1) {
    if (oldLines[index] !== newLines[index]) changes.push({ oldWording: oldLines[index] ?? '', newWording: newLines[index] ?? '' })
  }
  return changes
}

export function compareOfficialEvents(input: Array<{ sourceId: string; eventKey: string; subtitle?: string }>): Array<{ eventKey: string; sources: string[] }> {
  const events = new Map<string, Set<string>>()
  for (const event of input) {
    if (!events.has(event.eventKey)) events.set(event.eventKey, new Set())
    events.get(event.eventKey)!.add(event.sourceId)
  }
  return [...events].map(([eventKey, sources]) => ({ eventKey, sources: [...sources] })).filter((event) => event.sources.length > 0)
}
