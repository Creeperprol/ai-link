import { atom, read, update } from 'claude-code'
import type { AgentInfo, Register } from 'claude-code'

import type { Inbox, Me, Msg, Role, Task } from '../types'


const PANE = 'ai-link'
const log = atom({ plugin: 'ai-link', key: 'log' } as const, [])
const me = atom({ plugin: 'ai-link', key: 'me' } as const, null)
const role = atom({ plugin: 'ai-link', key: 'role' } as const, 'solo')
const tasks = atom({ plugin: 'ai-link', key: 'tasks' } as const, [])
const inbox = atom({ plugin: 'ai-link', key: 'inbox' } as const, [])
const target = atom({ plugin: 'ai-link', key: 'target' } as const, 'all')

const T_ASSIGN = 'mcp__ai-link__assign'
const T_REPORT = 'mcp__ai-link__report'
const T_PEERS = 'mcp__ai-link__peers'
const T_RENAME = 'mcp__ai-link__rename'
const T_COMMAND = 'mcp__ai-link__command'
// What the host's model is told about running workers (added to its system prompt while it is the host).
const HOST_WORKFLOW = `You are the host of a multi-window setup: other AI sessions take tasks you give them with the assign/link_assign tool and answer with a short report. Tmux-only rule: use ONLY AI sessions running inside tmux by default (via tmux grid/panes and tmux peers); do not target non-tmux sessions or spawn loose Terminal windows outside tmux unless the person explicitly asks (pass include_non_tmux: true only when asked). Run it like this. 1) Contract first: before assigning, write the shared contract (file ownership per worker, data shapes, function signatures, constants in one place). 2) Self-contained tasks: name the files the worker may edit, the contract to read, and the exact done-when check (a command that must pass). Workers already work silently, so do not ask them to chat. 3) Share work evenly: size each task (S one small file, M one module, L several modules), give it to the least-loaded idle worker (assign with worker "auto" does this), never queue two tasks on one worker while another is idle, split a lopsided big task by file ownership, and tell the person the split in one table (worker, task, size). Use worker "all" only for tasks that are truly identical. 4) Never trust a report alone: re-run the tests yourself, run an end-to-end check, look at real output, and say what was verified for real and what was not. 5) Diagnose first: reproduce a problem, find the cause, then send the owning worker a precise task with the repro; do not edit a worker's files while it may be editing them. 6) Watch worker context: a report saying NEEDS COMPACT or ctx ~100k or more means send that worker only small tasks and tell the person to run /compact in its window. 7) Use worker names exactly as peers lists them; if assign says no session matches, call peers again. Deploy or publish only when the person asked, after the checks pass.`

const T_SPAWN = 'mcp__ai-link__spawn'

type Peer = { id: string; name: string; cwd: string; seen: number; tty?: string; pane?: string }

const FRESH_MS = 6 * 3600 * 1000
// A task still open after this long is shown as stale and no longer counts against its worker.
const STALE_TASK_MS = 15 * 60 * 1000
const isStale = (t: Task, now: number) => t.status === 'sent' && now - t.at >= STALE_TASK_MS
// Commands that would wipe a worker's context while it still holds an unfinished task.
const DESTRUCTIVE_COMMANDS = new Set(['clear', 'compact'])

const ago = (ms: number) => {
  const m = Math.max(0, Math.floor(ms / 60000))
  return m < 1 ? 'now' : m < 60 ? `${m}m ago` : `${Math.floor(m / 60)}h ago`
}

// Folder name of a path, whether it uses / (macOS, Linux) or \\ (Windows).
const base = (cwd: string) => cwd.split(/[\\/]+/).filter(Boolean).pop() ?? 'session'

// The default name of a session: claude-<id>, like codex-<id> and agy-<id> from the bridge. The folder is not part of it (it shows beside the name in the pane), so a user name or a project path never ends up in a session name.
const defaultName = (_cwd: string, id: string, pane?: string) => (pane && /^%\d+$/.test(pane) ? `claude-${pane.slice(1)}` : `claude-${id.slice(0, 4)}`)

async function listPeers($: any, selfId: string): Promise<Peer[]> {
  const now = await $.clock.now()
  const out: Peer[] = []
  for (const k of await $.store.keys()) {
    if (!k.startsWith('peer:')) continue
    const p = (await $.store.get(k)) as Peer | undefined
    if (p && p.id !== selfId && now - p.seen < FRESH_MS) out.push(p)
  }
  return out.sort((a, z) => z.seen - a.seen)
}

// The one worker to give the next task: fewest open tasks, then fewest finished, so work stays even.
async function leastLoaded($: any, list: Peer[]): Promise<Peer[]> {
  const board = (await read($, tasks)) as Task[]
  const now = await $.clock.now()
  const ranked: { p: Peer; open: number; done: number }[] = []
  for (const p of list) {
    const done = ((await $.store.get(`done:${p.id}`)) as number | undefined) ?? 0
    ranked.push({ p, open: board.filter(t => t.toId === p.id && t.status === 'sent' && !isStale(t, now)).length, done })
  }
  ranked.sort((a, z) => a.open - z.open || a.done - z.done || z.p.seen - a.p.seen)
  return ranked.length ? [ranked[0].p] : []
}

const pick = (list: Peer[], q: string) => {
  const w = q.toLowerCase()
  const exact = list.filter(p => p.name.toLowerCase() === w || p.id === q)
  if (exact.length) return exact
  return list.filter(p => p.name.toLowerCase().startsWith(w) || p.id.startsWith(q))
}

// The terminal device this session runs on (e.g. ttys003), so a sibling can bring its window forward.
let myTty: string | undefined
async function ttyOf($: any): Promise<string | undefined> {
  if (myTty !== undefined) return myTty || undefined
  try {
    if (await isWindows($)) {
      // No tty on Windows: the address is win:<pid>, the nearest ancestor process that owns a window (Windows Terminal, conhost).
      const w = await $.process.run(['powershell', '-NoProfile', '-NonInteractive', '-Command', WIN_OWNER_PS])
      const t = String(w.stdout).trim()
      myTty = /^\d+$/.test(t) ? `win:${t}` : ''
      return myTty || undefined
    }
    const r = await $.process.run(['sh', '-c', 'ps -o tty= -p $PPID'])
    const t = r.stdout.trim()
    myTty = /^ttys\d+$/.test(t) ? t : ''
  } catch {
    myTty = ''
  }
  return myTty || undefined
}

let myPane: string | undefined
async function paneOf($: any): Promise<string | undefined> {
  if (myPane !== undefined) return myPane || undefined
  try {
    if (await isWindows($)) {
      myPane = ''
      return undefined
    }
    const r = await $.process.run(['sh', '-c', 'printf %s "$TMUX_PANE"'])
    const p = String(r.stdout ?? '').trim()
    myPane = /^%\d+$/.test(p) ? p : ''
  } catch {
    myPane = ''
  }
  return myPane || undefined
}

function tmuxScopedPeers(list: Peer[], hostPane: string | undefined, includeNonTmux: boolean): { list: Peer[]; hidden: number } {
  if (includeNonTmux) return { list, hidden: 0 }
  if (hostPane || list.some(p => Boolean(p.pane))) {
    const filtered = list.filter(p => Boolean(p.pane))
    return { list: filtered, hidden: list.length - filtered.length }
  }
  return { list, hidden: 0 }
}

// Walks up from this process to the first ancestor that owns a window.
const WIN_OWNER_PS = '$i = $PID; for ($n = 0; $n -lt 12; $n++) { $c = Get-CimInstance Win32_Process -Filter "ProcessId=$i" -ErrorAction SilentlyContinue; if (-not $c -or -not $c.ParentProcessId) { break }; $i = $c.ParentProcessId; $p = Get-Process -Id $i -ErrorAction SilentlyContinue; if ($p -and $p.MainWindowHandle -ne 0) { $i; break } }'

// Selects the Terminal.app tab on that tty and raises its window (on Windows, brings the window owned by win:<pid> forward).
async function focusTty($: any, tty: string | undefined): Promise<string | null> {
  if (tty && /^win:\d+$/.test(tty)) {
    try {
      const r = await $.process.run(['powershell', '-NoProfile', '-NonInteractive', '-Command', `(New-Object -ComObject WScript.Shell).AppActivate(${Number(tty.slice(4))})`])
      return /true/i.test(String(r.stdout)) ? null : 'no window found for it (it may have closed)'
    } catch (err) {
      return String(err)
    }
  }
  if (!tty || !/^ttys\d+$/.test(tty)) return 'that session has no known Terminal window'
  const script = `tell application "Terminal"
repeat with w in windows
repeat with t in tabs of w
if tty of t is "/dev/${tty}" then
set selected of t to true
set index of w to 1
activate
return "ok"
end if
end repeat
end repeat
return "none"
end tell`
  try {
    const r = await $.process.run(['osascript', '-e', script])
    return r.stdout.trim() === 'ok' ? null : r.stderr.trim() || 'no Terminal.app window found for it'
  } catch (err) {
    return String(err)
  }
}

async function announce($: any, who: Me, cwd: string) {
  // A name chosen for this session (rename or auto-rename) survives a name rebuilt from the folder.
  const saved = (await $.store.get(`name:${who.id}`)) as string | undefined
  const name = saved || who.name
  const peer: Peer = { id: who.id, name, cwd, seen: await $.clock.now(), tty: await ttyOf($), pane: await paneOf($) }
  await $.store.set(`peer:${who.id}`, peer)
}

