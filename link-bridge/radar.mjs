#!/usr/bin/env node
// Radar: the tmux left sidebar. Replaces the picker / control panel with a live "mission control":
//  - CREW: every AI pane in tmux with a live state (working / idle / NEEDS YOU when it waits on a permission prompt);
//    a session that finishes or starts waiting rings the bell once. Click a row to jump to that pane.
//  - PHONE: the AI Remote relay (cloud-agent.mjs + the Cloudflare relay). If the agent dies it is restarted by itself,
//    so the phone never shows HTTP 503 "agent offline" for long.
//  - USAGE: Claude 5-hour / weekly / spend limits with reset times, each session's context and cost
//    (from ~/.ai-link/usage/*.json, written by the statusline script on every refresh).
//  - LAN: Claude-to-Claude across devices on the same Wi-Fi. Keeps lan.mjs running (when ~/.ai-link/lan.key exists)
//    and lists the other machines and their sessions; link_peers / link_tell reach them.
//  - MAC: CPU, memory, free disk and battery as small bars.
//  - TASKS: ideas sent from the phone's Tasks tab, running and finished (remote-tasks.mjs).
//  - GIT: branch, changed files and unpushed commits of the folder you are working in.
//  - USAGE: Claude 5-hour / weekly / spend limits with reset times, each session's context and cost
//    (from ~/.ai-link/usage/*.json, written by the statusline script on every refresh).
//  - MAC: CPU, memory, free disk and battery as small bars, plus relay ping.
//  - ROOM: the meeting room (room.mjs): human discussion, AI debate, AI work or review (go/no-go); the latest meeting, who talks now and
//    the file it wrote (m opens a room as the bottom half of this sidebar).
//  - CONTROL: the tmux control panel as click buttons (add pane, split, zoom, resize, kill) on the pane you last used.
// Keys: y approve the first session that NEEDS YOU, n new Claude window, m meeting room, r restart phone agent, q quit.
// Mouse: click a CREW row to jump to it.
import { execFile, execFileSync, spawn } from 'node:child_process'
import crypto from 'node:crypto'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { tmuxControlAction, focusedPaneFrom } from './picker.mjs'
import { latestRoom, MODES, modeOf } from './room.mjs'
import { fitCells, strWidth } from './width.mjs'
import { AI_CMD, answer, captureArgs, cliOf, jump, parseCaptures, questionOf } from './fleet.mjs'
import { keep, letGo } from './keeper.mjs'
import { currentTheme, fg } from './themes.mjs'
import { notifyCrew } from './notify.mjs'
import { accountHomes, accountFromEnv, envFromPs, claudeAccountOf, buildAccounts, readCache, readRemoved, writeCache, agyAccount, agyUsageAccount, parseAgyKeychain, listAllAccounts, nextAccountName, isValidAccountName, accountLaunchCommand, ACCOUNT_CLIS, formatPlan, readClaudePlan } from './accounts.mjs'

const HERE = path.dirname(fileURLToPath(import.meta.url))
const LINK_HOME = process.env.LINK_HOME || path.join(os.homedir(), '.ai-link')
const TICK_MS = 1500
const HEAL_GAP_MS = 60 * 1000
// RADAR_PASSIVE=1: a view-only Radar for extra tmux sessions. It shows everything but never starts the phone agent
// or lan.mjs, so only the Radar in session "main" keeps them alive and two Radars never fight.
const PASSIVE = process.env.RADAR_PASSIVE === '1'
// Many Radars can be open, but only one (the leader) does the shared, heavy work: account usage (`agy usage` boots all
// of agy's MCP servers), keeping the phone agent and LAN link alive, and "needs you" notifications. The others read its
// results. The leader renews a small file every tick; if it dies, another Radar takes over within LEADER_STALE_MS.
const LEADER_STALE_MS = 15 * 1000
export function claimLeader({ file = path.join(LINK_HOME, 'radar-leader.json'), pid = process.pid, now = Date.now(), alive = pidAlive } = {}) {
  let cur = null
  try { cur = JSON.parse(fs.readFileSync(file, 'utf8')) } catch {}
  if (cur && cur.pid !== pid && now - cur.at < LEADER_STALE_MS && alive(cur.pid)) return false
  try {
    fs.mkdirSync(path.dirname(file), { recursive: true })
    const tmp = `${file}.${pid}.tmp`
    fs.writeFileSync(tmp, JSON.stringify({ pid, at: now }))
    fs.renameSync(tmp, file)
    return JSON.parse(fs.readFileSync(file, 'utf8')).pid === pid // two that claim at once: the last one written wins
  } catch { return false }
}
function pidAlive(pid) { try { process.kill(pid, 0); return true } catch (e) { return e.code === 'EPERM' } }
let leader = false
let usageAskedAt = 0
const USAGE_EVERY_MS = 5 * 60 * 1000
const lastAskedAt = () => { try { return fs.statSync(path.join(LINK_HOME, 'accounts-asked')).mtimeMs } catch { return 0 } }
const WIN = process.platform === 'win32'

// ---------- pure helpers (tested) ----------
export { AI_CMD, captureArgs, parseCaptures }
// Questions of other programs; those of Claude Code, Codex and agy are read by questionOf (fleet.mjs).
const WAITING = /\(y\/n\)|\[y\/N\]|Press enter to confirm|❯ 1\. Yes|Waiting for (your )?approval/i

export function paneState(text, prevHash) {
  const lines = String(text || '').split('\n').filter(l => l.trim())
  const tail = lines.slice(-15).join('\n')
  const hash = crypto.createHash('md5').update(tail).digest('hex')
  // A permission prompt sits at the very bottom of the screen; only look there, so code on screen never counts.
  const asks = questionOf(text || '')
  if (asks) return { state: asks.kind === 'limit' ? 'limit' : 'waiting', hash }
  if (WAITING.test(lines.slice(-4).join('\n'))) return { state: 'waiting', hash }
  return { state: prevHash && prevHash !== hash ? 'working' : 'idle', hash }
}

// One bell per change into "waiting", or from working to idle (finished).
const RING_MIN_WORK_MS = 30 * 1000
const RING_COOLDOWN_MS = 3 * 60 * 1000
// One cooldown file shared by every radar process: true when this radar may notify for the pane now.
export function claimRing(pane, { file = path.join(os.homedir(), '.ai-link', 'ring-cooldown.json'), now = Date.now() } = {}) {
  let seen = {}
  try { seen = JSON.parse(fs.readFileSync(file, 'utf8')) || {} } catch {}
  if (now - Number(seen[pane] || 0) < RING_COOLDOWN_MS) return false
  seen[pane] = now
  for (const k of Object.keys(seen)) if (now - seen[k] > 24 * 3600 * 1000) delete seen[k]
  try {
    fs.mkdirSync(path.dirname(file), { recursive: true })
    const tmp = `${file}.${process.pid}.${crypto.randomBytes(3).toString('hex')}.tmp`
    fs.writeFileSync(tmp, JSON.stringify(seen))
    fs.renameSync(tmp, file)
  } catch {}
  return true
}

export const shouldRing = (prev, next) => (next === 'waiting' && prev !== 'waiting') || (prev === 'working' && next === 'idle')

export function bar(frac, width) {
  const f = Math.max(0, Math.min(1, Number(frac) || 0))
  const n = Math.round(f * width)
  return '█'.repeat(n) + '░'.repeat(width - n)
}

export const parseBattery = out => {
  const m = String(out).match(/(\d+)%;\s*([\w ]+?);/)
  return m ? { pct: Number(m[1]), state: m[2].trim() } : null
}

export const parseDf = out => {
  const line = String(out).trim().split('\n')[1] || ''
  const c = line.split(/\s+/)
  const size = Number(c[1]), avail = Number(c[3])
  return size > 0 ? { freeGB: avail / 1048576, usedFrac: 1 - avail / size } : null
}

export const parseVmStat = (out, totalBytes) => {
  const page = Number((String(out).match(/page size of (\d+)/) || [])[1]) || 16384
  const get = k => Number((String(out).match(new RegExp(`${k}:\\s+(\\d+)`)) || [])[1]) || 0
  const used = (get('Pages active') + get('Pages wired down') + get('Pages occupied by compressor')) * page
  return totalBytes > 0 ? Math.min(1, used / totalBytes) : 0
}

export const fmtClock = ms => {
  const s = Math.max(0, Math.ceil(ms / 1000))
  return `${String(Math.floor(s / 60)).padStart(2, '0')}:${String(s % 60).padStart(2, '0')}`
}

