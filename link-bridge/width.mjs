// Terminal cell width for the sidebar panes (radar, room). Emoji and CJK take two cells, combining marks and joiners
// none. Counting them as one cell made lines overflow the pane, wrap, and scroll the whole screen down.
// Colours and cursor moves, and links (OSC 8), which tmux passes on in a coloured capture.
const ANSI = /\x1b\[[0-9;?]*[A-Za-z]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)/g
const ZERO = /[\p{M}​-‏⁠︀-️]/u
const WIDE = /\p{Emoji_Presentation}/u

export const stripAnsi = s => String(s).replace(ANSI, '')

export function charWidth(ch) {
  if (ZERO.test(ch)) return 0
  const c = ch.codePointAt(0)
  if (c < 32 || (c >= 0x7f && c < 0xa0)) return 0
  if (WIDE.test(ch)) return 2
  if ((c >= 0x1100 && c <= 0x115f) || (c >= 0x2e80 && c <= 0xa4cf && c !== 0x303f) || (c >= 0xac00 && c <= 0xd7a3) ||
      (c >= 0xf900 && c <= 0xfaff) || (c >= 0xfe30 && c <= 0xfe4f) || (c >= 0xff00 && c <= 0xff60) ||
      (c >= 0xffe0 && c <= 0xffe6) || (c >= 0x1f300 && c <= 0x1faff) || (c >= 0x20000 && c <= 0x3fffd)) return 2
  return 1
}

export const strWidth = s => { let n = 0; for (const ch of stripAnsi(s)) n += charWidth(ch); return n }

// Cut a string (ANSI codes kept) to at most w cells, ending in "…" when it was cut.
export function cutCells(s, w) {
  if (w <= 0) return ''
  s = String(s)
  if (strWidth(s) <= w) return s
  let out = '', seen = 0
  for (const part of s.split(/(\x1b\[[0-9;?]*[A-Za-z])/)) {
    if (/^\x1b\[/.test(part)) { out += part; continue }
    for (const ch of part) {
      const cw = charWidth(ch)
      if (seen + cw > w - 1) return out + '…\x1b[0m'
      out += ch
      seen += cw
    }
  }
  return out + '…\x1b[0m'
}

// Cut, then pad with spaces to exactly w cells.
export const fitCells = (s, w) => { const c = cutCells(s, w); return c + ' '.repeat(Math.max(0, w - strWidth(c))) }
