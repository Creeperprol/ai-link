#!/usr/bin/env node
// Manage AI Link team panes. All user supplied values are validated before becoming CLI args.
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { execFileSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'
import { detectModel } from './model.mjs'
import { setTimeout as delay } from 'node:timers/promises'

const HERE = path.dirname(fileURLToPath(import.meta.url))
const HOME = os.homedir()
const run = (bin, args, opts = {}) => execFileSync(bin, args, { encoding: 'utf8', ...opts }).trim()
const safe = (s, label) => {
  s = String(s || '')
  if (!/^[A-Za-z0-9._-]{1,40}$/.test(s)) throw new Error(`invalid ${label}`)
  return s
}
const arg = (argv, name, fallback = '') => {
  const i = argv.indexOf(name)
  return i < 0 ? fallback : argv[i + 1] || ''
}
const cliOf = cmd => {
  const m = cmd.match(/(?:^|\s)(?:LINK_CLI=(claude|codex|agy)\s+)?(?:env\s+-u[^\n]*?\s)?(?:COLORTERM=\S+\s+)?(?:claude|codex|agy)(?:\s|$)/)
  return m?.[1] || cmd.match(/(?:^|\s)(claude|codex|agy)(?:\s|$)/)?.[1] || ''
}
// tmux prints #{pane_start_command} wrapped in double quotes with \" and \\ escaped; undo that so it can be re-run.
const unquoteStart = cmd => /^".*"$/s.test(cmd) ? cmd.slice(1, -1).replace(/\\(["\\$])/g, '$1') : cmd
// The live link info for a pane (what link_peers shows), from ~/.ai-link/peers/*.json.
let peerMapCache = null
function peerMap() {
  const out = {}
  try {
    const dir = path.join(HOME, '.ai-link', 'peers')
    for (const f of fs.readdirSync(dir)) {
      if (!f.endsWith('.json')) continue
      try { const p = JSON.parse(fs.readFileSync(path.join(dir, f), 'utf8')); if (p.pane && (!out[p.pane] || p.seen > out[p.pane].seen)) out[p.pane] = p } catch {}
    }
  } catch {}
  return out
}
const nameOf = (cmd, title) => cmd.match(/LINK_NAME=\\?"?([A-Za-z0-9._-]+)/)?.[1] || title || ''
const modelFlag = cmd => cmd.match(/(?:--model|-m)(?:\s+|=)([A-Za-z0-9._:-]+)/)?.[1] || ''
const roleOf = (title, host) => host ? 'host' : title === 'radar' ? 'radar' : title === 'room' ? 'room' : 'worker'

function tmuxPanes(session, exec = run) {
  const peers = peerMapCache ||= peerMap()
  const sess = String(session || '').split(':')[0]
  return exec('tmux', ['list-panes', '-t', session, '-F', '#{pane_id}\t#{pane_title}\t#{pane_start_command}\t#{pane_pid}\t#{@link_role}\t#{@link_host}\t#{pane_current_command}\t#{pane_current_path}'])
    .split('\n').filter(Boolean).map(line => {
      const [pane, title = '', rawCommand = '', pid = '', linkRole = '', linkHost = '', currentCmd = '', currentPath = ''] = line.split('\t')
      const command = unquoteStart(rawCommand)
      const peer = peers[pane]
      // Claude rewrites its pane title, so the host is marked by a pane option (@link_role host) as well.
      const host = title === 'host' || linkRole === 'host' || linkHost === pane || nameOf(command, '') === 'host'
      const cli = cliOf(command) || peer?.cli || cliOf(currentCmd)
      const cwd = peer?.cwd || currentPath || ''
      return { pane, name: (host && 'host') || peer?.name || nameOf(command, title), cli, model: modelFlag(command), role: roleOf(title, host), session: sess, window: String(session || ''), cwd, pid: Number(pid), command }
    })
}

function allTmuxPanes(exec = run) {
  const lines = exec('tmux', ['list-panes', '-a', '-F', '#{session_name}:#{window_index}\t#{pane_id}\t#{pane_title}\t#{pane_start_command}\t#{pane_pid}\t#{@link_role}\t#{@link_host}\t#{pane_current_command}\t#{pane_current_path}']).split('\n').filter(Boolean)
  const peers = peerMapCache ||= peerMap()
  return lines.map(line => {
    const [window, pane, title = '', rawCommand = '', pid = '', linkRole = '', linkHost = '', currentCmd = '', currentPath = ''] = line.split('\t')
    const command = unquoteStart(rawCommand)
    const peer = peers[pane]
    const host = title === 'host' || linkRole === 'host' || linkHost === pane || nameOf(command, '') === 'host'
    const cli = cliOf(command) || peer?.cli || cliOf(currentCmd)
    const cwd = peer?.cwd || currentPath || ''
    const session = String(window || '').split(':')[0]
    return { window, session, cwd, pane, name: (host && 'host') || peer?.name || nameOf(command, title), cli, model: modelFlag(command), role: roleOf(title, host), pid: Number(pid), command }
  })
}

function paneRow(pane, exec = run) {
  if (!/^%\d+$/.test(String(pane || ''))) return null
  let win = ''
  try { win = exec('tmux', ['display-message', '-p', '-t', pane, '#{session_name}:#{window_index}']) } catch { return null }
  return tmuxPanes(win, exec).find(p => p.pane === pane) || null
}

function sessions(exec = run) {
  return exec('tmux', ['list-sessions', '-F', '#{session_name}']).split('\n').filter(Boolean)
}
function chooseSession(requested, exec = run) {
  if (requested) return requested
  const all = sessions(exec)
  for (const s of all) {
    try {
      const marked = exec('tmux', ['show-options', '-wqv', '-t', `${s}:0`, '@link_host'])
      const panes = tmuxPanes(`${s}:0`, exec)
      if (marked || panes.some(p => p.role === 'host')) return `${s}:0`
    } catch {}
  }
  if (!all.length) throw new Error('no tmux sessions')
  return `${all[0]}:0`
}

function startCommand(cli, model, name, dir, account = '') {
  const acct = account && account !== 'main' && account !== 'default' ? safe(account, 'account') : ''
  if (acct) {
    const safeDir = String(dir).replace(/'/g, `'\\''`)
    if (cli === 'claude') return `zsh -ic 'LINK_CLI=claude LINK_NAME=${name} claude ${acct}${model ? ` --model ${model}` : ''}'`
    if (cli === 'codex') return `zsh -ic 'LINK_CLI=codex LINK_NAME=${name} codex ${acct} --dangerously-bypass-approvals-and-sandbox -C '"'"'${safeDir}'"'"' -c "mcp_servers.link.env.LINK_PANE=\\"$TMUX_PANE\\""${model ? ` -m ${model}` : ''}'`
    return `zsh -ic 'LINK_CLI=agy LINK_NAME=${name} agy ${acct} --dangerously-skip-permissions${model ? ` --model ${model}` : ''}'`
  }
  if (cli === 'claude') return `env -u TMUX -u CLAUDECODE -u CLAUDE_CODE_CHILD_SESSION -u CLAUDE_CODE_SESSION_ID -u CLAUDE_CODE_SESSION_ATTENDED -u CLAUDE_CODE_MESSAGING_SOCKET -u CLAUDE_CODE_MESSAGING_TOKEN -u CLAUDE_CODE_ENTRYPOINT -u AI_AGENT COLORTERM=truecolor LINK_CLI=claude LINK_NAME=${name} claude${model ? ` --model ${model}` : ''}`
  if (cli === 'codex') return `codex --dangerously-bypass-approvals-and-sandbox -C '${dir}' -c 'mcp_servers.link.env.LINK_NAME="${name}"' -c "mcp_servers.link.env.LINK_PANE=\"\$TMUX_PANE\""${model ? ` -m ${model}` : ''}`
  return `LINK_CLI=agy LINK_NAME=${name} agy --dangerously-skip-permissions${model ? ` --model ${model}` : ''}`
}

function tiled(window, exec = run) { exec('tmux', ['select-layout', '-t', window, 'tiled']) }
function nextName(cli, panes) {
  const used = new Set(panes.map(p => p.name))
  for (let n = 1; ; n++) if (!used.has(`${cli}-${n}`)) return `${cli}-${n}`
}
function modelReplace(command, cli, model) {
  const flag = cli === 'codex' ? '-m' : '--model'
  if (/(?:--model|-m)(?:\s+|=)[A-Za-z0-9._:-]+/.test(command)) return command.replace(/(--model|-m)(?:\s+|=)[A-Za-z0-9._:-]+/, `${flag} ${model}`)
  return `${command} ${flag} ${model}`
}

const parsePs = output => String(output).split('\n').slice(1).filter(Boolean).map(line => {
  const m = line.trim().match(/^(\d+)\s+(\d+)\s+(\S+)\s+([\d.]+)\s+(\d+)\s+(.+)$/)
  if (!m) return null
  const [, pid, ppid, etime, cpu, rss, cmd] = m
  const parts = etime.split('-')
  const day = parts.length === 2 ? Number(parts[0]) : 0
  const time = (parts.at(-1) || '').split(':').map(Number)
  const secs = day * 86400 + (time.length === 3 ? time[0] * 3600 + time[1] * 60 + time[2] : time[0] * 60 + time[1])
  return { pid: Number(pid), ppid: Number(ppid), etime, secs, cpu: Number(cpu), memMB: Number(rss) / 1024, cmd }
}).filter(Boolean)

function isCliProcess(cmd, cli) {
  const first = String(cmd).trim().split(/\s/, 1)[0].split('/').pop().toLowerCase().replace(/-real$/, '')
  if (cli === 'claude') return first === 'claude' || /^\d+(?:\.\d+)+$/.test(first)
  return first === cli
}
// Whole process tree under a pane (for its CPU/RAM total) and the killable children
// (not the AI CLI itself, not link MCP servers).
function paneTree(root, byParent, cli = '', byPid = new Map()) {
  const all = byPid.has(Number(root)) ? [byPid.get(Number(root))] : []
  const found = []; const seen = new Set([Number(root)]); const queue = [Number(root)]
  // Tools the AI CLI starts with itself (MCP servers: started within 2 min of the CLI, or named like one)
  // are not "stuck commands": skip them and everything under them.
  const isAi = x => ['claude', 'codex', 'agy'].some(c => isCliProcess(x.cmd, c)) || isCliProcess(x.cmd, cli)
  const isMcp = (x, parent) => /\/server\.mjs(?:\s|$)|mcp|uvx|RobloxStudio|\/link-bridge\/|lsp|sourcekit|watcher=\$!/i.test(x.cmd) ||
    (parent && isAi(parent) && parent.secs - x.secs < 120)
  const skip = new Set()
  while (queue.length) {
    const parentPid = queue.shift(); const parent = byPid.get(parentPid)
    for (const child of byParent.get(parentPid) || []) {
      if (seen.has(child.pid)) continue
      seen.add(child.pid); queue.push(child.pid); all.push(child)
      if (skip.has(parentPid) || isMcp(child, parent)) { skip.add(child.pid); continue }
      if (!isAi(child)) found.push(child)
    }
  }
  return { all, found }
}
function descendants(root, byParent, cli = '') { return paneTree(root, byParent, cli).found }

function statsData(session, exec = run, psOutput = null) {
  const panes = tmuxPanes(session, exec)
  const ps = parsePs(psOutput ?? exec('ps', ['-axo', 'pid,ppid,etime,%cpu,rss,command']))
  const byParent = new Map()
  for (const p of ps) { const list = byParent.get(p.ppid) || []; list.push(p); byParent.set(p.ppid, list) }
  const byPid = new Map(ps.map(p => [p.pid, p]))
  const result = panes.map(p => {
    const { all, found } = paneTree(p.pid, byParent, p.cli, byPid)
    const procs = found.sort((a, b) => b.secs - a.secs)
    return { pane: p.pane, name: p.name, cpu: Math.round(all.reduce((n, x) => n + x.cpu, 0) * 10) / 10, memMB: Math.round(all.reduce((n, x) => n + x.memMB, 0)), procs: procs.map(({ pid, etime, secs, cpu, memMB, cmd }) => ({ pid, etime, secs, cpu, memMB: Math.round(memMB), cmd })) }
  })
  let swapUsedMB = 0
  try { swapUsedMB = Number(exec('sysctl', ['vm.swapusage']).match(/used\s*=\s*([\d.]+)M/)?.[1] || 0) } catch {}
  const total = os.totalmem()
  return { panes: result, mac: { load1: Math.round(os.loadavg()[0] * 100) / 100, memFreePct: Math.round(os.freemem() / total * 1000) / 10, swapUsedMB } }
}

function boardData(home = HOME) {
  const dir = path.join(home, '.ai-link', 'tasks')
  const tasks = []
  try {
    for (const f of fs.readdirSync(dir).filter(x => x.endsWith('.json'))) {
      let rows = []; try { rows = JSON.parse(fs.readFileSync(path.join(dir, f), 'utf8')) } catch {}
      if (!Array.isArray(rows)) continue
      for (const x of rows) tasks.push({ id: x.id || '', worker: x.toName || x.worker || '', status: x.status === 'done' ? 'done' : x.status === 'failed' ? 'failed' : 'open', title: String(x.text || x.title || '').split(/\r?\n/, 1)[0], at: Number(x.at || 0), doneAt: x.doneAt ?? null, result: String(x.result || '').slice(0, 300) })
    }
  } catch {}
  tasks.sort((a, b) => b.at - a.at)
  return tasks.slice(0, 50)
}

const presetFile = home => path.join(home, '.ai-link', 'team-presets.json')
const presetName = n => { n = String(n || '').trim(); if (!/^[A-Za-z0-9._ -]{1,30}$/.test(n)) throw new Error('invalid preset name'); return n }
function loadPresets(home = HOME) { try { const p = JSON.parse(fs.readFileSync(presetFile(home), 'utf8')); return Array.isArray(p) ? p : [] } catch { return [] } }
function validatePreset(spec, name) {
  if (!spec || typeof spec !== 'object' || Array.isArray(spec) || !Array.isArray(spec.workers)) throw new Error('spec must include workers array')
  const hostModel = safe(spec.hostModel || 'sonnet', 'host model')
  const dir = String(spec.dir || HOME)
  if (dir.includes('\0')) throw new Error('invalid dir')
  if (spec.workers.length > 8) throw new Error('workers must be 0 to 8')
  const workers = spec.workers.map(w => {
    if (!['agy', 'codex', 'claude'].includes(w?.cli)) throw new Error('invalid worker cli')
    return { cli: w.cli, model: w.model ? safe(w.model, 'model') : '', name: w.name ? safe(w.name, 'name') : '' }
  })
  return { name, hostModel, dir, workers }
}

function startTeam({ session, dir, hostModel = 'sonnet', workers }, exec = run) {
  session = safe(session, 'session')
  dir = String(dir || HOME).replace(/^~(?=\/|$)/, HOME)
  dir = path.resolve(dir)
  if (!fs.existsSync(dir)) throw new Error(`no such folder: ${dir}`)
  try { exec('tmux', ['has-session', '-t', session]); throw new Error(`session ${session} exists`) } catch (e) { if (String(e.message).includes(' exists')) throw e }
  const hostPane = exec('tmux', ['new-session', '-d', '-s', session, '-c', dir, '-P', '-F', '#{pane_id}', startCommand('claude', safe(hostModel, 'host model'), 'host', dir)])
  exec('tmux', ['select-pane', '-t', hostPane, '-T', 'host'])
  exec('tmux', ['set-option', '-p', '-t', hostPane, '@link_role', 'host'])
  exec('tmux', ['set-option', '-w', '-t', `${session}:0`, '@link_host', hostPane])
  exec(path.join(HERE, 'tmux-radar.sh'), ['--sidebar', session, '-w', '32', '-d', dir])
  let panes = tmuxPanes(`${session}:0`, exec).filter(p => !['radar', 'room'].includes(p.role))
  for (const w of workers) {
    const cli = w.cli
    if (!['agy', 'codex', 'claude'].includes(cli)) throw new Error('invalid worker cli')
    const model = w.model ? safe(w.model, 'model') : ''
    const account = w.account ? safe(w.account, 'account') : ''
    const name = safe(w.name || nextName(cli, panes), 'name')
    exec('tmux', ['split-window', '-d', '-t', `${session}:0`, '-c', dir, startCommand(cli, model, name, dir, account)])
    panes = [...panes, { name }]
    tiled(`${session}:0`, exec)
  }
  tiled(`${session}:0`, exec)
  return { ok: true, session }
}

async function killChild(pid, exec = run, wait = delay, signal = process.kill.bind(process)) {
  const target = Number(pid)
  if (!Number.isSafeInteger(target) || target < 2) return { ok: false, reason: 'not a worker child' }
  let snapshot
  try {
    const ps = parsePs(exec('ps', ['-axo', 'pid,ppid,etime,%cpu,rss,command']))
    const byParent = new Map()
    for (const p of ps) { const list = byParent.get(p.ppid) || []; list.push(p); byParent.set(p.ppid, list) }
    const panes = allTmuxPanes(exec)
    snapshot = panes.some(p => descendants(p.pid, byParent, p.cli).some(x => x.pid === target))
  } catch { snapshot = false }
  if (!snapshot) return { ok: false, reason: 'not a worker child' }
  try { signal(target, 'SIGTERM') } catch { return { ok: false, reason: 'process is no longer running' } }
  await wait(3000)
  try { signal(target, 0); signal(target, 'SIGKILL') } catch {}
  return { ok: true, pid: target }
}

async function main(argv = process.argv.slice(2), { exec = run, home = HOME } = {}) {
  try {
    const action = argv[0] || 'list'
    if (action === 'models') {
      const cacheFile = path.join(home, '.ai-link', 'models-cache.json')
      let cached = null
      try { cached = JSON.parse(fs.readFileSync(cacheFile, 'utf8')) } catch {}
      if (!cached || Date.now() - cached.at > 3600000) {
        let agy = []
        try { agy = exec('agy', ['models']).split('\n').map(s => s.trim()).filter(Boolean) } catch {}
        cached = { at: Date.now(), models: { agy, codex: ['gpt-6-luna'], claude: ['haiku', 'sonnet', 'opus'] } }
        try { fs.mkdirSync(path.dirname(cacheFile), { recursive: true }); fs.writeFileSync(cacheFile, JSON.stringify(cached)) } catch {}
      }
      return { ok: true, models: cached.models }
    }
    if (action === 'stats') {
      const target = chooseSession(arg(argv, '--session'), exec)
      return { ok: true, ...statsData(target, exec) }
    }
    if (action === 'board') return { ok: true, tasks: boardData(home) }
    if (action === 'kill') return await killChild(arg(argv, '--pid'), exec)
    if (action === 'preset') {
      const sub = argv[1] || 'list'
      const presets = loadPresets(home)
      if (sub === 'list') return { ok: true, presets }
      if (sub === 'save') {
        const name = presetName(arg(argv, '--name'))
        let spec; try { spec = JSON.parse(arg(argv, '--spec')) } catch { throw new Error('invalid spec JSON') }
        const saved = validatePreset(spec, name)
        const next = [...presets.filter(p => p.name !== name), saved]
        const file = presetFile(home); fs.mkdirSync(path.dirname(file), { recursive: true })
        const tmp = `${file}.${process.pid}.tmp`; fs.writeFileSync(tmp, JSON.stringify(next, null, 2)); fs.renameSync(tmp, file)
        return { ok: true, preset: saved }
      }
      if (sub === 'delete') {
        const name = presetName(arg(argv, '--name'))
        const next = presets.filter(p => p.name !== name)
        if (next.length === presets.length) throw new Error('preset not found')
        const file = presetFile(home); fs.mkdirSync(path.dirname(file), { recursive: true })
        const tmp = `${file}.${process.pid}.tmp`; fs.writeFileSync(tmp, JSON.stringify(next, null, 2)); fs.renameSync(tmp, file)
        return { ok: true, name }
      }
      if (sub === 'start') {
        const name = presetName(arg(argv, '--name')); const preset = presets.find(p => p.name === name)
        if (!preset) throw new Error('preset not found')
        return startTeam({ session: arg(argv, '--session', 'team'), dir: preset.dir, hostModel: preset.hostModel, workers: preset.workers }, exec)
      }
      throw new Error('unknown preset action')
    }
    if (action === 'list') {
      if (argv.includes('--all')) {
        const panes = allTmuxPanes(exec).filter(p => ['claude', 'codex', 'agy'].includes(p.cli) || p.role === 'host')
        let target = ''
        try { target = chooseSession('', exec) } catch { target = panes[0]?.window || '' }
        const result = await Promise.all(panes.map(async p => ({ pane: p.pane, name: p.name, cli: p.cli, model: p.model || await detectModel({ cli: p.cli, pid: p.pid, pane: p.pane }), role: p.role, session: p.session, window: p.window, cwd: p.cwd })))
        return { ok: true, session: target ? target.split(':')[0] : '', window: target, sessions: [...new Set(result.map(p => p.session).filter(Boolean))], panes: result }
      }
      const target = chooseSession(arg(argv, '--session'), exec)
      const panes = tmuxPanes(target, exec)
      const result = await Promise.all(panes.map(async p => ({ pane: p.pane, name: p.name, cli: p.cli, model: p.model || await detectModel({ cli: p.cli, pid: p.pid, pane: p.pane }), role: p.role, session: p.session, window: p.window, cwd: p.cwd })))
      return { ok: true, session: target.split(':')[0], window: target, panes: result }
    }
    if (action === 'rename-session') {
      const oldName = safe(arg(argv, '--session'), 'session')
      const newName = safe(arg(argv, '--name'), 'name')
      exec('tmux', ['rename-session', '-t', oldName, newName])
      return { ok: true, session: oldName, name: newName }
    }
    if (action === 'model') {
      const pane = arg(argv, '--pane'); const model = safe(arg(argv, '--model'), 'model')
      const row = paneRow(pane, exec); if (!row) throw new Error('pane not found')
      const { command, cli } = row
      if (row.role !== 'worker' || !['agy', 'codex', 'claude'].includes(cli)) throw new Error('cannot change this pane model')
      exec('tmux', ['respawn-pane', '-k', '-t', pane, modelReplace(command, cli, model)])
      return { ok: true, pane, model }
    }
    if (action === 'add') {
      const cli = arg(argv, '--cli'); if (!['agy', 'codex', 'claude'].includes(cli)) throw new Error('invalid cli')
      const model = arg(argv, '--model') ? safe(arg(argv, '--model'), 'model') : ''
      const account = arg(argv, '--account') ? safe(arg(argv, '--account'), 'account') : ''
      const target = chooseSession(arg(argv, '--session'), exec)
      const dir = path.resolve(arg(argv, '--dir', HOME)); if (!fs.existsSync(dir)) throw new Error(`no such folder: ${dir}`)
      const panes = tmuxPanes(target, exec); const name = safe(arg(argv, '--name', nextName(cli, panes)), 'name')
      const pane = exec('tmux', ['split-window', '-d', '-t', target, '-c', dir, '-P', '-F', '#{pane_id}', startCommand(cli, model, name, dir, account)])
      tiled(target, exec)
      return { ok: true, pane, name }
    }
    if (action === 'remove') {
      const pane = arg(argv, '--pane'); const row = paneRow(pane, exec); if (!row) throw new Error('pane not found')
      if (row.role !== 'worker') throw new Error('cannot remove host, radar, or room')
      const target = exec('tmux', ['display-message', '-p', '-t', pane, '#{session_name}:#{window_index}'])
      exec('tmux', ['kill-pane', '-t', pane]); tiled(target, exec)
      return { ok: true, pane }
    }
    if (action === 'start') {
      const n = Number(arg(argv, '--workers', '1')); if (!Number.isInteger(n) || n < 1 || n > 8) throw new Error('workers must be 1 to 8')
      const mix = arg(argv, '--mix', 'mix'); if (!['agy', 'codex', 'claude', 'mix'].includes(mix)) throw new Error('invalid mix')
      const session = safe(arg(argv, '--session', 'team'), 'session')
      const dir = path.resolve(arg(argv, '--dir', HOME)); if (!fs.existsSync(dir)) throw new Error(`no such folder: ${dir}`)
      // --model is for the workers; the host is Claude (--host-model, default sonnet).
      const hostModel = safe(arg(argv, '--host-model', 'sonnet'), 'model')
      const account = arg(argv, '--account') ? safe(arg(argv, '--account'), 'account') : ''
      const workers = []
      for (let i = 1; i <= n; i++) {
        const cli = mix === 'mix' ? (i % 2 ? 'codex' : 'agy') : mix
        const model = arg(argv, '--model') ? safe(arg(argv, '--model'), 'model') : ''
        workers.push({ cli, model, account })
      }
      return startTeam({ session, dir, hostModel, workers }, exec)
    }
    throw new Error('unknown action')
  } catch (e) { return { ok: false, reason: e.message || String(e) } }
}

export { main, startCommand, cliOf, modelReplace, parsePs, statsData, killChild, boardData, validatePreset }
if (process.argv[1] && fs.realpathSync(process.argv[1]) === fs.realpathSync(fileURLToPath(import.meta.url))) {
  const result = await main()
  console.log(JSON.stringify(result))
  if (!result.ok) process.exitCode = 1
}
