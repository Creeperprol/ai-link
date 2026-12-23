// The ai-link pop-ups. Each one is a function that draws a screen (tui.mjs) and does what is clicked. ai.mjs opens them in a
// tmux pop-up, so they start fresh on every click and end when it closes: no work is done while nothing is open.
import os from 'node:os'
import path from 'node:path'
import { accountFromEnv, accountLaunchCommand, readCache } from './accounts.mjs'
import * as F from './fleet.mjs'
import { addLater, dropLater, freshest, fullAt, laterList, limitHistory, limitKey, nowPct, timeOf, when } from './keeper.mjs'
import { THEMES, applyTheme, currentTheme, fg, showTheme } from './themes.mjs'
import { B, Field, Page, R, STATE, T, clicked, cliColor, cutCells, fitCells, meter, right, show, stateWord, steer, strWidth, stripAnsi, toast, useTheme, wrap } from './tui.mjs'

let pane = '' // the pane the pop-up was opened from
const home = p => String(p || '').replace(os.homedir(), '~')
const badge = a => `${STATE[a.state]?.() || '  '}${cliColor(a.cli)}${B}${a.name}${R}`
const quoteBar = () => `  ${T.accent}▎${R} `
const middle = (s, W) => ' '.repeat(Math.max(0, (W - strWidth(s)) >> 1)) + s
const plural = (n, one, many = `${one}s`) => `${n} ${n === 1 ? one : many}`
const size = mb => (mb >= 1000 ? `${(mb / 1024).toFixed(1)} GB` : `${Math.round(mb)} MB`)
export const ago = (t, now = Date.now()) => { const m = Math.round((now - t) / 60e3); return m < 1 ? 'just now' : m < 60 ? `${m} min ago` : m < 1440 ? `${Math.round(m / 60)} h ago` : `${Math.round(m / 1440)} d ago` }
const nothing = (p, text, sub = '') => { p.gap(Math.max(1, (p.H >> 1) - p.lines.length - 1)); p.add(middle(`${B}${text}${R}`, p.W)); if (sub) p.add(middle(`${T.dim}${sub}${R}`, p.W)); return p.down(1).foot([['Esc  close', 'close']]) }
const SPIN = '⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'
// Shows a spinner while something is being worked out.
async function waitFor(text, work) {
  let value, failed, done = false, i = 0
  work.then(v => { value = v }, e => { failed = e }).finally(() => { done = true })
  await show({ every: 90, draw: ({ W, H }) => new Page(W, H).gap(Math.max(0, (H >> 1) - 1)).add(middle(`${T.accent}${SPIN[i++ % SPIN.length]}${R} ${text}`, W)), on: () => (done ? true : undefined) })
  if (failed) throw failed
  return value
}

// ---------- 5. answer box ----------
async function answerBox() {
  let ais = await F.crew(), sel = 0, at = 0, note = '', done = 0, leave = 0
  const asking = () => ais.filter(a => a.state === 'needs')
  const load = async () => { const cur = asking()[at]?.pane; ais = await F.crew(); at = Math.max(0, asking().findIndex(a => a.pane === cur)) }
  const give = async (a, key, label) => {
    const r = await F.answer(a.pane, a.asks, key)
    note = r.ok ? `${T.good}✓ ${a.name}: ${label}${R}` : `${T.alarm}${r.message}${R}`
    if (r.ok) done++
    sel = 0
    await load()
  }
  return show({
    every: 800,
    draw({ W, H, hover }) {
      const p = new Page(W, H, hover), a = asking()[at]
      const out = ais.filter(x => x.state === 'limit')
      const outLine = out.length ? ` ${T.alarm}⊘${R} ${T.dim}${out.map(x => x.name).join(', ')}: out of limit${out[0].asks.about[1] ? `, ${out[0].asks.about[1].toLowerCase()}` : ''}${R}` : ''
      if (!a) {
        p.head(note)
        nothing(p, done ? '✓  All answered' : '✓  Nobody is waiting for you', 'When an AI asks something, ❗ shows up in the bar and in its tab.')
        if (outLine) p.lines[p.H - 3] = outLine
        return p
      }
      p.head(`${badge(a)} ${T.dim}needs an answer · tab ${a.session}${R}`)
      if (asking().length > 1) p.add([' ', ...asking().flatMap((x, i) => [p.button(x.name, `ai:${i}`, { on: i === at }), ' '])]).gap()
      const about = a.asks.kind === 'list' ? a.asks.screen.split('\n') : a.asks.about
      const room = H - p.lines.length - a.asks.options.length * 2 - 6
      for (const l of about.flatMap(l => wrap(stripAnsi(l), W - 6)).slice(-Math.max(3, room))) p.add(`${quoteBar()}${T.text}${l}${R}`)
      p.gap()
      if (a.asks.options.length) p.list(a.asks.options, sel, Math.min(H - p.lines.length - 4, a.asks.options.length * 2), (o, on) => wrap(o.label, W - 9).slice(0, 2).map((l, i) => (i ? `       ${l}` : `   ${on ? T.pill : T.quiet} ${o.key} ${R} ${l}`)), 'opt')
      p.down(3).add(outLine).add(note ? ` ${note}` : '')
      return p.foot(a.asks.options.length ? [['Enter  answer', 'enter'], ['↗ open it', 'jump'], ['✕ cancel its question', 'no']] : [['▲', 'up'], ['▼', 'down'], ['Enter  choose', 'enter'], ['↗ open it', 'jump'], ['✕ cancel its question', 'no']])
    },
    async on(e, redraw) {
      const a = asking()[at]
      if (e.type === 'tick') { if (leave && Date.now() > leave) return null; await load(); if (done && !asking().length && !leave) leave = Date.now() + 1500; return }
      if (!a) return e.type === 'key' && e.name === 'enter' ? null : undefined
      const opts = a.asks.options, pick = async i => { if (!opts[i]) return; note = `${T.dim}answering…${R}`; redraw(); await give(a, opts[i].key, opts[i].label.slice(0, 40)) }
      if (clicked(e, 'ai') >= 0) { at = clicked(e, 'ai'); sel = 0; return }
      if (clicked(e, 'opt') >= 0) return pick(clicked(e, 'opt'))
      if (e.type === 'text' && opts.some(o => o.key === e.text)) return pick(opts.findIndex(o => o.key === e.text))
      if (e.id === 'jump' && e.type === 'click') { await F.jump(a.pane); return null }
      if (e.id === 'no' && e.type === 'click') return give(a, 'Escape', 'cancelled')
      if (!opts.length) { const key = { up: 'Up', down: 'Down', enter: 'Enter' }[e.type === 'click' ? e.id : e.type === 'key' ? e.name : '']; if (key) return give(a, key, key === 'Enter' ? 'chosen' : 'moved'); return }
      if ((e.type === 'key' && e.name === 'enter') || (e.type === 'click' && e.id === 'enter')) return pick(sel)
      sel = steer(e, sel, opts.length, 'opt')
    },
  })
}

