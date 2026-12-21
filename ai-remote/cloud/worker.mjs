// AI Link cloud relay: lets the AI Remote app reach your Mac from anywhere.
// The app speaks the same /api/* the LAN server does; the Mac's cloud-agent.mjs syncs to /agent/sync.
// Secret: KEY (wrangler secret put KEY). State lives in one Durable Object and is rebuilt by the agent.

const J = (o, s = 200) => new Response(JSON.stringify(o), { status: s, headers: { 'content-type': 'application/json' } })

const sameKey = (a, b) => {
  if (!a || !b || a.length !== b.length) return false
  let d = 0
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i)
  return d === 0
}

export default {
  async fetch(req, env) {
    const auth = (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, '').trim()
    if (!sameKey(auth, env.KEY)) return J({ error: 'unauthorized' }, 401)
    return env.HUB.get(env.HUB.idFromName('hub')).fetch(req)
  },
}

const STALE_MS = 20000
const PRUNE_MS = 10 * 60 * 1000
const MAX_QUEUE = 50
const MAX_FILE_SIZE = 20 * 1024 * 1024
const MAX_CHUNK_SIZE = 1024 * 1024
const FILE_TTL_MS = 60 * 60 * 1000

const memoryStorage = () => {
  const map = new Map()
  return {
    get: async k => map.get(k),
    put: async (k, v) => { map.set(k, v) },
    delete: async k => {
      if (Array.isArray(k)) { for (const key of k) map.delete(key) }
      else map.delete(k)
    },
    list: async ({ prefix = '' } = {}) => {
      const out = new Map()
      for (const [k, v] of map) if (k.startsWith(prefix)) out.set(k, v)
      return out
    },
  }
}

export class Hub {
  constructor(state = null) {
    this.storage = state?.storage || memoryStorage()
    this.statuses = new Map() // mid -> { ...status, seenAt, seenSeq }
    this.panes = new Map() // mid -> Map<id, { output, at }>
    this.watches = new Map() // mid -> Map<id, until (ms)>
    this.queues = new Map() // mid -> commands waiting for that machine's agent
    this.seq = 0
    this.syncSeq = 0
  }

  pruneMachines(now) {
    for (const [mid, st] of this.statuses) {
      if (now - (st?.seenAt || 0) > PRUNE_MS) {
        this.statuses.delete(mid)
        this.panes.delete(mid)
        this.watches.delete(mid)
        this.queues.delete(mid)
      }
    }
  }

  defaultMid(now) {
    let bestOnline = null
    let bestOnlineAt = -1
    let bestOnlineSeq = -1
    let bestAny = null
    let bestAnyAt = -1
    let bestAnySeq = -1
    for (const [mid, st] of this.statuses) {
      const seen = st?.seenAt || 0
      const sseq = st?.seenSeq || 0
      if (seen > bestAnyAt || (seen === bestAnyAt && sseq > bestAnySeq)) {
        bestAnyAt = seen
        bestAnySeq = sseq
        bestAny = mid
      }
      if (now - seen < STALE_MS && (seen > bestOnlineAt || (seen === bestOnlineAt && sseq > bestOnlineSeq))) {
        bestOnlineAt = seen
        bestOnlineSeq = sseq
        bestOnline = mid
      }
    }
    return bestOnline ?? bestAny
  }

  resolveMid(url, body, now) {
    const raw = String(url.searchParams.get('machine') || body?.machine || '').trim()
    if (raw) return raw
    return this.defaultMid(now)
  }

  panesOf(mid) {
    let map = this.panes.get(mid)
    if (!map) {
      map = new Map()
      this.panes.set(mid, map)
    }
    return map
  }

  watchesOf(mid) {
    let map = this.watches.get(mid)
    if (!map) {
      map = new Map()
      this.watches.set(mid, map)
    }
    return map
  }

  async deleteFileData(fid) {
    const chunks = await this.storage.list({ prefix: `file:${fid}:` })
    const keys = [`filemeta:${fid}`, ...chunks.keys()]
    if (keys.length) await this.storage.delete(keys)
  }

  async cleanupExpiredFiles(now) {
    const metas = await this.storage.list({ prefix: 'filemeta:' })
    for (const [, meta] of metas) {
      if (meta && now - (meta.createdAt || 0) > FILE_TTL_MS) {
        await this.deleteFileData(meta.fid)
      }
    }
  }

