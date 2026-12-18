import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'

const MAX_OUTPUT = 4000
const MAX_FOLDER_ENTRIES = 40
const MAX_RECENT_FILES = 5
const SKIP_DIRS = new Set([
  '.git', 'node_modules', '.build', 'DerivedData', 'Library', 'Applications',
  'Movies', 'Music', 'Pictures', 'Downloads', '.Trash', 'dist', 'target',
  'Pods', '__pycache__', '.venv', 'venv',
])

const readJson = (file, fallback = null) => {
  try {
    return JSON.parse(fs.readFileSync(file, 'utf8'))
  } catch {
    return fallback
  }
}

const readText = file => {
  try {
    return fs.readFileSync(file, 'utf8').trim()
  } catch {
    return ''
  }
}

const clean = (v, max = 300) => {
  const s = String(v ?? '').replace(/\s+/g, ' ').trim()
  return s.length > max ? `${s.slice(0, max - 3)}...` : s
}

const parseTs = v => {
  if (typeof v === 'number' && Number.isFinite(v)) return v
  const t = Date.parse(String(v || ''))
  return Number.isFinite(t) ? t : 0
}

const formatBytes = bytes => {
  const n = Number(bytes) || 0
  if (n < 1024) return `${n}B`
  if (n < 1024 * 1024) return `${(n / 1024).toFixed(1)}KB`
  if (n < 1024 * 1024 * 1024) return `${(n / (1024 * 1024)).toFixed(1)}MB`
  return `${(n / (1024 * 1024 * 1024)).toFixed(1)}GB`
}

const formatMtime = ms => {
  if (!Number.isFinite(ms) || ms <= 0) return 'unknown'
  return new Date(ms).toISOString().slice(0, 16).replace('T', ' ') + 'Z'
}

const loadProjects = home => {
  const byId = new Map()
  const projDir = path.join(home, 'office', 'projects')
  try {
    for (const f of fs.readdirSync(projDir)) {
      if (!f.endsWith('.json')) continue
      const p = readJson(path.join(projDir, f))
      if (p && typeof p === 'object' && p.id) byId.set(String(p.id), p)
    }
  } catch {}
  const legacy = readJson(path.join(home, 'boss-projects.json'), [])
  if (Array.isArray(legacy)) {
    for (const p of legacy) {
      if (p && typeof p === 'object' && p.id && !byId.has(String(p.id))) {
        byId.set(String(p.id), p)
      }
    }
  }
  return [...byId.values()].sort((a, b) => {
    const dt = parseTs(b.updatedAt || b.createdAt) - parseTs(a.updatedAt || a.createdAt)
    return dt !== 0 ? dt : String(a.id).localeCompare(String(b.id))
  })
}

const loadPeers = home => {
  const out = []
  const dir = path.join(home, 'peers')
  try {
    for (const f of fs.readdirSync(dir)) {
      if (!f.endsWith('.json')) continue
      const p = readJson(path.join(dir, f))
      if (p && typeof p === 'object') out.push(p)
    }
  } catch {}
  return out
}

