#!/usr/bin/env node
// Interactive terminal Account Picker for Claude, Codex, and agy (pick, switch, launch, or create new accounts).
import fs from 'node:fs'
import path from 'node:path'
import { execFile } from 'node:child_process'
import { fileURLToPath } from 'node:url'
import {
  ACCOUNT_CLIS,
  isValidAccountName,
  parseAgyKeychain,
  nextAccountName,
  accountLaunchCommand,
  listAllAccounts,
  agyAccount,
  readCache,
} from './accounts.mjs'
import { fitCells, strWidth } from './width.mjs'

const C = { dim: '\x1b[2m', b: '\x1b[1m', r: '\x1b[0m', g: '\x1b[32m', y: '\x1b[33m', red: '\x1b[31m', c: '\x1b[36m', m: '\x1b[35m', inv: '\x1b[7m' }

const run = (cmd, args, timeout = 5000) =>
  new Promise(resolve => execFile(cmd, args, { timeout }, (err, stdout) => resolve({ ok: !err, stdout: String(stdout || '') })))

const usageText = a => {
  if (!a || !a.limits?.length) return ''
  const groups = [...new Set(a.limits.map(l => l.group).filter(Boolean))]
  if (groups.length) {
    return groups.map(g => {
      const lim = a.limits.find(l => l.group === g)
      return lim ? `${g} ${lim.off ? 'off' : `${Math.round(lim.pct || 0)}%`}` : ''
    }).filter(Boolean).join(' ')
  }
  return a.limits.slice(0, 2).map(l => `${l.name} ${l.off ? 'off' : `${Math.round(l.pct || 0)}%`}`).join(' ')
}

export function buildPickerItems({ byCli = {}, accounts = [], activeAgy = 'main' } = {}) {
  const usageMap = new Map((accounts || []).map(a => [`${a.cli}:${a.account}`, a]))
  const items = []
  for (const cli of ACCOUNT_CLIS) {
    const names = byCli[cli] || ['main']
    for (const account of names) {
      const u = usageMap.get(`${cli}:${account}`)
      items.push({
        kind: 'account',
        cli,
        account,
        active: cli === 'agy' && account === activeAgy,
        inTmux: Boolean(u?.inTmux),
        usage: usageText(u),
      })
    }
    items.push({ kind: 'new', cli, suggested: nextAccountName(names) })
  }
  return items
}

export function renderAccountPicker(state, cols = 60, rows = 24) {
  const W = Math.max(24, cols)
  const H = Math.max(10, rows)
  const L = []
  const rowMap = []
  const buttons = []

  L.push(`${C.m}${C.b}◎ ACCOUNT PICKER${C.r}`)
  L.push('')

  if (state.mode === 'new') {
    L.push(` ${C.b}New ${state.cli} account${C.r}`)
    L.push('')
    L.push(` Name: ${C.c}${state.nameBuf || ''}${C.r}█`)
    if (state.err) L.push(` ${C.red}${state.err}${C.r}`)
    L.push('')
    L.push(`${C.dim} Letters, digits, - and _ only (not "main").${C.r}`)
    while (L.length < H - 1) L.push('')
    L.push(`${C.dim}Enter create & open · Tab tmux · Esc back${C.r}`)
    return { text: L.slice(0, H).map(l => fitCells(l, W)).join('\n'), rowMap, buttons }
  }

  if (state.mode === 'confirm-delete') {
    const t = state.target || {}
    L.push(` ${C.red}${C.b}Remove ${t.cli} account '${t.account}'?${C.r}`)
    L.push(` ${C.dim}Saved login/config will be removed.${C.r}`)
    L.push('')
    L.push(` Press ${C.b}y${C.r} to confirm, ${C.b}n${C.r} or ${C.b}Esc${C.r} to cancel.`)
    while (L.length < H - 1) L.push('')
    L.push(`${C.dim}y confirm · n/Esc cancel${C.r}`)
    return { text: L.slice(0, H).map(l => fitCells(l, W)).join('\n'), rowMap, buttons }
  }

  const items = state.items || []
  const sel = Math.max(0, Math.min(state.index || 0, Math.max(0, items.length - 1)))
  let lastCli = ''
  for (let i = 0; i < items.length; i++) {
    const it = items[i]
    if (it.cli !== lastCli) {
      if (lastCli) L.push('')
      L.push(`${C.dim}─ ${C.r}${C.b}${it.cli.toUpperCase()}${C.r} ${C.dim}${'─'.repeat(Math.max(0, W - it.cli.length - 4))}${C.r}`)
      lastCli = it.cli
    }
    const isSel = i === sel
    rowMap[L.length] = i
    if (it.kind === 'new') {
      const label = `+ New ${it.cli} account`
      buttons.push({ row: L.length, x0: 0, x1: W - 1, idx: i })
      L.push(isSel ? `${C.inv}${C.c} ▶ ${label} ${C.r}` : `   ${C.c}${label}${C.r}`)
    } else {
      const dot = it.inTmux ? `${C.g}●${C.r}` : `${C.dim}○${C.r}`
      const badge = it.active ? ` ${C.g}(active)${C.r}` : ''
      const u = it.usage ? `  ${C.dim}${it.usage}${C.r}` : ''
      const name = it.account === 'main' ? 'main' : it.account
      buttons.push({ row: L.length, x0: 0, x1: W - 1, idx: i })
      if (isSel) {
        const plain = ` ▶ ${name}${it.active ? ' (active)' : ''}${it.usage ? `  ${it.usage}` : ''}`
        L.push(`${C.inv}${C.b}${plain}${' '.repeat(Math.max(0, W - strWidth(plain)))}${C.r}`)
      } else {
        L.push(` ${dot} ${C.b}${name}${C.r}${badge}${u}`)
      }
    }
  }

  const view = H - 1
  const body = L.slice(0, view)
  while (body.length < view) body.push('')
  const foot = state.flash ? `${C.y}${state.flash}${C.r}` : `${C.dim}↑↓/click · Enter open · t tmux · + new · d del · q quit${C.r}`
  body.push(foot)
  return { text: body.map(l => fitCells(l, W)).join('\n'), rowMap, buttons }
}

