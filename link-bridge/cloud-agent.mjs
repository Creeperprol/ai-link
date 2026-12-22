#!/usr/bin/env node
// AI Link cloud agent: syncs this Mac's sessions to the Cloudflare relay (ai-remote/cloud) and runs
// the prompts / nudges / spawns the AI Remote app queues there. Needs ~/.ai-link/cloud.json {"url","key"}.
// Dependency-free, Node 18+, macOS (tmux panes or Terminal.app tabs).
import crypto from 'node:crypto'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { execFile } from 'node:child_process'
import { fileURLToPath } from 'node:url'
import { chatText, chunkText } from './chat.mjs'
import { hostIds } from './hosts.mjs'
import { paneState, readUsage } from './radar.mjs'
import { readCache, formatPlan, readClaudePlan } from './accounts.mjs'
import { TaskStore, RESULTS_DIR, taskPrompt, pickWorker } from './remote-tasks.mjs'
import { ROOMS, aiPanes, humanSay, modeOf, parseTranscript, slug } from './room.mjs'

const HOME = path.join(os.homedir(), '.ai-link')
const INTERVAL = Number(process.env.LINK_CLOUD_INTERVAL_MS) || 3000
const MACHINE = os.hostname()
const CLIS = { claude: 'claude', codex: 'codex', agy: 'agy' }

const readJson = f => { try { return JSON.parse(fs.readFileSync(f, 'utf8')) } catch { return null } }
const writeFileAtomic = (file, data) => {
  const tmp = `${file}.${process.pid}.${crypto.randomBytes(3).toString('hex')}.tmp`
  fs.writeFileSync(tmp, data)
  fs.renameSync(tmp, file)
}
const sleep = ms => new Promise(r => setTimeout(r, ms))
const run = (cmd, args) => new Promise(res => execFile(cmd, args, { timeout: 8000 }, (e, out) => res(e ? null : out)))
const alive = pid => { try { process.kill(pid, 0); return true } catch (e) { return e.code === 'EPERM' } }

let store = new TaskStore()
const hashes = new Map()
const recentFiles = []

export const safeFileName = raw => {
  let s = String(raw || 'file').replace(/[\0\/\\]+/g, '_').replace(/\.\.+/g, '_').trim()
  if (!s || s === '.') s = 'file'
  return s.slice(0, 200)
}

export const uniqueFilePath = (dir, name) => {
  let candidate = path.join(dir, name)
  if (!fs.existsSync(candidate)) return candidate
  const ext = path.extname(name)
  const hasExt = ext && ext !== name
  const stem = hasExt ? name.slice(0, -ext.length) : name
  const suffix = hasExt ? ext : ''
  let n = 2
  while (fs.existsSync(path.join(dir, `${stem} (${n})${suffix}`))) n++
  return path.join(dir, `${stem} (${n})${suffix}`)
}

export function filesSummary(list = recentFiles) {
  return list.slice(0, 10)
}

const recordFile = (list, entry) => {
  list.unshift(entry)
  if (list.length > 10) list.length = 10
}

