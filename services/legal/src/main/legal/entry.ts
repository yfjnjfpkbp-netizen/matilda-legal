import { WorkspaceHistory } from './file-persistence'
import { openWorkspace, resolveDataRoot } from './migration'
import { LegalService } from './service'
import { StdioHostBridge } from '../../service/host-bridge'
import { LegalStdioTransport } from '../../service/protocol'

const transport = new LegalStdioTransport(process.stdin, process.stdout)

try {
  const dataRoot = resolveDataRoot(process.argv.slice(2))
  const legacyArgument = process.argv.slice(2).find((value) => value.startsWith('--legacy-workspace='))
  const { file } = openWorkspace(dataRoot, legacyArgument?.slice('--legacy-workspace='.length))
  const history = new WorkspaceHistory(file)
  const host = new StdioHostBridge(transport)
  const service = new LegalService(host, {
    history,
    emit: (kind, name, data) => transport.emit(kind, name, data),
  })
  transport.onRequests((method, params) => service.dispatch(method, params), (kind, name, data) => transport.emit(kind, name, data))
  process.once('SIGTERM', () => { service.stopAll(); transport.close(); process.exit(0) })
  process.once('SIGINT', () => { service.stopAll(); transport.close(); process.exit(0) })
} catch (error) {
  transport.emit('notification', 'service.fatal', { message: error instanceof Error ? error.message.slice(0, 1_000) : 'Legal service startup failed' })
  process.exitCode = 1
  transport.close()
}