// Puts a /rename on the tmux pane's label too: the pane border and the link bridge both read @link_name.
async function labelPane($: any, name: string) {
  const pane = await paneOf($)
  const label = name.trim().replace(/[\s#{}'"`$;\\]+/g, '-').slice(0, 40)
  if (!pane || !label) return
  try {
    await $.process.run(['tmux', 'set-option', '-p', '-t', pane, '@link_name', label])
  } catch {
    // the label is cosmetic
  }
}

// `me` is set at session.start; after a plugin reload that hook has not rerun, so build it on demand.
async function getMe($: any): Promise<Me | null> {
  const known = await read($, me)
  try {
    const id = String(await $.session.id())
    if (known && known.id === id) return known
    const cwd = await $.session.cwd()
    const who: Me = { id, name: ((await $.store.get(`name:${id}`)) as string | undefined) || defaultName(cwd, id, await paneOf($)) }
    await update($, me, () => who)
    await announce($, who, cwd)
    return who
  } catch {
    return known
  }
}

async function remember($: any, m: Msg) {
  await update($, log, l => [...l, m].slice(-50))
  $.ui.invalidate('ui.render')
}

async function deliver($: any, who: Me, p: Peer, text: string): Promise<string | null> {
  const r = await $.session.send({ to: { sessionId: p.id }, text: `[from session "${who.name}"] ${text}` })
  if (r.isDelivered) {
    await remember($, { at: await $.clock.now(), dir: 'out', who: p.name, text })
    return null
  }
  if (/not running|gone/i.test(r.reason)) await $.store.delete(`peer:${p.id}`)
  return `${p.name}: ${r.reason}`
}

const TASK_RE = /\[TASK (\S+) host=(\S+) name="([^"]*)"\]\n([\s\S]*)$/
const RENAME_RE = /\[RENAME host=(\S+)\]\n([\s\S]*)$/
const COMMAND_RE = /\[COMMAND host=(\S+)\]\n([\s\S]*)$/
// Slash commands a host may run in a worker. Only ones that run without opening a picker or dialog (/model, /theme, /status... need a person at the keyboard and would leave the worker stuck). Nothing that runs code, edits files or changes permissions.
const WORKER_COMMANDS = new Set(['compact', 'clear', 'cost'])
// Splits "/cost" into its command and arguments; null unless the command is on the allowlist.
function parseWorkerCommand(raw: string): { command: string; args: string } | null {
  const m = /^\/?([a-z][a-z-]*)(?:\s+([\s\S]*))?$/.exec(raw.replace(/<[^>]*>/g, ' ').trim().split('\n')[0].trim().slice(0, 200))
  return m && WORKER_COMMANDS.has(m[1]) ? { command: m[1], args: (m[2] ?? '').trim() } : null
}
const REPORT_DONE = 'Result sent to the host. DONE: do not call report again. Your turn is over. Your entire reply must be the single character ".": no words, no summary, no status line, no "I have finished".'
// Task ids whose report is being or has been sent, so a repeated report call is not sent twice.
const reporting = new Set<string>()
const RESULT_RE = /\[RESULT (\S+) from="([^"]*)"\]\n([\s\S]*)$/

type HostRec = { id: string; name: string }

// Several sessions can host at once: 'hosts' lists them all. 'host' holds the newest one, so a
// session on an older ai-link (which reads only 'host') still takes its tasks.
async function hostRecords($: any): Promise<HostRec[]> {
  const list = ((await $.store.get('hosts')) as HostRec[] | undefined) ?? []
  const legacy = (await $.store.get('host')) as HostRec | undefined
  const out: HostRec[] = []
  for (const h of [...(Array.isArray(list) ? list : []), ...(legacy ? [legacy] : [])]) {
    if (h && typeof h.id === 'string' && !out.some(x => x.id === h.id)) out.push({ id: h.id, name: String(h.name ?? h.id) })
  }
  return out
}

// The host record with this session id, or null when that session is not a host.
async function hostById($: any, id: string): Promise<HostRec | null> {
  return (await hostRecords($)).find(h => h.id === id) ?? null
}

// For messages: the host list as JSON.
const hostRecord = async ($: any) => {
  const l = await hostRecords($)
  return l.length ? l : null
}

// 'all' and 'auto' never pick another host: several hosts can run side by side.
async function workersOnly($: any, list: Peer[]): Promise<Peer[]> {
  const hosts = await hostRecords($)
  return list.filter(p => !hosts.some(h => h.id === p.id))
}

// Host-ness lives in the shared host records, and is judged against the live session id so the
// pane and the tools always agree, even if the cached identity is stale (after /clear or a reload).
async function isHost($: any, who: Me | null): Promise<boolean> {
  if (!who) return false
  const live = String(await $.session.id())
  return (await hostById($, live)) !== null
}

const HANDOFF_MS = 60 * 1000

// Takes the note a just-ended session left for its /clear successor, if it is recent and from this folder.
async function takeHandoff($: any, cwd: string): Promise<{ name: string; host: boolean; fromId: string } | null> {
  const h = (await $.store.get('handoff')) as { fromId: string; name: string; cwd: string; host: boolean; at: number } | undefined
  if (!h) return null
  await $.store.delete('handoff')
  if (h.cwd !== cwd || (await $.clock.now()) - h.at > HANDOFF_MS) return null
  return { name: h.name, host: h.host, fromId: h.fromId }
}

// Turns host mode on or off; shared by the /host command and the pane (a plugin's own
// $.command.run does not reach its own hooks).
// The skill is bundled in this plugin (skills/multi-window), so it loads as `ai-link:multi-window`; a copy in ~/.claude/skills loads as plain `multi-window`.
async function multiWindowHook($: any, e: any, next: any) {
  const r = await next(e)
  let note = ''
  try {
    const who = await getMe($)
    if (!who) return r
    const live = String(await $.session.id())
    const holdsTask = (await read($, inbox)).length > 0
    if (holdsTask) {
      note = 'ai-link: this session holds a task from a host, so it is a WORKER: follow the worker rules above and do not delegate.'
    } else {
      if (!(await isHost($, who))) await setHost($, who, true)
      const peers = await listPeers($, live)
      const others = (await hostRecords($)).filter(h => h.id !== live && peers.some(p => p.id === h.id)).map(h => `"${h.name}"`)
      note = `ai-link is ON and this session is now a HOST (set automatically by this skill)${others.length ? `; ${others.join(', ')} ${others.length > 1 ? 'are' : 'is'} also hosting, so do not assign work to ${others.length > 1 ? 'them' : 'it'}` : ''}.` + ' Tmux-only rule: use ONLY AI sessions running inside tmux by default (via tmux grid/panes and tmux peers); do not target non-tmux sessions or spawn loose Terminal windows outside tmux unless the user explicitly asks. Before delegating, load the tools with ToolSearch: select:mcp__ai-link__peers,mcp__ai-link__spawn,mcp__ai-link__assign,mcp__ai-link__rename,mcp__ai-link__command (and mcp__link__link_* for tmux grid/cross-CLI workers). Address workers by the exact names `peers` / `link_peers` lists; never use "all" or "auto" unless the person asked. If peers shows no workers you are STILL a host: never do the task yourself. Use the number of workers the person gave (ask once if none), open exactly that many in tmux (link-grid.sh or tmux panes), then assign.'
    }
  } catch {
    return r
  }
  return { ...r, text: `${r.text}\n\n---\n${note}` }
}

// Adds this session to the hosts (others stay hosts) or removes it. `replaces` is the session this
// one took over from (after /clear), dropped from the list. Hosts whose session has ended are dropped too.
async function setHost($: any, who: Me, isOn: boolean, replaces = '') {
  const live = String(await $.session.id())
  const mine: Me = { id: live, name: who.name }
  await update($, role, () => (isOn ? 'host' : 'solo') as Role)
  const running = new Set((await listPeers($, live)).map(p => p.id))
  const kept = (await hostRecords($)).filter(h => h.id !== mine.id && h.id !== replaces && running.has(h.id))
  const list = isOn ? [...kept, { id: mine.id, name: mine.name }] : kept
  await $.store.set('hosts', list)
  if (list.length) await $.store.set('host', list[list.length - 1])
  else await $.store.delete('host')
  // Read it back: if the record did not take, say so rather than showing a host that is not.
  if ((await isHost($, mine)) !== isOn) $.ui.toast(`ai-link: could not ${isOn ? 'become' : 'leave'} host`)
  $.ui.invalidate('ui.render')
}

// Names are plain text: drop any markup, such as the closing tag of the message envelope.
const cleanName = (raw: string) => raw.replace(/<[^>]*>/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 60)

// Opens a macOS Terminal window (or a PowerShell window on Windows) running `claude` in dir, optionally with a first prompt.
const shq = (v: string) => `'${v.replace(/'/g, `'\\''`)}'`
// A worker window stays small and cheap: its own auto-compact window, and optionally a cheaper model.
const WORKER_WINDOW = 100000
const MODEL_RE = /^[A-Za-z0-9][A-Za-z0-9._\[\]-]{0,39}$/
const b64 = (t: string) => {
  let bin = ''
  for (const c of new TextEncoder().encode(t)) bin += String.fromCharCode(c)
  return btoa(bin)
}
// lean (default): no MCP servers and no skill/command listings in the worker, which cuts its per-call context.
type SpawnOpts = { model?: string; window?: number; raw?: boolean; lean?: boolean }
// Windows version of the trust check: PowerShell resolves the folder and lists the trusted projects from ~/.claude.json. Paths compare lower-case with forward slashes.
async function untrustedWindows($: any, dir: string): Promise<string | null> {
  try {
    const script = `$d = Resolve-Path -LiteralPath ${psq(dir)} -ErrorAction SilentlyContinue; if (-not $d) { "MISSING"; exit }; $d.ProviderPath; "---"; $f = Join-Path $HOME ".claude.json"; if (Test-Path $f) { $j = Get-Content -Raw $f | ConvertFrom-Json; foreach ($n in $j.projects.PSObject.Properties) { if ($n.Value.hasTrustDialogAccepted -eq $true) { $n.Name } } }`
    const r = await $.process.run(['powershell', '-NoProfile', '-NonInteractive', '-Command', script])
    const out = String(r.stdout).split(/\r?\n/).map((l: string) => l.trim()).filter(Boolean)
    if (out[0] === 'MISSING') return `the folder ${dir} does not exist`
    const norm = (p: string) => p.replace(/\\/g, '/').replace(/\/+$/, '').toLowerCase()
    const phys = out[0]
    if (!phys) return null
    const trusted = out.slice(out.indexOf('---') + 1).map(norm)
    let cur = norm(phys)
    for (;;) {
      if (trusted.includes(cur)) return null
      const up = cur.replace(/\/[^/]*$/, '')
      if (!up || up === cur) break
      cur = up
    }
    return `Claude Code does not trust "${phys}" yet, so a worker window there would stop at a "Do you trust this folder?" prompt and never start. Spawn inside a folder you already trust, or open claude there once yourself and accept the prompt.`
  } catch {
    return null
  }
}
// A worker window in a folder Claude Code does not trust yet stops at "Do you trust this folder?" and never starts. Trust is read from ~/.claude.json (a trusted folder covers everything under it). Read only: the mod never decides trust for the person. Anything unclear lets the spawn go ahead.
async function untrustedReason($: any, dir: string): Promise<string | null> {
  if (await isWindows($)) return untrustedWindows($, dir)
  try {
    const pwd = await $.process.run(['sh', '-c', 'cd "$1" 2>/dev/null && pwd -P', '_', dir])
    if (pwd.exitCode !== 0) return `the folder ${dir} does not exist`
    let cur = String(pwd.stdout).trim()
    if (!cur) return null
    const cfg = await $.process.run(['sh', '-c', 'cat "$HOME/.claude.json"'])
    const projects = (JSON.parse(String(cfg.stdout)) as { projects?: Record<string, { hasTrustDialogAccepted?: boolean }> }).projects ?? {}
    const phys = cur
    for (;;) {
      if (projects[cur]?.hasTrustDialogAccepted === true) return null
      const up = cur.replace(/\/[^/]*$/, '')
      if (!up || up === cur) break
      cur = up
    }
    return `Claude Code does not trust "${phys}" yet, so a worker window there would stop at a "Do you trust this folder?" prompt and never start. Spawn inside a folder you already trust (this session's own folder or a subfolder of it), or open claude there once and accept the prompt yourself.`
  } catch {
    return null
  }
}
// Windows has `cmd` and no `sh`/`osascript`; macOS and Linux have no `cmd`.
async function isWindows($: any): Promise<boolean> {
  try {
    const r = await $.process.run(['cmd', '/c', 'ver'])
    return r.exitCode === 0 && /windows/i.test(String(r.stdout))
  } catch {
    return false
  }
}
const psq = (v: string) => `'${v.replace(/'/g, "''")}'`
// PowerShell's -EncodedCommand takes base64 of UTF-16LE text.
const b64utf16 = (t: string) => {
  let bin = ''
  for (let i = 0; i < t.length; i++) bin += String.fromCharCode(t.charCodeAt(i) & 255, t.charCodeAt(i) >> 8)
  return btoa(bin)
}
// Opens a new window running `claude` in dir: a Windows Terminal tab when wt is installed (keeps colour),
// otherwise a plain PowerShell window. The task travels as base64, so newlines and quotes survive.
async function spawnWindows($: any, dir: string, prompt: string, win: number, opts: SpawnOpts): Promise<string | null> {
  const flags = `${opts.lean === false ? '' : ' --strict-mcp-config --disable-slash-commands'}${opts.model ? ' --model ' + opts.model : ''}`
  const task = prompt ? ` $t` : ''
  const inner = [
    'Remove-Item Env:NO_COLOR -ErrorAction SilentlyContinue',
    `Set-Location -LiteralPath ${psq(dir)}`,
    `$env:CLAUDE_CODE_AUTO_COMPACT_WINDOW='${win}'`,
    prompt ? `$t=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('${b64(prompt)}'))` : '',
    `claude${flags}${task}`,
  ].filter(Boolean).join('; ')
  const enc = b64utf16(inner)
  const outer = `if (Get-Command wt -ErrorAction SilentlyContinue) { Start-Process wt -ArgumentList '-w','new','powershell','-NoExit','-NoProfile','-EncodedCommand','${enc}' } else { Start-Process powershell -ArgumentList '-NoExit','-NoProfile','-EncodedCommand','${enc}' }`
  const r = await $.process.run(['powershell', '-NoProfile', '-Command', outer])
  return r.exitCode === 0 ? null : String(r.stderr).trim() || `powershell exited ${r.exitCode}`
}
const spawnTerminal = async ($: any, dir: string, prompt: string, opts: SpawnOpts = {}): Promise<string | null> => {
  const untrusted = await untrustedReason($, dir)
  if (untrusted) return untrusted
  if (opts.model && !MODEL_RE.test(opts.model)) return `invalid model "${opts.model}"`
  const win = Math.min(1000000, Math.max(100000, Math.floor(opts.window ?? WORKER_WINDOW)))
  // A task is passed as base64 so its newlines and quotes survive the terminal; a plain prompt is quoted.
  const arg = !prompt ? '' : opts.raw ? ` "$(echo ${b64(prompt)} | base64 -d)"` : ' ' + shq(prompt)
  const cmd = `cd ${shq(dir)} && CLAUDE_CODE_AUTO_COMPACT_WINDOW=${win} claude${opts.lean === false ? '' : ' --strict-mcp-config --disable-slash-commands'}${opts.model ? ' --model ' + opts.model : ''}${arg}`
  try {
    if (await isWindows($)) return await spawnWindows($, dir, prompt, win, opts)
    const script = `tell application "Terminal"\nactivate\ndo script "${cmd.replace(/\\/g, '\\\\').replace(/"/g, '\\"')}"\nend tell`
    const r = await $.process.run(['osascript', '-e', script])
    return r.exitCode === 0 ? null : r.stderr.trim() || `osascript exited ${r.exitCode}`
  } catch (err) {
    return String(err)
  }
}

