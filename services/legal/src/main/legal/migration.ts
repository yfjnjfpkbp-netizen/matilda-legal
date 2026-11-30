import { existsSync, readFileSync } from 'node:fs'
import { basename, join, resolve } from 'node:path'
import { JsonWorkspaceFile, defaultLegalWorkspaceFile } from './file-persistence'
import { materialiseLegalSnapshot } from '../../shared/legal/store'
import type { LegalWorkspaceSnapshot } from '../../shared/legal/types'

export function resolveDataRoot(args: string[], env: NodeJS.ProcessEnv = process.env): string {
  const argument = args.find((value) => value.startsWith('--data-root='))?.slice('--data-root='.length)
  const value = argument || env.MATILDA_LEGAL_DATA_ROOT
  if (!value) throw new Error('An explicit legal data root is required: pass --data-root=<path> or MATILDA_LEGAL_DATA_ROOT')
  return resolve(value)
}

export function legacyWorkspacePath(legacyRoot: string): string {
  const path = resolve(legacyRoot)
  if (basename(path) === 'workspace-v1.json') return path
  return basename(path) === 'legal-workspace' ? join(path, 'workspace-v1.json') : join(path, 'legal-workspace', 'workspace-v1.json')
}

export function openWorkspace(dataRoot: string, legacyRoot?: string): { file: JsonWorkspaceFile; migratedFrom?: string } {
  const file = defaultLegalWorkspaceFile(dataRoot)
  if (existsSync(file.path)) return { file }
  if (!legacyRoot) return { file }
  const legacyPath = legacyWorkspacePath(legacyRoot)
  if (!existsSync(legacyPath)) throw new Error(`Supplied legacy legal workspace does not exist: ${legacyPath}`)
  const legacy = JSON.parse(readFileSync(legacyPath, 'utf8')) as Partial<LegalWorkspaceSnapshot> | null
  if (!legacy || legacy.version !== 1) throw new Error('Legacy legal workspace schema is not supported')
  const migrated = materialiseLegalSnapshot(legacy)
  file.save(migrated)
  return { file, migratedFrom: legacyPath }
}
