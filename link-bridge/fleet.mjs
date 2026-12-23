// What the ai-link extras (ai.mjs, nap.mjs, Radar) share: which AIs run in tmux, what each one is doing, which chat it is
// in, typing into it without pressing the wrong key, and jumping to it without closing the tab you leave.
// Dependency-free, Node 18+. Nothing here runs by itself: every function is called by a click or by Radar's own tick.
import { execFile } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { stripAnsi } from './width.mjs'

export const HERE = path.dirname(fileURLToPath(import.meta.url))
export const LINK_HOME = process.env.LINK_HOME || path.join(os.homedir(), '.ai-link')
export const DATA = path.join(LINK_HOME, 'extras')
export const sleep = ms => new Promise(r => setTimeout(r, ms))
export const shq = v => `'${String(v).replace(/'/g, `'\\''`)}'`

export const readJson = (file, fallback = null) => { try { return JSON.parse(fs.readFileSync(file, 'utf8')) } catch { return fallback } }
// Written beside the target and renamed, so a reader never sees half a file. Private: chats and prompts live here.
export function writeFile(file, text, mode = 0o600) {
  fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 })
  const tmp = `${file}.${process.pid}.tmp`
  fs.writeFileSync(tmp, text, { mode })
  fs.renameSync(tmp, file)
}
export const writeJson = (file, value) => writeFile(file, JSON.stringify(value, null, 1))

export const run = (cmd, args, { timeout = 5000, input, env } = {}) => new Promise(resolve => {
  const p = execFile(cmd, args, { timeout, env, maxBuffer: 64 << 20 }, (err, out) => resolve({ ok: !err, out: String(out || '') }))
  if (input !== undefined) { p.stdin.on('error', () => {}); p.stdin.end(input) }
})
export const tmux = async (...args) => (await run('tmux', args)).out.replace(/\n$/, '')
// Only the person's own tmux is remembered and gets messages later, never a second server (tests use those; with LINK_HOME
// set they have files of their own). Pane numbers start again with every server, so records carry the server's id.
export const mainServer = () => Boolean(process.env.LINK_HOME) || path.basename(String(process.env.TMUX || '').split(',')[0]) === 'default'
export const serverId = () => tmux('display-message', '-p', '#{pid}-#{start_time}')
// A line at the bottom of the screen for a few seconds.
export const say = message => tmux('display-message', '-d', '3500', String(message).replace(/#/g, '##').replace(/%/g, '%%'))

// ---------- the AIs in tmux ----------
export const AI_CMD = /^(claude|codex|agy(?:-real)?|gemini|qwen|aider)$|^\d+\.\d+\.\d+$/i
export const cliOf = cmd => (/^\d/.test(cmd) ? 'claude' : String(cmd || '').replace(/-real$/i, '').toLowerCase())
const FIELDS = ['pane_id', 'pane_pid', 'pane_tty', 'pane_current_command', 'session_name', 'window_id', 'session_attached', 'pane_width', 'pane_height', 'pane_in_mode', '@link_name', '@ai_state', '@ai_nap', '@ai_nap_id', 'pane_current_path', 'pane_title']

export function parseAis(out) {
  const ais = []
  for (const line of String(out || '').split('\n')) {
    const [pane, pid, tty, cmd, session, window, attached, w, h, mode, name, state, nap, napId, cwd, ...title] = line.split('\t')
    if (!pane || (!nap && !AI_CMD.test(cmd || '')) || /^(radar|room)$/.test(title.join(' '))) continue
    const cli = nap || cliOf(cmd)
    ais.push({ pane, pid: Number(pid), tty, session, window, attached: attached !== '0', w: Number(w), h: Number(h), inMode: mode === '1', cli, name: name || `${cli} ${pane}`, named: Boolean(name), state: nap ? 'nap' : state || 'idle', napId, cwd, title: title.join(' ') })
  }
  return ais
}
export const listAis = async () => parseAis(await tmux('list-panes', '-a', '-F', FIELDS.map(f => `#{${f}}`).join('\t')))