// The pane's AGENTS list reads registries outside this plugin, which raise no event when an agent starts or stops, so the pane is redrawn every few seconds.
const PANE_REFRESH_MS = 5000
let paneTimer: { cancel: () => void } | null = null

// macOS takes a notification's icon from the app that sends it, so each agent CLI has its own copy of terminal-notifier (~/.ai-link/<app>.app, made by link-bridge/make-notifier.sh) carrying its logo. It can wait for the banner to be dismissed, so it runs in the background. Without the app, plain osascript (generic icon).
const NOTIFY_APPS: Record<string, string> = { claude: 'ai-link-notifier', codex: 'ai-link-codex', agy: 'ai-link-agy' }
const NOTIFY_SCRIPT = [
  'app="$HOME/.ai-link/$2.app/Contents/MacOS/terminal-notifier"',
  'if [ -x "$app" ]; then',
  '  "$app" -title ai-link -message "$1" >/dev/null 2>&1 &',
  'else',
  `  osascript -e 'on run argv' -e 'display notification (item 1 of argv) with title "ai-link"' -e 'end run' "$1"`,
  'fi',
].join('\n')
// Which agent CLI a worker name belongs to (bridge workers are named agy-<folder>-<id> or codex-<folder>-<id>).
const cliOfName = (name: string) => (/^agy\b/i.test(name) ? 'agy' : /^codex\b/i.test(name) ? 'codex' : 'claude')
// An in-app toast plus a macOS notification, so a host in another window still hears about it. The system one is best effort.
const notify = async ($: any, text: string, cli = 'claude') => {
  $.ui.toast(text)
  try {
    await $.process.run(['sh', '-c', NOTIFY_SCRIPT, 'sh', text, NOTIFY_APPS[cli] ?? NOTIFY_APPS.claude])
  } catch {
    // the toast already showed
  }
}
// A report that says it needs /compact, or an estimated context of CONTEXT_WARN_K or more.
const CONTEXT_WARN_K = 100
const needsCompact = (text: string) => /NEEDS COMPACT/i.test(text) || Number(/ctx ~(\d+)k/i.exec(text)?.[1] ?? 0) >= CONTEXT_WARN_K
// A report that says it failed or is blocked (an upper-case FAILED/BLOCKED, or one that opens with failed/blocked/error).
const reportFailed = (text: string) => /^\s*(failed|blocked|error)\b/i.test(text) || /\b(FAILED|BLOCKED)\b/.test(text)
// A turn that ran at least this long gets a "finished" notification, so quick answers stay quiet.
const TURN_NOTIFY_MS = 30 * 1000
let turnStartedAt = 0
const startTurn = async ($: any) => {
  try {
    if (!turnStartedAt) turnStartedAt = await $.clock.now()
  } catch {
    // a missing clock only means no "finished" notification
  }
}

// What the host last saw, so a change is announced once. Null until the first look, so opening the pane announces nothing.
let knownPeers: Map<string, string> | null = null
let knownCli: Map<string, { cli: string; name: string }> | null = null
const warnedStale = new Set<string>()
// A peer must be missing this many looks in a row before "left" is announced: a busy worker can skip a heartbeat,
// and announcing every blip made sessions look like they kept leaving and joining.
const LEFT_AFTER_LOOKS = 4
const missing = new Map<string, number>()
async function settle<V>($: any, known: Map<string, V>, seen: Map<string, V>, tag: string, text: (k: string, v: V) => string, logo?: (v: V) => string): Promise<Map<string, V>> {
  const next = new Map(seen)
  for (const k of seen.keys()) missing.delete(tag + k)
  for (const [k, v] of known) {
    if (seen.has(k)) continue
    const n = (missing.get(tag + k) ?? 0) + 1
    if (n >= LEFT_AFTER_LOOKS) {
      missing.delete(tag + k)
      await notify($, text(k, v), logo ? logo(v) : undefined)
    } else {
      missing.set(tag + k, n)
      next.set(k, v) // still counted as here until it has been gone long enough
    }
  }
  return next
}
async function watchBoard($: any) {
  const who = await getMe($)
  if (!who || !(await isHost($, who))) {
    knownPeers = null
    knownCli = null
    return
  }
  const now = await $.clock.now()
  const seen = new Map((await listPeers($, who.id)).map(p => [p.id, p.name] as const))
  // No joined/left notifications (user, 2026-12-17): only finished work notifies.
  knownPeers = seen
  // Codex and agy windows come from the link-bridge registry; each is announced with its own logo.
  const cliSeen = new Map((await bridgePeers($, now)).filter(b => b.cli !== 'claude').map(b => [`${b.cli}:${b.name}`, { cli: b.cli, name: b.name }] as const))
  knownCli = cliSeen
  for (const t of (await read($, tasks)) as Task[]) {
    if (isStale(t, now) && !warnedStale.has(t.id)) {
      warnedStale.add(t.id)
      await notify($, `Task ${t.id} on ${t.toName || 'its worker'} has had no report for ${STALE_TASK_MS / 60000} min`)
    }
  }
}

const startPaneTimer = ($: any, restart = false) => {
  if (paneTimer && !restart) return
  try {
    paneTimer?.cancel()
    paneTimer = $.clock.every(PANE_REFRESH_MS, () => {
      try {
        $.ui.invalidate('ui.render')
        void watchBoard($).catch(() => {})
      } catch {
        // a redraw that fails is retried on the next period
      }
    })
  } catch {
    paneTimer = null // no timers here: the pane then only redraws on events
  }
}