// ---------- 6. camera wall ----------
// What an AI says, without its input box and status lines.
export function talk(screen) {
  const lines = String(screen || '').split('\n').map(l => l.replace(/\s+$/, '')), plain = lines.map(l => stripAnsi(l).replace(/[\s\u00a0]+$/, ''))
  const box = plain.findLastIndex((l, i) => /^\s*[❯›>]([\s\u00a0]|$)/.test(l) && !plain.slice(i + 1).some(x => /^\s*[●⏺•]/.test(x)))
  const rule = box > 0 && /^\s*[─━]{8,}/.test(plain[box - 1]) ? box - 1 : box
  const end = rule > 0 && !F.questionOf(screen) ? rule : lines.length
  return lines.slice(0, end).filter((l, i) => plain[i] && !/^\s*[─━╌]{8,}\s*$/.test(plain[i]))
}
export function grid(n, W, H, minW = 34, minH = 7) {
  let best = null
  for (let c = 1; c <= Math.max(1, n); c++) {
    const r = Math.ceil(n / c), w = Math.floor((W - (c - 1)) / c), h = Math.floor(H / r)
    if (w < minW || h < minH) continue
    const score = Math.min(w / 2.4, h) - (c * r - n) * 0.4
    if (!best || score > best.score) best = { c, r, w, h, score }
  }
  const c = Math.max(1, Math.floor(W / minW))
  return best || { c, r: Math.ceil(n / c), w: Math.floor((W - (c - 1)) / c), h: Math.max(minH, 4) }
}
async function wall() {
  let ais = await F.crew(), sel = Math.max(0, ais.findIndex(a => a.pane === pane)), only = 'all', off = 0, g = { c: 1 }
  const view = () => (only === 'all' ? ais : ais.filter(a => a.state === only))
  return show({
    every: 1500,
    draw({ W, H, hover }) {
      const p = new Page(W, H, hover), list = view()
      const tabs = ['all', 'needs', 'working', 'idle', 'nap', 'limit'].map(s => [s, s === 'all' ? ais.length : ais.filter(a => a.state === s).length]).filter(([s, n]) => n || s === 'all')
      p.add([' ', ...tabs.flatMap(([s, n]) => [p.button(`${s === 'all' ? 'all' : stateWord[s]} ${n}`, `only:${s}`, { on: only === s }), ' ']), ' '.repeat(Math.max(1, W - 11 - 1 - tabs.reduce((x, [s, n]) => x + strWidth(`${s === 'all' ? 'all' : stateWord[s]} ${n}`) + 3, 0))), p.button('✕ close', 'close')])
      if (!list.length) return nothing(p, 'No AI here right now')
      g = grid(list.length, W, H - 2)
      const rows = Math.max(1, Math.floor((H - 2) / g.h))
      off = Math.max(0, Math.min(off, g.r - rows))
      if (Math.floor(sel / g.c) < off) off = Math.floor(sel / g.c)
      if (Math.floor(sel / g.c) >= off + rows) off = Math.floor(sel / g.c) - rows + 1
      for (let r = off; r < Math.min(g.r, off + rows); r++) {
        const cells = list.slice(r * g.c, (r + 1) * g.c).map((a, k) => {
          const i = r * g.c + k, on = i === sel || hover === `ai:${i}`
          const frame = on ? T.accent : a.state === 'needs' ? T.alarm : a.state === 'working' ? T.busy : T.dim
          const title = ` ${badge(a)} `, tab = ` ${T.dim}${a.session}${R} `
          const fill = Math.max(0, g.w - 4 - strWidth(title) - strWidth(tab))
          const inner = g.w - 4, body = a.state === 'nap' ? ['', '💤', `${T.dim}asleep, click to go there${R}`] : talk(a.screen).slice(-(g.h - 2)).map(l => cutCells(l, inner))
          const lines = body.slice(0, g.h - 2)
          while (lines.length < g.h - 2) lines.push('')
          return [`${frame}╭─${R}${fitCells(title + `${frame}${'─'.repeat(fill)}${R}` + (fill ? tab : ''), g.w - 4)}${frame}─╮${R}`, ...lines.map(l => `${frame}│${R} ${fitCells(l, inner)}${R} ${frame}│${R}`), `${frame}╰${'─'.repeat(g.w - 2)}╯${R}`].map(t => ({ t, id: `ai:${i}` }))
        })
        for (let y = 0; y < g.h; y++) p.add(cells.flatMap((c, k) => (k ? [' ', c[y]] : [c[y]])))
      }
      return p.down(1).add(` ${T.dim}Click one to go there. ${g.r > rows ? 'Scroll for more. ' : ''}It looks again every second and a half.${R}`)
    },
    async on(e) {
      if (e.type === 'tick') { ais = await F.crew(); sel = Math.min(sel, Math.max(0, view().length - 1)); return }
      if (e.type === 'click' && e.id.startsWith('only:')) { only = e.id.slice(5); sel = 0; return }
      const go = clicked(e, 'ai') >= 0 ? clicked(e, 'ai') : e.type === 'key' && e.name === 'enter' ? sel : -1
      if (go >= 0) { const a = view()[go]; if (a) await F.jump(a.pane); return null }
      const n = view().length, d = e.type === 'wheel' ? e.d * g.c : e.type === 'key' ? { left: -1, right: 1, up: -g.c, down: g.c }[e.name] || 0 : 0
      if (e.type === 'hover' && e.id.startsWith('ai:')) sel = Number(e.id.slice(3))
      else sel = Math.max(0, Math.min(n - 1, sel + d))
    },
  })
}

