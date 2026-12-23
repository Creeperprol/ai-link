// Everything the person ever typed to Claude Code, Codex and agy, read from the history files those programs keep. Small
// files (a few thousand lines), so searching all of them takes an instant and no AI is asked.
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { ACCOUNTS_ROOT, accountHomes } from './accounts.mjs'

const lines = file => { try { return fs.readFileSync(file, 'utf8').split('\n') } catch { return [] } }
const parse = l => { try { return JSON.parse(l) } catch { return null } }
// [{ cli, id, at, text, dir, env }] oldest first. env holds what a chat of another account needs to be opened again.
export function readHistory({ home = os.homedir(), root = ACCOUNTS_ROOT } = {}) {
  const out = []
  const add = (cli, id, at, text, dir, env) => { if (id && text && at) out.push({ cli, id, at, text: String(text), dir: dir || home, env }) }
  for (const h of accountHomes('claude', root, home)) {
    const env = h.account === 'main' ? {} : { CLAUDE_CONFIG_DIR: h.dir }
    for (const l of lines(path.join(h.dir, 'history.jsonl'))) { const d = l && parse(l); if (d) add('claude', d.sessionId, d.timestamp, d.display, d.project, env) }
  }
  for (const h of accountHomes('codex', root, home)) {
    const env = h.account === 'main' ? {} : { CODEX_HOME: h.dir }
    for (const l of lines(path.join(h.dir, 'history.jsonl'))) { const d = l && parse(l); if (d) add('codex', d.session_id, d.ts * 1000, d.text, '', env) }
  }
  let agy = []
  try { agy = fs.readdirSync(path.join(root, 'agy')) } catch {}
  for (const dir of [home, ...agy.map(a => path.join(root, 'agy', a, 'home'))]) {
    const env = dir === home ? {} : { HOME: dir }
    for (const l of lines(path.join(dir, '.gemini', 'antigravity-cli', 'history.jsonl'))) { const d = l && parse(l); if (d) add('agy', d.conversationId, d.timestamp, d.display, d.workspace, env) }
  }
  return out.sort((a, z) => a.at - z.at)
}
// Typed by ai-link itself or a command, not something the person said.
export const machine = text => /^\s*(\[(link|ROOM|remote task)\b|\/\w)/.test(text)
// The same text without the label ai-link puts in front of tasks and messages.
export const plain = text => String(text).replace(/^\s*\[(link|ROOM)\b[^\]]*\]\s*/, '').replace(/^\[TASK\]\s*/, '').replace(/\s+/g, ' ').trim()
// Chats whose messages contain every word, newest first: [{ cli, id, dir, env, at, title, hit, hits }]
export function searchChats(history, query, max = 200) {
  const words = query.toLowerCase().split(/\s+/).filter(Boolean), chats = new Map()
  for (const m of history) {
    const key = `${m.cli}:${m.id}`
    if (!chats.has(key)) chats.set(key, { cli: m.cli, id: m.id, dir: m.dir, env: m.env, at: 0, title: '', hit: '', hits: 0, count: 0 })
    const c = chats.get(key)
    c.at = m.at
    c.count++
    if (!c.title && !machine(m.text)) c.title = m.text
    const low = m.text.toLowerCase()
    if (words.length && words.every(w => low.includes(w))) { c.hits++; c.hit = m.text }
  }
  return [...chats.values()].filter(c => (words.length ? c.hits : c.title)).sort((a, z) => z.at - a.at).slice(0, max)
}