  enqueue(cmd, mid = null) {
    // When no machine has synced yet, buffer under '' so the first /agent/sync receives it (single-machine back-compat).
    const target = mid || this.defaultMid(Date.now()) || ''
    let q = this.queues.get(target)
    if (!q) {
      q = []
      this.queues.set(target, q)
    }
    if (q.length >= MAX_QUEUE) q.shift()
    q.push({ cid: ++this.seq, at: Date.now(), ...cmd })
    return this.seq
  }

  async fetch(req) {
    const url = new URL(req.url)
    const p = url.pathname
    const now = Date.now()
    this.pruneMachines(now)
    await this.cleanupExpiredFiles(now)
    const body = req.method === 'POST' ? await req.json().catch(() => ({})) : {}

    if (p === '/agent/sync' && req.method === 'POST') {
      const mid = String(body.mid || body.machine || 'default').trim() || 'default'
      const machine = String(body.machine || mid).trim() || mid
      const peers = Array.isArray(body.peers) ? body.peers : []
      const tasks = Array.isArray(body.tasks) ? body.tasks : []
      const rooms = Array.isArray(body.rooms) ? body.rooms : []
      this.statuses.set(mid, {
        machine,
        mid,
        httpPort: 0,
        peers,
        tasks,
        usage: body.usage || null,
        rooms,
        boss: Array.isArray(body.boss) ? body.boss : [],
        studios: Array.isArray(body.studios) ? body.studios : [],
        team: Array.isArray(body.team) ? body.team : [],
        teamModels: body.teamModels && typeof body.teamModels === 'object' ? body.teamModels : {},
        files: Array.isArray(body.files) ? body.files : [],
        seenAt: now,
        seenSeq: ++this.syncSeq,
      })
      const mPanes = this.panesOf(mid)
      const mWatch = this.watchesOf(mid)
      for (const [id, output] of Object.entries(body.panes || {})) {
        mPanes.set(id, { output: id.endsWith('-preview') ? String(output).slice(0, 300000) : String(output).slice(-20000), at: now })
      }
      const liveIds = new Set(peers.map(x => x.id))
      const taskIds = new Set(tasks.map(x => x.id))
      for (const [id, until] of mWatch) if (until <= now) mWatch.delete(id)
      for (const [id, v] of mPanes) {
        if (now - v.at > 600_000) { mPanes.delete(id); continue }
        const prev = id.match(/^task-(.+)-preview$/)
        if (prev) { if (!taskIds.has(prev[1])) mPanes.delete(id); continue }
        const base = id.replace(/-chat-(last|\d+)$/, '')
        if (!liveIds.has(base)) mPanes.delete(id)
      }
      const pending = this.queues.get('') || []
      const own = this.queues.get(mid) || []
      const cmds = pending.length ? [...pending, ...own] : own
      this.queues.set('', [])
      this.queues.set(mid, [])
      const watch = [...mWatch].map(([id]) => id)
      return J({ cmds, watch })
    }

    if (p === '/api/machines' && req.method === 'GET') {
      const list = [...this.statuses.values()]
        .map(st => ({
          mid: st.mid,
          machine: st.machine,
          online: now - (st.seenAt || 0) < STALE_MS,
          peerCount: Array.isArray(st.peers) ? st.peers.length : 0,
        }))
        .sort((a, b) => String(a.machine).localeCompare(String(b.machine)) || String(a.mid).localeCompare(String(b.mid)))
      return J(list)
    }

    if (p === '/api/status') {
      const mid = this.resolveMid(url, body, now)
      const st = mid ? this.statuses.get(mid) : null
      if (!st) return J({ error: 'agent offline' }, 503)
      const fresh = now - (st.seenAt || 0) < STALE_MS
      const { seenAt, seenSeq: _seenSeq, ...payload } = st
      return J({ ...payload, updatedAt: seenAt, agentOnline: fresh }, fresh ? 200 : 503)
    }

    const targetMid = this.resolveMid(url, body, now)

    if (p === '/api/prompt' && req.method === 'POST') {
      const text = String(body.text || '').slice(0, 8000)
      if (!text) return J({ error: 'empty' }, 400)
      this.enqueue({ type: 'prompt', to: String(body.to || 'all'), text, kind: String(body.kind || 'raw') }, targetMid)
      return J({ ok: true, delivered: [{ id: String(body.to || 'all'), name: 'queued', via: 'cloud' }] })
    }

    // Tasks tab: an idea for one session ("auto" picks the least busy, "new" opens a fresh one); the Mac reports back in status.tasks.
    if (p === '/api/task' && req.method === 'POST') {
      const text = String(body.text || '').slice(0, 6000)
      if (!text.trim()) return J({ error: 'empty' }, 400)
      const tid = `t${now.toString(36)}${Math.random().toString(36).slice(2, 5)}`
      this.enqueue({ type: 'task', tid, text, to: String(body.to || 'auto'), cli: String(body.cli || 'claude') }, targetMid)
      return J({ ok: true, id: tid })
    }

    // A finished task's picture, pushed by the Mac.
    let pm = p.match(/^\/api\/preview\/([\w-]+)$/)
    if (pm) {
      const item = targetMid ? this.panesOf(targetMid).get(`task-${pm[1]}-preview`) : null
      return item ? J({ id: pm[1], data: item.output }) : J({ error: 'no preview yet' }, 404)
    }

    let m = p.match(/^\/api\/nudge\/([\w-]+)$/)
    if (m && req.method === 'POST') {
      this.enqueue({ type: 'nudge', to: m[1], action: String(body.action || '') }, targetMid)
      return J({ ok: true })
    }

    if (p === '/api/spawn' && req.method === 'POST') {
      this.enqueue({ type: 'spawn', cli: String(body.cli || 'claude') }, targetMid)
      return J({ ok: true })
    }

    if (p === '/api/room' && req.method === 'POST') {
      const action = String(body.action || '')
      if (!['start', 'say', 'stop'].includes(action)) return J({ error: 'invalid action' }, 400)
      const room = String(body.room || '').trim().slice(0, 64)
      const text = String(body.text || '').trim().slice(0, 4000)
      const topic = String(body.topic || '').trim().slice(0, 1000)
      const mode = String(body.mode || 'discuss').trim().slice(0, 32)
      const panes = Array.isArray(body.panes) ? body.panes.map(x => String(x).trim()).filter(Boolean).slice(0, 12) : []
      const rounds = Math.max(1, Math.min(10, Number(body.rounds) || 2))
      if (action === 'start' && !topic) return J({ error: 'empty topic' }, 400)
      if (action === 'say' && (!room || !text)) return J({ error: 'room and text required' }, 400)
      if (action === 'stop' && !room) return J({ error: 'room required' }, 400)
      const id = `r${now.toString(36)}${Math.random().toString(36).slice(2, 5)}`
      this.enqueue({ kind: 'room', type: 'room', id, action, room, text, topic, mode, panes, rounds }, targetMid)
      return J({ ok: true, id })
    }

    if (p === '/api/boss' && req.method === 'POST') {
      const action = String(body.action || '')
      const goal = String(body.goal || '').trim().slice(0, 2000)
      const roomId = String(body.roomId || '').trim().slice(0, 128)
      if (action !== 'goal') return J({ error: 'invalid action' }, 400)
      if (!goal) return J({ error: 'empty goal' }, 400)
      this.enqueue({ kind: 'boss', type: 'boss', action: 'goal', goal, ...(roomId ? { roomId } : {}) }, targetMid)
      return J({ ok: true })
    }

    if (p === '/api/studio' && req.method === 'POST') {
      const action = String(body.action || '')
      const name = String(body.name || '').trim().replace(/\s+/g, ' ').slice(0, 48)
      const folder = String(body.folder || '').trim().slice(0, 1024)
      const id = String(body.id || '').trim().slice(0, 128)
      const dept = String(body.dept || '').trim().toUpperCase().slice(0, 12)
      const delta = Number(body.delta)
      let cmd
      if (action === 'add') {
        if (!name) return J({ error: 'studio name required' }, 400)
        cmd = { action, name, ...(folder ? { folder } : {}) }
      } else if (['rename', 'folder', 'delete', 'deptAdd', 'deptRemove', 'deptMove'].includes(action)) {
        if (!id) return J({ error: 'studio id required' }, 400)
        cmd = { action, id }
        if (action === 'rename') {
          if (!name) return J({ error: 'studio name required' }, 400)
          cmd.name = name
        } else if (action === 'folder') {
          cmd.folder = folder
        } else if (action === 'deptAdd' || action === 'deptRemove' || action === 'deptMove') {
          if (!dept) return J({ error: 'department required' }, 400)
          cmd.dept = dept
          if (action === 'deptMove') {
            if (delta !== -1 && delta !== 1) return J({ error: 'invalid department delta' }, 400)
            cmd.delta = delta
          }
        }
      } else return J({ error: 'invalid action' }, 400)
      this.enqueue({ kind: 'studio', type: 'studio', ...cmd }, targetMid)
      return J({ ok: true })
    }

    if (p === '/api/team' && req.method === 'POST') {
      const action = String(body.action || '')
      if (!['model', 'add', 'remove', 'start', 'rename-session'].includes(action)) return J({ error: 'invalid action' }, 400)
      const cmd = { action }
      for (const key of ['pane', 'model', 'cli', 'name', 'workers', 'mix', 'dir', 'session']) {
        if (body[key] !== undefined && body[key] !== null && String(body[key]) !== '') cmd[key] = String(body[key]).slice(0, key === 'dir' ? 1024 : 128)
      }
      if (action === 'model' && (!cmd.pane || !cmd.model)) return J({ error: 'pane and model required' }, 400)
      if (action === 'remove' && !cmd.pane) return J({ error: 'pane required' }, 400)
      if (action === 'add' && !cmd.cli) return J({ error: 'cli required' }, 400)
      if (action === 'rename-session' && (!cmd.session || !cmd.name)) return J({ error: 'session and name required' }, 400)
      if (action === 'start' && cmd.workers && (!/^\d+$/.test(cmd.workers) || Number(cmd.workers) < 1 || Number(cmd.workers) > 8)) return J({ error: 'invalid workers' }, 400)
      this.enqueue({ kind: 'team', type: 'team', ...cmd }, targetMid)
      return J({ ok: true })
    }

    if (p === '/api/file/start' && req.method === 'POST') {
      const name = String(body.name || '').trim().slice(0, 255)
      const size = Number(body.size)
      const rawTarget = body.target && typeof body.target === 'object' ? body.target : {}
      const kind = String(rawTarget.kind || 'inbox')
      if (!name) return J({ error: 'name required' }, 400)
      if (!Number.isFinite(size) || size < 0 || size > MAX_FILE_SIZE) return J({ error: 'invalid size' }, 400)
      if (!['studio', 'session', 'inbox'].includes(kind)) return J({ error: 'invalid target' }, 400)
      const target = { kind, ...(rawTarget.id ? { id: String(rawTarget.id).slice(0, 128) } : {}) }
      const note = String(body.note || '').trim().slice(0, 500)
      const fid = `f${now.toString(36)}${Math.random().toString(36).slice(2, 7)}`
      await this.storage.put(`filemeta:${fid}`, { fid, name, size, target, note, mid: targetMid || null, createdAt: now })
      return J({ fid })
    }

    let fm = p.match(/^\/api\/file\/([\w-]+)\/done$/)
    if (fm && req.method === 'POST') {
      const fid = fm[1]
      const meta = await this.storage.get(`filemeta:${fid}`)
      if (!meta) return J({ error: 'file not found' }, 404)
      const chunks = Number(body.chunks)
      if (!Number.isInteger(chunks) || chunks < 0 || chunks > 100) return J({ error: 'invalid chunks' }, 400)
      const explicitMid = String(url.searchParams.get('machine') || body?.machine || '').trim()
      const fileMid = explicitMid || meta.mid || targetMid
      this.enqueue({ kind: 'file', type: 'file', fid, name: meta.name, size: meta.size, chunks, target: meta.target, note: meta.note }, fileMid)
      return J({ ok: true, fid })
    }

    fm = p.match(/^\/api\/file\/([\w-]+)\/(\d+)$/)
    if (fm && req.method === 'PUT') {
      const [, fid, n] = fm
      const meta = await this.storage.get(`filemeta:${fid}`)
      if (!meta) return J({ error: 'file not found' }, 404)
      const buf = await req.arrayBuffer()
      if (buf.byteLength > MAX_CHUNK_SIZE) return J({ error: 'chunk too large' }, 413)
      await this.storage.put(`file:${fid}:${n}`, new Uint8Array(buf))
      return J({ ok: true, n: Number(n), bytes: buf.byteLength })
    }

    if (fm && req.method === 'GET') {
      const [, fid, n] = fm
      const chunk = await this.storage.get(`file:${fid}:${n}`)
      if (!chunk) return J({ error: 'not found' }, 404)
      return new Response(chunk, { status: 200, headers: { 'content-type': 'application/octet-stream' } })
    }

    fm = p.match(/^\/api\/file\/([\w-]+)$/)
    if (fm && req.method === 'DELETE') {
      await this.deleteFileData(fm[1])
      return J({ ok: true })
    }

    m = p.match(/^\/api\/pane\/([\w-]+)$/)
    if (m) {
      if (targetMid) this.watchesOf(targetMid).set(m[1], now + 30000)
      const st = targetMid ? this.statuses.get(targetMid) : null
      const peer = st?.peers?.find(x => x.id === m[1])
      const pane = targetMid ? this.panesOf(targetMid).get(m[1]) : null
      return J({ id: m[1], name: peer?.name || '', pane: peer?.pane || '', output: pane ? pane.output : 'Waiting for the Mac…' })
    }

    return J({ error: 'not found' }, 404)
  }
}
