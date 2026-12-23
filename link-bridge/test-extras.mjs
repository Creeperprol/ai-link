// Tests for the tmux extras (✦ Menu, ≡, the bottom bar and their pop-ups). Run: node --test link-bridge/test-extras.mjs
// Nothing here touches the person's tmux, chats or ~/.ai-link: every test gets folders and a tmux server of its own.
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import test from 'node:test'

const HOME = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'ai-extras-')))
process.env.HOME = HOME
process.env.LINK_HOME = path.join(HOME, '.ai-link')
delete process.env.TMUX
test.after(() => fs.rmSync(HOME, { recursive: true, force: true }))
const F = await import('./fleet.mjs'), K = await import('./keeper.mjs'), N = await import('./nap.mjs'), S = await import('./screens.mjs')
const U = await import('./tui.mjs'), H = await import('./history.mjs'), P = await import('./savepoint.mjs'), W = await import('./wrapped.mjs'), TH = await import('./themes.mjs')
const { stripAnsi, strWidth } = await import('./width.mjs')
const HERE = path.dirname(new URL(import.meta.url).pathname)
const hasTmux = spawnSync('tmux', ['-V']).status === 0

const RULE = '─'.repeat(60)
const SCREENS = {
  claude: `● Bash(npm run build)\n${RULE}\n Bash command\n\n   npm run build\n   Build the app\n\n Do you want to proceed?\n ❯ 1. Yes\n   2. Yes, and don't ask again for npm run build\n   3. No, and tell Claude what to do differently (esc)\n\n Esc to cancel · Tab to amend`,
  codex: `• I will clean the folder first.\n\n  Would you like to run the following command?\n\n  $ rm -rf dist\n\n› 1. Yes, proceed (y)\n  2. No, and tell Codex what to do differently (esc)\n\n  Press enter to confirm or esc to cancel`,
  limit: `${RULE}\nAntigravity CLI  quota limit reached\nQuota limit reached  (Antigravity Starter Quota). Resets Dec 27 at 9:43 AM.\n> Upgrade your plan\n  Higher rate limits and faster answers\n  Switch model\n  Not now\nKeyboard: ↑/↓ Navigate  enter Select\n  esc Close`,
  box: `● Done. 1. Yes and 2. No were the options I had.\n${RULE}\n❯\u00a0\n${RULE}\n  ? for shortcuts`,
}

test('questionOf reads what an AI asks, and never sees one where there is an input box', () => {
  const c = F.questionOf(SCREENS.claude)
  assert.equal(c.kind, 'choice')
  assert.deepEqual(c.options.map(o => o.key), ['1', '2', '3'])
  assert.match(c.about.join('\n'), /npm run build[\s\S]*Do you want to proceed\?/)
  const x = F.questionOf(SCREENS.codex)
  assert.deepEqual(x.options.map(o => o.key), ['1', '2'])
  assert.match(x.about[0], /Would you like to run/, 'the talk before the question is left out')
  const l = F.questionOf(SCREENS.limit)
  assert.equal(l.kind, 'limit')
  assert.deepEqual(l.options, [], 'nothing can be pressed: Enter would open the page to buy more')
  assert.match(l.about[1], /Dec 27 at 9:43 AM/)
  assert.equal(F.questionOf(SCREENS.box), null)
  assert.equal(F.questionOf(''), null)
})

test('unsentText tells typed text from the grey hint', () => {
  assert.equal(F.unsentText('\x1b[39m❯\u00a0fix the login\n────'), 'fix the login')
  assert.equal(F.unsentText('› \x1b[2mAsk Codex to do anything\x1b[0m'), '')
  assert.equal(F.unsentText('> \x1b[38;5;244mtype here\x1b[39m'), '')
  assert.equal(F.unsentText('no box here'), '')
})

test('inBox: long text over several rows is seen, sent text is not', () => {
  const text = 'please look at the login page and fix the button that does nothing', rule = '─'.repeat(30)
  assert.equal(F.inBox(`● Hi\n${rule}\n❯\u00a0please look at the login page\n  and fix the button that does\n  nothing\n${rule}\n  ? for shortcuts`, text), 'text')
  assert.equal(F.inBox(`❯ please look at the login page\n  and fix the button that does\n  nothing\n● Working\n${rule}\n❯\u00a0\n${rule}\n  ? for shortcuts`, text), '')
  assert.equal(F.inBox('› [Pasted text #1 +60 lines]', text), 'label')
  assert.equal(F.inBox('Loading…', text), '')
})

