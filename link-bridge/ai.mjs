#!/usr/bin/env node
// ai <what> [pane]: the front door of the ai-link extras. The ✦ Menu, the ≡ on every pane and the bottom bar call it; each
// call does one thing and ends. `ai help` shows everything.
import fs from 'node:fs'
import path from 'node:path'
import { DATA, capture, identify, lastAnswer, listAis, questionOf, run, say, tmux, typeInto } from './fleet.mjs'

const [what = 'help', given = ''] = process.argv.slice(2)
const pane = /^%\d+$/.test(given) ? given : process.env.TMUX_PANE || ''
// tmux shows messages on the screen that is looking at this pane.
if (pane) process.env.TMUX_PANE = pane
const nameOf = async () => (await listAis()).find(a => a.pane === pane)?.name || 'that AI'

const actions = {
  async copy() {
    const ai = (await listAis()).find(a => a.pane === pane)
    if (!ai) return 'there is no AI in this pane'
    const { napRecord } = await import('./nap.mjs')
    const id = ai.state === 'nap' ? napRecord(ai.napId) : (await identify([ai])).get(pane)
    const text = id ? lastAnswer(id) : ''
    if (!text) return `${ai.name} has not answered anything yet`
    const ok = process.platform === 'darwin' ? (await run('pbcopy', [], { input: text, env: { ...process.env, LC_CTYPE: 'UTF-8' } })).ok : (await run('tmux', ['load-buffer', '-w', '-'], { input: text })).ok
    return ok ? `✓ copied: the last answer of ${ai.name}, ${text.length.toLocaleString('en-US')} characters` : 'it could not be copied'
  },
  async shot() {
    if (process.platform !== 'darwin') return 'screenshots work on the Mac only'
    const name = await nameOf()
    if (questionOf((await capture([pane])).get(pane) || '')) return `${name} is waiting for your answer first`
    const dir = path.join(DATA, 'shots')
    fs.mkdirSync(dir, { recursive: true, mode: 0o700 })
    for (const f of fs.readdirSync(dir)) if (/^shot-[\d-]+\.png$/.test(f) && Date.now() - fs.statSync(path.join(dir, f)).mtimeMs > 14 * 86400e3) fs.rmSync(path.join(dir, f))
    const file = path.join(dir, `shot-${new Date().toISOString().slice(0, 19).replace(/[T:]/g, '-')}.png`)
    await run('screencapture', ['-i', file], { timeout: 180000 })
    if (!fs.existsSync(file)) return 'no screenshot taken'
    const r = await typeInto(pane, `${file} `, { enter: false })
    return r.ok ? `✓ the picture is in the box of ${name}: write what to do with it, then Enter` : r.message
  },
  async wake() { const { wake } = await import('./nap.mjs'); const r = await wake(pane); return r.ok ? '' : r.message },
  // tmux just started (ai-link.conf calls this once): offer the tabs and AIs of before the restart.
  async boot() { const { lastNote, remember } = await import('./nap.mjs'); await remember(); const note = lastNote(); if (note) await tmux('set-option', '-g', '@note', note) },
  async 'wake-all'() { const { wakeAll } = await import('./nap.mjs'); const n = await wakeAll(pane); return `${n} woken up` },
}

if (actions[what]) {
  const message = await actions[what]()
  if (message) { if (process.env.TMUX) await say(message); if (process.stdout.isTTY || !process.env.TMUX) console.log(message) }
  process.exit(0)
}
const screens = await import('./screens.mjs')
await screens.open(screens.SCREENS[what] ? what : 'help', pane)
process.exit(0)