// ---------- 7 and 8. memory and naps ----------
const HELPERS = [[/blender/i, 'Blender'], [/chrome-devtools|ai-chrome/i, 'Chrome'], [/StudioMCP|roblox/i, 'Roblox'], [/slide-?code/i, 'Slide Code'], [/link-bridge|ai-link/i, 'ai-link'], [/caffeinate/i, 'keeps the Mac awake'], [/code-mode-host/i, 'Codex code runner']]
export const helperName = args => (HELPERS.find(([re]) => re.test(args)) || [0, path.basename(String(args).trim().split(/\s+/)[0] || '?')])[1]
export function weigh(ais, procs, mem) {
  const helpers = new Map()
  const rows = ais.filter(a => a.state !== 'nap').map(a => {
    const proc = F.aiProc(procs, a)
    if (!proc) return null
    const tree = F.treeOf(procs, proc.pid), mb = p => mem.get(p.pid) || 0
    for (const p of tree.slice(1)) { const n = helperName(p.args), h = helpers.get(n) || { name: n, mb: 0, count: new Set() }; h.mb += mb(p); h.count.add(a.pane); helpers.set(n, h) }
    return { ...a, mb: tree.reduce((n, p) => n + mb(p), 0), own: mb(proc), programs: tree.length }
  }).filter(Boolean).sort((x, z) => z.mb - x.mb)
  return { rows, helpers: [...helpers.values()].map(h => ({ ...h, count: h.count.size })).sort((x, z) => z.mb - x.mb) }
}
async function memory() {
  const { nap, napCheck } = await import('./nap.mjs')
  const load = async () => { const [ais, procs, mem, swap] = await Promise.all([F.crew(), F.procTable(), F.memoryTable(), F.run('sysctl', ['-n', 'vm.swapusage'])]); return { ...weigh(ais, procs, mem), naps: ais.filter(a => a.state === 'nap').length, swap: F.megabytes(/used = ([\d.]+[KMG])/.exec(swap.out)?.[1] || 0) } }
  let d = await waitFor('measuring every AI and its helper programs', load()), sel = 0, note = '', sure = false
  const sleepy = () => d.rows.filter(r => r.state === 'idle' || r.state === 'limit')
  const lay = async (list, redraw) => {
    let free = 0, no = []
    for (const r of list) {
      note = `${T.busy}putting ${r.name} to sleep…${R}`
      redraw()
      const c = await napCheck(r.pane)
      if (!c.ok || (c.fresh && list.length > 1)) { no.push(`${r.name}: ${c.ok ? 'no chat to keep' : c.message}`); continue }
      const done = await nap(r.pane, c)
      if (done.ok) free += done.mb
    }
    note = `${free ? `${T.good}✓ ${size(free)} free again. ${R}` : ''}${no.length ? `${T.dim}Left alone: ${no.slice(0, 2).join('; ')}${no.length > 2 ? ` and ${no.length - 2} more` : ''}${R}` : ''}`
    d = await load()
  }
  return show({
    draw({ W, H, hover }) {
      const p = new Page(W, H, hover), all = d.rows.reduce((n, r) => n + r.mb, 0), max = Math.max(1, ...d.rows.map(r => r.mb)), wide = Math.max(8, W - 66)
      p.head(`${B}${plural(d.rows.length, 'AI')} use ${size(all)}${R} ${T.dim}of ${Math.round(os.totalmem() / 2 ** 30)} GB${d.swap > 500 ? ` · ${size(d.swap)} is swapped to disk, which makes the Mac slow` : ''}${R}`)
      const room = Math.max(4, H - p.lines.length - 5 - Math.min(6, d.helpers.length + 1))
      p.list(d.rows, sel, room, (r, on) => [` ${fitCells(badge(r), 24)} ${meter(r.mb / max, wide, r.mb > 800 ? T.alarm : r.mb > 450 ? T.busy : T.good)} ${B}${size(r.mb).padStart(7)}${R}  ${T.dim}${`${size(r.own)} itself`.padEnd(14)}${R} ${on ? `${T.pill} 💤 nap ${R}` : `${T.dim}+ ${plural(r.programs - 1, 'helper')}${R}`}`])
      p.gap()
      if (d.helpers.length) p.add(` ${B}Their helper programs${R} ${T.dim}every AI starts its own copy${R}`)
      for (const h of d.helpers.slice(0, Math.max(0, H - p.lines.length - 3))) p.add(`   ${fitCells(h.name, 20)} ${T.dim}${`${h.count} ×`.padStart(5)}${R}  ${size(h.mb).padStart(7)}`)
      p.down(2).add(` ${note}`)
      if (sure) return p.foot([[`💤 Yes, nap ${plural(sleepy().length, 'AI')}`, 'yes'], ['No', 'no']], `frees about ${size(sleepy().reduce((n, r) => n + r.mb, 0))}, chats are kept`)
      return p.foot([...(sleepy().length ? [[`💤 Nap all ${sleepy().length} idle ones`, 'all']] : []), ['↻ measure again', 'again'], ['Esc  close', 'close']], 'click an AI to nap it')
    },
    async on(e, redraw) {
      const id = e.type === 'click' ? e.id : ''
      if (id === 'all') { sure = true; return }
      if (id === 'no') { sure = false; return }
      if (id === 'yes') { sure = false; await lay(sleepy(), redraw); return }
      if (id === 'again') { note = `${T.dim}measuring…${R}`; redraw(); d = await load(); note = ''; return }
      const i = clicked(e) >= 0 ? clicked(e) : e.type === 'key' && e.name === 'enter' ? sel : -1
      if (i >= 0 && d.rows[i]) { await lay([d.rows[i]], redraw); return }
      sel = steer(e, sel, d.rows.length)
    },
  })
}
async function napOne() {
  const { nap, napCheck } = await import('./nap.mjs')
  const c = await waitFor('looking what it is doing', napCheck(pane))
  if (!c.ok) return toast(`Not now: ${c.message}.`, { ms: 2600, tone: T.busy })
  const yes = await show({
    draw({ W, H, hover }) {
      const p = new Page(W, H, hover).head(`Let ${badge(c.ai)} sleep?`)
      p.add(`  It uses ${B}${size(c.mb)}${R}: ${size(c.own)} itself and ${size(c.mb - c.own)} for its helper programs.`)
      p.add(c.fresh ? `  ${T.busy}It has no saved chat yet, so it will wake up empty.${R}` : `  ${T.good}Its chat is saved.${R} One click wakes it up right where it was.`)
      p.gap().add(`  ${T.dim}Its place, name and size stay. Nothing is lost.${R}`)
      return p.down(1).foot([['💤 Enter  nap now', 'yes'], ['Esc  not now', 'close']])
    },
    on: e => ((e.type === 'key' && e.name === 'enter') || e.id === 'yes' && e.type === 'click' ? true : undefined),
  })
  if (!yes) return null
  const r = await waitFor('good night…', nap(pane, c))
  return toast(r.ok ? `💤 ${size(r.mb)} free again` : r.message, { ms: 1500 })
}