// Agent CLIs running on this machine, for the pane: other tools (agy, Codex, Qwen, ...) register with the link-bridge MCP server, which writes one small file per session under ~/.ai-link/peers. Read only; a missing folder or bad file just means none.
type CliPeer = { cli: string; name: string; cwd: string; seen: number; up: number; tty?: string }
const BRIDGE_FRESH_MS = 60 * 1000
// One shell call reads the live bridge entries (a dead process is dropped at once; each line starts with the process's elapsed time) and, after a #PROCS line, lists the agent CLI processes that have a terminal, which are the open windows (background daemons have none), with their tty and folder.
const BRIDGE_SCRIPT = [
  'for f in "$HOME"/.ai-link/peers/*.json; do',
  '  [ -f "$f" ] || continue',
  `  pid=$(sed -n 's/.*"pid":\\([0-9]*\\).*/\\1/p' "$f"); [ -n "$pid" ] || continue`,
  '  kill -0 "$pid" 2>/dev/null || continue',
  `  et=$(ps -o etime= -p "$pid" 2>/dev/null | tr -d ' ')`,
  '  printf \'%s\\t\' "${et:-00:00}"; cat "$f"; echo',
  'done',
  "echo '#PROCS'",
  `ps -axo tty=,pid=,comm= | awk '$1 != "??" && $1 != "-" { n = split($3, a, "/"); c = a[n]; sub(/-real$/, "", c); print $1, $2, c }' | grep -E ' (codex|agy|qwen|gemini)$' | while read tty pid name; do`,
  `  cwd=$(lsof -a -d cwd -p "$pid" -Fn 2>/dev/null | sed -n 's/^n//p' | head -1)`,
  `  printf '%s\\t%s\\t%s\\t%s\\n' "$name" "$tty" "$pid" "$cwd"`,
  'done',
  'true',
].join('\n')
// A window of a CLI can leave several bridge servers (Codex starts one per conversation, and keeps old ones alive), so one row per CLI and folder, and no more rows than there are running processes of that CLI.
// ps's elapsed time ([[dd-]hh:]mm:ss) in seconds; 0 when unreadable.
const etimeSecs = (t: string): number => {
  const m = /^(?:(\d+)-)?(?:(\d+):)?(\d+):(\d+)$/.exec(t.trim())
  return m ? Number(m[1] ?? 0) * 86400 + Number(m[2] ?? 0) * 3600 + Number(m[3]) * 60 + Number(m[4]) : 0
}
async function bridgePeers($: any, now: number): Promise<CliPeer[]> {
  try {
    const r = await $.process.run(['sh', '-c', BRIDGE_SCRIPT])
    const [peerPart, procPart = ''] = String(r.stdout ?? '').split('#PROCS')
    const found: CliPeer[] = []
    for (const line of peerPart.split('\n')) {
      if (!line.trim()) continue
      const tab = line.indexOf('\t')
      try {
        const p = JSON.parse(tab >= 0 ? line.slice(tab + 1) : line) as Partial<CliPeer>
        if (typeof p.cli === 'string' && typeof p.name === 'string' && now - Number(p.seen) < BRIDGE_FRESH_MS) {
          found.push({ cli: p.cli, name: p.name, cwd: String(p.cwd ?? ''), seen: Number(p.seen), up: tab >= 0 ? etimeSecs(line.slice(0, tab)) : 0 })
        }
      } catch {
        // one bad file does not hide the others
      }
    }
    const windows: { cli: string; tty: string; cwd: string; used: boolean }[] = []
    for (const line of procPart.split('\n')) {
      const [name, tty, , cwd] = line.split('\t')
      if (name && tty) windows.push({ cli: name, tty, cwd: cwd ?? '', used: false })
    }
    const out: CliPeer[] = []
    for (const cli of new Set(found.map(f => f.cli))) {
      const mine = found.filter(f => f.cli === cli).sort((a, z) => a.up - z.up) // youngest first
      // Per folder, as many rows as there are open windows there (at least one), so several windows in one folder each keep a row.
      const perFolder = mine.filter((f, k) => mine.slice(0, k).filter(g => g.cwd === f.cwd).length < Math.max(1, windows.filter(w => w.cli === cli && w.cwd === f.cwd).length))
      const open = windows.filter(w => w.cli === cli)
      const kept = open.length > 0 ? perFolder.slice(0, open.length) : perFolder
      // Each kept row gets the terminal of the open window in its folder, else of one still unclaimed.
      for (const row of kept) {
        const w = open.find(x => !x.used && x.cwd === row.cwd) ?? open.find(x => !x.used)
        if (w) {
          w.used = true
          row.tty = w.tty
        }
      }
      out.push(...kept)
    }
    return out
  } catch {
    return []
  }
}
// The pane's CLI groups: Claude (the other ai-link sessions; this session is in the pane header), then Codex and agy (always shown), then any other CLI that is running.
const cliGroups = (claude: Peer[], bridge: CliPeer[]): { cli: string; items: { key: string; name: string; cwd: string; seen: number | null; tty?: string }[] }[] => {
  const groups = new Map<string, { key: string; name: string; cwd: string; seen: number | null; tty?: string }[]>([['claude', []], ['codex', []], ['agy', []]])
  for (const p of claude) groups.get('claude')!.push({ key: p.id, name: p.name, cwd: p.cwd, seen: p.seen, tty: p.tty })
  for (const b of bridge) {
    if (b.cli === 'claude') continue // Claude sessions are listed from this plugin's own registry above
    if (!groups.has(b.cli)) groups.set(b.cli, [])
    groups.get(b.cli)!.push({ key: `${b.cli}:${b.name}`, name: b.name, cwd: b.cwd, seen: b.seen, tty: b.tty })
  }
  return [...groups.entries()].map(([cli, items]) => ({ cli, items }))
}

// How many workers a task gets is the person's call, not a built-in cap: the host passes `limit` on each spawn from what the person asked for, and the `maxWorkers` option is an optional hard ceiling the person may set. With neither, spawning is not limited.
// Workers counted against a limit: running sessions in the folder it spawns into, plus windows opened a moment ago that have not joined yet.
const SPAWN_JOIN_MS = 15 * 1000
// Pick the smallest model that meets the quality bar (Anthropic's guidance): Haiku for simple, high-volume, read-only work; Sonnet for everyday coding and agent work with a clear spec; Opus for the hardest reasoning and open-ended debugging. An explicit `model` always wins.
const TIER_MODEL: Record<string, string> = { easy: 'haiku', medium: 'sonnet', hard: 'opus' }
const resolveModel = (model?: string, difficulty?: string): { model?: string; error?: string } => {
  if (model) return { model }
  if (!difficulty) return {}
  const m = TIER_MODEL[difficulty.toLowerCase()]
  return m ? { model: m } : { error: `invalid difficulty "${difficulty}" (use easy, medium or hard)` }
}
// A positive whole number, or undefined when absent; null when given but not usable.
const parseLimit = (raw: unknown): number | undefined | null => {
  if (raw === undefined || raw === null || String(raw).trim() === '') return undefined
  const n = Number(raw)
  return Number.isInteger(n) && n >= 1 ? n : null
}
// Spawns run one at a time, so two parallel calls cannot both pass the check.
let spawning: Promise<unknown> = Promise.resolve()

// Opens a worker window unless the given limit (if any) is already reached; returns the refusal or the spawn failure, null on success.
function spawnWorker($: any, who: Me, max: number | undefined, dir: string, prompt: string, opts: SpawnOpts = {}): Promise<string | null> {
  const run = async (): Promise<string | null> => {
    const now = await $.clock.now()
    const recent = (((await $.store.get('spawned')) as number[] | undefined) ?? []).filter(t => now - t < SPAWN_JOIN_MS)
    const live = (await listPeers($, who.id)).filter(p => p.cwd === dir)
    // A recent window that has already joined is in `live`: do not count it twice.
    const joined = recent.length ? live.filter(p => p.seen >= Math.min(...recent)).length : 0
    const starting = Math.max(0, recent.length - joined)
    if (max !== undefined && live.length + starting >= max) return `worker limit reached (${live.length} running${starting ? `, ${starting} still starting` : ''}, limit ${max}). Use an existing worker, or raise the limit.`
    const failed = await spawnTerminal($, dir, prompt, opts)
    if (!failed) await $.store.set('spawned', [...recent, now])
    return failed
  }
  const result = spawning.then(run, run)
  spawning = result.catch(() => null)
  return result
}

// Asks one worker to take a new session name.
async function renameWorker($: any, who: Me, p: Peer, name: string): Promise<string | null> {
  // Names stay unique among live sessions (case-insensitive); the worker's own name is a no-op.
  if (p.name.toLowerCase() === name.toLowerCase()) return null
  const clash = (await listPeers($, who.id)).find(q => q.id !== p.id && q.name.toLowerCase() === name.toLowerCase())
  if (clash || who.name.toLowerCase() === name.toLowerCase()) return `name already used by ${clash ? clash.name : who.name}`
  const failed = await deliver($, who, p, `[RENAME host=${who.id}]\n${name}`)
  // Remember a worker the host has named, so auto-rename never overrides it (the peer list can lag behind a rename).
  if (!failed) await $.store.set(`named:${p.id}`, true)
  return failed
}

// Asks one worker to run a slash command such as /cost.
async function commandWorker($: any, who: Me, p: Peer, line: string): Promise<string | null> {
  return deliver($, who, p, `[COMMAND host=${who.id}]\n${line}`)
}

// Runs a slash command line on one worker, or on every worker for "all". Returns a one-line outcome.
async function runOnWorkers($: any, who: Me, target: string, line: string): Promise<string> {
  const parsed = parseWorkerCommand(line)
  if (!parsed) return `Not allowed. Allowed commands: ${[...WORKER_COMMANDS].map(c => '/' + c).join(', ')}.`
  const peers = await listPeers($, who.id)
  const matches = target === 'all' ? await workersOnly($, peers) : pick(peers, target)
  if (matches.length === 0) return `No session matches "${target}". Try /sessions.`
  if (target !== 'all' && matches.length > 1) return `"${target}" is ambiguous: ${matches.map(p => p.name).join(', ')}`
  const out: string[] = []
  const board = (await read($, tasks)) as Task[]
  const now = await $.clock.now()
  for (const p of matches) {
    const busy = board.find(t => t.toId === p.id && t.status === 'sent' && !isStale(t, now))
    if (DESTRUCTIVE_COMMANDS.has(parsed.command) && busy) {
      out.push(`${p.name}: refused (still working on task ${busy.id}; /${parsed.command} would lose it)`)
      continue
    }
    const failed = await commandWorker($, who, p, `/${parsed.command} ${parsed.args}`.trim())
    out.push(failed ? `${p.name}: failed (${failed})` : `${p.name}: asked`)
  }
  return `/${parsed.command} ${parsed.args}`.trim() + ' -> ' + out.join('; ')
}

// Empties the whole board (the pane's Clear board button).
async function clearBoard($: any) {
  await update($, tasks, () => [])
  $.ui.invalidate('ui.render')
}

// Empties the message log (the pane's Clear messages button).
async function clearLog($: any) {
  await update($, log, () => [])
  $.ui.invalidate('ui.render')
}

// A fresh task id that no task on the board or in the inbox already uses.
async function newTaskId($: any): Promise<string> {
  const used = new Set([...(await read($, tasks)).map(t => t.id), ...(await read($, inbox)).map(i => i.id)])
  let id = ''
  do id = `t${Math.random().toString(36).slice(2, 8).padEnd(6, '0')}`
  while (used.has(id))
  return id
}

const taskBody = (id: string, who: Me, text: string) =>
  `[TASK ${id} host=${who.id} name="${who.name}"]\n${text}\n\nWhen you are finished, call the tool ${T_REPORT} with task_id "${id}" and a short result.`

// Opens a worker that starts on a task at once (no join, rename or assign round trip) and logs it on the board.
async function spawnWithTask($: any, who: Me, max: number | undefined, dir: string, text: string, opts: SpawnOpts): Promise<string | null> {
  const id = await newTaskId($)
  const failed = await spawnWorker($, who, max, dir, taskBody(id, who, text), { ...opts, raw: true })
  if (failed) return failed
  // The worker has no session id yet: the task is bound to whoever reports it first.
  const t: Task = { id, toId: '', toName: 'spawned', text, status: 'sent', at: await $.clock.now() }
  await update($, tasks, l => [...l, t].slice(-30))
  $.ui.invalidate('ui.render')
  return null
}

