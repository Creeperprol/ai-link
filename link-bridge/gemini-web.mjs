// Send prompts through the user's logged-in gemini.google.com Chrome tab via CDP (127.0.0.1:9333).
// Browser automation only (Node 22 built-in fetch + WebSocket; no cookie/token extraction).

export const CONFIG = {
  host: '127.0.0.1',
  port: Number(process.env.GEMINI_CDP_PORT || 9333),
  url: 'https://gemini.google.com/app',
  defaultTimeoutSec: 120,
  pollMs: 300,
  stablePolls: 2,
  selectors: {
    input: 'div[role="textbox"][contenteditable="true"], rich-textarea div[contenteditable="true"], div.ql-editor[contenteditable="true"], rich-textarea textarea',
    sendButton: 'button.send-button, button[aria-label*="Send" i], button[data-test-id="send-button"]',
    stopButton: 'button[aria-label*="Stop" i], button.stop-button, mat-icon[data-mat-icon-name="stop"]',
    response: 'model-response message-content, model-response .markdown, message-content',
    newChat: 'button[aria-label*="New chat" i], a[aria-label*="New chat" i], [data-test-id="new-chat-button"]',
    modePicker: 'button[data-test-id="bard-mode-menu-button"], bard-mode-switcher button, button[aria-label*="model" i], button[aria-label*="mode" i]',
    modeMenuItem: '[role="menuitem"], [role="option"], mat-option, button.mat-mdc-menu-item',
    signInMarker: 'a[href*="ServiceLogin"], a[href*="/signin"], a[aria-label="Sign in"], button[aria-label="Sign in"]',
  },
  modelLabels: {
    fast: ['Fast', 'Flash', '2.0 Flash', '2.5 Flash'],
    thinking: ['Thinking', 'Flash Thinking'],
    pro: ['Pro', '2.5 Pro', 'Advanced'],
  },
}

const MODELS = new Set(['fast', 'thinking', 'pro'])
const sleep = ms => new Promise(r => setTimeout(r, ms))

let queue = Promise.resolve()
export function enqueue(fn) {
  const run = queue.then(fn, fn)
  queue = run.catch(() => {})
  return run
}

async function fetchJson(url, opts = {}, fetchFn = fetch) {
  const res = await fetchFn(url, { ...opts, signal: opts.signal || AbortSignal.timeout(5000) })
  if (!res.ok) throw new Error(`CDP HTTP ${res.status} for ${url}`)
  return res.json()
}

async function findOrOpenTarget(baseUrl, fetchFn) {
  let targets
  try {
    targets = await fetchJson(`${baseUrl}/json/list`, {}, fetchFn)
  } catch {
    throw new Error('Chrome is not running on 127.0.0.1:9333. Run link-bridge/gemini-web.sh to launch Chrome and sign in.')
  }
  const existing = (Array.isArray(targets) ? targets : []).find(
    t => t?.type === 'page' && typeof t.url === 'string' && t.url.includes('gemini.google.com') && t.webSocketDebuggerUrl
  )
  if (existing) return existing

  let opened
  try {
    opened = await fetchJson(`${baseUrl}/json/new?${encodeURIComponent(CONFIG.url)}`, { method: 'PUT' }, fetchFn)
  } catch {
    opened = await fetchJson(`${baseUrl}/json/new?${encodeURIComponent(CONFIG.url)}`, { method: 'GET' }, fetchFn)
  }
  if (!opened?.webSocketDebuggerUrl) {
    throw new Error('Failed to open gemini.google.com tab in Chrome.')
  }
  return opened
}