// ---------- 11. send later ----------
export function parseTime(text, now = Date.now()) {
  const s = String(text).trim().toLowerCase()
  let m
  if ((m = /^(?:in\s+|\+)?(\d{1,3})\s*(m|min|mins|minutes?)$/.exec(s) || /^\+(\d{1,3})$/.exec(s))) return now + m[1] * 60e3
  if ((m = /^(?:in\s+|\+)?(\d{1,2})\s*(h|hours?)$/.exec(s))) return now + m[1] * 3600e3
  m = /^(tomorrow\s+)?(\d{1,2})(?:[:.](\d{2}))?\s*(am|pm)?$/.exec(s)
  if (!m || (!m[3] && !m[4] && !m[1])) return 0
  let h = Number(m[2]), min = Number(m[3] || 0)
  if (m[4]) h = (h % 12) + (m[4] === 'pm' ? 12 : 0)
  if (h > 23 || min > 59) return 0
  const d = new Date(now)
  d.setHours(h, min, 0, 0)
  if (m[1]) d.setDate(d.getDate() + 1)
  else if (d.getTime() <= now) d.setDate(d.getDate() + 1)
  return d.getTime()
}
// When the limit of this AI's account opens again: from its own box, else the fullest limit of its account.
async function resetOf(ai) {
  const said = /works again ((?:[a-z]{3} \d+ )?)at ([\d:]+) ?([ap]m)/i.exec(ai.asks?.about?.join(' ') || '')
  if (said) { const y = new Date().getFullYear(), day = said[1] || `${new Date().toLocaleDateString('en-US', { month: 'short', day: 'numeric' })} `; const t = Date.parse(`${day}${y} ${said[2]} ${said[3]}`); if (Number.isFinite(t)) return t + (t < Date.now() - 86400e3 ? 31536e6 : 0) }
  const id = (await F.identify([ai])).get(ai.pane)
  const account = accountFromEnv(ai.cli, id?.env || {}) || 'main'
  const limits = (readCache().find(a => a.cli === ai.cli && a.account === account)?.limits || []).filter(l => !l.off && timeOf(l.resetsAt) > Date.now()).sort((x, z) => z.pct - x.pct || timeOf(x.resetsAt) - timeOf(z.resetsAt))
  return limits[0] ? timeOf(limits[0].resetsAt) : 0
}
async function pickAi(question, { not = '', skip = () => '' } = {}) {
  let ais = (await F.crew()).filter(a => a.pane !== not), sel = 0
  const i = await show({
    draw({ W, H, hover }) {
      const p = new Page(W, H, hover).head(question)
      if (!ais.length) return nothing(p, 'No other AI is open')
      p.list(ais, sel, H - p.lines.length - 2, (a, on) => [right(`  ${on ? `${T.accent}▸${R}` : ' '} ${badge(a)}`, `${T.dim}${skip(a) || stateWord[a.state]} · tab ${a.session}${R}  `, W)])
      return p.down(1).foot([['Enter  choose', 'go'], ['Esc  back', 'close']])
    },
    on(e) {
      const at = clicked(e) >= 0 ? clicked(e) : (e.type === 'key' && e.name === 'enter') || (e.type === 'click' && e.id === 'go') ? sel : -1
      if (at >= 0) return skip(ais[at]) ? undefined : at
      sel = steer(e, sel, ais.length)
    },
  })
  return i === null ? null : ais[i]
}
async function sendLater() {
  const server = await F.serverId()
  let ai = (await F.crew()).find(a => a.pane === pane)
  const text = new Field(), time = new Field(), keeper = F.readJson(path.join(F.LINK_HOME, 'radar-leader.json'))
  let sel = 0, note = '', focus = 'text', reset = ai ? await resetOf(ai) : 0
  const choices = () => {
    const now = Date.now(), tomorrow = new Date(now); tomorrow.setDate(tomorrow.getDate() + 1); tomorrow.setHours(9, 0, 0, 0)
    return ai ? [
      { label: ai.state === 'working' ? 'As soon as it is done' : ai.state === 'needs' ? 'After you answered its question' : 'As soon as it is free', sub: ai.state === 'idle' ? 'it is free now' : stateWord[ai.state], when: 'idle' },
      { label: 'In 10 minutes', sub: when(now + 600e3), when: 'at', at: now + 600e3 },
      { label: 'In 1 hour', sub: when(now + 3600e3), when: 'at', at: now + 3600e3 },
      { label: 'Tomorrow morning', sub: when(tomorrow.getTime()), when: 'at', at: tomorrow.getTime() },
      ...(reset ? [{ label: 'When its limit opens again', sub: when(reset), when: 'reset', at: reset + 90e3 }] : []),
      { label: 'At a time', time: true, when: 'at', at: parseTime(time.text) },
    ] : []
  }
  return show({
    every: 2000,
    draw({ W, H, hover }) {
      const p = new Page(W, H, hover), waiting = laterList()
      p.head(ai ? `To ${badge(ai)}` : `${B}Messages waiting to go${R}`)
      if (ai) {
        for (const l of text.draw(W - 8, { placeholder: 'Write the message, then choose when it should be sent', max: 4, focus: focus === 'text' })) p.add(`${quoteBar()}${l}`, 'text')
        p.gap()
        p.list(choices(), sel, choices().length, (c, on) => [right(`  ${on ? `${T.accent}▸${R}` : ' '} ${c.label}`, c.time ? `${T.quiet} ${time.text || (focus === 'time' ? '' : '18:30')}${focus === 'time' ? '\x1b[7m \x1b[27m' : ''} ${R}  ` : `${T.dim}${c.sub}${R}  `, W)], 'when')
        p.gap()
      }
      if (waiting.length) p.add(` ${B}Waiting${R}`)
      else if (!ai) return nothing(p, 'Nothing is waiting', 'Open ≡ on an AI and choose "Send a message later".')
      for (const it of waiting.slice(0, Math.max(1, H - p.lines.length - 3))) {
        const head = `   ${cliColor(it.cli)}${it.name}${R} ${it.text.replace(/\s+/g, ' ')}`, tail = `  ${it.failed ? `${T.alarm}not sent: ${it.failed}` : `${T.dim}${it.when === 'idle' ? 'when it is free' : when(it.at)}`}${R} `
        p.add([right(head, tail, W - 11), p.button('✕ cancel', `drop:${it.id}`)])
      }
      p.down(2).add(` ${note}`)
      return p.foot(ai ? [['Enter  send then', 'go'], ['Esc  close', 'close']] : [['Esc  close', 'close']], keeper && Date.now() - keeper.at < 60e3 ? '' : 'Radar must be open at that time')
    },
    async on(e) {
      if (e.type === 'tick') return
      if (e.type === 'click' && e.id.startsWith('drop:')) { dropLater(e.id.slice(5)); return }
      if (!ai) return
      const save = i => {
        const c = choices()[i]
        if (!c) return
        if (!text.text.trim()) { note = `${T.busy}Write the message first.${R}`; focus = 'text'; return }
        if (c.time && !c.at) { focus = 'time'; note = `${T.busy}Type a time, like 18:30, 6pm or 45m.${R}`; return }
        addLater({ server, pane: ai.pane, name: ai.name, cli: ai.cli, text: text.text.trim(), when: c.when, ...(c.at ? { at: c.at } : {}) })
        note = `${T.good}✓ goes to ${ai.name} ${c.when === 'idle' ? 'as soon as it is free' : `at ${when(c.at)}`}${R}`
        text.set('')
        focus = 'text'
      }
      if (e.type === 'click' && e.id === 'text') { focus = 'text'; return }
      if (clicked(e, 'when') >= 0) { sel = clicked(e, 'when'); if (choices()[sel].time && !choices()[sel].at) { focus = 'time'; return } return save(sel) }
      if ((e.type === 'key' && e.name === 'enter') || (e.type === 'click' && e.id === 'go')) return save(sel)
      if (e.type === 'key' && /^(up|down)$/.test(e.name)) { sel = steer(e, sel, choices().length); focus = choices()[sel].time ? 'time' : 'text'; return }
      if (e.type === 'hover' && e.id.startsWith('when:')) { sel = Number(e.id.slice(5)); return }
      ;(focus === 'time' ? time : text).on(e)
    },
  })
}

