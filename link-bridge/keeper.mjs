// What the leading Radar does for the ai-link extras, a little on each of its rounds: the numbers in the bottom bar, the
// state on every pane, messages to send later, how fast limits fill up, and remembering which AIs are open. Radar calls
// keep(); nothing here is a program of its own, and tmux is only told what changed.
import crypto from 'node:crypto'
import path from 'node:path'
import { DATA, capture, mainServer, questionOf, serverId, readJson, run, sleep, tmux, typeInto, writeJson } from './fleet.mjs'
import { lastNote, remember, wake } from './nap.mjs'

const clock = t => new Date(t).toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' })
export const timeOf = v => { const n = typeof v === 'number' || /^\d+(\.\d+)?$/.test(String(v)) ? Number(v) : NaN; return Number.isFinite(n) ? n * (n < 1e12 ? 1000 : 1) : Date.parse(v) }
// "18:40" today, "Thu 18:40" this week, "Dec 28" later
export function when(t, now = Date.now()) {
  if (!Number.isFinite(t)) return ''
  if (new Date(t).toDateString() === new Date(now).toDateString()) return clock(t)
  const day = new Date(t).toLocaleDateString('en-US', t - now < 6 * 86400e3 ? { weekday: 'short' } : { month: 'short', day: 'numeric' })
  return t - now < 6 * 86400e3 ? `${day} ${clock(t)}` : day
}

// ---------- limits ----------
const HISTORY = path.join(DATA, 'limits.json')
export const limitKey = (a, l) => [a.cli, a.account, l.group, l.name].filter(Boolean).join(':')
export const limitHistory = () => readJson(HISTORY, {}) || {}
// Adds a sample per limit; a lower number than before means the limit was reset, so older samples are dropped.
export function addSamples(history, accounts, now = Date.now()) {
  let changed = false
  for (const a of accounts) for (const l of a.limits || []) {
    if (l.off || l.pct == null) continue
    const key = limitKey(a, l), at = Math.min(now, a.at || now)
    let list = history[key] || []
    const last = list.at(-1)
    if (last && (at <= last[0] || (l.pct === last[1] && at - last[0] < 15 * 60e3))) continue
    if (last && l.pct < last[1] - 1) list = []
    history[key] = [...list, [at, l.pct]].filter(s => now - s[0] < 4 * 86400e3).slice(-400)
    changed = true
  }
  return changed
}
// When a limit will be full at the speed of the last hours, or 0 when it resets first (or nothing is being used).
export function fullAt(samples, limit, now = Date.now()) {
  const list = samples || [], pct = limit.pct
  if (list.length < 2 || pct >= 100) return 0
  const span = limit.name === '5h' ? 75 * 60e3 : 36 * 3600e3
  const from = list.find(s => now - s[0] <= span) || list.at(-1), last = list.at(-1)
  const hours = (last[0] - from[0]) / 3600e3, used = pct - from[1]
  if (hours < 0.15 || used < 1.5 || now - last[0] > span) return 0
  const at = now + ((100 - pct) / (used / hours)) * 3600e3
  const reset = timeOf(limit.resetsAt)
  return Number.isFinite(reset) && at >= reset ? 0 : at
}
// The account with the most room left per kind of AI: { claude: 'main', codex: '4' }. A limit that was reset since it was
// last read counts as empty.
export const nowPct = (l, now = Date.now()) => { const r = timeOf(l.resetsAt); return l.off ? 0 : Number.isFinite(r) && r < now ? 0 : l.pct || 0 }
export function freshest(accounts, now = Date.now()) {
  const best = {}
  for (const a of accounts) {
    if (!a.limits?.length) continue
    const worst = Math.max(...a.limits.filter(l => !l.off).map(l => nowPct(l, now)), 0)
    if (!best[a.cli] || worst < best[a.cli].worst) best[a.cli] = { account: a.account, worst }
  }
  return Object.fromEntries(Object.entries(best).map(([k, v]) => [k, v.account]))
}

