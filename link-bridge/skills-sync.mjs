#!/usr/bin/env node
// Sync shared skills across Claude, Agents, Codex, and agy skill roots using symlinks only.
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const arg = (argv, name, fallback = '') => {
  const i = argv.indexOf(name)
  return i < 0 ? fallback : argv[i + 1] ?? ''
}

function existsLstat(p) {
  try {
    fs.lstatSync(p)
    return true
  } catch {
    return false
  }
}

function isDirWithSkill(dirPath) {
  try {
    return fs.statSync(dirPath).isDirectory() && fs.existsSync(path.join(dirPath, 'SKILL.md'))
  } catch {
    return false
  }
}

function rootsForHome(home = os.homedir()) {
  return [
    { key: 'claude', dir: path.join(home, '.claude', 'skills') },
    { key: 'agents', dir: path.join(home, '.agents', 'skills') },
    { key: 'codex', dir: path.join(home, '.codex', 'skills') },
    { key: 'agy', dir: path.join(home, '.gemini', 'antigravity-cli', 'skills') },
  ]
}

// Deduplicate roots whose realpath resolves to an earlier root (e.g. agy -> claude).
function activeRootsForHome(home = os.homedir()) {
  const seen = new Set()
  const active = []
  for (const r of rootsForHome(home)) {
    if (!fs.existsSync(r.dir)) continue
    let st
    try { st = fs.statSync(r.dir) } catch { continue }
    if (!st.isDirectory()) continue
    const real = fs.realpathSync(r.dir)
    if (seen.has(real)) continue
    seen.add(real)
    active.push({ ...r, real })
  }
  return active
}

function scanSkills(activeRoots) {
  const realOwners = new Map()
  const externalTargets = new Map()
  const activeRealDirs = activeRoots.map(r => r.real)

  for (const r of activeRoots) {
    let entries = []
    try { entries = fs.readdirSync(r.dir, { withFileTypes: true }) } catch { continue }
    for (const entry of entries) {
      if (entry.name.startsWith('.')) continue
      const entryPath = path.join(r.dir, entry.name)
      let lst
      try { lst = fs.lstatSync(entryPath) } catch { continue }

      if (!lst.isSymbolicLink() && lst.isDirectory()) {
        if (!fs.existsSync(path.join(entryPath, 'SKILL.md'))) continue
        const list = realOwners.get(entry.name) || []
        list.push({ root: r.key, path: entryPath, real: fs.realpathSync(entryPath) })
        realOwners.set(entry.name, list)
      } else if (lst.isSymbolicLink()) {
        let targetReal
        try { targetReal = fs.realpathSync(entryPath) } catch { continue }
        if (!isDirWithSkill(targetReal)) continue
        const pointsIntoRoot = activeRealDirs.some(ar => targetReal.startsWith(ar + path.sep))
        if (!pointsIntoRoot && !externalTargets.has(entry.name)) {
          externalTargets.set(entry.name, targetReal)
        }
      }
    }
  }
  return { realOwners, externalTargets }
}