// ---------- 14. pass an answer on ----------
// Long answers go through a file: every AI can read one, and nothing gets cut on the way.
export function carry(from, answer, ask) {
  if (answer.length < 1200 && answer.split('\n').length < 16) return `${ask}\n\n"""\n${answer}\n"""`
  const file = path.join(F.DATA, 'answers', `${from.replace(/[^\w.-]+/g, '-')}-${new Date().toISOString().slice(0, 19).replace(/[T:]/g, '-')}.md`)
  F.writeFile(file, answer)
  return `${ask}\n\nIt is long, so it is in this file. Read all of it first: ${file}`
}
async function passOn() {
  const ai = (await F.crew()).find(a => a.pane === pane)
  if (!ai) return toast('There is no AI in this pane.', { tone: T.busy })
  const id = (await F.identify([ai])).get(pane), said = id ? F.lastAnswer(id) : ''
  if (!said) return toast(`${ai.name} has not answered anything yet.`, { ms: 2000, tone: T.busy })
  const to = await pickAi(`Give the last answer of ${badge(ai)} to`, { not: pane, skip: a => ({ needs: 'waiting for you', limit: 'out of limit', nap: 'napping' }[a.state] || '') })
  if (!to) return null
  const ideas = [`This is what ${ai.name} answered. Check it and tell me what is wrong or missing.`, `This is what ${ai.name} answered. Continue from here.`, `This is what ${ai.name} answered. Explain it to me in simple words.`]
  const ask = new Field()
  let sel = 0
  const go = await show({
    draw({ W, H, hover }) {
      const p = new Page(W, H, hover).head(`${badge(ai)} ${T.dim}→${R} ${badge(to)}`)
      const lines = said.split('\n').flatMap(l => wrap(l, W - 6)), room = Math.max(3, H - 13)
      for (const l of lines.slice(0, room)) p.add(`${quoteBar()}${T.dim}${l}${R}`)
      if (lines.length > room) p.add(`${quoteBar()}${T.dim}… ${plural(lines.length - room, 'more line')}, all of it is sent${R}`)
      p.gap().add(` ${B}What should ${to.name} do with it?${R}`)
      p.list(ideas, ask.text ? -1 : sel, ideas.length, (t, on) => [`  ${on ? `${T.accent}▸${R}` : ' '} ${t}`], 'idea')
      for (const l of ask.draw(W - 8, { placeholder: 'or write your own', max: 2 })) p.add(`  ${T.accent}✎${R} ${l}`)
      return p.down(1).foot([['Enter  send', 'go'], ['Esc  close', 'close']])
    },
    on(e) {
      if (clicked(e, 'idea') >= 0) return ideas[clicked(e, 'idea')]
      if ((e.type === 'key' && e.name === 'enter') || (e.type === 'click' && e.id === 'go')) return ask.text.trim() || ideas[sel]
      if (ask.on(e)) return
      sel = steer(e, sel, ideas.length, 'idea')
    },
  })
  if (!go) return null
  const r = await waitFor(`handing it to ${to.name}`, F.typeInto(to.pane, carry(ai.name, said, go)))
  return toast(r.ok ? `✓ ${to.name} has it` : `Not sent: ${r.message}.`, { ms: r.ok ? 1300 : 3000, tone: r.ok ? T.good : T.alarm })
}

// ---------- 15. shout ----------
async function shout() {
  const ais = await F.crew(), here = (await F.tmux('display-message', '-p', '-t', pane, '#{session_name}'))
  const can = a => a.state === 'idle' || a.state === 'working', on = new Set(), text = new Field()
  let sel = 0, note = ''
  const pickAll = f => { const list = ais.filter(a => can(a) && f(a)); const all = list.length && list.every(a => on.has(a.pane)); on.clear(); if (!all) list.forEach(a => on.add(a.pane)) }
  const go = await show({
    draw({ W, H, hover }) {
      const p = new Page(W, H, hover).head(`${B}One message, many AIs${R}`)
      if (!ais.length) return nothing(p, 'No AI is open')
      for (const l of text.draw(W - 8, { placeholder: 'Write what all of them should do', max: 4 })) p.add(`${quoteBar()}${l}`)
      p.gap().add([' ', p.button('everyone', 'all'), ' ', p.button('only idle ones', 'idle'), ' ', p.button(`this tab (${here})`, 'here')]).gap()
      p.list(ais, sel, H - p.lines.length - 3, a => [right(`  ${can(a) ? (on.has(a.pane) ? `${T.good}${B}[✓]${R}` : `${T.dim}[ ]${R}`) : `${T.dim} – ${R}`} ${badge(a)}`, `${T.dim}${can(a) ? '' : 'skipped: '}${stateWord[a.state]} · tab ${a.session}${R}  `, W)])
      p.down(2).add(` ${note}`)
      return p.foot([[`Enter  send to ${plural(on.size, 'AI')}`, 'go'], ['Esc  close', 'close']], 'click to choose')
    },
    on(e) {
      if (e.type === 'click' && e.id === 'all') return pickAll(() => true)
      if (e.type === 'click' && e.id === 'idle') return pickAll(a => a.state === 'idle')
      if (e.type === 'click' && e.id === 'here') return pickAll(a => a.session === here)
      if (clicked(e) >= 0) { const a = ais[sel = clicked(e)]; if (can(a)) on.has(a.pane) ? on.delete(a.pane) : on.add(a.pane); return }
      if ((e.type === 'key' && e.name === 'enter') || (e.type === 'click' && e.id === 'go')) { if (!text.text.trim()) { note = `${T.busy}Write the message first.${R}`; return } if (!on.size) { note = `${T.busy}Choose who should get it.${R}`; return } return true }
      if (e.type === 'key' && e.name === 'tab') { const a = ais[sel]; if (can(a)) on.has(a.pane) ? on.delete(a.pane) : on.add(a.pane); return }
      if (text.on(e)) return
      sel = steer(e, sel, ais.length)
    },
  })
  if (!go) return null
  const to = ais.filter(a => on.has(a.pane))
  const res = await waitFor(`telling ${plural(to.length, 'AI')}`, Promise.all(to.map(async a => ({ a, r: await F.typeInto(a.pane, text.text.trim()) }))))
  const bad = res.filter(x => !x.r.ok)
  return toast(bad.length ? `${to.length - bad.length} got it. Not sent: ${bad.map(x => `${x.a.name} (${x.r.message})`).join(', ')}` : `✓ ${plural(to.length, 'AI')} got it`, { ms: bad.length ? 4000 : 1300, tone: bad.length ? T.busy : T.good })
}

// ---------- 17. limits ----------
async function limits() {
  const accounts = readCache(), history = limitHistory(), best = freshest(accounts), now = Date.now()
  const rows = accounts.filter(a => a.limits?.length)
  let sel = 0
  const names = { wk: 'week', mo: 'month', dy: 'day', $: 'money' }
  const i = await show({
    every: 30000,
    draw({ W, H, hover }) {
      const p = new Page(W, H, hover).head(`${B}How much is left${R} ${T.dim}★ is the account with the most room${R}`)
      if (!rows.length) return nothing(p, 'No limits known yet', 'Radar fills this in while your AIs work.')
      const wide = Math.max(8, Math.min(24, W - 84))
      p.list(rows, sel, H - p.lines.length - 2, (a, on) => {
        const star = best[a.cli] === a.account && rows.filter(x => x.cli === a.cli).length > 1
        return a.limits.filter(l => !l.off).map((l, k) => {
          const pct = nowPct(l, now), eta = fullAt(history[limitKey(a, l)], l, now), reset = timeOf(l.resetsAt)
          const say = pct >= 100 ? `${T.alarm}${B}full${R}` : eta ? `${T.alarm}full ${B}~${when(eta, now)}${R}` : reset < now ? `${T.good}open again${R}` : ''
          const head = k ? '' : `${star ? `${T.busy}★${R}` : ' '} ${cliColor(a.cli)}${B}${a.cli}${R}${a.account === 'main' ? '' : ` ${a.account}`}${a.inTmux ? ` ${T.good}●${R}` : ''}`
          return right(` ${fitCells(head, 16)} ${T.dim}${fitCells(`${l.group ? `${{ gem: 'gemini', 'c+g': 'claude+gpt' }[l.group] || l.group} ` : ''}${names[l.name] || l.name}`, 16)}${R} ${meter(pct / 100, wide, pct >= 85 ? T.alarm : pct >= 60 ? T.busy : T.good)} ${`${Math.round(pct)}%`.padStart(4)}  ${say}`, `${T.dim}${reset > now ? `resets ${when(reset, now)}` : ''}${R}${k === 0 && on && a.cli !== 'agy' ? ` ${T.pill} start one ${R}` : ''} `, W)
        })
      })
      return p.down(1).foot([['Esc  close', 'close']], 'click a Claude or Codex account to start an AI with it')
    },
    on(e) {
      const at = clicked(e) >= 0 ? clicked(e) : e.type === 'key' && e.name === 'enter' ? sel : -1
      if (at >= 0) return rows[at].cli === 'agy' ? undefined : at
      sel = steer(e, sel, rows.length)
    },
  })
  if (i === null) return null
  const a = rows[i], cmd = accountLaunchCommand(a.cli, a.account)
  const made = cmd && await F.tmux('split-window', '-t', pane, '-c', '#{pane_current_path}', '-P', '-F', '#{pane_id}', cmd)
  return made ? null : toast('No room for another pane here.', { tone: T.busy })
}