async function loadSnapshot() {
  const agySaved = process.platform === 'darwin'
    ? parseAgyKeychain((await run('security', ['dump-keychain'], 5000)).stdout)
    : []
  const byCli = listAllAccounts({ agySaved })
  const accounts = readCache()
  const activeAgy = agyAccount()
  return { byCli, accounts, activeAgy, items: buildPickerItems({ byCli, accounts, activeAgy }) }
}

async function main() {
  const args = process.argv.slice(2)
  const outIdx = args.indexOf('--out')
  const outFile = outIdx >= 0 ? args[outIdx + 1] : ''

  if (args.includes('--list') || args.includes('--json')) {
    const snap = await loadSnapshot()
    if (args.includes('--json')) {
      process.stdout.write(JSON.stringify(snap, null, 2) + '\n')
    } else {
      for (const cli of ACCOUNT_CLIS) {
        process.stdout.write(`${cli}: ${(snap.byCli[cli] || []).join(' ')}${cli === 'agy' ? ` (active: ${snap.activeAgy})` : ''}\n`)
      }
    }
    return
  }

  if (!process.stdin.isTTY || !process.stdout.isTTY) {
    process.stderr.write('account-picker.mjs requires an interactive terminal (or --list / --json).\n')
    process.exitCode = 1
    return
  }

  const snap = await loadSnapshot()
  const st = { ...snap, mode: 'pick', index: 0, nameBuf: '', err: '', flash: '', target: null }
  const out = process.stdout
  let lastButtons = []

  const draw = () => {
    const r = renderAccountPicker(st, out.columns || 60, out.rows || 24)
    lastButtons = r.buttons
    out.write('\x1b[H\x1b[2J' + r.text)
  }

  const cleanup = () => {
    out.write('\x1b[?1000l\x1b[?1006l\x1b[?7h\x1b[?25h\x1b[?1049l')
    if (process.stdin.isTTY) process.stdin.setRawMode(false)
  }

  const finishLaunch = (cli, account) => {
    cleanup()
    if (outFile) fs.writeFileSync(outFile, `launch ${cli} ${account}\n`)
    else process.stdout.write(accountLaunchCommand(cli, account) + '\n')
    process.exit(0)
  }

  const openInTmux = async (cli, account, kind = 'split') => {
    const cmd = accountLaunchCommand(cli, account)
    if (!process.env.TMUX) {
      st.flash = 'not inside tmux'
      draw()
      return
    }
    const argsTmux = kind === 'win'
      ? ['new-window', '-c', process.cwd(), cmd]
      : ['split-window', '-c', process.cwd(), cmd]
    await run('tmux', argsTmux)
    st.flash = `opened ${cli}·${account} in tmux`
    draw()
  }

  out.write('\x1b[?1049h\x1b[?25l\x1b[?7l\x1b[?1000h\x1b[?1006h')
  process.stdin.setRawMode(true)
  process.stdin.resume()
  process.stdin.setEncoding('utf8')
  process.on('SIGINT', () => { cleanup(); process.exit(0) })
  process.on('SIGTERM', () => { cleanup(); process.exit(0) })
  out.on('resize', draw)
  draw()

  process.stdin.on('data', async chunk => {
    const mouse = chunk.match(/\x1b\[<(\d+);(\d+);(\d+)M/)
    if (mouse) {
      const btn = Number(mouse[1]), row = Number(mouse[3]) - 1
      if (btn === 64) { st.index = Math.max(0, st.index - 1); draw(); return }
      if (btn === 65) { st.index = Math.min(st.items.length - 1, st.index + 1); draw(); return }
      if (btn === 0 && st.mode === 'pick') {
        const hit = lastButtons.find(b => b.row === row)
        if (hit) {
          st.index = hit.idx
          const it = st.items[hit.idx]
          if (it.kind === 'new') {
            st.mode = 'new'; st.cli = it.cli; st.nameBuf = it.suggested; st.err = ''; draw()
          } else {
            finishLaunch(it.cli, it.account)
          }
        }
      }
      return
    }

    if (st.mode === 'new') {
      if (chunk === '\x1b' || chunk === '\x03') { st.mode = 'pick'; st.err = ''; draw(); return }
      if (chunk === '\x7f' || chunk === '\b') { st.nameBuf = st.nameBuf.slice(0, -1); st.err = ''; draw(); return }
      if (chunk === '\r' || chunk === '\n' || chunk === '\t') {
        const name = st.nameBuf.trim()
        if (!isValidAccountName(name) || name === 'main') {
          st.err = 'Invalid name (letters, digits, - _ only, not main)'
          draw()
          return
        }
        const res = await run('ai-account', ['new', st.cli, name, '--no-launch'], 10000)
        if (!res.ok) { st.err = 'Failed to create account'; draw(); return }
        if (chunk === '\t') {
          Object.assign(st, await loadSnapshot())
          st.mode = 'pick'
          await openInTmux(st.cli, name, 'split')
        } else {
          finishLaunch(st.cli, name)
        }
        return
      }
      if (/^[A-Za-z0-9_-]$/.test(chunk) && st.nameBuf.length < 24) {
        st.nameBuf += chunk; st.err = ''; draw()
      }
      return
    }

    if (st.mode === 'confirm-delete') {
      if (chunk === 'y' || chunk === 'Y') {
        await run('ai-account', ['remove', st.target.cli, st.target.account], 10000)
        Object.assign(st, await loadSnapshot())
        st.mode = 'pick'
        st.index = Math.min(st.index, Math.max(0, st.items.length - 1))
        st.flash = `removed ${st.target.cli}·${st.target.account}`
        draw()
        return
      }
      st.mode = 'pick'; draw(); return
    }

    if (chunk === 'q' || chunk === 'Q' || chunk === '\x1b' || chunk === '\x03') { cleanup(); process.exit(0) }
    if (chunk === '\x1b[A' || chunk === 'k') { st.index = (st.index - 1 + st.items.length) % st.items.length; draw(); return }
    if (chunk === '\x1b[B' || chunk === 'j') { st.index = (st.index + 1) % st.items.length; draw(); return }
    const cur = st.items[st.index]
    if (!cur) return
    if (chunk === '+' || chunk === 'n') {
      const names = st.byCli[cur.cli] || ['main']
      st.mode = 'new'; st.cli = cur.cli; st.nameBuf = nextAccountName(names); st.err = ''; draw(); return
    }
    if (chunk === '\r' || chunk === '\n') {
      if (cur.kind === 'new') { st.mode = 'new'; st.cli = cur.cli; st.nameBuf = cur.suggested; st.err = ''; draw() }
      else finishLaunch(cur.cli, cur.account)
      return
    }
    if ((chunk === 't' || chunk === 'w') && cur.kind === 'account') {
      await openInTmux(cur.cli, cur.account, chunk === 'w' ? 'win' : 'split')
      return
    }
    if (chunk === 's' && cur.kind === 'account' && cur.cli === 'agy') {
      await run('ai-account', ['agy', cur.account], 5000)
      Object.assign(st, await loadSnapshot())
      st.flash = `switched agy to ${cur.account}`
      draw()
      return
    }
    if ((chunk === 'd' || chunk === '\x7f') && cur.kind === 'account' && cur.account !== 'main') {
      st.mode = 'confirm-delete'; st.target = cur; draw()
    }
  })
}

const isMain = () => {
  if (!process.argv[1]) return false
  try { return fs.realpathSync(process.argv[1]) === fs.realpathSync(fileURLToPath(import.meta.url)) }
  catch { return path.resolve(process.argv[1]) === fileURLToPath(import.meta.url) }
}
if (isMain()) main()
