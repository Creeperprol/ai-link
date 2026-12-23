// Colour themes for the bottom bar, the pane names, the pop-ups and Radar. Claude stays orange, Codex green and agy blue
// in every theme. The chosen one is kept in ~/.ai-link/extras: theme.json for Radar and the pop-ups, theme.conf for tmux.
import path from 'node:path'
import { DATA, readJson, run, writeFile, writeJson } from './fleet.mjs'

//        bar        panel      text       dim        accent     on accent  good       busy       alarm
const P = {
  midnight: ['Midnight', '#1f2335', '#171927', '#c8d0f0', '#7a82a8', '#bb9af7', '#1a1b26', '#9ece6a', '#e8b866', '#f7768e'],
  ocean: ['Ocean', '#0d2736', '#081a25', '#d5f0fc', '#6f98aa', '#3cc8e8', '#04202b', '#5fe0b0', '#ffd479', '#ff7a85'],
  sunset: ['Sunset', '#33202c', '#211319', '#ffe6d8', '#b08890', '#ff935e', '#2b1216', '#b8d978', '#ffc65c', '#ff5470'],
  forest: ['Forest', '#1c2e21', '#101c14', '#dcefdc', '#82a088', '#7ed07e', '#0d1f12', '#a4e07e', '#e8cf6a', '#ff8a70'],
  candy: ['Candy', '#321d39', '#1f1024', '#ffe6fb', '#ad8bb5', '#ff7ad9', '#2b0a24', '#8cf0c0', '#ffd66b', '#ff5c8a'],
  gold: ['Gold', '#2a2417', '#19150c', '#f6ecd2', '#a3936a', '#f2c14e', '#241a02', '#b5d66b', '#ffb84d', '#ff6f59'],
  mono: ['Mono', '#2b2b2b', '#161616', '#e4e4e4', '#8c8c8c', '#ffffff', '#101010', '#c4c4c4', '#ffffff', '#ff6b6b'],
  paper: ['Paper', '#e6e0d2', '#f5f1e6', '#38342b', '#8a8270', '#b8501f', '#fffaf0', '#4c8238', '#a86f00', '#c0263a'],
}
const KEYS = ['name', 'bar', 'panel', 'text', 'dim', 'accent', 'on', 'good', 'busy', 'alarm']
export const THEMES = Object.entries(P).map(([id, v]) => ({ id, ...Object.fromEntries(KEYS.map((k, i) => [k, v[i]])) }))
export const AI_COLORS = { claude: '#ff8c42', codex: '#3ddc84', agy: '#4aa8ff' }
export const themeOf = id => THEMES.find(t => t.id === id) || THEMES[0]
export const currentTheme = () => themeOf(readJson(path.join(DATA, 'theme.json'))?.id)

export const tmuxOptions = t => KEYS.slice(1).map(k => ['set', '-g', `@c_${k}`, t[k]])
export async function applyTheme(t) {
  writeJson(path.join(DATA, 'theme.json'), { id: t.id })
  writeFile(path.join(DATA, 'theme.conf'), `# the colour theme picked in the ✦ Menu\n${tmuxOptions(t).map(a => a.map(x => (/^#/.test(x) ? `'${x}'` : x)).join(' ')).join('\n')}\n`)
  await showTheme(t)
}
// Only on screen, for the live preview while the mouse moves over the list.
export const showTheme = t => run('tmux', tmuxOptions(t).flatMap((a, i) => (i ? [';', ...a] : a)))

export const rgb = hex => [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16))
export const fg = hex => `\x1b[38;2;${rgb(hex).join(';')}m`
export const bg = hex => `\x1b[48;2;${rgb(hex).join(';')}m`
export const mix = (a, b, f) => { const x = rgb(a), y = rgb(b); return `#${x.map((v, i) => Math.round(v + (y[i] - v) * f).toString(16).padStart(2, '0')).join('')}` }
