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

export function formatPlan(cli, raw = '', limits = []) {
  const s = String(raw || '').trim().toLowerCase()
  if (cli === 'claude') {
    if (s.includes('max_20x') || s.includes('20x')) return 'Max 20x'
    if (s.includes('max_5x') || s.includes('5x')) return 'Max 5x'
    if (s.includes('max')) return 'Max'
    if (s.includes('pro')) return 'Pro'
    if (s.includes('team')) return 'Team'
    if (s.includes('enterprise')) return 'Enterprise'
    if (s.includes('free')) return 'Free'
    return raw ? String(raw).trim() : ''
  }
  if (cli === 'codex') {
    if (s === 'free') return 'Free'
    if (s === 'plus') return 'Plus'
    if (s === 'pro') return 'Pro'
    if (s === 'team') return 'Team'
    if (s === 'enterprise') return 'Enterprise'
    return raw ? String(raw).trim() : ''
  }
  if (cli === 'agy') {
    if (s.includes('ultra')) return 'AI Ultra'
    if (s.includes('pro')) return 'AI Pro'
    if (s.includes('starter') || s.includes('free')) return 'Starter'
    if (Array.isArray(limits) && limits.length > 0) {
      return limits.some(l => l?.group === 'c+g') ? 'AI Pro' : 'Starter'
    }
    return raw ? String(raw).trim() : ''
  }
  return raw ? String(raw).trim() : ''
}

export function readClaudePlan(account, root = ACCOUNTS_ROOT, home = HOME) {
  const file = account === 'main' ? path.join(home, '.claude.json') : path.join(root, 'claude', account, '.claude.json')
  try {
    // .claude.json can be large and is asked for on every Radar draw: parse it again only when it changed.
    const { mtimeMs, size } = fs.statSync(file)
    const hit = planCache.get(file)
    if (hit && hit.mtimeMs === mtimeMs && hit.size === size) return hit.plan
    const plan = planOf(JSON.parse(fs.readFileSync(file, 'utf8'))?.oauthAccount || {})
    planCache.set(file, { mtimeMs, size, plan })
    return plan
  } catch {
    return ''
  }
}
const planCache = new Map()
function planOf(o) {
  for (const raw of [o.organizationRateLimitTier, o.seatTier, o.organizationType]) {
    const p = formatPlan('claude', raw)
    if (['Max 20x', 'Max 5x', 'Max', 'Pro', 'Team', 'Enterprise', 'Free'].includes(p)) return p
  }
  return ''
}

// Build the account list. Pure: callers pass what they read; cache = previous list (to keep accounts not seen now).
export function buildAccounts({ claude = [], codex = {}, agy = null, inTmux = new Set(), known = [], cache = [], removed = new Set(), now = Date.now() }) {
  const byKey = new Map(cache.map(a => [`${a.cli}:${a.account}`, { ...a, live: false }]))
  const put = (cli, account, limits, at, rawPlan = '') => {
    if (!limits.length) return
    const k = `${cli}:${account}`
    const old = byKey.get(k)
    const plan = formatPlan(cli, rawPlan, limits) || old?.plan || ''
    if (!old || (at || 0) >= (old.at || 0)) byKey.set(k, { cli, account, limits, at: at || now, live: true, ...(plan ? { plan } : {}) })
    else if (plan && !old.plan) old.plan = plan
  }
  // Claude: freshest snapshot with limits per account.
  for (const s of [...claude].sort((a, z) => (z.at || 0) - (a.at || 0))) {
    const lim = Object.entries(s.rateLimits || {}).filter(([, v]) => v && v.pct != null).map(([k, v]) => ({ name: shortLimit(k), pct: v.pct, resetsAt: v.resetsAt || null }))
    if (lim.length && !byKey.get(`claude:${s.account || 'main'}`)?.live) put('claude', s.account || 'main', lim, s.at, s.plan || '')
  }
  for (const [account, u] of Object.entries(codex)) if (u) put('codex', account, u.limits.map(l => ({ ...l, name: shortLimit(l.name) })), u.at, u.plan || '')
  if (agy?.limits) {
    // Both windows of each model group (Gemini, Claude+GPT): weekly first, then 5-hour; off = agy switched it off.
    const rank = n => (n === 'week' ? 0 : 1)
    const lim = [...agy.limits].sort((a, z) => a.group.localeCompare(z.group) * -1 || rank(a.name) - rank(z.name))
    put('agy', agy.account || 'main', lim.map(l => ({ group: l.group === 'gemini' ? 'gem' : 'c+g', name: shortLimit(l.name), pct: l.pct, resetsAt: l.resetsAt, ...(l.off ? { off: true } : {}) })), agy.at, agy.plan || '')
  }
  for (const k of [...inTmux, ...known]) if (!byKey.has(k)) { const i = k.indexOf(':'); const cli = i >= 0 ? k.slice(0, i) : k, account = i >= 0 ? k.slice(i + 1) : ''; byKey.set(k, { cli, account, limits: [], at: 0 }) }
  const order = { claude: 0, codex: 1, agy: 2 }
  // Accounts removed from HR stay gone, even though the cache and old snapshots still name them,
  // unless a session is running on one right now.
  for (const k of removed) if (!inTmux.has(k)) byKey.delete(k)
  return [...byKey.values()]
    .map(a => {
      const plan = a.plan || (a.cli === 'claude' ? readClaudePlan(a.account) : formatPlan(a.cli, '', a.limits))
      return { ...a, ...(plan ? { plan } : {}), inTmux: inTmux.has(`${a.cli}:${a.account}`) }
    })
    .sort((a, z) => (order[a.cli] ?? 9) - (order[z.cli] ?? 9) || (a.account === 'main' ? -1 : z.account === 'main' ? 1 : a.account.localeCompare(z.account)))
}