// The AIs with their screen (colours kept) and what they ask. Working or idle is what Radar last saw; a question is looked
// at right now, so it is never out of date.
export async function crew() {
  const ais = await listAis()
  const screens = await capture(ais.filter(a => a.state !== 'nap').map(a => a.pane), ['-e'])
  for (const a of ais) {
    a.screen = screens.get(a.pane) || ''
    if (a.state === 'nap') continue
    a.asks = questionOf(a.screen)
    a.state = a.asks ? (a.asks.kind === 'limit' ? 'limit' : 'needs') : /^(needs|limit)$/.test(a.state) ? 'idle' : a.state
  }
  return ais
}

// The screens of many panes from ONE tmux process: pane -> text. A pane that vanished is simply missing.
const CAPTURE_END = '@@ai-link-pane-end@@'
export const captureArgs = (panes, opts = ['-S', '-20']) => panes.flatMap((p, i) => [...(i ? [';'] : []), 'capture-pane', '-p', '-t', p, ...opts, ';', 'display-message', '-p', CAPTURE_END])
export const parseCaptures = (panes, text) => {
  const parts = String(text || '').split(`${CAPTURE_END}\n`)
  return new Map(panes.slice(0, parts.length - 1).map((p, i) => [p, parts[i]]))
}
export async function capture(panes, opts = []) {
  const texts = new Map()
  // The chain stops at a pane that just closed: ask again without it.
  for (let left = [...panes], i = 0; left.length && i < 5; i++) {
    const got = parseCaptures(left, (await run('tmux', captureArgs(left, opts))).out)
    for (const [p, t] of got) texts.set(p, t)
    left = left.slice(got.size + 1)
  }
  return texts
}

// ---------- what is on the screen ----------
const RULE = /^\s*[─╌━═]{8,}/
const OPTION = /^\s*([❯›>]\s+)?(\d)[.)]\s+(\S.*)$/
const HINT = /(enter to (confirm|select|submit)|esc to (cancel|keep|exit|go back)|tab (to )?amend|↑\/↓ ?(to )?navigate)/i
const BOX = /^\s*[❯›>]([\s\u00a0]|$)/ // the input box, or the marked row of a list
// The question an AI is waiting on, or null. Claude Code, Codex and agy all draw it at the very bottom: some lines about
// what they want, a list with a cursor on one row, then key hints, with no input box in between.
//   { about: [lines], options: [{ key, label }], kind: 'choice' | 'list' | 'limit', screen }
// 'choice' is answered with a number key. 'list' has no numbers: only arrows and Enter. 'limit' is agy's "quota limit
// reached" box, where Enter would open the page to buy more: nothing may ever be typed there.
export function questionOf(screen) {
  const lines = stripAnsi(screen).split('\n').map(l => l.replace(/[\s\u00a0]+$/, '')).filter(Boolean)
  const lastRule = lines.findLastIndex(l => RULE.test(l))
  const foot = lines.slice(lastRule + 1)
  if (foot.some(l => /^\s*>\s+\S/.test(l)) && foot.some(l => /quota limi/i.test(l))) {
    const resets = /Resets? ((?:[A-Z][a-z]{2} \d+ )?at [\d:]+ ?[AP]M)/i.exec(lines.join(' ').replace(/\s+/g, ' '))
    return { kind: 'limit', about: ['Out of limit', ...(resets ? [`Works again ${resets[1]}`] : [])], options: [], screen: foot.join('\n') }
  }
  let end = -1
  for (let i = lines.length - 1; i >= Math.max(0, lines.length - 3); i--) if (HINT.test(lines[i])) end = i
  // Some questions have no hint line (a plan to approve): then the marked, numbered row must be the last box on screen.
  if (end < 0) {
    const mark = lines.findLastIndex(l => BOX.test(l))
    if (mark < lines.length - 10 || mark < 1 || mark < lastRule || !/^\s*[❯›>]\s+\d[.)]\s/.test(lines[mark])) return null
    end = lines.length
  }
  let first = -1, cursor = false
  const options = []
  for (let i = end - 1; i >= Math.max(0, end - 24); i--) {
    if (RULE.test(lines[i])) break
    const m = OPTION.exec(lines[i])
    if (!m) continue
    let label = m[3]
    for (let k = i + 1; k < end && k <= i + 2 && !OPTION.test(lines[k]) && /^\s{4,}\S/.test(lines[k]); k++) label += ` ${lines[k].trim()}`
    options.unshift({ key: m[2], label })
    cursor = cursor || Boolean(m[1])
    first = i
    if (m[2] === '1') break
  }
  let kind = 'choice'
  if (options.length < 2 || !cursor || options[0].key !== '1') {
    // A list without numbers ("❯ No, keep it off / Yes, turn it on"): only Enter and the arrows work there.
    const from = Math.max(0, end - 12)
    const at = /enter to (confirm|select)/i.test(lines[end] || '') ? lines.slice(from, end).findLastIndex(l => /^\s*❯\s+\S/.test(l)) : -1
    if (at < 0) return null
    kind = 'list'
    first = from + at
    options.length = 0
  }
  let top = first
  while (top > 0 && first - top < 16 && !/^\s*[●⏺•▸]/.test(lines[top - 1]) && !BOX.test(lines[top - 1]) && !/^\s*─{8,}/.test(lines[top - 1])) top--
  // Codex starts with the sentence; Claude Code and agy end with it.
  const ask = lines.slice(top, first).findIndex(l => /^\s*Would you like to\b.*(following|these|this)\b/.test(l))
  if (ask > 0) top += ask
  const about = lines.slice(top, first).map(l => l.replace(/^\s{0,2}/, '')).filter(l => !RULE.test(l))
  return { kind, about, options, screen: lines.slice(top, end).join('\n') }
}

