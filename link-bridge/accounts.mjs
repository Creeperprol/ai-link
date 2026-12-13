// Usage per account for Radar: Claude, Codex and agy, one entry per sign-in (ai-account: main, 2, @work ...).
//   Claude: the statusline snapshots in ~/.ai-link/usage; a snapshot's session id tells which config dir (account)
//           it came from (<dir>/projects/*/<id>.jsonl).
//   Codex:  the newest session file under each account's CODEX_HOME (~/.codex, ~/.ai-accounts/codex/<name>).
//   agy:    `agy usage --json` answers for the active account only (~/.ai-accounts/agy/current).
// The last values seen are kept in ~/.ai-link/usage-accounts.json so an account that is not running still shows them.
// Which accounts are "in tmux" comes from the environment of the AI process in each tmux pane.
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'

const HOME = os.homedir()
export const ACCOUNTS_ROOT = path.join(HOME, '.ai-accounts')
const CACHE = path.join(HOME, '.ai-link', 'usage-accounts.json')

const dirs = d => { try { return fs.readdirSync(d, { withFileTypes: true }).filter(e => e.isDirectory() || e.isSymbolicLink()).map(e => e.name) } catch { return [] } }

// Config folders per CLI: main first, then ai-account ones.
export function accountHomes(cli, root = ACCOUNTS_ROOT, home = HOME) {
  const main = cli === 'claude' ? path.join(home, '.claude') : cli === 'codex' ? path.join(home, '.codex') : ''
  const out = [{ account: 'main', dir: main }]
  if (cli !== 'agy') for (const n of dirs(path.join(root, cli))) out.push({ account: n, dir: path.join(root, cli, n) })
  return out
}

// Account name from a process environment (CLAUDE_CONFIG_DIR / CODEX_HOME), "main" when unset or not an ai-account.
export function accountFromEnv(cli, env, root = ACCOUNTS_ROOT) {
  const v = cli === 'claude' ? env.CLAUDE_CONFIG_DIR : cli === 'codex' ? env.CODEX_HOME : ''
  if (!v) return 'main'
  const rel = path.relative(path.join(root, cli), v)
  return rel && !rel.startsWith('..') && !rel.includes(path.sep) ? rel : 'main'
}

// "A=1 B=2 /path/cmd" (ps eww) -> env object. Values with spaces are cut at the space; we only need simple paths.
export const envFromPs = text => Object.fromEntries((String(text).match(/\b[A-Z_][A-Z0-9_]*=[^\s]*/g) || []).map(kv => [kv.slice(0, kv.indexOf('=')), kv.slice(kv.indexOf('=') + 1)]))

const sessionAccount = new Map()
export function claudeAccountOf(id, homes = accountHomes('claude')) {
  if (sessionAccount.has(id)) return sessionAccount.get(id)
  for (const h of homes) {
    const proj = path.join(h.dir, 'projects')
    for (const p of dirs(proj)) if (fs.existsSync(path.join(proj, p, `${id}.jsonl`))) { sessionAccount.set(id, h.account); return h.account }
  }
  return 'main'
}

export const shortLimit = n => ({ five_hour: '5h', seven_day: 'wk', week: 'wk', spend_limit: '$', month: 'mo', day: 'dy', '5h': '5h' }[n] || String(n).slice(0, 3))

// Build the account list. Pure: callers pass what they read; cache = previous list (to keep accounts not seen now).
export function buildAccounts({ claude = [], codex = {}, agy = null, inTmux = new Set(), known = [], cache = [], now = Date.now() }) {
  const byKey = new Map(cache.map(a => [`${a.cli}:${a.account}`, { ...a, live: false }]))
  const put = (cli, account, limits, at) => {
    if (!limits.length) return
    const k = `${cli}:${account}`
    const old = byKey.get(k)
    if (!old || (at || 0) >= (old.at || 0)) byKey.set(k, { cli, account, limits, at: at || now, live: true })
  }
  // Claude: freshest snapshot with limits per account.
  for (const s of [...claude].sort((a, z) => (z.at || 0) - (a.at || 0))) {
    const lim = Object.entries(s.rateLimits || {}).filter(([, v]) => v && v.pct != null).map(([k, v]) => ({ name: shortLimit(k), pct: v.pct, resetsAt: v.resetsAt || null }))
    if (lim.length && !byKey.get(`claude:${s.account || 'main'}`)?.live) put('claude', s.account || 'main', lim, s.at)
  }
  for (const [account, u] of Object.entries(codex)) if (u) put('codex', account, u.limits.map(l => ({ ...l, name: shortLimit(l.name) })), u.at)
  if (agy?.limits) {
    // Both windows of each model group (Gemini, Claude+GPT): weekly first, then 5-hour; off = agy switched it off.
    const rank = n => (n === 'week' ? 0 : 1)
    const lim = [...agy.limits].sort((a, z) => a.group.localeCompare(z.group) * -1 || rank(a.name) - rank(z.name))
    put('agy', agy.account || 'main', lim.map(l => ({ group: l.group === 'gemini' ? 'gem' : 'c+g', name: shortLimit(l.name), pct: l.pct, resetsAt: l.resetsAt, ...(l.off ? { off: true } : {}) })), agy.at)
  }
  for (const k of [...inTmux, ...known]) if (!byKey.has(k)) { const i = k.indexOf(':'); const cli = i >= 0 ? k.slice(0, i) : k, account = i >= 0 ? k.slice(i + 1) : ''; byKey.set(k, { cli, account, limits: [], at: 0 }) }
  const order = { claude: 0, codex: 1, agy: 2 }
  return [...byKey.values()]
    .map(a => ({ ...a, inTmux: inTmux.has(`${a.cli}:${a.account}`) }))
    .sort((a, z) => (order[a.cli] ?? 9) - (order[z.cli] ?? 9) || (a.account === 'main' ? -1 : z.account === 'main' ? 1 : a.account.localeCompare(z.account)))
}

export function readCache(file = CACHE) { try { return JSON.parse(fs.readFileSync(file, 'utf8')) } catch { return [] } }
export function writeCache(list, file = CACHE) {
  try {
    fs.mkdirSync(path.dirname(file), { recursive: true })
    const tmp = `${file}.${process.pid}.tmp`
    fs.writeFileSync(tmp, JSON.stringify(list.map(({ cli, account, limits, at, inTmux }) => ({ cli, account, limits, at, inTmux: !!inTmux })), null, 1))
    fs.renameSync(tmp, file)
  } catch {}
}

export const agyAccount = (root = ACCOUNTS_ROOT) => { try { return fs.readFileSync(path.join(root, 'agy', 'current'), 'utf8').trim() || 'main' } catch { return 'main' } }