// "cli:account" keys removed from the HR room (written by the Mac app; ~/.ai-link/removed-accounts.json).
export const REMOVED = path.join(HOME, '.ai-link', 'removed-accounts.json')
export function readRemoved(file = REMOVED) { try { const a = JSON.parse(fs.readFileSync(file, 'utf8')); return new Set(Array.isArray(a) ? a.map(String) : []) } catch { return new Set() } }

export function readCache(file = CACHE) { try { return JSON.parse(fs.readFileSync(file, 'utf8')) } catch { return [] } }
export function writeCache(list, file = CACHE) {
  try {
    fs.mkdirSync(path.dirname(file), { recursive: true })
    const tmp = `${file}.${process.pid}.tmp`
    fs.writeFileSync(tmp, JSON.stringify(list.map(({ cli, account, limits, at, inTmux, plan }) => ({ cli, account, limits, at, inTmux: !!inTmux, ...(plan ? { plan } : {}) })), null, 1))
    fs.renameSync(tmp, file)
  } catch {}
}

// Which account an `agy usage` answer belongs to. The `current` file can change mid-call (another
// window running `agy 3` swaps logins), so: the account must be the same before and after the call,
// and when the live login's email is known it wins (matched against agy-emails.json). null = unsure, drop it.
export function agyUsageAccount({ before, after, liveEmail = '', emails = {} }) {
  if (!before || before !== after) return null
  const live = String(liveEmail || '').toLowerCase()
  if (!live) return before
  const saved = String(emails[before] || '').toLowerCase()
  if (!saved || saved === live) return before
  const owner = Object.entries(emails).find(([, e]) => String(e || '').toLowerCase() === live)
  return owner ? owner[0] : null
}

export const agyAccount = (root = ACCOUNTS_ROOT) => { try { return fs.readFileSync(path.join(root, 'agy', 'current'), 'utf8').trim() || 'main' } catch { return 'main' } }

export const ACCOUNT_CLIS = ['claude', 'codex', 'agy']
export const isValidAccountName = name => typeof name === 'string' && /^[A-Za-z0-9_-]{1,24}$/.test(name)

export function parseAgyKeychain(dumpText) {
  const out = new Set()
  for (const rec of String(dumpText || '').split(/^keychain:/m)) {
    if (!/"svce"<blob>="ai-account\.agy"/.test(rec)) continue
    const m = rec.match(/"acct"<blob>="([^"]+)"/)
    if (m && isValidAccountName(m[1])) out.add(m[1])
  }
  return [...out].sort()
}

export function nextAccountName(existing = []) {
  const used = new Set((existing || []).map(String))
  let n = 2
  while (used.has(String(n))) n++
  return String(n)
}

export function accountCliArg(account) {
  if (!account || account === 'main') return ''
  if (/^\d{1,2}$/.test(account) && account !== '1') return account
  return '@' + account
}

export function accountLaunchCommand(cli, account = 'main') {
  if (!ACCOUNT_CLIS.includes(cli)) return ''
  if (account !== 'main' && !isValidAccountName(account)) return ''
  const arg = accountCliArg(account)
  const unset = cli === 'claude'
    ? 'unset CLAUDECODE CLAUDE_CODE_CHILD_SESSION CLAUDE_CODE_SESSION_ID CLAUDE_CODE_SESSION_ATTENDED CLAUDE_CODE_ENTRYPOINT; '
    : ''
  const extra = cli === 'codex' ? ' -c "mcp_servers.link.env.LINK_PANE=\\"$TMUX_PANE\\""' : ''
  return `zsh -ic '${unset}LINK_CLI=${cli} ${cli}${arg ? ` ${arg}` : ''}${extra}'`
}

export function listAllAccounts({ root = ACCOUNTS_ROOT, home = HOME, agySaved = [] } = {}) {
  const sortAccounts = list => {
    const uniq = [...new Set(list.filter(Boolean))]
    const rest = uniq.filter(a => a !== 'main').sort()
    return ['main', ...rest]
  }
  const claude = sortAccounts(accountHomes('claude', root, home).map(h => h.account))
  const codex = sortAccounts(accountHomes('codex', root, home).map(h => h.account))
  const agy = sortAccounts([...(agySaved || []), agyAccount(root)].filter(a => a === 'main' || isValidAccountName(a)))
  return { claude, codex, agy }
}