// Visible width aware cut/pad (ignores ANSI codes).
const strip = s => s.replace(/\x1b\[[0-9;]*m/g, '')
// Emoji and CJK count as two cells (width.mjs), so a line never spills into the next row.
export const fit = (s, w) => fitCells(s, w)

// ---------- shell ----------
const run = (cmd, args, timeout = 4000, opts = {}) => new Promise(r => execFile(cmd, args, { timeout, ...opts }, (e, out) => r(e ? '' : String(out))))

// Like run, but keeps what was printed before a failure (a chain of tmux commands stops at the first pane that is gone).
const runPartial = (cmd, args, timeout = 4000) => new Promise(r => execFile(cmd, args, { timeout, maxBuffer: 8 << 20 }, (e, out) => r(String(out || ''))))

// ---------- state ----------
const S = {
  self: process.env.TMUX_PANE || '',
  crew: [], // { pane, name, cli, state, since }
  hashes: new Map(),
  states: new Map(),
  rows: [], // screen row -> pane
  cpu: 0, mem: 0, disk: null, batt: null,
  lan: { key: false, running: false, healedAt: 0, machines: [] },
  relay: { cfg: null, agent: false, http: 0, ms: 0, healedAt: 0, note: '' },
  room: null,
  tasks: [],
  git: null,
  usage: [],
  codex: null, // Codex account limits from its newest session file
  agy: null, // agy quota groups from `agy usage --json`
  scroll: 0, scrollMax: 0,
  accounts: [], // [{ cli, account, limits: [{ name, pct, resetsAt }], at, inTmux }]
  inTmux: new Set(), // "claude:main", "codex:2" ... accounts with an AI running in a tmux pane
  showAllAccounts: false,
  agySaved: [],
  acctPicker: null, // null | { mode: 'pick'|'new', index, cli, nameBuf, err }
  top: '', uptime: '',
  flash: '',
  lastCpu: os.cpus(),
}

const C = { dim: '\x1b[2m', b: '\x1b[1m', r: '\x1b[0m', g: '\x1b[32m', y: '\x1b[33m', red: '\x1b[31m', c: '\x1b[36m', m: '\x1b[35m', inv: '\x1b[7m' }

// Radar's colours follow the theme picked in the ✦ Menu.
let themed = ''
function wearTheme(t = currentTheme()) {
  if (t.id === themed) return
  themed = t.id
  Object.assign(C, { g: fg(t.good), y: fg(t.busy), red: fg(t.alarm), c: fg(t.accent), m: fg(t.accent) })
}

function readPeers() {
  const byPane = new Map()
  try {
    for (const f of fs.readdirSync(path.join(LINK_HOME, 'peers'))) {
      try {
        const p = JSON.parse(fs.readFileSync(path.join(LINK_HOME, 'peers', f), 'utf8'))
        if (p.pane) byPane.set(p.pane, p)
      } catch {}
    }
  } catch {}
  return byPane
}

async function scanCrew() {
  const out = await run('tmux', ['list-panes', '-a', '-F', ['#{pane_id}', '#{pane_current_command}', '#{session_name}:#{window_index}', '#{session_attached}', '#{@link_name}', '#{@ai_nap}', '#{?@border,#{m:*@border*,#{pane-border-format}},1}', '#{window_id}', '#{pane_title}'].join('\t')])
  const peers = readPeers()
  const crew = []
  const found = []
  S.wiped = new Set()
  for (const line of out.trim().split('\n')) {
    const [pane, cmd, where, attached, link, nap, border, window, title] = line.split('\t')
    if (pane && pane === S.self) S.watched = attached !== '0'
    if (border === '0') S.wiped.add(window)
    if (!pane || pane === S.self) continue
    const peer = peers.get(pane)
    if (nap) { crew.push({ pane, where, name: link || `${nap} ${pane}`, cli: nap, state: 'nap', since: S.states.get(pane)?.state === 'nap' ? S.states.get(pane).since : Date.now() }); S.states.set(pane, { state: 'nap', since: crew.at(-1).since }); continue }
    if (!peer && !AI_CMD.test(cmd || '')) continue
    found.push({ pane, where, title, peer, cli: peer?.cli || cliOf(cmd), name: link || peer?.name })
  }
  // One capture call for all panes. If it stops at a pane that just closed, ask again without that pane.
  const texts = new Map()
  for (let left = found.map(f => f.pane), i = 0; left.length && i < 5; i++) {
    const got = parseCaptures(left, await runPartial('tmux', captureArgs(left)))
    for (const [p, t] of got) texts.set(p, t)
    left = left.slice(got.size + 1)
  }
  for (const { pane, where, title, cli, name = `${cli} ${pane}` } of found) {
    const text = texts.get(pane)
    if (text === undefined) continue
    const { state, hash } = paneState(text, S.hashes.get(pane))
    S.hashes.set(pane, hash)
    const prev = S.states.get(pane)
    if (prev && prev.state !== 'nap' && shouldRing(prev.state, state)) {
      process.stdout.write('\x07')
      S.flash = `${name} ${state === 'waiting' ? 'needs you' : 'finished'}`
      S.flashAt = Date.now()
      // Mac notification with the mascot; only the full Radar sends them, so extra (passive) sidebars do not repeat it.
      // A screen that merely changed (a clock, a spinner) looks like "working" for a moment: only a turn that ran
      // RING_MIN_WORK_MS counts as finished, and every radar shares one per-pane cooldown so several radars never repeat it.
      const worked = prev.state === 'working' ? Date.now() - prev.since : 0
      // Each AI now sends its own "finished" notification (ai-notify, from its instructions); the radar only rings for "needs you".
      if (leader && state === 'waiting' && claimRing(pane)) {
        notifyCrew({ cli, name, state, title, pane, where })
      }
    }
    const since = prev && prev.state === state ? prev.since : Date.now()
    S.states.set(pane, { state, since })
    crew.push({ pane, where, name, cli, state, since })
  }
  const order = { waiting: 0, working: 1, idle: 2, limit: 3, nap: 4 }
  S.crew = crew.sort((a, z) => order[a.state] - order[z.state] || a.name.localeCompare(z.name))
}

function sampleCpu() {
  const now = os.cpus()
  let idle = 0, total = 0
  now.forEach((c, i) => {
    const p = S.lastCpu[i]?.times || c.times
    const t = c.times
    const d = k => t[k] - p[k]
    idle += d('idle')
    total += d('user') + d('nice') + d('sys') + d('idle') + d('irq')
  })
  S.lastCpu = now
  if (total > 0) S.cpu = 1 - idle / total
}

async function sampleSlow() {
  if (WIN) {
    S.mem = 1 - os.freemem() / os.totalmem()
    const out = await run('powershell', ['-NoProfile', '-Command', "$d=Get-PSDrive C; $b=Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue | Select-Object -First 1; \"$($d.Free) $($d.Used) $($b.EstimatedChargeRemaining) $($b.BatteryStatus)\""], 10000)
    const [free, used, pct, bs] = out.trim().split(/\s+/).map(Number)
    S.disk = free > 0 ? { freeGB: free / 1073741824, usedFrac: used / (used + free) } : null
    S.batt = pct > 0 ? { pct, state: bs === 2 ? 'charging' : 'on battery' } : null
    return
  }
  const [vm, df, batt] = await Promise.all([run('vm_stat', []), run('df', ['-k', fs.existsSync('/System/Volumes/Data') ? '/System/Volumes/Data' : '/']), run('pmset', ['-g', 'batt'])])
  S.mem = parseVmStat(vm, os.totalmem())
  S.disk = parseDf(df)
  S.batt = parseBattery(batt)
}

// ---------- Codex and agy usage ----------
// Codex writes its account limits into every session file ("rate_limits": primary/secondary windows).
export const windowName = min => (!min ? '' : min <= 300 ? '5h' : min <= 1440 ? 'day' : min <= 10080 ? 'week' : 'month')
export function parseCodexLimits(text) {
  const lines = String(text || '').split('\n')
  for (let i = lines.length - 1; i >= 0; i--) {
    if (!lines[i].includes('"rate_limits"')) continue
    try {
      const find = o => (o && typeof o === 'object' ? (o.rate_limits || Object.values(o).map(find).find(Boolean)) : null)
      const rl = find(JSON.parse(lines[i]))
      if (!rl) continue
      const win = w => (w && w.used_percent != null ? { name: windowName(w.window_minutes), pct: Number(w.used_percent), resetsAt: w.resets_at || null } : null)
      return { plan: rl.plan_type || '', limits: [win(rl.primary), win(rl.secondary)].filter(Boolean) }
    } catch {}
  }
  return null
}
export function newestCodexSession(home = path.join(os.homedir(), '.codex')) {
  const kids = d => { try { return fs.readdirSync(d).sort().reverse() } catch { return [] } }
  const root = path.join(home, 'sessions')
  let best = null
  // Newest day folders first (sessions/YYYY/MM/DD); stop once a day had files.
  for (const y of kids(root)) for (const m of kids(path.join(root, y))) for (const d of kids(path.join(root, y, m))) {
    const dir = path.join(root, y, m, d)
    for (const f of kids(dir)) {
      if (!f.endsWith('.jsonl')) continue
      const t = fs.statSync(path.join(dir, f)).mtimeMs
      if (!best || t > best.t) best = { file: path.join(dir, f), t }
    }
    if (best) return best.file
  }
  return null
}
export function readCodexUsage(home) {
  const f = newestCodexSession(home)
  if (!f) return null
  try {
    const size = fs.statSync(f).size, len = Math.min(size, 400000)
    const fd = fs.openSync(f, 'r'), buf = Buffer.alloc(len)
    try {
      fs.readSync(fd, buf, 0, len, size - len)
    } finally {
      fs.closeSync(fd)
    }
    const u = parseCodexLimits(buf.toString('utf8'))
    return u && { ...u, at: fs.statSync(f).mtimeMs }
  } catch { return null }
}
// `agy usage --json`: groups of models, each with weekly and 5-hour buckets (remaining_fraction, reset_time).
export function parseAgyUsage(text) {
  try {
    const j = JSON.parse(text)
    const groups = j?.command?.data?.groups || []
    const short = n => (/gemini/i.test(n) ? 'gemini' : /claude|gpt/i.test(n) ? 'clau/gpt' : String(n).toLowerCase().slice(0, 8))
    const out = []
    for (const g of groups) for (const b of g.buckets || []) {
      if (typeof b.remaining_fraction !== 'number' && !b.disabled) continue
      // A switched-off bucket (agy turns the 5-hour limit off at times) is kept as off, so both windows always show.
      out.push({ group: short(g.name), name: b.window === 'weekly' ? 'week' : /5h|five/i.test(`${b.id} ${b.window}`) ? '5h' : String(b.window || ''), pct: b.disabled ? 0 : Math.round((1 - b.remaining_fraction) * 100), resetsAt: b.disabled ? null : b.reset_time || null, ...(b.disabled ? { off: true } : {}) })
    }
    return out
  } catch { return null }
}
// Accounts in use by tmux panes: the AI process under each pane, and its CLAUDE_CONFIG_DIR / CODEX_HOME.
async function scanTmuxAccounts() {
  const panes = (await run('tmux', ['list-panes', '-a', '-F', '#{pane_pid}'])).split('\n').map(Number).filter(Boolean)
  const procs = (await run('ps', ['-Ao', 'pid=,ppid=,comm='])).split('\n').map(l => l.trim().match(/^(\d+)\s+(\d+)\s+(.+)$/)).filter(Boolean).map(m => ({ pid: +m[1], ppid: +m[2], cli: path.basename(m[3]) }))
  const kids = new Map()
  for (const p of procs) (kids.get(p.ppid) || kids.set(p.ppid, []).get(p.ppid)).push(p)
  const set = new Set()
  for (const root of panes) {
    // The pane's shell, its children and grandchildren (claude / codex / agy, maybe under a wrapper).
    const seen = [{ pid: root, cli: procs.find(p => p.pid === root)?.cli || '' }]
    for (let i = 0; i < seen.length && i < 30; i++) for (const k of kids.get(seen[i].pid) || []) seen.push(k)
    for (const p of seen) {
      const base = p.cli.replace(/-real$/i, '').toLowerCase()
      const cli = base === 'claude' || /^\d+\.\d+/.test(base) ? 'claude' : base === 'codex' ? 'codex' : base === 'agy' ? 'agy' : ''
      if (!cli) continue
      const account = cli === 'agy' ? agyAccount() : accountFromEnv(cli, envFromPs(await run('ps', ['eww', '-o', 'command=', '-p', String(p.pid)])))
      set.add(`${cli}:${account}`)
      break
    }
  }
  return set
}
function rebuildAccounts() {
  const claude = (S.usage || []).map(u => { const account = claudeAccountOf(u.id); return { ...u, account, plan: readClaudePlan(account) } })
  const agyNames = listAllAccounts({ agySaved: S.agySaved }).agy
  const known = [...accountHomes('claude').map(h => `claude:${h.account}`), ...accountHomes('codex').map(h => `codex:${h.account}`), ...agyNames.map(a => `agy:${a}`)]
  S.accounts = buildAccounts({ claude, codex: S.codexByAcc || {}, agy: S.agy, inTmux: S.inTmux, known, cache: S.accounts.length ? S.accounts : readCache(), removed: readRemoved() })
}
async function refreshAgySaved() {
  if (WIN) return
  S.agySaved = parseAgyKeychain(await run('security', ['dump-keychain'], 5000))
}
// Email of the agy login that is live right now (keychain gemini/antigravity-unified), '' if unknown.
async function agyLiveEmail() {
  for (const acct of ['antigravity-unified', 'antigravity']) {
    let raw = String((await run('security', ['find-generic-password', '-s', 'gemini', '-a', acct, '-w'], 5000)) || '').trim()
    if (!raw) continue
    if (raw.startsWith('go-keyring-base64:')) raw = raw.slice(18)
    try { const j = JSON.parse(Buffer.from(raw, 'base64').toString('utf8')); if (j.id_token_email) return String(j.id_token_email) } catch {}
  }
  return ''
}
const readAgyEmails = () => { try { return JSON.parse(fs.readFileSync(path.join(os.homedir(), '.ai-link', 'agy-emails.json'), 'utf8')) || {} } catch { return {} } }

async function sampleAiUsage() {
  try { fs.writeFileSync(path.join(LINK_HOME, 'accounts-asked'), '') } catch {}
  S.codexByAcc = Object.fromEntries(accountHomes('codex').map(h => [h.account, readCodexUsage(h.dir)]))
  S.inTmux = await scanTmuxAccounts()
  await refreshAgySaved()
  const agyEnv = { ...process.env }
  delete agyEnv.TMUX_PANE
  delete agyEnv.LINK_PANE
  delete agyEnv.LINK_NAME
  const before = agyAccount()
  const out = await run('agy', ['usage', '--json'], 20000, { env: agyEnv })
  const u = parseAgyUsage(out)
  const account = agyUsageAccount({ before, after: agyAccount(), liveEmail: await agyLiveEmail(), emails: readAgyEmails() })
  if (u && account) S.agy = { limits: u, at: Date.now(), account }
  rebuildAccounts()
  writeCache(S.accounts)
}
// Not the leader: show what the leader wrote.
function adoptAccounts() {
  S.accounts = readCache()
  S.inTmux = new Set(S.accounts.filter(a => a.inTmux).map(a => `${a.cli}:${a.account}`))
  S.agySaved = S.accounts.filter(a => a.cli === 'agy').map(a => a.account)
}

async function checkRelay({ heal = true, force = false } = {}) {
  const R = S.relay
  try {
    R.cfg = JSON.parse(fs.readFileSync(path.join(LINK_HOME, 'cloud.json'), 'utf8'))
  } catch {
    R.cfg = null
    return
  }
  R.agent = await running('cloud-agent.mjs')
  if ((!R.agent && heal && leader && Date.now() - R.healedAt > HEAL_GAP_MS) || force) {
    if (force) await (WIN ? run('powershell', ['-NoProfile', '-Command', `Get-CimInstance Win32_Process -Filter "Name='node.exe'" | Where-Object { $_.CommandLine -like '*cloud-agent.mjs*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }`]) : run('pkill', ['-f', 'cloud-agent.mjs']))
    startScript('cloud-agent.mjs', 'cloud-agent.log')
    R.healedAt = Date.now()
    R.note = `agent restarted ${new Date().toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}`
    R.agent = true
  }
  try {
    const t0 = Date.now()
    const res = await fetch(new URL('/api/status', R.cfg.url), { headers: { authorization: `Bearer ${R.cfg.key}` }, signal: AbortSignal.timeout(5000) })
    R.http = res.status
    R.ms = Date.now() - t0
  } catch {
    R.http = -1
  }
}

// Newest usage snapshot per session from the statusline, dropping ones older than 30 minutes.
export function readUsage(dir = path.join(LINK_HOME, 'usage'), now = Date.now()) {
  const out = []
  try {
    for (const f of fs.readdirSync(dir)) {
      if (!f.endsWith('.json')) continue
      try {
        const u = JSON.parse(fs.readFileSync(path.join(dir, f), 'utf8'))
        if (now - (u.at || 0) < 30 * 60 * 1000) out.push(u)
        else if (now - (u.at || 0) > 7 * 86400 * 1000) fs.rmSync(path.join(dir, f), { force: true })
      } catch {}
    }
  } catch {}
  return out.sort((a, z) => z.at - a.at)
}

const parseTs = v => (typeof v === 'number' || /^\d+(\.\d+)?$/.test(String(v)) ? Number(v) * (Number(v) < 1e12 ? 1000 : 1) : Date.parse(v))

// "in 2h13m" / "Fri 09:00" for a reset time in epoch seconds or an ISO string.
export const resetIn = (v, now = Date.now()) => {
  if (!v) return ''
  const t = parseTs(v)
  const ms = t - now
  if (!(ms > 0)) return 'now'
  const h = Math.floor(ms / 3600000), m = Math.floor((ms % 3600000) / 60000)
  if (h >= 24) return new Date(t).toLocaleString([], { weekday: 'short', hour: '2-digit', minute: '2-digit' })
  return h ? `${h}h${String(m).padStart(2, '0')}m` : `${m}m`
}

async function sampleInfo() {
  if (WIN) {
    const out = await run('powershell', ['-NoProfile', '-Command', '(Get-Process | Sort-Object CPU -Descending | Select-Object -First 1).ProcessName'], 8000)
    S.top = out.trim().slice(0, 14)
  } else {
    const top = await run('ps', ['-Ao', 'pcpu=,comm=', '-r'])
    const m = (top.trim().split('\n')[0] || '').trim().match(/^([\d.]+)\s+(.+)$/)
    S.top = m ? `${path.basename(m[2]).slice(0, 14)} ${Math.round(Number(m[1]))}%` : ''
  }
  const up = os.uptime()
  S.uptime = up >= 86400 ? `${Math.floor(up / 86400)}d${Math.floor((up % 86400) / 3600)}h` : `${Math.floor(up / 3600)}h${Math.floor((up % 3600) / 60)}m`
}

function readTasks() {
  try {
    S.tasks = JSON.parse(fs.readFileSync(path.join(LINK_HOME, 'remote-tasks.json'), 'utf8')).slice(-6).reverse()
  } catch {
    S.tasks = []
  }
}

// The folder of the last pane you used that is not this sidebar.
export const parseGit = (branchOut, statusOut, aheadOut) => {
  const branch = String(branchOut).trim()
  if (!branch) return null
  const changed = String(statusOut).split('\n').filter(l => l.trim()).length
  return { branch, changed, ahead: Number(String(aheadOut).trim()) || 0 }
}
async function sampleGit() {
  const target = S.crew.find(c => c.pane)?.pane || ''
  const dir = (await run('tmux', ['display-message', '-p', '-t', target || '{last}', '#{pane_current_path}'])).trim()
  if (!dir) return (S.git = null)
  const [b, st, ah] = await Promise.all([run('git', ['-C', dir, 'branch', '--show-current']), run('git', ['-C', dir, 'status', '--porcelain']), run('git', ['-C', dir, 'rev-list', '--count', '@{u}..HEAD'])])
  S.git = parseGit(b, st, ah)
  if (S.git) S.git.dir = path.basename(dir)
}

// Is a link-bridge script (cloud-agent.mjs, lan.mjs) running? pgrep on macOS/Linux, CIM on Windows.
async function running(script) {
  if (WIN) {
    const out = await run('powershell', ['-NoProfile', '-Command', `(Get-CimInstance Win32_Process -Filter "Name='node.exe'" | Where-Object { $_.CommandLine -like '*${script}*' }).Count`], 8000)
    return Number(out.trim()) > 0
  }
  return Boolean((await run('pgrep', ['-f', script])).trim())
}
function startScript(script, log) {
  fs.mkdirSync(LINK_HOME, { recursive: true })
  const fd = fs.openSync(path.join(LINK_HOME, log), 'a')
  try {
    spawn(process.execPath, [path.join(HERE, script)], { detached: true, stdio: ['ignore', fd, fd], windowsHide: true }).unref()
  } finally {
    fs.closeSync(fd)
  }
}

// LAN: lan.mjs kept alive; other machines' sessions are the peers it writes with remote: true.
async function checkLan() {
  const L = S.lan
  L.key = fs.existsSync(path.join(LINK_HOME, 'lan.key'))
  if (!L.key) return
  L.running = await running('lan.mjs')
  if (leader && !L.running && Date.now() - L.healedAt > HEAL_GAP_MS) {
    startScript('lan.mjs', 'lan.log')
    L.healedAt = Date.now()
    L.running = true
  }
  const machines = new Map()
  try {
    for (const f of fs.readdirSync(path.join(LINK_HOME, 'peers'))) {
      try {
        const p = JSON.parse(fs.readFileSync(path.join(LINK_HOME, 'peers', f), 'utf8'))
        if (!p.remote || Date.now() - p.seen > 60_000) continue
        const m = machines.get(p.machine) || []
        m.push(p)
        machines.set(p.machine, m)
      } catch {}
    }
  } catch {}
  L.machines = [...machines].map(([name, list]) => ({ name, sessions: list.map(p => `${p.name} [${p.cli}]`) }))
}

// ---------- render ----------
// Dark pills with coloured text (256-colour): panes cyan, zoom violet, resize amber, kill red.
const pill = fg => `\x1b[48;5;236m\x1b[38;5;${fg}m\x1b[1m`
export const CONTROLS = [
  { label: '+pane', action: 'new-window', style: pill(81) },
  { label: '│split', action: 'split-h', style: pill(81) },
  { label: '─split', action: 'split-v', style: pill(81) },
  { label: 'zoom', action: 'zoom', style: pill(141) },
  { label: 'rename', action: 'rename-session', style: pill(141) },
  { label: '◀', action: 'resize-left', style: pill(221) },
  { label: '▶', action: 'resize-right', style: pill(221) },
  { label: '▲', action: 'resize-up', style: pill(221) },
  { label: '▼', action: 'resize-down', style: pill(221) },
  { label: 'kill', action: 'kill', style: `\x1b[48;5;52m\x1b[38;5;210m\x1b[1m` },
]
let killArmed = 0
async function control(action) {
  if (action === 'rename-session') {
    // One call for both (session names cannot hold a tab), so the prompt opens before the person starts typing.
    const [sess = '', client = ''] = S.self ? (await run('tmux', ['list-clients', '-t', S.self, '-F', '#{session_name}\t#{client_name}'])).split('\n')[0].split('\t') : []
    const cmd = sess ? `rename-session -t "${sess}" '%%'` : "rename-session '%%'"
    await run('tmux', ['command-prompt', ...(client ? ['-t', client] : []), '-p', `rename ${sess || '#S'} to:`, cmd])
    S.flash = 'rename session'
    S.flashAt = Date.now()
    return
  }
  if (action === 'kill' && Date.now() - killArmed > 4000) {
    killArmed = Date.now()
    S.flash = 'click kill again to close the pane'
    S.flashAt = Date.now()
    return
  }
  killArmed = 0
  const focused = focusedPaneFrom(await run('tmux', ['list-panes', ...(S.self ? ['-t', S.self] : []), '-F', '#{pane_id}\t#{pane_active}\t#{pane_last}']), S.self)
  // Resizing ◀ ▶ moves the sidebar edge; the others act on the pane you last used.
  const item = focused && !/^resize-(left|right)$/.test(action) ? { pane: focused, cwd: (await run('tmux', ['display-message', '-p', '-t', focused, '#{pane_current_path}'])).trim() } : null
  const res = await tmuxControlAction(action, item, { tmuxSidebar: true, selfPane: S.self, dir: os.homedir() })
  S.flash = res?.message || action
  S.flashAt = Date.now()
}

const dotOf = state => ({ waiting: `${C.red}${C.b}!`, working: `${C.y}●`, idle: `${C.g}○`, limit: `${C.red}⊘`, nap: `${C.dim}z` }[state] || ' ')
const ago = ms => {
  const s = Math.floor(ms / 1000)
  return s < 60 ? `${s}s` : s < 3600 ? `${Math.floor(s / 60)}m` : `${Math.floor(s / 3600)}h`
}

function pickerItemsFor(st) {
  const byCli = listAllAccounts({ agySaved: st.agySaved || [] })
  const acctMap = new Map((st.accounts || []).map(a => [`${a.cli}:${a.account}`, a]))
  const items = []
  for (const cli of ACCOUNT_CLIS) {
    const names = byCli[cli] || ['main']
    for (const account of names) {
      const a = acctMap.get(`${cli}:${account}`)
      items.push({ kind: 'account', cli, account, inTmux: Boolean(a?.inTmux), active: cli === 'agy' && account === agyAccount() })
    }
    items.push({ kind: 'new', cli, suggested: nextAccountName(names) })
  }
  return items
}

export function renderAccountPickerView(st, cols, rows) {
  const W = Math.max(16, cols)
  const H = Math.max(10, rows)
  const p = st.acctPicker || { mode: 'pick', index: 0, cli: 'claude', nameBuf: '', err: '' }
  const L = []
  const buttons = []

  if (p.mode === 'new') {
    const title = `◎ NEW ${String(p.cli || 'claude').toUpperCase()}`
    const back = 'back'
    buttons.push({ row: 0, x0: Math.max(0, W - back.length - 1), x1: W - 1, action: 'acct-back' })
    L.push(`${C.m}${C.b}${title}${C.r}${' '.repeat(Math.max(1, W - strWidth(title) - back.length))}${C.dim}${back}${C.r}`)
    L.push('')
    L.push(` Name: ${C.c}${p.nameBuf || ''}${C.r}█`)
    if (p.err) L.push(` ${C.red}${p.err}${C.r}`)
    L.push('')
    const rowIdx = L.length
    buttons.push({ row: rowIdx, x0: 1, x1: 6, action: 'acct-create-pane' })
    buttons.push({ row: rowIdx, x0: 8, x1: 15, action: 'acct-create-win' })
    buttons.push({ row: rowIdx, x0: 17, x1: 22, action: 'acct-back' })
    L.push(` ${C.inv}${C.g} pane ${C.r} ${C.inv}${C.c} window ${C.r} ${C.dim} back ${C.r}`)
    while (L.length < H - 1) L.push('')
    L.push(`${C.dim}Enter pane · Tab win · Esc${C.r}`)
    return { text: L.slice(0, H).map(l => fit(l, W)).join('\n'), rowMap: [], buttons }
  }

  const esc = 'esc'
  const header = [
    `${C.m}${C.b}◎ ACCOUNTS${C.r}${' '.repeat(Math.max(1, W - 10 - esc.length))}${C.dim}${esc}${C.r}`,
    '',
  ]
  buttons.push({ row: 0, x0: Math.max(0, W - esc.length - 1), x1: W - 1, action: 'acct-close' })

  const acctMap = new Map((st.accounts || []).map(a => [`${a.cli}:${a.account}`, a]))
  const tone = f => (f > 0.85 ? C.red : f > 0.6 ? C.y : C.g)
  const fmtUsage = (limits = []) => {
    if (!limits.length) return []
    const fmt = (label, l) => {
      if (l.off) return `${C.dim}${label} off${C.r}`
      const pct = Math.round(l.pct || 0)
      return `${C.dim}${label}${C.r} ${tone(pct / 100)}${pct}%${C.r}`
    }
    const groups = [...new Set(limits.map(l => l.group).filter(Boolean))]
    if (groups.length) {
      return groups.map(g => {
        const gl = limits.filter(l => l.group === g)
        const best = Math.max(...gl.map(x => (x.off ? -1 : (x.pct || 0))))
        const pick = gl.find(l => !l.off && (l.pct || 0) === best) || gl[0]
        return fmt(g, pick)
      })
    }
    return limits.slice(0, 2).map(l => fmt(l.name, l))
  }

  const items = pickerItemsFor(st)
  const sel = Math.max(0, Math.min(p.index || 0, Math.max(0, items.length - 1)))
  const bodyLines = []
  const bodyButtons = []
  let selRow = 0
  let lastCli = ''
  for (let i = 0; i < items.length; i++) {
    const it = items[i]
    if (it.cli !== lastCli) {
      bodyLines.push(`${C.dim}─ ${C.r}${C.b}${it.cli.toUpperCase()}${C.r} ${C.dim}${'─'.repeat(Math.max(0, W - it.cli.length - 4))}${C.r}`)
      lastCli = it.cli
    }
    const isSel = i === sel
    if (isSel) selRow = bodyLines.length
    if (it.kind === 'new') {
      bodyButtons.push({ row: bodyLines.length, x0: 0, x1: W - 1, action: 'acct-new', cli: it.cli, suggested: it.suggested })
      bodyLines.push(`${isSel ? `${C.inv}${C.c} ▶` : `  ${C.c}`} + new ${it.cli}${C.r}`)
    } else {
      bodyButtons.push({ row: bodyLines.length, x0: 0, x1: W - 1, action: 'acct-open', cli: it.cli, account: it.account })
      const dot = it.inTmux ? `${C.g}●` : `${C.dim}○`
      const badge = it.active ? ` ${C.g}*${C.r}` : ''
      const left = `${isSel ? `${C.inv}▶` : ' '} ${dot}${C.r} ${C.b}${it.account}${C.r}${badge}`
      const parts = fmtUsage(acctMap.get(`${it.cli}:${it.account}`)?.limits)
      const leftW = strWidth(left)
      let right = ''
      if (parts.length) {
        const two = parts.join(' ')
        if (leftW + 1 + strWidth(two) <= W) right = two
        else if (leftW + 1 + strWidth(parts[0]) <= W) right = parts[0]
      }
      const gap = right ? ' '.repeat(Math.max(1, W - leftW - strWidth(right))) : ''
      bodyLines.push(`${left}${gap}${right}`)
    }
  }

  const view = Math.max(1, H - header.length - 1)
  const maxOff = Math.max(0, bodyLines.length - view)
  let off = Math.min(Math.max(0, p.scroll || 0), maxOff)
  if (selRow < off) off = selRow === 1 ? 0 : selRow
  if (selRow >= off + view) off = selRow - view + 1
  off = Math.min(Math.max(0, off), maxOff)
  if (st.acctPicker) st.acctPicker.scroll = off

  const vis = bodyLines.slice(off, off + view)
  while (vis.length < view) vis.push('')
  for (const b of bodyButtons) {
    if (b.row >= off && b.row < off + view) buttons.push({ ...b, row: header.length + (b.row - off) })
  }
  const more = maxOff ? ` ${C.r}${C.c}${off > 0 ? '▲' : ' '}${off < maxOff ? '▼' : ' '}` : ''
  const out = [...header, ...vis, `${C.dim}↑↓ · Enter pane · w win · esc${more}${C.r}`]
  return { text: out.slice(0, H).map(l => fit(l, W)).join('\n'), rowMap: [], buttons }
}

// The pet in the header. It strolls while AIs work, sleeps when nothing happens, and hops when one needs you.
export function pet(st, lane, now = Date.now()) {
  const crew = st.crew || [], some = s => crew.some(c => c.state === s), beat = Math.floor(now / 1500)
  const [face, extra] = now - (st.petted || 0) < 6000 ? ['=^.^=', `${C.red}♥${C.r}`]
    : some('waiting') ? [beat % 2 ? '=°o°=' : '=°O°=', `${C.red}${C.b}!${C.r}`]
      : st.cpu > 0.9 ? ['=>.<=', `${C.c}'${C.r}`]
        : now - (st.flashAt || 0) < 8000 && /finished/.test(st.flash || '') ? ['\\^o^/', `${C.y}♪${C.r}`]
          : some('working') ? [beat % 2 ? '=^.^=' : '=^-^=', '~']
            : ['=-.-=', `${C.dim}${'z'.repeat(1 + (beat % 3))}${C.r}`]
  const w = 5 + strWidth(extra.replace(/\x1b\[[0-9;]*m/g, '')), room = Math.max(0, lane - w)
  // Back and forth when it walks; in the middle otherwise.
  const step = beat % Math.max(1, room * 2), at = /[~]/.test(extra) ? Math.min(step, room * 2 - step) : room >> 1
  return lane < w ? ' '.repeat(Math.max(0, lane)) : `${' '.repeat(Math.max(0, at))}${C.c}${face}${C.r}${extra}${' '.repeat(Math.max(0, room - Math.max(0, at)))}`
}

export function render(st, cols, rows, now = Date.now()) {
  if (st.acctPicker) return renderAccountPickerView(st, cols, rows)
  const W = Math.max(16, cols)
  const BW = Math.max(4, W - 13)
  const L = []
  const rowMap = []
  const head = t => L.push(`${C.dim}${'─'.repeat(1)} ${C.r}${C.b}${t}${C.r} ${C.dim}${'─'.repeat(Math.max(0, W - t.length - 3))}${C.r}`)
  const clock = new Date(now).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })
  const lane = W - 7 - clock.length - 2
  L.push(`${C.m}${C.b}◎ RADAR${C.r} ${pet(st, lane, now)} ${C.dim}${clock}${C.r}`)
  L.push(st.disk && st.disk.freeGB < 10 ? ` ${C.red}${C.b}disk low: ${st.disk.freeGB.toFixed(1)} GB left${C.r}` : '')

  // CONTROL: clickable tmux buttons, laid out to fit the sidebar width.
  head('CONTROL')
  const buttons = [{ row: 0, x0: 8, x1: W - clock.length - 2, action: 'pet' }]
  let line = ' ', x = 1
  for (const b of CONTROLS) {
    const w = b.label.length + 2
    if (x + w > W) { L.push(line); line = ' '; x = 1 }
    buttons.push({ row: L.length, x0: x, x1: x + w - 1, action: b.action })
    line += `${b.style} ${b.label} ${C.r} `
    x += w + 1
  }
  L.push(line)
  L.push('')

  const tone = f => (f > 0.85 ? C.red : f > 0.6 ? C.y : C.g)
  const waiting = st.crew.filter(c => c.state === 'waiting').length
  head(`CREW ${st.crew.length}${waiting ? ` · ${waiting}!` : ''}`)
  if (!st.crew.length) L.push(`${C.dim} no AI panes in tmux${C.r}`)
  // One line per member: "● claude-67      work 6s  %67" (name left, state + time + pane right).
  const short = { waiting: `${C.red}${C.b}NEEDS YOU`, working: `${C.y}work`, idle: `${C.dim}idle`, limit: `${C.red}limit`, nap: `${C.dim}nap` }
  for (const c of st.crew) {
    rowMap[L.length] = c.pane
    const right = `${short[c.state] || c.state}${C.r} ${C.dim}${ago(now - c.since)} ${c.pane}${C.r}`
    const rightW = strWidth(right.replace(/\x1b\[[0-9;]*m/g, ''))
    const nameW = Math.max(4, W - rightW - 5)
    const name = strWidth(c.name) > nameW ? `${c.name.slice(0, nameW - 1)}…` : c.name
    L.push(` ${dotOf(c.state)}${C.r} ${C.b}${name}${C.r}${' '.repeat(Math.max(1, W - 3 - strWidth(name) - rightW))}${right}`)
  }
  L.push('')

  // USAGE: one line per account, limits as small bars. Accounts running in tmux always show; others fold.
  const accts = st.accounts || []
  const shown = accts.filter(a => a.inTmux || st.showAllAccounts || !accts.some(x => x.inTmux))
  const hidden = accts.length - shown.length
  head('USAGE')
  if (!accts.length) L.push(`${C.dim} waiting for a statusline${C.r}`)
  const shortReset = v => { const r = resetIn(v, now); if (/^\d+h|^\d+m|now/.test(r)) return r.replace(/(\d+h)\d+m/, '$1'); const t = parseTs(v); return Number.isFinite(t) ? `${Math.max(1, Math.round((t - now) / 86400000))}d` : '' }
  const mini = Math.max(3, Math.min(8, Math.floor((W - 13) / 2) - 9))
  for (const a of shown) {
    const label = a.account === 'main' ? a.cli : `${a.cli}·${a.account}`
    const part = l => {
      const f = Math.min(1, Math.max(0, l.pct / 100))
      if (l.off) return `${l.name} ${C.dim}off${C.r}`
      if (l.pct >= 100) return `${l.name} ${C.red}${C.b}full${C.r}${l.resetsAt ? `${C.dim}↻${shortReset(l.resetsAt)}${C.r}` : ''}`
      return `${l.name} ${tone(f)}${bar(f, mini)}${C.r}${`${Math.round(l.pct)}%`.padStart(4)}`
    }
    const dot = a.inTmux ? `${C.g}●${C.r}` : `${C.dim}○${C.r}`
    const planLabel = a.plan || (a.cli === 'claude' ? readClaudePlan(a.account) : formatPlan(a.cli, '', a.limits))
    const planTag = planLabel ? ` ${C.dim}[${planLabel}]${C.r}` : ''
    const groups = [...new Set(a.limits.map(l => l.group).filter(Boolean))]
    if (groups.length) {
      // agy: one line per model group, weekly and 5-hour side by side.
      L.push(` ${dot} ${C.b}${label}${C.r}${planTag}`)
      const cell = t => t + ' '.repeat(Math.max(0, 3 + mini + 4 - strWidth(t)))
      for (const g of groups) L.push(`   ${g.padEnd(7)}${a.limits.filter(l => l.group === g).slice(0, 2).map(l => cell(part(l))).join(' ')}`)
    } else {
      const parts = a.limits.slice(0, 2).map(part)
      const body = parts.length ? parts.join(' ') : `${C.dim}no data yet${C.r}`
      const line = ` ${dot} ${C.b}${label.padEnd(9)}${C.r}${planTag}${planTag ? ' ' : ''}${body}`
      // A plan tag that would push the limits off the sidebar gets its own line, with the limits below it.
      if (planTag && strWidth(line.replace(/\x1b\[[0-9;]*m/g, '')) > W) L.push(` ${dot} ${C.b}${label}${C.r}${planTag}`, `   ${body}`)
      else L.push(line)
    }
  }
  if (hidden > 0 || st.showAllAccounts) {
    const any = accts.some(x => x.inTmux) && accts.length > accts.filter(x => x.inTmux).length
    if (any) {
      const text = st.showAllAccounts ? ' ▾ hide other accounts' : ` ▸ ${hidden} other account${hidden === 1 ? '' : 's'}`
      buttons.push({ row: L.length, x0: 0, x1: W - 1, action: 'toggle-accounts' })
      L.push(`${C.c}${text}${C.r}`)
    }
  }
  buttons.push({ row: L.length, x0: 0, x1: W - 1, action: 'open-account-picker' })
  L.push(`${C.c} + account / pick${C.r}`)
  L.push('')

  head('TASKS')
  const tasks = st.tasks || []
  if (!tasks.length) L.push(`${C.dim} send one from the phone${C.r}`)
  for (const t of tasks.slice(0, 4)) {
    const icon = t.status === 'done' ? `${C.g}✓` : t.status === 'running' ? `${C.y}◐` : `${C.red}✗`
    L.push(` ${icon}${C.r} ${t.status === 'done' && t.summary ? t.summary : t.text}`)
    L.push(`   ${C.dim}${t.toName || '?'} · ${ago(now - (t.doneAt || t.at))}${C.r}`)
  }
  L.push('')

  if (st.git) {
    head('GIT')
    L.push(` ${C.c}${st.git.branch}${C.r} ${C.dim}${st.git.dir || ''}${C.r}`)
    L.push(` ${st.git.changed ? `${C.y}${st.git.changed} changed` : `${C.g}clean`}${C.r}${st.git.ahead ? ` ${C.m}↑${st.git.ahead} unpushed${C.r}` : ''}`)
    L.push('')
  }

  head('LAN')
  const N = st.lan || {}
  if (!N.key) L.push(`${C.dim} no key: node lan.mjs key${C.r}`)
  else {
    L.push(` ${N.running ? `${C.g}● sharing on Wi-Fi` : `${C.red}● stopped`}${C.r}`)
    if (!(N.machines || []).length) L.push(`${C.dim} no other device yet${C.r}`)
    for (const m of N.machines || []) {
      L.push(` ${C.c}${C.b}${m.name}${C.r} ${C.dim}${m.sessions.length} AI${C.r}`)
      for (const x of m.sessions.slice(0, 3)) L.push(`   ${x}`)
    }
  }
  L.push('')

  head('PHONE')
  const R = st.relay
  if (!R.cfg) L.push(`${C.dim} no ~/.ai-link/cloud.json${C.r}`)
  else {
    const ok = R.http === 200
    L.push(` ${ok ? `${C.g}● online` : `${C.red}● ${R.http === 503 ? '503 offline' : R.http === -1 ? 'unreachable' : R.http ? `HTTP ${R.http}` : 'checking'}`}${C.r}`)
    L.push(` ${C.dim}agent ${R.agent ? 'running' : 'stopped'}${R.ms && ok ? ` · ${R.ms}ms` : ''}${C.r}`)
    if (R.note) L.push(` ${C.dim}${R.note}${C.r}`)
  }
  L.push('')

  head(WIN ? 'PC' : 'MAC')
  const row = (k, f, v, fill = f) => L.push(` ${k.padEnd(4)} ${tone(f)}${bar(fill, BW)}${C.r} ${v}`)
  row('cpu', st.cpu, `${Math.round(st.cpu * 100)}%`.padStart(4))
  row('mem', st.mem, `${Math.round(st.mem * 100)}%`.padStart(4))
  if (st.disk) row('disk', st.disk.usedFrac, `${st.disk.freeGB < 10 ? st.disk.freeGB.toFixed(1) : Math.round(st.disk.freeGB)}G`.padStart(4))
  if (st.batt) row('batt', 1 - st.batt.pct / 100, `${st.batt.pct}%`.padStart(4), st.batt.pct / 100)
  if (st.batt) L.push(` ${C.dim}${st.batt.state}${C.r}`)
  const load = os.loadavg()[0]
  L.push(` ${C.dim}load${C.r} ${load.toFixed(1)} ${C.dim}· up${C.r} ${st.uptime || '-'}`)
  if (st.top) L.push(` ${C.dim}top${C.r}  ${st.top}`)
  L.push('')

  head('ROOM')
  const rm = st.room
  if (!rm) L.push(`${C.dim} press m to open a meeting${C.r}`)
  else {
    const live = rm.status === 'talking' || String(rm.status).startsWith('writing')
    L.push(` ${live ? `${C.y}◐` : rm.status === 'done' ? `${C.g}✓` : `${C.red}✗`}${C.r} ${C.b}${rm.topic}${C.r}`)
    L.push(`   ${C.c}${MODES[modeOf(rm.mode)].label}${C.r} ${C.dim}· ${rm.status}${rm.speaking ? ` · ${rm.speaking} talks` : ''} · ${rm.turns ? `${rm.turn || 0}/${rm.turns}` : `turn ${rm.turn || 0}`}${C.r}`)
    L.push(`   ${C.dim}${(rm.members || []).map(m => m.name).join(', ')}${C.r}`)
    if (rm.status === 'done' && rm.summary) {
      const words = rm.summary.replace(/\s+/g, ' ').split(' ')
      const lines = ['']
      for (const w of words) { if (lines.at(-1) && strWidth(lines.at(-1) + ' ' + w) > W - 4) lines.push(''); lines[lines.length - 1] = lines.at(-1) ? `${lines.at(-1)} ${w}` : w }
      for (const l of lines.slice(0, 4)) L.push(`   ${l}`)
      if (lines.length > 4) L.push(`   ${C.dim}… more in the file${C.r}`)
    }
    if (rm.status === 'done' && rm.plan) L.push(`   ${rm.decision ? `${rm.decision === 'GO' ? C.g : C.red}${C.b}${rm.decision}${C.r} ` : ''}${C.g}${path.basename(rm.plan)}${C.r}`)
    L.push(`${C.dim} m new meeting${C.r}`)
  }

  if (st.flash && now - (st.flashAt || 0) < 8000) {
    L.push('')
    L.push(`${C.inv}${C.b} ${st.flash} ${C.r}`)
  }

  // Scroll: the wheel or j/k moves a window over the lines; clicks map through the same offset.
  const view = Math.max(0, rows - 1)
  const maxOff = Math.max(0, L.length - view)
  const off = Math.min(Math.max(0, st.scroll || 0), maxOff)
  st.scroll = off
  st.scrollMax = maxOff
  const body = L.slice(off, off + view)
  while (body.length < view) body.push('')
  const shiftedRows = []
  rowMap.forEach((p, i) => { if (p && i >= off && i < off + view) shiftedRows[i - off] = p })
  const shiftedButtons = buttons.filter(b => b.row >= off && b.row < off + view).map(b => ({ ...b, row: b.row - off }))
  // The arrows come first: at the end they were cut off in a narrow sidebar.
  const more = maxOff ? `${C.c}${off > 0 ? '▲' : ' '}${off < maxOff ? '▼' : ' '}${C.r} ` : ''
  body.push(`${more}${C.dim}y ok · n acct · s name · m room · r relay${C.r}`)
  return { text: body.map(l => fit(l, W)).join('\n'), rowMap: shiftedRows, buttons: shiftedButtons }
}

// ---------- main ----------
async function main() {
  const out = process.stdout
  if (!out.isTTY) {
    readTasks()
    S.room = latestRoom()
    S.usage = readUsage()
    await Promise.all([scanCrew(), sampleSlow(), sampleInfo(), checkRelay({ heal: false }), sampleAiUsage()])
    rebuildAccounts()
    S.lan.healedAt = Date.now() // print mode never starts anything
    await checkLan()
    console.log(strip(render(S, 40, 40).text))
    return
  }
  if (S.self) await run('tmux', ['select-pane', '-t', S.self, '-T', 'radar'])
  // Autowrap off (?7l): a line one cell too wide is clipped instead of wrapping and scrolling the sidebar.
  out.write('\x1b[?1049h\x1b[?25l\x1b[?7l\x1b[?1000h\x1b[?1006h')
  const bye = () => {
    if (leader) try { execFileSync('tmux', letGo(), { timeout: 800, stdio: 'ignore' }) } catch {}
    out.write('\x1b[?1000l\x1b[?1006l\x1b[?7h\x1b[?25h\x1b[?1049l')
    process.exit(0)
  }
  process.on('SIGINT', bye)
  process.on('SIGTERM', bye)

  let busy = false
  const draw = () => {
    const { text, rowMap, buttons } = render(S, out.columns || 32, out.rows || 40)
    S.rows = rowMap
    S.buttons = buttons
    out.write('\x1b[H' + text)
  }
  const tick = async (n = 0) => {
    if (busy) return
    busy = true
    try {
      wearTheme()
      const was = leader
      leader = !PASSIVE && claimLeader()
      if (leader && !was) adoptAccounts() // start from what the last leader knew
      // Followers scan every other tick; one in a session nobody is looking at, every tenth.
      if (!leader && n % (S.watched === false ? 10 : 2) !== 0) return
      sampleCpu()
      await scanCrew()
      if (!leader && S.watched === false) return
      readTasks()
      S.usage = readUsage()
      if (leader) rebuildAccounts()
      else adoptAccounts()
      if (n % 10 === 0) await sampleInfo()
      if (n % 20 === 0) await sampleSlow()
      // agy usage boots all of agy's MCP servers (seconds of CPU), so only the leader asks, every 5 minutes. The time is
      // kept in a file, so a restarted Radar or a new leader does not ask again right away.
      if (leader && Date.now() - Math.max(usageAskedAt, lastAskedAt()) > USAGE_EVERY_MS) {
        usageAskedAt = Date.now()
        sampleAiUsage().then(draw).catch(() => {})
      }
      if (n % 10 === 0) await sampleGit()
      if (n % 14 === 0) await checkRelay()
      if (n % 14 === 6) await checkLan()
      const room = latestRoom()
      if (S.room && room && room.id === S.room.id && S.room.status !== 'done' && room.status === 'done') {
        out.write('\x07')
        S.flash = 'meeting done, plan written'
        S.flashAt = Date.now()
      }
      S.room = room
      if (leader) await keep(S, text => { S.flash = text; S.flashAt = Date.now() })
    } finally {
      busy = false
    }
    draw()
  }
  let n = 0
  await tick(n++)
  setInterval(() => tick(n++), TICK_MS)
  out.on('resize', draw)

  const launchAcctInTmux = async (cli, account, kind = 'pane') => {
    const cmd = accountLaunchCommand(cli, account)
    if (!cmd) return
    const fp = focusedPaneFrom(await run('tmux', ['list-panes', ...(S.self ? ['-t', S.self] : []), '-F', '#{pane_id}\t#{pane_active}\t#{pane_last}']), S.self) || S.self
    const dir = (await run('tmux', ['display-message', '-p', ...(fp ? ['-t', fp] : []), '#{pane_current_path}'])).trim() || os.homedir()
    if (kind === 'win') {
      await run('tmux', ['new-window', '-c', dir, cmd])
    } else {
      await run('tmux', ['split-window', ...(fp ? ['-t', fp] : []), '-c', dir, cmd])
    }
    S.acctPicker = null
    S.flash = `opened ${cli}·${account}`
    S.flashAt = Date.now()
    draw()
  }

  const createAndOpenAcct = async (kind = 'pane') => {
    const p = S.acctPicker
    if (!p) return
    const name = String(p.nameBuf || '').trim()
    if (!isValidAccountName(name) || name === 'main') {
      p.err = 'Invalid name (a-z 0-9 - _)'
      draw()
      return
    }
    const res = await new Promise(resolve => execFile('ai-account', ['new', p.cli, name, '--no-launch'], { timeout: 10000 }, err => resolve(!err)))
    if (!res) {
      p.err = 'Failed to create account'
      draw()
      return
    }
    await refreshAgySaved()
    rebuildAccounts()
    writeCache(S.accounts)
    await launchAcctInTmux(p.cli, name, kind)
  }

  process.stdin.setRawMode(true)
  process.stdin.resume()
  process.stdin.on('data', async buf => {
    try {
    const s = buf.toString()
    const m = s.match(/\x1b\[<(\d+);(\d+);(\d+)M/)
    const scrollBy = d => { S.scroll = Math.min(S.scrollMax || 0, Math.max(0, (S.scroll || 0) + d)); draw() }
    if (S.acctPicker) {
      const p = S.acctPicker
      const items = pickerItemsFor(S)
      if (m) {
        if (m[1] === '64' && p.mode === 'pick') { p.index = Math.max(0, p.index - 1); draw(); return }
        if (m[1] === '65' && p.mode === 'pick') { p.index = Math.min(items.length - 1, p.index + 1); draw(); return }
        if (m[1] !== '0') return
        const col = Number(m[2]) - 1, row = Number(m[3]) - 1
        const btn = (S.buttons || []).find(b => b.row === row && col >= b.x0 && col <= b.x1)
        if (!btn) return
        if (btn.action === 'acct-close') { S.acctPicker = null; draw(); return }
        if (btn.action === 'acct-back') { p.mode = 'pick'; p.err = ''; draw(); return }
        if (btn.action === 'acct-create-pane') { await createAndOpenAcct('pane'); return }
        if (btn.action === 'acct-create-win') { await createAndOpenAcct('win'); return }
        if (btn.action === 'acct-new') { p.mode = 'new'; p.cli = btn.cli; p.nameBuf = btn.suggested || '2'; p.err = ''; draw(); return }
        if (btn.action === 'acct-open') { await launchAcctInTmux(btn.cli, btn.account, 'pane'); return }
        return
      }
      if (p.mode === 'new') {
        if (s === '\x1b' || s === '\x03') { p.mode = 'pick'; p.err = ''; draw(); return }
        if (s === '\x7f' || s === '\b') { p.nameBuf = p.nameBuf.slice(0, -1); p.err = ''; draw(); return }
        if (s === '\r' || s === '\n') { await createAndOpenAcct('pane'); return }
        if (s === '\t') { await createAndOpenAcct('win'); return }
        if (/^[A-Za-z0-9_-]$/.test(s) && p.nameBuf.length < 24) { p.nameBuf += s; p.err = ''; draw() }
        return
      }
      if (s === '\x1b' || s === 'q' || s === '\x03') { S.acctPicker = null; draw(); return }
      if (s === '\x1b[A' || s === 'k') { p.index = (p.index - 1 + items.length) % items.length; draw(); return }
      if (s === '\x1b[B' || s === 'j') { p.index = (p.index + 1) % items.length; draw(); return }
      const cur = items[p.index]
      if (!cur) return
      if (s === '\r' || s === '\n') {
        if (cur.kind === 'new') { p.mode = 'new'; p.cli = cur.cli; p.nameBuf = cur.suggested || '2'; p.err = ''; draw() }
        else await launchAcctInTmux(cur.cli, cur.account, 'pane')
        return
      }
      if (s === 'w' && cur.kind === 'account') { await launchAcctInTmux(cur.cli, cur.account, 'win'); return }
      return
    }
    if (m && (m[1] === '64' || m[1] === '65')) return scrollBy(m[1] === '64' ? -3 : 3)
    if (s === 'k' || s === '\x1b[A') return scrollBy(-1)
    if (s === 'j' || s === '\x1b[B') return scrollBy(1)
    if (s === '\x1b[5~') return scrollBy(-10)
    if (s === '\x1b[6~') return scrollBy(10)
    if (m) {
      if (m[1] !== '0') return
      const col = Number(m[2]) - 1, row = Number(m[3]) - 1
      const btn = (S.buttons || []).find(b => b.row === row && col >= b.x0 && col <= b.x1)
      if (btn?.action === 'pet') { S.petted = Date.now(); draw(); return }
      if (btn?.action === 'toggle-accounts') { S.showAllAccounts = !S.showAllAccounts; draw(); return }
      if (btn?.action === 'open-account-picker') { await refreshAgySaved(); S.acctPicker = { mode: 'pick', index: 0, cli: 'claude', nameBuf: '', err: '' }; draw(); return }
      if (btn) {
        await control(btn.action)
        draw()
        return
      }
      const pane = S.rows[row]
      if (pane) {
        // Also in another tab: that Terminal tab comes to the front.
        const went = await jump(pane)
        if (!went.ok && went.message) { S.flash = went.message; S.flashAt = Date.now(); draw() }
      }
      return
    }
    if (s === 'a') { S.showAllAccounts = !S.showAllAccounts; draw(); return }
    if (s === 'q' || s === '\x03') bye()
    if (s === 'y') {
      const w = S.crew.find(c => c.state === 'waiting')
      if (w) {
        // Says yes to the question that is there right now, never to one that just changed.
        const q = questionOf(await run('tmux', ['capture-pane', '-p', '-t', w.pane]))
        const yes = q?.kind === 'choice' && /^(yes|allow|approve)/i.test(q.options[0].label)
        const r = yes ? await answer(w.pane, q, q.options[0].key) : { ok: false, message: 'open the answer box: ✦ Menu' }
        S.flash = r.ok ? `approved ${w.name}` : r.message
      } else S.flash = 'nobody is waiting'
      S.flashAt = Date.now()
    }
    if (s === 'n') {
      await refreshAgySaved()
      S.acctPicker = { mode: 'pick', index: 0, cli: 'claude', nameBuf: '', err: '' }
      draw()
      return
    }
    if (s === 'm') {
      // A room pane already open (it starts with the sidebar): go to it instead of opening another.
      const roomPane = (await run('tmux', ['list-panes', ...(S.self ? ['-t', S.self] : []), '-F', '#{pane_id} #{pane_title} #{pane_start_command}'])).split('\n').find(l => /room\.mjs| room$/.test(l))
      if (roomPane) { await run('tmux', ['select-pane', '-t', roomPane.split(' ')[0]]); S.flash = 'room'; S.flashAt = Date.now(); draw(); return }
      // The room opens as the bottom half of the sidebar, where the focus timer used to be.
      const fp = focusedPaneFrom(await run('tmux', ['list-panes', ...(S.self ? ['-t', S.self] : []), '-F', '#{pane_id}\t#{pane_active}\t#{pane_last}']), S.self) || S.self
      const dir = (await run('tmux', ['display-message', '-p', ...(fp ? ['-t', fp] : []), '#{pane_current_path}'])).trim() || os.homedir()
      await run('tmux', ['split-window', '-v', '-l', '50%', ...(S.self ? ['-t', S.self] : []), '-c', dir, `'${process.execPath}' '${path.join(HERE, 'room.mjs')}'`])
      S.flash = 'room opened'
      S.flashAt = Date.now()
    }
    if (s === 's') {
      await control('rename-session')
      draw()
      return
    }
    if (s === 'r') {
      S.relay.note = 'restarting…'
      draw()
      await checkRelay({ force: true })
    }
    draw()
    } catch {}
  })
}

if (process.argv[1] && fileURLToPath(import.meta.url) === fs.realpathSync(process.argv[1])) main()
