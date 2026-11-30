import { build } from 'esbuild'
import { createHash } from 'node:crypto'
import { copyFile, mkdir, readFile, readdir, writeFile } from 'node:fs/promises'
import { isBuiltin, createRequire } from 'node:module'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = fileURLToPath(new URL('.', import.meta.url))
const resolvePackage = createRequire(import.meta.url).resolve
const out = path.join(root, 'dist')
const externalSDKs = ['@maincode-ai/matilda-agent-sdk', '@maincode-ai/matilda-client-sdk']
if (process.versions.node.split('.')[0] !== '24') throw new Error('Build with Node.js 24.')
await mkdir(out, { recursive: true })

const { metafile } = await build({
  absWorkingDir: root,
  entryPoints: ['src/main/legal/entry.ts'],
  outfile: 'dist/legal-service.cjs',
  bundle: true,
  platform: 'node',
  target: 'node24',
  format: 'cjs',
  preserveSymlinks: true,
  metafile: true,
  external: externalSDKs,
  alias: { '@napi-rs/canvas/geometry': './node_modules/@napi-rs/canvas/geometry.js' },
})

const inputs = Object.keys(metafile.inputs).sort()
if (inputs.some(file => !file.startsWith('src/') && !file.startsWith('node_modules/'))) {
  throw new Error('Unexpected build input outside the project.')
}
if (inputs.some(file => file.includes('/@maincode-ai/'))) throw new Error('A hosted SDK was bundled unexpectedly.')
const imports = [...new Set(metafile.outputs['dist/legal-service.cjs'].imports.map(item => item.path))].sort()
const packages = imports.filter(name => !isBuiltin(name))
if (JSON.stringify(packages) !== JSON.stringify(externalSDKs)) throw new Error('Unexpected service runtime dependencies.')

const pdfWorker = resolvePackage('pdfjs-dist/legacy/build/pdf.worker.mjs')
await copyFile(pdfWorker, path.join(out, 'pdf.worker.mjs'))

// Build the notices from the packages that contributed files to this exact bundle.
const included = new Map()
async function owningPackage(file) {
  let directory = path.dirname(path.join(root, file))
  while (directory.startsWith(path.join(root, 'node_modules') + path.sep)) {
    let manifest
    try {
      manifest = JSON.parse(await readFile(path.join(directory, 'package.json'), 'utf8'))
    } catch (error) {
      if (error.code !== 'ENOENT') throw error
    }
    if (manifest?.name) return { directory, manifest }
    directory = path.dirname(directory)
  }
  throw new Error(`Cannot identify the package that owns ${file}.`)
}
for (const file of inputs.filter(file => file.startsWith('node_modules/'))) {
  const pkg = await owningPackage(file)
  included.set(`${pkg.manifest.name}@${pkg.manifest.version}`, pkg)
}
const notices = []
const bundledPackages = {}
for (const name of [...included.keys()].sort()) {
  const { directory, manifest } = included.get(name)
  const entries = await readdir(directory, { withFileTypes: true })
  const licenses = entries.filter(entry => entry.isFile() && /^(licen[sc]e|notice|copyright|copying)/i.test(entry.name))
  const sections = []
  for (const entry of licenses.sort((a,b) => a.name.localeCompare(b.name))) {
    sections.push((await readFile(path.join(directory, entry.name), 'utf8')).trim())
  }
  if (manifest.name === 'isarray' && !sections.length) {
    const readme = await readFile(path.join(directory,'README.md'), 'utf8')
    const license = readme.split('## License')[1]?.trim()
    if (license) sections.push(license.replaceAll('&lt;','<').replaceAll('&gt;','>'))
  }
  if (manifest.name === 'dingbat-to-unicode' && !sections.length) {
    sections.push(await readFile(path.join(root, 'notices/dingbat-to-unicode.txt'), 'utf8'))
  }
  if (manifest.name === 'pako') {
    const sourceFiles = inputs.filter(file => file.startsWith(path.relative(root,directory)+'/lib/zlib/'))
    const embeddedNotices = new Set()
    for (const file of sourceFiles) {
      const source = await readFile(path.join(root,file), 'utf8')
      const notice = source.match(/^\/\/ \(C\)[\s\S]*?\n\/\/ 3\. This notice may not be removed or altered from any source distribution\./m)
      if (notice) embeddedNotices.add(notice[0])
    }
    sections.push(...[...embeddedNotices].sort())
  }
  if (!sections.length) throw new Error(`Review and add missing notices for ${name} before sharing the new bundle.`)
  bundledPackages[name] = manifest.license
  notices.push(`${name} — ${manifest.license}\n\n${sections.join('\n\n')}`)
}
const noticePath = path.join(out, 'THIRD-PARTY-NOTICES.txt')
await writeFile(noticePath, 'Third-party notices for the bundled JavaScript document readers\n\n'+notices.join('\n\n')+'\n')
const hashes = {}
for (const file of ['legal-service.cjs','pdf.worker.mjs','THIRD-PARTY-NOTICES.txt']) {
  hashes[file] = createHash('sha256').update(await readFile(path.join(out, file))).digest('hex')
}
const manifest = {
  target: 'Node.js 24', files: hashes, bundledPackages,
  optionalExternalSDKs: Object.fromEntries(externalSDKs.map(name => [name, '1.0.0'])),
  externalModuleImports: imports, serviceInputs: inputs, workerSource: 'pdfjs-dist@5.4.296 / legacy/build/pdf.worker.mjs'
}
await writeFile(path.join(out, 'service-manifest.json'), JSON.stringify(manifest, null, 2)+'\n')
console.log('Built the portable service, PDF worker, notices and manifest in dist/.')