const scanStudioFolder = folder => {
  if (!folder) return { error: 'no folder configured', entries: [], totalEntries: 0, recentFiles: [] }
  let rootStat
  try {
    rootStat = fs.statSync(folder)
  } catch {
    return { error: `folder missing or unreadable (${folder})`, entries: [], totalEntries: 0, recentFiles: [] }
  }
  if (!rootStat.isDirectory()) {
    return { error: `not a directory (${folder})`, entries: [], totalEntries: 0, recentFiles: [] }
  }

  let dirents = []
  try {
    dirents = fs.readdirSync(folder, { withFileTypes: true })
  } catch {
    return { error: `cannot read folder (${folder})`, entries: [], totalEntries: 0, recentFiles: [] }
  }

  dirents.sort((a, b) => {
    const ad = a.isDirectory() ? 0 : 1
    const bd = b.isDirectory() ? 0 : 1
    if (ad !== bd) return ad - bd
    return a.name.localeCompare(b.name)
  })

  const totalEntries = dirents.length
  const entries = dirents.slice(0, MAX_FOLDER_ENTRIES).map(d => {
    const name = clean(d.name, 50)
    return d.isDirectory() ? `${name}/` : name
  })

  // Bounded walk for 5 most recently changed files so large folders like $HOME stay fast.
  const files = []
  const queue = [{ dir: folder, rel: '', depth: 0 }]
  let statsLeft = 1000
  while (queue.length > 0 && statsLeft > 0) {
    const { dir, rel, depth } = queue.shift()
    let kids = []
    try {
      kids = depth === 0 ? dirents : fs.readdirSync(dir, { withFileTypes: true })
    } catch {
      continue
    }
    for (const k of kids) {
      if (statsLeft <= 0) break
      const childRel = rel ? path.join(rel, k.name) : k.name
      const full = path.join(dir, k.name)
      if (k.isDirectory()) {
        if (depth < 3 && !k.name.startsWith('.') && !SKIP_DIRS.has(k.name)) {
          queue.push({ dir: full, rel: childRel, depth: depth + 1 })
        }
        continue
      }
      if (k.isSymbolicLink()) continue
      statsLeft -= 1
      try {
        const st = fs.statSync(full)
        if (st.isFile()) files.push({ path: childRel, size: st.size, mtimeMs: st.mtimeMs })
      } catch {}
    }
  }

  files.sort((a, b) => b.mtimeMs - a.mtimeMs || a.path.localeCompare(b.path))
  return { error: '', entries, totalEntries, recentFiles: files.slice(0, MAX_RECENT_FILES) }
}

const findStudio = (rooms, query) => {
  if (!query) return null
  const q = query.toLowerCase()
  return (
    rooms.find(r => String(r.id) === query || String(r.name || '').toLowerCase() === q) ||
    rooms.find(r => String(r.name || '').toLowerCase().startsWith(q)) ||
    rooms.find(r => String(r.name || '').toLowerCase().includes(q)) ||
    null
  )
}

const readBriefFor = (home, projectId, workerName, isBoss) => {
  if (!projectId) return ''
  if (isBoss) {
    return readText(path.join(home, 'office', 'briefs', `${projectId}-boss.md`))
  }
  if (!workerName) return ''
  const safe = workerName.replace(/[^\w-]/g, '_')
  return readText(path.join(home, 'office', 'briefs', `${projectId}-${safe}.md`))
}

const resolveAssigneeName = (assigneeId, workersById) => {
  if (!assigneeId) return 'unassigned'
  const w = workersById.get(String(assigneeId))
  return w?.name || String(assigneeId)
}

const formatSectioned = (whoLines, studioLines, buildingLines) => {
  const joinSections = (w, s, b) => [
    ['WHO AM I', ...w].join('\n'),
    ['MY STUDIO', ...s].join('\n'),
    ['THE BUILDING', ...b].join('\n'),
  ].join('\n\n')

  let text = joinSections(whoLines, studioLines, buildingLines)
  if (text.length <= MAX_OUTPUT) return text

  // Trim per-section budgets if over 4000 chars so all three sections always remain present.
  const trimTo = (lines, budget) => {
    const out = []
    let used = 0
    for (const line of lines) {
      const add = (out.length ? 1 : 0) + line.length
      if (used + add <= budget) {
        out.push(line)
        used += add
      } else {
        const remain = budget - used - (out.length ? 1 : 0)
        if (remain > 16) out.push(`${line.slice(0, remain - 3)}...`)
        break
      }
    }
    return out
  }

  const wTrim = trimTo(whoLines, 1100)
  const bTrim = trimTo(buildingLines, 750)
  const sBudget = Math.max(400, MAX_OUTPUT - joinSections(wTrim, [], bTrim).length - 10)
  const sTrim = trimTo(studioLines, sBudget)
  text = joinSections(wTrim, sTrim, bTrim)
  if (text.length <= MAX_OUTPUT) return text
  return `${text.slice(0, MAX_OUTPUT - 15)}...(truncated)`
}

