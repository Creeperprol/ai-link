// AI Wrapped: the person's own numbers as a little show. Made from the history files on this computer; no AI is asked and
// nothing leaves it.
import path from 'node:path'
import { claudeDir, readJson, run } from './fleet.mjs'
import { machine, readHistory } from './history.mjs'
import { AI_COLORS, fg, mix } from './themes.mjs'
import { Page, R, B, T, show, strWidth } from './tui.mjs'
import { mascotFor } from './room.mjs'

const STOP = new Set('the and for you that this with have not are was but can your from all its what how use when then just now also will only get got out one into dont don\'t didnt doesnt cant like make made want need them they there here more some any let lets has had been were would should could which who why where does did about after before than too very please pls okay yes link path file users claude codex agy image pasted text lines'.split(' '))
export function stats(history, { tokens = 0, now = Date.now() } = {}) {
  const said = history.filter(m => !machine(m.text) && !/^\[(Pasted|Image)[^\]]*\]$/.test(m.text.trim()))
  if (!said.length) return null
  const by = {}, hours = Array.from({ length: 7 }, () => Array(24).fill(0)), days = new Map(), words = new Map(), chats = new Set()
  let longest = '', chars = 0
  for (const m of said) {
    const d = new Date(m.at), day = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`, text = m.text.replace(/\[Pasted text[^\]]*\]/g, '')
    by[m.cli] = (by[m.cli] || 0) + 1
    hours[(d.getDay() + 6) % 7][d.getHours()]++
    days.set(day, (days.get(day) || 0) + 1)
    chats.add(m.id)
    chars += text.length
    if (text.length > longest.length) longest = text
    for (const w of new Set(text.toLowerCase().match(/\p{L}[\p{L}\p{M}'’]{2,17}/gu) || [])) if (!STOP.has(w)) words.set(w, (words.get(w) || 0) + 1)
  }
  let streak = 0, run = 0, prev = 0
  for (const day of [...days.keys()].sort()) { const t = Math.round(Date.parse(day) / 86400e3); run = t === prev + 1 ? run + 1 : 1; prev = t; streak = Math.max(streak, run) }
  const perHour = hours[0].map((_, h) => hours.reduce((n, r) => n + r[h], 0)), peak = perHour.indexOf(Math.max(...perHour))
  const night = perHour.reduce((n, v, h) => n + (h >= 21 || h < 5 ? v : 0), 0) / said.length, early = perHour.reduce((n, v, h) => n + (h >= 5 && h < 10 ? v : 0), 0) / said.length
  const count = w => said.filter(m => new RegExp(`(^|[^\\p{L}])${w}([^\\p{L}]|$)`, 'iu').test(m.text)).length
  const avg = Math.round(chars / said.length), top = Object.entries(by).sort((a, z) => z[1] - a[1])
  const span = Math.max(1, Math.round((now - said[0].at) / 86400e3))
  const who = night > 0.42 ? 'Midnight' : early > 0.3 ? 'Sunrise' : 'Daylight', how = avg < 60 ? 'Commander' : avg < 160 ? 'Director' : 'Storyteller'
  return { total: said.length, since: said[0].at, span, by: top, hours, peak, streak, days: days.size, busiest: [...days].sort((a, z) => z[1] - a[1])[0], words: [...words].filter(w => w[1] > 1).sort((a, z) => z[1] - a[1]).slice(0, 26), chats: chats.size, avg, longest: longest.length, fix: count('fix'), please: count('(please|pls|plz)'), tokens, persona: `The ${who} ${how}` }
}

// ---------- drawing ----------
const G = { 0: [7, 5, 5, 5, 7], 1: [2, 6, 2, 2, 7], 2: [7, 1, 7, 4, 7], 3: [7, 1, 7, 1, 7], 4: [5, 5, 7, 1, 1], 5: [7, 4, 7, 1, 7], 6: [7, 4, 7, 5, 7], 7: [7, 1, 1, 1, 1], 8: [7, 5, 7, 5, 7], 9: [7, 5, 7, 1, 7], A: [2, 5, 7, 5, 5], I: [7, 2, 2, 2, 7], R: [6, 5, 6, 5, 5], P: [6, 5, 6, 4, 4], E: [7, 4, 6, 4, 7], D: [6, 5, 5, 5, 6], W: [17, 17, 21, 21, 10] }
// Big letters as pixels: [[x, y]] and their width in pixels.
export function big(text) {
  const px = []
  let x = 0
  for (const ch of String(text)) {
    if (ch === ',') { px.push([x, 4], [x, 5]); x += 2; continue }
    const g = G[ch], w = ch === 'W' ? 5 : 3
    if (g) g.forEach((row, y) => { for (let i = 0; i < w; i++) if (row & (1 << (w - 1 - i))) px.push([x + i, y]) })
    x += (g ? w : 2) + 1
  }
  return { px, w: x - 1 }
}
class Canvas {
  constructor(W, H) { this.W = W; this.H = H; this.top = 0; this.cells = Array.from({ length: H }, () => Array(W).fill(null)) }
  put(x, y, text, color = '') {
    x = Math.round(x); y = Math.round(y) + this.top
    if (y < 0 || y >= this.H) return this
    for (const ch of text) { const w = strWidth(ch); if (x >= 0 && x + w <= this.W) { this.cells[y][x] = { ch, color }; if (w === 2) this.cells[y][x + 1] = { ch: '', color } } x += w }
    return this
  }
  center(y, text, color) { return this.put((this.W - strWidth(text)) >> 1, y, text, color) }
  // Big text, two cells per pixel when it fits, coloured left to right.
  title(y, text, a, b, shift = 0) {
    const { px, w } = big(text), s = w * 2 <= this.W - 4 ? 2 : 1, x0 = (this.W - w * s) >> 1
    for (const [x, dy] of px) this.put(x0 + x * s, y + dy, '█'.repeat(s), fg(mix(a, b, Math.abs(((x / w + shift) % 2 + 2) % 2 - 1))))
    return this
  }
  lines() { return this.cells.map(r => { let out = '', cur = ''; for (const c of r) { if (c === null) { if (cur) out += R; cur = ''; out += ' '; continue } if (c.color !== cur) { out += R + c.color; cur = c.color } out += c.ch } return out + R }) }
}
const ease = t => 1 - (1 - Math.min(1, Math.max(0, t))) ** 3
const noise = n => { const x = Math.sin(n * 127.1) * 43758.5453; return x - Math.floor(x) }
const n0 = n => Math.round(n).toLocaleString('en-US')
const DAYS = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']
const NAMES = { claude: 'Claude', codex: 'Codex', agy: 'agy' }
// The background fills the whole page, also where the slide itself starts lower.
const behind = draw => (c, ...rest) => { const { top } = c; c.top = 0; draw(c, ...rest); c.top = top }
const sparkle = behind((c, t, amount = 26) => { for (let i = 0; i < amount; i++) { const p = (noise(i) * 7 + t * (0.25 + noise(i + 50) * 0.4)) % 1; c.put(noise(i + 9) * c.W, noise(i + 99) * c.H, p < 0.33 ? '·' : p < 0.66 ? '✦' : ' ', fg(mix(T.theme.panel, T.theme.accent, 0.25 + 0.5 * p))) } })
const confetti = behind((c, t) => { const cs = [T.theme.accent, T.theme.good, T.theme.busy, T.theme.alarm, ...Object.values(AI_COLORS)]; for (let i = 0; i < 70; i++) { const y = ((noise(i) * 1.6 - 0.8 + t * (0.18 + noise(i + 7) * 0.2)) % 1.2) * c.H; c.put(noise(i + 31) * c.W + Math.sin(t * 2 + i) * 2, y, '▪■◆●'[i % 4], fg(cs[i % cs.length])) } })

export const SLIDES = [
  (c, t, s) => { sparkle(c, t, 40); c.title(5, 'AI WRAPPED', T.theme.accent, T.theme.busy, t * 0.5); c.center(13, `${s.span} days with ${s.by.length} ${s.by.length === 1 ? 'kind' : 'kinds'} of AI`, `${T.text}${B}`).center(15, 'Made on this Mac, from your own messages.', T.dim).center(16, 'Nothing was sent anywhere.', T.dim) },
  (c, t, s) => { sparkle(c, t); c.center(3, 'You sent', T.text).title(6, n0(s.total * ease(t / 1.8)), T.theme.accent, T.theme.good, t * 0.3); c.center(14, 'messages', `${T.text}${B}`); if (t > 1.8) c.center(16, `about ${n0(s.total / s.days)} on every day you worked, in ${n0(s.chats)} chats`, T.dim) },
  (c, t, s) => {
    c.center(2, t > 2.2 ? `${NAMES[s.by[0][0]] || s.by[0][0]} is the one you talk to most` : 'Who did you talk to most?', `${T.text}${B}`)
    const max = s.by[0][1], w = c.W - 34
    s.by.forEach(([cli, n], i) => { const y = 5 + i * 5, k = ease((t - 0.3 * (s.by.length - i)) / 1.8), len = Math.max(1, Math.round((n / max) * w * k)), m = mascotFor(cli).art, col = fg(AI_COLORS[cli] || T.theme.text); m.forEach((l, j) => c.put(3, y + j, j === 1 ? (Math.floor(t * 3 + i) % 4 ? m[1] : m[2]) : j === 2 ? '' : l, col)); c.put(3, y + 2, m[3], col); c.put(3, y + 3, '       ', ''); c.put(12, y, NAMES[cli] || cli, `${col}${B}`).put(12, y + 1, '█'.repeat(len), col).put(13 + len, y + 1, n0(n * k), `${T.text}${B}`) })
  },
  (c, t, s) => {
    const max = Math.max(1, ...s.hours.flat()), x0 = Math.max(6, (c.W - 78) >> 1), shown = t * 16
    c.center(2, `Most messages come at ${String(s.peak).padStart(2, '0')}:00`, `${T.text}${B}`)
    s.hours.forEach((row, d) => { c.put(x0 - 5, 5 + d, DAYS[d], T.dim); row.forEach((v, h) => { if (h < shown) c.put(x0 + h * 3, 5 + d, '██', fg(mix(mix(T.theme.panel, T.theme.text, 0.09), T.theme.accent, v ? 0.25 + 0.75 * (v / max) ** 0.6 : 0))) }) })
    for (let h = 0; h < 24; h += 6) c.put(x0 + h * 3, 12, `${String(h).padStart(2, '0')}:00`, T.dim)
    if (t > 1.8) { const p = s.hours.reduce((n, r) => n + r.reduce((m, v, h) => m + (h >= 21 || h < 5 ? v : 0), 0), 0) / s.total; c.center(15, p > 0.3 ? `${Math.round(p * 100)}% of them after nine in the evening. Sleep is important too.` : 'You mostly work in daylight. Very sensible.', T.dim) }
  },
  (c, t, s) => { sparkle(c, t); c.center(3, 'Your longest streak', T.text).title(6, n0(s.streak * ease(t / 1.4)), T.theme.busy, T.theme.alarm, t * 0.4); c.center(14, s.streak === 1 ? 'day in a row' : 'days in a row', `${T.text}${B}`); if (t > 1.4) c.center(16, `Busiest day: ${new Date(`${s.busiest[0]}T12:00`).toLocaleDateString('en-US', { weekday: 'long', month: 'long', day: 'numeric' })}, ${n0(s.busiest[1])} messages`, T.dim) },
  (c, t, s) => {
    c.center(2, 'Your words', `${T.text}${B}`)
    const cs = [T.theme.accent, T.theme.good, T.theme.busy, T.theme.alarm, ...Object.values(AI_COLORS)], rows = [[]]
    let used = 0
    s.words.forEach(([w, n], i) => { const label = i < 5 ? w.toUpperCase().split('').join(' ') : w, l = strWidth(label) + 4; if (used + l > c.W - 8) { rows.push([]); used = 0 } used += l; rows.at(-1).push({ label, i }) })
    // The biggest in the middle.
    const order = rows.map((r, i) => ({ r, k: i % 2 ? -((i + 1) >> 1) : i >> 1 })).sort((a, z) => a.k - z.k)
    order.forEach(({ r }, y) => { let x = (c.W - r.reduce((n, o) => n + strWidth(o.label) + 4, -4)) >> 1; for (const o of r) { if (t * 9 > o.i) c.put(x, 5 + y * 2, o.label, `${fg(cs[o.i % cs.length])}${o.i < 5 ? B : ''}`); x += strWidth(o.label) + 4 } })
    if (t > 3.2) c.center(c.H - 3, `"${s.words[0][0]}" is number one, in ${n0(s.words[0][1])} messages`, T.dim)
  },
  (c, t, s) => {
    sparkle(c, t, 18)
    const say = [[`${n0(s.avg)} characters`, `is your average message. ${s.avg < 60 ? 'You say it short.' : s.avg < 160 ? 'Clear and to the point.' : 'You like to explain.'}`], [`${n0(s.longest)} characters`, 'was your longest one.'], [`${n0(s.fix)} times`, 'you asked to fix something.'], [`${n0(s.please)} times`, `you said please. ${s.please > s.total / 15 ? 'The AIs like you.' : 'The AIs did it anyway.'}`], ...(s.tokens > 1e5 ? [[`${n0((s.tokens * 0.75) / 80000)} novels`, 'is about how much Claude wrote for you, thinking included.']] : [])]
    say.forEach(([a, b], i) => { if (t > i * 0.9) { const y = 3 + i * 3, x = 6 + Math.round((1 - ease((t - i * 0.9) * 2)) * 20); c.put(x, y, a, `${T.accent}${B}`).put(x, y + 1, b, T.text) } })
  },
  (c, t, s) => {
    confetti(c, t)
    const w = 58, x = (c.W - w) >> 1, box = fg(T.theme.accent), rows = [['messages', n0(s.total)], ['chats', n0(s.chats)], ['favourite', NAMES[s.by[0][0]] || s.by[0][0]], ['best hour', `${String(s.peak).padStart(2, '0')}:00`], ['streak', `${s.streak} days`], ['top word', s.words[0]?.[0] || '-']]
    for (let y = 2; y < 17; y++) c.put(x, y, ' '.repeat(w), '')
    c.put(x, 2, `╭${'─'.repeat(w - 2)}╮`, box).put(x, 16, `╰${'─'.repeat(w - 2)}╯`, box)
    for (let y = 3; y < 16; y++) c.put(x, y, '│', box).put(x + w - 1, y, '│', box)
    c.center(4, 'You are', T.dim)
    const p = s.persona.toUpperCase().split('').join(' ')
    ;[...p].forEach((ch, i) => { if (t * 26 > i) c.put(((c.W - p.length) >> 1) + i, 6, ch, `${fg(mix(T.theme.accent, T.theme.busy, i / p.length))}${B}`) })
    rows.forEach(([k, v], i) => { if (t > 1 + i * 0.2) c.put(x + 12, 8 + i, k, T.dim).put(x + 30, 8 + i, v, `${T.text}${B}`) })
  },
]
const cardText = s => [`My AI Wrapped: ${s.persona}`, `${n0(s.total)} messages in ${n0(s.chats)} chats over ${s.span} days`, `Favourite: ${NAMES[s.by[0][0]] || s.by[0][0]}. Best hour: ${String(s.peak).padStart(2, '0')}:00. Longest streak: ${s.streak} days.`, `Top words: ${s.words.slice(0, 5).map(w => w[0]).join(', ')}`].join('\n')

export async function wrapped() {
  const cache = readJson(path.join(claudeDir(), 'stats-cache.json'))
  const s = stats(readHistory(), { tokens: Object.values(cache?.modelUsage || {}).reduce((n, m) => n + (m.outputTokens || 0), 0) })
  let at = 0, began = Date.now(), note = '', still = false
  const LAST = SLIDES.length - 1, STAY = 7500
  const go = i => { at = Math.max(0, Math.min(LAST, i)); began = Date.now(); note = '' }
  return show({
    every: 70,
    draw({ W, H, hover }) {
      const p = new Page(W, H, hover)
      if (!s) return p.gap((H >> 1) - 1).add(' Nothing to show yet: talk to an AI first.').down(1).foot([['Esc  close', 'close']])
      const t = (Date.now() - began) / 1000, part = Math.floor((W - 14) / SLIDES.length)
      p.add([' ', ...SLIDES.map((_, i) => { const f = i < at ? 1 : i > at ? 0 : at === LAST ? 1 : Math.min(1, (t * 1000) / STAY), n = Math.round(f * (part - 1)); return { t: `${T.accent}${'━'.repeat(n)}${fg(mix(T.theme.panel, T.theme.text, 0.25))}${'━'.repeat(part - 1 - n)}${R} `, id: `go:${i}` } }), ' ', p.button('✕ close', 'close')])
      const c = new Canvas(W, H - 3)
      c.top = Math.max(0, (c.H - 19) >> 1)
      SLIDES[at](c, t, s)
      for (const l of c.lines()) p.add(l, 'next')
      return p.down(1).foot([...(at ? [['◀', 'back']] : []), ...(at < LAST ? [['next ▶', 'next']] : [['↻ again', 'again'], ['copy as text', 'copy']])], note)
    },
    async on(e) {
      if (!s) return
      if (e.type === 'tick') { if (!still && at < LAST && Date.now() - began > STAY) go(at + 1); return }
      const id = e.type === 'click' ? e.id : e.type === 'key' ? { right: 'next', enter: 'next', left: 'back' }[e.name] : e.type === 'text' ? { ' ': 'next', c: 'copy' }[e.text] : ''
      if (e.type === 'click' && e.id.startsWith('go:')) return void go(Number(e.id.slice(3)))
      if (id === 'next' && at < LAST) go(at + 1)
      if (id === 'back') { still = true; go(at - 1) }
      if (id === 'again') { still = false; go(0) }
      if (id === 'copy' && process.platform === 'darwin') { await run('pbcopy', [], { input: cardText(s), env: { ...process.env, LC_CTYPE: 'UTF-8' } }); note = `${T.good}✓ copied${R}` }
    },
  })
}
