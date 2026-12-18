#!/usr/bin/env node
// Tidy a tmux window into the default ai-link layout: radar + room in a left sidebar, the host and
// workers (host first, then in creation order) in an even grid of up to 3 columns on the right.
// Usage: node tmux-tidy.mjs [target-window]   (default: the current window)
import { execFileSync } from 'node:child_process'

const tmux = (...a) => execFileSync('tmux', a, { encoding: 'utf8' }).trim()

export function csum(s) {
  let c = 0
  for (const ch of s) { c = (c >> 1) + ((c & 1) << 15); c = (c + ch.charCodeAt(0)) & 0xffff }
  return c.toString(16).padStart(4, '0')
}

// Split `total` cells into n parts separated by 1-cell borders.
export function split(total, n) {
  const free = total - (n - 1)
  const base = Math.floor(free / n)
  return Array.from({ length: n }, (_, i) => base + (i < free - base * n ? 1 : 0))
}

// Default ai-link layout: radar + room stacked in a left sidebar (sideW columns), the host and workers
// in an even grid of up to maxCols columns on the right. Returns the tmux layout string.
export function buildLayout(W, H, side, main, { sideW = 32, maxCols = 3, host = null, hostShare = 0.42 } = {}) {
  const col = (ids, x, w) => { // ids stacked top to bottom in one column
    if (ids.length === 1) return `${w}x${H},${x},0,${ids[0].slice(1)}`
    const hs = split(H, ids.length)
    let y = 0
    return `${w}x${H},${x},0[${ids.map((id, i) => { const c = `${w}x${hs[i]},${x},${y},${id.slice(1)}`; y += hs[i] + 1; return c }).join(',')}]`
  }
  const grid = (ids, x, w) => { // rows of up to maxCols
    const cols = Math.min(maxCols, Math.max(1, ids.length))
    const rows = []
    for (let i = 0; i < ids.length; i += cols) rows.push(ids.slice(i, i + cols))
    const hs = split(H, rows.length)
    const rowStr = (r, y, h) => {
      if (r.length === 1) return `${w}x${h},${x},${y},${r[0].slice(1)}`
      const ws = split(w, r.length)
      let cx = x
      return `${w}x${h},${x},${y}{${r.map((id, i) => { const c = `${ws[i]}x${h},${cx},${y},${id.slice(1)}`; cx += ws[i] + 1; return c }).join(',')}}`
    }
    if (rows.length === 1) return rowStr(rows[0], 0, H)
    let y = 0
    return `${w}x${H},${x},0[${rows.map((r, i) => { const s = rowStr(r, y, hs[i]); y += hs[i] + 1; return s }).join(',')}]`
  }
  const sw = side.length ? Math.min(sideW, Math.floor(W / 3)) : 0
  if (!main.length) return col(side, 0, W)
  // The host is big: a full-height column taking hostShare of the space right of the sidebar,
  // the workers in a grid (up to 2 columns) beside it.
  const parts = []
  if (side.length) parts.push(col(side, 0, sw))
  let x = side.length ? sw + 1 : 0
  const rest = W - x
  if (host && main.length > 1) {
    const workers = main.filter(id => id !== host)
    const hw = Math.max(40, Math.floor(rest * hostShare))
    parts.push(`${hw}x${H},${x},0,${host.slice(1)}`)
    x += hw + 1
    const savedMax = maxCols
    maxCols = Math.min(2, savedMax)
    parts.push(grid(workers, x, W - x))
    maxCols = savedMax
  } else {
    parts.push(grid(main, x, rest))
  }
  if (parts.length === 1) return parts[0].replace(/^\d+x\d+,\d+,0/, `${W}x${H},0,0`)
  return `${W}x${H},0,0{${parts.join(',')}}`
}

function main() {
  const target = process.argv[2] || tmux('display', '-p', '#{session_name}:#{window_index}')
  const [W, H] = tmux('display', '-p', '-t', target, '#{window_width} #{window_height}').split(' ').map(Number)
  const panes = tmux('list-panes', '-t', target, '-F', '#{pane_id}\t#{pane_start_command}\t#{pane_title}')
    .split('\n').filter(Boolean).map(l => { const [id, cmd = '', title = ''] = l.split('\t'); return { id, cmd, title } })
  if (panes.length < 2) return
  const isSide = p => /tmux-radar|radar\.mjs|room\.mjs|link-room/.test(p.cmd) || /^(radar|room)$/.test(p.title)
  const side = panes.filter(isSide).map(p => p.id)
  const rest = panes.filter(p => !isSide(p))
  // Host (claude window that hosts) first: keep the original pane order otherwise, by numeric id.
  rest.sort((a, b) => Number(a.id.slice(1)) - Number(b.id.slice(1)))
  // The host pane: titled "host", else marked with the @link_host pane option, else none.
  let host = rest.find(p => p.title === 'host')?.id ?? null
  if (!host) {
    try { host = tmux('show-options', '-wqv', '-t', target, '@link_host') || null } catch { host = null }
    if (host && !rest.some(p => p.id === host)) host = null
  }
  if (host) rest.sort((a, b) => (a.id === host ? -1 : b.id === host ? 1 : 0))
  const layout = buildLayout(W, H, side, rest.map(p => p.id), { host })
  tmux('select-layout', '-t', target, `${csum(layout)},${layout}`)
}

if (import.meta.url === `file://${process.argv[1]}`) {
  try { main() } catch (e) { console.error(`tmux-tidy: ${e.message}`); process.exit(1) }
}