export function buildOfficeContext({ home, env = {}, pane, peerName, studio } = {}) {
  const envObj = env && typeof env === 'object' ? env : {}
  const resolvedHome = home || envObj.LINK_HOME || path.join(os.homedir(), '.ai-link')
  const paneId = String(pane ?? envObj.LINK_PANE ?? envObj.TMUX_PANE ?? '').trim()
  const myName = String(peerName ?? envObj.LINK_NAME ?? '').trim()
  const workerId = String(envObj.AI_LINK_WORKER_ID ?? '').trim()
  const requestedStudio = String(studio ?? '').trim()

  const rawWorkers = readJson(path.join(resolvedHome, 'office-workers.json'), [])
  const workers = Array.isArray(rawWorkers) ? rawWorkers.filter(w => w && typeof w === 'object') : []
  const rawRooms = readJson(path.join(resolvedHome, 'office-rooms.json'), [])
  const rooms = Array.isArray(rawRooms) ? rawRooms.filter(r => r && typeof r === 'object') : []
  const projects = loadProjects(resolvedHome)
  const peers = loadPeers(resolvedHome)

  const workersById = new Map(workers.map(w => [String(w.id), w]))
  const roomsById = new Map(rooms.map(r => [String(r.id), r]))

  const peer =
    (paneId && peers.find(p => p.pane === paneId)) ||
    (myName && peers.find(p => p.name === myName || p.id === myName)) ||
    null

  // ---------- 1. Match identity (WHO AM I) ----------
  let matchedWorker = null
  let matchedProject = null
  let matchedPaneEntry = null
  let matchedBy = ''

  if (workerId) {
    matchedWorker = workers.find(w => String(w.id) === workerId) || null
    if (matchedWorker) {
      matchedBy = 'AI_LINK_WORKER_ID'
    } else if (workerId.startsWith('boss:')) {
      const pid = workerId.slice(5)
      matchedProject = projects.find(p => String(p.id) === pid) || null
      matchedPaneEntry = matchedProject?.panes?.find?.(p => p?.isBoss) || { name: myName || matchedProject?.bossId || 'Boss', role: 'Boss', dept: 'BOSS', isBoss: true }
      matchedBy = 'AI_LINK_WORKER_ID'
    } else if (workerId.includes(':')) {
      const idx = workerId.indexOf(':')
      const pid = workerId.slice(0, idx)
      const wName = workerId.slice(idx + 1)
      matchedProject = projects.find(p => String(p.id) === pid) || null
      matchedPaneEntry = matchedProject?.panes?.find?.(p => p?.name === wName) || { name: wName, role: '', dept: '', isBoss: false }
      matchedWorker = workers.find(w => w.name === wName) || null
      matchedBy = 'AI_LINK_WORKER_ID'
    }
  }

  if (!matchedBy && paneId) {
    for (const proj of projects) {
      const hit = Array.isArray(proj.panes) ? proj.panes.find(p => p && p.pane === paneId) : null
      if (hit) {
        matchedProject = proj
        matchedPaneEntry = hit
        matchedWorker = workers.find(w => w.name === hit.name) || null
        matchedBy = `pane ${paneId}`
        break
      }
    }
  }

  const lookupName = myName || peer?.name || ''
  if (!matchedBy && lookupName) {
    const lower = lookupName.toLowerCase()
    matchedWorker =
      workers.find(w => String(w.name || '') === lookupName) ||
      workers.find(w => String(w.name || '').toLowerCase() === lower) ||
      null
    for (const proj of projects) {
      const hit = Array.isArray(proj.panes)
        ? proj.panes.find(p => String(p?.name || '') === lookupName || String(p?.name || '').toLowerCase() === lower)
        : null
      if (hit) {
        matchedProject = proj
        matchedPaneEntry = hit
        break
      }
    }
    if (matchedWorker || matchedPaneEntry) matchedBy = 'name'
  }

  // If matched to an office worker without a project yet, check if they belong to a project.
  if (matchedWorker && !matchedProject) {
    matchedProject = projects.find(proj =>
      (matchedWorker.isBoss && (proj.bossId === matchedWorker.id || proj.bossId === matchedWorker.name)) ||
      (Array.isArray(proj.tasks) && proj.tasks.some(t => t?.assigneeId === matchedWorker.id || t?.assigneeId === matchedWorker.name)) ||
      (Array.isArray(proj.panes) && proj.panes.some(p => p?.name === matchedWorker.name))
    ) || null
  }

  const myDisplayName = matchedWorker?.name || matchedPaneEntry?.name || lookupName || 'Unknown session'
  const isBoss = Boolean(matchedWorker?.isBoss || matchedPaneEntry?.isBoss)
  const myRole = matchedWorker?.role || matchedPaneEntry?.role || (isBoss ? 'Boss' : matchedBy ? 'Worker' : 'Unassigned session')
  const myDept = matchedWorker?.department || matchedPaneEntry?.dept || (isBoss ? 'BOSS' : '')
  const myCli = matchedWorker?.cli || matchedPaneEntry?.cli || peer?.cli || envObj.LINK_CLI || ''
  const myState = matchedWorker?.state || (peer ? 'online' : '')

  // Determine studio for WHO AM I
  const myRoomId = matchedWorker?.roomId || matchedProject?.roomId || ''
  let myStudio = myRoomId ? roomsById.get(String(myRoomId)) || null : null
  if (!myStudio) {
    const candidateDir = matchedWorker?.workingDir || peer?.cwd || ''
    if (candidateDir) {
      myStudio = rooms.find(r => r.folder && candidateDir === r.folder) ||
        rooms.find(r => r.folder && candidateDir.startsWith(`${r.folder}${path.sep}`)) ||
        null
    }
  }
  if (!myStudio && matchedWorker && !matchedWorker.isBoss && rooms.length > 0) {
    myStudio = rooms[0]
  }

  const reqFolder = matchedProject
    ? readJson(path.join(resolvedHome, 'office', 'requests', `${matchedProject.id}.json`))?.folder || ''
    : ''
  const myFolder = myStudio?.folder || matchedWorker?.workingDir || reqFolder || peer?.cwd || ''

  // Boss lookup
  let bossName = ''
  if (isBoss) {
    bossName = 'You (report to user)'
  } else {
    const projBoss = matchedProject?.panes?.find?.(p => p?.isBoss)?.name ||
      (matchedProject?.bossId ? resolveAssigneeName(matchedProject.bossId, workersById) : '')
    const roomBoss = myStudio
      ? workers.find(w => w.isBoss && (!w.roomId || w.roomId === myStudio.id))?.name
      : workers.find(w => w.isBoss)?.name
    bossName = projBoss || roomBoss || ''
  }

  // Current tasks assigned to me across projects
  const myKeys = new Set(
    [matchedWorker?.id, matchedWorker?.name, matchedPaneEntry?.name, lookupName]
      .filter(Boolean)
      .map(s => String(s))
  )
  const myTasks = []
  for (const proj of projects) {
    for (const t of Array.isArray(proj.tasks) ? proj.tasks : []) {
      if (!t || !t.assigneeId || !myKeys.has(String(t.assigneeId))) continue
      if (t.status === 'done' || t.status === 'failed') continue
      myTasks.push({ proj, task: t })
    }
  }

  // Job brief text
  let briefText = ''
  if (matchedWorker?.jobPrompt) briefText = matchedWorker.jobPrompt
  const fileBrief = matchedProject ? readBriefFor(resolvedHome, matchedProject.id, myDisplayName, isBoss) : ''
  const projBrief = isBoss && matchedProject?.brief ? matchedProject.brief : ''
  const combinedBrief = [briefText, fileBrief || projBrief].filter(Boolean).join(' | ')

  const whoLines = [
    `Name: ${myDisplayName}${myCli ? ` [${myCli}]` : ''}${myState ? ` (${myState})` : ''}${matchedBy ? ` — matched via ${matchedBy}` : ' — not listed in office-workers.json or project panes'}`,
    `Role: ${myRole}${myDept ? ` | Dept: ${myDept}` : ''}${paneId ? ` | Pane: ${paneId}` : ''}`,
    `Studio: ${myStudio ? myStudio.name : 'none'}${myFolder ? ` | Folder: ${myFolder}` : ''}`,
  ]
  if (bossName) whoLines.push(`Boss: ${bossName}`)
  if (myTasks.length) {
    whoLines.push('Current tasks:')
    for (const { proj, task } of myTasks.slice(0, 6)) {
      whoLines.push(`- [${task.status}] ${task.id ? `${task.id}: ` : ''}${clean(task.title, 80)} (${task.dept || 'ENG'}, project ${proj.id})`)
    }
  } else {
    whoLines.push('Current tasks: none')
  }
  if (combinedBrief) {
    whoLines.push(`Job brief: ${clean(combinedBrief, 450)}`)
  }

  // ---------- 2. MY STUDIO ----------
  let activeStudio = requestedStudio ? findStudio(rooms, requestedStudio) : myStudio
  let studioNote = ''
  if (requestedStudio && !activeStudio) {
    studioNote = `Requested studio "${requestedStudio}" not found.`
    activeStudio = myStudio || rooms[0] || null
  } else if (!activeStudio && rooms.length > 0) {
    activeStudio = rooms[0]
    studioNote = '(unassigned — showing first studio)'
  }

  const studioLines = []
  if (!activeStudio) {
    if (studioNote) studioLines.push(studioNote)
    studioLines.push('No studios configured (~/.ai-link/office-rooms.json missing or empty).')
    if (myFolder) {
      const scan = scanStudioFolder(myFolder)
      studioLines.push(`Working folder: ${myFolder}`)
      if (scan.error) studioLines.push(`Folder: ${scan.error}`)
      else {
        studioLines.push(`Folder entries (${scan.entries.length}${scan.totalEntries > scan.entries.length ? ` of ${scan.totalEntries}` : ''}): ${scan.entries.join(', ') || '(empty)'}`)
        if (scan.recentFiles.length) {
          studioLines.push('Recent changes:')
          for (const f of scan.recentFiles) studioLines.push(`  ${f.path} (${formatBytes(f.size)}, ${formatMtime(f.mtimeMs)})`)
        }
      }
    }
  } else {
    if (studioNote) studioLines.push(studioNote)
    studioLines.push(`Studio: ${activeStudio.name}${activeStudio.folder ? ` (${activeStudio.folder})` : ' (no folder)'}`)

    const studioProjects = projects.filter(p => p.roomId === activeStudio.id || (rooms.length === 1 && !p.roomId))

    // Collect workers in this studio (from office-workers.json + studio project panes)
    const studioWorkers = []
    const seenNames = new Set()
    const defaultRoomId = rooms[0]?.id
    for (const w of workers) {
      const inRoom = w.roomId === activeStudio.id || (!w.roomId && !w.isBoss && activeStudio.id === defaultRoomId)
      if (!inRoom) continue
      seenNames.add(String(w.name || '').toLowerCase())
      studioWorkers.push({
        id: w.id,
        name: w.name || 'unnamed',
        cli: w.cli || '?',
        role: w.role || 'Worker',
        dept: (w.department || (w.isBoss ? 'BOSS' : 'ENG')).toUpperCase(),
        state: w.state || 'idle',
      })
    }
    for (const proj of studioProjects) {
      for (const p of Array.isArray(proj.panes) ? proj.panes : []) {
        if (!p || !p.name) continue
        if (seenNames.has(String(p.name).toLowerCase())) continue
        seenNames.add(String(p.name).toLowerCase())
        const live = peers.some(pr => pr.name === p.name || (p.pane && pr.pane === p.pane))
        studioWorkers.push({
          id: p.name,
          name: p.name,
          cli: p.cli || '?',
          role: p.role || (p.isBoss ? 'Boss' : 'Worker'),
          dept: (p.dept || (p.isBoss ? 'BOSS' : 'ENG')).toUpperCase(),
          state: live ? 'online' : 'offline',
        })
      }
    }

    // Map worker -> active task
    const activeTaskByWorker = new Map()
    for (const proj of studioProjects) {
      for (const t of Array.isArray(proj.tasks) ? proj.tasks : []) {
        if (!t?.assigneeId || t.status === 'done' || t.status === 'failed') continue
        const key = String(t.assigneeId)
        if (!activeTaskByWorker.has(key) || t.status === 'doing') {
          activeTaskByWorker.set(key, `${t.status}: ${clean(t.title, 45)}`)
        }
      }
    }

    if (studioWorkers.length === 0) {
      studioLines.push('Departments: no workers assigned')
    } else {
      const byDept = new Map()
      for (const w of studioWorkers) {
        if (!byDept.has(w.dept)) byDept.set(w.dept, [])
        byDept.get(w.dept).push(w)
      }
      studioLines.push('Departments:')
      for (const [dept, list] of byDept.entries()) {
        const items = list.map(w => {
          const cur = activeTaskByWorker.get(String(w.id)) || activeTaskByWorker.get(String(w.name)) || ''
          return `${w.name} (${w.cli}, ${w.role}, ${w.state}${cur ? `, ${cur}` : ''})`
        })
        studioLines.push(`- ${dept}: ${items.join('; ')}`)
      }
    }

    // Boss projects for this studio
    if (studioProjects.length === 0) {
      studioLines.push('Boss projects: none in this studio')
    } else {
      studioLines.push('Boss projects:')
      for (const proj of studioProjects.slice(0, 3)) {
        const bossLabel = proj.bossId ? ` | boss: ${resolveAssigneeName(proj.bossId, workersById)}` : ''
        studioLines.push(`- [${proj.status || 'planning'}] ${clean(proj.goal, 100)} (${proj.id}${bossLabel})`)
        const tasks = Array.isArray(proj.tasks) ? proj.tasks : []
        if (tasks.length === 0) {
          studioLines.push('  board: (no tasks yet)')
        } else {
          const order = { doing: 0, review: 1, todo: 2, failed: 3, done: 4 }
          const sortedTasks = [...tasks].sort((a, b) => (order[a?.status] ?? 9) - (order[b?.status] ?? 9))
          for (const t of sortedTasks.slice(0, 12)) {
            const who = resolveAssigneeName(t.assigneeId, workersById)
            studioLines.push(`  [${t.status || 'todo'}] ${t.id ? `${t.id} ` : ''}${clean(t.title, 60)} (${t.dept || 'ENG'} -> ${who})`)
          }
          if (sortedTasks.length > 12) studioLines.push(`  ... (+${sortedTasks.length - 12} more tasks)`)
        }
      }
    }

    // Studio folder listing (max 40) + 5 most recently changed files
    const folderToScan = activeStudio.folder || myFolder
    const scan = scanStudioFolder(folderToScan)
    if (scan.error) {
      studioLines.push(`Folder: ${scan.error}`)
    } else {
      const more = scan.totalEntries > scan.entries.length ? ` (+${scan.totalEntries - scan.entries.length} more)` : ''
      studioLines.push(`Folder entries (${scan.entries.length}): ${scan.entries.join(', ') || '(empty)'}${more}`)
      if (scan.recentFiles.length) {
        studioLines.push('Recent changes:')
        for (const f of scan.recentFiles) {
          studioLines.push(`  ${clean(f.path, 80)} (${formatBytes(f.size)}, ${formatMtime(f.mtimeMs)})`)
        }
      } else {
        studioLines.push('Recent changes: none')
      }
    }
  }

  // ---------- 3. THE BUILDING ----------
  const buildingLines = []
  const otherRooms = activeStudio ? rooms.filter(r => r.id !== activeStudio.id) : rooms
  if (otherRooms.length === 0) {
    buildingLines.push('Other studios: none')
  } else {
    buildingLines.push('Other studios:')
    for (const r of otherRooms) {
      const count = workers.filter(w => w.roomId === r.id).length
      buildingLines.push(`- ${r.name || r.id} (${count} worker${count === 1 ? '' : 's'})${r.folder ? ` — ${r.folder}` : ''}`)
    }
  }

  if (projects.length === 0) {
    buildingLines.push('Boss Office projects: none')
  } else {
    buildingLines.push('Boss Office projects:')
    for (const p of projects.slice(0, 8)) {
      const roomName = p.roomId ? roomsById.get(String(p.roomId))?.name : ''
      buildingLines.push(`- [${p.status || 'planning'}] ${clean(p.goal, 90)}${roomName ? ` (${roomName})` : ''}`)
    }
    if (projects.length > 8) buildingLines.push(`- ... (+${projects.length - 8} more)`)
  }

  return formatSectioned(whoLines, studioLines, buildingLines)
}