function parseDescription(skillMdPath) {
  let raw = ''
  try { raw = fs.readFileSync(skillMdPath, 'utf8') } catch { return '' }
  const fm = raw.match(/^---\r?\n([\s\S]*?)\r?\n---/)
  if (!fm) return ''
  const lines = fm[1].split(/\r?\n/)
  for (let i = 0; i < lines.length; i++) {
    const m = lines[i].match(/^description\s*:\s*(.*)$/)
    if (!m) continue
    let val = m[1].trim()
    if (val === '>' || val === '>-' || val === '|' || val === '|-') {
      const folded = val.startsWith('>')
      const block = []
      for (let j = i + 1; j < lines.length; j++) {
        const line = lines[j]
        if (!line.trim()) {
          if (block.length && !folded) block.push('')
          continue
        }
        if (!/^\s+/.test(line)) break
        block.push(line.trim())
      }
      return block.join(folded ? ' ' : '\n').trim()
    }
    if ((val.startsWith('"') && val.endsWith('"')) || (val.startsWith("'") && val.endsWith("'"))) {
      val = val.slice(1, -1).replace(/\\(["'\\])/g, '$1')
    }
    return val
  }
  return ''
}

function syncSkills({ home = os.homedir() } = {}) {
  const activeRoots = activeRootsForHome(home)
  const { realOwners, externalTargets } = scanSkills(activeRoots)
  const names = [...new Set([...realOwners.keys(), ...externalTargets.keys()])].sort()
  const linked = []
  const conflicts = []

  for (const name of names) {
    const owners = realOwners.get(name) || []
    if (owners.length >= 2) {
      conflicts.push({ name, roots: owners.map(o => o.root), paths: owners.map(o => o.path) })
      continue
    }
    const target = owners.length === 1 ? owners[0].path : externalTargets.get(name)
    if (!target) continue

    for (const r of activeRoots) {
      const dest = path.join(r.dir, name)
      if (existsLstat(dest)) continue
      fs.symlinkSync(target, dest)
      linked.push({ name, root: r.key, path: dest, target })
    }
  }
  return { ok: true, linked, conflicts }
}

function listSkills({ home = os.homedir() } = {}) {
  const allRoots = rootsForHome(home)
  const activeRoots = activeRootsForHome(home)
  const { realOwners, externalTargets } = scanSkills(activeRoots)
  const nameSet = new Set([...realOwners.keys(), ...externalTargets.keys()])

  // Also include any valid skill visible through a root (e.g. direct scan across all 4 roots).
  for (const r of allRoots) {
    let entries = []
    try { entries = fs.readdirSync(r.dir) } catch { continue }
    for (const name of entries) {
      if (name.startsWith('.')) continue
      if (isDirWithSkill(path.join(r.dir, name))) nameSet.add(name)
    }
  }

  const skills = [...nameSet].sort().map(name => {
    const owners = realOwners.get(name) || []
    let homePath = owners[0]?.path || externalTargets.get(name) || ''
    if (!homePath) {
      for (const r of allRoots) {
        const candidate = path.join(r.dir, name)
        if (isDirWithSkill(candidate)) {
          homePath = fs.realpathSync(candidate)
          break
        }
      }
    }
    const inMap = {}
    for (const r of allRoots) {
      inMap[r.key] = isDirWithSkill(path.join(r.dir, name))
    }
    return {
      name,
      description: parseDescription(path.join(homePath, 'SKILL.md')),
      home: homePath,
      in: {
        claude: Boolean(inMap.claude),
        codex: Boolean(inMap.codex),
        agents: Boolean(inMap.agents),
        agy: Boolean(inMap.agy),
      },
    }
  })
  return { ok: true, skills }
}

function newSkill({ home = os.homedir(), name, description = '' } = {}) {
  const cleanName = String(name || '').trim()
  if (!/^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$/.test(cleanName)) {
    throw new Error('invalid skill name')
  }
  const roots = rootsForHome(home)
  for (const r of roots) {
    if (existsLstat(path.join(r.dir, cleanName))) {
      throw new Error(`skill already exists: ${cleanName}`)
    }
  }
  const cleanDesc = String(description || '').trim() || `Skill ${cleanName}`
  const skillDir = path.join(home, '.claude', 'skills', cleanName)
  fs.mkdirSync(skillDir, { recursive: true })
  const skillMdPath = path.join(skillDir, 'SKILL.md')
  const md = [
    '---',
    `name: ${cleanName}`,
    `description: ${JSON.stringify(cleanDesc)}`,
    '---',
    '',
    `# ${cleanName}`,
    '',
    cleanDesc,
    '',
  ].join('\n')
  fs.writeFileSync(skillMdPath, md, 'utf8')
  const synced = syncSkills({ home })
  return { ok: true, name: cleanName, path: skillMdPath, linked: synced.linked, conflicts: synced.conflicts }
}

async function main(argv = process.argv.slice(2), { home = os.homedir() } = {}) {
  try {
    const action = argv[0] || 'list'
    if (action === 'sync') return syncSkills({ home })
    if (action === 'list') return listSkills({ home })
    if (action === 'new') {
      return newSkill({
        home,
        name: arg(argv, '--name'),
        description: arg(argv, '--description'),
      })
    }
    throw new Error('unknown action')
  } catch (e) {
    return { ok: false, reason: e.message || String(e) }
  }
}

export { main, syncSkills, listSkills, newSkill, parseDescription, rootsForHome, activeRootsForHome }
if (process.argv[1] && fs.realpathSync(process.argv[1]) === fs.realpathSync(fileURLToPath(import.meta.url))) {
  const result = await main()
  console.log(JSON.stringify(result))
  if (!result.ok) process.exitCode = 1
}