function connectCdp(wsUrl, WebSocketCtor = WebSocket, timeoutMs = 10000) {
  return new Promise((resolve, reject) => {
    const ws = new WebSocketCtor(wsUrl)
    let nextId = 1
    const pending = new Map()
    let settled = false

    const timer = setTimeout(() => {
      if (settled) return
      settled = true
      try { ws.close() } catch {}
      reject(new Error('Timed out connecting to Chrome DevTools WebSocket.'))
    }, timeoutMs)

    const onOpen = () => {
      if (settled) return
      settled = true
      clearTimeout(timer)
      resolve({
        call(method, params = {}, callTimeoutMs = 15000) {
          const id = nextId++
          return new Promise((res, rej) => {
            const t = setTimeout(() => {
              pending.delete(id)
              rej(new Error(`CDP ${method} timed out`))
            }, callTimeoutMs)
            pending.set(id, {
              resolve: v => { clearTimeout(t); res(v) },
              reject: e => { clearTimeout(t); rej(e) },
            })
            ws.send(JSON.stringify({ id, method, params }))
          })
        },
        close() {
          for (const p of pending.values()) p.reject(new Error('CDP connection closed'))
          pending.clear()
          try { ws.close() } catch {}
        },
      })
    }

    const onMessage = ev => {
      let msg
      try { msg = JSON.parse(typeof ev.data === 'string' ? ev.data : String(ev.data)) } catch { return }
      if (msg.id && pending.has(msg.id)) {
        const p = pending.get(msg.id)
        pending.delete(msg.id)
        if (msg.error) p.reject(new Error(msg.error.message || `CDP error ${msg.error.code}`))
        else p.resolve(msg.result)
      }
    }

    const onError = err => {
      if (!settled) {
        settled = true
        clearTimeout(timer)
        reject(new Error(err?.message || 'Chrome DevTools WebSocket error.'))
      }
    }

    const onClose = () => {
      for (const p of pending.values()) p.reject(new Error('Chrome DevTools WebSocket closed'))
      pending.clear()
    }

    if (typeof ws.addEventListener === 'function') {
      ws.addEventListener('open', onOpen)
      ws.addEventListener('message', onMessage)
      ws.addEventListener('error', onError)
      ws.addEventListener('close', onClose)
    } else {
      ws.onopen = onOpen
      ws.onmessage = onMessage
      ws.onerror = onError
      ws.onclose = onClose
    }
  })
}

async function evalJs(cdp, expression, deadline) {
  const remaining = Math.max(1000, deadline - Date.now())
  const res = await cdp.call('Runtime.evaluate', { expression, returnByValue: true, awaitPromise: true }, remaining)
  if (res?.exceptionDetails) {
    throw new Error(res.exceptionDetails.exception?.description || res.exceptionDetails.text || 'Page evaluation failed')
  }
  return res?.result?.value
}