test('flagsOf keeps how an AI was started and drops prompts and old --resume', () => {
  assert.deepEqual(F.flagsOf('agy', 'agy --dangerously-skip-permissions --resume 1234 --model x'), ['--dangerously-skip-permissions', '--model', 'x'])
  assert.deepEqual(F.flagsOf('claude', 'claude hello'), [])
  assert.deepEqual(F.flagsOf('sh', 'sh -c x'), [])
})

test('a woken AI gets its chat, account, folder and options back', () => {
  const cmd = N.openCommand({ cli: 'claude', name: "it's me", sessionId: 'abc', cwd: "/tmp/a b's", env: { CLAUDE_CONFIG_DIR: '/x y' }, flags: ['--model', 'opus'], shell: false })
  // Let a shell take it apart: that is what tmux does with it.
  const bin = path.join(HOME, 'bin')
  fs.mkdirSync(bin, { recursive: true })
  fs.writeFileSync(path.join(bin, 'claude'), '#!/bin/sh\necho "$CLAUDE_CONFIG_DIR|$LINK_NAME|$*"\n', { mode: 0o755 })
  const run = c => spawnSync('sh', ['-c', c], { encoding: 'utf8', env: { PATH: `${bin}:/usr/bin:/bin`, SHELL: '/usr/bin/true' } }).stdout.trim()
  assert.equal(run(cmd), '/x y|it-s-me|--model opus --resume abc')
  assert.equal(run(N.openCommand({ cli: 'claude', sessionId: 'abc', cwd: '/', env: {}, flags: [], shell: true })), '||--resume abc', 'also when it was started from a shell')
  assert.doesNotMatch(N.openCommand({ cli: 'claude', sessionId: 'abc', fresh: true, cwd: '/', env: {}, flags: [] }), /resume/, 'no chat yet: it just starts')
  const codex = N.openCommand({ cli: 'codex', sessionId: 'id-1', cwd: '/', env: {}, flags: ['--yolo'], name: 'c' })
  assert.match(codex, /'codex' resume '--yolo' -c .*LINK_PANE.*'id-1'$/)
  assert.match(N.openCommand({ cli: 'codex', sessionId: 'id-1', cwd: '/', env: {}, flags: ['--yolo'], shared: true }), /'codex' resume '--yolo' 'id-1'$/, 'a chat of the shared server is opened through it')
})

test('a Codex window without an open chat file is matched by what stands on its screen', () => {
  const h = [{ id: 'old', at: 1, text: 'fix the login' }, { id: 'a', at: 10, text: 'hi' }, { id: 'b', at: 20, text: 'hi' }, { id: 'a', at: 30, text: 'draw a cat with a very long tail and a hat on its head please\nand a dog' }]
  const page = (...t) => t.map(x => `› ${x}\n\n• ok`).join('\n') + '\n› Ask Codex to do anything'
  assert.equal(F.chatOnScreen(h, page('hi', 'draw a cat with a very long\n  tail and a hat on its head please'), 5), 'a')
  assert.equal(F.chatOnScreen(h, page('hi'), 5), '', 'two chats say the same: unknown is better than wrong')
  assert.equal(F.chatOnScreen(h, page('fix the login'), 5), '', 'from before this window was opened')
  assert.equal(F.chatOnScreen(h, page('fix the login'), 0), 'old')
  assert.equal(F.chatOnScreen(h, page('hi'), 0, 'b'), 'b', 'the one it was opened with, when that fits')
  assert.equal(F.chatOnScreen(h, page('hi'), 0, 'old'), '', 'it has moved on to another chat')
  assert.equal(F.chatOnScreen(h, page(), 0, 'old'), 'old')
  assert.equal(F.spoke(page('hi')), true)
  assert.equal(F.spoke('  >_ OpenAI Codex\n\n› Ask Codex to do anything\n  ? for shortcuts'), false)
})

test('gone lists closed AIs by tab, and not one whose chat moved to another pane', () => {
  const ai = (pane, sessionId) => ({ pane, sessionId, cli: 'claude' })
  const before = { tabs: [{ name: 'a', ais: [ai('%1', 's1'), ai('%2', 's2')] }, { name: 'b', ais: [ai('%3', 's3')] }] }
  assert.deepEqual(N.gone(before, before), [])
  const now = { tabs: [{ name: 'a', ais: [ai('%1', 's1'), ai('%9', 's3')] }] }
  const g = N.gone(before, now)
  assert.deepEqual(g.map(x => [x.tab, x.whole, x.ais.map(a => a.sessionId)]), [['a', false, ['s2']]])
  assert.equal(N.gone(before, { tabs: [] }).every(x => x.whole), true)
})

