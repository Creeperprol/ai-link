// A small toolkit for the ai-link pop-ups: full-screen drawing without flicker, mouse (click, hover, wheel), keys, text
// fields and lists. A screen is one draw() that returns a Page and one on() that gets events. Dependency-free.
import { AI_COLORS, bg, currentTheme, fg, mix } from './themes.mjs'
import { charWidth, cutCells, fitCells, strWidth, stripAnsi } from './width.mjs'

export { strWidth, cutCells, fitCells }
export const R = '\x1b[0m', B = '\x1b[1m', I = '\x1b[3m'

// Colours of the current theme as ready escape codes.
export const T = {}
export function useTheme(t = currentTheme()) {
  Object.assign(T, { theme: t, text: fg(t.text), dim: fg(t.dim), accent: fg(t.accent), good: fg(t.good), busy: fg(t.busy), alarm: fg(t.alarm), pill: `${bg(t.accent)}${fg(t.on)}${B}`, soft: `${bg(mix(t.panel, t.accent, 0.22))}${fg(t.text)}`, quiet: `${bg(mix(t.panel, t.text, 0.12))}${fg(t.text)}` })
  return T
}
useTheme()
export const cliColor = cli => fg(AI_COLORS[cli] || T.theme.text)
export const STATE = {
  needs: () => `${T.alarm}${B}❗${R}`, limit: () => `${T.alarm}⊘ ${R}`, working: () => `${T.busy}● ${R}`, idle: () => `${T.good}○ ${R}`, nap: () => '💤', gone: () => `${T.dim}× ${R}`,
}
export const stateWord = { needs: 'needs you', limit: 'out of limit', working: 'working', idle: 'idle', nap: 'napping', gone: 'closed' }

export function wrap(text, width) {
  const out = []
  for (const para of String(text).split('\n')) {
    let line = ''
    for (let word of para.split(' ')) {
      while (strWidth(word) > width) {
        if (line) { out.push(line); line = '' }
        let cut = '', n = 0
        for (const ch of word) { n += charWidth(ch); if (n > width) break; cut += ch }
        out.push(cut)
        word = word.slice(cut.length)
      }
      if (!line) line = word
      else if (strWidth(line) + 1 + strWidth(word) <= width) line += ` ${word}`
      else { out.push(line); line = word }
    }
    out.push(line)
  }
  return out
}
export const pad = (s, w) => fitCells(s, w)
export const right = (l, r, w) => { const rw = strWidth(r); const left = cutCells(l, Math.max(0, w - rw - 1)); return left + ' '.repeat(Math.max(1, w - strWidth(left) - rw)) + r }
export const meter = (f, w, color) => { const n = Math.max(0, Math.min(w * 8, Math.round(f * w * 8))), full = n >> 3; return `${color}${'█'.repeat(full)}${n % 8 ? ' ▏▎▍▌▋▊▉'[n % 8] : ''}${R}${fg(mix(T.theme.panel, T.theme.text, 0.2))}${'·'.repeat(Math.max(0, w - full - (n % 8 ? 1 : 0)))}${R}` }

