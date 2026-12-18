#!/usr/bin/env node
// Sync ~/.ai-link/shared-rules.md into Claude, Codex, and agy rule files inside marker comments.
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const START_MARKER = '<!-- ai-link:shared-rules start -->'
const END_MARKER = '<!-- ai-link:shared-rules end -->'

const arg = (argv, name, fallback = '') => {
  const i = argv.indexOf(name)
  return i < 0 ? fallback : argv[i + 1] ?? ''
}

function sourcePathForHome(home = os.homedir()) {
  return path.join(home, '.ai-link', 'shared-rules.md')
}

function targetsForHome(home = os.homedir()) {
  return [
    { cli: 'claude', file: path.join(home, '.claude', 'CLAUDE.md') },
    { cli: 'codex', file: path.join(home, '.codex', 'AGENTS.md') },
    { cli: 'agy', file: path.join(home, '.gemini', 'GEMINI.md') },
  ]
}

function extractNotificationsSection(text) {
  const norm = String(text || '').replace(/\r\n/g, '\n')
  const match = norm.match(/(?:^|\n)(## Notifications\n[\s\S]*?)(?=\n#{1,2} |\s*$)/)
  return match ? match[1].trim() : ''
}

function ensureSource(home = os.homedir()) {
  const srcPath = sourcePathForHome(home)
  if (fs.existsSync(srcPath)) {
    return fs.readFileSync(srcPath, 'utf8')
  }
  const claudeFile = targetsForHome(home)[0].file
  if (!fs.existsSync(claudeFile)) {
    throw new Error('missing ~/.ai-link/shared-rules.md and ~/.claude/CLAUDE.md')
  }
  const section = extractNotificationsSection(fs.readFileSync(claudeFile, 'utf8'))
  if (!section) {
    throw new Error('no "## Notifications" section found in ~/.claude/CLAUDE.md')
  }
  const template = section.replaceAll('claude', '{{cli}}') + '\n'
  fs.mkdirSync(path.dirname(srcPath), { recursive: true })
  fs.writeFileSync(srcPath, template, 'utf8')
  return template
}

function backupOnce(filePath) {
  if (!fs.existsSync(filePath)) return false
  const bak = `${filePath}.bak-ai-link`
  if (fs.existsSync(bak)) return false
  fs.copyFileSync(filePath, bak)
  return true
}

function applySharedRules(existingText, template, cli) {
  const normExisting = String(existingText || '').replace(/\r\n/g, '\n')
  const body = String(template || '').replace(/\r\n/g, '\n').trim().replaceAll('{{cli}}', cli)
  const fenced = `${START_MARKER}\n${body}\n${END_MARKER}`

  const startIdx = normExisting.indexOf(START_MARKER)
  const endIdx = startIdx >= 0 ? normExisting.indexOf(END_MARKER, startIdx + START_MARKER.length) : -1
  if (startIdx >= 0 && endIdx > startIdx) {
    return normExisting.slice(0, startIdx) + fenced + normExisting.slice(endIdx + END_MARKER.length)
  }

  // First run: remove the old identical "## Notifications" section only if it matches verbatim.
  const exactIdx = body ? normExisting.indexOf(body) : -1
  if (exactIdx >= 0) {
    const beforeBoundary = exactIdx === 0 || normExisting[exactIdx - 1] === '\n'
    const endOfMatch = exactIdx + body.length
    const afterBoundary = endOfMatch === normExisting.length || normExisting[endOfMatch] === '\n'
    if (beforeBoundary && afterBoundary) {
      const before = normExisting.slice(0, exactIdx)
      const after = normExisting.slice(endOfMatch)
      const prefix = before.trim() === '' ? '' : before
      const suffix = after ? (after.startsWith('\n') ? after : `\n${after}`) : '\n'
      return `${prefix}${fenced}${suffix}`
    }
  }

  if (!normExisting.trim()) {
    return `${fenced}\n`
  }
  return `${normExisting.replace(/\n*$/, '\n\n')}${fenced}\n`
}

function getRules({ home = os.homedir() } = {}) {
  const text = ensureSource(home)
  return { ok: true, text, path: sourcePathForHome(home) }
}

function syncRules({ home = os.homedir() } = {}) {
  const template = ensureSource(home)
  const updated = []
  for (const target of targetsForHome(home)) {
    const existed = fs.existsSync(target.file)
    const backedUp = backupOnce(target.file)
    const current = existed ? fs.readFileSync(target.file, 'utf8') : ''
    const next = applySharedRules(current, template, target.cli)
    fs.mkdirSync(path.dirname(target.file), { recursive: true })
    if (!existed || next !== current) {
      fs.writeFileSync(target.file, next, 'utf8')
    }
    updated.push({ cli: target.cli, file: target.file, backedUp, changed: !existed || next !== current })
  }
  return { ok: true, source: sourcePathForHome(home), updated }
}

function setRules({ home = os.homedir(), file } = {}) {
  if (!file) throw new Error('missing --file')
  const resolved = path.resolve(file)
  if (!fs.existsSync(resolved)) throw new Error(`no such file: ${resolved}`)
  const text = fs.readFileSync(resolved, 'utf8')
  const srcPath = sourcePathForHome(home)
  fs.mkdirSync(path.dirname(srcPath), { recursive: true })
  fs.writeFileSync(srcPath, text, 'utf8')
  const synced = syncRules({ home })
  return { ok: true, source: srcPath, updated: synced.updated }
}

async function main(argv = process.argv.slice(2), { home = os.homedir() } = {}) {
  try {
    const action = argv[0] || 'get'
    if (action === 'get') return getRules({ home })
    if (action === 'sync') return syncRules({ home })
    if (action === 'set') return setRules({ home, file: arg(argv, '--file') })
    throw new Error('unknown action')
  } catch (e) {
    return { ok: false, reason: e.message || String(e) }
  }
}

export {
  main,
  getRules,
  syncRules,
  setRules,
  extractNotificationsSection,
  applySharedRules,
  START_MARKER,
  END_MARKER,
}
if (process.argv[1] && fs.realpathSync(process.argv[1]) === fs.realpathSync(fileURLToPath(import.meta.url))) {
  const result = await main()
  console.log(JSON.stringify(result))
  if (!result.ok) process.exitCode = 1
}