test('messages for later: when each one goes, waits or is given up', () => {
  const now = 1e12, ai = (state, more) => ({ pane: '%1', cli: 'claude', state, since: now - 60e3, ...more }), it = { when: 'idle', cli: 'claude', server: 'A' }
  assert.equal(K.due(it, ai('idle'), now, 'A'), 'send')
  assert.equal(K.due(it, ai('idle', { since: now - 1000 }), now, 'A'), 'wait', 'not in the first quiet seconds')
  assert.equal(K.due(it, ai('needs'), now, 'A'), 'wait', 'Enter would answer its question')
  assert.equal(K.due(it, ai('working'), now, 'A'), 'wait')
  assert.equal(K.due(it, ai('nap'), now, 'A'), 'wake')
  assert.equal(K.due(it, null, now, 'A'), 'lost')
  assert.equal(K.due({ ...it, when: 'at', at: now + 1 }, ai('idle'), now, 'A'), 'wait')
  assert.equal(K.due({ ...it, when: 'reset', at: now - 1 }, ai('limit'), now, 'A'), 'unbox')
  assert.equal(K.due(it, ai('idle'), now, 'B'), 'lost', 'pane numbers start again when tmux does: this is another AI')
  assert.equal(K.due(it, ai('idle', { cli: 'codex' }), now, 'A'), 'lost', 'another AI runs in that pane now')
  assert.equal(K.due({ ...it, failed: 'x' }, ai('idle'), now, 'A'), 'wait')
})

test('limit forecast: speed of the last hours, silent when it resets first', () => {
  const now = Date.now(), h = 3600e3, reset = t => new Date(now + t).toISOString()
  const samples = [[now - h, 40], [now - h / 2, 50], [now, 60]]
  const eta = K.fullAt(samples, { name: '5h', pct: 60, resetsAt: reset(4 * h) }, now)
  assert.ok(Math.abs(eta - (now + 2 * h)) < 60e3, '20% an hour, 40% left: two hours')
  assert.equal(K.fullAt(samples, { name: '5h', pct: 60, resetsAt: reset(h) }, now), 0)
  assert.equal(K.fullAt([[now, 60]], { name: '5h', pct: 60, resetsAt: reset(4 * h) }, now), 0)
  assert.equal(K.nowPct({ pct: 100, resetsAt: reset(-h) }, now), 0, 'opened again since it was read')
  assert.deepEqual(K.freshest([{ cli: 'codex', account: 'main', limits: [{ name: 'week', pct: 88, resetsAt: reset(h) }] }, { cli: 'codex', account: '4', limits: [{ name: 'week', pct: 3, resetsAt: reset(h) }] }], now), { codex: '4' })
  const hist = {}
  const acc = pct => [{ cli: 'claude', account: 'main', at: now + pct, limits: [{ name: '5h', pct }] }]
  K.addSamples(hist, acc(50), now + 50)
  K.addSamples(hist, acc(60), now + 60)
  assert.equal(hist['claude:main:5h'].length, 2)
  K.addSamples(hist, acc(65.5), now + 70)
  hist['claude:main:5h'].push([now + 80, 99])
  K.addSamples(hist, [{ cli: 'claude', account: 'main', at: now + 90, limits: [{ name: '5h', pct: 2 }] }], now + 90)
  assert.deepEqual(hist['claude:main:5h'], [[now + 90, 2]], 'a reset starts the count again')
})

test('the bar: counts, the fullest limit per AI, and nothing where there is nothing', () => {
  const now = Date.now(), crew = ['waiting', 'working', 'working', 'idle', 'nap', 'limit'].map(state => ({ state }))
  const v = K.barValues({ crew, mem: 0.714, accounts: [{ cli: 'claude', account: 'main', inTmux: true, limits: [{ name: '5h', pct: 61 }, { name: 'week', pct: 44 }] }, { cli: 'agy', account: 'main', inTmux: true, limits: [{ name: '5h', pct: 100 }] }, { cli: 'codex', account: '2', limits: [{ name: '5h', pct: 99 }] }] }, { now })
  assert.deepEqual([v.n_wait, v.n_busy, v.n_idle, v.n_nap, v.n_limit, v.mem], [1, 2, 1, 1, 1, '71%'])
  assert.equal(v.lim, 'agy full')
  assert.equal(v.lim_more, 'claude 61%')
  assert.equal(v.lim_hot, 1)
  assert.equal(K.barValues({ crew: [], accounts: [] }, { now }).lim, '')
})