// The lines of one frame and what can be clicked in them.
export class Page {
  constructor(W, H, hover = '') { this.W = W; this.H = H; this.hover = hover; this.lines = []; this.hits = [] }
  // A line from pieces: a string, or { t: text, id: what a click on it means }. `id` makes the whole line clickable.
  add(parts = '', id = '') {
    let x = 0, s = ''
    for (const p of Array.isArray(parts) ? parts : [parts]) {
      const t = typeof p === 'string' ? p : p.t, w = strWidth(t)
      if (p.id) this.hits.push({ y: this.lines.length, x0: x, x1: x + w - 1, id: p.id })
      s += t
      x += w
    }
    if (id) this.hits.push({ y: this.lines.length, x0: 0, x1: this.W - 1, id })
    this.lines.push(s)
    return this
  }
  gap(n = 1) { for (let i = 0; i < n; i++) this.lines.push(''); return this }
  // Empty lines until `keep` lines are left at the bottom.
  down(keep) { while (this.lines.length < this.H - keep) this.lines.push(''); this.lines.length = Math.max(0, Math.min(this.lines.length, this.H - keep)); this.hits = this.hits.filter(h => h.y < this.lines.length); return this }
  button(label, id, { on = false, quiet = true } = {}) { return { t: `${on || this.hover === id ? T.pill : quiet ? T.quiet : T.soft} ${label} ${R}`, id } }
  // First line of every pop-up: a sentence on the left, a close button on the right.
  head(text) { const b = this.button('✕ close', 'close'); const left = cutCells(` ${text}`, this.W - 12); return this.add([left, ' '.repeat(Math.max(1, this.W - strWidth(left) - 10)), b]).gap() }
  // The bottom line: buttons that can also be pressed as keys.
  foot(buttons, note = '') { const parts = [' ']; for (const [label, id] of buttons) parts.push(this.button(label, id), ' '); if (note) parts.push(`${T.dim}${note}${R}`); return this.add(parts) }
  // Rows of a list with one marked; long lists scroll so the marked row stays in view. row(item, marked) gives its lines.
  list(items, sel, height, row, id = 'row') {
    const blocks = items.map((it, i) => row(it, i === sel || this.hover === `${id}:${i}`, i))
    let top = 0
    const size = (a, b) => blocks.slice(a, b).reduce((n, x) => n + x.length, 0)
    while (top < sel && size(top, sel + 1) > height) top++
    const end = this.lines.length + height
    for (let i = top; i < blocks.length && this.lines.length + blocks[i].length <= end; i++) {
      const marked = i === sel || this.hover === `${id}:${i}`
      for (const l of blocks[i]) this.add(marked ? `${T.soft}${fitCells(l.replaceAll(R, `${R}${T.soft}`), this.W)}${R}` : l, `${id}:${i}`)
    }
    while (this.lines.length < end) this.lines.push('')
    return this
  }
}

