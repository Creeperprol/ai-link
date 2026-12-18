#!/usr/bin/env node
// Drives a Boss project through the user's interactive AI Link sessions in tmux.
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { execFile } from 'node:child_process'

const DEFAULT_HOME = path.join(os.homedir(), '.ai-link')
const CLIS = new Set(['claude', 'codex', 'agy'])
const STATUSES = new Set(['planning', 'working', 'reviewing', 'done', 'failed'])
const TASK_STATUSES = new Set(['todo', 'doing', 'review', 'done', 'failed'])
const LINK_OFFICE_SENTENCE = 'First call the link tool link_office to see your studio, team, tasks and files.'

const run = (cmd, args) => new Promise(resolve => execFile(cmd, args, { timeout: 15000 }, (err, stdout) => resolve(err ? null : stdout)))
const pause = ms => new Promise(resolve => setTimeout(resolve, ms))
const readJson = file => {
  try { return JSON.parse(fs.readFileSync(file, 'utf8')) } catch { return null }
}
const stamp = () => new Date().toISOString()
const shQuote = value => `'${String(value).replace(/'/g, `'\\''`)}'`
const clean = (value, max = 4000) => String(value ?? '').trim().slice(0, max)
const projectPath = (home, pid) => path.join(home, 'office', 'projects', `${pid}.json`)

export function atomicWrite(file, data) {
  fs.mkdirSync(path.dirname(file), { recursive: true })
  const tmp = `${file}.${process.pid}.${Math.random().toString(36).slice(2)}.tmp`
  fs.writeFileSync(tmp, data, { mode: 0o600 })
  fs.renameSync(tmp, file)
}

const writeJson = (file, value) => atomicWrite(file, `${JSON.stringify(value, null, 2)}\n`)

function safePid(pid) {
  const value = String(pid || '')
  if (!/^[\w-]{1,100}$/.test(value)) throw new Error('invalid project id')
  return value
}

function loadProject(home, pid) {
  const file = projectPath(home, safePid(pid))
  const project = readJson(file)
  if (!project || typeof project !== 'object') throw new Error(`project ${pid} not found`)
  return { file, project }
}

function appendLog(project, line) {
  project.log = Array.isArray(project.log) ? project.log : []
  project.log.push(`${stamp()} ${clean(line, 1000)}`)
  project.updatedAt = stamp()
}

function mutateProject(home, pid, update) {
  const { file, project } = loadProject(home, pid)
  update(project)
  project.updatedAt = stamp()
  writeJson(file, project)
  return project
}

function commandFor({ cli, account, name, workerId, briefFile }) {
  if (!CLIS.has(cli)) throw new Error(`unsupported CLI: ${cli}`)
  const accountArg = account && account !== 'main' ? ` ${shQuote(account)}` : ''
  const extra = cli === 'codex' ? ` -c "mcp_servers.link.env.LINK_PANE=\\\"$TMUX_PANE\\\""` : ''
  const env = `LINK_NAME=${shQuote(name)} AI_LINK_WORKER_ID=${shQuote(workerId)} LINK_CLI=${cli}`
  const promptArg = cli === 'claude' ? ` --append-system-prompt "$(cat ${shQuote(briefFile)})"` : ''
  return `zsh -ic '${env} ${cli}${accountArg}${extra}${promptArg}'`
}

async function callTmux(tmux, args, required = true) {
  const output = await tmux('tmux', args)
  if (required && output == null) throw new Error(`tmux ${args[0]} failed`)
  return String(output ?? '').trim()
}

function officeBrief(request, picked = []) {
  const team = request.team || {}
  const pickedText = picked.length
    ? picked.map(w => `- ${w.name} (${w.cli}, ${w.dept || w.role || 'worker'})`).join('\n')
    : '- No workers picked yet.'
  const rules = [
    `You are the Boss for goal: ${request.goal}`,
    `Working folder: ${request.folder || os.homedir()}`,
    `Room id: ${request.roomId || 'none'}`,
    `Team rules: maxWorkers=${Number(team.maxWorkers) || 3}; maxParallel=${Number(team.maxParallel) || 3}; mayHire=${team.allowHire !== false}.`,
    `Picked workers already open in tmux (assign by link name):\n${pickedText}`,
    '',
    'First load the ai-link-boss skill (Skill tool / skills folder) and follow it: your team only, hire within the limit, call link_usage before assigning and skip any AI above 90%.',
    'You are the project lead. Call link_host on:true first. Break the goal into clear tasks, delegate work, review every report yourself, and only then mark the project done.',
    `To hire a worker: node ${path.join(path.dirname(new URL(import.meta.url).pathname), 'office.mjs')} hire ${request.pid} <cli> <account> <name> <dept> [role]`,
    `Add a task: node ${path.join(path.dirname(new URL(import.meta.url).pathname), 'office.mjs')} task ${request.pid} add "<title>" <dept>`,
    `Update a task: node ${path.join(path.dirname(new URL(import.meta.url).pathname), 'office.mjs')} task ${request.pid} <task-id> doing|review|done|failed "<note>" [assigneeName]`,
    `Update project status: node ${path.join(path.dirname(new URL(import.meta.url).pathname), 'office.mjs')} status ${request.pid} planning|working|reviewing|done|failed`,
    `Publish final report: node ${path.join(path.dirname(new URL(import.meta.url).pathname), 'office.mjs')} report ${request.pid} "<text>"`,
    `Add project log: node ${path.join(path.dirname(new URL(import.meta.url).pathname), 'office.mjs')} log ${request.pid} "<line>"`,
    'Never use headless or print-mode AI. Keep the board current while you work.',
    LINK_OFFICE_SENTENCE,
  ]
  return [request.boss?.jobPrompt, ...rules].filter(Boolean).join('\n\n')
}

function workerBrief(request, cli, account, name, dept, role) {
  return [
    `You are ${name}, a ${role || dept || 'worker'} on project ${request.pid}.`,
    `Goal: ${request.goal}`,
    `Department: ${dept || 'ENG'}`,
    `Working folder: ${request.folder || os.homedir()}`,
    `Boss: ${request.boss?.name || 'Boss'} (${request.boss?.cli || 'claude'}). Report progress and results to the Boss through the link tools.`,
    `Your selected CLI/account: ${cli}/${account || 'main'}.`,
    LINK_OFFICE_SENTENCE,
  ].join('\n')
}

async function findRegisteredPeer(home, pane) {
  const dir = path.join(home, 'peers')
  let files = []
  try { files = fs.readdirSync(dir) } catch { return null }
  for (const name of files.filter(x => x.endsWith('.json'))) {
    const peer = readJson(path.join(dir, name))
    if (peer?.pane === pane && peer.id) return peer
  }
  return null
}

async function waitForPeer(home, pane, { sleepFn = pause, waitMs = 60000 } = {}) {
  for (let elapsed = 0; elapsed <= waitMs; elapsed += 500) {
    const peer = await findRegisteredPeer(home, pane)
    if (peer) return peer
    if (elapsed < waitMs) await sleepFn(500)
  }
  throw new Error(`peer for pane ${pane} did not register within ${Math.round(waitMs / 1000)} seconds`)
}

async function typePrompt(tmux, pane, prompt) {
  if (!pane) throw new Error('missing tmux pane')
  await callTmux(tmux, ['send-keys', '-t', pane, '-l', '--', prompt])
  await callTmux(tmux, ['send-keys', '-t', pane, 'Enter'])
}

function initialProject(request) {
  const now = stamp()
  const paneName = `boss-${String(request.pid).slice(0, 6)}`
  return {
    id: request.pid,
    goal: request.goal,
    roomId: request.roomId || null,
    bossId: request.boss?.name || request.boss?.id || '',
    status: 'planning',
    brief: '',
    tasks: [],
    log: [`${now} project requested`],
    report: '',
    team: request.team || { maxWorkers: 3, workerIds: [], allowHire: true, maxParallel: 3 },
    createdAt: now,
    updatedAt: now,
    tmux: { session: 'office', window: paneName },
    panes: [],
  }
}

export async function startOffice(pidInput, { home = DEFAULT_HOME, tmux = run, sleepFn = pause, waitMs = 60000 } = {}) {
  const pid = safePid(pidInput)
  const requestFile = path.join(home, 'office', 'requests', `${pid}.json`)
  const request = readJson(requestFile)
  if (!request || request.pid !== pid) throw new Error(`request ${pid} not found`)
  if (!clean(request.goal)) throw new Error('request goal is empty')
  request.folder = clean(request.folder) || os.homedir()
  const project = initialProject(request)
  const file = projectPath(home, pid)
  const bossBrief = officeBrief(request, Array.isArray(request.workers) ? request.workers : [])
  const briefFile = path.join(home, 'office', 'briefs', `${pid}-boss.md`)
  atomicWrite(briefFile, `${bossBrief}\n`)
  project.brief = bossBrief
  writeJson(file, project)

  const sessions = await callTmux(tmux, ['list-sessions', '-F', '#{session_name}'])
  const paneName = project.tmux.window
  const bossName = `boss-${request.boss?.name || pid.slice(0, 6)}`
  const cmd = commandFor({ cli: request.boss?.cli || 'claude', account: request.boss?.account || '', name: bossName, workerId: `boss:${pid}`, briefFile })
  const paneArgs = ['-d', '-s', 'office', '-n', paneName, '-P', '-F', '#{pane_id}', '-c', request.folder, cmd]
  const pane = sessions.split('\n').includes('office')
    ? await callTmux(tmux, ['new-window', '-d', '-t', 'office:', '-n', paneName, '-P', '-F', '#{pane_id}', '-c', request.folder, cmd])
    : await callTmux(tmux, ['new-session', ...paneArgs])
  if (!pane) throw new Error('tmux did not return the Boss pane id')
  const registered = await waitForPeer(home, pane, { sleepFn, waitMs })
  project.panes.push({ pane, name: registered.name || bossName, cli: request.boss?.cli || 'claude', role: 'Boss', dept: 'BOSS', isBoss: true })

  // Existing picked workers remain in their current panes and are addressed by their Link names.
  for (const worker of Array.isArray(request.workers) ? request.workers : []) {
    let files = []
    try { files = fs.readdirSync(path.join(home, 'peers')) } catch {}
    const peer = files.map(f => readJson(path.join(home, 'peers', f))).find(p => p && (p.name === worker.name || p.id === worker.name))
    project.panes.push({ pane: peer?.pane || '', name: peer?.name || worker.name, cli: worker.cli || '', role: worker.role || '', dept: worker.dept || '', isBoss: false })
  }
  writeJson(file, project)
  if ((request.boss?.cli || 'claude') !== 'claude') await typePrompt(tmux, pane, bossBrief)
  const kickoff = `Kickoff: Deliver the goal “${request.goal}”. Work in ${request.folder}. Begin by planning the work, then delegate and report progress on the project board.`
  await typePrompt(tmux, pane, kickoff)
  mutateProject(home, pid, p => appendLog(p, `Boss started in ${registered.name || pane}`))
  return { pid, pane, name: registered.name || bossName }
}

export async function hireWorker(pidInput, cliInput, accountInput, nameInput, deptInput, roleInput = '', { home = DEFAULT_HOME, tmux = run, sleepFn = pause, waitMs = 60000 } = {}) {
  const pid = safePid(pidInput)
  const cli = String(cliInput || '').toLowerCase()
  if (!CLIS.has(cli)) throw new Error('cli must be claude, codex or agy')
  const name = clean(nameInput, 48)
  const dept = clean(deptInput, 32).toUpperCase()
  const role = clean(roleInput, 64) || dept
  if (!name || !dept) throw new Error('worker name and department are required')
  const { project } = loadProject(home, pid)
  const max = Math.max(0, Number(project.team?.maxWorkers ?? 3))
  const workers = project.panes.filter(p => !p.isBoss)
  if (project.team?.allowHire === false) throw new Error('Hiring is disabled for this project.')
  if (workers.length >= max) throw new Error(`Worker limit reached (${max}).`)
  const request = readJson(path.join(home, 'office', 'requests', `${pid}.json`)) || project
  const brief = workerBrief({ ...request, pid }, cli, accountInput || '', name, dept, role)
  const briefFile = path.join(home, 'office', 'briefs', `${pid}-${name.replace(/[^\w-]/g, '_')}.md`)
  atomicWrite(briefFile, `${brief}\n`)
  const window = `office:${project.tmux.window}`
  const cmd = commandFor({ cli, account: accountInput || '', name, workerId: `${pid}:${name}`, briefFile })
  const pane = await callTmux(tmux, ['split-window', '-d', '-t', window, '-P', '-F', '#{pane_id}', '-c', request.folder || os.homedir(), cmd])
  if (!pane) throw new Error('tmux did not return the worker pane id')
  await callTmux(tmux, ['select-layout', '-t', window, 'tiled'])
  const registered = await waitForPeer(home, pane, { sleepFn, waitMs })
  if (cli !== 'claude') await typePrompt(tmux, pane, brief)
  mutateProject(home, pid, p => {
    p.panes.push({ pane, name: registered.name || name, cli, role, dept, isBoss: false })
    appendLog(p, `Hired ${registered.name || name} (${dept})`)
  })
  return { pane, name: registered.name || name }
}

export function addTask(pid, title, dept, { home = DEFAULT_HOME } = {}) {
  let id = `t${Date.now().toString(36)}${Math.random().toString(36).slice(2, 6)}`
  mutateProject(home, pid, p => {
    const task = { id, title: clean(title, 200), detail: '', dept: clean(dept, 32).toUpperCase(), cli: '', assigneeId: null, status: 'todo', result: '', reviewNote: '', tries: 0 }
    if (!task.title) throw new Error('task title is required')
    p.tasks.push(task)
    appendLog(p, `Task added: ${task.title}`)
  })
  return id
}

export function updateTask(pid, tid, status, note = '', assigneeName = '', { home = DEFAULT_HOME } = {}) {
  if (!TASK_STATUSES.has(status)) throw new Error(`invalid task status: ${status}`)
  return mutateProject(home, pid, p => {
    const task = p.tasks.find(t => t.id === tid)
    if (!task) throw new Error(`task ${tid} not found`)
    task.status = status
    if (note) task.result = clean(note, 4000)
    if (assigneeName) task.assigneeId = clean(assigneeName, 100)
    appendLog(p, `Task ${task.title}: ${status}${note ? ` — ${clean(note, 180)}` : ''}`)
  })
}

export function setStatus(pid, status, { home = DEFAULT_HOME } = {}) {
  if (!STATUSES.has(status)) throw new Error(`invalid project status: ${status}`)
  return mutateProject(home, pid, p => { p.status = status; appendLog(p, `status: ${status}`) })
}

export function setReport(pid, report, { home = DEFAULT_HOME } = {}) {
  return mutateProject(home, pid, p => { p.report = clean(report, 12000); appendLog(p, 'Final report updated') })
}

export function addLog(pid, line, { home = DEFAULT_HOME } = {}) {
  return mutateProject(home, pid, p => appendLog(p, line))
}

export async function stopOffice(pid, { home = DEFAULT_HOME, tmux = run } = {}) {
  const { project } = loadProject(home, pid)
  const target = `office:${project.tmux.window}`
  await callTmux(tmux, ['kill-window', '-t', target])
  return mutateProject(home, pid, p => { p.status = 'failed'; p.log.push('cancelled') })
}

export function officeStatus(pid, { home = DEFAULT_HOME } = {}) {
  const { project } = loadProject(home, pid)
  return project
}

async function main(argv) {
  const [command, ...args] = argv
  if (command === 'start') {
    const result = await startOffice(args[0])
    console.log(`Started ${result.pid} in ${result.name} (${result.pane}).`)
  } else if (command === 'hire') {
    const result = await hireWorker(...args.slice(0, 6))
    console.log(`Hired ${result.name} (${result.pane}).`)
  } else if (command === 'task') {
    const [pid, action, ...rest] = args
    if (action === 'add') console.log(addTask(pid, rest[0], rest[1]))
    else { updateTask(pid, action, rest[0], rest[1], rest[2]); console.log(`Updated ${action}.`) }
  } else if (command === 'status') {
    const project = setStatus(args[0], args[1])
    console.log(`${project.id}: ${project.status}`)
  } else if (command === 'report') {
    setReport(args[0], args.slice(1).join(' ')); console.log('Report saved.')
  } else if (command === 'log') {
    addLog(args[0], args.slice(1).join(' ')); console.log('Log saved.')
  } else if (command === 'stop') {
    await stopOffice(args[0]); console.log(`${args[0]} stopped.`)
  } else {
    throw new Error('usage: office.mjs start|hire|task|status|report|log|stop ...')
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === path.resolve(new URL(import.meta.url).pathname)) {
  main(process.argv.slice(2)).catch(error => { console.error(`office: ${error.message}`); process.exitCode = 1 })
}
