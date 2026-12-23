// Naps, and bringing AIs back. A napping AI is closed for real, so its memory is free, while its pane stays with a small
// card in it; waking opens the same chat with the same account, folder and options. Reopening a closed AI and restoring
// the setup after a restart use the same records.
import crypto from 'node:crypto'
import fs from 'node:fs'
import path from 'node:path'
import { DATA, HERE, aiProc, capture, chatFile, identify, jobsOf, listAis, memoryTable, openTab, procTable, questionOf, readJson, mainServer, run, spoke, serverId, shq, sleep, tmux, treeOf, unsentText, writeFile, writeJson } from './fleet.mjs'
import { fg, AI_COLORS } from './themes.mjs'

const NAPS = path.join(DATA, 'naps')
const napFile = id => path.join(NAPS, `${id}.json`)
export const napRecord = id => (/^[0-9a-f]{8}$/.test(id || '') ? readJson(napFile(id)) : null)

// The program itself when it was started with a full path, else its name (found through PATH like before).
const program = rec => (String(rec.bin || '').startsWith('/') && fs.existsSync(rec.bin) ? rec.bin : rec.cli)
const NOT_MINE = ['CLAUDECODE', 'CLAUDE_CODE_CHILD_SESSION', 'CLAUDE_CODE_SESSION_ID', 'CLAUDE_CODE_SESSION_ATTENDED', 'CLAUDE_CODE_MESSAGING_SOCKET', 'CLAUDE_CODE_MESSAGING_TOKEN', 'CLAUDE_CODE_ENTRYPOINT', 'AI_AGENT']
// The shell command that opens an AI's chat again, the way it was started.
export function openCommand(rec) {
  const vars = { ...rec.env, LINK_CLI: rec.cli, ...(rec.name ? { LINK_NAME: rec.name.replace(/[^\w.-]+/g, '-') } : {}) }
  const env = `env ${NOT_MINE.map(v => `-u ${v}`).join(' ')} ${Object.entries(vars).map(([k, v]) => `${k}=${shq(v)}`).join(' ')}`
  const flags = (rec.flags || []).map(shq)
  const id = rec.fresh || !rec.sessionId ? '' : shq(rec.sessionId)
  let args
  // Codex runs on its own when it gets -c options, else through its shared server. That server keeps a chat for itself, so a
  // chat from there (`shared`) is opened through it again.
  if (rec.cli === 'codex' && rec.shared) args = [...(id ? ['resume'] : []), ...flags, id]
  else if (rec.cli === 'codex') args = [...(id ? ['resume'] : []), ...flags, '-c', `"mcp_servers.link.env.LINK_PANE=\\"$TMUX_PANE\\""`, ...(vars.LINK_NAME ? ['-c', shq(`mcp_servers.link.env.LINK_NAME="${vars.LINK_NAME}"`)] : []), id]
  else args = [...flags, ...(id ? ['--resume', id] : [])]
  const go = `cd ${shq(rec.cwd || '')} 2>/dev/null; `, line = `${env} ${shq(program(rec))} ${args.filter(Boolean).join(' ')}`
  // An AI that was started from a shell leaves that shell behind when it quits. `set -m` gives the AI its own process group,
  // which is how tmux (and so Radar) sees that an AI runs here and not just a shell
  // (sh does it, zsh only when it is interactive.)
  return rec.shell ? `exec /bin/sh -c ${shq(`${go}set -m; ${line}; exec "\${SHELL:-/bin/sh}" -l`)}` : `${go}exec ${line}`
}