export async function handleFileCmd(
  cmd,
  peers = [],
  {
    base = '',
    key = '',
    fetchImpl = fetch,
    homeDir = os.homedir(),
    linkHome = HOME,
    type = typeInto,
    filesList = recentFiles,
    log = console.log,
  } = {}
) {
  const fid = String(cmd?.fid || '')
  const name = safeFileName(cmd?.name)
  const expectedSize = Number(cmd?.size)
  const chunks = Number(cmd?.chunks) || 0
  if (!fid || !base) return { ok: false, reason: 'missing fid or base' }

  const headers = key ? { authorization: `Bearer ${key}` } : {}
  const parts = []
  let ok = true
  try {
    for (let i = 0; i < chunks; i++) {
      const res = await fetchImpl(`${base}/api/file/${encodeURIComponent(fid)}/${i}`, { headers })
      if (!res.ok) { ok = false; break }
      parts.push(Buffer.from(await res.arrayBuffer()))
    }
    const buf = Buffer.concat(parts)
    if (ok && Number.isFinite(expectedSize) && expectedSize >= 0 && buf.length !== expectedSize) {
      ok = false
    }
    if (!ok) {
      recordFile(filesList, { name, size: buf.length || (Number.isFinite(expectedSize) ? expectedSize : 0), path: '', at: Date.now(), ok: false })
      log(`link cloud-agent: file ${name} failed download/size check`)
      return { ok: false, reason: 'download or size mismatch' }
    }

    const target = cmd?.target && typeof cmd.target === 'object' ? cmd.target : { kind: 'inbox' }
    let targetDir = path.join(homeDir, 'AI Link Inbox')
    if (target.kind === 'studio') {
      const rooms = readJson(path.join(linkHome, 'office-rooms.json'))
      const room = Array.isArray(rooms) ? rooms.find(r => r?.id === target.id) : null
      const folder = String(room?.folder || '').trim()
      if (folder) targetDir = folder
    }

    fs.mkdirSync(targetDir, { recursive: true })
    const dest = uniqueFilePath(targetDir, name)
    writeFileAtomic(dest, buf)

    if (target.kind === 'session' && target.id) {
      const peer = peers.find(p => p.id === target.id)
      if (peer) {
        const note = String(cmd?.note || '').trim()
        await type(peer, `[phone file] ${dest}${note ? ` ${note}` : ''}`)
      }
    }

    recordFile(filesList, { name: path.basename(dest), size: buf.length, path: dest, at: Date.now(), ok: true })
    return { ok: true, path: dest, size: buf.length }
  } finally {
    await fetchImpl(`${base}/api/file/${encodeURIComponent(fid)}`, { method: 'DELETE', headers }).catch(() => {})
  }
}

