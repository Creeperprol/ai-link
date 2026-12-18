#!/usr/bin/env node
// Room: a meeting room for the AI panes in tmux. Pick a room type, a topic and the AIs that join; each one sits at the
// table as a small mascot and they take turns (each turn is typed into that AI's own pane, and the AI appends one line
// to the shared transcript). When the rounds are done, the chair (first member) writes a Markdown file.
// Room types (MODES):
//   discuss  Human discussion: a natural meeting; you can speak too (press t, type, Enter). Ends with a plan.
//   debate   AI debate: members alternate FOR and AGAINST the motion and rebut each other. Ends with a verdict.
//   meeting  Meeting: you open with a topic, the AIs argue it out like a real meeting, no round limit; you
//            chat in any time, /end writes the minutes
//   work     AI work: round 1 everyone claims one part of the task, later rounds they do it in the work folder
//            and report. Ends with a work report (done / left).
//   review   Review: the first member presents a change, the others review it in roles (default security, tests,
//            user; --roles to change). Every finding cites evidence. The first reviewer chairs and writes a
//            go/no-go file; an unresolved critical finding means NO-GO unless you override (press t, "override: ...").
//
//   node room.mjs                          ask for type, topic, members and rounds in this pane
//   node room.mjs "topic" [--mode discuss|debate|work|review|present] [--style slides|talk] [--roles a,b,c] [--rounds 2] [--panes %3,%4] [--out DIR]
//
// Files: ~/.ai-link/rooms/<id>/{room.json,transcript.md}; the result goes to <out>/<mode>-<slug>.md (out = this folder).
// Keys while the meeting runs: q leaves (the meeting stops; files stay), t talk (human discussion and review).
import { execFile } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import readline from 'node:readline'
import { fileURLToPath } from 'node:url'
import { strWidth, cutCells } from './width.mjs'
import { notifyRoom } from './notify.mjs'

const LINK_HOME = process.env.LINK_HOME || path.join(os.homedir(), '.ai-link')
export const ROOMS = path.join(LINK_HOME, 'rooms')
const TURN_MS = Number(process.env.ROOM_TURN_MS) || 180 * 1000
const WORK_TURN_MS = Number(process.env.ROOM_WORK_TURN_MS) || 15 * 60 * 1000
// A meeting has no round limit, but after this many AI turns in a row without the human it pauses until you speak.
export const IDLE_TURNS = Number(process.env.ROOM_IDLE_TURNS) || 12
const PLAN_MS = Number(process.env.ROOM_PLAN_MS) || 300 * 1000
const AI_CMD = /^(claude|codex|agy(?:-real)?|gemini|qwen|aider)$|^\d+\.\d+\.\d+$/i

// ---------- pure helpers (tested) ----------
const C = { dim: '\x1b[2m', b: '\x1b[1m', r: '\x1b[0m', inv: '\x1b[7m', y: '\x1b[33m', g: '\x1b[32m', c: '\x1b[36m', red: '\x1b[31m' }
const strip = s => String(s).replace(/\x1b\[[0-9;]*m/g, '')

// Original little mascots, one per CLI: [head, face (idle), face (talking), feet] and a color.
export const MASCOTS = {
  claude: { color: '\x1b[38;5;209m', art: [' ▗▄▄▖ ', '(•ᴗ•)', '(•o•)', ' ╯ ╰ '] },
  codex: { color: '\x1b[38;5;114m', art: [' ┌──┐ ', '[◉_◉]', '[◉o◉]', ' ╯ ╰ '] },
  agy: { color: '\x1b[38;5;75m', art: [' ╭──╮ ', '{°ᴗ°}', '{°o°}', ' ╯ ╰ '] },
  other: { color: '\x1b[38;5;183m', art: [' .--. ', '(o_o)', '(o0o)', ' ╯ ╰ '] },
}
export const mascotFor = cli => MASCOTS[cli] || MASCOTS.other

export const slug = s => String(s).toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '').slice(0, 40) || 'meeting'

// Room types. `file` names the result: <file>-<slug>.md.
export const MODES = {
  meeting: { label: 'Meeting', short: 'meeting', file: 'meeting', result: 'minutes' },
  discuss: { label: 'Human discussion', short: 'discuss', file: 'room', result: 'plan' },
  debate: { label: 'AI debate', short: 'debate', file: 'debate', result: 'verdict' },
  work: { label: 'AI work', short: 'work', file: 'work', result: 'work report' },
  review: { label: 'Review', short: 'review', file: 'review', result: 'go/no-go' },
  present: { label: 'Presentation', short: 'present', file: 'presentation', result: 'feedback' },
}
// Review roles: the first member presents, the others take these roles in turn.
export const ROLES = ['security', 'tests', 'user']
export const PRESENTER = 'presenter'
export const roleOf = (members, name, roles = ROLES) => {
  const i = members.findIndex(m => m.name === name)
  const list = roles && roles.length ? roles : ROLES
  return i <= 0 ? PRESENTER : list[(i - 1) % list.length]
}
// The review chair is the first reviewer (the presenter does not judge their own change); alone, the presenter chairs.
export const chairOf = (members, mode) => (modeOf(mode) === 'review' && members.length > 1 ? members[1] : members[0])
// The decision line of a go/no-go file: "Decision: GO" or "Decision: NO-GO".
export const decisionOf = text => { const m = /^\s*\**decision:?\**:?\s*\**\s*(no-go|go)\b/im.exec(String(text || '')); return m ? m[1].toUpperCase() : '' }
const canTalk = mode => mode === 'discuss' || mode === 'review' || mode === 'meeting'
// AI turns since the human last spoke.
export const aiStreak = said => { let n = 0; for (let i = said.length - 1; i >= 0 && said[i].who !== HUMAN; i--) n++; return n }
export const modeOf = m => (MODES[m] ? m : 'discuss')
// Debate sides: members alternate, first one argues FOR.
export const sideOf = (members, name) => (members.findIndex(m => m.name === name) % 2 === 0 ? 'FOR' : 'AGAINST')
export const HUMAN = 'you'