// ---------- messages to send later ----------
const LATER = path.join(DATA, 'later.json')
export const laterList = () => readJson(LATER, []) || []
export const addLater = item => { const it = { id: crypto.randomBytes(4).toString('hex'), made: Date.now(), ...item }; writeJson(LATER, [...laterList(), it]); return it }
export const dropLater = id => writeJson(LATER, laterList().filter(i => i.id !== id))
const setLater = (id, more) => writeJson(LATER, laterList().map(i => (i.id === id ? { ...i, ...more } : i)))
// What to do with a waiting message right now: 'wait' | 'wake' | 'unbox' | 'send' | 'lost'
export function due(item, ai, now = Date.now(), server = item.server) {
  if (item.failed) return 'wait'
  if (item.server !== server || (ai && item.cli && ai.cli !== item.cli)) return 'lost'
  if (item.when !== 'idle' && now < item.at) return 'wait'
  if (!ai) return 'lost'
  if (ai.state === 'nap') return 'wake'
  if (ai.state === 'limit') return item.when === 'idle' ? 'wait' : 'unbox'
  // A few quiet seconds first: right after an answer an AI can still be starting its next step.
  return ai.state === 'idle' && now - ai.since > 5000 ? 'send' : 'wait'
}
let delivering = false
async function deliver(crew, tell) {
  if (delivering) return
  delivering = true
  try {
    const server = await serverId()
    for (const it of server ? laterList() : []) {
      const ai = crew.find(c => c.pane === it.pane), todo = due(it, ai, Date.now(), server)
      if (todo === 'lost' && Date.now() - (it.made || 0) > 20000) { setLater(it.id, { failed: 'it was closed' }); tell(`not sent: ${it.name} is closed`) }
      if (todo === 'wake' && Date.now() - (it.woken || 0) > 60000) { setLater(it.id, { woken: Date.now() }); await wake(it.pane) }
      if (todo === 'unbox' && questionOf((await capture([it.pane])).get(it.pane) || '')?.kind === 'limit') { await tmux('send-keys', '-t', it.pane, 'Escape'); await sleep(800) }
      if (todo !== 'send' && todo !== 'unbox') continue
      const r = await typeInto(it.pane, it.text, { again: Boolean(it.typed) })
      if (r.ok) { dropLater(it.id); tell(`sent to ${it.name}`) }
      else if (r.why !== 'question' && r.why !== 'limit') { const tries = (it.tries || 0) + 1; setLater(it.id, tries > 5 ? { failed: r.message, tries } : { tries, typed: r.why === 'unsent' }) }
    }
  } finally { delivering = false }
}

// ---------- telling tmux ----------
const told = new Map() // option (or pane + option) -> value tmux has now
function changes(pane, values) {
  const out = []
  for (const [k, v] of Object.entries(values)) {
    const key = `${pane}${k}`, val = v === undefined || v === null || v === 0 || v === '' ? '' : String(v)
    if ((told.get(key) ?? (pane ? '' : null)) === val) continue
    told.set(key, val)
    out.push([';', 'set-option', pane ? (val ? '-p' : '-pu') : val ? '-g' : '-gu', ...(pane ? ['-t', pane] : []), `@${k}`, ...(val ? [val] : [])])
  }
  return out
}
const STATES = { waiting: 'needs', limit: 'limit', working: 'working', idle: 'idle', nap: 'nap' }
export function barValues(S, { later = [], history = {}, note = '', now = Date.now() } = {}) {
  const n = s => S.crew.filter(c => c.state === s).length
  // Per kind of AI that is open: its fullest limit, and a clock when it will run out before it resets.
  const tight = new Map()
  for (const a of S.accounts || []) if (a.inTmux) for (const l of a.limits || []) {
    const pct = nowPct(l, now), eta = pct ? fullAt(history[limitKey(a, l)], l, now) : 0, cur = tight.get(a.cli)
    if (!l.off && (!cur || (eta && (!cur.eta || eta < cur.eta)) || (!eta && !cur.eta && pct > cur.pct))) tight.set(a.cli, { cli: a.cli, pct, eta })
  }
  const list = [...tight.values()].sort((x, z) => (x.eta || Infinity) - (z.eta || Infinity) || z.pct - x.pct)
  const word = t => (t.eta && t.pct < 100 ? `${t.cli} full ~${when(t.eta, now)}` : t.pct >= 100 ? `${t.cli} full` : `${t.cli} ${Math.round(t.pct)}%`)
  return {
    n_wait: n('waiting'), n_busy: n('working'), n_idle: n('idle'), n_nap: n('nap'), n_limit: n('limit'), n_later: later.filter(i => !i.failed).length,
    mem: S.mem ? `${Math.round(S.mem * 100)}%` : '', mem_hot: S.mem > 0.9 ? 1 : '',
    lim: list[0] ? word(list[0]) : '', lim_more: list.slice(1).map(word).join(' · '), lim_hot: list[0] && (list[0].eta || list[0].pct >= 90) ? 1 : '',
    note,
  }
}