// Last lines of a session's pane, plain text, for the app's grid squares and finished-task previews.
const stripAnsi = t => String(t).replace(/\x1b\[[0-9;?]*[ -\/]*[@-~]/g, '')
const tailOf = async (p, n = 12) => {
  if (!p.pane) return ''
  const out = await run('tmux', ['capture-pane', '-p', '-t', p.pane, '-S', '-60'])
  return out ? stripAnsi(out).split('\n').map(l => l.trimEnd()).filter(l => l.trim()).slice(-n).join('\n').slice(-2500) : ''
}
const withLive = async peers => {
  const paneMap = new Map()
  const paneLines = await run('tmux', ['list-panes', '-a', '-F', '#{pane_id}\t#{session_name}\t#{session_name}:#{window_index}'])
  if (paneLines) {
    for (const line of String(paneLines).split('\n')) {
      const [paneId, sess, win] = line.split('\t')
      if (paneId && sess) paneMap.set(paneId.trim(), { session: sess.trim(), window: (win || sess).trim() })
    }
  }
  for (const p of peers) {
    if (!p.pane) { p.state = 'idle'; p.tail = ''; continue }
    const info = paneMap.get(p.pane)
    if (info) {
      p.session = info.session
      p.window = info.window
      p.windowName = info.session
    }
    const raw = await run('tmux', ['capture-pane', '-p', '-t', p.pane, '-S', '-20'])
    const { state, hash } = paneState(raw || '', hashes.get(p.id))
    hashes.set(p.id, hash)
    p.state = state
    p.tail = await tailOf(p, 12)
    p.openTasks = store.tasks.filter(t => t.to === p.id && t.status === 'running').length
  }
  return peers
}

// The phone asks for "agy" or "agy:2" (CLI and ai-account; the relay passes the string through unchanged).
export const parseSpawn = v => {
  const [cli, account = ''] = String(v || 'claude').split(':')
  return CLIS[cli] ? { cli, account: /^[\w@.-]{1,20}$/.test(account) && account !== 'main' ? account : '' } : null
}
// The shell command for a new session in tmux. An interactive zsh runs the user's claude / codex / agy functions
// (~/.zshrc), which pick the account ("agy 2"), trust the folder and pass the usual flags. Codex gets its tmux pane
// for link the same way the grid does.
export const sessionCommand = ({ cli, account }) => {
  const extra = cli === 'codex' ? ` -c "mcp_servers.link.env.LINK_PANE=\\"$TMUX_PANE\\""` : ''
  return `zsh -ic 'LINK_CLI=${cli} ${CLIS[cli]}${account ? ` ${account}` : ''}${extra}'`
}
// Sessions summoned from the phone run in the background: their own detached tmux session "phone",
// never a window in the session you are looking at. Attach any time with: tmux attach -t phone
export const PHONE_SESSION = 'phone'
export const openInTmux = async (spec, { tmux = run } = {}) => {
  const sessions = String(await tmux('tmux', ['list-sessions', '-F', '#{session_name}']) || '').split('\n').filter(Boolean)
  if (!sessions.includes(PHONE_SESSION)) {
    return ((await tmux('tmux', ['new-session', '-d', '-s', PHONE_SESSION, '-n', spec.cli, '-P', '-F', '#{pane_id}', '-c', os.homedir(), sessionCommand(spec)])) || '').trim()
  }
  return ((await tmux('tmux', ['new-window', '-d', '-t', `${PHONE_SESSION}:`, '-n', spec.cli, '-P', '-F', '#{pane_id}', '-c', os.homedir(), sessionCommand(spec)])) || '').trim()
}

// A brand-new session in tmux for a task: returns its peer once it has joined link (or null).
const newSession = async (cli = 'claude') => {
  const spec = parseSpawn(cli) || { cli: 'claude', account: '' }
  const pane = await openInTmux(spec)
  if (!pane) return null
  for (let i = 0; i < 40; i++) {
    await sleep(1500)
    const p = localPeers().find(x => x.pane === pane)
    if (p) { await sleep(2500); return p }
  }
  return { id: '', name: `${cli} ${pane}`, pane, tty: '' }
}

const startTask = async (cmd, peers) => {
  const live = await withLive(peers)
  let target = cmd.to === 'new' ? await newSession(cmd.cli) : cmd.to === 'auto' ? pickWorker(live, store.tasks) : live.find(p => p.id === cmd.to)
  if (!target && cmd.to !== 'new') target = await newSession('claude')
  const t = store.add({ id: cmd.tid, text: cmd.text, to: target?.id || '', toName: target?.name || 'nobody' })
  if (!target) { t.status = 'lost'; t.summary = 'No session could take it.'; store.save(); return }
  const ok = await typeInto(target, PHONE_NOTE + taskPrompt(t.id, t.text, path.join(RESULTS_DIR, `${t.id}.md`)))
  if (!ok) { t.status = 'lost'; t.summary = 'Could not type into the session.'; store.save() }
}

// Claude usage for the app's Usage tab: account limits (same for every session) and each live session's context.
// Reset times come as epoch seconds (statusline) or an ISO string (usage-bar plugin): always epoch ms.
const toMs = v => {
  if (v == null || v === '') return null
  const n = Number(v)
  if (Number.isFinite(n)) return n < 1e12 ? n * 1000 : n
  const t = Date.parse(v)
  return Number.isFinite(t) ? t : null
}
const usageSummary = () => {
  const list = readUsage()
  const limits = list.find(u => u.rateLimits && Object.keys(u.rateLimits).length)?.rateLimits || {}
  const accounts = readCache().map(a => {
    const plan = a.plan || (a.cli === 'claude' ? readClaudePlan(a.account) : formatPlan(a.cli, '', a.limits))
    return { cli: a.cli, account: a.account, ...(plan ? { plan } : {}), inTmux: !!a.inTmux, at: a.at || 0, limits: (a.limits || []).map(l => ({
    // The phone app keys rows by name alone, so agy's two groups ("wk", "5h" each) clashed and only Gemini showed:
    // send the group inside the name ("c+g wk") and leave group out, which every app build shows as is.
    name: l.group ? `${l.group} ${l.name}` : l.name, pct: Number(l.pct) || 0, resetsAt: toMs(l.resetsAt), ...(l.off ? { off: true } : {}) })) }
  })
  return {
    limits: Object.entries(limits).map(([kind, v]) => ({ kind, percentUsed: Number(v?.pct) || 0, resetsAt: toMs(v?.resetsAt) })),
    sessions: list.slice(0, 12).map(u => ({ id: u.id, name: u.name || String(u.id).slice(0, 8), model: u.model || '', effort: u.effort || '', ctxPct: Number(u.ctxPct) || 0, ctxUsed: Number(u.ctxUsed) || 0, ctxLimit: Number(u.ctxLimit) || 0, costUsd: typeof u.costUsd === 'number' ? u.costUsd : null, at: u.at })),
    // Every account Radar tracks (Claude, Codex, agy sign-ins); inTmux = an AI is running on it in tmux.
    accounts,
    updatedAt: list[0]?.at || Math.max(0, ...accounts.map(a => a.at || 0)),
  }
}

const KEYS = { enter: ['Enter'], esc: ['Escape'], 'ctrl-c': ['C-c'], up: ['Up'], down: ['Down'], yes: ['-l', 'y', ';', 'Enter'] }

const localPeers = () => {
  const dir = path.join(HOME, 'peers')
  const hosts = hostIds(HOME)
  const wd = readJson(path.join(HOME, 'watchdog.json'))
  const wdFresh = wd && Date.now() - wd.updatedAt < 30000 ? wd.peers || {} : {}
  const out = []
  for (const f of fs.existsSync(dir) ? fs.readdirSync(dir) : []) {
    const p = f.endsWith('.json') && readJson(path.join(dir, f))
    if (!p || p.remote || !p.id || !p.pid || !alive(p.pid)) continue
    out.push({
      id: p.id, name: p.name || p.id.slice(0, 8), cli: p.cli || 'claude', cwd: p.cwd || '',
      remote: false, machine: MACHINE, pane: p.pane || '', tty: p.tty || '', cliPid: Array.isArray(p.chain) ? p.chain[0] : 0,
      isHost: hosts.has(p.id), seen: p.seen || Date.now(),
      watchdog: wdFresh[p.id] || null,
    })
  }
  return out
}

const OSA = `on run argv
  set theTTY to item 1 of argv
  set theText to item 2 of argv
  tell application "Terminal"
    repeat with w in windows
      repeat with t in tabs of w
        if tty of t is theTTY then
          do script theText in t
          return "ok"
        end if
      end repeat
    end repeat
  end tell
  return "nomatch"
end run`

export const typeInto = async (peer, text, { tmux = run, wait = sleep } = {}) => {
  if (peer.pane) {
    if ((await tmux('tmux', ['send-keys', '-t', peer.pane, '-l', '--', text])) !== null) {
      const delayMs = peer.cli === 'codex' ? 1000 : (/^[\/!]/.test(String(text || '')) ? 400 : 250)
      await wait(delayMs)
      return (await tmux('tmux', ['send-keys', '-t', peer.pane, 'Enter'])) !== null
    }
  }
  if (peer.tty) return ((await tmux('osascript', ['-e', OSA, `/dev/${peer.tty}`, text])) || '').trim() === 'ok'
  return false
}

// Typed before every prompt and task sent from the phone, so the AI knows nobody is at the Mac to answer or click.
export const PHONE_NOTE = '[sent from phone: the user is away from the Mac, nobody is at the keyboard. Do not wait for local input, dialogs or windows; finish on your own and keep the reply short so it reads well on the phone] '

const mapRoomStatus = s => {
  const raw = String(s || '').toLowerCase()
  if (raw === 'paused') return 'paused'
  if (raw === 'talking' || raw === 'running' || raw.startsWith('writing')) return 'running'
  return 'done'
}

// Compact Boss Office state for the phone. Keep project order and only expose the
// latest activity so status responses stay small.
export function bossSummary(file = path.join(HOME, 'boss-projects.json')) {
  const projects = readJson(file)
  if (!Array.isArray(projects)) return []
  return projects.slice(0, 5).map(p => ({
    id: String(p?.id || ''), goal: String(p?.goal || ''), status: String(p?.status || ''),
    brief: String(p?.brief || ''), report: String(p?.report || ''),
    tasks: (Array.isArray(p?.tasks) ? p.tasks : []).map(t => ({
      title: String(t?.title || ''), status: String(t?.status || ''),
      assignee: String(t?.assignee || t?.assigneeName || t?.assigneeId || ''),
    })),
    log: (Array.isArray(p?.log) ? p.log : []).slice(-8).map(String),
  }))
}

export function studiosSummary(linkHome = HOME) {
  const rooms = readJson(path.join(linkHome, 'office-rooms.json'))
  const workers = readJson(path.join(linkHome, 'office-workers.json'))
  if (!Array.isArray(rooms)) return []
  return rooms.map((room, i) => ({
    id: String(room?.id || ''), name: String(room?.name || ''), folder: String(room?.folder || ''),
    colorIndex: Number.isFinite(Number(room?.colorIndex)) ? Number(room.colorIndex) : i,
    departments: Array.isArray(room?.departments) && room.departments.length
      ? room.departments.map(String) : ['ENG'],
    workers: (Array.isArray(workers) ? workers : []).filter(w => w?.roomId === room?.id).map(w => ({
      name: String(w?.name || ''), cli: String(w?.cli || ''), dept: String(w?.department || ''),
      state: String(w?.state || 'idle'), isBoss: !!w?.isBoss,
    })),
  }))
}

export function queueStudioAction(cmd, { home = HOME, now, log = console.log } = {}) {
  const action = String(cmd?.action || '')
  const item = { action }
  if (action === 'add') {
    const name = String(cmd?.name || '').trim().replace(/\s+/g, ' ').slice(0, 48)
    if (!name) { log('link cloud-agent: studio add missing name'); return { ok: false, reason: 'empty name' } }
    item.name = name
    const folder = String(cmd?.folder || '').trim().slice(0, 1024)
    if (folder) item.folder = folder
  } else if (action === 'rename' || action === 'folder' || action === 'delete' || action === 'deptAdd' || action === 'deptRemove' || action === 'deptMove') {
    const id = String(cmd?.id || '').trim().slice(0, 128)
    if (!id) return { ok: false, reason: 'studio id required' }
    item.id = id
    if (action === 'rename') {
      const name = String(cmd?.name || '').trim().replace(/\s+/g, ' ').slice(0, 48)
      if (!name) return { ok: false, reason: 'studio name required' }
      item.name = name
    } else if (action === 'folder') {
      item.folder = String(cmd?.folder || '').trim().slice(0, 1024)
    } else if (action === 'deptAdd' || action === 'deptRemove') {
      const dept = String(cmd?.dept || '').trim().toUpperCase().slice(0, 12)
      if (!dept) return { ok: false, reason: 'department required' }
      item.dept = dept
    } else if (action === 'deptMove') {
      const delta = Number(cmd?.delta)
      if (delta !== -1 && delta !== 1) return { ok: false, reason: 'invalid department delta' }
      item.dept = String(cmd?.dept || '').trim().toUpperCase().slice(0, 12)
      if (!item.dept) return { ok: false, reason: 'department required' }
      item.delta = delta
    }
  } else {
    log(`link cloud-agent: unknown studio action "${action}"`)
    return { ok: false, reason: 'invalid action' }
  }
  const inbox = path.join(home, 'studio-inbox')
  fs.mkdirSync(inbox, { recursive: true })
  const stamp = now !== undefined ? String(now) : `${Date.now()}-${crypto.randomBytes(3).toString('hex')}`
  writeFileAtomic(path.join(inbox, `${stamp}.json`), JSON.stringify(item, null, 2))
  return { ok: true }
}

export const queueStudioAdd = (cmd, options) => queueStudioAction({ ...cmd, action: 'add' }, options)

export function queueBossGoal(cmd, { home = HOME, now, log = console.log } = {}) {
  const goal = String(cmd?.goal || '').trim().slice(0, 2000)
  if (!goal) { log('link cloud-agent: boss goal missing goal'); return { ok: false, reason: 'empty goal' } }
  const inbox = path.join(home, 'boss-inbox')
  fs.mkdirSync(inbox, { recursive: true })
  const item = { goal }
  if (cmd.roomId) item.roomId = String(cmd.roomId).slice(0, 128)
  const stamp = now !== undefined ? String(now) : `${Date.now()}-${crypto.randomBytes(3).toString('hex')}`
  writeFileAtomic(path.join(inbox, `${stamp}.json`), JSON.stringify(item, null, 2))
  return { ok: true }
}

export function roomsSummary(dir = ROOMS) {
  const list = []
  let entries = []
  try { entries = fs.readdirSync(dir, { withFileTypes: true }) } catch { return list }
  for (const ent of entries) {
    if (!ent.isDirectory()) continue
    const roomDir = path.join(dir, ent.name)
    const r = readJson(path.join(roomDir, 'room.json'))
    if (!r || typeof r !== 'object') continue
    let transcriptText = ''
    try { transcriptText = fs.readFileSync(path.join(roomDir, 'transcript.md'), 'utf8') } catch {}
    const messages = parseTranscript(transcriptText).slice(-30).map(m => ({
      who: String(m.who || ''),
      text: String(m.text || '').slice(0, 600),
    }))
    const members = (Array.isArray(r.members) ? r.members : []).map(m => ({
      name: String(m?.name || ''),
      cli: String(m?.cli || 'other'),
      pane: String(m?.pane || ''),
    }))
    list.push({
      id: String(r.id || ent.name),
      mode: modeOf(r.mode),
      topic: String(r.topic || ''),
      status: mapRoomStatus(r.status),
      speaking: String(r.speaking || ''),
      turn: Number(r.turn) || 0,
      turns: Number(r.turns) || 0,
      members,
      messages,
      decision: String(r.decision || ''),
      plan: String(r.plan || ''),
      updatedAt: Number(r.updatedAt) || Number(r.createdAt) || 0,
    })
  }
  return list.sort((a, b) => b.updatedAt - a.updatedAt).slice(0, 5)
}

const sq = s => `'${String(s).replace(/'/g, "'\\''")}'`

export async function handleRoomCmd(
  cmd,
  {
    roomsDir = ROOMS,
    tmux = run,
    getAiPanes = self => aiPanes(self, { tmux: async (c, a) => (await tmux(c, a)) || '' }),
    say = humanSay,
    log = console.log,
    roomScript = path.join(path.dirname(fileURLToPath(import.meta.url)), 'room.mjs'),
  } = {}
) {
  const action = String(cmd?.action || '')
  if (action === 'start') {
    const topic = String(cmd.topic || '').replace(/\s+/g, ' ').trim()
    if (!topic) { log('link cloud-agent: room start missing topic'); return { ok: false, reason: 'empty topic' } }
    const mode = modeOf(cmd.mode)
    const rounds = Math.max(1, Math.min(10, Number(cmd.rounds) || 2))
    const live = await getAiPanes('')
    const liveSet = new Set(live.map(p => p.pane))
    const requested = Array.isArray(cmd.panes) ? cmd.panes.map(String) : []
    const panes = [...new Set(requested.filter(p => liveSet.has(p)))]
    if (!panes.length) { log('link cloud-agent: room start has no live AI panes'); return { ok: false, reason: 'no live AI panes' } }
    const winName = `room-${slug(topic).slice(0, 12)}`
    const shellCmd = `node ${sq(roomScript)} ${sq(topic)} --mode ${sq(mode)} --rounds ${rounds} --panes ${sq(panes.join(','))}`
    // Background, like phone-summoned AIs: the detached tmux session "phone", never the window you are in.
    const sessions = String((await tmux('tmux', ['list-sessions', '-F', '#{session_name}'])) || '').split('\n').filter(Boolean)
    if (!sessions.includes(PHONE_SESSION)) await tmux('tmux', ['new-session', '-d', '-s', PHONE_SESSION, '-n', winName, shellCmd])
    else await tmux('tmux', ['new-window', '-d', '-t', `${PHONE_SESSION}:`, '-n', winName, shellCmd])
    return { ok: true, action: 'start', winName, panes }
  }
  if (action === 'say') {
    const roomId = String(cmd.room || '').trim()
    if (!/^[\w-]+$/.test(roomId)) { log('link cloud-agent: room say invalid room id'); return { ok: false, reason: 'invalid room' } }
    const transcript = path.join(roomsDir, roomId, 'transcript.md')
    if (!fs.existsSync(transcript)) { log(`link cloud-agent: room ${roomId} transcript missing`); return { ok: false, reason: 'transcript missing' } }
    const ok = say(transcript, String(cmd.text || ''))
    return { ok, action: 'say', roomId }
  }
  if (action === 'stop') {
    const roomId = String(cmd.room || '').trim()
    if (!/^[\w-]+$/.test(roomId)) { log('link cloud-agent: room stop invalid room id'); return { ok: false, reason: 'invalid room' } }
    const r = readJson(path.join(roomsDir, roomId, 'room.json'))
    if (!r) { log(`link cloud-agent: room ${roomId} not found`); return { ok: false, reason: 'room not found' } }
    let roomPane = String(r.pane || r.roomPane || '').trim()
    if (!roomPane) {
      const out = String((await tmux('tmux', ['list-panes', '-a', '-F', '#{pane_id}\t#{pane_title}\t#{window_name}'])) || '')
      const rows = out.trim().split('\n').filter(Boolean).map(l => l.split('\t'))
      const wantWin = `room-${slug(r.topic || '').slice(0, 12)}`
      const match = rows.find(([, , w]) => w === wantWin) || rows.find(([, t]) => t === 'room')
      if (match?.[0]) roomPane = match[0]
    }
    if (!roomPane) { log(`link cloud-agent: room ${roomId} pane unknown; nothing stopped`); return { ok: false, reason: 'pane unknown' } }
    await tmux('tmux', ['send-keys', '-t', roomPane, 'q'])
    return { ok: true, action: 'stop', roomId, pane: roomPane }
  }
  log(`link cloud-agent: unknown room action "${action}"`)
  return { ok: false, reason: 'unknown action' }
}

export const handle = async (cmd, peers, ctx = {}) => {
  if (cmd.kind === 'file' || cmd.type === 'file') {
    await handleFileCmd(cmd, peers, ctx)
    return
  }
  if ((cmd.kind === 'studio' || cmd.type === 'studio')) {
    queueStudioAction(cmd)
    return
  }
  if (cmd.kind === 'team' || cmd.type === 'team') {
    const actions = ['model', 'add', 'remove', 'start', 'rename-session']
    if (!actions.includes(cmd.action)) return
    const args = [cmd.action]
    const fields = { pane: '--pane', model: '--model', cli: '--cli', name: '--name', workers: '--workers', mix: '--mix', dir: '--dir', session: '--session' }
    for (const [key, flag] of Object.entries(fields)) {
      if (cmd[key] === undefined || cmd[key] === null || String(cmd[key]) === '') continue
      args.push(flag, String(cmd[key]))
    }
    const script = path.join(path.dirname(fileURLToPath(import.meta.url)), 'team.mjs')
    await run('node', [script, ...args])
    return
  }
  if (cmd.kind === 'boss' && cmd.action === 'goal') {
    queueBossGoal(cmd)
    return
  }
  if (cmd.kind === 'room' || cmd.type === 'room') {
    await handleRoomCmd(cmd)
    return
  }
  const byId = new Map(peers.map(p => [p.id, p]))
  if (cmd.type === 'prompt') {
    const type = ctx.type || typeInto
    const tag = cmd.kind === 'task' ? '[remote task] ' : cmd.kind === 'msg' ? '[remote msg] ' : ''
    const targets = cmd.to === 'all' ? peers : [byId.get(cmd.to)].filter(Boolean)
    for (const p of targets) await type(p, tag + cmd.text)
  } else if (cmd.type === 'nudge') {
    const tmux = ctx.tmux || run
    const p = byId.get(cmd.to)
    const keys = KEYS[cmd.action]
    if (p?.pane && keys) {
      if (cmd.action === 'yes') {
        await tmux('tmux', ['send-keys', '-t', p.pane, '-l', 'y'])
        await tmux('tmux', ['send-keys', '-t', p.pane, 'Enter'])
      } else await tmux('tmux', ['send-keys', '-t', p.pane, ...keys])
    }
  } else if (cmd.type === 'task') {
    // Not awaited: opening a new session can take a minute, and the sync loop must keep the phone online.
    startTask(cmd, peers).catch(e => console.error(`link cloud-agent: task ${cmd.tid}: ${e.message}`))
  } else if (cmd.type === 'spawn') {
    // A new session from the phone opens in tmux (not a loose Terminal tab), on the account picked there.
    const spec = parseSpawn(cmd.cli)
    if (spec) await openInTmux(spec)
  }
}

const teamScript = path.join(path.dirname(fileURLToPath(import.meta.url)), 'team.mjs')
const teamCommand = async (action, extraArgs = []) => {
  try {
    const raw = await run('node', [teamScript, action, ...extraArgs])
    return raw ? JSON.parse(raw) : null
  } catch { return null }
}
const teamSummary = async () => (await teamCommand('list', ['--all']))?.panes || []
const teamModels = async () => (await teamCommand('models'))?.models || { agy: [], codex: ['gpt-6-luna'], claude: ['haiku', 'sonnet', 'opus'] }

// Chat view: the app watches "<session id>-chat-last" or "<session id>-chat-<n>" and gets that piece of the whole
// conversation (pieces of <= 19000 chars counted from the start, so older ones never change), headed "#chat <n>/<total>".
const CHAT_ID = /^(.+)-chat-(last|\d+)$/
const capture = async (peers, ids) => {
  const panes = {}
  const chats = new Map() // one read per session per sync, however many pieces are watched
  for (const id of ids) {
    const cm = id.match(CHAT_ID)
    if (cm) {
      const p = peers.find(x => x.id === cm[1])
      if (!p) continue
      if (!chats.has(p.id)) chats.set(p.id, chunkText(await chatText({ cli: p.cli, pid: p.cliPid, pane: p.pane })))
      const chunks = chats.get(p.id)
      const n = cm[2] === 'last' ? chunks.length - 1 : Math.min(Number(cm[2]), chunks.length - 1)
      panes[id] = `#chat ${n}/${chunks.length}\n${chunks[n]}`
      continue
    }
    const p = peers.find(x => x.id === id)
    if (!p) continue
    const out = p.pane ? await run('tmux', ['capture-pane', '-p', '-e', '-t', p.pane, '-S', '-200']) : null
    // The relay keeps the last 20000 chars; trim on a line break here so it never splits a color code.
    let trimmed = out
    if (out && out.length > 19000) {
      const nl = out.indexOf('\n', out.length - 19000)
      trimmed = nl >= 0 ? out.slice(nl + 1) : out.slice(-19000)
    }
    panes[id] = trimmed ?? (p.pane ? '(could not read pane)' : 'No tmux pane for this session; run it inside tmux to view it here.')
  }
  return panes
}

async function main() {
  const cfg = JSON.parse(fs.readFileSync(process.env.LINK_CLOUD_CONFIG || path.join(HOME, 'cloud.json'), 'utf8'))
  const BASE = String(cfg.url).replace(/\/+$/, '')
  const MID = (() => {
    if (typeof cfg.mid === 'string' && cfg.mid.trim()) return cfg.mid.trim()
    const f = path.join(HOME, 'lan-id')
    const j = readJson(f)
    if (typeof j === 'string' && j) return j
    try { return fs.readFileSync(f, 'utf8').trim() || MACHINE } catch { return MACHINE }
  })()
  store = new TaskStore()
  fs.mkdirSync(RESULTS_DIR, { recursive: true })

  let watch = []
  let failures = 0
  console.log(`link cloud-agent: ${MACHINE} (${MID}) -> ${BASE}`)
  for (;;) {
    try {
      const peers = await withLive(localPeers())
      await store.poll(peers, tailOf)
      const res = await fetch(`${BASE}/agent/sync`, {
        method: 'POST',
        headers: { authorization: `Bearer ${cfg.key}`, 'content-type': 'application/json' },
        body: JSON.stringify({ machine: MACHINE, mid: MID, peers: peers.map(({ tty, cliPid, ...rest }) => rest), tasks: store.summary(), usage: usageSummary(), rooms: roomsSummary(), boss: bossSummary(), studios: studiosSummary(), team: await teamSummary(), teamModels: await teamModels(), files: filesSummary(), panes: { ...(await capture(peers, watch)), ...store.duePreviews() } }),
        signal: AbortSignal.timeout(10000),
      })
      if (!res.ok) throw new Error(`HTTP ${res.status}`)
      const { cmds = [], watch: w = [] } = await res.json()
      watch = w
      for (const c of cmds) await handle(c, peers, { base: BASE, key: cfg.key })
      failures = 0
    } catch (e) {
      if (failures++ % 20 === 0) console.error(`link cloud-agent: ${e.message}`)
    }
    await sleep(Math.min(INTERVAL * (1 + failures), 30000))
  }
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fs.realpathSync(fileURLToPath(import.meta.url))) main()