// ---------- 20. themes ----------
async function themes() {
  const before = currentTheme()
  let sel = THEMES.findIndex(t => t.id === before.id), shown = before.id
  const preview = () => { const t = THEMES[sel]; if (t.id !== shown) { shown = t.id; useTheme(t); showTheme(t) } }
  const i = await show({
    draw({ W, H, hover }) {
      const p = new Page(W, H, hover).head(`${B}Move over one to try it${R}`)
      p.list(THEMES, sel, H - p.lines.length - 1, (t, on) => [`  ${on ? `${fg(t.accent)}▸${R}` : ' '} ${fitCells(`${B}${t.name}${R}`, 12)} ${[t.accent, t.good, t.busy, t.alarm, t.text].map(c => `${fg(c)}███${R}`).join('')} ${t.id === before.id ? `${T.dim}now${R}` : ''}`, ''])
      return p.down(1).foot([['Enter  keep it', 'go'], ['Esc  back to the old one', 'close']])
    },
    on(e) {
      const at = clicked(e) >= 0 ? clicked(e) : (e.type === 'key' && e.name === 'enter') || (e.type === 'click' && e.id === 'go') ? sel : -1
      if (at >= 0) return at
      sel = steer(e, sel, THEMES.length)
      preview()
    },
  })
  if (i === null) { if (shown !== before.id) await showTheme(before); return null }
  await applyTheme(THEMES[i])
  useTheme(THEMES[i])
  return toast(`✓ ${THEMES[i].name}`, { ms: 700, tone: T.accent })
}

// ---------- 9 and 10. reopen a closed AI, bring the whole setup back ----------
const doing = a => { try { const f = F.chatFile(a); return f ? F.lastAnswer(a).replace(/\s+/g, ' ') : '' } catch { return '' } }
async function closed() {
  const { closedList, reopen, restoreTab } = await import('./nap.mjs')
  const live = new Set((F.readJson(path.join(F.DATA, 'setup.json'))?.tabs || []).flatMap(t => t.ais.map(a => a.sessionId)))
  // A whole tab is one entry; single AIs are one each.
  const list = closedList().flatMap(g => { const ais = g.ais.filter(a => !live.has(a.sessionId) && F.chatFile(a)); return !ais.length ? [] : g.whole && ais.length > 1 ? [{ ...g, ais }] : ais.map(a => ({ ...g, ais: [a] })) }).slice(0, 30)
  let sel = 0
  const said = new Map(), lastOf = a => { if (!said.has(a.sessionId)) said.set(a.sessionId, doing(a)); return said.get(a.sessionId) }
  const i = await show({
    draw({ W, H, hover }) {
      const p = new Page(W, H, hover).head(`${B}Closed lately${R} ${T.dim}click one and it is back, with its whole chat${R}`)
      if (!list.length) return nothing(p, 'Nothing was closed', 'Radar remembers AIs you close from now on.')
      p.list(list, sel, H - p.lines.length - 2, g => g.ais.length > 1
        ? [right(`  🗂  ${B}Tab ${g.tab}${R} with ${plural(g.ais.length, 'AI')}`, `${T.dim}${ago(g.at)}${R}  `, W), `      ${T.dim}${cutCells(g.ais.map(a => a.name).join(', '), W - 10)}${R}`]
        : [right(`  ${STATE.gone()}${cliColor(g.ais[0].cli)}${B}${g.ais[0].name}${R} ${T.dim}from tab ${g.tab} · ${home(g.ais[0].cwd)}${R}`, `${T.dim}${ago(g.at)}${R}  `, W), `      ${T.dim}${cutCells(lastOf(g.ais[0]) || 'no answer yet', W - 10)}${R}`])
      return p.down(1).foot([['Enter  reopen', 'go'], ['Esc  close', 'close']])
    },
    on(e) {
      const at = clicked(e) >= 0 ? clicked(e) : (e.type === 'key' && e.name === 'enter') || (e.type === 'click' && e.id === 'go') ? sel : -1
      if (at >= 0 && list[at]) return at
      sel = steer(e, sel, list.length)
    },
  })
  if (i === null) return null
  const g = list[i]
  const r = await waitFor('opening it again', g.ais.length > 1 ? restoreTab({ ...g, shown: true }) : reopen(g.ais[0], pane))
  return toast(r.ok ? (g.ais.length > 1 ? `✓ ${g.tab} is back. Its AIs are napping, click one to wake it.` : `✓ ${r.message}`) : `Not opened: ${r.message}.`, { ms: r.ok ? 1800 : 2800, tone: r.ok ? T.good : T.alarm })
}
async function restore() {
  const { countAis, forgetLast, lastSetup, remember, restoreTab } = await import('./nap.mjs')
  await waitFor('looking', remember())
  const last = lastSetup(), now = F.readJson(path.join(F.DATA, 'setup.json')), src = last || now
  const tabs = (src?.tabs || []).filter(t => t.ais.length), on = new Set(last ? tabs.map((_, i) => i) : [])
  let sel = 0, sure = false
  const go = await show({
    draw({ W, H, hover }) {
      const p = new Page(W, H, hover)
      if (!tabs.length) return nothing(p.head(''), 'Nothing remembered yet', 'Radar saves your open tabs and AIs by itself.')
      if (last) p.head(`${B}Before the restart you had ${plural(countAis(last), 'AI')} in ${plural(tabs.length, 'tab')}${R}`)
      else p.head(`${T.good}✓${R} ${B}Your setup is saved by itself${R} ${T.dim}${plural(countAis(src), 'AI')} in ${plural(tabs.length, 'tab')}, ${ago(src.at)}${R}`)
      p.list(tabs, sel, H - p.lines.length - 5, (t, _, i) => [right(`  ${last ? (on.has(i) ? `${T.good}${B}[✓]${R} ` : `${T.dim}[ ]${R} `) : ''}${B}${t.name}${R} ${T.dim}${plural(t.ais.length, 'AI')}${R}`, '', W), `      ${cutCells(t.ais.map(a => `${cliColor(a.cli)}${a.name}${R}`).join(`${T.dim},${R} `), W - 10)}`])
      p.down(3)
      if (last) return p.add(`  They come back asleep, so your Mac stays fast. Click an AI to wake it: its chat is all there.`).gap().foot([[`Enter  bring back ${plural(on.size, 'tab')}`, 'go'], ['Do not ask again', 'forget'], ['Esc  later', 'close']])
      return p.add(`  ${T.dim}After a restart of the Mac, the bar shows "↩ Bring back": one click and all of this is here again.${R}`).gap().foot([['Esc  close', 'close']])
    },
    async on(e) {
      if (!last) return
      if (e.type === 'click' && e.id === 'forget') { await forgetLast(); return null }
      if (clicked(e) >= 0) { sel = clicked(e); on.has(sel) ? on.delete(sel) : on.add(sel); return }
      if (on.size && ((e.type === 'key' && e.name === 'enter') || (e.type === 'click' && e.id === 'go'))) return true
      sel = steer(e, sel, tabs.length)
    },
  })
  if (!go) return null
  const res = await waitFor('putting everything back', (async () => { const out = []; for (const i of on) out.push(await restoreTab(tabs[i])); return out })())
  const ok = res.filter(r => r.ok)
  if (ok.length) await forgetLast()
  return toast(ok.length ? `✓ ${plural(ok.reduce((n, r) => n + r.count, 0), 'AI')} back in ${plural(ok.length, 'tab')}, all napping. Click one to wake it.` : res[0]?.message || 'nothing to bring back', { ms: 2600, tone: ok.length ? T.good : T.alarm })
}

