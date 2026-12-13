import { test } from 'node:test'
import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'

const HOME = fs.mkdtempSync(path.join(os.tmpdir(), 'link-'))
const SERVER = new URL('./server.mjs', import.meta.url).pathname

// A tiny MCP client over stdio.
let paneSeq = 100
const start = (cli, name, extra = {}) => {
  // LINK_WAKE=0: the servers here would otherwise type into the terminal that runs the tests.
  const paneEnv = 'LINK_PANE' in extra ? {} : { LINK_PANE: `%${++paneSeq}` }
  const p = spawn('node', [SERVER], { env: { ...process.env, LINK_WAKE: '0', LINK_HOME: HOME, LINK_CLI: cli, LINK_NAME: name, ...paneEnv, ...extra }, stdio: ['pipe', 'pipe', 'inherit'] })
  let n = 0
  const waiting = new Map()
  let buf = ''
  p.stdout.setEncoding('utf8')
  p.stdout.on('data', c => {
    buf += c
    let i
    while ((i = buf.indexOf('\n')) >= 0) {
      const m = JSON.parse(buf.slice(0, i))
      buf = buf.slice(i + 1)
      waiting.get(m.id)?.(m)
    }
  })
  const rpc = (method, params) =>
    new Promise(res => {
      const id = ++n
      waiting.set(id, res)
      p.stdin.write(JSON.stringify({ jsonrpc: '2.0', id, method, params }) + '\n')
    })
  return {
    init: () => rpc('initialize', { protocolVersion: '2025-03-26', capabilities: {}, clientInfo: { name: 't', version: '0' } }),
    list: () => rpc('tools/list', {}),
    tool: async (name, args = {}) => {
      const r = await rpc('tools/call', { name, arguments: args })
      return { text: r.result.content[0].text, isError: !!r.result.isError }
    },
    stop: () => p.stdin.end(),
  }
}

test('sessions of different CLIs find each other, hand out work and report back', async t => {
  const host = start('claude', 'boss')
  const codex = start('codex', 'coder')
  const qwen = start('qwen', 'quinn')
  t.after(() => { host.stop(); codex.stop(); qwen.stop() })
  for (const s of [host, codex, qwen]) {
    const r = await s.init()
    assert.equal(r.result.serverInfo.name, 'link-bridge')
    assert.equal((await s.list()).result.tools.length, 9)
  }
  await new Promise(r => setTimeout(r, 300))

  const seen = await host.tool('link_peers')
  assert.match(seen.text, /coder\s+\[codex\]/)
  assert.match(seen.text, /quinn\s+\[qwen\]/)

  // plain message
  assert.match((await host.tool('link_tell', { to: 'cod', text: 'hello there' })).text, /Sent to coder/)
  assert.match((await codex.tool('link_inbox')).text, /MESSAGE from "boss":\nhello there\n\(To answer, call link_tell with to "boss"/)
  assert.match((await codex.tool('link_inbox')).text, /empty/)

  // a missing or misnamed required argument is refused, never sent as "undefined"
  const bad = await host.tool('link_tell', { to: 'coder', message: 'hi' })
  assert.equal(bad.isError, true)
  assert.match(bad.text, /link_tell needs "text" \(got "to", "message"\)/)
  assert.match((await codex.tool('link_inbox')).text, /empty/)

  // only the host may assign
  assert.equal((await codex.tool('link_assign', { worker: 'all', task: 'x' })).isError, true)
  assert.match((await host.tool('link_host')).text, /boss is a host\./)
  // several sessions can host at once
  assert.match((await qwen.tool('link_host')).text, /quinn is a host \(with boss\)/)
  assert.match((await codex.tool('link_peers')).text, /Hosts: (boss, quinn|quinn, boss)\./)
  assert.match((await host.tool('link_peers')).text, /\(host\)\. Other hosts: quinn\./)
  assert.ok(fs.existsSync(path.join(HOME, 'hosts')))
  assert.match((await qwen.tool('link_host', { on: false })).text, /No longer hosting/)
  assert.equal((await qwen.tool('link_assign', { worker: 'coder', task: 'x' })).isError, true)
  assert.match((await codex.tool('link_peers')).text, /Host: boss\./)

  const out = (await host.tool('link_assign', { worker: 'all', task: 'say hi' })).text
  assert.match(out, /coder/)
  assert.match(out, /quinn/)

  const task = (await codex.tool('link_inbox')).text
  const id = /TASK (t\w+) from host "boss"/.exec(task)[1]
  assert.match((await codex.tool('link_report', { task_id: id, result: 'Hi from codex' })).text, /sent to the host/)

  const board = (await host.tool('link_board')).text
  assert.match(board, /✓ .*coder: say hi\n\s+⇒ Hi from codex/)
  assert.match(board, /… .*quinn: say hi/)
  assert.match((await host.tool('link_inbox')).text, /RESULT .* from "coder":\nHi from codex/)

  assert.match((await host.tool('link_board', { clear: true })).text, /Cleared 1/)

  // a worker can not report a task it was never given
  assert.equal((await qwen.tool('link_report', { task_id: 'nope', result: 'x' })).isError, true)

  // the host renames a worker; the worker applies it itself
  await host.tool('link_rename', { worker: 'quinn', name: 'helper <b>one</b>' })
  await qwen.tool('link_peers') // any call applies pending renames
  assert.match((await host.tool('link_peers')).text, /helper one\s+\[qwen\]/)

  // waiting for an inbox returns as soon as something arrives
  const waiter = codex.tool('link_inbox', { wait_seconds: 5 })
  setTimeout(() => host.tool('link_tell', { to: 'coder', text: 'late news' }), 500)
  assert.match((await waiter).text, /late news/)

  // a stopped session leaves the list
  qwen.stop()
  await new Promise(r => setTimeout(r, 400))
  assert.doesNotMatch((await host.tool('link_peers')).text, /helper one/)

  host.stop()
  codex.stop()
})

test('an Antigravity (agy) session takes a task from a Claude host and reports back', async t => {
  const host = start('claude', 'boss2')
  const agy = start('agy', 'agy-worker-1')
  t.after(() => { host.stop(); agy.stop() })
  for (const s of [host, agy]) await s.init()
  await new Promise(r => setTimeout(r, 300))
  assert.match((await host.tool('link_peers')).text, /agy-worker-1\s+\[agy\]/)
  assert.match((await host.tool('link_host', { on: true })).text, /is a host/)
  const assigned = await host.tool('link_assign', { worker: 'agy-worker-1', task: 'what is 17 times 23?' })
  const id = /\((t[0-9a-f]+)\)/.exec(assigned.text)[1]
  const got = await agy.tool('link_inbox', { wait_seconds: 3 })
  assert.match(got.text, new RegExp(`TASK ${id} from host "boss2"`))
  assert.match((await agy.tool('link_report', { task_id: id, result: '391' })).text, /Result sent to the host/)
  assert.match((await host.tool('link_inbox', { wait_seconds: 3 })).text, new RegExp(`RESULT ${id} from "agy-worker-1":\\n391`))
  host.stop()
  agy.stop()
})

test('agy-worker.sh validates the model name and builds a worker command', async () => {
  const { spawnSync } = await import('node:child_process')
  const script = new URL('./agy-worker.sh', import.meta.url).pathname
  const bad = spawnSync('bash', [script, '-n', '-m', 'x;rm -rf /'], { encoding: 'utf8' })
  assert.notEqual(bad.status, 0)
  assert.match(bad.stderr, /invalid model name/)
  const settings = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'agy-s-')), 'settings.json')
  fs.writeFileSync(settings, JSON.stringify({ trustedWorkspaces: [os.tmpdir()] }))
  const ok = spawnSync('bash', [script, '-n', '-w', '-d', os.tmpdir(), '-m', 'gemini-3.8-flash-low'], { encoding: 'utf8', env: { ...process.env, AGY_SETTINGS: settings } })
  assert.equal(ok.status, 0)
  assert.match(ok.stdout, /agy --dangerously-skip-permissions --model gemini-3\.8-flash-low -i /)
  assert.match(ok.stdout, /link_report/)
})

test('agy-worker.sh refuses a folder agy does not trust (there is no headless mode)', async () => {
  const { spawnSync } = await import('node:child_process')
  const script = new URL('./agy-worker.sh', import.meta.url).pathname
  const trusted = fs.mkdtempSync(path.join(os.tmpdir(), 'agy-trusted-'))
  const other = fs.mkdtempSync(path.join(os.tmpdir(), 'agy-other-'))
  const nested = path.join(trusted, 'sub')
  fs.mkdirSync(nested)
  const settings = path.join(trusted, 'settings.json')
  fs.writeFileSync(settings, JSON.stringify({ trustedWorkspaces: [trusted] }))
  const run = (...a) => spawnSync('bash', [script, '-n', ...a], { encoding: 'utf8', env: { ...process.env, AGY_SETTINGS: settings } })
  const no = run('-w', '-d', other)
  assert.equal(no.status, 3)
  assert.match(no.stderr, /does not trust/)
  assert.equal(run('-w', '-d', trusted).status, 0)
  assert.equal(run('-w', '-d', nested).status, 0) // trust covers subfolders
  assert.equal(run('-d', other).status, 3) // no headless escape: the window always needs trust
  fs.writeFileSync(settings, 'not json')
  assert.equal(run('-w', '-d', other).status, 0) // unreadable settings do not block
})

test('codex-agent.sh checks its arguments and offers no dangerous sandbox', async () => {
  const { spawnSync } = await import('node:child_process')
  const script = new URL('./codex-agent.sh', import.meta.url).pathname
  const run = (...a) => spawnSync('bash', [script, ...a], { encoding: 'utf8' })
  assert.equal(run().status, 2)
  assert.match(run().stderr, /give the task/)
  const danger = run('-s', 'danger-full-access', 'x')
  assert.equal(danger.status, 2)
  assert.match(danger.stderr, /invalid sandbox/)
  assert.equal(run('-m', 'x;rm -rf /', 'x').status, 2)
  assert.equal(run('-t', 'soon', 'x').status, 2)
  assert.equal(run('-d', '/no/such/folder', 'x').status, 2)
})

test('default session names are <cli>-<id>, with no folder or user name in them', async t => {
  const mk = (cli, cwd) => spawn('node', [SERVER], { cwd, env: { ...process.env, LINK_HOME: HOME, LINK_CLI: cli, LINK_NAME: '', LINK_PANE: `%${++paneSeq}` }, stdio: ['pipe', 'pipe', 'inherit'] })
  const watcher = start('claude', 'watcher')
  let a, b
  t.after(() => { a?.kill(); b?.kill(); watcher.stop() })
  await watcher.init()
  a = mk('claude', os.homedir())
  b = mk('codex', os.tmpdir())
  await new Promise(r => setTimeout(r, 600))
  const seen = (await watcher.tool('link_peers')).text
  assert.match(seen, /claude-[0-9a-f]{4}\s+\[claude\]/)
  assert.match(seen, /codex-[0-9a-f]{4}\s+\[codex\]/)
  assert.doesNotMatch(seen, new RegExp(`-${path.basename(os.homedir())}-|-home-|-${path.basename(os.tmpdir())}-`))
  a.kill()
  b.kill()
  watcher.stop()
})