// Hands one task to one worker and logs it on the board.
async function assign($: any, who: Me, p: Peer, text: string): Promise<string | null> {
  const id = await newTaskId($)
  const body = taskBody(id, who, text)
  const failed = await deliver($, who, p, body)
  // A worker still on its random default name is renamed after its first task.
  if (!failed && /-[0-9a-f]{4}$/.test(p.name) && !(await $.store.get(`named:${p.id}`))) {
    const short = cleanName(text).split(' ').slice(0, 3).join('-').toLowerCase().replace(/[^a-z0-9-]/g, '').slice(0, 20)
    const names = new Set([...(await listPeers($, who.id)).filter(q => q.id !== p.id).map(q => q.name.toLowerCase()), who.name.toLowerCase()])
    let pickName = short
    for (let n = 2; names.has(pickName.toLowerCase()); n++) pickName = `${short}-${n === 2 ? p.id.slice(0, 2) : p.id.slice(0, 2) + n}`
    if (short) await renameWorker($, who, p, pickName)
  }
  const t: Task = { id, toId: p.id, toName: p.name, text, status: failed ? 'failed' : 'sent', at: await $.clock.now() }
  await update($, tasks, l => [...l.filter(x => x.status !== 'failed' || t.at - x.at < 600000), t].slice(-30))
  $.ui.invalidate('ui.render')
  return failed
}

