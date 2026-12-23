// Save points for a folder an AI works in: a copy that takes a moment and almost no space (the Mac's file system shares
// unchanged data), and going back to one. Going back first saves how things are now, so that can be undone too.
import crypto from 'node:crypto'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { DATA, chatFile, readJson, run, writeJson } from './fleet.mjs'

export const ROOT = path.join(DATA, 'savepoints')
const KEEP = 15, MAX_FILES = 150000
const boxOf = dir => path.join(ROOT, `${path.basename(dir).replace(/[^\w.-]+/g, '-').slice(0, 30)}-${crypto.createHash('md5').update(dir).digest('hex').slice(0, 8)}`)
const PROJECT = ['package.json', 'PROJECT_MAP.md', 'pyproject.toml', 'Cargo.toml', 'Package.swift', 'go.mod', 'CLAUDE.md', 'AGENTS.md']
const SHELVES = new Set(['Developer', 'Projects', 'Desktop', 'Documents', 'Downloads', 'Movies', 'Pictures', 'Music', 'Applications', 'Public', 'Code', 'code', 'dev', 'src', 'work', 'repos', 'Sites'])
// Settings and logins of programs: never copied, never rolled back.
const PRIVATE = /^(Library|\.(ai-accounts|ai-link|ssh|gnupg|codex|gemini|config|aws|docker|Trash|cache|npm|local))$/

// The project a path belongs to: its git repository, else the closest folder that looks like a project, else the first
// folder below ~/Developer and the like. '' for the home folder itself, a whole shelf, or a hidden folder: those are never
// saved or undone.
export function projectOf(file, home = os.homedir()) {
  const rel = path.relative(home, file)
  if (!rel || rel.startsWith('..')) return ''
  const parts = rel.split(path.sep), shelf = SHELVES.has(parts[0])
  if (PRIVATE.test(parts[0]) || /^\.claude\/plugins\b|\.app(\/|$)/.test(rel)) return ''
  const isDir = d => { try { return fs.statSync(d).isDirectory() } catch { return false } }
  let near = ''
  for (let i = parts.length; i > (shelf || parts[0].startsWith('.') ? 1 : 0); i--) {
    const dir = path.join(home, ...parts.slice(0, i))
    if (!isDir(dir)) continue
    if (fs.existsSync(path.join(dir, '.git'))) return dir
    if (!near && PROJECT.some(p => fs.existsSync(path.join(dir, p)))) near = dir
  }
  if (near || parts[0].startsWith('.')) return near
  const top = path.join(home, ...parts.slice(0, shelf ? 2 : 1))
  return (!shelf || parts.length > 1) && isDir(top) ? top : ''
}
// Folders this AI works in, most mentioned first: its own folder when that is a project, and those its chat talks about.
export function foldersOf(id, home = os.homedir()) {
  const count = new Map(), own = id?.cwd && projectOf(id.cwd, home), seen = new Map()
  if (own) count.set(own, 1e6)
  try {
    const file = chatFile(id), fd = fs.openSync(file, 'r'), size = fs.fstatSync(fd).size, n = Math.min(size, 4 << 20), buf = Buffer.alloc(n)
    fs.readSync(fd, buf, 0, n, size - n)
    fs.closeSync(fd)
    const at = home.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
    for (const m of buf.toString('utf8').matchAll(new RegExp(`(?:${at}|~)/([\\w@.+-][^\\s"'\`\\\\):,;<>|*?\\]}]*)`, 'g'))) {
      const file = path.join(home, m[1])
      // The real spelling: on a Mac ~/Desktop/shop and ~/Desktop/Shop are one folder.
      if (!seen.has(file)) { const dir = projectOf(file, home); seen.set(file, dir && fs.realpathSync.native(dir)) }
      const dir = seen.get(file)
      if (dir) count.set(dir, (count.get(dir) || 0) + 1)
    }
  } catch {}
  return [...count].sort((a, z) => z[1] - a[1]).map(([dir]) => dir).slice(0, 8)
}
async function countFiles(dir) { return Number((await run('sh', ['-c', `find "$1" -type f 2>/dev/null | head -${MAX_FILES + 1} | wc -l`, 'sh', dir], { timeout: 20000 })).out.trim()) || 0 }

export function points(dir) {
  const box = boxOf(dir)
  try { return fs.readdirSync(box).map(n => ({ ...readJson(path.join(box, n, 'point.json')), path: path.join(box, n) })).filter(p => p.at && fs.existsSync(path.join(p.path, 'files'))).sort((a, z) => z.at - a.at) } catch { return [] }
}
export async function savePoint(dir, note = '') {
  const real = fs.realpathSync(dir)
  if (projectOf(real) === '') return { ok: false, message: 'this folder is too general to save' }
  const files = await countFiles(real)
  if (!files) return { ok: false, message: 'the folder is empty' }
  if (files > MAX_FILES) return { ok: false, message: 'the folder has too many files to save' }
  const at = Date.now(), here = path.join(boxOf(dir), String(at)), tmp = `${here}.part`
  fs.mkdirSync(tmp, { recursive: true, mode: 0o700 })
  const mac = process.platform === 'darwin'
  const r = await run('cp', mac ? ['-Rcp', real, path.join(tmp, 'files')] : ['-a', '--reflink=auto', real, path.join(tmp, 'files')], { timeout: 300000 })
  // cp also complains about sockets and the like, which are not files to keep; missing files are what counts.
  if (!r.ok && await countFiles(path.join(tmp, 'files')) < files) { fs.rmSync(tmp, { recursive: true, force: true }); return { ok: false, message: 'the copy did not finish (disk full?)' } }
  writeJson(path.join(tmp, 'point.json'), { dir, at, files, note })
  fs.renameSync(tmp, here)
  for (const old of points(dir).slice(KEEP)) fs.rmSync(old.path, { recursive: true, force: true })
  return { ok: true, at, files, ms: Date.now() - at, path: here }
}
const sync = (from, to, extra = []) => run('rsync', ['-a', '--checksum', '--delete', ...extra, `${from}/`, `${to}/`], { timeout: 300000 })
// Files that are different, new or gone compared with a save point.
export async function changedSince(point) {
  if (!fs.existsSync(point.dir)) return [{ file: path.basename(point.dir), how: 'gone' }]
  const { out } = await sync(path.join(point.path, 'files'), point.dir, ['-n', '--itemize-changes'])
  return out.split('\n').map(l => /^\*deleting\s+(.*)$/.exec(l) ? { file: RegExp.$1, how: 'new' } : /^[<>c]f(\+*)\S*\s+(.*)$/.exec(l) ? { file: RegExp.$2, how: RegExp.$1 ? 'gone' : 'changed' } : null).filter(f => f && !f.file.endsWith('/'))
}
export async function goBack(point) {
  const now = fs.existsSync(point.dir) ? await savePoint(point.dir, 'before going back') : { ok: true }
  if (!now.ok) return now
  fs.mkdirSync(point.dir, { recursive: true })
  const r = await sync(path.join(point.path, 'files'), point.dir)
  return r.ok ? { ok: true } : { ok: false, message: 'some files could not be put back' }
}