test('push delivery types tasks and results into the prompt, so no link_inbox polling is needed', async t => {
  const log = path.join(HOME, 'wake.log')
  const wake = tty => ({ LINK_WAKE: '1', LINK_WAKE_LOG: log, LINK_TTY: tty, LINK_PANE: '', LINK_TMUX_ONLY: '0', LINK_WAKE_GAP_MS: '10' })
  const host = start('claude', 'pushboss', wake('ttys901'))
  const worker = start('codex', 'pushworker', wake('ttys902'))
  const quiet = start('agy', 'pushquiet', wake(''))
  t.after(() => { for (const s of [host, worker, quiet]) s.stop() })
  for (const s of [host, worker, quiet]) await s.init()
  await new Promise(r => setTimeout(r, 300))
  await host.tool('link_host', { on: true })

  const sent = await host.tool('link_assign', { worker: 'pushworker', task: 'line one\nline two\u0007' })
  const taskId = sent.text.match(/\((t[0-9a-f]+)\)/)[1]
  await new Promise(r => setTimeout(r, 300))
  const typedLines = () => fs.readFileSync(log, 'utf8').trim().split('\n').map(l => JSON.parse(l))
  let [first] = typedLines()
  assert.equal(first.to, 'pushworker')
  assert.equal(first.tty, 'ttys902')
  assert.equal(first.line, `[link TASK ${taskId} from host "pushboss"] line one line two (When finished, call link_report with task_id "${taskId}" and a short result.)`)
  assert.equal((await worker.tool('link_inbox')).text, 'Inbox is empty.', 'a typed message is not also left in the inbox')

  // the worker never called link_inbox, yet can still report
  assert.match((await worker.tool('link_report', { task_id: taskId, result: 'done ok' })).text, /Result sent/)
  await new Promise(r => setTimeout(r, 300))
  const lines = typedLines()
  assert.equal(lines[1].to, 'pushboss')
  assert.match(lines[1].line, new RegExp(`^\\[link RESULT ${taskId} from "pushworker"\\] done ok`))
  assert.match((await host.tool('link_board')).text, /✓/)

  // a session with no terminal cannot be typed into: its message waits in the inbox instead
  await host.tool('link_tell', { to: 'pushquiet', text: 'ping' })
  await new Promise(r => setTimeout(r, 300))
  assert.equal(typedLines().length, 2)
  assert.match((await quiet.tool('link_inbox')).text, /MESSAGE from "pushboss":\nping/)
  for (const s of [host, worker, quiet]) s.stop()
})

test('link-grid.sh allows 1 to 8 panes and checks its arguments before starting tmux', async () => {
  const grid = new URL('./link-grid.sh', import.meta.url).pathname
  const run = args => new Promise(res => spawn('bash', [grid, ...args], { stdio: ['ignore', 'pipe', 'pipe'] }).on('close', code => res(code)))
  assert.equal(await run(['-n', '9']), 2)
  assert.equal(await run(['-n', '0']), 2)
  assert.equal(await run(['-m', 'gemini']), 2)
  assert.equal(await run(['-s', 'bad name']), 2)
  assert.equal(await run(['-d', '/no/such/folder']), 2)
})

test('lan.mjs links two machines: peers, messages, tasks and results cross, unsigned packets are refused', async () => {
  const LAN = new URL('./lan.mjs', import.meta.url).pathname
  const key = 'test-key-0123456789abcdef'
  const homes = [fs.mkdtempSync(path.join(os.tmpdir(), 'lan-a-')), fs.mkdtempSync(path.join(os.tmpdir(), 'lan-b-'))]
  const base = 47900 + Math.floor(Math.random() * 50) * 4
  const [udpA, httpA, udpB, httpB] = [base, base + 1, base + 2, base + 3]
  const lan = (home, udp, httpPort, other) =>
    spawn('node', [LAN], { env: { ...process.env, LINK_HOME: home, LINK_LAN_KEY: key, LINK_LAN_UDP: String(udp), LINK_LAN_HTTP: String(httpPort), LINK_LAN_PEERS: `127.0.0.1:${other}`, LINK_LAN_BROADCAST: '0' }, stdio: 'ignore' })
  const daemons = [lan(homes[0], udpA, httpA, udpB), lan(homes[1], udpB, httpB, udpA)]
  const logs = homes.map(h => path.join(h, 'wake.log'))
  // LINK_WAKE on with a log: what would be typed into each session's own window is recorded instead.
  const session = (i, cli, name) => start(cli, name, { LINK_HOME: homes[i], LINK_WAKE: '1', LINK_WAKE_LOG: logs[i], LINK_TTY: `ttys9${i}` })
  const boss = session(0, 'claude', 'boss')
  const far = session(1, 'claude', 'far')
  const until = async (fn, ms = 10_000) => {
    const end = Date.now() + ms
    for (;;) {
      const v = await fn()
      if (v) return v
      if (Date.now() > end) assert.fail(`timed out: ${fn}`)
      await new Promise(r => setTimeout(r, 200))
    }
  }
  const logged = i => (fs.existsSync(logs[i]) ? fs.readFileSync(logs[i], 'utf8').trim().split('\n').map(l => JSON.parse(l).line).join('\n') : '')
  try {
    await boss.init()
    await far.init()
    await until(async () => / on /.test((await boss.tool('link_peers')).text) && /far/.test((await boss.tool('link_peers')).text))
    await until(async () => /boss .* on /.test((await far.tool('link_peers')).text))

    assert.match((await boss.tool('link_tell', { to: 'far', text: 'hello over wifi' })).text, /Sent to far/)
    await until(() => /\[link MESSAGE from "boss@[^"]+"\] hello over wifi \(To answer, call link_tell with to "boss@[^"]+"/.test(logged(1)))

    await boss.tool('link_host')
    assert.match((await boss.tool('link_assign', { worker: 'far', task: 'count to 3' })).text, /far/)
    const id = (await until(() => /\[link TASK (t\w+) from host "boss@/.exec(logged(1))))[1]
    assert.match((await far.tool('link_report', { task_id: id, result: '1 2 3' })).text, /sent to the host/)
    await until(() => new RegExp(`\\[link RESULT ${id} from "far@[^"]+"\\] 1 2 3`).test(logged(0)))
    await until(async () => /✓ .*far: count to 3\n\s+⇒ 1 2 3/.test((await boss.tool('link_board')).text))

    const unsigned = await fetch(`http://127.0.0.1:${httpA}/deliver`, { method: 'POST', body: JSON.stringify({ to: 'x', msg: { kind: 'msg', text: 'hi' } }) })
    assert.equal(unsigned.status, 401)
  } finally {
    boss.stop()
    far.stop()
    for (const d of daemons) d.kill('SIGTERM')
  }
})

test('listen.mjs (a Claude Code hook) hands a waiting message to the session of its own window and exits 2; install is reversible', async t => {
  const { spawnSync } = await import('node:child_process')
  const LISTEN = new URL('./listen.mjs', import.meta.url).pathname
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'listen-'))
  // LINK_TTY '' : a window nothing can type into, like Windows Terminal.
  const s = start('claude', 'win', { LINK_HOME: home, LINK_TTY: '' })
  t.after(() => s.stop())
  await s.init()
  const me = await (async () => {
    for (let i = 0; i < 50; i++) {
      const f = fs.readdirSync(path.join(home, 'peers')).find(f => f.endsWith('.json'))
      const p = f && JSON.parse(fs.readFileSync(path.join(home, 'peers', f), 'utf8'))
      if (p?.chain?.length) return p
      await new Promise(r => setTimeout(r, 200))
    }
    assert.fail('server never recorded its process chain')
  })()
  const hook = spawn('node', [LISTEN], { env: { ...process.env, LINK_HOME: home }, stdio: ['pipe', 'pipe', 'pipe'] })
  hook.stdin.end('{}')
  let err = ''
  hook.stderr.on('data', d => (err += d))
  const exited = new Promise(r => hook.on('exit', r))
  await new Promise(r => setTimeout(r, 1500))
  // a second hook (the next turn) leaves the waiting one alone
  const second = spawnSync('node', [LISTEN], { env: { ...process.env, LINK_HOME: home }, input: '{}', encoding: 'utf8', timeout: 30_000 })
  assert.equal(second.status, 0)
  const box = path.join(home, 'inbox', me.id)
  fs.mkdirSync(box, { recursive: true })
  fs.writeFileSync(path.join(box, '1.json'), JSON.stringify({ kind: 'msg', from: 'x', fromName: 'boss@Peemai', at: Date.now(), text: 'hi there' }))
  assert.equal(await exited, 2)
  assert.match(err, /\[link MESSAGE from "boss@Peemai"\] hi there \(To answer, call link_tell with to "boss@Peemai"/)
  assert.equal(fs.readdirSync(box).length, 0)
  s.stop()

  const fakeHome = fs.mkdtempSync(path.join(os.tmpdir(), 'home-'))
  fs.mkdirSync(path.join(fakeHome, '.claude'))
  const settings = path.join(fakeHome, '.claude', 'settings.json')
  fs.writeFileSync(settings, JSON.stringify({ hooks: { Stop: [{ hooks: [{ type: 'command', command: 'echo mine' }] }] } }))
  const env = { ...process.env, HOME: fakeHome, USERPROFILE: fakeHome }
  assert.equal(spawnSync('node', [LISTEN, 'install'], { env }).status, 0)
  assert.equal(spawnSync('node', [LISTEN, 'install'], { env }).status, 0) // twice: still one entry
  let j = JSON.parse(fs.readFileSync(settings, 'utf8'))
  for (const ev of ['SessionStart', 'Stop']) {
    const ours = j.hooks[ev].flatMap(g => g.hooks).filter(h => h.command.includes('listen.mjs'))
    assert.equal(ours.length, 1)
    assert.equal(ours[0].asyncRewake, true)
  }
  assert.equal(spawnSync('node', [LISTEN, 'uninstall'], { env }).status, 0)
  j = JSON.parse(fs.readFileSync(settings, 'utf8'))
  assert.deepEqual(j, { hooks: { Stop: [{ hooks: [{ type: 'command', command: 'echo mine' }] }] } })
})

test('link_peers lists AI sessions in other panes of the same tmux window that have not joined', async t => {
  const bin = fs.mkdtempSync(path.join(os.tmpdir(), 'win-'))
  fs.writeFileSync(path.join(bin, 'codex'), '#!/bin/sh\nsleep 30\n', { mode: 0o755 })
  const fake = spawn(path.join(bin, 'codex'), [], { stdio: 'ignore' })
  fs.writeFileSync(path.join(bin, 'tmux'), `#!/bin/sh\necho "%1 $$"\necho "%7 ${fake.pid}"\n`, { mode: 0o755 })
  const a = start('claude', 'win-a', { LINK_PANE: '%1', PATH: `${bin}:${process.env.PATH}` })
  t.after(() => { fake.kill(); a.stop() })
  await a.init()
  const r = await a.tool('link_peers')
  fake.kill()
  a.stop()
  assert.match(r.text, /not linked yet: codex \(pane %7\)/)
})

test('the Windows SendKeys script escapes + ^ % ~ ( ) { } [ ] with real backslashes', async () => {
  const { WIN_SEND_SCRIPT } = await import('./proc.mjs')
  assert.ok(WIN_SEND_SCRIPT.includes('"[\\+\\^%~\\(\\)\\{\\}\\[\\]]"'), WIN_SEND_SCRIPT)
})

test('claude-worker.sh opens only trusted folders, names the worker, and never runs headless', async () => {
  const { spawnSync } = await import('node:child_process')
  const script = new URL('./claude-worker.sh', import.meta.url).pathname
  const trusted = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'cw-trusted-')))
  const other = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'cw-other-')))
  const cfg = path.join(trusted, 'claude.json')
  fs.writeFileSync(cfg, JSON.stringify({ projects: { [trusted]: { hasTrustDialogAccepted: true } } }))
  const run = (...a) => spawnSync('bash', [script, '-n', ...a], { encoding: 'utf8', env: { ...process.env, CLAUDE_JSON: cfg } })
  const ok = run('-d', trusted, '-N', 'claude-t1', '-m', 'sonnet', '-p', 'do x')
  assert.equal(ok.status, 0)
  assert.match(ok.stdout, /LINK_NAME=claude-t1 .*claude --model sonnet /)
  assert.match(ok.stdout, /link_report/)
  assert.doesNotMatch(ok.stdout, / -p /)
  assert.equal(run('-d', other).status, 3)
  assert.equal(run('-d', trusted, '-m', 'x;rm -rf /').status, 2)
  assert.equal(run('-d', trusted, '-N', 'bad name').status, 2)
})