test('parseTime understands the ways people write a time', () => {
  const now = new Date(2026, 11, 23, 17, 0).getTime(), at = (h, m, d = 23) => new Date(2026, 11, d, h, m).getTime()
  assert.equal(S.parseTime('18:30', now), at(18, 30))
  assert.equal(S.parseTime('6pm', now), at(18, 0))
  assert.equal(S.parseTime('9:15', now), at(9, 15, 24), 'already past today: tomorrow')
  assert.equal(S.parseTime('45m', now), now + 45 * 60e3)
  assert.equal(S.parseTime('2h', now), now + 2 * 3600e3)
  assert.ok(!S.parseTime('soon', now) && !S.parseTime('', now) && !S.parseTime('99:99', now))
})

test('the pop-up toolkit: keys, mouse, paste, half sequences, wide characters', () => {
  const ev = s => U.parseInput(s).events
  assert.deepEqual(ev('\x1b[<0;5;3M'), [{ type: 'press', x: 4, y: 2 }])
  assert.deepEqual(ev('\x1b[<0;5;3m'), [])
  assert.deepEqual(ev('\x1b[<65;5;3M'), [{ type: 'wheel', d: 1, x: 4, y: 2 }])
  assert.deepEqual(ev('\x1b[A\r\x7f').map(e => e.name), ['up', 'enter', 'backspace'])
  assert.deepEqual(ev('\x1b[200~a\r\nb\x1b[201~')[0].text, 'a\r\nb')
  assert.deepEqual(U.parseInput('x\x1b[<0;5'), { events: [{ type: 'text', text: 'x' }], rest: '\x1b[<0;5' })
  assert.deepEqual(ev('\x1b').map(e => e.name), ['esc'])
  const p = new U.Page(20, 4).add('ab').add([{ t: '[日本]', id: 'x' }])
  assert.deepEqual(p.hits.map(h => [h.id, h.x0, h.x1, h.y]), [['x', 0, 5, 1]], 'a wide character counts as two')
  for (const l of U.wrap('one two three 日本語日本語 four', 9)) assert.ok(strWidth(l) <= 9)
  assert.equal(strWidth(stripAnsi(U.right('a long name that does not fit', '12%', 20))), 20)
  const f = new U.Field()
  for (const e of ev('hello wrld\x1b[D\x1b[D\x1b[Do')) f.on(e)
  assert.equal(f.text, 'hello world')
})

test('history: every AI and account, searched by all words', () => {
  const put = (f, rows) => { fs.mkdirSync(path.dirname(path.join(HOME, f)), { recursive: true }); fs.writeFileSync(path.join(HOME, f), rows.map(r => JSON.stringify(r)).join('\n') + '\nbroken{\n') }
  put('.claude/history.jsonl', [{ display: 'make a banana game', timestamp: 1000, project: '/p', sessionId: 'c1' }, { display: 'fix the Banana color', timestamp: 5000, project: '/p', sessionId: 'c1' }])
  put('.ai-accounts/codex/4/history.jsonl', [{ session_id: 'x1', ts: 3, text: '[link TASK t1 from host "host"] peel the banana' }])
  put('.gemini/antigravity-cli/history.jsonl', [{ display: 'a poem', timestamp: 4000, workspace: '/w', conversationId: 'g1' }])
  const all = H.readHistory({ home: HOME, root: path.join(HOME, '.ai-accounts') })
  assert.deepEqual(all.map(m => m.id), ['c1', 'x1', 'g1', 'c1'], 'oldest first, broken lines skipped')
  assert.deepEqual(all[1].env, { CODEX_HOME: path.join(HOME, '.ai-accounts/codex/4') })
  assert.deepEqual(H.searchChats(all, 'color BANANA').map(c => [c.id, c.title, c.count]), [['c1', 'make a banana game', 2]])
  assert.deepEqual(H.searchChats(all, 'banana').map(c => c.id), ['c1', 'x1'])
  assert.deepEqual(H.searchChats(all, '').map(c => c.id), ['c1', 'g1'], 'a chat only ai-link typed in is not listed without a search')
  assert.equal(H.plain('[link TASK t1 from host "host"] [TASK] peel it'), 'peel it')
  const s = W.stats(all, { now: 86400e3 })
  assert.equal(s.total, 3)
  assert.equal(s.words[0][0], 'banana')
  assert.equal(W.stats([]), null)
})