// The order of turns: every member once per round.
export const turnOrder = (members, rounds) => Array.from({ length: Math.max(1, rounds) * members.length }, (_, i) => members[i % members.length])

const oneLine = s => String(s).replace(/\s+/g, ' ').trim()

export function turnPrompt({ id, topic, name, file, round, rounds, others, mode = 'discuss', side = '', outDir = '', role = '', style = 'slides' }) {
  const meeting = mode === 'meeting'
  const head = `[ROOM ${id}] ${MODES[modeOf(mode)].label}, ${meeting ? `turn ${round}, no round limit` : `round ${round} of ${rounds}`}. You are ${name}; also at the table: ${others.join(', ') || 'nobody'}.`
  const append = `then append exactly ONE line to the end of that file in this form: - **${name}:** <your turn, at most ${meeting ? 40 : 60} words> (use a shell append such as printf '%s\\n' "..." >> "${file}").`
  let task
  if (meeting) task = `The human (${HUMAN}) opened this meeting with: "${topic}". This is a real meeting where people disagree: take a clear position, attack the weakest point of the last speaker by name, and never just agree or repeat. If ${HUMAN} spoke since your last turn, answer ${HUMAN} first and directly. Talk plainly, like speaking out loud: no lists, no headings, no markdown. Read ${file}, ${append} Do not edit any other file and do not run other commands.`
  else if (mode === 'debate') task = `Motion: "${topic}". You argue ${side}. Read ${file}, ${append} Make your strongest point for your side and rebut the last point from the other side. Do not edit any other file and do not run other commands.`
  else if (mode === 'work') task = round === 1
    ? `Task: "${topic}". Work folder: ${outDir}. Read ${file}, ${append} Claim ONE concrete part of the task that nobody has claimed yet and say how you will do it. Do not change any files yet.`
    : `Task: "${topic}". Work folder: ${outDir}. Read ${file}. Now do the part you claimed: you may create and edit files inside ${outDir} only. When done, ${append} Say what you did (files) and what is left.`
  else if (mode === 'review') {
    const look = `You may read files and run read-only commands (git diff, git log, tests) in ${outDir}; do not edit any file except the transcript.`
    const cite = 'Cite evidence for every claim: file:line, a diff hunk or a command and its output. A finding without evidence does not count.'
    if (role === PRESENTER) task = round === 1
      ? `Change under review: "${topic}". You are the PRESENTER. ${look} Read ${file}, ${append} Say what changed (files), why, and how it was tested. ${cite}`
      : `Change under review: "${topic}". You are the PRESENTER. ${look} Read ${file}, ${append} Answer each open finding: show it is wrong or already handled (with evidence), or accept it as a blocker.`
    else task = round === 1
      ? `Change under review: "${topic}". You review it as the ${role.toUpperCase()} reviewer only. ${look} Read ${file}, ${append} Give findings for your role, each marked CRITICAL or MINOR. ${cite} End with your verdict: GO, GO WITH FIXES or NO-GO.`
      : `Change under review: "${topic}". You review it as the ${role.toUpperCase()} reviewer only. ${look} Read ${file}, ${append} Re-check after the presenter's answer: say which of your findings are resolved, which still stand, and your final verdict (GO, GO WITH FIXES or NO-GO). ${cite}`
  }
  else if (mode === 'present') {
    const roomDir = path.dirname(file)
    const script = path.join(roomDir, 'script.md')
    const slides = path.join(roomDir, 'slides.md')
    if (role === 'presenter' && round === 1) {
      const deckRule = style === 'slides'
        ? `Also write slides to ${slides}, separated by lines containing exactly "---". Every slide starts with "# Title" and has no more than six bullets.`
        : 'This is talk style: do not create slide files.'
      task = `Presentation: "${topic}". You are the PRESENTER. Write a clear spoken script to ${script}. ${deckRule} Then deliver the presentation now as your turn, concisely covering the script's key points. Read ${file}, ${append} Do not edit other files.`
    } else if (role === 'presenter') {
      task = `Presentation: "${topic}". You are the PRESENTER answering the audience in the final round. Read ${file} and ${script}; answer each watcher question or feedback point directly. Do not create more slides. ${append} Do not edit other files.`
    } else {
      task = `Presentation: "${topic}". You are a WATCHER. Read ${file} and the presentation ${script}. Give exactly one useful question or piece of feedback about the presentation; be concise and specific. ${append} Do not edit other files.`
    }
  }
  else task = `Topic: "${topic}". Talk like people in a real meeting. The human (${HUMAN}) may also speak in the transcript: answer them first if they did. Read ${file}, ${append} Build on what the others said: agree, push back or add a concrete next step. Do not edit any other file and do not run other commands.`
  return oneLine(`${head} ${task} In chat reply only "."`)
}