test('install-skill.sh copies the share skill into the skill folders that exist', async () => {
  const { spawnSync } = await import('node:child_process')
  const script = new URL('./install-skill.sh', import.meta.url).pathname
  const a = fs.mkdtempSync(path.join(os.tmpdir(), 'sk-a-'))
  const r = spawnSync('bash', [script, 'share'], { encoding: 'utf8', env: { ...process.env, SKILLS_DIRS: `${a}:${a}-missing` } })
  assert.equal(r.status, 0)
  assert.ok(fs.existsSync(path.join(a, 'share', 'SKILL.md')))
  assert.match(r.stdout, /skip .*-missing/)
  assert.equal(spawnSync('bash', [script, 'no/such'], { encoding: 'utf8' }).status, 2)
})

test('picker.mjs merges Claude, Codex and agy sessions from bridge, tmux and processes, and renders a clickable left sidebar', async () => {
  const { buildSessionGroups, renderSidebar, focusSession } = await import('./picker.mjs')
  const now = 10_000
  const { groups, flat } = buildSessionGroups({
    now,
    hostId: 'id-claude',
    bridgePeers: [
      { id: 'id-claude', name: 'claude-host', cli: 'claude', cwd: '/work/app', pid: 100, tty: 'ttys001', pane: '', seen: now },
      { id: 'id-codex-new', name: 'codex-1', cli: 'codex', cwd: '/work/app', pid: 201, tty: '', pane: '%2', seen: now },
      { id: 'id-codex-old', name: 'codex-stale', cli: 'codex', cwd: '/work/app', pid: 202, tty: '', pane: '', seen: now },
      { id: 'id-agy', name: 'agy-1', cli: 'agy', cwd: '/work/app', pid: 301, tty: 'ttys003', pane: '', seen: now },
    ],
    tmuxPanes: [
      { cli: 'codex', pid: 201, session: 'ai-link', windowIndex: 1, windowName: 'codex-1', pane: '%2', cwd: '/work/app', paneActive: false, windowActive: false, tty: 'ttys010' },
      { cli: 'agy', pid: 399, session: 'ai-link', windowIndex: 2, windowName: 'agy-unlinked', pane: '%3', cwd: '/work/other', paneActive: true, windowActive: true, tty: 'ttys011' },
    ],
    procWindows: [
      { cli: 'claude', tty: 'ttys001', pid: 100, cwd: '/work/app' },
      { cli: 'codex', tty: 'ttys002', pid: 202, cwd: '/work/app' },
      { cli: 'agy', tty: 'ttys003', pid: 301, cwd: '/work/app' },
    ],
    etimes: new Map([[201, 10], [202, 500]]),
  })

  assert.deepEqual(groups.map(g => g.cli), ['claude', 'codex', 'agy'])
  assert.equal(groups[0].items.length, 1)
  assert.equal(groups[0].items[0].isHost, true)
  assert.equal(groups[1].items.some(i => i.name === 'codex-1' && i.pane === '%2'), true)
  assert.equal(groups[2].items.length, 2)
  assert.equal(groups[2].items.some(i => i.name === 'agy-unlinked' && i.pane === '%3'), true)

  const { screen, rowMap } = renderSidebar({ groups, selectedIndex: 1, width: 32, height: 24, mode: 'tmux', now })
  assert.match(screen, /AI-LINK WORKSPACE/)
  assert.match(screen, /CLAUDE/)
  assert.match(screen, /CODEX/)
  assert.match(screen, /AGY/)
  assert.equal(rowMap.size, flat.length)

  const logFile = path.join(HOME, 'picker-focus.log')
  const res = await focusSession(flat[0], { logFile })
  assert.equal(res.ok, true)
  assert.match(fs.readFileSync(logFile, 'utf8'), /claude-host/)
})

test('hosts.mjs keeps several hosts at once and still reads the old host.json', async () => {
  const { readHosts, addHost, removeHost, hostIds } = await import('./hosts.mjs')
  const { buildSessionGroups } = await import('./picker.mjs')
  const h = fs.mkdtempSync(path.join(os.tmpdir(), 'hosts-'))
  fs.writeFileSync(path.join(h, 'host.json'), JSON.stringify({ id: 'old', name: 'old-host' }))
  addHost(h, 'a', 'host-a')
  addHost(h, 'b', 'host-b')
  assert.deepEqual([...hostIds(h)].sort(), ['a', 'b', 'old'])
  removeHost(h, 'old')
  removeHost(h, 'a')
  assert.deepEqual(readHosts(h), [{ id: 'b', name: 'host-b' }])
  const { flat } = buildSessionGroups({
    now: 1, hostIds: ['x', 'y'],
    bridgePeers: ['x', 'y', 'z'].map((id, i) => ({ id, name: `claude-${id}`, cli: 'claude', cwd: `/w/${id}`, pid: 10 + i, tty: `ttys0${i}`, pane: '', seen: 1 })),
  })
  assert.deepEqual(flat.filter(i => i.isHost).map(i => i.id).sort(), ['x', 'y'])
})

test('picker.mjs never labels a tmux pane with a version-number window name (Claude Code renames its window to e.g. 2.1.332)', async () => {
  const { buildSessionGroups } = await import('./picker.mjs')
  const now = 10_000
  const pane = (cli, windowName, id) => ({ cli, pid: 900 + Number(id), session: 'work', windowIndex: Number(id), windowName, pane: `%${id}`, cwd: '/w', paneActive: false, windowActive: false, tty: `ttys9${id}` })
  const { flat } = buildSessionGroups({
    now,
    tmuxPanes: [pane('claude', '2.1.332', 1), pane('tmux', '2.1.332', 2), pane('agy', 'designer', 3)],
  })
  const name = p => flat.find(i => i.pane === p)?.name
  assert.equal(name('%1'), 'claude-1')
  assert.equal(name('%2'), 'work:2')
  assert.equal(name('%3'), 'designer')
})

test('picker sidebar buttons act on the pane last clicked in tmux, never the sidebar or the bottom pane', async () => {
  const { focusedPaneFrom } = await import('./picker.mjs')
  // Clicked the top-right pane %9, then the sidebar %1 (now active): %9 is the window's last pane.
  assert.equal(focusedPaneFrom('%1\t1\t0\n%0\t0\t0\n%9\t0\t1\n%30\t0\t0\n', '%1'), '%9')
  // Clicked a pane and the picker refreshed before the sidebar was clicked: the active pane wins.
  assert.equal(focusedPaneFrom('%1\t0\t1\n%9\t1\t0\n%30\t0\t0\n', '%1'), '%9')
  // Nothing but the sidebar: no target.
  assert.equal(focusedPaneFrom('%1\t1\t0\n', '%1'), '')
})

test('model.mjs reads each CLI\'s current model from what it records', async () => {
  const m = await import('./model.mjs')
  assert.equal(m.prettyModel('claude-opus-5-5'), 'Opus 5.5')
  assert.equal(m.prettyModel('claude-sonnet-5-5-20261001'), 'Sonnet 5.5')
  assert.equal(m.prettyModel('claude-fable-5-2[1m]'), 'Fable 5.2 1M')
  assert.equal(m.prettyModel('gpt-6'), 'gpt-6')
  assert.equal(m.shortModel('Gemini 4 Hydrogen (High)'), 'Hydrogen High')
  assert.equal(m.shortModel('Opus 5.5'), 'Opus 5.5')
  const transcript = [
    JSON.stringify({ message: { model: 'claude-sonnet-5-5' } }),
    JSON.stringify({ message: { model: 'claude-opus-5-5' } }),
    JSON.stringify({ message: { model: '<synthetic>' } }),
    '{"partial',
  ].join('\n')
  assert.equal(m.modelFromTranscript(transcript), 'claude-opus-5-5')
  const log = 'x selected model override to backend: label="Gemini 4 Hydrogen (High)"\ny selected model override to backend: label="Gemini 4 Flash (Low)"\n'
  assert.equal(m.modelFromAgyLog(log), 'Gemini 4 Flash (Low)')
  assert.equal(m.modelFromCodexScreen('  >_ OpenAI Codex (v0.172.0)\n› Ask Codex\n  GPT-6-Luna high · Context 0% used · mon…\n'), 'GPT-6-Luna high')
  assert.equal(m.modelFromCodexScreen('no footer here'), '')
  const start = new Date(2026, 10, 27, 9, 49, 10).getTime()
  assert.equal(m.agyLogForStart(['cli-20261127_094815.log', 'cli-20261127_094910.log', 'cli-20261127_094911.log'], start), 'cli-20261127_094910.log')
  assert.equal(m.agyLogForStart(['cli-20261127_095307.log'], start), '')
})