// May this AI nap now? { ok, why, message, rec, mb, own, fresh } - memory is measured when `measure` is set (about a second).
export async function napCheck(pane, { measure = true } = {}) {
  const ai = (await listAis()).find(a => a.pane === pane)
  if (!ai) return { ok: false, message: 'there is no AI in this pane' }
  if (ai.state === 'nap') return { ok: false, message: 'it is already napping' }
  const [procs, mem, first] = await Promise.all([procTable(), measure ? memoryTable() : null, capture([pane], ['-e'])])
  const id = (await identify([ai], procs)).get(pane)
  const proc = aiProc(procs, ai)
  if (!id || !proc) return { ok: false, message: 'its program was not found' }
  const tree = treeOf(procs, proc.pid)
  const mb = mem ? Math.round(tree.reduce((n, p) => n + (mem.get(p.pid) || 0), 0)) : 0
  const out = { ai, mb, own: mem ? Math.round(mem.get(proc.pid) || 0) : 0, fresh: !chatFile(id), rec: { ...id, bin: proc.args.trim().split(/\s+/)[0], fresh: !chatFile(id) }, tree }
  const no = message => ({ ok: false, message, ...out })
  await sleep(700)
  const screen = (await capture([pane], ['-e'])).get(pane) || ''
  if (questionOf(screen)?.kind === 'choice') return no('it is waiting for your answer')
  if (id.busy || screen !== (first.get(pane) || '')) return no('it is working right now')
  if (!questionOf(screen) && unsentText(screen)) return no('there is unsent text in its box')
  if (out.fresh && spoke((await capture([pane], ['-S', '-400'])).get(pane) || '')) return no('its chat was not found, so it is safer awake')
  const jobs = jobsOf(procs, proc)
  if (jobs.length) return no(`it still runs something: ${path.basename(jobs[0].args.split(' ')[0])}`)
  return { ok: true, ...out }
}

// Ends an AI and everything it started: politely first, so it can write its chat down.
export async function endTree(tree) {
  const alive = p => { try { process.kill(p.pid, 0); return true } catch { return false } }
  const send = (p, sig) => { try { process.kill(p.pid, sig) } catch {} }
  send(tree[0], 'SIGTERM')
  for (let i = 0; i < 40 && alive(tree[0]); i++) await sleep(100)
  // A number can belong to a new program by now, so only what still has the same command line.
  const now = await procTable()
  const left = tree.filter(p => alive(p) && now.get(p.pid)?.args === p.args)
  for (const p of left) send(p, 'SIGTERM')
  for (let i = 0; i < 15 && left.some(alive); i++) await sleep(100)
  for (const p of left) if (alive(p)) send(p, 'SIGKILL')
}

export function cardText(rec) {
  const c = fg(AI_COLORS[rec.cli] || '#cccccc'), d = '\x1b[2m', b = '\x1b[1m', r = '\x1b[0m'
  return ['', `${c}   ▄████▄${r}      ${d}z${r}`, `${c}  ██${r}${b} - - ${r}${c}█${r}   ${d}z${r}`, `${c}  ████████${r}  ${d}z${r}`, `${c}   ▀▘  ▝▀${r}`, '',
    `  ${c}${b}${rec.name}${r} ${b}is napping${r}`,
    ...(rec.fresh ? [`  ${d}It had no chat yet.${r}`] : [`  ${d}Its chat is safe.${r}`]),
    ...(rec.mb > 20 ? [`  ${d}${rec.mb} MB of memory is free.${r}`] : []), '',
    `  ${b}Enter or a click wakes it.${r}`, ''].join('\n')
}
// Gives a pane its sleeping card. The pane keeps its place, name and size.
async function lay(pane, rec) {
  writeJson(napFile(rec.napId), rec)
  const text = path.join(NAPS, `${rec.napId}.txt`)
  writeFile(text, cardText(rec))
  await tmux('set-option', '-p', '-t', pane, '@ai_nap', rec.cli, ';', 'set-option', '-p', '-t', pane, '@ai_nap_id', rec.napId, ';', 'set-option', '-p', '-t', pane, '@ai_state', 'nap', ';', 'set-option', '-pu', '-t', pane, '@ai_ctx', ';', 'set-option', '-p', '-t', pane, '@link_name', rec.name)
  return `${shq(path.join(HERE, 'nap-card.sh'))} ${shq(text)}`
}
const newRec = (rec, more = {}) => ({ ...rec, ...more, napId: crypto.randomBytes(4).toString('hex'), at: Date.now() })

export async function nap(pane, check = null) {
  check = check || await napCheck(pane)
  if (!check.ok) return check
  const rec = newRec(check.rec, { mb: check.mb })
  await tmux('set-option', '-p', '-t', pane, 'remain-on-exit', 'on')
  const card = await lay(pane, rec)
  await endTree(check.tree)
  await tmux('respawn-pane', '-k', '-t', pane, card)
  await tmux('set-option', '-pu', '-t', pane, 'remain-on-exit')
  return { ok: true, mb: check.mb, message: `${rec.name} is napping, ${check.mb} MB free` }
}