// What is typed in the AI's input box but not sent ('' when empty). Hints like "Ask Codex to do anything" are drawn dim or
// grey, so text in those colours is not the person's. Needs a screen captured with colours (-e).
export function unsentText(ansiScreen) {
  const lines = String(ansiScreen || '').split('\n')
  for (let i = lines.length - 1; i >= Math.max(0, lines.length - 30); i--) {
    if (!/^\s*[❯›>]([\s\u00a0]|$)/.test(stripAnsi(lines[i]))) continue
    let dim = false, out = ''
    for (const part of lines[i].split(/(\x1b\[[0-9;]*m)/)) {
      const m = /^\x1b\[([0-9;]*)m$/.exec(part)
      if (!m) { if (!dim) out += part; continue }
      const c = m[1]
      if (/^(0|39|22|)$/.test(c) || /^0;/.test(c)) dim = false
      if (/(^|;)(2|90)$/.test(c) || /^38;5;2[34]\d$/.test(c)) dim = true
    }
    return out.replace(/^[\s\u00a0]*[❯›>][\s\u00a0]*/, '').replace(/[\s\u00a0]+$/, '')
  }
  return ''
}

// ---------- typing into an AI ----------
const squash = s => stripAnsi(s).replace(/[\s\u00a0│┃─╌━]+/g, '')
// Is this text still in the input box? It looks at everything from the box down, because long text wraps over several rows.
// A big paste shows as a label like "[Pasted text #1 +60 lines]". A text that was sent stands above the box, which is empty.
// 'text' | 'label' | ''
export function inBox(ansiScreen, text) {
  const lines = stripAnsi(ansiScreen).split('\n'), at = lines.findLastIndex(l => BOX.test(l))
  if (at < 0) return ''
  return squash(lines.slice(at).join('')).includes(squash(text).slice(-24)) ? 'text' : /\[(Pasted|Image|\d+ line)/i.test(unsentText(ansiScreen)) ? 'label' : ''
}
// Types text into an AI and sends it. Refuses while the AI shows a question, because Enter there would approve it. Waits
// until the text is really in the box before Enter, and presses Enter again if a busy AI missed it. `again` is for a text
// that came back as 'unsent' (Codex ignores Enter while it starts): it is not pasted a second time, only sent.
export async function typeInto(pane, text, { enter = true, patience = 8000, again = false } = {}) {
  const look = async (...opts) => (await capture([pane], opts)).get(pane)
  const before = await look()
  if (before === undefined) return { ok: false, why: 'gone', message: 'that AI is gone' }
  const asks = questionOf(before)
  if (asks?.kind === 'limit') return { ok: false, why: 'limit', message: 'it is out of limit' }
  if (asks) return { ok: false, why: 'question', message: 'it is waiting for your answer first' }
  if ((await tmux('display-message', '-p', '-t', pane, '#{pane_in_mode}')) === '1') await tmux('send-keys', '-t', pane, '-X', 'cancel')
  const tail = squash(text).slice(-24)
  // Not a second time when it is still there from an earlier try.
  if (!again && !(enter && tail.length > 7 && inBox(await look('-e') || '', text) === 'text')) {
    const buffer = `ai-link-${process.pid}-${Date.now()}`
    if (!(await run('tmux', ['load-buffer', '-b', buffer, '-'], { input: text })).ok) return { ok: false, why: 'tmux', message: 'tmux did not take the text' }
    if (!(await run('tmux', ['paste-buffer', '-p', '-d', '-b', buffer, '-t', pane])).ok) return { ok: false, why: 'gone', message: 'that AI is gone' }
    if (!enter) return { ok: true }
  }
  const waiting = async () => inBox(await look('-e') || '', text)
  // Not in the box any more: it was sent after all, or the person cleared it.
  if (again && !(await waiting())) return { ok: true }
  const until = Date.now() + patience
  while (Date.now() < until && !(await waiting()) && !squash(await look() || '').includes(tail)) await sleep(150)
  await sleep(120)
  for (let i = 0; i < 3; i++) {
    const now = await look()
    if (now === undefined) return { ok: false, why: 'gone', message: 'that AI is gone' }
    if (questionOf(now)) return { ok: false, why: 'question', message: 'it started asking you something; your text is in its box' }
    await tmux('send-keys', '-t', pane, 'Enter')
    await sleep(700 + i * 600)
    // Codex can put its question about an update on top a few seconds after it started, and takes no text then.
    if (/update available/i.test(questionOf(await look() || '')?.screen || '')) return { ok: false, why: 'question', message: 'it asks about an update first' }
    if (!(await waiting())) return { ok: true }
  }
  return { ok: false, why: 'unsent', message: 'the text is in its box but was not sent: press Enter there' }
}

const calm = s => squash(s).replace(/[❯›>]/g, '')
// Answers the question an AI shows: a number, or Up / Down / Enter / Escape. `asked` is the question the person saw; when
// the screen no longer shows that one, nothing is pressed, so an answer never lands on a different question.
export async function answer(pane, asked, key) {
  const now = async () => questionOf((await capture([pane])).get(pane) || '')
  const same = q => q && calm(q.screen) === calm(asked.screen)
  if (!same(await now())) return { ok: false, why: 'changed', message: 'the question changed, look again' }
  if (/^(Up|Down|Enter|Escape)$/.test(key)) { await tmux('send-keys', '-t', pane, key); return { ok: true } }
  if (!asked.options.some(o => o.key === key)) return { ok: false, why: 'key', message: 'no such answer' }
  await tmux('send-keys', '-t', pane, '-l', key)
  for (let i = 0; i < 6; i++) {
    await sleep(250)
    const q = await now()
    if (!same(q)) return { ok: true }
    // Some lists only move their mark to the number and want Enter after it.
    if (i > 1 && new RegExp(`^\\s*[❯›>]\\s+${key}[.)]`, 'm').test(q.screen)) { await tmux('send-keys', '-t', pane, 'Enter'); await sleep(500); return { ok: !same(await now()) } }
  }
  return { ok: false, why: 'ignored', message: 'it did not take the answer, open it' }
}

// ---------- showing a pane to the person ----------
const osa = script => run('osascript', ['-e', script])
export async function raiseTab(tty) {
  const t = String(tty).replace(/^\/dev\//, '')
  if (!/^ttys\d+$/.test(t)) return false
  const { out } = await osa(`tell application "Terminal"
  repeat with w in windows
    repeat with t in tabs of w
      if tty of t is "/dev/${t}" then
        set selected of t to true
        set index of w to 1
        activate
        return "ok"
      end if
    end repeat
  end repeat
end tell`)
  return out.trim() === 'ok'
}
export async function openTab(command) {
  // A one-time marker that keeps a shell which auto-starts tmux from swallowing the command.
  try { fs.mkdirSync(path.join(LINK_HOME, 'login'), { recursive: true }); fs.writeFileSync(path.join(LINK_HOME, 'login', '.skip-tmux'), '') } catch {}
  return (await osa(`tell application "Terminal"\nactivate\ndo script ${JSON.stringify(command)}\nend tell`)).ok
}
// Never `switch-client` to another session: a session opened in a Terminal tab can have destroy-unattached on, so leaving it
// would close it and every AI in it. Raise the tab that already shows the pane, or open one for a session nobody shows.
export async function jump(pane) {
  const session = await tmux('display-message', '-p', '-t', pane, '#{session_name}')
  if (!session) return { ok: false, message: 'that AI is gone' }
  await tmux('select-window', '-t', pane)
  await tmux('select-pane', '-t', pane)
  if (process.env.TMUX && session === await tmux('display-message', '-p', '#{session_name}')) return { ok: true }
  const clients = (await tmux('list-clients', '-t', `=${session}`, '-F', '#{client_tty}')).split('\n').filter(Boolean)
  if (clients.length && process.platform === 'darwin') {
    await raiseTab(clients[0])
    return { ok: true }
  }
  if (process.platform !== 'darwin') {
    // No Terminal tabs to raise here: this screen moves over, unless that would close the session it leaves.
    if (process.env.TMUX && await tmux('show-options', '-Av', 'destroy-unattached') === 'off') return { ok: (await run('tmux', ['switch-client', '-t', pane])).ok }
    return { ok: false, message: `open it with: tmux attach -t '=${session}'` }
  }
  return { ok: await openTab(`tmux attach -t ${shq(`=${session}`)}`) }
}

// ---------- processes ----------
export const seconds = etime => { const m = /^(?:(\d+)-)?(?:(\d+):)?(\d+):(\d+)$/.exec(String(etime).trim()); return m ? (+(m[1] || 0) * 24 + +(m[2] || 0)) * 3600 + +m[3] * 60 + +m[4] : 0 }
export function parseProcs(out) {
  const procs = new Map()
  for (const l of String(out).split('\n')) {
    const m = /^\s*(\d+)\s+(\d+)\s+(\S+)\s+([\d.]+)\s+(.*)$/.exec(l)
    if (m) procs.set(+m[1], { pid: +m[1], ppid: +m[2], age: seconds(m[3]), cpu: +m[4], args: m[5], kids: [] })
  }
  for (const p of procs.values()) procs.get(p.ppid)?.kids.push(p.pid)
  return procs
}
export const procTable = async () => parseProcs((await run('ps', ['-axo', 'pid=,ppid=,etime=,pcpu=,command='])).out)
export function treeOf(procs, pid) {
  const out = procs.has(pid) ? [procs.get(pid)] : []
  for (let i = 0; i < out.length; i++) for (const k of out[i].kids) out.push(procs.get(k))
  return out
}
const base = args => path.basename(String(args).trim().split(/\s+/)[0].replace(/^-/, ''))
export const aiProc = (procs, ai) => treeOf(procs, ai.pid).find(p => AI_CMD.test(base(p.args)))
// Work the AI started itself (a build, a render), as opposed to the MCP helpers every AI starts with.
export const jobsOf = (procs, proc) => treeOf(procs, proc.pid).slice(1).filter(p => p.age + 90 < proc.age && !/mcp|server\.mjs|caffeinate|code-mode-host|<defunct>/i.test(p.args) && p.args.trim())
// Real memory per process, swapped and compressed pages included (ps only counts what is in RAM right now).
export const megabytes = v => { const m = /^([\d.]+)([BKMG]?)/.exec(String(v)); return m ? Number(m[1]) * ({ B: 1 / 1048576, K: 1 / 1024, M: 1, G: 1024 }[m[2]] ?? 1 / 1048576) : 0 }
// Not /usr/bin/python3: without Apple's developer tools that one only opens an install window.
const PYTHONS = ['/opt/homebrew/bin/python3', '/usr/local/bin/python3', '/Library/Developer/CommandLineTools/usr/bin/python3']
const FOOTPRINTS = `import ctypes as c
l = c.CDLL('/usr/lib/libproc.dylib')
ids = (c.c_int * 8192)()
n = l.proc_listallpids(ids, c.sizeof(ids))
for p in ids[:max(n, 0)]:
    r = (c.c_uint64 * 12)()
    if l.proc_pid_rusage(p, 0, r) == 0: print(p, r[9])`
export async function memoryTable() {
  if (process.platform !== 'darwin') {
    return new Map((await run('ps', ['-axo', 'pid=,rss='])).out.split('\n').map(l => l.trim().split(/\s+/)).filter(a => a[1]).map(([p, k]) => [Number(p), Number(k) / 1024]))
  }
  // Asking the system directly takes half a second; `top` gives the same numbers but needs ten on a busy Mac.
  const py = PYTHONS.find(f => fs.existsSync(f))
  const fast = py ? new Map((await run(py, ['-I', '-c', FOOTPRINTS], { timeout: 10000 })).out.split('\n').map(l => l.split(' ').map(Number)).filter(a => a[1]).map(([p, b]) => [p, b / 1048576])) : new Map()
  if (fast.size) return fast
  const { out } = await run('top', ['-l', '1', '-n', '2000', '-stats', 'pid,mem'], { timeout: 40000 })
  return new Map(out.split('\n').map(l => /^(\d+)\**\s+([\d.]+[BKMG]?)/.exec(l.trim())).filter(Boolean).map(m => [Number(m[1]), megabytes(m[2])]))
}

// ---------- which chat an AI is in ----------
const UUID = '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}'
// Start options worth keeping when a chat is opened again. Anything else (prompts, --resume, MCP lists) is left out.
const KEEP = {
  claude: { bare: ['--dangerously-skip-permissions', '--allow-dangerously-skip-permissions', '--strict-mcp-config', '--no-chrome'], value: ['--permission-mode', '--model', '--effort'] },
  codex: { bare: ['--dangerously-bypass-approvals-and-sandbox', '--yolo'], value: ['--model', '-m', '--sandbox', '-s', '--ask-for-approval', '-a', '-c'] },
  agy: { bare: ['--dangerously-skip-permissions'], value: ['--model', '--mode'] },
}
export function flagsOf(cli, args) {
  const keep = KEEP[cli]
  if (!keep) return []
  const words = String(args).trim().split(/\s+/).slice(1)
  const out = []
  for (let i = 0; i < words.length; i++) {
    const [flag, eq] = words[i].startsWith('--') && words[i].includes('=') ? [words[i].slice(0, words[i].indexOf('=')), words[i].slice(words[i].indexOf('=') + 1)] : [words[i]]
    if (keep.bare.includes(flag)) { if (!out.includes(flag)) out.push(flag); continue }
    if (!keep.value.includes(flag)) continue
    const value = eq ?? words[++i] ?? ''
    if (flag === '-c' ? /^model[\w.]*="?[\w.-]+"?$/.test(value) : /^[\w.:@/[\]-]+$/.test(value) && !value.startsWith('-')) out.push(flag, value)
  }
  return out
}
const envOf = text => Object.fromEntries((String(text).match(/(?:^|\s)(HOME|CLAUDE_CONFIG_DIR|CODEX_HOME)=\S+/g) || []).map(kv => { const s = kv.trim(); return [s.slice(0, s.indexOf('=')), s.slice(s.indexOf('=') + 1)] }))

export const claudeDir = env => env?.CLAUDE_CONFIG_DIR || path.join(env?.HOME || os.homedir(), '.claude')
export const codexDir = env => env?.CODEX_HOME || path.join(env?.HOME || os.homedir(), '.codex')
export const agyDir = env => path.join(env?.HOME || os.homedir(), '.gemini', 'antigravity-cli')
const newest = files => files.map(f => { try { return { f, t: fs.statSync(f).mtimeMs } } catch { return null } }).filter(Boolean).sort((a, z) => z.t - a.t)[0]?.f || ''

// The file a chat is stored in, or ''. A chat nobody wrote in yet has no file, and cannot be opened again.
export function chatFile({ cli, sessionId, env = {} }) {
  if (!sessionId) return ''
  if (cli === 'claude') {
    const root = path.join(claudeDir(env), 'projects')
    try { return newest(fs.readdirSync(root).map(d => path.join(root, d, `${sessionId}.jsonl`))) } catch { return '' }
  }
  if (cli === 'agy') return newest([path.join(agyDir(env), 'brain', sessionId, '.system_generated', 'logs', 'transcript.jsonl')])
  if (cli === 'codex') {
    // Folders are named by the day the chat began, newest first.
    const root = path.join(codexDir(env), 'sessions')
    const kids = d => { try { return fs.readdirSync(d).sort().reverse() } catch { return [] } }
    for (const y of kids(root)) for (const m of kids(path.join(root, y))) for (const d of kids(path.join(root, y, m))) {
      const f = kids(path.join(root, y, m, d)).find(n => n.endsWith(`${sessionId}.jsonl`))
      if (f) return path.join(root, y, m, d, f)
    }
  }
  return ''
}

// A Codex window that uses Codex's shared background server does not have its chat file open. Its chat is then the one whose
// messages, from the typing history of its account, stand on the window's screen: the newest one with a message no other chat
// has. `given` is the chat the window was opened with. '' when it is not certain. history: [{ id, at, text }]
export function chatOnScreen(history, screen, since = 0, given = '') {
  const page = squash(screen), chats = new Map(), owners = new Map()
  for (const h of history) {
    const start = squash(String(h.text).split('\n')[0]).slice(0, 48)
    if (h.at < since || start.length < 2 || !page.includes(`›${start}`)) continue
    chats.set(h.id, { id: h.id, at: h.at, says: [...(chats.get(h.id)?.says || []), start] })
    owners.set(start, (owners.get(start) || new Set()).add(h.id))
  }
  const all = [...chats.values()]
  if (all.length < 2) return all[0]?.id || given
  return all.filter(c => c.says.some(s => owners.get(s).size === 1)).sort((a, z) => z.at - a.at)[0]?.id || (chats.has(given) ? given : '')
}
const codexHistory = env => { try { return fs.readFileSync(path.join(codexDir(env), 'history.jsonl'), 'utf8').split('\n').map(l => { try { const d = JSON.parse(l); return { id: d.session_id, at: d.ts * 1000, text: d.text } } catch { return null } }).filter(h => h?.id && h.text) } catch { return [] } }
// Was something said in this window? Then it has a chat, also when its file was not found.
export const spoke = screen => { const l = stripAnsi(screen).split('\n'), box = l.findLastIndex(x => BOX.test(x)); return l.some((x, i) => i !== box && (/^\s*[❯›>][\s\u00a0]+\S/.test(x) || /^\s*[•●⏺]\s/.test(x))) }

// For each AI: its process, start options, account folders and chat id. Two `ps` calls and one `lsof`, however many AIs.
// Reading the environment is the expensive part (half a second of CPU) and it never changes, so Radar keeps it per process.
const envKept = new Map()
export async function identify(ais, procs = null) {
  procs = procs || await procTable()
  const found = new Map()
  for (const ai of ais) { const p = ai.state === 'nap' ? null : aiProc(procs, ai); if (p) found.set(ai.pane, { ai, proc: p }) }
  if (!found.size) return new Map()
  const keyOf = p => `${p.pid} ${p.args}`, fresh = [...found.values()].filter(f => !envKept.has(keyOf(f.proc))).map(f => f.proc.pid)
  const others = [...found.values()].filter(f => f.ai.cli !== 'claude').map(f => f.proc.pid).join(',')
  const [envs, files] = await Promise.all([
    fresh.length ? run('ps', ['eww', '-o', 'pid=,command=', '-p', fresh.join(',')]) : { out: '' },
    others ? run('lsof', ['-n', '-P', '-a', '-w', '-p', others, '-Fpn'], { timeout: 10000 }) : { out: '' },
  ])
  for (const m of envs.out.split('\n').map(l => /^\s*(\d+)\s(.*)$/.exec(l)).filter(Boolean)) envKept.set(keyOf(procs.get(Number(m[1])) || {}), envOf(m[2]))
  for (const k of envKept.keys()) if (!procs.has(Number(k.split(' ')[0]))) envKept.delete(k)
  const filesBy = new Map()
  let cur = 0
  for (const l of files.out.split('\n')) { if (l[0] === 'p') cur = Number(l.slice(1)); else if (l[0] === 'n') filesBy.set(cur, [...(filesBy.get(cur) || []), l.slice(1)]) }
  const out = new Map()
  for (const [pane, { ai, proc }] of found) {
    const env = { ...envKept.get(keyOf(proc)) }
    if (env.HOME === os.homedir()) delete env.HOME
    let sessionId = '', cwd = ai.cwd, busy = false, shared = false
    if (ai.cli === 'claude') {
      const s = readJson(path.join(claudeDir(env), 'sessions', `${proc.pid}.json`))
      sessionId = s?.sessionId || ''
      cwd = s?.cwd || cwd
      busy = s?.status === 'busy'
    } else {
      const re = ai.cli === 'codex' ? new RegExp(`rollout-.*-(${UUID})\\.jsonl$`) : new RegExp(`/antigravity-cli/(?:brain|conversations)/(${UUID})`)
      const ids = [...new Set((filesBy.get(proc.pid) || []).map(f => re.exec(f)?.[1]).filter(Boolean))]
      // More than one open (an older chat, or a helper agent's): the one written to last is the one on screen.
      sessionId = ids.length > 1 ? ids.map(id => ({ id, f: chatFile({ cli: ai.cli, sessionId: id, env }) })).filter(x => x.f).sort((a, z) => fs.statSync(z.f).mtimeMs - fs.statSync(a.f).mtimeMs)[0]?.id || '' : ids[0] || ''
      if (!sessionId && ai.cli === 'codex') shared = Boolean(sessionId = chatOnScreen(codexHistory(env), (await capture([pane], ['-S', '-400'])).get(pane) || '', /\sresume\s/.test(proc.args) ? 0 : Date.now() - proc.age * 1000 - 5000, new RegExp(`\\sresume\\s.*?(${UUID})`).exec(proc.args)?.[1]))
    }
    // A pane whose first process is a shell drops back to that shell when the AI quits; keep that when it is opened again.
    const root = procs.get(ai.pid)
    out.set(pane, { cli: ai.cli, name: ai.name, named: ai.named, sessionId, cwd, env, flags: flagsOf(ai.cli, proc.args), shell: /^-?(zsh|bash|fish|sh)$/.test(base(root?.args || '')) && (!/\s-\w*c\b/.test(root?.args || '') || /exec "\$\{SHELL:/.test(root?.args || '')), pid: proc.pid, busy, ...(shared ? { shared } : {}) })
  }
  return out
}

// ---------- the last answer ----------
const tailOf = (file, bytes = 3 << 20) => {
  const fd = fs.openSync(file, 'r')
  try {
    const { size } = fs.fstatSync(fd), n = Math.min(size, bytes), buf = Buffer.alloc(n)
    fs.readSync(fd, buf, 0, n, size - n)
    return buf.toString('utf8')
  } finally { fs.closeSync(fd) }
}
// A worker's silent "." is not an answer.
const SILENT = /^[\s.]*$/
export function answerFrom(cli, jsonl) {
  const lines = String(jsonl).split('\n')
  for (let i = lines.length - 1; i >= 0; i--) {
    if (!lines[i].includes(cli === 'claude' ? '"assistant"' : cli === 'codex' ? 'last_agent_message' : 'PLANNER_RESPONSE') && !(cli === 'codex' && lines[i].includes('"assistant"'))) continue
    let d
    try { d = JSON.parse(lines[i]) } catch { continue }
    if (cli === 'claude' && d.type === 'assistant' && !d.isSidechain) {
      const text = (d.message?.content || []).filter(b => b.type === 'text').map(b => b.text).join('\n').trim()
      if (!SILENT.test(text)) return text
    } else if (cli === 'codex') {
      const p = d.payload || {}
      const text = p.last_agent_message || (p.type === 'message' && p.role === 'assistant' ? (p.content || []).map(c => c.text || '').join('\n') : '')
      if (!SILENT.test(String(text))) return String(text).trim()
    } else if (cli === 'agy' && d.type === 'PLANNER_RESPONSE' && !SILENT.test(String(d.content || ''))) return d.content.trim()
  }
  return ''
}
export function lastAnswer(id) {
  try { const f = chatFile(id); return f ? answerFrom(id.cli, tailOf(f)) : '' } catch { return '' }
}
