// Mac notifications with the AI's mascot when a Claude, Codex or agy pane finishes a turn or needs you.
// Radar calls notifyCrew on each working -> idle / waiting change it sees. With terminal-notifier
// (brew install terminal-notifier) the notification shows the mascot picture (mascots/<cli>.png) and a click jumps to
// the pane; without it, osascript shows the text mascot in the title. RADAR_NOTIFY=0 turns them off.
import { execFile } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { mascotFor } from './room.mjs'

const HERE = path.dirname(fileURLToPath(import.meta.url))
const NOTIFIER = ['/opt/homebrew/bin/terminal-notifier', '/usr/local/bin/terminal-notifier'].find(f => fs.existsSync(f)) || ''
const TMUX = ['/opt/homebrew/bin/tmux', '/usr/local/bin/tmux'].find(f => fs.existsSync(f)) || 'tmux'

export const mascotImage = cli => {
  const f = path.join(HERE, 'mascots', `${['claude', 'codex', 'agy'].includes(cli) ? cli : 'other'}.png`)
  return fs.existsSync(f) ? f : ''
}

// What the pane is about: its title without spinner and status glyphs ("✳ Fix login" -> "Fix login").
export const cleanTitle = t => String(t || '').replace(/^[^\p{L}\p{N}]+/u, '').replace(/\s*\|\s*\S+$/, '').trim()

const shq = s => `'${String(s).replace(/'/g, "'\\''")}'`

export function buildNotification({ cli, name, state, title = '', pane = '', where = '' }) {
  const face = mascotFor(cli).art[1].trim()
  const what = state === 'waiting' ? 'needs you' : 'finished'
  const topic = cleanTitle(title)
  const isHost = /\.local$|^[\w-]+$/.test(topic) && !/\s/.test(topic) // a bare hostname is not a topic
  return {
    title: `${face} ${name} ${what}`,
    subtitle: [cli, pane, where].filter(Boolean).join(' · '),
    message: topic && !isHost ? topic : state === 'waiting' ? 'Waiting for your answer' : 'Done, ready for the next task',
    image: mascotImage(cli),
    group: `ai-link-${pane || name}`,
    jump: pane ? `${shq(TMUX)} select-window -t ${shq(where || pane)} ; ${shq(TMUX)} select-pane -t ${shq(pane)}` : '',
  }
}

export const appleScriptFor = n => `display notification ${JSON.stringify(n.message)} with title ${JSON.stringify(n.title)} subtitle ${JSON.stringify(n.subtitle)} sound name "Glass"`

export function terminalNotifierArgs(n) {
  const a = ['-title', n.title, '-subtitle', n.subtitle, '-message', n.message, '-group', n.group, '-sound', 'Glass', '-activate', 'com.apple.Terminal']
  if (n.image) a.push('-contentImage', n.image, '-appIcon', n.image)
  if (n.jump) a.push('-execute', n.jump)
  return a
}

export function notifyCrew(info, { exec = execFile, notifier = NOTIFIER } = {}) {
  if (process.env.RADAR_NOTIFY === '0' || process.platform !== 'darwin') return null
  const n = buildNotification(info)
  const plain = () => exec('osascript', ['-e', appleScriptFor(n)], () => {})
  // terminal-notifier exits non-zero until it is allowed in System Settings > Notifications: fall back to the text mascot.
  if (notifier) exec(notifier, terminalNotifierArgs(n), err => { if (err) plain() })
  else plain()
  return n
}