// ---------- 16. find any chat ----------
async function find() {
  const { plain, readHistory, searchChats } = await import('./history.mjs')
  const { closedList, reopen } = await import('./nap.mjs')
  const history = readHistory(), field = new Field(), live = new Map()
  let sel = 0, asked = null, list = [], note = ''
  const light = (text, words, W) => {
    const flat = plain(text), low = flat.toLowerCase(), first = Math.min(...words.map(w => low.indexOf(w)).filter(x => x >= 0), Infinity)
    const from = Number.isFinite(first) && first > W - 20 ? Math.max(0, first - 20) : 0
    let out = cutCells((from ? '…' : '') + flat.slice(from), W)
    for (const w of words) out = out.replace(new RegExp(`(${w.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')})`, 'ig'), `${T.accent}${B}$1${R}${T.dim}`)
    return `${T.dim}${out}${R}`
  }
  const i = await show({
    start: redraw => { F.listAis().then(F.identify).then(ids => { for (const [p, i] of ids) if (i.sessionId) live.set(i.sessionId, p); redraw() }).catch(() => {}) },
    draw({ W, H, hover }) {
      if (asked !== field.text) { asked = field.text; list = searchChats(history, asked); sel = 0 }
      const p = new Page(W, H, hover), words = asked.toLowerCase().split(/\s+/).filter(Boolean)
      p.head(`${T.accent}${B}🔎${R} ${field.draw(W - 40, { placeholder: 'type any word you ever wrote to an AI', max: 1 })[0]}`)
      if (!list.length) return nothing(p, words.length ? 'No chat has that' : 'No chats yet')
      p.list(list, sel, H - p.lines.length - 2, (c, on) => [
        right(` ${on ? `${T.accent}▸${R}` : ' '} ${cliColor(c.cli)}${c.cli.padEnd(6)}${R} ${B}${cutCells(plain(c.title || c.hit), W - 50)}${R}`, `${live.has(c.id) ? `${T.good}● open now${R}  ` : ''}${T.dim}${plural(c.count, 'message')} · ${ago(c.at)}${R}  `, W),
        ...(words.length ? [`            ${light(c.hit, words, W - 16)}`] : [])])
      return p.down(1).foot([['Enter  open this chat', 'go'], ['Esc  close', 'close']], note || `${plural(list.length, 'chat')} · ${history.length.toLocaleString('en-US')} messages searched`)
    },
    on(e) {
      const at = clicked(e) >= 0 ? clicked(e) : (e.type === 'key' && e.name === 'enter') || (e.type === 'click' && e.id === 'go') ? sel : -1
      if (at >= 0 && list[at]) return at
      if (e.type === 'key' && /^(up|down|pageup|pagedown)$/.test(e.name)) { sel = steer(e, sel, list.length); return }
      if (field.on(e)) return
      sel = steer(e, sel, list.length)
    },
  })
  if (i === null) return null
  const c = list[i]
  if (live.has(c.id)) { await F.jump(live.get(c.id)); return null }
  // Opened the way it was started when that is known, else plainly (agy like the session picker does).
  const known = [...closedList().flatMap(g => g.ais), ...(F.readJson(path.join(F.DATA, 'setup.json'))?.tabs || []).flatMap(t => t.ais)].find(a => a.sessionId === c.id)
  const rec = known || { cli: c.cli, name: `${c.cli}-${c.id.slice(0, 4)}`, sessionId: c.id, cwd: c.dir, env: c.env, flags: c.cli === 'agy' ? ['--dangerously-skip-permissions'] : [], shell: false, shared: c.cli === 'codex' }
  const r = await waitFor('opening the chat', reopen(rec, pane))
  return r.ok ? null : toast(`Not opened: ${r.message}.`, { ms: 2600, tone: T.alarm })
}