export async function wake(pane) {
  const rec = napRecord(await tmux('display-message', '-p', '-t', pane, '#{@ai_nap_id}'))
  if (!rec) return { ok: false, message: 'this one is not napping' }
  // Stays open for a moment even when the AI cannot start, so the card can come back instead of a closed pane.
  await tmux('set-option', '-p', '-t', pane, 'remain-on-exit', 'on', ';', 'set-option', '-pu', '-t', pane, '@ai_nap', ';', 'set-option', '-pu', '-t', pane, '@ai_nap_id', ';', 'set-option', '-p', '-t', pane, '@ai_state', 'working', ';', 'respawn-pane', '-k', '-t', pane, openCommand(rec))
  let dead = false
  for (let i = 0; i < 12 && !dead; i++) { await sleep(250); dead = (await tmux('display-message', '-p', '-t', pane, '#{pane_dead}')) === '1' }
  if (dead) {
    await tmux('respawn-pane', '-k', '-t', pane, await lay(pane, rec))
    await tmux('set-option', '-pu', '-t', pane, 'remain-on-exit')
    return { ok: false, message: `${rec.name} could not start` }
  }
  await tmux('set-option', '-pu', '-t', pane, 'remain-on-exit')
  for (const f of [napFile(rec.napId), path.join(NAPS, `${rec.napId}.txt`)]) fs.rmSync(f, { force: true })
  return { ok: true, message: `${rec.name} is awake` }
}
// One after another: several AIs starting at once make the Mac crawl, and Codex refuses to start in a crowd.
export async function wakeAll(pane) {
  const window = await tmux('display-message', '-p', '-t', pane, '#{window_id}')
  const naps = (await listAis()).filter(a => a.state === 'nap' && a.window === window)
  for (const a of naps) { await wake(a.pane); if (a !== naps.at(-1)) await sleep(a.cli === 'codex' ? 9000 : 1500) }
  return naps.length
}

// ---------- what was open ----------
// Radar's leader calls remember() when something changed. setup.json is the picture of now, setup-last.json the one from
// before tmux was started again (a restart of the Mac), closed.json the AIs that were closed, newest first.
const SETUP = path.join(DATA, 'setup.json'), LAST = path.join(DATA, 'setup-last.json'), CLOSED = path.join(DATA, 'closed.json')
export const lastSetup = () => { const s = readJson(LAST); return s && !s.done && countAis(s) && Date.now() - s.at < 14 * 86400e3 ? s : null }
export const countAis = setup => (setup?.tabs || []).reduce((n, t) => n + t.ais.length, 0)
export const closedList = () => (readJson(CLOSED, []) || []).filter(c => c.ais?.length)
export const forgetLast = async () => { const s = readJson(LAST); if (s) writeJson(LAST, { ...s, done: true }); await tmux('set-option', '-gu', '@note') }
export const lastNote = () => { const s = lastSetup(); return s ? `↩ Bring back ${countAis(s)} AIs` : '' }