// One line of typed text with a cursor.
export class Field {
  constructor(text = '') { this.set(text) }
  set(text) { this.chars = [...text]; this.at = this.chars.length; return this }
  get text() { return this.chars.join('') }
  // true when the event was typing
  on(e) {
    if (e.type === 'text') { const add = [...e.text.replace(/\r\n?/g, '\n')]; this.chars.splice(this.at, 0, ...add); this.at += add.length; return true }
    if (e.type !== 'key') return false
    if (e.name === 'backspace') { if (this.at) this.chars.splice(--this.at, 1); return true }
    if (e.name === 'delete') { this.chars.splice(this.at, 1); return true }
    if (e.name === 'left') { this.at = Math.max(0, this.at - 1); return true }
    if (e.name === 'right') { this.at = Math.min(this.chars.length, this.at + 1); return true }
    if (e.name === 'home') { this.at = 0; return true }
    if (e.name === 'end') { this.at = this.chars.length; return true }
    if (e.name === 'ctrl-u') { this.set(''); return true }
    if (e.name === 'ctrl-w') { let i = this.at; while (i && this.chars[i - 1] === ' ') i--; while (i && this.chars[i - 1] !== ' ') i--; this.chars.splice(i, this.at - i); this.at = i; return true }
    return false
  }
  // The lines to show, wrapped, with the cursor drawn in; the last `max` lines around it.
  draw(width, { placeholder = '', max = 3, focus = true } = {}) {
    if (!this.chars.length) return [`${focus ? `\x1b[7m \x1b[27m` : ''}${T.dim}${cutCells(placeholder, width - 1)}${R}`]
    const lines = [''], cell = [0]
    let cursor = 0
    this.chars.forEach((ch, i) => {
      const w = ch === '\n' ? 0 : charWidth(ch)
      if (ch === '\n' || cell.at(-1) + w > width - 1) { lines.push(''); cell.push(0) }
      if (i === this.at) cursor = lines.length - 1
      const put = i === this.at && focus ? `\x1b[7m${ch === '\n' ? ' ' : ch}\x1b[27m` : ch === '\n' ? '' : ch
      lines[lines.length - 1] += put
      cell[cell.length - 1] += w
    })
    if (this.at >= this.chars.length) { cursor = lines.length - 1; if (focus) lines[cursor] += '\x1b[7m \x1b[27m' }
    const from = Math.max(0, Math.min(cursor - max + 1, lines.length - max))
    return lines.slice(from, from + max).map(l => `${T.text}${l}${R}`)
  }
}

const KEY = { A: 'up', B: 'down', C: 'right', D: 'left', H: 'home', F: 'end', Z: 'shift-tab' }
const TILDE = { 1: 'home', 3: 'delete', 4: 'end', 5: 'pageup', 6: 'pagedown', 7: 'home', 8: 'end' }
const CTRL = { '\r': 'enter', '\n': 'enter', '\t': 'tab', '\x7f': 'backspace', '\b': 'backspace', '\x03': 'ctrl-c', '\x15': 'ctrl-u', '\x17': 'ctrl-w', '\x01': 'home', '\x05': 'end' }
// Raw terminal input -> events. `rest` is an unfinished sequence to put in front of the next chunk.
export function parseInput(s) {
  const events = []
  while (s) {
    let m
    if ((m = /^\x1b\[<(\d+);(\d+);(\d+)([Mm])/.exec(s))) {
      const b = Number(m[1]), at = { x: m[2] - 1, y: m[3] - 1 }
      if (b === 64 || b === 65) events.push({ type: 'wheel', d: b === 64 ? -1 : 1, ...at })
      else if (b & 32) events.push({ type: 'move', ...at })
      else if (m[4] === 'M' && b === 0) events.push({ type: 'press', ...at })
    } else if ((m = /^\x1b\[200~([\s\S]*?)\x1b\[201~/.exec(s))) events.push({ type: 'text', text: m[1], pasted: true })
    else if (s.startsWith('\x1b[200~')) return { events, rest: s }
    else if ((m = /^\x1b(?:\[|O)[\d;]*([ABCDHFZ])/.exec(s))) events.push({ type: 'key', name: KEY[m[1]] })
    else if ((m = /^\x1b\[(\d+)(?:;\d+)?~/.exec(s))) { if (TILDE[m[1]]) events.push({ type: 'key', name: TILDE[m[1]] }) }
    else if ((m = /^\x1b\[[\d;<?]*$/.exec(s)) && s.length > 1) return { events, rest: s }
    else if ((m = /^\x1b\[[\d;?]*[A-Za-z]/.exec(s))) { /* not used here */ }
    else if (s[0] === '\x1b') { m = ['\x1b']; events.push({ type: 'key', name: 'esc' }) }
    else if (CTRL[s[0]]) { m = [s[0]]; events.push({ type: 'key', name: CTRL[s[0]] }) }
    else if ((m = /^[^\x00-\x1f\x7f]+/.exec(s))) events.push({ type: 'text', text: m[0] })
    else m = [s[0]]
    s = s.slice(m[0].length)
  }
  return { events, rest: '' }
}

// Runs a screen until on() returns something other than undefined, and gives that back. Esc and the close button give null.
//   draw({ W, H, hover }) -> Page     on(event, redraw) -> undefined | result     every: milliseconds between tick events
//   start(redraw): work that goes on while the first page is already there
let opened = false
export async function show({ draw, on = () => undefined, every = 0, start }) {
  const { stdin, stdout } = process
  if (!opened) {
    opened = true
    stdout.write('\x1b[?1049h\x1b[?25l\x1b[?7l\x1b[?1003h\x1b[?1006h\x1b[?2004h')
    if (stdin.isTTY) stdin.setRawMode(true)
    process.on('exit', () => stdout.write('\x1b[?1003l\x1b[?1000l\x1b[?1006l\x1b[?2004l\x1b[?7h\x1b[?25h\x1b[?1049l'))
    for (const sig of ['SIGTERM', 'SIGHUP', 'SIGINT']) process.on(sig, () => process.exit(0))
  }
  let shown = [], hits = [], hover = '', at = null, rest = '', timer, done = false, waiting = false
  const paint = () => {
    if (done) return
    const W = stdout.columns || 80, H = stdout.rows || 24
    const page = draw({ W, H, hover })
    hits = page.hits
    const lines = Array.from({ length: H }, (_, i) => fitCells(page.lines[i] || '', W))
    if (shown.length !== lines.length || shown.W !== W) { shown = []; stdout.write('\x1b[2J') }
    let out = ''
    lines.forEach((l, i) => { if (l !== shown[i]) out += `\x1b[${i + 1};1H${T.text}${l.replaceAll(R, `${R}${T.text}`)}${R}` })
    shown = lines
    shown.W = W
    if (out) stdout.write(`\x1b[?2026h${out}\x1b[?2026l`)
    // What is under a resting mouse can change when the page does.
    const now = at ? hitAt(at) : ''
    if (now !== hover) { hover = now; if (!waiting) { waiting = true; setImmediate(() => { waiting = false; paint() }) } }
  }
  // The last one added wins, so a button on a clickable line is the button.
  const hitAt = ({ x, y }) => { const f = hits.filter(h => h.y === y && x >= h.x0 && x <= h.x1); return (f.sort((a, z) => (a.x1 - a.x0) - (z.x1 - z.x0))[0] || {}).id || '' }
  return new Promise((resolve, reject) => {
    const finish = v => { if (done) return; done = true; clearInterval(timer); stdin.off('data', data); stdout.off('resize', resize); stdin.pause(); resolve(v) }
    const send = async e => {
      if (done) return
      if (e.type === 'move') { at = e; const h = hitAt(e); if (h === hover) return; hover = h; e = { type: 'hover', id: h } }
      if (e.type === 'press') { at = e; const id = hitAt(e); if (!id) return; if (id === 'close') return finish(null); e = { type: 'click', id } }
      if (e.type === 'key' && e.name === 'ctrl-c') return finish(null)
      const v = await on(e, paint)
      if (v !== undefined) return finish(v)
      if (e.type === 'key' && e.name === 'esc') return finish(null)
      paint()
    }
    let queue = Promise.resolve()
    const push = e => { queue = queue.then(() => send(e)).catch(err => { done = true; reject(err) }) }
    const data = buf => { const p = parseInput(rest + buf.toString()); rest = p.rest; p.events.forEach(push) }
    const resize = () => { shown = []; paint() }
    stdin.on('data', data)
    stdin.resume()
    stdout.on('resize', resize)
    if (every) timer = setInterval(() => push({ type: 'tick' }), every)
    paint()
    start?.(paint)
  })
}
// Moves the marked row for arrows, wheel and hover; returns the new index.
export const steer = (e, sel, count, id = 'row') => {
  if (!count) return 0
  const d = e.type === 'wheel' ? e.d : e.type === 'key' ? { up: -1, down: 1, pageup: -8, pagedown: 8 }[e.name] || 0 : 0
  if (e.type === 'hover' && e.id?.startsWith(`${id}:`)) return Number(e.id.slice(id.length + 1))
  return Math.max(0, Math.min(count - 1, sel + d))
}
export const clicked = (e, id = 'row') => (e.type === 'click' && e.id.startsWith(`${id}:`) ? Number(e.id.slice(id.length + 1)) : -1)
// A short message for one or two seconds, then the pop-up closes.
export async function toast(text, { ms = 1400, tone = T.good } = {}) {
  const until = Date.now() + ms
  await show({ every: 100, draw: ({ W, H }) => { const p = new Page(W, H).gap(Math.max(0, (H >> 1) - 1)); for (const l of wrap(text, W - 8)) p.add(`${' '.repeat(Math.max(0, (W - strWidth(l)) >> 1))}${tone}${B}${l}${R}`); return p }, on: () => (Date.now() > until ? true : undefined) })
}
export { stripAnsi }
