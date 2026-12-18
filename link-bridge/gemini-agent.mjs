#!/usr/bin/env node
// Terminal-command agent loop on top of gemini-web.mjs (browser-automated Gemini web app).
import path from 'node:path'
import readline from 'node:readline/promises'
import { execFile } from 'node:child_process'
import { fileURLToPath } from 'node:url'
import { askGemini } from './gemini-web.mjs'

const MAX_OUT_BYTES = 6 * 1024
const CMD_TIMEOUT_MS = 60_000

export function capOutput(text, maxBytes = MAX_OUT_BYTES) {
  const s = String(text ?? '')
  const buf = Buffer.from(s, 'utf8')
  if (buf.length <= maxBytes) return s
  const half = Math.floor((maxBytes - 32) / 2)
  const head = buf.subarray(0, half).toString('utf8')
  const tail = buf.subarray(buf.length - half).toString('utf8')
  return `${head}\n...[truncated ${buf.length - maxBytes} bytes]...\n${tail}`
}

export function extractCommand(reply) {
  const m = String(reply ?? '').match(/```(?:sh|bash|zsh)\s*\n([\s\S]*?)```/i)
  return m ? m[1].trim() : null
}

export function extractDone(reply) {
  const s = String(reply ?? '').trim()
  const m = s.match(/^DONE:\s*([\s\S]*)$/im)
  return m ? m[1].trim() : null
}

function isInside(target, base) {
  const rel = path.relative(path.resolve(base), path.resolve(target))
  return rel === '' || (!rel.startsWith('..') && !path.isAbsolute(rel))
}

