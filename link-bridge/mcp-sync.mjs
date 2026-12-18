#!/usr/bin/env node
// Sync Claude user MCP servers (add-only, backups first) to Codex profiles, agy, and Claude accounts.
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { execFileSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'

const PANE_ENV_KEYS = new Set(['LINK_NAME', 'LINK_PANE', 'LINK_ID', 'AI_LINK_WORKER_ID', 'LINK_CLI'])

const normName = name => String(name || '').toLowerCase().replace(/[_-]+/g, '')

function isSafeBareTomlKey(key) {
  return /^[A-Za-z0-9_-]+$/.test(key)
}

function tomlKey(key) {
  return isSafeBareTomlKey(key) ? key : JSON.stringify(String(key))
}

function parseTomlKeyToken(token) {
  const t = token.trim()
  if ((t.startsWith('"') && t.endsWith('"')) || (t.startsWith("'") && t.endsWith("'"))) {
    return t.slice(1, -1)
  }
  return t
}

function parseCodexMcpNames(tomlText) {
  const names = new Set()
  const lines = String(tomlText || '').replace(/\r\n/g, '\n').split('\n')
  for (const line of lines) {
    const trimmed = line.trim()
    if (!trimmed || trimmed.startsWith('#')) continue
    const tableMatch = trimmed.match(/^\[mcp_servers\.([^\].#]+|"[^"]+"|'[^']+')\s*(?:\.[^\]]+)?\]\s*(?:#.*)?$/)
    if (tableMatch) {
      names.add(parseTomlKeyToken(tableMatch[1]))
      continue
    }
    const inlineMatch = trimmed.match(/^mcp_servers\.([^.=\s]+|"[^"]+"|'[^']+')\s*(?:\.[^=\s]+)*\s*=/)
    if (inlineMatch) {
      names.add(parseTomlKeyToken(inlineMatch[1]))
    }
  }
  return names
}

function backupOnce(filePath) {
  if (!fs.existsSync(filePath)) return false
  const bak = `${filePath}.bak-ai-link`
  if (fs.existsSync(bak)) return false
  fs.copyFileSync(filePath, bak)
  return true
}

function readClaudeServers(home = os.homedir()) {
  const file = path.join(home, '.claude.json')
  if (!fs.existsSync(file)) throw new Error(`missing ${file}`)
  const data = JSON.parse(fs.readFileSync(file, 'utf8'))
  const raw = data?.mcpServers && typeof data.mcpServers === 'object' ? data.mcpServers : {}
  return Object.entries(raw).map(([name, spec]) => ({
    name,
    type: spec?.type || (spec?.url ? 'http' : 'stdio'),
    spec: spec || {},
  }))
}

function sanitizeEnv(env, targetCli, serverName) {
  const out = {}
  if (env && typeof env === 'object') {
    for (const [k, v] of Object.entries(env)) {
      if (v === undefined || v === null) continue
      if (normName(serverName) === 'link' && PANE_ENV_KEYS.has(k)) continue
      out[k] = String(v)
    }
  }
  if (normName(serverName) === 'link') {
    out.LINK_CLI = targetCli.startsWith('codex') ? 'codex' : targetCli
  }
  return out
}

function renderCodexTomlBlock(name, server, targetCli) {
  const spec = server.spec || {}
  const lines = [`[mcp_servers.${tomlKey(name)}]`]
  if (server.type === 'http') {
    lines.push(`url = ${JSON.stringify(String(spec.url))}`)
    const headers = spec.headers && typeof spec.headers === 'object' ? Object.entries(spec.headers) : []
    if (headers.length > 0) {
      const pairs = headers.map(([k, v]) => `${JSON.stringify(k)} = ${JSON.stringify(String(v))}`).join(', ')
      lines.push(`http_headers = { ${pairs} }`)
    }
  } else {
    lines.push(`command = ${JSON.stringify(String(spec.command))}`)
    if (Array.isArray(spec.args) && spec.args.length > 0) {
      lines.push(`args = [${spec.args.map(a => JSON.stringify(String(a))).join(', ')}]`)
    }
    const env = sanitizeEnv(spec.env, targetCli, name)
    const envEntries = Object.entries(env)
    if (envEntries.length > 0) {
      lines.push('')
      lines.push(`[mcp_servers.${tomlKey(name)}.env]`)
      for (const [k, v] of envEntries) {
        lines.push(`${tomlKey(k)} = ${JSON.stringify(v)}`)
      }
    }
  }
  return lines.join('\n')
}

function codexTargetsForHome(home = os.homedir()) {
  const targets = [{ cli: 'codex', file: path.join(home, '.codex', 'config.toml') }]
  const acctDir = path.join(home, '.ai-accounts', 'codex')
  if (fs.existsSync(acctDir)) {
    let entries = []
    try { entries = fs.readdirSync(acctDir, { withFileTypes: true }) } catch {}
    const names = entries.filter(e => e.isDirectory() && !e.name.startsWith('.')).map(e => e.name).sort()
    for (const acct of names) {
      targets.push({ cli: `codex:${acct}`, file: path.join(acctDir, acct, 'config.toml') })
    }
  }
  return targets
}

function claudeAccountTargets(home = os.homedir()) {
  const acctDir = path.join(home, '.ai-accounts', 'claude')
  if (!fs.existsSync(acctDir)) return []
  try {
    return fs.readdirSync(acctDir, { withFileTypes: true })
      .filter(e => e.isDirectory() && !e.name.startsWith('.'))
      .map(e => e.name)
      .sort()
      .map(acct => ({ cli: `claude:${acct}`, file: path.join(acctDir, acct, '.claude.json') }))
  } catch {
    return []
  }
}

function agyConfigPath(home = os.homedir()) {
  return path.join(home, '.gemini', 'config', 'mcp_config.json')
}

function readAgyServers(home = os.homedir()) {
  const file = agyConfigPath(home)
  if (!fs.existsSync(file)) return { file, data: { mcpServers: {} }, names: new Set() }
  const raw = JSON.parse(fs.readFileSync(file, 'utf8'))
  const servers = raw?.mcpServers && typeof raw.mcpServers === 'object' ? raw.mcpServers : {}
  return { file, data: { ...raw, mcpServers: { ...servers } }, names: new Set(Object.keys(servers)) }
}

function renderAgyServerEntry(server) {
  const spec = server.spec || {}
  if (server.type === 'http') {
    const entry = { serverUrl: String(spec.url), disabled: false }
    if (spec.headers && typeof spec.headers === 'object' && Object.keys(spec.headers).length > 0) {
      entry.headers = Object.fromEntries(Object.entries(spec.headers).map(([k, v]) => [k, String(v)]))
    }
    return entry
  }
  const entry = { command: String(spec.command), disabled: false }
  if (Array.isArray(spec.args) && spec.args.length > 0) {
    entry.args = spec.args.map(a => String(a))
  }
  const env = sanitizeEnv(spec.env, 'agy', server.name)
  if (Object.keys(env).length > 0) {
    entry.env = env
  }
  return entry
}

function hasNormalizedMatch(existingNames, targetName) {
  const want = normName(targetName)
  for (const existing of existingNames) {
    if (normName(existing) === want) return true
  }
  return false
}

function validateServer(server, targetCli) {
  const spec = server.spec || {}
  if (server.type === 'http') {
    if (!spec.url) return 'missing url'
    return null
  }
  if (server.type === 'stdio') {
    if (!spec.command) return 'missing command'
    return null
  }
  return `unsupported type ${server.type} for ${targetCli}`
}

function listMcp({ home = os.homedir() } = {}) {
  const claudeServers = readClaudeServers(home)
  const codexTargets = codexTargetsForHome(home)
  const claudeAccts = claudeAccountTargets(home)
  const agy = readAgyServers(home)

  const codexSets = codexTargets.map(t => {
    const names = fs.existsSync(t.file) ? parseCodexMcpNames(fs.readFileSync(t.file, 'utf8')) : new Set()
    return { cli: t.cli, names }
  })
  const claudeAcctSets = claudeAccts.map(t => {
    let names = new Set()
    try {
      const parsed = JSON.parse(fs.readFileSync(t.file, 'utf8'))
      names = new Set(Object.keys(parsed?.mcpServers || {}))
    } catch {}
    return { cli: t.cli, names }
  })

  const servers = claudeServers.map(srv => {
    const inMap = { claude: true }
    for (const cs of codexSets) {
      inMap[cs.cli] = hasNormalizedMatch(cs.names, srv.name)
    }
    for (const cas of claudeAcctSets) {
      inMap[cas.cli] = hasNormalizedMatch(cas.names, srv.name)
    }
    inMap.agy = hasNormalizedMatch(agy.names, srv.name)
    return { name: srv.name, type: srv.type, in: inMap }
  })

  return { ok: true, agyConfig: agy.file, servers }
}

function runAiAccountSyncMcp(home, exec = execFileSync) {
  const claudeAccts = claudeAccountTargets(home)
  if (claudeAccts.length === 0) return { ran: false, reason: 'no ~/.ai-accounts/claude accounts' }
  try {
    const bin = fs.existsSync(path.join(home, '.local', 'bin', 'ai-account'))
      ? path.join(home, '.local', 'bin', 'ai-account')
      : 'ai-account'
    exec(bin, ['sync-mcp'], { env: { ...process.env, HOME: home }, encoding: 'utf8' })
    return { ran: true, accounts: claudeAccts.map(a => a.cli) }
  } catch (e) {
    return { ran: false, reason: e.message || String(e) }
  }
}

function syncMcp({ home = os.homedir(), exec = execFileSync } = {}) {
  const claudeServers = readClaudeServers(home)
  const codexTargets = codexTargetsForHome(home)
  const added = []
  const skipped = []

  // Deduplicate codex target files that resolve to the same real file (e.g. symlinked config.toml).
  const writtenCodexRealPaths = new Map()
  for (const target of codexTargets) {
    const dir = path.dirname(target.file)
    if (!fs.existsSync(dir)) {
      fs.mkdirSync(dir, { recursive: true })
    }
    let realTarget = target.file
    try { realTarget = fs.realpathSync(target.file) } catch {}

    const prevContent = fs.existsSync(target.file) ? fs.readFileSync(target.file, 'utf8') : ''
    const existingNames = parseCodexMcpNames(prevContent)
    const blocksToAppend = []

    for (const srv of claudeServers) {
      if (hasNormalizedMatch(existingNames, srv.name)) continue
      const err = validateServer(srv, target.cli)
      if (err) {
        skipped.push({ cli: target.cli, name: srv.name, reason: err })
        continue
      }
      if (writtenCodexRealPaths.has(realTarget)) {
        // Already updated via another symlinked alias in this pass; don't append duplicate blocks.
        continue
      }
      blocksToAppend.push(renderCodexTomlBlock(srv.name, srv, target.cli))
      existingNames.add(srv.name)
      added.push({ cli: target.cli, name: srv.name })
    }

    if (blocksToAppend.length > 0) {
      backupOnce(realTarget)
      const sep = prevContent && !prevContent.endsWith('\n\n')
        ? (prevContent.endsWith('\n') ? '\n' : '\n\n')
        : ''
      const next = `${prevContent}${sep}${blocksToAppend.join('\n\n')}\n`
      fs.writeFileSync(realTarget, next, 'utf8')
      writtenCodexRealPaths.set(realTarget, true)
    } else if (fs.existsSync(target.file)) {
      writtenCodexRealPaths.set(realTarget, true)
    }
  }

  // agy (~/.gemini/config/mcp_config.json)
  const agy = readAgyServers(home)
  let agyChanged = false
  for (const srv of claudeServers) {
    if (hasNormalizedMatch(agy.names, srv.name)) continue
    const err = validateServer(srv, 'agy')
    if (err) {
      skipped.push({ cli: 'agy', name: srv.name, reason: err })
      continue
    }
    agy.data.mcpServers[srv.name] = renderAgyServerEntry(srv)
    agy.names.add(srv.name)
    added.push({ cli: 'agy', name: srv.name })
    agyChanged = true
  }
  if (agyChanged) {
    fs.mkdirSync(path.dirname(agy.file), { recursive: true })
    backupOnce(agy.file)
    const tmp = `${agy.file}.tmp`
    fs.writeFileSync(tmp, JSON.stringify(agy.data, null, 2) + '\n', 'utf8')
    fs.renameSync(tmp, agy.file)
  }

  // Claude accounts via `ai-account sync-mcp`
  const claudeAccts = claudeAccountTargets(home)
  if (claudeAccts.length > 0) {
    for (const acct of claudeAccts) {
      if (fs.existsSync(acct.file)) backupOnce(acct.file)
    }
    const acctRes = runAiAccountSyncMcp(home, exec)
    if (!acctRes.ran) {
      skipped.push({ cli: 'claude-accounts', name: '*', reason: acctRes.reason })
    }
  }

  return { ok: true, added, skipped }
}

async function main(argv = process.argv.slice(2), { home = os.homedir(), exec = execFileSync } = {}) {
  try {
    const action = argv[0] || 'list'
    if (action === 'list') return listMcp({ home })
    if (action === 'sync') return syncMcp({ home, exec })
    throw new Error('unknown action')
  } catch (e) {
    return { ok: false, reason: e.message || String(e) }
  }
}

export {
  main,
  listMcp,
  syncMcp,
  normName,
  parseCodexMcpNames,
  renderCodexTomlBlock,
  agyConfigPath,
}
if (process.argv[1] && fs.realpathSync(process.argv[1]) === fs.realpathSync(fileURLToPath(import.meta.url))) {
  const result = await main()
  console.log(JSON.stringify(result))
  if (!result.ok) process.exitCode = 1
}