test('save points: save, see what changed, go back, and undo that', async () => {
  const dir = path.join(HOME, 'Developer', 'my game')
  fs.mkdirSync(path.join(dir, 'src'), { recursive: true })
  const file = n => path.join(dir, n), read = n => fs.readFileSync(file(n), 'utf8')
  fs.writeFileSync(file('a.txt'), 'one')
  fs.writeFileSync(file('src/b.js'), 'two')
  assert.equal(P.projectOf(file('src/b.js'), HOME), dir)
  for (const no of ['', 'Developer', '.ssh/id', '.claude', 'Library/x', '.ai-accounts/codex/4/auth.json', '.config/x/y']) assert.equal(P.projectOf(path.join(HOME, no), HOME), '', `never: ~/${no}`)
  assert.equal((await P.savePoint(HOME)).ok, false)
  assert.equal((await P.savePoint(dir)).files, 2)
  const [point] = P.points(dir)
  assert.deepEqual(await P.changedSince(point), [])
  fs.writeFileSync(file('a.txt'), 'ONE')
  fs.rmSync(file('src/b.js'))
  fs.writeFileSync(file('new.txt'), 'x')
  assert.deepEqual((await P.changedSince(point)).map(c => `${c.how} ${c.file}`).sort(), ['changed a.txt', 'gone src/b.js', 'new new.txt'])
  assert.equal((await P.goBack(point)).ok, true)
  assert.deepEqual([read('a.txt'), read('src/b.js'), fs.existsSync(file('new.txt'))], ['one', 'two', false])
  const undo = P.points(dir)[0]
  assert.equal(undo.note, 'before going back')
  await P.goBack(undo)
  assert.deepEqual([read('a.txt'), fs.existsSync(file('src/b.js')), read('new.txt')], ['ONE', false, 'x'])
})

test('themes: every colour is a colour, and each AI keeps its own', () => {
  assert.ok(TH.THEMES.length >= 8)
  for (const t of TH.THEMES) for (const [, , name, hex] of TH.tmuxOptions(t)) assert.match(hex, /^#[0-9a-f]{6}$/i, `${t.id} ${name}`)
  assert.equal(TH.themeOf('nope').id, 'midnight')
})

test('everything in the help list and in the menus exists', () => {
  const conf = fs.readFileSync(path.join(HERE, 'ai-link.conf'), 'utf8'), ai = fs.readFileSync(path.join(HERE, 'ai.mjs'), 'utf8')
  const known = w => Boolean(S.SCREENS[w]) || new RegExp(`async '?${w}'?\\(\\)`).test(ai)
  const used = [...conf.matchAll(/#\{@ai\} ([a-z-]+)/g)].map(m => m[1])
  assert.ok(used.length > 20)
  for (const w of [...used, ...[...conf.matchAll(/range=user\|ai-([a-z]+)/g)].map(m => m[1]).filter(w => w !== 'menu'), ...S.FEATURES.map(f => f[4].replace('!', ''))]) assert.ok(known(w), `nothing answers to "${w}"`)
})

test('ai-link.conf loads without a complaint, from a folder with a space too', { skip: !hasTmux }, () => {
  const dir = path.join(HOME, 'my mods', 'link-bridge')
  fs.mkdirSync(dir, { recursive: true })
  fs.copyFileSync(path.join(HERE, 'ai-link.conf'), path.join(dir, 'ai-link.conf'))
  fs.writeFileSync(path.join(dir, 'ai'), '#!/bin/sh\n', { mode: 0o755 })
  const sock = `ai-extras-${process.pid}`, t = (...a) => spawnSync('tmux', ['-L', sock, ...a], { encoding: 'utf8', env: { ...process.env, TERM: 'xterm-256color' } })
  try {
    assert.equal(t('-f', '/dev/null', 'new-session', '-d', '-s', 'x', 'sleep 30').status, 0)
    const r = t('source-file', path.join(dir, 'ai-link.conf'))
    assert.equal(r.stderr + r.stdout, '')
    assert.equal(spawnSync('sh', ['-c', `ls ${t('show', '-gv', '@ai').stdout.trim()}`], { encoding: 'utf8' }).stdout.trim(), path.join(dir, 'ai'))
    t('set', '-p', '@link_name', 'bob')
    const line = () => t('display-message', '-p', '#{E:@border}').stdout
    assert.match(line(), /bob.*%0.*range=control\|0.*≡/)
    t('set', '-p', '@ai_state', 'needs')
    assert.match(line(), /❗/)
    assert.match(t('display-message', '-p', '#{E:set-titles-string}').stdout, /❗/)
    t('select-pane', '-T', 'radar')
    assert.equal(line().trim(), 'radar', 'a sidebar keeps a plain title')
    assert.doesNotMatch(t('display-message', '-p', '#{E:status-right}').stdout, /working|idle/, 'no Radar: no numbers instead of old ones')
  } finally { t('kill-server') }
})