let rememberedAt = 0, seen = '', known = new Set(), sampledAt = 0, beat = 0, healedAt = 0, history = null, ctx = new Map(), usingAt = 0
// One round. S is Radar's state; tell(text) shows a line in Radar.
export async function keep(S, tell = () => {}) {
  const now = Date.now()
  history = history || limitHistory()
  if (now - sampledAt > 60e3) { sampledAt = now; if (addSamples(history, S.accounts || [], now)) writeJson(HISTORY, history) }

  const mine = mainServer(), later = mine ? laterList() : []
  if (later.length) deliver(S.crew.map(c => ({ ...c, state: STATES[c.state] || c.state })), tell).catch(() => {})

  // Context left per Claude pane: the status line writes it per chat, the remembered setup knows which pane has which chat.
  if (now - usingAt > 15e3) {
    usingAt = now
    const byChat = new Map((S.usage || []).map(u => [u.id, u.ctxPct]))
    ctx = new Map((readJson(path.join(DATA, 'setup.json'))?.tabs || []).flatMap(t => t.ais).filter(a => byChat.get(a.sessionId) != null).map(a => [a.pane, `${Math.round(byChat.get(a.sessionId))}% full`]))
  }

  const todo = changes('', { ...barValues(S, { later, history, note: mine ? lastNote() : '', now }), ...(now - beat > 60e3 ? { bar_at: Math.round((beat = now) / 1000) } : {}) })
  const here = new Set(S.crew.map(c => c.pane))
  for (const c of S.crew) {
    // A screen that changed once (a clock, a status line) is not work yet.
    const brief = c.state === 'working' && now - c.since < 2500 && told.get(`${c.pane}ai_state`) === 'idle'
    todo.push(...changes(c.pane, { ai_state: brief ? 'idle' : STATES[c.state], ai_ctx: c.state === 'nap' ? '' : ctx.get(c.pane) }))
  }
  for (const key of [...told.keys()]) {
    const pane = /^%\d+/.exec(key)?.[0]
    if (pane && !here.has(pane)) { if (told.get(key)) todo.push(...changes(pane, { [key.slice(pane.length)]: '' })); told.delete(key) }
  }
  // tmux stops at a pane that is gone, so panes go in calls of their own.
  if (todo.length) {
    const flat = t => t.flat().slice(1)
    const bar = todo.filter(t => /^-gu?$/.test(t[2])), panes = todo.filter(t => !/^-gu?$/.test(t[2]))
    await Promise.all([bar.length && run('tmux', flat(bar)), ...panes.map(t => run('tmux', flat([t])))])
  }

  // Link servers from before the ≡ button set an older pane line whenever they start or are renamed: put ours back.
  if (S.wiped?.size && now - healedAt > 5000) {
    healedAt = now
    run('tmux', ['set-option', '-g', 'pane-border-format', '#{E:@border}', ...[...S.wiped].flatMap(w => [';', 'set-option', '-wu', '-t', w, 'pane-border-format'])])
  }

  // Remember what is open a moment after an AI was opened, closed or napped, when a new one has its first chat, and every
  // five minutes.
  if (!mine) return
  const key = S.crew.map(c => `${c.pane}${c.cli}${c.state === 'nap' ? 'n' : known.has(c.pane) ? '' : c.state === 'idle' ? 'i' : '-'}`).sort().join()
  if ((key !== seen && now - rememberedAt > 8000) || now - rememberedAt > 5 * 60e3) {
    seen = key
    rememberedAt = now
    setTimeout(() => remember().then(s => { if (s) known = new Set(s.tabs.flatMap(t => t.ais).filter(a => a.sessionId).map(a => a.pane)) }).catch(() => {}), 2500)
  }
}
// The leader is going away: hide numbers nobody keeps up to date.
export const letGo = () => ['set-option', '-gu', '@bar_at']