export async function snapshot() {
  if (!mainServer()) return null
  const [server, ais] = await Promise.all([serverId(), listAis()])
  if (!server) return null
  const ids = await identify(ais)
  const tabs = new Map()
  for (const a of ais) {
    const rec = a.state === 'nap' ? napRecord(a.napId) : ids.get(a.pane)
    if (!rec) continue
    const { busy, mb, at, napId, ...keep } = rec
    if (!tabs.has(a.session)) tabs.set(a.session, { name: a.session, shown: a.attached, ais: [] })
    tabs.get(a.session).ais.push({ ...keep, name: a.name, pane: a.pane })
  }
  return { at: Date.now(), server, tabs: [...tabs.values()] }
}
// What is in `before` and not in `now`, grouped by tab: [{ tab, whole, ais }]
export function gone(before, now) {
  const panes = new Set(now.tabs.flatMap(t => t.ais.map(a => a.pane))), chats = new Set(now.tabs.flatMap(t => t.ais.map(a => a.sessionId)).filter(Boolean))
  return before.tabs.map(t => ({ tab: t.name, shown: t.shown, whole: !now.tabs.some(x => x.name === t.name), ais: t.ais.filter(a => !panes.has(a.pane) && a.sessionId && !chats.has(a.sessionId)) })).filter(g => g.ais.length)
}
export async function remember() {
  let now = await snapshot()
  if (!now) return
  const before = readJson(SETUP)
  // An AI that is just starting (waking up) looks closed for a second: only what stays away counts.
  if (before?.server === now.server && gone(before, now).length) { await sleep(4000); now = await snapshot() || now }
  if (before && before.server !== now.server) { if (countAis(before)) writeJson(LAST, before) }
  else if (before) {
    const groups = gone(before, now)
    if (groups.length) writeJson(CLOSED, [...groups.map(g => ({ at: Date.now(), id: crypto.randomBytes(4).toString('hex'), ...g })), ...closedList()].slice(0, 40))
  }
  // An id that is not known at this moment (a chat being opened) keeps the one known before.
  if (before?.server === now.server) for (const t of now.tabs) for (const a of t.ais) if (!a.sessionId) a.sessionId = before.tabs.flatMap(x => x.ais).find(x => x.pane === a.pane && x.pid === a.pid)?.sessionId || ''
  writeJson(SETUP, now)
  return now
}

// Opens one AI again as a new pane next to `near`.
export async function reopen(rec, near) {
  const usable = { ...rec, fresh: !chatFile(rec) }
  if (usable.fresh) return { ok: false, message: 'its chat was not saved' }
  const pane = await tmux('split-window', '-t', near, '-c', fs.existsSync(rec.cwd || '') ? rec.cwd : process.env.HOME, '-P', '-F', '#{pane_id}', openCommand(usable))
  if (!pane) return { ok: false, message: 'no room for another pane here' }
  await tmux('set-option', '-p', '-t', pane, '@link_name', rec.name)
  return { ok: true, pane, message: `${rec.name} is back` }
}
// Builds a tab again with all its AIs napping: nothing heavy starts until one is clicked.
export async function restoreTab(tab, { open = tab.shown } = {}) {
  const ais = tab.ais.map(a => ({ ...a, fresh: !chatFile(a) })).filter(a => !a.fresh || a.cli)
  if (!ais.length) return { ok: false, message: 'nothing to bring back' }
  const taken = new Set((await tmux('list-sessions', '-F', '#{session_name}')).split('\n'))
  let name = tab.tab || tab.name
  for (let i = 2, first = name; taken.has(name); i++) name = `${first}-${i}`
  let near = '', last = ''
  for (const a of ais) {
    const rec = newRec(a, { mb: 0 })
    const dir = fs.existsSync(rec.cwd || '') ? rec.cwd : process.env.HOME
    // The pane has to exist before it can carry its record, so it starts as a wait and becomes the card.
    const pane = near ? await tmux('split-window', '-d', '-t', last, '-c', dir, '-P', '-F', '#{pane_id}', 'sleep 60') : await tmux('new-session', '-d', '-s', name, '-x', '200', '-y', '50', '-c', dir, '-P', '-F', '#{pane_id}', 'sleep 60')
    if (!pane) { if (!near) return { ok: false, message: 'tmux did not open the tab' }; continue }
    if (near) await tmux('select-layout', '-t', pane, 'tiled')
    near = near || pane
    last = pane
    await tmux('respawn-pane', '-k', '-t', pane, await lay(pane, rec))
  }
  // Radar's sidebar comes from a tmux hook a moment later. Then everything goes to its usual place.
  if (/--sidebar/.test(await tmux('show-hooks', '-g', 'session-created'))) {
    for (let i = 0; i < 24 && !/^room$/m.test(await tmux('list-panes', '-t', near, '-F', '#{pane_title}')); i++) await sleep(250)
    await run(process.execPath, [path.join(HERE, 'tmux-tidy.mjs'), await tmux('display-message', '-p', '-t', near, '#{session_name}:#{window_index}')])
  }
  if (open && process.platform === 'darwin') await openTab(`tmux attach -t ${shq(`=${name}`)}`)
  return { ok: true, name, count: ais.length }
}