// ---------- 18. save points ----------
async function savePoints() {
  const S = await import('./savepoint.mjs')
  const ai = (await F.crew()).find(a => a.pane === pane)
  const id = ai && (await F.identify([ai])).get(pane)
  const dirs = S.foldersOf(id || { cwd: await F.tmux('display-message', '-p', '-t', pane, '#{pane_current_path}') })
  if (!dirs.length) return toast('No project folder found for this one yet. It has to work on some files first.', { ms: 2800, tone: T.busy })
  let at = 0, list = S.points(dirs[0]), sel = 0, note = '', sure = null
  const changed = new Map()
  const look = redraw => { for (const p of list.slice(0, 6)) if (!changed.has(p.path)) { changed.set(p.path, null); S.changedSince(p).then(c => { changed.set(p.path, c); redraw() }).catch(() => {}) } }
  const word = p => { const c = changed.get(p.path); return !c ? 'comparing…' : !c.length ? 'nothing changed since' : `${plural(c.length, 'file')} changed since` }
  return show({
    start: look,
    draw({ W, H, hover }) {
      const p = new Page(W, H, hover)
      p.head(`${B}Folders ${ai ? `${ai.name} works in` : 'of this pane'}${R}`)
      dirs.slice(0, 5).forEach((d, i) => p.add([`  ${i === at ? `${T.accent}●${R}` : `${T.dim}○${R}`} `, `${i === at ? B : T.dim}${home(d)}${R}`], `dir:${i}`))
      p.gap()
      if (sure) {
        const c = changed.get(sure.path) || []
        p.add(`  ${B}Put ${home(dirs[at])} back to ${when(sure.at)}?${R}`).gap()
        for (const f of c.slice(0, H - p.lines.length - 6)) p.add(`    ${{ new: `${T.alarm}removes  `, gone: `${T.good}returns  `, changed: `${T.busy}resets   ` }[f.how]}${R}${cutCells(f.file, W - 18)}`)
        if (c.length > H - p.lines.length - 5) p.add(`    ${T.dim}and more${R}`)
        return p.down(2).add(`  ${T.dim}How it is right now is saved first, so you can undo this too.${R}`).foot([['⏪ Yes, go back', 'yes'], ['No', 'no']])
      }
      if (!list.length) p.add(`  ${T.dim}No save point yet. Make one before you let an AI change a lot: it takes a second.${R}`)
      p.list(list, sel, H - p.lines.length - 3, x => [right(`  ⏺ ${B}${when(x.at)}${R} ${T.dim}${ago(x.at)}${x.note ? ` · ${x.note}` : ''} · ${plural(x.files, 'file')}${R}`, `${T.dim}${word(x)}${R}  `, W)])
      return p.down(2).add(`  ${note}`).foot([['● Save now', 'save'], ...(list.length ? [['⏪ Go back to the marked one', 'go']] : []), ['Esc  close', 'close']])
    },
    async on(e, redraw) {
      const id2 = e.type === 'click' ? e.id : e.type === 'key' && e.name === 'enter' ? (sure ? 'yes' : list.length ? 'go' : 'save') : ''
      if (clicked(e, 'dir') >= 0) { at = clicked(e, 'dir'); list = S.points(dirs[at]); sel = 0; note = ''; sure = null; look(redraw); return }
      if (sure) {
        if (id2 === 'no' || (e.type === 'key' && e.name === 'esc')) { sure = null; return }
        if (id2 !== 'yes') return
        const p = sure
        sure = null
        note = `${T.busy}putting it back…${R}`
        redraw()
        const r = await S.goBack(p)
        note = r.ok ? `${T.good}✓ back to ${when(p.at)}. The newest save point is how it was a moment ago.${R}` : `${T.alarm}${r.message}${R}`
        list = S.points(dirs[at]); sel = 0; changed.clear(); look(redraw)
        return
      }
      if (id2 === 'save') { note = `${T.busy}saving…${R}`; redraw(); const r = await S.savePoint(dirs[at]); note = r.ok ? `${T.good}✓ saved ${plural(r.files, 'file')} in ${r.ms < 1000 ? `${r.ms} ms` : `${(r.ms / 1000).toFixed(1)} s`}${R}` : `${T.alarm}${r.message}${R}`; list = S.points(dirs[at]); sel = 0; look(redraw); return }
      const pick = clicked(e) >= 0 ? clicked(e) : id2 === 'go' ? sel : -1
      if (pick >= 0 && list[pick]) { const p = list[pick]; const c = changed.get(p.path) || await S.changedSince(p); changed.set(p.path, c); if (!c.length) { note = `${T.dim}Nothing changed since then.${R}`; return } sure = p; return }
      sel = steer(e, sel, list.length)
    },
  })
}

// ---------- everything in one list ----------
export const FEATURES = [
  ['❗', 'Answer box', 'Answer a waiting AI without leaving your tab', '✦ Menu, or click ❗ in the bar', 'answer'],
  ['📺', 'Camera wall', 'All your AIs live on one screen, click one to go there', '✦ Menu, or click ● ○ in the bar', 'wall'],
  ['🔎', 'Find any chat', 'Search everything you ever typed, in all three AIs', '✦ Menu', 'find'],
  ['📣', 'Shout', 'One message to many AIs at once', '✦ Menu', 'shout'],
  ['⏰', 'Send later', 'When it is done, at a time, or when its limit opens again', '≡ on an AI', 'later'],
  ['🤝', 'Pass it on', "Give one AI's answer to another AI", '≡ on an AI', 'pass'],
  ['📋', 'Copy the last answer', 'The whole answer, clean, ready to paste', '≡ on an AI', '!copy'],
  ['📷', 'Screenshot to it', 'Drag over a part of the screen, it lands in the AI', '≡ on an AI', '!shot'],
  ['💤', 'Nap', 'Frees all memory of an AI and keeps its chat', '≡ on an AI', 'nap'],
  ['🧠', 'Memory', 'What every AI really uses, and napping all idle ones', '✦ Menu, or click memory in the bar', 'memory'],
  ['📊', 'Limits', 'What is left, when it will be full, the best account', '✦ Menu, or click it in the bar', 'limits'],
  ['⏪', 'Save points', 'Save a folder in a second, undo everything an AI did', '≡ on an AI', 'save'],
  ['🔙', 'Reopen', 'Closed an AI by accident? Back with its chat', '✦ Menu', 'closed'],
  ['📦', 'My setup', 'All tabs and AIs back after a restart', '✦ Menu, or ↩ in the bar', 'restore'],
  ['🎁', 'AI Wrapped', 'Your AI life as a show', '✦ Menu', 'wrapped'],
  ['🎨', 'Themes', 'Eight looks, try them by moving over them', '✦ Menu', 'themes'],
]
async function help() {
  let sel = 0
  const i = await show({
    draw({ W, H, hover }) {
      const p = new Page(W, H, hover).head(`${B}Click anything to open it${R} ${T.dim}≡ is on top of every pane, ✦ Menu is at the bottom left${R}`)
      const two = H - p.lines.length - 5 >= FEATURES.length * 2
      p.list(FEATURES, sel, H - p.lines.length - 5, ([icon, name, text, how]) => two ? [right(`  ${icon}  ${B}${name}${R}`, `${T.accent}${how}${R}  `, W), `      ${T.dim}${text}${R}`] : [right(`  ${icon}  ${fitCells(`${B}${name}${R}`, 21)} ${T.dim}${text}${R}`, `${W > 100 ? `${T.accent}${how}${R}` : ''}  `, W)])
      p.down(4)
      p.add(` ${T.dim}The bar counts who works, waits, naps. A pane with a red frame and ❗ in its tab needs you.${R}`)
      p.add(` ${T.dim}The ≡ line shows state, name and how full its memory is. Right click on a name works too.${R}`)
      return p.gap().foot([['Enter  open', 'go'], ['Esc  close', 'close']])
    },
    on(e) {
      const at = clicked(e) >= 0 ? clicked(e) : (e.type === 'key' && e.name === 'enter') || (e.type === 'click' && e.id === 'go') ? sel : -1
      if (at >= 0) return at
      sel = steer(e, sel, FEATURES.length)
    },
  })
  if (i === null) return null
  const what = FEATURES[i][4]
  if (!what.startsWith('!')) return { open: what }
  // These need the screen itself, so they start when the pop-up is gone.
  const ai = (await F.listAis()).find(a => a.pane === pane) || await pickAi('For which AI?')
  if (ai) await F.run('tmux', ['run-shell', '-b', `sleep 0.4; ${F.shq(path.join(F.HERE, 'ai'))} ${what.slice(1)} ${ai.pane}`])
  return null
}

const wrapped = async () => (await import('./wrapped.mjs')).wrapped()
export const SCREENS = { answer: answerBox, wall, memory, nap: napOne, later: sendLater, pass: passOn, shout, limits, themes, closed, restore, find, save: savePoints, wrapped, help }
export async function open(name, from) {
  pane = from
  for (let next = name; next;) {
    const made = await SCREENS[next]()
    // Screens about one AI ask which one when they were opened from a pane without an AI.
    next = made?.open
    if (/^(nap|later|pass|save)$/.test(next || '') && !(await F.listAis()).some(a => a.pane === pane)) { const ai = await pickAi('For which AI?'); if (!ai) return; pane = ai.pane }
  }
}