export function planPrompt({ id, topic, name, file, plan, mode = 'discuss' }) {
  if (mode === 'review') return oneLine(`[ROOM ${id}] The review of "${topic}" is over. You are ${name}, the chair. Read ${file} and write the go/no-go file to ${plan} as Markdown: "# Review: ${topic}", then the line "Decision: GO" or "Decision: NO-GO", then "## Why" (two or three sentences), "## Reviewers" as "- <name> (<role>): <final verdict>" lines, "## Blockers" (each unresolved CRITICAL finding with its evidence, or "none"), "## Other findings" as "- [ ] <finding> (<evidence>)" lines, "## Human override" (any line from ${HUMAN} that starts with "override:", or "none"), "## Not checked" (what nobody verified). Rules: an unresolved CRITICAL finding with evidence means NO-GO; a finding without evidence cannot block; a human override wins over both and must be quoted. This file is advice for a human, not an approval: say so in one line at the end. Use only what was said in the review. Do not edit any other file. In chat reply only "."`)
  const head = `[ROOM ${id}] The ${MODES[modeOf(mode)].label.toLowerCase()} on "${topic}" is over. You are ${name}, the chair. Read ${file} and write`
  let body
  if (mode === 'meeting') body = `the minutes to ${plan} as Markdown: "# ${topic}", "## Outcome" (two or three sentences: where the meeting landed and who won the argument), "## Positions" as "- <name>: <their final position>" lines, "## Agreed", "## Still disputed", "## Action items" as "- [ ] <owner>: <task>" lines.`
  else if (mode === 'debate') body = `the verdict to ${plan} as Markdown: "# ${topic}", "## Verdict" (which side won and why, judged fairly), "## Strongest FOR points", "## Strongest AGAINST points", "## What to do" as "- [ ] <task>" lines.`
  else if (mode === 'work') body = `the work report to ${plan} as Markdown: "# ${topic}", a short summary, "## Done" as "- <who>: <what> (<files>)" lines, "## Left to do" as "- [ ] <owner>: <task>" lines, "## Problems".`
  else if (mode === 'present') body = `the feedback to ${plan} as Markdown: "# ${topic}", "## Score" with one overall score from 1 to 10, "## Strengths", "## Questions", and "## Improve". Summarize the watchers' feedback and the presenter's answers.`
  else body = `the plan to ${plan} as Markdown: "# ${topic}", a one-paragraph summary, "## Decisions", "## Action items" as "- [ ] <owner>: <task>" lines, "## Open questions".`
  return oneLine(`${head} ${body} Use only what was said and done in the meeting. Do not edit any other file. In chat reply only "."`)
}

// A short summary of the result file for the room panel: the section that holds the answer for each room type.
const SUMMARY_FROM = { meeting: ['Outcome'], debate: ['Verdict'], review: ['Why'], work: ['Done'], discuss: ['Decisions', 'Action items'], present: ['Score', 'Strengths', 'Questions', 'Improve'] }
export function summaryOf(mode, text) {
  mode = modeOf(mode)
  const md = String(text || '')
  const section = name => {
    const m = new RegExp(`^##\\s+${name}\\s*$([\\s\\S]*?)(?=^##\\s|(?![\\s\\S]))`, 'im').exec(md)
    return m ? m[1].split('\n').map(l => l.replace(/^\s*[-*]\s*(\[[ x]\]\s*)?/i, '• ').trim()).filter(l => l && l !== '•') : []
  }
  let lines = []
  for (const name of SUMMARY_FROM[mode]) { lines = section(name); if (lines.length) break }
  if (!lines.length) {
    // No known section: the first paragraph after the title.
    lines = md.split('\n').filter(l => l.trim() && !l.startsWith('#')).slice(0, 3)
  }
  const decision = mode === 'review' ? decisionOf(md) : ''
  return (decision ? [`Decision: ${decision}`] : []).concat(lines).join('\n').slice(0, 900)
}

// The human speaks: one transcript line.
export function humanSay(file, text) {
  const t = oneLine(text)
  if (t) fs.appendFileSync(file, `- **${HUMAN}:** ${t}\n`)
  return !!t
}

// "- **name:** text" lines of the transcript.
export function parseTranscript(text) {
  const out = []
  for (const line of String(text || '').split('\n')) {
    const m = line.match(/^\s*-\s*\*\*(.+?):\*\*\s*(.*)$/)
    if (m) out.push({ who: m[1].trim(), text: m[2].trim() })
  }
  return out
}

export function wrap(text, width) {
  const lines = []
  let cur = ''
  for (const word of oneLine(text).split(' ')) {
    if (!word) continue
    if (cur && strWidth(cur + ' ' + word) > width) { lines.push(cur); cur = '' }
    cur = cur ? `${cur} ${word}` : word
    while (strWidth(cur) > width) {
      let head = '', n = 0
      for (const ch of cur) { const cw = strWidth(ch); if (n + cw > width) break; head += ch; n += cw }
      if (!head) head = [...cur][0]
      lines.push(head); cur = cur.slice(head.length)
    }
  }
  if (cur) lines.push(cur)
  return lines
}

const pad = (s, w) => { const n = strWidth(s); return n >= w ? s : s + ' '.repeat(w - n) }
const center = (s, w) => { const n = strWidth(s); const l = Math.max(0, Math.floor((w - n) / 2)); return pad(' '.repeat(l) + s, w) }
const cut = (s, w) => cutCells(s, w)

