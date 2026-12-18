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

// The picture per CLI: Claude Code's mascot, the Antigravity and Codex logos (assets/), the drawn mascot otherwise.
const LOGOS = { claude: 'claude-code.png', agy: 'antigravity.png', codex: 'codex.png' }
export const mascotImage = cli => {
  const logo = LOGOS[cli] && path.join(HERE, '..', 'assets', LOGOS[cli])
  if (logo && fs.existsSync(logo)) return logo
  const f = path.join(HERE, 'mascots', `${['claude', 'codex', 'agy'].includes(cli) ? cli : 'other'}.png`)
  return fs.existsSync(f) ? f : ''
}

// A different macOS sound per CLI, so you can tell who it is without looking (names from /System/Library/Sounds).
export const SOUNDS = { claude: 'Glass', codex: 'Pop', agy: 'Submarine', other: 'Tink' }
// The user can change them in ~/.ai-link/notify-sounds.json ({"claude":"Glass","codex":"Pop","agy":"Submarine"}).
export const soundFor = cli => {
  try {
    const j = JSON.parse(fs.readFileSync(path.join(process.env.HOME || '', '.ai-link', 'notify-sounds.json'), 'utf8'))
    if (j && typeof j[cli] === 'string' && j[cli]) return j[cli]
  } catch {}
  return SOUNDS[cli] || SOUNDS.other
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
    cli,
    image: mascotImage(cli),
    sound: soundFor(cli),
    group: `ai-link-${pane || name}`,
    jump: pane ? `${shq(TMUX)} select-window -t ${shq(where || pane)} ; ${shq(TMUX)} select-pane -t ${shq(pane)}` : '',
  }
}

export const appleScriptFor = n => `display notification ${JSON.stringify(n.message)} with title ${JSON.stringify(n.title)} subtitle ${JSON.stringify(n.subtitle)} sound name ${JSON.stringify(n.sound || soundFor())}`

export function terminalNotifierArgs(n) {
  const a = ['-title', n.title, '-subtitle', n.subtitle, '-message', n.message, '-group', n.group, '-sound', n.sound || soundFor(), '-activate', 'com.apple.Terminal']
  if (n.image) a.push('-contentImage', n.image, '-appIcon', n.image)
  if (n.jump) a.push('-execute', n.jump)
  return a
}

// Room notifications: an AI answered you, a meeting paused for you, or the minutes / result file is ready.
// A click jumps to the room pane. ROOM_NOTIFY=0 turns them off.
export function buildRoomNotification({ event, label = 'Room', result = 'result', name = '', cli = '', text = '', pane = '', file = '' }) {
  const face = mascotFor(cli).art[1].trim()
  const short = s => { const t = String(s || '').replace(/\s+/g, ' ').trim(); return t.length > 180 ? t.slice(0, 179) + '…' : t }
  const n = event === 'reply' ? { title: `${face} ${name} answered you`, message: short(text) || '(empty)' }
    : event === 'paused' ? { title: `${face} Meeting paused`, message: 'The AIs are waiting for you: say something to keep going' }
    : { title: `${face} ${result[0].toUpperCase()}${result.slice(1)} ready`, message: short(text) || path.basename(file || '') || 'Done' }
  return {
    ...n,
    subtitle: ['Room', label, file ? path.basename(file) : ''].filter(Boolean).join(' · '),
    cli,
    image: mascotImage(cli),
    sound: soundFor(cli),
    group: `ai-link-room-${event}`,
    jump: pane ? `${shq(TMUX)} select-window -t ${shq(pane)} ; ${shq(TMUX)} select-pane -t ${shq(pane)}` : '',
  }
}

export function notifyRoom(info, opts = {}) {
  if (process.env.ROOM_NOTIFY === '0' || process.platform !== 'darwin') return null
  return send(buildRoomNotification(info), opts)
}

export function notifyCrew(info, opts = {}) {
  if (process.env.RADAR_NOTIFY === '0' || process.platform !== 'darwin') return null
  return send(buildNotification(info), opts)
}

// Each AI's own notifier app (make-notifier.sh) carries its logo; terminal-notifier ignores -appIcon otherwise.
const APP_FOR = { claude: 'ai-link-notifier', codex: 'ai-link-codex', agy: 'ai-link-agy' }
export const appNotifier = cli => {
  const f = path.join(process.env.HOME || '', '.ai-link', `${APP_FOR[cli] || APP_FOR.claude}.app`, 'Contents', 'MacOS', 'terminal-notifier')
  return fs.existsSync(f) ? f : ''
}

function send(n, { exec = execFile, notifier = appNotifier(n.cli) || NOTIFIER } = {}) {
  const plain = () => exec('osascript', ['-e', appleScriptFor(n)], () => {})
  // terminal-notifier exits non-zero until it is allowed in System Settings > Notifications: fall back to the text mascot.
  if (notifier) exec(notifier, terminalNotifierArgs(n), err => { if (err) plain() })
  else plain()
  return n
}