test('chat.mjs turns Claude and Codex transcripts into a readable chat and splits it into stable pieces', async () => {
  const c = await import('./chat.mjs')
  const claude = [
    { type: 'user', message: { content: 'fix the picker' } },
    { type: 'user', isMeta: true, message: { content: 'hidden reminder' } },
    { type: 'user', message: { content: '<command-name>/model</command-name>' } },
    { type: 'assistant', message: { content: [{ type: 'text', text: 'Looking at it.' }, { type: 'tool_use', name: 'Bash', input: { command: 'ls -la' } }] } },
    { type: 'user', message: { content: [{ type: 'tool_result', content: 'files' }] } },
    { type: 'assistant', message: { content: [{ type: 'text', text: 'Done.' }] } },
  ].map(x => JSON.stringify(x)).join('\n')
  assert.equal(c.renderClaudeTranscript(claude), '❯ fix the picker\n\n⏺ Looking at it.\n\n⏺ Bash(ls -la)\n\n⏺ Done.')
  const codex = [
    { type: 'session_meta', payload: { id: 'x' } },
    { type: 'response_item', payload: { type: 'message', role: 'user', content: [{ type: 'input_text', text: '<environment_context>...' }] } },
    { type: 'response_item', payload: { type: 'message', role: 'user', content: [{ type: 'input_text', text: 'hi' }] } },
    { type: 'response_item', payload: { type: 'function_call', name: 'shell', arguments: JSON.stringify({ cmd: ['ls', '-la'] }) } },
    { type: 'response_item', payload: { type: 'message', role: 'assistant', content: [{ type: 'output_text', text: 'Hello!' }] } },
  ].map(x => JSON.stringify(x)).join('\n')
  assert.equal(c.renderCodexRollout(codex), '❯ hi\n\n⏺ shell(ls -la)\n\n⏺ Hello!')
  const text = Array.from({ length: 100 }, (_, i) => `line ${i} ${'x'.repeat(40)}`).join('\n')
  const pieces = c.chunkText(text, 500)
  assert.ok(pieces.every(p => p.length <= 500))
  assert.equal(pieces.join('\n'), text)
  // Growing the chat changes only the last piece.
  const grown = c.chunkText(text + '\nmore', 500)
  assert.deepEqual(grown.slice(0, pieces.length - 1), pieces.slice(0, -1))
  assert.deepEqual(c.chunkText('', 500), [''])
  assert.ok(c.chunkText('y'.repeat(1200), 500).every(p => p.length <= 500))
})

test('picker.sh and link-workspace.sh validate arguments and build commands in dry-run mode', async () => {
  const { spawnSync } = await import('node:child_process')
  const pickerSh = new URL('./picker.sh', import.meta.url).pathname
  const wsSh = new URL('./link-workspace.sh', import.meta.url).pathname

  const pFull = spawnSync('bash', [pickerSh, '-n', '-d', os.tmpdir()], { encoding: 'utf8' })
  assert.equal(pFull.status, 0)
  assert.match(pFull.stdout, /fullscreen: .*picker\.mjs/)
  const pOk = spawnSync('bash', [pickerSh, '-n', '-w', '320', '-d', os.tmpdir()], { encoding: 'utf8' })
  assert.equal(pOk.status, 0)
  assert.match(pOk.stdout, /sidebar\(320px\): .*picker\.mjs/)
  assert.equal(spawnSync('bash', [pickerSh, '-n', '-w', '50'], { encoding: 'utf8' }).status, 2)

  const wOk = spawnSync('bash', [wsSh, '-n', '-s', 'work-1', '-m', 'all', '-w', '30', '-d', os.tmpdir()], { encoding: 'utf8' })
  assert.equal(wOk.status, 0)
  assert.match(wOk.stdout, /workspace session=work-1 mode=all width=30/)
  assert.equal(spawnSync('bash', [wsSh, '-n', '-m', 'bogus'], { encoding: 'utf8' }).status, 2)
  assert.equal(spawnSync('bash', [wsSh, '-n', '-w', '10'], { encoding: 'utf8' }).status, 2)
})