// One row of seated mascots, each in a cell of width `cell`.
function seatRow(members, speaking, cell, sides = null) {
  const rows = [[], [], [], [], []]
  for (const m of members) {
    const { color, art } = mascotFor(m.cli)
    const talk = m.name === speaking
    const face = talk ? art[2] : art[1]
    const parts = [art[0], face, art[3]]
    for (let i = 0; i < 3; i++) rows[i].push(`${color}${talk ? C.b : ''}${center(parts[i], cell)}${C.r}`)
    rows[3].push(talk ? `${C.inv}${center(cut(m.name, cell - 1), cell)}${C.r}` : `${C.dim}${center(cut(m.name, cell - 1), cell)}${C.r}`)
    if (sides) { const t = sides(m.name); rows[4].push(`${t === 'FOR' || t === PRESENTER ? C.g : C.y}${center(cut(t, cell - 1), cell)}${C.r}`) }
  }
  return (sides ? rows : rows.slice(0, 4)).map(r => r.join(''))
}

// The meeting as a small chat: one header line, one line of faces, the messages, and your input line.
export function drawChat(st, W, H) {
  const members = st.members || []
  const said = parseTranscript(st.transcript)
  const speaking = st.speaking || ''
  const colorOf = who => (who === HUMAN ? C.b : mascotFor((members.find(m => m.name === who) || {}).cli).color)
  const live = st.status === 'talking' || st.status === 'paused'
  const top = [`${C.b} MEETING${C.r} ${C.dim}${st.status || ''}${st.turn ? ` · turn ${st.turn}` : ''}${C.r}`]
  top.push(' ' + members.map(m => {
    const face = mascotFor(m.cli).art[m.name === speaking ? 2 : 1]
    return m.name === speaking ? `${colorOf(m.name)}${face}${C.r}${C.inv}${m.name}${C.r}` : `${colorOf(m.name)}${face}${C.r}${C.dim}${m.name}${C.r}`
  }).join(' '))
  top.push(`${C.dim}${'─'.repeat(Math.max(1, W))}${C.r}`)
  const body = []
  if (st.status === 'done' && st.summary) {
    body.push(`${C.g}${C.b} MINUTES${C.r}`)
    for (const para of st.summary.split('\n')) wrap(para, W - 3).forEach((l, i) => body.push(`${i ? '   ' : ' '}${l}`))
  } else {
    for (const s of said) {
      const none = /^\(no answer/.test(s.text)
      const lines = wrap(`${s.who}: ${s.text}`, W - 2)
      lines.forEach((l, i) => {
        if (i) return body.push(`   ${none ? C.dim : ''}${l}${C.r}`)
        const rest = l.slice(s.who.length + 1)
        body.push(` ${colorOf(s.who)}${C.b}${s.who}${C.r}${C.dim}:${C.r}${none ? C.dim : ''}${rest}${C.r}`)
      })
    }
    if (speaking) body.push(` ${C.dim}${speaking} is typing…${C.r}`)
    else if (st.status === 'paused') body.push(` ${C.y}paused · say something to keep going${C.r}`)
    else if (/^writing/.test(st.status || '')) body.push(` ${C.dim}writing the minutes…${C.r}`)
  }
  const foot = []
  if (live && st.typing != null) {
    foot.push(`${C.dim}${'─'.repeat(Math.max(1, W))}${C.r}`)
    const shown = `> ${st.typing}`
    foot.push(`${C.b}${strWidth(shown) + 1 > W ? '…' + [...shown].slice(-(W - 3)).join('') : shown}▌${C.r}`)
    foot.push(`${C.dim} Enter send · /end minutes · ^C leave${C.r}`)
  } else foot.push(st.plan && st.status === 'done' ? `${C.g} minutes: ${st.plan}${C.r}` : '', `${C.dim} q leave${C.r}`)
  const room = Math.max(0, H - top.length - foot.length)
  const L = [...top, ...body.slice(-room)]
  while (L.length < H - foot.length) L.push('')
  L.push(...foot)
  return L.slice(0, H).map(l => pad(cut(l, W), W))
}

// The whole room as text lines for a W x H pane.
export function drawRoom(st, W, H) {
  if (modeOf(st.mode) === 'meeting') return drawChat(st, W, H)
  const L = []
  const members = st.members || []
  const said = parseTranscript(st.transcript)
  const last = said[said.length - 1]
  const speaking = st.speaking || ''
  const mode = modeOf(st.mode)
  const sides = mode === 'debate' ? n => sideOf(members, n) : mode === 'review' ? n => roleOf(members, n, st.roles) : null
  L.push(`${C.b} ROOM ${st.id || ''}${C.r} ${C.c}${MODES[mode].label}${C.r} ${C.dim}${st.status || ''}${C.r}`)
  L.push(` ${C.y}${cut(st.topic || '', W - 2)}${C.r}`)
  L.push('')
  // Speech bubble: who talks now, or the last thing said.
  const bubbleText = speaking ? `${speaking} is thinking…` : last ? `${last.who}: ${last.text}` : 'waiting to start'
  const bw = Math.max(10, W - 4)
  const lines = wrap(bubbleText, bw).slice(0, 3)
  L.push(` ╭${'─'.repeat(bw)}╮`)
  for (const l of lines) L.push(` │${pad(l, bw)}│`)
  L.push(` ╰${'─'.repeat(bw)}╯`)
  // Seats: half the members above the table, half below.
  const top = members.slice(0, Math.ceil(members.length / 2)), bottom = members.slice(top.length)
  const cell = Math.max(8, Math.floor((W - 2) / Math.max(1, top.length)))
  for (const r of seatRow(top, speaking, cell, sides)) L.push(' ' + r)
  const tw = Math.max(10, Math.min(W - 4, cell * Math.max(top.length, bottom.length, 1)))
  L.push(` ╭${'─'.repeat(tw - 2)}╮`)
  L.push(` │${center(`turn ${st.turn || 0}/${st.turns || 0}`, tw - 2)}│`)
  L.push(` ╰${'─'.repeat(tw - 2)}╯`)
  if (bottom.length) {
    const cb = Math.max(8, Math.floor((W - 2) / bottom.length))
    for (const r of seatRow(bottom, speaking, cb, sides)) L.push(' ' + r)
  }
  L.push('')
  const room = Math.max(0, H - L.length - 3)
  const tl = []
  if (st.status === 'done' && st.summary) {
    // The meeting is over: show what it decided instead of the transcript.
    L.push(`${C.g}${C.b} ${MODES[mode].result.toUpperCase()}${C.r}`)
    for (const para of st.summary.split('\n')) {
      const tone = /^Decision: NO-GO/.test(para) ? C.red + C.b : /^Decision: GO/.test(para) ? C.g + C.b : ''
      wrap(para, W - 3).forEach((l, i) => tl.push(`${i ? '   ' : ' '}${tone}${l}${tone ? C.r : ''}`))
    }
    L.push(...tl.slice(0, room))
    while (L.length < H - 2) L.push('')
    L.push(st.plan ? `${C.dim} file: ${st.plan}${C.r}` : '')
    L.push(`${C.dim} q leave${C.r}`)
    return L.slice(0, H).map(l => pad(cut(l, W), W))
  }
  L.push(`${C.b} TRANSCRIPT${C.r}`)
  for (const s of said) {
    const color = s.who === HUMAN ? C.b : mascotFor((members.find(m => m.name === s.who) || {}).cli).color
    wrap(`${s.who}: ${s.text}`, W - 3).forEach((l, i) => tl.push(i ? `   ${l}` : ` ${color}•${C.r} ${l}`))
  }
  if (room > 0) L.push(...tl.slice(-room))
  while (L.length < H - 2) L.push('')
  L.push(st.plan && st.status === 'done' ? `${C.g} ${st.decision ? `${st.decision} · ` : ''}${MODES[mode].result}: ${st.plan}${C.r}` : '')
  L.push(st.typing != null ? `${C.inv} you: ${st.typing}▌${C.r}` : `${C.dim} q leave${canTalk(mode) && st.status === 'talking' ? ` · t talk${mode === 'review' ? ' (override: …)' : ''}` : ''}${C.r}`)
  return L.slice(0, H).map(l => pad(cut(l, W), W))
}

// Latest room for the Radar sidebar: { id, topic, status, turn, turns, members, plan } or null.
export function latestRoom(dir = ROOMS) {
  let best = null
  try {
    for (const id of fs.readdirSync(dir)) {
      try {
        const r = JSON.parse(fs.readFileSync(path.join(dir, id, 'room.json'), 'utf8'))
        if (!best || (r.updatedAt || 0) > (best.updatedAt || 0)) best = r
      } catch {}
    }
  } catch {}
  // Meetings from before summaries were saved: read the summary from the result file.
  if (best && best.status === 'done' && !best.summary && best.plan) try { best.summary = summaryOf(best.mode, fs.readFileSync(best.plan, 'utf8')) } catch {}
  return best
}

// ---------- tmux ----------
const run = (cmd, args, timeout = 4000) => new Promise(r => execFile(cmd, args, { timeout }, (e, out) => r(e ? '' : String(out))))
const sleep = ms => new Promise(r => setTimeout(r, ms))

function readPeers() {
  const byPane = new Map()
  try {
    for (const f of fs.readdirSync(path.join(LINK_HOME, 'peers'))) {
      try { const p = JSON.parse(fs.readFileSync(path.join(LINK_HOME, 'peers', f), 'utf8')); if (p.pane) byPane.set(p.pane, p) } catch {}
    }
  } catch {}
  return byPane
}

export async function aiPanes(self = process.env.TMUX_PANE || '', { tmux = run, peers = readPeers() } = {}) {
  const out = await tmux('tmux', ['list-panes', '-a', '-F', '#{pane_id}\t#{pane_current_command}\t#{window_id}'])
  const rows = out.trim().split('\n').filter(Boolean).map(l => l.split('\t'))
  const selfWin = self ? (rows.find(([p]) => p === self)?.[2] || '') : ''
  const same = []
  const other = []
  for (const [pane, cmd, win = ''] of rows) {
    if (!pane || pane === self) continue
    const peer = peers.get(pane)
    if (!peer && !AI_CMD.test(cmd || '')) continue
    const cli = peer?.cli || (/^\d/.test(cmd) ? 'claude' : String(cmd || '').replace(/-real$/i, '').toLowerCase())
    const item = { pane, cli, name: peer?.name || `${cli}-${pane.slice(1)}` }
    if (selfWin && win === selfWin) same.push(item)
    else other.push(item)
  }
  return [...same, ...other]
}

// Type one line into a pane. Codex needs a pause before Enter, or it takes Enter as part of a paste; a long line
// can still swallow that Enter (seen: codex-2 skipped a turn, the chair never got its verdict prompt). So after
// Enter, if the screen has not changed (the AI did not start), press Enter again, up to 3 times.
export async function typeInto(pane, line, { tmux = run, wait = sleep } = {}) {
  await tmux('tmux', ['send-keys', '-t', pane, '-l', '--', line])
  await wait(1500)
  const screen = () => tmux('tmux', ['capture-pane', '-p', '-t', pane])
  for (let i = 0; i < 3; i++) {
    const before = await screen()
    await tmux('tmux', ['send-keys', '-t', pane, 'Enter'])
    await wait(2500)
    if ((await screen()) !== before) return true
  }
  return false
}

// ---------- meeting ----------
export async function meet({ topic, members, rounds = 2, mode = 'discuss', style = 'slides', roles = ROLES, outDir = process.cwd(), roomsDir = ROOMS, onChange = () => {}, stopped = () => false, ending = () => false, onStart = () => {}, idleTurns = IDLE_TURNS, notify = notifyRoom, roomPane = process.env.TMUX_PANE || '', tmux = run, wait = sleep, log = console.log }) {
  mode = modeOf(mode)
  style = style === 'talk' ? 'talk' : 'slides'
  const id = `r${Date.now().toString(36).slice(-5)}`
  const dir = path.join(roomsDir, id)
  fs.mkdirSync(dir, { recursive: true })
  const file = path.join(dir, 'transcript.md')
  const plan = path.join(outDir, `${MODES[mode].file}-${slug(topic)}.md`)
  const sideNote = mode === 'debate' ? ` (FOR: ${members.filter(m => sideOf(members, m.name) === 'FOR').map(m => m.name).join(', ')}; AGAINST: ${members.filter(m => sideOf(members, m.name) === 'AGAINST').map(m => m.name).join(', ') || 'nobody'})` : ''
  const roleNote = mode === 'review' ? ` (${members.map(m => `${m.name}: ${roleOf(members, m.name, roles)}`).join('; ')})` : ''
  fs.writeFileSync(file, `# ${MODES[mode].label}: ${topic}\n\nMembers: ${members.map(m => m.name).join(', ')}${sideNote}${roleNote}\n\n`)
  const endless = mode === 'meeting'
  if (endless) humanSay(file, topic) // the human opens the meeting
  const order = endless ? members : mode === 'present' ? [...members, members[0]] : turnOrder(members, rounds)
  const totalRounds = mode === 'present' ? 2 : rounds
  const st = { id, mode, ...(mode === 'present' ? { style } : {}), roles: mode === 'review' ? roles : undefined, topic, members, rounds: endless ? 0 : totalRounds, turns: endless ? 0 : order.length, turn: 0, status: 'talking', speaking: '', plan, dir, file, transcript: '', createdAt: Date.now() }
  const save = () => {
    st.updatedAt = Date.now()
    st.transcript = fs.readFileSync(file, 'utf8')
    const { transcript, typing, ...disk } = st
    fs.writeFileSync(path.join(dir, 'room.json'), JSON.stringify(disk, null, 2))
    onChange(st)
  }
  save()
  onStart(st)
  const said = name => parseTranscript(fs.readFileSync(file, 'utf8')).filter(x => x.who === name).length
  const ping = info => { try { notify({ label: MODES[mode].label, result: MODES[mode].result, pane: roomPane, ...info }) } catch {} }
  // "answered you": the first AI line after each new human line (the meeting's opening line counts as already seen).
  const humans = () => parseTranscript(fs.readFileSync(file, 'utf8')).filter(x => x.who === HUMAN).length
  let heard = humans()
  const checkReply = h => {
    const all = parseTranscript(fs.readFileSync(file, 'utf8'))
    const lastLine = all[all.length - 1]
    if (h > heard && lastLine && lastLine.who !== HUMAN && !/^\(no answer/.test(lastLine.text)) {
      heard = h
      ping({ event: 'reply', name: lastLine.who, cli: (members.find(x => x.name === lastLine.who) || {}).cli, text: lastLine.text })
    }
  }
  const paneExists = async pane => {
    if (!pane) return false
    const out = await tmux('tmux', ['list-panes', '-a', '-F', '#{pane_id}'])
    return out.trim().split('\n').includes(pane)
  }
  const over = () => stopped() || ending()
  for (let i = 0; (endless || i < order.length) && !over(); i++) {
    const m = order[i % order.length]
    if (endless) {
      // Too many AI turns without the human: wait for them.
      while (aiStreak(parseTranscript(fs.readFileSync(file, 'utf8'))) >= idleTurns && !over()) { if (st.status !== 'paused') { st.status = 'paused'; save(); ping({ event: 'paused', cli: members[0]?.cli }) } await wait(700); save() }
      if (over()) break
      if (st.status === 'paused') st.status = 'talking'
    }
    if (!(await paneExists(m.pane))) {
      log(`Skipping ${m.name} (${m.pane}): pane no longer exists`)
      fs.appendFileSync(file, `- **${m.name}:** (no answer — pane ${m.pane} closed)\n`)
      st.turn = i + 1
      st.speaking = ''
      save()
      continue
    }
    st.turn = i + 1
    st.speaking = m.name
    save()
    const before = said(m.name), humansBefore = humans()
    const round = endless ? i + 1 : Math.floor(i / members.length) + 1
    const turnRole = mode === 'review'
      ? roleOf(members, m.name, roles)
      : mode === 'present' ? (m === members[0] ? 'presenter' : 'watcher') : ''
    await typeInto(m.pane, turnPrompt({ id, topic, name: m.name, file, round, rounds: totalRounds, others: members.filter(o => o !== m).map(o => o.name), mode, side: sideOf(members, m.name), outDir, role: turnRole, style }), { tmux, wait })
    const end = Date.now() + (mode === 'work' && round > 1 ? WORK_TURN_MS : TURN_MS)
    while (Date.now() < end && !over() && said(m.name) <= before) { await wait(1000); save() }
    if (!over() && said(m.name) <= before) fs.appendFileSync(file, `- **${m.name}:** (no answer this turn)\n`)
    st.speaking = ''
    save()
    checkReply(humansBefore)
  }
  if (stopped()) { st.status = 'stopped'; save(); return st }
  const chair = chairOf(members, mode)
  if (!(await paneExists(chair.pane))) {
    log(`Skipping chair ${chair.name} (${chair.pane}): pane no longer exists`)
    st.speaking = ''
    st.status = `no ${MODES[mode].result} (chair pane ${chair.pane} closed)`
    save()
    return st
  }
  st.status = `writing ${MODES[mode].result}`
  st.speaking = chair.name
  save()
  await typeInto(chair.pane, planPrompt({ id, topic, name: chair.name, file, plan, mode }), { tmux, wait })
  const end = Date.now() + PLAN_MS
  while (Date.now() < end && !stopped() && !fs.existsSync(plan)) await wait(1000)
  await wait(1500) // let the chair finish writing
  st.speaking = ''
  st.status = fs.existsSync(plan) ? 'done' : `no ${MODES[mode].result} (chair did not write it)`
  if (mode === 'review' && fs.existsSync(plan)) st.decision = decisionOf(fs.readFileSync(plan, 'utf8')) || 'UNCLEAR'
  if (fs.existsSync(plan)) st.summary = summaryOf(mode, fs.readFileSync(plan, 'utf8'))
  save()
  if (st.status === 'done') ping({ event: 'done', cli: chair.cli, file: plan, text: `${st.decision ? `${st.decision}: ` : ''}${(st.summary || '').replace(/^Decision: [A-Z-]+\n?/, '')}` })
  return st
}

// ---------- pane UI ----------
async function ask(q) {
  const rl = readline.createInterface({ input: process.stdin, output: process.stdout })
  const a = await new Promise(r => rl.question(q, r))
  rl.close()
  return a.trim()
}

function args(argv) {
  const o = { rounds: 2, panes: null, out: process.cwd(), topic: '', mode: '', style: 'slides' }
  const rest = []
  for (let i = 0; i < argv.length; i++) {
    if (argv[i] === '--rounds') o.rounds = Number(argv[++i]) || 2
    else if (argv[i] === '--panes') o.panes = String(argv[++i] || '').split(',').filter(Boolean)
    else if (argv[i] === '--out') o.out = path.resolve(argv[++i] || '.')
    else if (argv[i] === '--mode') o.mode = modeOf(argv[++i])
    else if (argv[i] === '--style') o.style = String(argv[++i] || 'slides') === 'talk' ? 'talk' : 'slides'
    else if (argv[i] === '--roles') o.roles = String(argv[++i] || '').split(',').map(r => r.trim()).filter(Boolean)
    else rest.push(argv[i])
  }
  o.topic = rest.join(' ').trim()
  return o
}

// Simple map for the sidebar: each studio, its departments, and who is in each.
// Studio = the room whose folder holds the pane's folder; department = office-workers.json, else "no dept".
async function whoIsWhere(panes) {
  const read = f => { try { return JSON.parse(fs.readFileSync(path.join(LINK_HOME, f), 'utf8')) } catch { return [] } }
  const rooms = (read('office-rooms.json') || []).filter(r => r && r.name)
  if (!rooms.length) return ''
  const staff = (read('office-workers.json') || []).filter(w => w && w.name)
  const rows = new Map(rooms.map(r => [r.id, new Map((r.departments || []).map(d => [d, []]))]))
  for (const w of staff) {
    const m = rows.get(w.roomId); if (!m) continue
    const d = w.department || 'no dept'; if (!m.has(d)) m.set(d, []); m.get(d).push(w.name)
  }
  const roomFor = dir => rooms.filter(r => r.folder && (dir === r.folder || dir.startsWith(r.folder.replace(/\/$/, '') + '/')))
    .sort((a, b) => b.folder.length - a.folder.length)[0]
  for (const a of panes) {
    if (staff.some(w => w.name === a.name)) continue
    const dir = (await run('tmux', ['display', '-p', '-t', a.pane, '#{pane_current_path}'])).trim()
    const r = roomFor(dir); if (!r) continue
    const m = rows.get(r.id); if (!m.has('no dept')) m.set('no dept', []); m.get('no dept').push(a.name)
  }
  let txt = `${C.b}WHO IS WHERE${C.r}\n`
  for (const r of rooms) {
    const m = rows.get(r.id)
    if (![...m.values()].some(v => v.length)) continue
    txt += ` ${C.b}${r.name}${C.r}\n`
    for (const [d, names] of m) if (names.length) txt += `  ${C.dim}${d.toLowerCase().padEnd(8)}${C.r} ${names.join(', ')}\n`
  }
  return txt + '\n'
}

async function main() {
  const o = args(process.argv.slice(2))
  const out = process.stdout
  if (S_TITLE) await run('tmux', ['select-pane', '-t', S_TITLE, '-T', 'room'])
  let all = await aiPanes()
  if (o.panes) {
    const known = new Map(all.map(a => [a.pane, a]))
    all = o.panes.map(p => known.get(p) || { pane: p, cli: 'other', name: `ai-${p.slice(1)}` })
  }
  out.write(`${C.b}ROOM${C.r}  meetings for your AIs\n\n`)
  out.write(await whoIsWhere(all))
  if (!all.length) { out.write('No AI panes in tmux. Open some, then run room again.\n'); await ask('Enter to close '); return }
  let mode = o.mode
  if (!mode) {
    const keys = Object.keys(MODES)
    keys.forEach((k, i) => out.write(` ${i + 1}. ${MODES[k].label}\n`))
    mode = keys[Number(await ask('Room type [1]: ')) - 1] || 'discuss'
  }
  const topic = o.topic || await ask(mode === 'meeting' ? 'You open the meeting (say what to talk about): ' : mode === 'debate' ? 'Motion to debate: ' : mode === 'work' ? 'Task: ' : mode === 'review' ? 'Change to review (e.g. "uncommitted diff in ~/proj"): ' : mode === 'present' ? 'Presentation topic: ' : 'Topic: ')
  if (!topic) return
  let members = all
  if (!o.panes) {
    all = await aiPanes()
    if (!all.length) { out.write('No AI panes in tmux. Open some, then run room again.\n'); await ask('Enter to close '); return }
    all.forEach((a, i) => out.write(` ${i + 1}. ${mascotFor(a.cli).color}${mascotFor(a.cli).art[1]}${C.r} ${a.name} ${C.dim}${a.pane}${C.r}\n`))
    const pick = await ask('\nWho joins? numbers like "1 3" (Enter = all): ')
    members = pick ? pick.split(/[\s,]+/).map(n => all[Number(n) - 1]).filter(Boolean) : all
    if (!o.topic && mode !== 'meeting') o.rounds = Number(await ask('Rounds [2]: ')) || 2
  }
  if (members.length < 1) { out.write('Nobody joined.\n'); return }
  if (mode === 'review' && !o.roles && !o.topic) {
    out.write(`${C.dim}${members[0].name} presents; the others review.${C.r}\n`)
    const r = await ask(`Review roles [${ROLES.join(',')}]: `)
    o.roles = r ? r.split(/[\s,]+/).filter(Boolean) : ROLES
  }

  let stop = false, end = false
  let last = null
  const draw = () => { if (last) out.write('\x1b[H' + drawRoom(last, out.columns || 40, out.rows || 30).join('\n')) }
  // Autowrap off: a line that is one cell too wide is clipped instead of wrapping and scrolling the room down.
  out.write('\x1b[?1049h\x1b[?25l\x1b[?7l\x1b[2J')
  const bye = () => { out.write('\x1b[?7h\x1b[?25h\x1b[?1049l'); process.exit(0) }
  process.on('SIGINT', bye)
  process.on('SIGTERM', bye)
  out.on('resize', () => { out.write('\x1b[2J'); draw() })
  if (process.stdin.isTTY) process.stdin.setRawMode(true)
  process.stdin.resume()
  let typing = mode === 'meeting' ? '' : null
  const chatting = () => mode === 'meeting' && (!last || last.status === 'talking' || last.status === 'paused')
  process.stdin.on('data', b => {
    const s = b.toString()
    if (chatting()) {
      // Meeting: the input line is always open. Enter sends, /end writes the minutes, /quit or ^C leaves.
      if (s.startsWith('\x1b')) { if (s === '\x1b') typing = ''; if (last) { last.typing = typing; draw() } return }
      for (const ch of s) {
        if (ch === '\x03') return bye()
        if (ch === '\r' || ch === '\n') {
          const t = typing.trim()
          typing = ''
          if (t === '/end') end = true
          else if (t === '/quit') { stop = true; bye() }
          else if (t && last?.file) humanSay(last.file, t)
        } else if (ch === '\x7f' || ch === '\b') typing = [...typing].slice(0, -1).join('')
        else if (ch >= ' ') typing += ch
      }
      if (last) { last.typing = typing; draw() }
      return
    }
    if (typing != null) {
      // Typing a line as the human: Enter sends, Esc cancels, Backspace deletes.
      if (s === '\r' || s === '\n') { if (last?.file) humanSay(last.file, typing); typing = null }
      else if (s === '\x1b') typing = null
      else if (s === '\x7f' || s === '\b') typing = typing.slice(0, -1)
      else if (s === '\x03') bye()
      else if (!s.startsWith('\x1b')) typing += s.replace(/[\x00-\x1f]/g, '')
      if (last) { last.typing = typing; draw() }
      return
    }
    if (s === 't' && canTalk(mode) && last?.status === 'talking') { typing = ''; last.typing = typing; draw(); return }
    if (s === 'q' || s === '\x03') { stop = true; if (!last || last.status !== 'talking') bye() }
  })
  const st = await meet({ topic, members, rounds: o.rounds, mode, style: o.style, roles: o.roles || ROLES, outDir: o.out, onChange: s => { s.typing = typing; last = s; draw() }, stopped: () => stop, ending: () => end })
  typing = null
  st.typing = null
  last = st
  draw()
  if (stop) bye()
}

const S_TITLE = process.env.TMUX_PANE || ''
if (process.argv[1] && fileURLToPath(import.meta.url) === fs.realpathSync(process.argv[1])) main()