async function runGemini({ prompt, model, newChat = false, timeout = CONFIG.defaultTimeoutSec } = {}, deps = {}) {
  const text = String(prompt ?? '').trim()
  if (!text) throw new Error('prompt is required')
  if (model !== undefined && model !== null && model !== '' && !MODELS.has(model)) {
    throw new Error(`Invalid model "${model}". Choose fast, thinking, or pro.`)
  }
  const timeoutSec = Number(timeout)
  if (!Number.isFinite(timeoutSec) || timeoutSec <= 0) throw new Error('timeout must be a positive number of seconds')

  const port = deps.port ?? CONFIG.port
  const baseUrl = `http://${CONFIG.host}:${port}`
  const fetchFn = deps.fetch ?? fetch
  const WebSocketCtor = deps.WebSocket ?? WebSocket
  const pollMs = deps.pollMs ?? CONFIG.pollMs
  const stablePolls = deps.stablePolls ?? CONFIG.stablePolls
  const deadline = Date.now() + timeoutSec * 1000

  const target = await findOrOpenTarget(baseUrl, fetchFn)
  const cdp = await connectCdp(target.webSocketDebuggerUrl, WebSocketCtor, Math.min(10000, deadline - Date.now()))

  try {
    await cdp.call('Runtime.enable', {})

    // Wait briefly for initial page load
    while (Date.now() < deadline) {
      const ready = await evalJs(cdp, 'document.readyState', deadline)
      if (ready === 'complete' || ready === 'interactive') break
      await sleep(Math.min(pollMs, Math.max(0, deadline - Date.now())))
    }

    const auth = await evalJs(
      cdp,
      `(() => ({
        host: location.hostname,
        hasSignIn: Boolean(document.querySelector(${JSON.stringify(CONFIG.selectors.signInMarker)})),
        hasInput: Boolean(document.querySelector(${JSON.stringify(CONFIG.selectors.input)}))
      }))()`,
      deadline
    )

    if (auth?.host?.includes('accounts.google.com') || (auth?.hasSignIn && !auth?.hasInput)) {
      throw new Error('Sign in to Gemini in the opened Chrome window, then retry')
    }
    if (!auth?.hasInput) {
      throw new Error(`Gemini UI changed: selector not found (${CONFIG.selectors.input})`)
    }

    if (newChat) {
      const clickedNew = await evalJs(
        cdp,
        `(() => {
          const el = document.querySelector(${JSON.stringify(CONFIG.selectors.newChat)});
          if (!el) return false;
          el.click();
          return true;
        })()`,
        deadline
      )
      if (!clickedNew) throw new Error(`Gemini UI changed: selector not found (${CONFIG.selectors.newChat})`)
      await sleep(Math.min(pollMs, Math.max(0, deadline - Date.now())))
    }

    if (model) {
      const openedPicker = await evalJs(
        cdp,
        `(() => {
          const el = document.querySelector(${JSON.stringify(CONFIG.selectors.modePicker)});
          if (!el) return false;
          el.click();
          return true;
        })()`,
        deadline
      )
      if (!openedPicker) throw new Error(`Gemini UI changed: selector not found (${CONFIG.selectors.modePicker})`)
      await sleep(Math.min(pollMs, Math.max(0, deadline - Date.now())))

      const labels = CONFIG.modelLabels[model]
      const picked = await evalJs(
        cdp,
        `(() => {
          const labels = ${JSON.stringify(labels)}.map(s => s.toLowerCase());
          const items = Array.from(document.querySelectorAll(${JSON.stringify(CONFIG.selectors.modeMenuItem)}));
          const match = items.find(el => {
            const t = (el.innerText || el.textContent || '').trim().toLowerCase();
            return labels.some(l => t === l || t.includes(l));
          });
          if (!match) return false;
          match.click();
          return true;
        })()`,
        deadline
      )
      if (!picked) throw new Error(`Gemini UI changed: model "${model}" not found in mode picker (${CONFIG.selectors.modeMenuItem})`)
      await sleep(Math.min(pollMs, Math.max(0, deadline - Date.now())))
    }

    const prevCount = await evalJs(
      cdp,
      `document.querySelectorAll(${JSON.stringify(CONFIG.selectors.response)}).length`,
      deadline
    )

    const focused = await evalJs(
      cdp,
      `(() => {
        const el = document.querySelector(${JSON.stringify(CONFIG.selectors.input)});
        if (!el) return false;
        el.focus();
        return true;
      })()`,
      deadline
    )
    if (!focused) throw new Error(`Gemini UI changed: selector not found (${CONFIG.selectors.input})`)

    await cdp.call('Input.insertText', { text })

    const sent = await evalJs(
      cdp,
      `(() => {
        const btn = document.querySelector(${JSON.stringify(CONFIG.selectors.sendButton)});
        if (!btn) return false;
        btn.click();
        return true;
      })()`,
      deadline
    )
    if (!sent) throw new Error(`Gemini UI changed: selector not found (${CONFIG.selectors.sendButton})`)

    let lastText = ''
    let stableCount = 0

    while (Date.now() < deadline) {
      await sleep(Math.min(pollMs, Math.max(10, deadline - Date.now())))
      const snap = await evalJs(
        cdp,
        `(() => {
          const res = document.querySelectorAll(${JSON.stringify(CONFIG.selectors.response)});
          const stop = document.querySelector(${JSON.stringify(CONFIG.selectors.stopButton)});
          const last = res.length > ${Number(prevCount)} ? res[res.length - 1] : null;
          return {
            count: res.length,
            stopping: Boolean(stop),
            text: last ? (last.innerText || last.textContent || '') : ''
          };
        })()`,
        deadline
      )

      const cur = String(snap?.text || '').trim()
      if (!snap?.stopping && cur.length > 0) {
        if (cur === lastText) {
          stableCount += 1
          if (stableCount >= stablePolls) return cur
        } else {
          lastText = cur
          stableCount = 1
        }
      } else {
        lastText = cur
        stableCount = 0
      }
    }

    throw new Error(`Timed out waiting for Gemini response after ${timeoutSec}s`)
  } finally {
    cdp.close()
  }
}

export function askGemini(options, deps) {
  return enqueue(() => runGemini(options, deps))
}

// CLI: node gemini-web.mjs "prompt" [--model fast|thinking|pro] [--new]
import { fileURLToPath } from 'node:url'
if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const a = process.argv.slice(2)
  const mi = a.indexOf('--model')
  const model = mi >= 0 ? a.splice(mi, 2)[1] : undefined
  const ni = a.indexOf('--new')
  const newChat = ni >= 0 ? (a.splice(ni, 1), true) : false
  const prompt = a.join(' ').trim()
  if (!prompt) { console.error('usage: node gemini-web.mjs "prompt" [--model fast|thinking|pro] [--new]'); process.exit(2) }
  askGemini({ prompt, model, newChat }).then(t => { console.log(t) }, e => { console.error(String(e?.message || e)); process.exit(1) })
}