export function checkBlocklist(cmd, cwd = process.cwd()) {
  const s = String(cmd ?? '').trim()
  if (!s) return 'empty command'

  if (/(?:^|[;&|\s])sudo(?:\s|$)/.test(s)) return 'sudo is blocked'
  if (/(?:^|[;&|\s])(shutdown|reboot|halt|poweroff)(?:\s|$)/.test(s)) return 'system power command is blocked'
  if (/(?:^|[;&|\s])mkfs(?:\.\S+)?(?:\s|$)/.test(s)) return 'mkfs is blocked'
  if (/(?:^|[;&|\s])dd\s+[^;&|]*\bof=\/dev\/(?:r?disk|sd|nvme|hd)/i.test(s)) return 'dd to disk device is blocked'
  if (/\b(?:curl|wget)\b[^|\n]*\|\s*(?:env\s+)?(?:ba|z|da)?sh\b/i.test(s)) return 'piping remote download to shell is blocked'
  if (/\bgit\s+push\b[^\n]*(?:--force(?:-with-lease)?|\s-f(?:\s|$))/.test(s)) return 'git push --force is blocked'

  // rm -rf / -fr targeting /, ~, or $HOME roots
  if (/\brm\s+-[a-zA-Z]*[rf][a-zA-Z]*\b/.test(s)) {
    const rmTargets = s.matchAll(/\brm\s+(?:-[a-zA-Z]+\s+)*([^\s;&|]+)/g)
    for (const m of rmTargets) {
      const t = m[1].replace(/^['"]|['"]$/g, '')
      if (/^\/+\*?$/.test(t) || /^~(?:\/\*?)?$/.test(t) || /^\$\{?HOME\}?(?:\/\*?)?$/.test(t)) {
        return `destructive rm on root/home (${t}) is blocked`
      }
    }
  }

  // Redirection to absolute paths outside cwd and /tmp (excluding /dev/null)
  const redirs = s.matchAll(/(?:^|[^<])>>?\s*(['"]?)(\/[^\s;&|'"]+)\1/g)
  for (const m of redirs) {
    const target = m[2]
    if (target === '/dev/null') continue
    if (!isInside(target, cwd) && !isInside(target, '/tmp') && !isInside(target, '/private/tmp')) {
      return `redirection outside cwd and /tmp (${target}) is blocked`
    }
  }

  return null
}

export function runShell(cmd, cwd, timeoutMs = CMD_TIMEOUT_MS) {
  return new Promise(resolve => {
    execFile('/bin/zsh', ['-lc', cmd], { cwd, timeout: timeoutMs, maxBuffer: 4 << 20 }, (err, stdout, stderr) => {
      const combined = [stdout, stderr].filter(Boolean).join(stdout && stderr ? '\n' : '')
      const code = err ? (typeof err.code === 'number' ? err.code : 1) : 0
      const msg = err?.killed ? `${combined}\n[timed out after ${Math.round(timeoutMs / 1000)}s]` : combined
      resolve({ code, output: capOutput(msg.trim()) })
    })
  })
}

export function buildSystemPrompt(task, cwd) {
  return [
    'SYSTEM:',
    `You are a terminal agent in ${cwd} on macOS.`,
    'To run a command, reply with exactly one fenced block ```sh ... ``` and nothing else.',
    'You will receive the command output as "EXIT <code>\\n<output>".',
    'When finished, reply with `DONE:` followed by a short answer.',
    '',
    `TASK: ${task}`,
  ].join('\n')
}

export async function runGeminiAgent(
  { task, cwd = process.cwd(), auto = false, maxSteps = 12 } = {},
  deps = {}
) {
  const cleanTask = String(task ?? '').trim()
  if (!cleanTask) throw new Error('task is required')
  const workDir = path.resolve(cwd)
  const steps = Math.max(1, Math.min(50, Number(maxSteps) || 12))

  const ask = deps.askGemini ?? askGemini
  const exec = deps.runShell ?? runShell
  const approve =
    deps.approve ??
    (async cmd => {
      if (auto) return true
      return false
    })

  const history = []
  let nextPrompt = buildSystemPrompt(cleanTask, workDir)

  for (let step = 1; step <= steps; step++) {
    const reply = await ask({ prompt: nextPrompt, newChat: step === 1 })
    const cmd = extractCommand(reply)
    const done = extractDone(reply)

    if (!cmd) {
      return { answer: done !== null ? done : String(reply ?? '').trim(), steps: step, history }
    }

    const blocked = checkBlocklist(cmd, workDir)
    if (blocked) {
      const result = `REFUSED: ${blocked}`
      history.push({ step, cmd, refused: blocked })
      nextPrompt = result
      continue
    }

    if (!auto) {
      const ok = await approve(cmd)
      if (!ok) {
        const result = 'REFUSED: user approval required (run with --yes or auto: true)'
        history.push({ step, cmd, refused: 'approval' })
        nextPrompt = result
        continue
      }
    }

    const { code, output } = await exec(cmd, workDir, CMD_TIMEOUT_MS)
    history.push({ step, cmd, code, output })
    nextPrompt = `EXIT ${code}\n${output}`
  }

  return { answer: `Stopped after ${steps} steps without DONE.`, steps, history, maxStepsReached: true }
}

async function main() {
  const args = process.argv.slice(2)
  let task = ''
  let cwd = process.cwd()
  let auto = false
  let maxSteps = 12

  for (let i = 0; i < args.length; i++) {
    const a = args[i]
    if (a === '--yes' || a === '-y') auto = true
    else if (a === '--cwd' && args[i + 1]) cwd = args[++i]
    else if (a === '--steps' && args[i + 1]) maxSteps = Number(args[++i])
    else if (!a.startsWith('-')) task = task ? `${task} ${a}` : a
  }

  if (!task) {
    console.error('Usage: node gemini-agent.mjs "task" [--cwd dir] [--yes] [--steps N]')
    process.exit(2)
  }

  const approve = async cmd => {
    process.stdout.write(`\n[gemini-agent] Run command?\n  ${cmd}\nAllow? [y/N] `)
    const rl = readline.createInterface({ input: process.stdin, output: process.stdout })
    try {
      const ans = await rl.question('')
      return /^y(es)?$/i.test(ans.trim())
    } finally {
      rl.close()
    }
  }

  const res = await runGeminiAgent({ task, cwd, auto, maxSteps }, { approve })
  console.log(res.answer)
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main().catch(err => {
    console.error(err?.message || String(err))
    process.exit(1)
  })
}