test('picker.mjs discovers past Claude, Codex and agy sessions and resumes/continues them', async () => {
  const { readPastSessions, buildSessionGroups, renderSidebar, focusSession, continueLatestCli, resumeCommandFor, continueCommandFor, ago } = await import('./picker.mjs')
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'picker-past-'))
  const claudeDir = path.join(root, 'claude-projects', '-work-app')
  const codexDir = path.join(root, 'codex-sessions', '2026', '11', '24')
  const agyDir = path.join(root, 'agy')
  fs.mkdirSync(claudeDir, { recursive: true })
  fs.mkdirSync(codexDir, { recursive: true })
  fs.mkdirSync(agyDir, { recursive: true })

  fs.writeFileSync(path.join(claudeDir, '11111111-1111-1111-1111-111111111111.jsonl'), [
    JSON.stringify({ type: 'mode', mode: 'normal', sessionId: '11111111-1111-1111-1111-111111111111' }),
    JSON.stringify({ type: 'user', cwd: '/work/app', sessionId: '11111111-1111-1111-1111-111111111111', message: { role: 'user', content: 'build the login screen' } }),
  ].join('\n') + '\n')

  fs.writeFileSync(path.join(codexDir, 'rollout-2026-11-24T10-00-00-22222222-2222-2222-2222-222222222222.jsonl'), [
    JSON.stringify({ type: 'session_meta', payload: { id: '22222222-2222-2222-2222-222222222222', cwd: '/work/api' } }),
    JSON.stringify({ type: 'response_item', payload: { role: 'user', content: [{ type: 'input_text', text: '<environment_context>skip me</environment_context>' }] } }),
    JSON.stringify({ type: 'response_item', payload: { role: 'user', content: [{ type: 'input_text', text: 'fix flaky webhook test' }] } }),
  ].join('\n') + '\n')

  fs.writeFileSync(path.join(agyDir, 'history.jsonl'), [
    JSON.stringify({ display: '/clear', timestamp: 1000, workspace: '/work/web', conversationId: '33333333-3333-3333-3333-333333333333', type: 'slash_command' }),
    JSON.stringify({ display: 'add dark mode toggle', timestamp: 2000, workspace: '/work/web', conversationId: '33333333-3333-3333-3333-333333333333' }),
  ].join('\n') + '\n')

  const past = readPastSessions({
    claudeDir: path.join(root, 'claude-projects'),
    codexDir: path.join(root, 'codex-sessions'),
    agyDir,
    limitPerCli: 5,
  })
  assert.equal(past.length, 3)
  assert.equal(past.find(p => p.cli === 'claude')?.name, 'build the login screen')
  assert.equal(past.find(p => p.cli === 'codex')?.name, 'fix flaky webhook test')
  assert.equal(past.find(p => p.cli === 'agy')?.name, 'add dark mode toggle')

  const now = 10_000_000
  const { groups, flat } = buildSessionGroups({
    now,
    bridgePeers: [{ id: 'live-claude', name: 'claude-live', cli: 'claude', cwd: '/work/app', pid: 100, tty: 'ttys001', pane: '', seen: now }],
    procWindows: [{ cli: 'claude', tty: 'ttys001', pid: 100, cwd: '/work/app' }],
    pastSessions: past,
  })
  assert.equal(groups[0].items[0].isPast, undefined)
  assert.equal(groups[0].items[1].isPast, true)
  assert.equal(flat.filter(i => i.isPast).length, 3)

  // Render includes past icon (↺) and live/past counts (narrow sidebar)
  const { screen, rowMap } = renderSidebar({ groups, selectedIndex: 1, width: 36, height: 24, now })
  assert.match(screen, /↺/)
  assert.match(screen, /1 live · 1 past/)
  assert.equal(rowMap.size, flat.length)

  // Wide full-screen render draws 3 side-by-side tables (AGY, CLAUDE, CODEX) with 2D hitMap
  const wide = renderSidebar({ groups, selectedIndex: 0, width: 120, height: 30, now })
  assert.equal(wide.layout, 'tables')
  assert.match(wide.screen, /AI-LINK SESSION PICKER/)
  assert.match(wide.screen, /AGY \(0 live · 1 past\)/)
  assert.match(wide.screen, /CLAUDE \(1 live · 1 past\)/)
  assert.match(wide.screen, /CODEX \(0 live · 1 past\)/)
  assert.equal(wide.hitMap.length, flat.length)
  // All 3 columns have distinct horizontal ranges
  const colStarts = new Set(wide.hitMap.map(h => h.colStart))
  assert.equal(colStarts.size, 3)

  // Resume commands and focusSession delegation
  assert.match(resumeCommandFor('claude', '11111111-1111-1111-1111-111111111111'), /claude --resume '11111111-1111-1111-1111-111111111111'/)
  assert.match(resumeCommandFor('codex', '22222222-2222-2222-2222-222222222222', '/work/api'), /codex resume -C '\/work\/api'.*'22222222-2222-2222-2222-222222222222'/)
  assert.match(resumeCommandFor('agy', '33333333-3333-3333-3333-333333333333'), /agy --resume '33333333-3333-3333-3333-333333333333'/)
  assert.equal(resumeCommandFor('claude', 'bad;rm -rf /'), '')
  assert.match(continueCommandFor('claude'), /claude --continue/)
  assert.match(continueCommandFor('codex'), /codex resume --last/)
  assert.match(continueCommandFor('agy'), /agy --continue/)
  assert.equal(ago(3 * 86_400_000), '3d')

  const logFile = path.join(root, 'resume.log')
  const r1 = await focusSession(groups[0].items[1], { logFile, dir: root })
  assert.equal(r1.ok, true)
  const r2 = await continueLatestCli('agy', { logFile, dir: root })
  assert.equal(r2.ok, true)
  const r3 = await focusSession(groups[0].items[1], { logFile, dir: root, inTmux: true })
  assert.equal(r3.ok, true)
  const logLines = fs.readFileSync(logFile, 'utf8').trim().split('\n').map(l => JSON.parse(l))
  assert.equal(logLines[0].action, 'resume')
  assert.equal(logLines[0].sessionId, '11111111-1111-1111-1111-111111111111')
  assert.equal(logLines[1].action, 'continue')
  assert.equal(logLines[1].cli, 'agy')
  assert.equal(logLines[2].action, 'resume')
  assert.equal(logLines[2].inTmux, true)

  // Non-AI tmux windows appear in a dedicated TMUX WINDOWS panel in the full-screen view
  const withTmux = buildSessionGroups({
    now,
    tmuxPanes: [
      { cli: 'tmux', pid: 400, session: 'dev', windowIndex: 0, windowName: 'server', pane: '%9', cwd: '/work/api', paneActive: true, windowActive: true, attached: false, tty: 'ttys020' },
    ],
    pastSessions: past,
  })
  const tmuxWide = renderSidebar({ groups: withTmux.groups, selectedIndex: withTmux.flat.length - 1, width: 120, height: 30, now })
  assert.match(tmuxWide.screen, /\[\+Win\]/)
  assert.match(tmuxWide.screen, /\[\+SplitH\]/)
  assert.match(tmuxWide.screen, /\[\+SplitV\]/)
  assert.match(tmuxWide.screen, /TMUX WINDOWS \(1\)/)
  assert.match(tmuxWide.screen, /dev:0 server/)
  assert.match(tmuxWide.screen, /detached/)
  assert.equal(tmuxWide.hitMap.length, withTmux.flat.length)
  assert.ok(tmuxWide.buttonMap.some(b => b.action === 'new-window' && b.row === 1 && b.colStart === 2))
  assert.ok(tmuxWide.buttonMap.some(b => b.action === 'split-h'))
  assert.ok(tmuxWide.buttonMap.some(b => b.action === 'split-v'))
  assert.ok(tmuxWide.buttonMap.some(b => b.action === 'resize-left'))
  assert.ok(tmuxWide.buttonMap.some(b => b.action === 'resize-right'))
  assert.ok(tmuxWide.buttonMap.some(b => b.action === 'rename'))
  assert.ok(tmuxWide.buttonMap.some(b => b.action === 'kill'))

  // tmuxControlAction logs all tmux window/pane control actions cleanly
  const { tmuxControlAction } = await import('./picker.mjs')
  const tmuxItem = withTmux.flat[withTmux.flat.length - 1]
  for (const act of ['new-window', 'split-h', 'split-v', 'resize-left', 'resize-right', 'zoom', 'kill']) {
    const r = await tmuxControlAction(act, tmuxItem, { logFile, dir: root })
    assert.equal(r.ok, true)
  }
  const rRen = await tmuxControlAction('rename', tmuxItem, { logFile, dir: root, newName: 'api-srv' })
  assert.equal(rRen.ok, true)
  const allLogs = fs.readFileSync(logFile, 'utf8')
  assert.match(allLogs, /"action":"tmux:new-window"/)
  assert.match(allLogs, /"action":"tmux:resize-right"/)
  assert.match(allLogs, /"newName":"api-srv"/)

  // Regression: narrow 23-col tmux sidebar with 169 past sessions never wraps lines or shifts buttonMap off row 2
  const manyPast = Array.from({ length: 169 }, (_, i) => ({
    cli: 'claude',
    sessionId: `sess-${i}`,
    name: `long session title number ${i}`,
    cwd: '/Users/pauldenchat',
    seen: now - i * 60_000,
  }))
  const narrowMany = buildSessionGroups({ now, pastSessions: manyPast })
  const narrow32 = renderSidebar({ groups: narrowMany.groups, selectedIndex: 0, width: 32, height: 24, mode: 'tmux', now })
  assert.ok(narrow32.buttonMap.some(b => b.action === 'split-h' && b.label === '[+H]' && b.row === 2))
  assert.ok(narrow32.buttonMap.some(b => b.action === 'split-v' && b.label === '[+V]' && b.row === 2))
  const narrowRender = renderSidebar({ groups: narrowMany.groups, selectedIndex: 0, width: 23, height: 24, mode: 'tmux', now })
  assert.match(narrowRender.screen, /\x1b\[\?7l/)
  assert.ok(narrowRender.buttonMap.every(b => b.row === 2))
  assert.ok(narrowRender.buttonMap.some(b => b.action === 'split-h'))
  assert.ok(narrowRender.buttonMap.some(b => b.action === 'split-v'))
  // Verify every positioned line fits within 23 visible chars
  const plainLines = narrowRender.screen
    .replace(/\x1b\[\?7l\x1b\[H\x1b\[2J/, '')
    .split(/\x1b\[\d+;1H/)
    .filter(Boolean)
    .map(l => l.replace(/\x1b\[[0-9;?]*[A-Za-z]/g, ''))
  for (const l of plainLines) {
    assert.ok(l.length <= 23, `line wrapped (${l.length} > 23): "${l}"`)
  }
})

test('link-bridge uses only tmux AI peers by default unless include_non_tmux is explicitly requested', async t => {
  const tmuxHome = fs.mkdtempSync(path.join(os.tmpdir(), 'link-tmux-only-'))
  const host = start('claude', 'tmux-host', { LINK_HOME: tmuxHome, LINK_PANE: '%10' })
  const tmuxWorker = start('agy', 'tmux-agy', { LINK_HOME: tmuxHome, LINK_PANE: '%11' })
  const looseWorker = start('codex', 'loose-worker', { LINK_HOME: tmuxHome, LINK_PANE: '', LINK_TTY: 'ttys888' })
  t.after(() => { for (const s of [host, tmuxWorker, looseWorker]) s.stop() })
  for (const s of [host, tmuxWorker, looseWorker]) await s.init()
  await new Promise(r => setTimeout(r, 300))

  // Default link_peers hides non-tmux session and shows hidden count note
  const peersDefault = await host.tool('link_peers')
  assert.match(peersDefault.text, /tmux-agy\s+\[agy\]/)
  assert.doesNotMatch(peersDefault.text, /loose-worker/)
  assert.match(peersDefault.text, /1 non-tmux session\(s\) hidden/)

  // Default link_host + link_assign(all) assigns ONLY to tmux-agy
  await host.tool('link_host', { on: true })
  const assignAll = await host.tool('link_assign', { worker: 'all', task: 'tmux task' })
  assert.match(assignAll.text, /tmux-agy/)
  assert.doesNotMatch(assignAll.text, /loose-worker/)

  // Direct link_assign / link_tell to a non-tmux peer refuses by default
  const assignRefused = await host.tool('link_assign', { worker: 'loose-worker', task: 'x' })
  assert.equal(assignRefused.isError, true)
  assert.match(assignRefused.text, /outside tmux/)
  const tellRefused = await host.tool('link_tell', { to: 'loose-worker', text: 'hi' })
  assert.equal(tellRefused.isError, true)
  assert.match(tellRefused.text, /outside tmux/)

  // Explicit include_non_tmux: true succeeds
  const peersAll = await host.tool('link_peers', { include_non_tmux: true })
  assert.match(peersAll.text, /loose-worker/)
  const tellOk = await host.tool('link_tell', { to: 'loose-worker', text: 'explicit ask', include_non_tmux: true })
  assert.equal(tellOk.isError, false)
  assert.match(tellOk.text, /Sent to loose-worker/)
  const assignOk = await host.tool('link_assign', { worker: 'loose-worker', task: 'explicit task', include_non_tmux: true })
  assert.equal(assignOk.isError, false)
  assert.match(assignOk.text, /loose-worker/)

  for (const s of [host, tmuxWorker, looseWorker]) s.stop()
})

test('tmux-reap.sh kills SIGHUP-ignoring descendant processes by root PID without touching bystanders', async () => {
  const { spawnSync } = await import('node:child_process')
  const reaper = new URL('./tmux-reap.sh', import.meta.url).pathname
  const target = spawn('sh', ['-c', 'trap "" HUP; sleep 60'], { stdio: 'ignore' })
  const innocent = spawn('sh', ['-c', 'sleep 60'], { stdio: 'ignore' })
  const exited = new Promise(res => target.once('exit', () => res(true)))
  await new Promise(r => setTimeout(r, 150))
  const r = spawnSync('bash', [reaper, 'pid', String(target.pid)], { encoding: 'utf8' })
  assert.equal(r.status, 0)
  const reaped = await Promise.race([exited, new Promise(res => setTimeout(() => res(false), 1500))])
  assert.equal(reaped, true, 'target SIGHUP-ignoring process should be reaped')
  const innocentAlive = (() => {
    try { process.kill(innocent.pid, 0); return innocent.exitCode === null } catch { return false }
  })()
  assert.equal(innocentAlive, true, 'unrelated bystander process must remain alive')
  innocent.kill('SIGKILL')
})

test('radar.mjs reads pane states, rings once on change, parses Mac vitals and renders the sidebar', async () => {
  const { paneState, shouldRing, bar, parseBattery, parseDf, parseVmStat, fmtClock, fit, render, AI_CMD } = await import('./radar.mjs')
  const a = paneState('hello\nworld', undefined)
  assert.equal(a.state, 'idle')
  assert.equal(paneState('hello\nworld', a.hash).state, 'idle')
  assert.equal(paneState('hello\nworld\nmore', a.hash).state, 'working')
  assert.equal(paneState('Bash command\n Do you want to proceed?\n❯ 1. Yes', a.hash).state, 'waiting')
  assert.ok(shouldRing('working', 'waiting'))
  assert.ok(shouldRing('working', 'idle'))
  assert.ok(!shouldRing('waiting', 'waiting'))
  assert.ok(!shouldRing('idle', 'working'))
  assert.equal(bar(0.5, 4), '██░░')
  assert.ok(AI_CMD.test('claude') && AI_CMD.test('2.1.333') && !AI_CMD.test('zsh'))
  assert.deepEqual(parseBattery("Now drawing from 'Battery Power'\n -InternalBattery-0 (id=1)\t93%; discharging; 5:12 remaining"), { pct: 93, state: 'discharging' })
  const df = parseDf('Filesystem 1024-blocks Used Available Capacity\n/dev/disk3s5 1000000 800000 200000 80% /System/Volumes/Data')
  assert.ok(Math.abs(df.usedFrac - 0.8) < 1e-9)
  assert.equal(parseVmStat('Mach Virtual Memory Statistics: (page size of 1000 bytes)\nPages active: 100.\nPages wired down: 50.\nPages occupied by compressor: 50.', 400000), 0.5)
  assert.equal(fmtClock(61000), '01:01')
  assert.equal(fit('abcdef', 4).replace(/\x1b\[[0-9;]*m/g, ''), 'abc…')
  const st = { crew: [{ pane: '%9', where: 's:0', name: 'claude-1', cli: 'claude', state: 'waiting', since: 0 }], relay: { cfg: { url: 'x' }, agent: true, http: 503, note: '' }, cpu: 0.2, mem: 0.5, disk: { freeGB: 5, usedFrac: 0.95 }, batt: { pct: 50, state: 'charging' }, focusEnd: 0 }
  const { text, rowMap } = render(st, 30, 30, 1000)
  const plain = text.replace(/\x1b\[[0-9;]*m/g, '')
  assert.match(plain, /NEEDS YOU/)
  assert.match(plain, /503 offline/)
  assert.match(plain, /disk low/)
  assert.ok(rowMap.includes('%9'))
  assert.ok(plain.split('\n').every(l => l.length <= 30))
})

test('remote-tasks.mjs: task prompt, result parsing, worker choice and preview pick', async () => {
  const { taskPrompt, parseResult, pickWorker, pickPreviewFile, TaskStore } = await import('./remote-tasks.mjs')
  const line = taskPrompt('t1', 'make a\nlanding page', '/r/t1.md')
  assert.ok(!line.includes('\n') && line.includes('/r/t1.md') && line.startsWith('[remote task t1] make a landing page'))
  const r = parseResult('# Built the page\nfile: ~/site/index.html\n- url: https://x.dev\nnote one')
  assert.equal(r.summary, 'Built the page')
  assert.deepEqual(r.files, [path.join(os.homedir(), 'site/index.html')])
  assert.deepEqual(r.urls, ['https://x.dev'])
  assert.equal(r.notes, 'note one')
  const peers = [{ id: 'h', pane: '%1', isHost: true, state: 'idle' }, { id: 'a', pane: '%2', state: 'working' }, { id: 'b', pane: '%3', state: 'idle' }]
  assert.equal(pickWorker(peers, []).id, 'b')
  assert.equal(pickWorker(peers, [{ to: 'b', status: 'running' }]).id, 'a')
  assert.equal(pickPreviewFile(['/a/x.txt', '/a/page.html', '/a/shot.png']), '/a/shot.png')
  assert.equal(pickPreviewFile(['/a/x.txt']), null)
  const file = path.join(HOME, 'rt.json')
  const st = new TaskStore(file)
  st.add({ id: 't9', text: 'x', to: 'gone', toName: 'g' })
  assert.equal(JSON.parse(fs.readFileSync(file, 'utf8'))[0].status, 'running')
  assert.equal(st.summary()[0].id, 't9')
})

test('room.mjs: turn order, prompts, transcript parsing, room drawing and latest room', async () => {
  const { turnOrder, turnPrompt, planPrompt, parseTranscript, drawRoom, latestRoom, slug, wrap, mascotFor } = await import('./room.mjs')
  const a = { pane: '%1', cli: 'claude', name: 'claude-1' }, b = { pane: '%2', cli: 'codex', name: 'codex-1' }
  assert.deepEqual(turnOrder([a, b], 2).map(m => m.name), ['claude-1', 'codex-1', 'claude-1', 'codex-1'])
  const tp = turnPrompt({ id: 'r1', topic: 'ship v2', name: 'codex-1', file: '/x/t.md', round: 1, rounds: 2, others: ['claude-1'] })
  assert.ok(!tp.includes('\n') && tp.startsWith('[ROOM r1]') && tp.includes('- **codex-1:**') && tp.includes('/x/t.md'))
  const pp = planPrompt({ id: 'r1', topic: 'ship v2', name: 'claude-1', file: '/x/t.md', plan: '/o/room-ship-v2.md' })
  assert.ok(!pp.includes('\n') && pp.includes('/o/room-ship-v2.md') && pp.includes('## Action items'))
  assert.deepEqual(parseTranscript('# Meeting\n- **claude-1:** hi there\nnoise\n- **codex-1:** ok'), [{ who: 'claude-1', text: 'hi there' }, { who: 'codex-1', text: 'ok' }])
  assert.equal(slug('Ship v2: the plan!'), 'ship-v2-the-plan')
  assert.ok(wrap('one two three four', 7).every(l => l.length <= 7))
  assert.equal(mascotFor('nope'), mascotFor('other'))
  const lines = drawRoom({ id: 'r1', topic: 'ship v2', members: [a, b], speaking: 'codex-1', turn: 2, turns: 4, status: 'talking', transcript: '- **claude-1:** we should cut scope' }, 40, 30)
  const plain = lines.map(l => l.replace(/\x1b\[[0-9;]*m/g, ''))
  assert.equal(lines.length, 30)
  assert.ok(plain.every(l => l.length <= 40))
  assert.ok(plain.some(l => l.includes('codex-1 is thinking')))
  assert.ok(plain.some(l => l.includes('[◉o◉]')) && plain.some(l => l.includes('(•ᴗ•)')))
  assert.ok(plain.some(l => l.includes('claude-1: we should cut scope')))
  const dir = path.join(HOME, 'rooms')
  for (const [id, at] of [['r1', 1], ['r2', 5]]) { fs.mkdirSync(path.join(dir, id), { recursive: true }); fs.writeFileSync(path.join(dir, id, 'room.json'), JSON.stringify({ id, updatedAt: at })) }
  assert.equal(latestRoom(dir).id, 'r2')
  const { render } = await import('./radar.mjs')
  const st = { crew: [], relay: {}, cpu: 0, mem: 0, room: { id: 'r2', topic: 'ship v2', status: 'done', turn: 4, turns: 4, members: [a, b], plan: '/o/room-ship-v2.md' } }
  const side = render(st, 32, 80, 1000).text.replace(/\x1b\[[0-9;]*m/g, '')
  assert.match(side, /ROOM/)
  assert.match(side, /room-ship-v2\.md/)
  assert.doesNotMatch(side, /FOCUS|focus/)
})

test('room.mjs: room types (human discussion, AI debate, AI work) and the human voice', async () => {
  const { MODES, modeOf, sideOf, turnPrompt, planPrompt, humanSay, parseTranscript, drawRoom, HUMAN } = await import('./room.mjs')
  assert.deepEqual(Object.keys(MODES), ['meeting', 'discuss', 'debate', 'work', 'review'])
  assert.equal(modeOf('nope'), 'discuss')
  const ms = [{ name: 'a', cli: 'claude', pane: '%1' }, { name: 'b', cli: 'codex', pane: '%2' }, { name: 'c', cli: 'agy', pane: '%3' }]
  assert.deepEqual(ms.map(m => sideOf(ms, m.name)), ['FOR', 'AGAINST', 'FOR'])
  const base = { id: 'r1', topic: 'tabs beat spaces', name: 'b', file: '/x/t.md', rounds: 2, others: ['a', 'c'], outDir: '/w' }
  const deb = turnPrompt({ ...base, round: 1, mode: 'debate', side: 'AGAINST' })
  assert.ok(deb.includes('AI debate') && deb.includes('You argue AGAINST') && deb.includes('Motion: "tabs beat spaces"') && !deb.includes('\n'))
  const w1 = turnPrompt({ ...base, round: 1, mode: 'work' }), w2 = turnPrompt({ ...base, round: 2, mode: 'work' })
  assert.ok(w1.includes('Claim ONE') && w1.includes('Do not change any files'))
  assert.ok(w2.includes('do the part you claimed') && w2.includes('inside /w only'))
  const dis = turnPrompt({ ...base, round: 1 })
  assert.ok(dis.includes('Human discussion') && dis.includes(`human (${HUMAN})`))
  assert.ok(planPrompt({ ...base, plan: '/o/debate-x.md', mode: 'debate' }).includes('## Verdict'))
  assert.ok(planPrompt({ ...base, plan: '/o/work-x.md', mode: 'work' }).includes('## Left to do'))
  const f = path.join(HOME, 'human.md')
  fs.writeFileSync(f, '# t\n')
  assert.ok(humanSay(f, '  hello\n team  '))
  assert.ok(!humanSay(f, '   '))
  assert.deepEqual(parseTranscript(fs.readFileSync(f, 'utf8')), [{ who: HUMAN, text: 'hello team' }])
  const plain = drawRoom({ id: 'r1', mode: 'debate', topic: 'tabs', members: ms, turn: 1, turns: 6, status: 'talking', transcript: '' }, 40, 32).map(l => l.replace(/\x1b\[[0-9;]*m/g, ''))
  assert.ok(plain[0].includes('AI debate'))
  assert.ok(plain.some(l => l.includes('FOR')) && plain.some(l => l.includes('AGAINST')))
  assert.ok(plain.every(l => l.length <= 40))
  const typing = drawRoom({ id: 'r1', mode: 'discuss', topic: 't', members: ms, status: 'talking', transcript: '', typing: 'hi' }, 40, 30).map(l => l.replace(/\x1b\[[0-9;]*m/g, ''))
  assert.ok(typing.some(l => l.includes('you: hi')))
})

test('room.mjs: review room (presenter, roles, evidence, go/no-go)', async () => {
  const { roleOf, chairOf, decisionOf, turnPrompt, planPrompt, drawRoom, ROLES, PRESENTER } = await import('./room.mjs')
  const ms = [{ name: 'a', cli: 'claude', pane: '%1' }, { name: 'b', cli: 'codex', pane: '%2' }, { name: 'c', cli: 'agy', pane: '%3' }, { name: 'd', cli: 'codex', pane: '%4' }, { name: 'e', cli: 'agy', pane: '%5' }]
  assert.deepEqual(ms.map(m => roleOf(ms, m.name)), [PRESENTER, ...ROLES, 'security'])
  assert.deepEqual(ms.slice(0, 3).map(m => roleOf(ms, m.name, ['perf'])), [PRESENTER, 'perf', 'perf'])
  assert.equal(chairOf(ms, 'review').name, 'b')
  assert.equal(chairOf(ms.slice(0, 1), 'review').name, 'a')
  assert.equal(chairOf(ms, 'debate').name, 'a')
  assert.equal(decisionOf('# Review: x\n\nDecision: GO\n'), 'GO')
  assert.equal(decisionOf('**Decision:** NO-GO'), 'NO-GO')
  assert.equal(decisionOf('no decision here, go team'), '')
  const base = { id: 'r1', topic: 'the diff', file: '/x/t.md', rounds: 2, others: ['b'], outDir: '/w', mode: 'review' }
  const pres = turnPrompt({ ...base, name: 'a', round: 1, role: PRESENTER })
  assert.ok(pres.includes('PRESENTER') && pres.includes('what changed') && pres.includes('Cite evidence') && !pres.includes('\n'))
  const rev1 = turnPrompt({ ...base, name: 'b', round: 1, role: 'security' })
  assert.ok(rev1.includes('SECURITY reviewer') && rev1.includes('CRITICAL or MINOR') && rev1.includes('NO-GO') && rev1.includes('do not edit any file'))
  const rev2 = turnPrompt({ ...base, name: 'b', round: 2, role: 'security' })
  assert.ok(rev2.includes('Re-check') && rev2.includes('resolved'))
  const plan = planPrompt({ ...base, name: 'b', plan: '/o/review-x.md' })
  for (const k of ['Decision: GO', '## Blockers', '## Human override', 'override:', 'cannot block', 'not an approval', '## Not checked']) assert.ok(plan.includes(k), k)
  const plain = drawRoom({ id: 'r1', mode: 'review', roles: ROLES, topic: 'diff', members: ms.slice(0, 4), turn: 1, turns: 8, status: 'talking', transcript: '' }, 40, 32).map(l => l.replace(/\x1b\[[0-9;]*m/g, ''))
  assert.ok(plain[0].includes('Review'))
  assert.ok(plain.some(l => l.includes('presente')) && plain.some(l => l.includes('security')) && plain.some(l => l.includes('tests')))
  assert.ok(plain.at(-1).includes('t talk') && plain.every(l => l.length <= 40))
  const done = drawRoom({ id: 'r1', mode: 'review', topic: 'diff', members: ms.slice(0, 2), status: 'done', decision: 'NO-GO', plan: '/o/review-diff.md', transcript: '' }, 50, 30).map(l => l.replace(/\x1b\[[0-9;]*m/g, ''))
  assert.ok(done.some(l => l.includes('NO-GO') && l.includes('review-diff.md')))
})

test('room.mjs typeInto presses Enter again until the pane reacts', async () => {
  const { typeInto } = await import('./room.mjs')
  const sent = []
  let reactAfter = 2, enters = 0
  const tmux = async (_c, args) => {
    if (args[0] === 'send-keys') { sent.push(args.slice(3).join(' ')); if (args.at(-1) === 'Enter') enters++; return '' }
    return enters >= reactAfter ? `working ${enters}` : 'idle prompt'
  }
  assert.equal(await typeInto('%9', 'hello', { tmux, wait: async () => {} }), true)
  assert.equal(enters, 2)
  assert.equal(sent[0], '-l -- hello')
  enters = 0; reactAfter = 99
  assert.equal(await typeInto('%9', 'x', { tmux, wait: async () => {} }), false)
  assert.equal(enters, 3)
})

test('radar.mjs reads usage snapshots and formats reset times', async () => {
  const { readUsage, resetIn, parseGit } = await import('./radar.mjs')
  const d = fs.mkdtempSync(path.join(os.tmpdir(), 'usage-'))
  const now = Date.now()
  fs.writeFileSync(path.join(d, 'a.json'), JSON.stringify({ id: 'a', at: now - 1000, ctxPct: 10 }))
  fs.writeFileSync(path.join(d, 'old.json'), JSON.stringify({ id: 'old', at: now - 40 * 60 * 1000 }))
  assert.deepEqual(readUsage(d, now).map(u => u.id), ['a'])
  assert.equal(resetIn((now + 2 * 3600e3 + 5 * 60e3) / 1000, now), '2h05m')
  assert.equal(resetIn(new Date(now + 30 * 60e3 + 500).toISOString(), now), '30m')
  assert.equal(resetIn(now / 1000 - 10, now), 'now')
  assert.deepEqual(parseGit('main\n', ' M a\n?? b\n', '2\n'), { branch: 'main', changed: 2, ahead: 2 })
  assert.equal(parseGit('', '', ''), null)
})

test('width.mjs: emoji and CJK take two cells, cut and fit stay inside the width', async () => {
  const { strWidth, cutCells, fitCells } = await import('./width.mjs')
  assert.equal(strWidth('abc'), 3)
  assert.equal(strWidth('✅ ok'), 5)
  assert.equal(strWidth('日本'), 4)
  assert.equal(strWidth('\x1b[32mhi\x1b[0m'), 2)
  assert.equal(strWidth('é'), 1)
  for (const s of ['✅✅✅✅✅✅', '日本語のテキストです', 'plain text that is long', '\x1b[1m✅ bold\x1b[0m done']) {
    assert.ok(strWidth(cutCells(s, 7)) <= 7, s)
    assert.equal(strWidth(fitCells(s, 7)), 7, s)
  }
})

test('room.mjs: result summary for the panel, and wide text never overflows the room', async () => {
  const { summaryOf, drawRoom } = await import('./room.mjs')
  const deb = '# t\n\n## Verdict\n\nFOR won narrowly.\n\n## Strongest FOR points\n- x\n'
  assert.equal(summaryOf('debate', deb), 'FOR won narrowly.')
  assert.equal(summaryOf('review', '# R\n\nDecision: NO-GO\n\n## Why\nTests fail.\n\n## Reviewers\n- b: GO\n'), 'Decision: NO-GO\nTests fail.')
  assert.equal(summaryOf('discuss', '# t\n\nsum\n\n## Decisions\n- [ ] ship it\n- keep tests\n\n## Action items\n- a\n'), '• ship it\n• keep tests')
  assert.equal(summaryOf('work', '# t\n\nA short summary.\n'), 'A short summary.')
  const ms = [{ name: 'a', cli: 'claude', pane: '%1' }, { name: 'b', cli: 'codex', pane: '%2' }]
  const done = drawRoom({ id: 'r1', mode: 'debate', topic: 't', members: ms, status: 'done', plan: '/o/debate-t.md', summary: 'FOR won ✅✅ because 日本語 reasons '.repeat(4), transcript: '- **a:** hi\n' }, 40, 30).map(l => l.replace(/\x1b\[[0-9;]*m/g, ''))
  assert.ok(done.some(l => l.includes('VERDICT')) && done.some(l => l.includes('FOR won')))
  assert.ok(!done.some(l => l.includes('TRANSCRIPT')))
  const { strWidth } = await import('./width.mjs')
  assert.ok(done.every(l => strWidth(l) === 40), 'every line exactly 40 cells')
  const talk = drawRoom({ id: 'r1', mode: 'debate', topic: 't ✅', members: ms, status: 'talking', transcript: '- **a:** emoji ✅✅✅✅✅✅✅✅✅✅✅✅✅✅✅✅✅✅✅✅✅✅✅✅ end\n' }, 40, 30).map(l => l.replace(/\x1b\[[0-9;]*m/g, ''))
  assert.ok(talk.every(l => strWidth(l) === 40))
})

test('radar.mjs: Codex and agy usage parsing, and scrolling the sidebar', async () => {
  const { parseCodexLimits, parseAgyUsage, render, windowName } = await import('./radar.mjs')
  assert.deepEqual([300, 1440, 10080, 43200].map(windowName), ['5h', 'day', 'week', 'month'])
  const line = JSON.stringify({ type: 'event_msg', payload: { type: 'token_count', rate_limits: { primary: { used_percent: 3, window_minutes: 43200, resets_at: 1799506143 }, secondary: null, plan_type: 'free' } } })
  assert.deepEqual(parseCodexLimits(`{"x":1}\n${line}\n{"y":2}\n`), { plan: 'free', limits: [{ name: 'month', pct: 3, resetsAt: 1799506143 }] })
  assert.equal(parseCodexLimits('nothing'), null)
  const agy = JSON.stringify({ command: { data: { groups: [{ name: 'Gemini Models', buckets: [{ id: 'gemini-weekly', window: 'weekly', remaining_fraction: 0.25, reset_time: '2026-12-13T03:52:57Z' }, { id: 'gemini-5h', window: '5h', disabled: true, remaining_fraction: 1 }] }, { name: 'Claude and GPT models', buckets: [{ id: '3p-weekly', window: 'weekly', remaining_fraction: 1 }] }] } } })
  assert.deepEqual(parseAgyUsage(agy), [{ group: 'gemini', name: 'week', pct: 75, resetsAt: '2026-12-13T03:52:57Z' }, { group: 'gemini', name: '5h', pct: 0, resetsAt: null, off: true }, { group: 'clau/gpt', name: 'week', pct: 0, resetsAt: null }])
  assert.equal(parseAgyUsage('not json'), null)
  const st = { crew: Array.from({ length: 12 }, (_, i) => ({ pane: `%${i}`, name: `w-${i}`, cli: 'claude', state: 'idle', since: Date.now() })), tasks: [], usage: [], relay: {}, lan: { machines: [] }, codex: { plan: 'free', limits: [{ name: 'month', pct: 3 }] }, agy: { limits: [{ group: 'gemini', name: 'week', pct: 100 }] }, scroll: 0 }
  const strip = t => t.replace(/\x1b\[[0-9;]*m/g, '')
  let r
  try { r = render(st, 40, 20) } catch (e) { return assert.fail('render threw: ' + e.message) }
  assert.ok(st.scrollMax > 0, 'content taller than the pane can scroll')
  assert.ok(strip(r.text).split('\n').at(-1).includes('▼'))
  const firstPaneRow = r.rowMap.findIndex(Boolean)
  st.scroll = 5
  const r2 = render(st, 40, 20)
  assert.equal(r2.rowMap.findIndex(Boolean), firstPaneRow - 5, 'click rows move with the scroll')
  assert.ok(strip(r2.text).split('\n').at(-1).includes('▲'))
  st.scroll = 999
  const r3 = render(st, 40, 20)
  assert.equal(st.scroll, st.scrollMax)
  st.scroll = 0
  const tall = strip(render(st, 40, 200).text)
  assert.ok(tall.includes('USAGE') && tall.includes('ROOM'))
})

test('accounts.mjs: usage per account, tmux accounts first, others fold', async () => {
  const { accountFromEnv, envFromPs, buildAccounts, accountHomes, shortLimit } = await import('./accounts.mjs')
  const root = path.join(HOME, 'acc')
  fs.mkdirSync(path.join(root, 'claude', '2'), { recursive: true })
  fs.mkdirSync(path.join(root, 'codex', 'work'), { recursive: true })
  assert.deepEqual(accountHomes('claude', root, HOME).map(h => h.account), ['main', '2'])
  assert.equal(accountFromEnv('claude', { CLAUDE_CONFIG_DIR: path.join(root, 'claude', '2') }, root), '2')
  assert.equal(accountFromEnv('claude', {}, root), 'main')
  assert.equal(accountFromEnv('codex', { CODEX_HOME: '/elsewhere' }, root), 'main')
  assert.deepEqual(envFromPs('claude --x A=1 TMUX_PANE=%3 CODEX_HOME=/h/c'), { A: '1', TMUX_PANE: '%3', CODEX_HOME: '/h/c' })
  assert.equal(shortLimit('five_hour'), '5h')
  const list = buildAccounts({
    claude: [{ account: 'main', at: 5, rateLimits: { five_hour: { pct: 10 }, seven_day: { pct: 40 } } }, { account: '2', at: 4, rateLimits: { five_hour: { pct: 90 } } }],
    codex: { main: { limits: [{ name: 'month', pct: 3 }], at: 1 } },
    agy: { account: 'main', at: 2, limits: [{ group: 'gemini', name: 'week', pct: 99 }, { group: 'gemini', name: '5h', pct: 0 }, { group: 'clau/gpt', name: 'week', pct: 6 }] },
    inTmux: new Set(['claude:main', 'agy:main']),
    known: ['codex:work'],
  })
  assert.deepEqual(list.map(a => `${a.cli}:${a.account}:${a.inTmux}`), ['claude:main:true', 'claude:2:false', 'codex:main:false', 'codex:work:false', 'agy:main:true'])
  assert.deepEqual(list.find(a => a.cli === 'agy').limits.map(l => `${l.group} ${l.name} ${l.pct}`), ['gem wk 99', 'gem 5h 0', 'c+g wk 6'])
  assert.deepEqual(list.find(a => a.cli === 'codex' && a.account === 'main').limits[0].name, 'mo')
  // A cached account keeps its last values when it is not seen now.
  const again = buildAccounts({ cache: list, inTmux: new Set(['claude:main']) })
  assert.equal(again.find(a => a.account === '2').limits[0].pct, 90)

  const { render } = await import('./radar.mjs')
  const st = { crew: [], tasks: [], usage: [], relay: {}, lan: { machines: [] }, accounts: list, showAllAccounts: false }
  const strip = t => t.replace(/\x1b\[[0-9;]*m/g, '')
  const r = render(st, 42, 200)
  const t = strip(r.text)
  assert.ok(/claude\s+5h/.test(t) && t.includes('agy') && /gem\s+wk .*5h/.test(t) && /c\+g\s+wk/.test(t))
  assert.ok(!t.includes('claude·2') && !t.includes('codex'), 'accounts not in tmux are folded')
  assert.ok(t.includes('3 other accounts'))
  const btn = r.buttons.find(b => b.action === 'toggle-accounts')
  assert.ok(btn)
  st.showAllAccounts = true
  const t2 = strip(render(st, 42, 200).text)
  assert.ok(t2.includes('claude·2') && t2.includes('codex·work') && t2.includes('hide other accounts'))
  assert.ok(t2.split('\n').every(l => l.length <= 42))
})

test('regression fixes: server, cloud-agent, room, radar, picker, notify, width, tmux-open', async t => {
  // server.mjs: LINK_PANE="" overrides TMUX_PANE, LAN name@machine matching, and failed tmux keeps inbox
  const h = fs.mkdtempSync(path.join(os.tmpdir(), 'reg-srv-'))
  const bin = fs.mkdtempSync(path.join(os.tmpdir(), 'reg-bin-'))
  fs.writeFileSync(path.join(bin, 'tmux'), '#!/bin/sh\nexit 1\n', { mode: 0o755 })
  const s1 = start('claude', 'reg-host', { LINK_HOME: h, LINK_PANE: '', TMUX_PANE: '%99', LINK_TMUX_ONLY: '0', LINK_TTY: '' })
  const s2 = start('codex', 'reg-fail', { LINK_HOME: h, LINK_PANE: '%77', LINK_WAKE: '1', LINK_TTY: '', PATH: `${bin}:${process.env.PATH}` })
  t.after(() => { s1.stop(); s2.stop() })
  await s1.init()
  await s2.init()
  await new Promise(r => setTimeout(r, 200))
  assert.doesNotMatch((await s2.tool('link_peers')).text, /tmux:%99/)
  await s1.tool('link_tell', { to: 'reg-fail', text: 'keep me' })
  await new Promise(r => setTimeout(r, 200))
  assert.match((await s2.tool('link_inbox')).text, /keep me/)

  const remoteId = '11111111-2222-3333-4444-555555555555'
  fs.writeFileSync(path.join(h, 'peers', `${remoteId}.json`), JSON.stringify({ id: remoteId, name: 'boss', cli: 'claude', cwd: '/w', remote: true, machine: 'Air', pid: 0, seen: Date.now() }))
  assert.match((await s1.tool('link_tell', { to: 'boss@Air', text: 'hi lan' })).text, /Sent to boss/)

  // cloud-agent.mjs: safe to import without ~/.ai-link/cloud.json
  const ca = await import('./cloud-agent.mjs')
  assert.deepEqual(ca.parseSpawn('agy:2'), { cli: 'agy', account: '2' })
  assert.deepEqual(ca.parseSpawn('claude:main'), { cli: 'claude', account: '' })
  assert.equal(ca.parseSpawn('bogus'), null)
  assert.match(ca.sessionCommand({ cli: 'codex', account: '2' }), /codex 2/)

  // room.mjs: NO-GO summary has no "undefined", and small height keeps footer
  const { drawRoom } = await import('./room.mjs')
  const rDone = drawRoom({ id: 'r1', mode: 'review', topic: 't', members: [{ name: 'a', cli: 'claude', pane: '%1' }], status: 'done', plan: '/o/r.md', summary: 'Decision: NO-GO\nBlocker', transcript: '' }, 40, 20)
  assert.ok(!rDone.some(l => l.includes('undefined')))
  const rTiny = drawRoom({ id: 'r1', mode: 'discuss', topic: 't', members: [{ name: 'a', cli: 'claude', pane: '%1' }], status: 'talking', transcript: '- **a:** line1\n- **a:** line2\n' }, 40, 19)
  assert.equal(rTiny.length, 19)
  assert.ok(rTiny.at(-1).includes('q leave'))

  // radar.mjs: AI_CMD matches agy-real and numeric resetsAt never renders NaNd
  const { AI_CMD, render } = await import('./radar.mjs')
  assert.ok(AI_CMD.test('agy-real'))
  const rad = render({ crew: [], tasks: [], usage: [], relay: {}, lan: { machines: [] }, accounts: [{ cli: 'claude', account: 'main', inTmux: true, limits: [{ name: 'wk', pct: 100, resetsAt: '9999999999' }] }] }, 40, 40, 1000)
  assert.doesNotMatch(rad.text, /NaNd/)

  // picker.mjs: Codex $TMUX_PANE is not double-escaped
  const { resumeCommandFor, continueCommandFor } = await import('./picker.mjs')
  assert.ok(resumeCommandFor('codex', '22222222-2222-2222-2222-222222222222').includes('LINK_PANE=\\"$TMUX_PANE\\"'))
  assert.ok(!resumeCommandFor('codex', '22222222-2222-2222-2222-222222222222').includes('\\$TMUX_PANE'))
  assert.ok(continueCommandFor('codex').includes('LINK_PANE=\\"$TMUX_PANE\\"'))

  // notify.mjs: single quotes in where are safely quoted
  const { buildNotification } = await import('./notify.mjs')
  const n = buildNotification({ cli: 'claude', name: 'c', state: 'idle', pane: '%1', where: "a'b:0" })
  assert.ok(n.jump.includes("'a'\\''b:0'"))

  // width.mjs: cutCells(s, 0) returns ''
  const { cutCells } = await import('./width.mjs')
  assert.equal(cutCells('abc', 0), '')

  // tmux-open.sh: --dry-run succeeds with TMUX_PANE unset
  const { spawnSync } = await import('node:child_process')
  const tmuxOpen = new URL('./tmux-open.sh', import.meta.url).pathname
  const env = { ...process.env }; delete env.TMUX_PANE
  assert.equal(spawnSync('bash', [tmuxOpen, '--dry-run'], { env, encoding: 'utf8' }).status, 0)
})

test('room.mjs: meeting (human opens, AIs argue, no round limit, small chat view)', async () => {
  const { turnPrompt, planPrompt, drawRoom, summaryOf, aiStreak, HUMAN } = await import('./room.mjs')
  const ms = [{ name: 'claude-1', cli: 'claude', pane: '%1' }, { name: 'codex-2', cli: 'codex', pane: '%2' }]
  const p = turnPrompt({ id: 'r1', topic: 'drop the iOS app', name: 'codex-2', file: '/x/t.md', round: 37, rounds: 0, others: ['claude-1'], mode: 'meeting' })
  assert.ok(p.includes('turn 37, no round limit') && p.includes('attack the weakest point') && p.includes('at most 40 words') && !p.includes('\n'))
  assert.ok(planPrompt({ id: 'r1', topic: 't', name: 'claude-1', file: '/x/t.md', plan: '/o/meeting-t.md', mode: 'meeting' }).includes('## Still disputed'))
  assert.equal(summaryOf('meeting', '# t\n\n## Outcome\nClaude won.\n\n## Positions\n- a: x\n'), '• Claude won.'.replace('• ', ''))
  const said = [{ who: HUMAN }, { who: 'a' }, { who: 'b' }]
  assert.equal(aiStreak(said), 2)
  assert.equal(aiStreak([...said, { who: HUMAN }]), 0)
  const long = 'word '.repeat(60)
  const transcript = `# Meeting\n\n- **you:** drop the iOS app?\n- **claude-1:** No. ${long}\n- **codex-2:** Yes, claude-1 is wrong 😀 世界.\n`
  const v = drawRoom({ id: 'r1', mode: 'meeting', topic: 'drop the iOS app?', members: ms, turn: 3, turns: 0, status: 'talking', speaking: 'claude-1', transcript, typing: 'hold on' }, 36, 14)
  const plain = v.map(l => l.replace(/\x1b\[[0-9;]*m/g, ''))
  assert.equal(v.length, 14)
  assert.ok(plain[0].includes('MEETING') && plain[0].includes('turn 3'))
  assert.ok(plain.some(l => l.includes('claude-1 is typing')))
  assert.ok(plain.some(l => l.includes('codex-2: Yes')))
  assert.ok(plain.some(l => l.startsWith('> hold on')))
  assert.ok(plain.some(l => l.includes('/end')))
  const { strWidth } = await import('./width.mjs')
  assert.ok(plain.every(l => strWidth(l) <= 36))
  // No mascot table: the chat starts on line 4.
  assert.ok(!plain.some(l => l.includes('╭')))
  const paused = drawRoom({ mode: 'meeting', members: ms, status: 'paused', transcript, typing: '' }, 36, 14).map(l => l.replace(/\x1b\[[0-9;]*m/g, ''))
  assert.ok(paused.some(l => l.includes('say something')))
  const done = drawRoom({ mode: 'meeting', members: ms, status: 'done', summary: 'Claude won.', plan: '/o/meeting-t.md', transcript }, 36, 14).map(l => l.replace(/\x1b\[[0-9;]*m/g, ''))
  assert.ok(done.some(l => l.includes('MINUTES')) && done.some(l => l.includes('Claude won')) && done.some(l => l.includes('q leave')))
})

test('notify.mjs: room notifications (answered you, paused, result ready) with mascot and jump', async () => {
  const { buildRoomNotification } = await import('./notify.mjs')
  const r = buildRoomNotification({ event: 'reply', label: 'Meeting', name: 'codex-2', cli: 'codex', text: 'No, ' + 'x'.repeat(300), pane: '%28' })
  assert.match(r.title, /codex-2 answered you/)
  assert.ok(r.message.length <= 180 && r.message.endsWith('…'))
  assert.match(r.image, /codex\.png$/)
  assert.match(r.jump, /select-pane -t '%28'/)
  assert.equal(r.subtitle, 'Room · Meeting')
  assert.match(buildRoomNotification({ event: 'paused', cli: 'claude' }).message, /waiting for you/)
  const d = buildRoomNotification({ event: 'done', result: 'minutes', label: 'Meeting', cli: 'agy', file: '/o/meeting-x.md', text: 'Claude won.' })
  assert.match(d.title, /Minutes ready/)
  assert.equal(d.message, 'Claude won.')
  assert.equal(d.subtitle, 'Room · Meeting · meeting-x.md')
  assert.notEqual(d.group, r.group)
})