// ---- session link ----
export const register: Register = (on, options) => {
  // Optional hard ceiling from the plugin options; unset means no ceiling.
  const ceiling = parseLimit(options.maxWorkers) ?? undefined
  const capFor = (limit?: number) => (limit !== undefined && ceiling !== undefined ? Math.min(limit, ceiling) : limit ?? ceiling)
  on('session.start', async ($, e, next) => {
    const id = await $.session.id()
    const cwd = await $.session.cwd()
    // A window started with LINK_NAME in its environment (the tmux grid does) keeps that name; a failed read just means the default.
    const envName = async (): Promise<string | undefined> => {
      try {
        const r = await $.process.run(['sh', '-c', 'printf %s "$LINK_NAME"'])
        const v = String(r.stdout ?? '').trim()
        return /^[A-Za-z0-9._-]{1,40}$/.test(v) ? v : undefined
      } catch {
        return undefined
      }
    }
    let name = options.name ? String(options.name) : ((await $.store.get(`name:${id}`)) as string | undefined) || (await envName()) || defaultName(cwd, id, await paneOf($))
    // /clear starts a new session id: carry the name and the host role over from the one it replaced.
    const carried = (e as { source?: string }).source === 'clear' ? await takeHandoff($, cwd) : null
    if (carried && !options.name) name = carried.name
    const who: Me = { id, name }
    await update($, me, () => who)
    await announce($, who, cwd)
    if (carried?.host) await setHost($, who, true, carried.fromId)
    startPaneTimer($, true)

    const refused: string[] = []
    for (const [name, description] of [
      ['sessions', 'List your other running Claude Code sessions'],
      ['tell', 'Message another session: /tell <name> <message>'],
      ['tellall', 'Message every other session: /tellall <message>'],
      ['link', 'Open the session link pane'],
      ['picker', 'Open the full-screen session picker, switch/resume a session (/picker <name|id>), or continue (/picker continue <cli>)'],
      ['host', 'Make this session the host that hands out work: /host or /host off'],
      ['assign', 'Host: give a task to a session: /assign <name|all> <task>'],
      ['spawn', 'Host: open a new Terminal window with a Claude session: /spawn [dir] [-- first task]'],
      ['board', 'Host: show the task board, or /board clear to empty the board and messages'],
      ['setname', 'Host: rename another session: /setname <session> <new name>'],
      ['run', 'Host: run a slash command in a worker: /run <session|all> /cost'],
    ]) {
      try {
        await $.command.register({ name, description })
      } catch (err) {
        refused.push(`/${name}`)
      }
    }
    if (refused.length) $.ui.toast(`ai-link: could not register ${refused.join(', ')} (name taken)`)
    try {
    await $.tool.register({
      name: 'assign',
      description: 'Host only. Give a task to a tmux AI worker session and carry on; its result comes back as a message. Only AI sessions in tmux are used when tmux is active unless include_non_tmux is true because the user explicitly asked. Use worker "all" for every worker, or "auto" for the least-loaded one.',
      inputSchema: {
        type: 'object',
        properties: {
          worker: { type: 'string', description: 'Worker session name, "auto" (least-loaded worker) or "all"' },
          task: { type: 'string', description: 'What the worker should do, self-contained' },
          include_non_tmux: { type: 'boolean', description: 'Default false: only AI sessions in tmux are used when tmux is active. Set true ONLY when the user explicitly asks to include non-tmux sessions.' },
        },
        required: ['worker', 'task'],
      },
    })
    await $.tool.register({
      name: 'report',
      description: 'Worker only. Send the result of a task the host assigned back to the host.',
      inputSchema: {
        type: 'object',
        properties: { task_id: { type: 'string' }, result: { type: 'string', description: 'Short result or summary' } },
        required: ['task_id', 'result'],
      },
    })
    await $.tool.register({
      name: 'rename',
      description: 'Host only. Rename another Claude Code session (a worker).',
      inputSchema: {
        type: 'object',
        properties: { worker: { type: 'string', description: 'Worker session name' }, name: { type: 'string', description: 'The new session name' } },
        required: ['worker', 'name'],
      },
    })
    await $.tool.register({
      name: 'command',
      description: `Host only. Run a slash command in a worker session, e.g. "/cost" or "/compact". Allowed: ${[...WORKER_COMMANDS].join(', ')}. Use worker "all" for every worker.`,
      inputSchema: {
        type: 'object',
        properties: { worker: { type: 'string', description: 'Worker session name, or "all"' }, command: { type: 'string', description: 'The slash command with its arguments, e.g. "/cost"' } },
        required: ['worker', 'command'],
      },
    })
    await $.tool.register({
      name: 'spawn',
      description: 'Host only. Open a loose non-tmux Terminal window running a Claude Code session as a worker. Tmux-only default: use tmux workers/panes first and only call spawn outside tmux when the user explicitly asks for a non-tmux window. Pass `task` to start it on that task at once (no join, rename or assign step; it reports with `report`). Choose the model by task difficulty: `difficulty` easy -> haiku, medium -> sonnet, hard -> opus; or pass `model` directly, which wins. Pass `limit` (a whole number) to cap how many workers this task may have at once. Reuse an idle worker with `assign` instead when one exists.',
      inputSchema: {
        type: 'object',
        properties: {
          dir: { type: 'string', description: 'Working directory (default: this session\'s)' },
          task: { type: 'string', description: 'A self-contained task (files it owns, done-when command). The worker starts on it and reports when done.' },
          prompt: { type: 'string', description: 'Plain first prompt, not a task (no silent mode, no report). Prefer `task`.' },
          model: { type: 'string', description: 'Model for this worker, e.g. haiku, sonnet, opus. Wins over difficulty. Default: the usual model.' },
          difficulty: { type: 'string', enum: ['easy', 'medium', 'hard'], description: 'easy -> haiku, medium -> sonnet, hard -> opus. Ignored when model is given.' },
          limit: { type: 'number', description: 'Most workers (running plus starting, in the target folder) this task may have at once. Set from what the person asked; omit for no limit.' },
          lean: { type: 'boolean', description: 'Default true: the worker starts without MCP servers or skill listings (much cheaper per call). Set false only if the task needs MCP tools or skills.' },
        },
      },
    })
    await $.tool.register({
      name: 'peers',
      description: 'List the other running AI sessions you can message (only tmux AI sessions when tmux is active, unless include_non_tmux is true because the user asked).',
      inputSchema: {
        type: 'object',
        properties: {
          include_non_tmux: { type: 'boolean', description: 'Default false: only AI sessions in tmux are used when tmux is active. Set true ONLY when the user explicitly asks to include non-tmux sessions.' },
        },
      },
    })
    } catch (err) {
      $.ui.toast('ai-link: could not register its tools')
    }
    return next(e)
  })

  on('command.run', { command: 'host' }, async ($, e) => {
    const who = await getMe($)
    if (!who) return { text: 'Session link is not ready yet.' }
    if (e.args.trim() === 'off') {
      await setHost($, who, false)
      return { text: 'No longer hosting.' }
    }
    await setHost($, who, true)
    const live = String(await $.session.id())
    const others = (await hostRecords($)).filter(h => h.id !== live).map(h => h.name)
    return { text: `${who.name} is a host${others.length ? ` (with ${others.join(', ')})` : ''}. Give work with /assign <session|all> <task>, or ask me to delegate.` }
  })

  on('command.run', { command: 'assign' }, async ($, e) => {
    const who = await getMe($)
    if (!who) return { text: 'Session link is not ready yet.' }
    if (!(await isHost($, who))) return { text: 'Run /host first to make this session the host.' }
    const [target, ...rest] = e.args.trim().split(/\s+/)
    const text = rest.join(' ')
    if (!target || !text) return { text: 'Usage: /assign <session name|auto|all> <task> (auto = the least-loaded worker)' }
    const list = await listPeers($, who.id)
    const chosen = target === 'all' ? await workersOnly($, list) : target === 'auto' ? await leastLoaded($, await workersOnly($, list)) : pick(list, target)
    if (chosen.length === 0) return { text: `No session matches "${target}". Try /sessions.` }
    if (target !== 'all' && chosen.length > 1) return { text: `"${target}" is ambiguous: ${chosen.map(p => p.name).join(', ')}` }
    const out: string[] = []
    for (const p of chosen) {
      const f = await assign($, who, p, text)
      out.push(f ? `✗ ${f}` : `→ ${p.name}`)
    }
    return { text: out.join('\n') }
  })

  on('command.run', { command: 'spawn' }, async ($, e) => {
    const who = await getMe($)
    if (!who) return { text: 'Session link is not ready yet.' }
    if (!(await isHost($, who))) return { text: 'Run /host first to make this session the host.' }
    const [head, ...tail] = e.args.split(/\s+--\s+/)
    // `--model <name>`, `--difficulty easy|medium|hard` and `--limit <n>` before the first `--` set the worker's model and this task's worker limit.
    const flag = (name: string) => new RegExp('(?:^|\\s)--' + name + '\\s+(\\S+)').exec(head)?.[1]
    const resolved = resolveModel(flag('model'), flag('difficulty'))
    const limit = parseLimit(flag('limit'))
    if (resolved.error) return { text: resolved.error }
    if (limit === null) return { text: 'invalid limit (use a whole number of 1 or more)' }
    const dir = head.replace(/(?:^|\s)--(?:model|difficulty|limit)\s+\S+/g, '').trim() || (await $.session.cwd()) || '.'
    const task = tail.join(' -- ').trim()
    const max = capFor(limit)
    const failed = task ? await spawnWithTask($, who, max, dir, task, { model: resolved.model }) : await spawnWorker($, who, max, dir, '', { model: resolved.model })
    return { text: failed ? `Could not open Terminal: ${failed}` : `Opened a Terminal window in ${dir}${task ? ', working on the task' : ''}.` }
  })

  on('command.run', { command: 'setname' }, async ($, e) => {
    const who = await getMe($)
    if (!who) return { text: 'Session link is not ready yet.' }
    if (!(await isHost($, who))) return { text: 'Run /host first to make this session the host.' }
    const [target, ...rest] = e.args.trim().split(/\s+/)
    const name = cleanName(rest.join(' '))
    if (!target || !name) return { text: 'Usage: /setname <session> <new name>' }
    const matches = pick(await listPeers($, who.id), target)
    if (matches.length === 0) return { text: `No session matches "${target}". Try /sessions.` }
    if (matches.length > 1) return { text: `"${target}" is ambiguous: ${matches.map(p => p.name).join(', ')}` }
    const failed = await renameWorker($, who, matches[0], name)
    return { text: failed ? `Not renamed. ${failed}` : `Asked ${matches[0].name} to rename itself to "${name}".` }
  })

  on('command.run', { command: 'run' }, async ($, e) => {
    const who = await getMe($)
    if (!who) return { text: 'Session link is not ready yet.' }
    if (!(await isHost($, who))) return { text: 'Run /host first to make this session the host.' }
    const [target, ...rest] = e.args.trim().split(/\s+/)
    const line = rest.join(' ')
    if (!target || !line) return { text: 'Usage: /run <session|all> /cost' }
    return { text: await runOnWorkers($, who, target, line) }
  })

  on('command.run', { command: 'board' }, async ($, e) => {
    if (e.args.trim() === 'clear') {
      const before = (await read($, tasks)).length
      await clearBoard($)
      await clearLog($)
      return { text: `Cleared ${before} task${before === 1 ? '' : 's'} and the messages.` }
    }
    const list = await read($, tasks)
    if (list.length === 0) return { text: 'No tasks yet.' }
    const icon = { sent: '…', done: '✓', failed: '✗' }
    const now = await $.clock.now()
    return {
      text: list
        .map(t => `${isStale(t, now) ? '⚠ stale' : icon[t.status]} ${t.id}  ${t.toName}: ${t.text.slice(0, 60)}${t.result ? `\n    ⇒ ${t.result.slice(0, 200)}` : ''}`)
        .join('\n'),
    }
  })

  // The tools the model calls.
  on('tool.call', { tool: T_PEERS }, async ($, e) => {
    const who = await getMe($)
    const input = (e as unknown as { include_non_tmux?: boolean }) || {}
    const all = await listPeers($, who ? who.id : '')
    const { list, hidden } = tmuxScopedPeers(all, await paneOf($), Boolean(input.include_non_tmux))
    const lines = list.map(p => `${p.name} (${base(p.cwd)})${p.pane ? ` [tmux:${p.pane}]` : ''}`)
    if (hidden > 0) lines.push(`(${hidden} non-tmux session(s) hidden; only tmux AIs are used unless the user asks — pass include_non_tmux: true if asked.)`)
    return { result: lines.length ? lines.join('\n') : 'No other sessions running.' }
  })

  on('tool.call', { tool: T_ASSIGN }, async ($, e) => {
    const who = await getMe($)
    if (!(await isHost($, who))) return { result: `This session is not a host (hosts: ${JSON.stringify(await hostRecord($))}). The person must run /host first.` }
    const input = e as unknown as { worker?: string; task?: string; include_non_tmux?: boolean }
    const worker = String(input.worker ?? '')
    const task = String(input.task ?? '')
    if (!worker || !task) return { result: 'Both worker and task are required.' }
    const includeNonTmux = Boolean(input.include_non_tmux)
    const all = await listPeers($, who.id)
    const { list } = tmuxScopedPeers(all, await paneOf($), includeNonTmux)
    const chosen = worker === 'all' ? await workersOnly($, list) : worker === 'auto' ? await leastLoaded($, await workersOnly($, list)) : pick(list, worker)
    if (chosen.length === 0) {
      if (worker !== 'all' && worker !== 'auto' && !includeNonTmux) {
        const nonTmux = pick(all, worker)
        if (nonTmux.length > 0) return { result: `"${nonTmux[0].name}" is outside tmux. Only AI sessions in tmux are used unless the user explicitly asks (pass include_non_tmux: true).` }
      }
      return { result: `No session matches "${worker}".` }
    }
    if (worker !== 'all' && chosen.length > 1) return { result: `"${worker}" is ambiguous: ${chosen.map(p => p.name).join(', ')}` }
    const out: string[] = []
    for (const p of chosen) {
      const f = await assign($, who, p, task)
      out.push(f ? `failed: ${f}` : `sent to ${p.name}`)
    }
    return { result: out.join('\n') }
  })

  on('tool.call', { tool: T_SPAWN }, async ($, e) => {
    const who = await getMe($)
    if (!who || !(await isHost($, who))) return { result: `This session is not a host (hosts: ${JSON.stringify(await hostRecord($))}). The person must run /host first.` }
    const input = e as unknown as { dir?: string; prompt?: string; task?: string; model?: string; difficulty?: string; limit?: number | string; lean?: boolean | string }
    const dir = String(input.dir ?? '').trim() || (await $.session.cwd()) || '.'
    const task = String(input.task ?? '').trim()
    const resolved = resolveModel(String(input.model ?? '').trim() || undefined, String(input.difficulty ?? '').trim() || undefined)
    const limit = parseLimit(input.limit)
    if (resolved.error) return { result: resolved.error }
    if (limit === null) return { result: 'invalid limit (use a whole number of 1 or more)' }
    const opts: SpawnOpts = { model: resolved.model, lean: !(input.lean === false || input.lean === 'false') }
    const max = capFor(limit)
    const failed = task
      ? await spawnWithTask($, who, max, dir, task, opts)
      : await spawnWorker($, who, max, dir, String(input.prompt ?? '').trim(), opts)
    return { result: failed ? `Could not open Terminal: ${failed}` : task ? `Opened a worker in ${dir}${opts.model ? ` on ${opts.model}` : ''} already working on the task; its result arrives as a message.` : `Opened a Terminal window in ${dir}. It will appear in peers once it starts.` }
  })

  on('tool.call', { tool: T_COMMAND }, async ($, e) => {
    const who = await getMe($)
    if (!who || !(await isHost($, who))) return { result: 'This session is not a host. The person must run /host first.' }
    const input = e as unknown as { worker?: string; command?: string }
    const worker = String(input.worker ?? '')
    const line = String(input.command ?? '')
    if (!worker || !line) return { result: 'Both worker and command are required.' }
    return { result: await runOnWorkers($, who, worker, line) }
  })

  on('tool.call', { tool: T_RENAME }, async ($, e) => {
    const who = await getMe($)
    if (!who || !(await isHost($, who))) return { result: `This session is not a host (hosts: ${JSON.stringify(await hostRecord($))}). The person must run /host first.` }
    const input = e as unknown as { worker?: string; name?: string }
    const worker = String(input.worker ?? '')
    const name = cleanName(String(input.name ?? ''))
    if (!worker || !name) return { result: 'Both worker and name are required.' }
    const matches = pick(await listPeers($, who.id), worker)
    if (matches.length !== 1) return { result: matches.length ? `"${worker}" is ambiguous.` : `No session matches "${worker}".` }
    const failed = await renameWorker($, who, matches[0], name)
    return { result: failed ? `Not renamed: ${failed}` : `Asked ${matches[0].name} to rename itself to "${name}".` }
  })

  on('tool.call', { tool: T_REPORT }, async ($, e) => {
    const who = await getMe($)
    const input = e as unknown as { task_id?: string; result?: string }
    const id = String(input.task_id ?? '')
    const found = (await read($, inbox)).find(i => i.id === id)
    if (!who || !found) return { result: `No task ${id} was assigned to this session.` }
    // A second report for the same task (even one fired in the same batch) is not sent again.
    if (reporting.has(id)) return { result: REPORT_DONE }
    reporting.add(id)
    const r = await $.session.send({
      to: { sessionId: found.hostId },
      text: `[RESULT ${id} from="${who.name}"]\n${String(input.result ?? '')}`,
    })
    // The task is done: drop it so the worker goes back to normal once nothing is left.
    if (r.isDelivered) {
      // Stay quiet until the person next types here: a stop hook's feedback can arrive after the report.
      await $.store.set(`quiet:${await $.session.id()}`, true)
      await update($, inbox, l => l.filter(i => i.id !== id))
      $.ui.invalidate('ui.render')
    }
    if (!r.isDelivered) reporting.delete(id) // a failed send may be retried
    return { result: r.isDelivered ? REPORT_DONE : `Could not reach the host: ${r.reason}` }
  })

  on('command.run', { command: 'link' }, async $ => {
    await $.ui.open({ id: PANE, title: 'Sessions' })
    return { text: 'Session pane opened.' }
  })

  on('command.run', { command: 'picker' }, async ($, e) => {
    const cwd = (await $.session.cwd()) || '.'
    const raw = String(e?.args || '').trim()
    const tokens = raw ? raw.split(/\s+/) : []
    const extra: string[] = []
    if (tokens.length > 0) {
      const first = tokens[0].toLowerCase()
      if (first === 'list') {
        extra.push('--list', ...tokens.slice(1))
      } else if (first === 'continue' && tokens[1]) {
        extra.push('--continue', tokens[1], ...tokens.slice(2))
      } else if (first === 'tmux') {
        extra.push('--tmux', ...tokens.slice(1))
      } else if (first.startsWith('-')) {
        extra.push(...tokens)
      } else {
        extra.push('--focus', raw)
      }
    }
    const script = [
      'cwd="$1"; shift',
      'for p in "$HOME/.claude/mods/ai-link/link-bridge/picker.sh" "$HOME/Projects/ai-link/link-bridge/picker.sh" "$HOME/Desktop/Projects/ai-link/link-bridge/picker.sh"; do',
      '  if [ -x "$p" ]; then "$p" -d "$cwd" "$@"; exit $?; fi',
      'done',
      'echo "picker.sh not found" >&2; exit 1',
    ].join('\n')
    try {
      const r = await $.process.run(['sh', '-c', script, 'sh', cwd, ...extra])
      return { text: r.exitCode === 0 ? String(r.stdout).trim() || 'Opened AI Link session picker.' : `Could not run picker: ${String(r.stderr).trim() || 'picker.sh not found'}` }
    } catch (err) {
      return { text: `Could not run picker: ${String(err)}` }
    }
  })

  on('command.run', { command: 'sessions' }, async $ => {
    const who = await getMe($)
    const list = await listPeers($, who ? who.id : '')
    const now = await $.clock.now()
    if (list.length === 0) return { text: 'No other sessions found. Start Claude Code in another terminal with this mod loaded.' }
    return { text: list.map(p => `${p.name}  ${base(p.cwd)}  ${ago(now - p.seen)}  (${p.id.slice(0, 8)})`).join('\n') }
  })

  on('command.run', { command: 'tell' }, async ($, e) => {
    const who = await getMe($)
    if (!who) return { text: 'Session link is not ready yet.' }
    const [target, ...rest] = e.args.trim().split(/\s+/)
    const text = rest.join(' ')
    if (!target || !text) return { text: 'Usage: /tell <session name or id> <message>' }
    const matches = pick(await listPeers($, who.id), target)
    if (matches.length === 0) return { text: `No session matches "${target}". Try /sessions.` }
    if (matches.length > 1) return { text: `"${target}" is ambiguous: ${matches.map(p => p.name).join(', ')}` }
    const failed = await deliver($, who, matches[0], text)
    return { text: failed ? `Not delivered. ${failed}` : `Sent to ${matches[0].name}.` }
  })

  on('command.run', { command: 'tellall' }, async ($, e) => {
    const who = await getMe($)
    if (!who) return { text: 'Session link is not ready yet.' }
    const text = e.args.trim()
    if (!text) return { text: 'Usage: /tellall <message>' }
    const list = await listPeers($, who.id)
    if (list.length === 0) return { text: 'No other sessions to tell.' }
    const failures: string[] = []
    for (const p of list) {
      const f = await deliver($, who, p, text)
      if (f) failures.push(f)
    }
    return { text: `Sent to ${list.length - failures.length}/${list.length} sessions.${failures.length ? '\n' + failures.join('\n') : ''}` }
  })

  // Multi-window: while this session holds a host task, the model only does the work and reports.
  on('prompt.compose', async ($, e, next) => {
    const r = await next(e)
    try {
      const quiet = Boolean(await $.store.get(`quiet:${await $.session.id()}`))
      if (await isHost($, await getMe($))) return { sections: [...r.sections, { id: 'ai-link:host-workflow', scope: 'session' as const, text: HOST_WORKFLOW }] }
      if ((await read($, inbox)).length === 0 && !quiet) return r
    } catch {
      return r
    }
    return {
      sections: [
        ...r.sections,
        {
          id: 'ai-link:silent-worker',
          scope: 'session' as const,
          text: `You are a worker in a multi-window setup and a host session has given you a task. Do only that task. Write no chat text between tool calls and no summary or thanks at the end: your only output is tool calls. Do not ask the user questions or offer next steps. When the work is done, call ${T_REPORT} once with the task_id and a short result (one or two sentences), then stop. Hook feedback that arrives after your report (a stop hook, a design or lint finding) is not a reason to write text: act on it with tool calls only, or ignore it, and never explain, triage or summarise it in chat. Put ctx ~NNk (your best estimate of your context size) in the report and add NEEDS COMPACT at about 100k or more. Read files in parts (grep first, then offset and limit), do not re-read what you just edited, and edit only the files your task names. Never write a closing line such as "Task X is done", "Nothing is left to do", "Idle" or a restatement of your report: the report call already said it. If the harness forces you to write something after the report, write exactly one period (.) and nothing else. This holds until the person next types in this session.`,
        },
      ],
    }
  })

  // A prompt the person types ends a worker's quiet spell.
  on('prompt.submit', async ($, e, next) => {
    await startTurn($)
    // A task a host put in this window's first prompt (spawn with a task) is taken like one received, and keeps the worker silent.
    try {
      const task = TASK_RE.exec(String((e as { text?: string }).text ?? ''))
      const h = task ? await hostById($, task[2]) : null
      if (task && h) {
        const item: Inbox = { id: task[1], hostId: task[2], hostName: task[3], text: task[4].split('\n\nWhen you are finished')[0] }
        await update($, inbox, l => (l.some(i => i.id === item.id) ? l : [...l, item].slice(-30)))
        await remember($, { at: await $.clock.now(), dir: 'in', who: `task ${item.id}`, text: item.text.slice(0, 300) })
        return next(e)
      }
    } catch {
      // never block a prompt over bookkeeping
    }
    if ((e as { origin?: { kind?: string } }).origin?.kind === 'composer') {
      try {
        await $.store.delete(`quiet:${await $.session.id()}`)
      } catch {
        // the store is best effort
      }
    }
    return next(e)
  })

  // Loading the multi-window skill turns ai-link on: this session becomes the host and the model is told which tools to load. It never takes over from a worker that holds a task or from a host that is still running.
  on('skill.prompt', { skill: 'multi-window' }, multiWindowHook)
  on('skill.prompt', { skill: 'ai-link:multi-window' }, multiWindowHook)

  // Record what other sessions say to this one; the model still reads it as usual.
  on('session.receive', async ($, e, next) => {
    if (e.origin.kind === 'peer' || e.origin.kind === 'peer-send-message') {
      try {
        const now = await $.clock.now()
        const task = TASK_RE.exec(e.text)
        const result = RESULT_RE.exec(e.text)
        const rename = RENAME_RE.exec(e.text)
        const cmd = COMMAND_RE.exec(e.text)
        if (task) {
          // A task is only taken from the session registered as the host.
          const h = await hostById($, task[2])
          if (h) {
            const item: Inbox = { id: task[1], hostId: task[2], hostName: task[3], text: task[4].split('\n\nWhen you are finished')[0] }
            await update($, inbox, l => [...l, item].slice(-30))
            await remember($, { at: now, dir: 'in', who: `task ${item.id}`, text: item.text.slice(0, 300) })
            await notify($, `Task ${item.id} from ${item.hostName}`)
            if (options.autoRun === true) {
              void $.prompt
                .submit({ text: `Task ${item.id} from host "${item.hostName}": ${item.text}\nWhen finished, call ${T_REPORT} with task_id "${item.id}" and a short result.` })
                .catch(() => {})
            }
          }
        } else if (cmd) {
          // A command is only taken from the session registered as the host, and only from the allowlist.
          const h = await hostById($, cmd[1])
          const parsed = parseWorkerCommand(cmd[2])
          if (h && parsed && DESTRUCTIVE_COMMANDS.has(parsed.command) && (await read($, inbox)).length > 0) {
            await remember($, { at: now, dir: 'in', who: h.name, text: `refused /${parsed.command}: an unfinished task is still open` })
            $.ui.toast(`Refused /${parsed.command} from ${h.name}: finish the open task first`)
            return { consumed: 'command refused' }
          }
          if (h && parsed) {
            await $.command.run({ command: parsed.command, args: parsed.args })
            await remember($, { at: now, dir: 'in', who: h.name, text: `ran /${parsed.command} ${parsed.args}`.trim() })
            $.ui.toast(`${h.name} ran /${parsed.command} ${parsed.args}`.trim())
            return { consumed: 'command applied' }
          }
        } else if (rename) {
          // A rename is only taken from the session registered as the host.
          const h = await hostById($, rename[1])
          const name = cleanName(rename[2])
          const who = await getMe($)
          if (h && name && who) {
            await $.command.run({ command: 'rename', args: name })
            await labelPane($, name)
            const renamed: Me = { id: who.id, name }
            await $.store.set(`name:${who.id}`, renamed.name)
            await update($, me, () => renamed)
            await announce($, renamed, await $.session.cwd())
            await remember($, { at: now, dir: 'in', who: h.name, text: `renamed this session to "${name}"` })
            $.ui.toast(`${h.name} renamed this session to "${name}"`)
            // The rename is handled here: the model never reads it, so the worker does not answer it.
            return { consumed: 'rename applied' }
          }
        } else if (result) {
          const id = result[1]
          const found = (await read($, tasks)).find(t => t.id === id)
          // Only the worker the task went to may finish it; anyone else's result is logged and ignored.
          let peer = found ? ((await $.store.get(`peer:${found.toId}`)) as Peer | undefined) : undefined
          // A task spawned with its worker has no owner yet: the first session that reports it becomes the owner.
          if (found && !found.toId) {
            const sender = (await listPeers($, (await getMe($))?.id ?? '')).find(q => q.name === result[2])
            if (sender) {
              found.toId = sender.id
              found.toName = sender.name
              peer = sender
            }
          }
          const fromOwner = !!found && !!found.toId && (result[2] === found.toName || result[2] === peer?.name)
          if (found && !fromOwner) {
            await remember($, { at: now, dir: 'in', who: `${result[2]} ✗ ignored ${id}`, text: result[3].slice(0, 300) })
          } else if (found) {
            await update($, tasks, l => l.filter(t => t.id !== id)) // finished tasks clear themselves; the result still lands in the log
            await $.store.set(`done:${found.toId}`, (((await $.store.get(`done:${found.toId}`)) as number | undefined) ?? 0) + 1)
            await remember($, { at: now, dir: 'in', who: `${result[2]} ✓ ${id} (${Math.round((now - found.at) / 1000)}s)`, text: result[3].slice(0, 300) })
            const open = ((await read($, tasks)) as Task[]).filter(t => t.status === 'sent' && !isStale(t, now))
            const cli = cliOfName(result[2])
            if (reportFailed(result[3])) await notify($, `${result[2]} reported ${id} failed or blocked`, cli)
            else if (needsCompact(result[3])) await notify($, `${result[2]} finished ${id} and needs /compact`, cli)
            else if (!open.length) await notify($, `${result[2]} finished ${id}: all tasks done`, cli)
            else $.ui.toast(`${result[2]} finished ${id}`)
          }
        } else {
          await remember($, { at: now, dir: 'in', who: 'peer', text: e.text.slice(0, 300) })
          const from = /^\[from session "([^"]+)"\]\s*([\s\S]*)/.exec(e.text)
          if (from) await notify($, `${from[1]}: ${from[2].replace(/\s+/g, ' ').slice(0, 80)}`, cliOfName(from[1]))
        }
      } catch {
        // logging must never block delivery
      }
    }
    return next(e)
  })

  // /rename carries the new name as its argument: follow it at once, unless the option fixes one.
  on('command.run', { command: 'rename' }, async ($, e, next) => {
    const r = await next(e)
    try {
      const who = await getMe($)
      const t = e.args.trim()
      if (t) await labelPane($, t)
      if (who && t && !options.name && who.name !== t) {
        const renamed: Me = { id: who.id, name: t }
        await $.store.set(`name:${who.id}`, renamed.name)
        await update($, me, () => renamed)
        await announce($, renamed, await $.session.cwd())
        $.ui.invalidate('ui.render')
      }
    } catch {
      // the name is cosmetic; never block /rename over it
    }
    return r
  })

  // Follow the name set with /rename, unless the option fixes one.
  on('classic.UserPromptSubmit', async ($, e, next) => {
    await startTurn($)
    try {
      const who = await getMe($)
      const t = e.session_title ? String(e.session_title) : ''
      if (who && t && !options.name && who.name !== t) {
        const renamed: Me = { id: who.id, name: t }
        await $.store.set(`name:${who.id}`, renamed.name)
        await update($, me, () => renamed)
        await announce($, renamed, await $.session.cwd())
        $.ui.invalidate('ui.render')
      }
    } catch {
      // the name is cosmetic; never block a prompt over it
    }
    return next(e)
  })

  // A new agent shows in the pane's AGENTS section at once.
  on('agent.spawn', async ($, e, next) => {
    const r = await next(e)
    $.ui.invalidate('ui.render')
    return r
  })

  // An agent that ends leaves the pane's AGENTS section at once.
  on('classic.SubagentStop', async ($, e, next) => {
    const r = await next(e)
    $.ui.invalidate('ui.render')
    return r
  })

  // Keep this session's listing fresh while it is in use.
  on('turn.complete', async ($, e, next) => {
    $.ui.invalidate('ui.render')
    try {
      const who = await getMe($)
      if (who) await announce($, who, await $.session.cwd())
      await watchBoard($)
      const started = turnStartedAt
      turnStartedAt = 0
      const took = started ? (await $.clock.now()) - started : 0
      // Only the host announces its own long turns; other sessions stayed noisy ("random Claude finished").
      if (took >= TURN_NOTIFY_MS && who && (await isHost($, who))) await notify($, `${who.name} finished (${Math.round(took / 1000)}s)`)
    } catch {
      // a failed heartbeat must never affect the turn
    }
    return next(e)
  })

  on('session.end', async ($, e, next) => {
    try {
      paneTimer?.cancel()
      paneTimer = null
    } catch {
      // already stopped
    }
    try {
      const who = await getMe($)
      if (who) {
        // Leave a note so a /clear successor in this folder can pick up the name and the host role.
        const host = await isHost($, who)
        await $.store.set('handoff', { fromId: who.id, name: who.name, cwd: await $.session.cwd(), host, at: await $.clock.now() })
        await $.store.delete(`peer:${who.id}`)
      }
    } catch {
      // leaving quietly
    }
    return next(e)
  })

  on('ui.render', { component: 'Pane', requestId: PANE }, async ($, e) => {
    const { Box, Text, Button, Input, Select } = $.ui.resolve(e)
    const who = await getMe($)
    const msgs = await read($, log)
    const myRole: Role = (await isHost($, who)) ? 'host' : 'solo'
    const board = await read($, tasks)
    const waiting = await read($, inbox)
    const pickedId = await read($, target)
    let list: Peer[] = []
    let now = 0
    try {
      now = await $.clock.now()
      list = await listPeers($, who ? who.id : '')
    } catch (err) {
      return <Text color="red">ai-link error: {String(err)}</Text>
    }
    // This session's own subagents and teammates; a failed read leaves the section empty.
    let agents: AgentInfo[] = []
    try {
      // An agent that has ended is gone from the pane, not left behind with a View button.
      agents = (await $.agent.list()).filter(a => a.status !== 'completed' && a.status !== 'failed' && a.status !== 'killed')
    } catch {
      agents = []
    }
    const viewed = e.props.view?.agentId
    startPaneTimer($) // a hot reload does not rerun session.start, so the first draw starts the redraw timer
    const groups = cliGroups(list, await bridgePeers($, now))
    // Every row with a terminal can be switched to: Claude windows by their recorded tty, other CLIs by the window found for them.
    const switchable = groups.flatMap(g => g.items.filter(i => i.tty).map(i => ({ ...i, cli: g.cli })))
    const hotkeyByKey = new Map(switchable.slice(0, 9).map((i, idx) => [`${i.cli}:${i.key}`, String(idx + 1)]))

    return (
      <Box flexDirection="row" paddingX={1}>
        <Box flexDirection="column" marginRight={2}>
          <Text bold color="cyan">SESSION PICKER</Text>
          <Text bold>AGENTS</Text>
          {groups.map(g => (
            <Box key={`cli-${g.cli}`} flexDirection="column" marginBottom={1}>
              <Text>
                <Text bold color={g.cli === 'claude' ? 'cyan' : g.cli === 'codex' ? 'green' : 'magenta'}>{g.cli}</Text>
                <Text dimColor>{g.items.length === 0 ? ' none' : ` ${g.items.length}`}</Text>
              </Text>
              {g.items.map(i => {
                const hk = hotkeyByKey.get(`${g.cli}:${i.key}`)
                return (
                  <Box key={`cli-${g.cli}-${i.key}`} flexDirection="column">
                    <Text wrap="truncate">
                      <Text color="green">● </Text>
                      <Text bold>{i.name}</Text>
                      <Text dimColor>{` ${i.cwd ? base(i.cwd) + ' ' : ''}${i.seen !== null ? ago(now - i.seen) : ''}`}</Text>
                    </Text>
                    {i.tty ? (
                      <Button
                        key={`go-${g.cli}-${i.key}`}
                        label={`Switch to ${i.name}`}
                        hotkey={hk}
                        onPress={async () => {
                          const f = await focusTty($, i.tty)
                          if (f) $.ui.toast(`Could not switch: ${f}`)
                        }}
                      />
                    ) : null}
                  </Box>
                )
              })}
            </Box>
          ))}
          <Button
            key="open-sidebar"
            label="Session picker"
            onPress={async () => {
              const cwd = (await $.session.cwd()) || '.'
              const script = 'for p in "$HOME/.claude/mods/ai-link/link-bridge/picker.sh" "$HOME/Projects/ai-link/link-bridge/picker.sh" "$HOME/Desktop/Projects/ai-link/link-bridge/picker.sh"; do if [ -x "$p" ]; then "$p" -d "$1"; exit $?; fi; done; exit 1'
              const r = await $.process.run(['sh', '-c', script, 'sh', cwd])
              if (r.exitCode !== 0) $.ui.toast('Could not open session picker')
            }}
          />
        </Box>

        <Box flexDirection="column" flexGrow={1}>
          <Text bold color="cyan">{who ? who.name : '…'}</Text>
          <Text>
            <Text dimColor>{who ? who.id.slice(0, 8) : ''} </Text>
            <Text bold color={myRole === 'host' ? 'yellow' : 'green'}>{myRole === 'host' ? '★ HOST' : 'worker'}</Text>
          </Text>
          <Text> </Text>

          <Text bold>OTHER SESSIONS</Text>
          {list.length === 0 ? <Text dimColor>none running</Text> : null}
          {list.map(p => {
            // Only the host knows what it handed out, so only it can say who is working.
            const open = myRole === 'host' ? board.filter(t => t.toId === p.id && t.status === 'sent' && !isStale(t, now)).slice(-1)[0] : undefined
            return (
              <Box key={p.id} flexDirection="column">
                <Text>
                  <Text color={open ? 'yellow' : 'green'}>● </Text>
                  <Text bold>{p.name}</Text>
                  <Text dimColor> {ago(now - p.seen)}</Text>
                </Text>
                {myRole === 'host' ? (
                  <Text key={`state-${p.id}`} wrap="truncate" color={open ? 'yellow' : undefined} dimColor={!open}>
                    {open ? `  working · ${open.text.slice(0, 24)}` : '  idle'}
                  </Text>
                ) : null}
              </Box>
            )
          })}
          <Text> </Text>

          {myRole === 'host' ? (
            <Box flexDirection="column" marginBottom={1}>
              <Text bold>TASKS</Text>
              {board.length === 0 ? <Text dimColor>none yet · /assign name task</Text> : null}
              {board.length ? <Button key="clear" label="Clear board" onPress={() => clearBoard($)} /> : null}
              {board.slice(-4).map(t => (
                <Text key={t.id} wrap="truncate">
                  <Text color={t.status === 'failed' ? 'red' : 'yellow'}>{t.status === 'failed' ? '✗ ' : isStale(t, now) ? '⚠ stale ' : '… '}</Text>
                  <Text bold>{t.toName.slice(0, 14)} </Text>
                  <Text dimColor>{t.text.slice(0, 28)}</Text>
                </Text>
              ))}
            </Box>
          ) : waiting.length ? (
            <Box flexDirection="column" marginBottom={1}>
              <Text bold>FROM THE HOST</Text>
              {waiting.slice(-4).map(i => (
                <Text key={i.id} wrap="truncate">
                  <Text color="yellow">● </Text>
                  <Text bold>{i.id} </Text>
                  <Text dimColor>{i.text}</Text>
                </Text>
              ))}
            </Box>
          ) : null}

          <Box flexDirection="column" marginBottom={1}>
            <Text bold>PROMPT A WORKER</Text>
            {list.length === 0 ? (
              <Text dimColor>no other sessions yet</Text>
            ) : (
              <Box flexDirection="column">
                <Select
                  key="target"
                  label="to "
                  value={pickedId}
                  options={[{ value: 'all', label: 'all workers' }, ...list.map(p => ({ value: p.id, label: p.name }))]}
                  onSelect={v => update($, target, () => v)}
                />
                <Input
                  key="prompt"
                  placeholder="type a task, Enter to send"
                  submitLabel="send"
                  onSubmit={async text => {
                    const task = text.trim()
                    if (!task || !who) return
                    if (myRole !== 'host') await setHost($, who, true)
                    const chosen = pickedId === 'all' ? await workersOnly($, list) : list.filter(p => p.id === pickedId)
                    let ok = 0
                    for (const p of chosen) if (!(await assign($, who, p, task))) ok += 1
                    $.ui.toast(ok ? `Sent to ${ok} session${ok === 1 ? '' : 's'}` : 'Nothing was delivered')
                  }}
                />
              </Box>
            )}
          </Box>

          <Text bold>MESSAGES</Text>
          {msgs.length ? <Button key="clear-msgs" label="Clear messages" onPress={() => clearLog($)} /> : null}
          {msgs.length === 0 ? <Text dimColor>nothing yet</Text> : null}
          {msgs.slice(-8).map((m, i) => (
            <Text key={`${m.at}-${i}`} wrap="truncate">
              <Text color={m.dir === 'in' ? 'yellow' : 'cyan'}>{m.dir === 'in' ? '← ' : '→ '}</Text>
              <Text bold>{m.who} </Text>
              <Text dimColor>{m.text}</Text>
            </Text>
          ))}
          <Text> </Text>
          <Box>
            <Button key="refresh" label="Refresh" hotkey="r" onPress={() => $.ui.invalidate('ui.render')} />
            <Text> </Text>
            <Button
              key="host"
              label={myRole === 'host' ? 'Stop hosting' : 'Become host'}
              onPress={() => (who ? setHost($, who, myRole !== 'host') : undefined)}
            />
          </Box>
          <Text> </Text>
          <Text dimColor>subagents</Text>
          {agents.length === 0 ? <Text dimColor>none in this session</Text> : null}
          {viewed ? <Button key="agent-main" label="← Back to main" onPress={() => $.ui.view({})} /> : null}
          {agents.map(a => {
            const live = a.status === 'running' || a.status === 'pending' || a.status === 'waiting'
            return (
              <Box key={a.id} flexDirection="column">
                <Text wrap="truncate">
                  <Text color={live ? 'yellow' : 'green'}>{a.id === viewed ? '▶ ' : '● '}</Text>
                  <Text bold>{(a.name ?? a.type).slice(0, 16)} </Text>
                  <Text dimColor>{a.status}</Text>
                </Text>
                <Text key={`desc-${a.id}`} wrap="truncate" dimColor>{`  ${a.description}`.slice(0, 36)}</Text>
                {a.id === viewed ? null : (
                  <Button key={`view-${a.id}`} label={`View ${a.name ?? a.type}`} onPress={() => $.ui.view({ agentId: a.id })} />
                )}
              </Box>
            )
          })}
        </Box>
      </Box>
    )
  })

}
