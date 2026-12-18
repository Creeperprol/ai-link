import { test } from 'node:test'
import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { syncMcp, listMcp, agyConfigPath } from './mcp-sync.mjs'

const HERE = path.dirname(fileURLToPath(import.meta.url))
const MCP_CLI = path.join(HERE, 'mcp-sync.mjs')

function mkTempHome() {
  return fs.mkdtempSync(path.join(os.tmpdir(), 'ai-link-mcp-'))
}

test('mcp-sync adds missing stdio/http servers across codex profiles and agy, backs up once, respects name clashes and link env', () => {
  const home = mkTempHome()
  const claudeJson = path.join(home, '.claude.json')
  const claudeOrig = JSON.stringify({
    mcpServers: {
      'roblox-studio': { command: '/App/StudioMCP', args: [] },
      blender: { command: '/usr/bin/uvx', args: ['blender-mcp'] },
      slidecode: { command: '/opt/node', args: ['/work/mcp.mjs'], env: { MODE: 'prod' } },
      'chrome-devtools': { command: '/bin/chrome-mcp' },
      '21st': { type: 'http', url: 'https://21st.dev/api/mcp', headers: { 'x-api-key': 'secret-tok' } },
      link: {
        command: '/opt/node',
        args: ['/work/server.mjs'],
        env: { LINK_CLI: 'claude', LINK_NAME: 'host', LINK_PANE: '%1' },
      },
    },
  }, null, 2)
  fs.writeFileSync(claudeJson, claudeOrig, 'utf8')

  // codex main already has link (with custom approval mode), Blender (different case), chrome_devtools (underscore), and Roblox_Studio
  const codexDir = path.join(home, '.codex')
  fs.mkdirSync(codexDir, { recursive: true })
  const codexMain = path.join(codexDir, 'config.toml')
  const origCodexMain = [
    'model = "gpt-6-luna"',
    '',
    '[mcp_servers.Roblox_Studio]',
    'command = "/App/StudioMCP"',
    '',
    '[mcp_servers.chrome_devtools]',
    'command = "/bin/chrome-mcp"',
    '',
    '[mcp_servers.link]',
    'command = "/opt/node"',
    'default_tools_approval_mode = "approve"',
    'args = ["/work/server.mjs"]',
    '',
    '[mcp_servers.link.env]',
    'LINK_CLI = "codex"',
    '',
  ].join('\n')
  fs.writeFileSync(codexMain, origCodexMain, 'utf8')

  // codex:2 and codex:3
  const codex2Dir = path.join(home, '.ai-accounts', 'codex', '2')
  const codex3Dir = path.join(home, '.ai-accounts', 'codex', '3')
  fs.mkdirSync(codex2Dir, { recursive: true })
  fs.mkdirSync(codex3Dir, { recursive: true })
  const codex2File = path.join(codex2Dir, 'config.toml')
  const origCodex2 = 'model = "gpt-6-luna"\n'
  fs.writeFileSync(codex2File, origCodex2, 'utf8')
  fs.writeFileSync(path.join(codex3Dir, 'config.toml'), 'model = "gpt-6-luna"\n', 'utf8')

  // agy already has Roblox_Studio and 21st
  const agyFile = agyConfigPath(home)
  fs.mkdirSync(path.dirname(agyFile), { recursive: true })
  const origAgy = JSON.stringify({
    mcpServers: {
      Roblox_Studio: { command: '/App/StudioMCP' },
      '21st': { serverUrl: 'https://21st.dev/api/mcp', headers: { 'x-api-key': 'old-tok' } },
    },
  }, null, 2)
  fs.writeFileSync(agyFile, origAgy, 'utf8')

  const before = listMcp({ home })
  assert.equal(before.ok, true)
  const beforeRoblox = before.servers.find(s => s.name === 'roblox-studio')
  assert.equal(beforeRoblox.in.claude, true)
  assert.equal(beforeRoblox.in.codex, true)
  assert.equal(beforeRoblox.in['codex:2'], false)
  assert.equal(beforeRoblox.in.agy, true)

  const res1 = syncMcp({ home })
  assert.equal(res1.ok, true)
  assert.deepEqual(res1.skipped, [])
  assert.ok(res1.added.length > 0)

  // ~/.claude.json untouched
  assert.equal(fs.readFileSync(claudeJson, 'utf8'), claudeOrig)

  // Backups written with original contents
  assert.equal(fs.readFileSync(`${codexMain}.bak-ai-link`, 'utf8'), origCodexMain)
  assert.equal(fs.readFileSync(`${codex2File}.bak-ai-link`, 'utf8'), origCodex2)
  assert.equal(fs.readFileSync(`${agyFile}.bak-ai-link`, 'utf8'), origAgy)

  // codex main kept existing link + Roblox_Studio + chrome_devtools untouched, added only missing (blender, slidecode, 21st)
  const codexMainAfter = fs.readFileSync(codexMain, 'utf8')
  assert.ok(codexMainAfter.includes('default_tools_approval_mode = "approve"'))
  assert.equal((codexMainAfter.match(/\[mcp_servers\.link\]/g) || []).length, 1)
  assert.equal(codexMainAfter.includes('[mcp_servers.roblox-studio]'), false)
  assert.equal(codexMainAfter.includes('[mcp_servers.chrome-devtools]'), false)
  assert.ok(codexMainAfter.includes('[mcp_servers.blender]'))
  assert.ok(codexMainAfter.includes('[mcp_servers.slidecode]'))
  assert.ok(codexMainAfter.includes('MODE = "prod"'))
  assert.ok(codexMainAfter.includes('[mcp_servers.21st]'))
  assert.ok(codexMainAfter.includes('http_headers = { "x-api-key" = "secret-tok" }'))

  // codex:2 got all servers, and its `link` entry must NOT contain LINK_NAME / LINK_PANE / LINK_CLI = "claude"
  const codex2After = fs.readFileSync(codex2File, 'utf8')
  assert.equal(codex2After.includes('LINK_NAME'), false)
  assert.equal(codex2After.includes('LINK_PANE'), false)
  assert.equal(codex2After.includes('LINK_CLI = "claude"'), false)
  assert.ok(codex2After.includes('LINK_CLI = "codex"'))

  // agy kept original 21st token, added slidecode, blender, chrome-devtools, link (without LINK_NAME)
  const agyAfter = JSON.parse(fs.readFileSync(agyFile, 'utf8'))
  assert.equal(agyAfter.mcpServers['21st'].headers['x-api-key'], 'old-tok')
  assert.equal(agyAfter.mcpServers['roblox-studio'], undefined)
  assert.deepEqual(agyAfter.mcpServers.slidecode.env, { MODE: 'prod' })
  assert.deepEqual(agyAfter.mcpServers.link.env, { LINK_CLI: 'agy' })

  // After sync, list shows every Claude server present in claude, codex, codex:2, codex:3, agy
  const after = listMcp({ home })
  for (const srv of after.servers) {
    assert.equal(srv.in.claude, true)
    assert.equal(srv.in.codex, true)
    assert.equal(srv.in['codex:2'], true)
    assert.equal(srv.in['codex:3'], true)
    assert.equal(srv.in.agy, true)
  }

  // 2nd sync adds nothing and does not overwrite .bak-ai-link
  const res2 = syncMcp({ home })
  assert.equal(res2.ok, true)
  assert.deepEqual(res2.added, [])
  assert.equal(fs.readFileSync(`${codexMain}.bak-ai-link`, 'utf8'), origCodexMain)
})

test('mcp-sync skips unsupported types cleanly, deduplicates symlinked codex accounts, and calls ai-account sync-mcp', () => {
  const home = mkTempHome()
  fs.writeFileSync(path.join(home, '.claude.json'), JSON.stringify({
    mcpServers: {
      stdio1: { command: '/bin/echo', args: ['hi'] },
      weird: { type: 'websocket', url: 'wss://example.com' },
    },
  }), 'utf8')

  const codexDir = path.join(home, '.codex')
  fs.mkdirSync(codexDir, { recursive: true })
  const codexMain = path.join(codexDir, 'config.toml')
  fs.writeFileSync(codexMain, '', 'utf8')

  // Symlinked codex account 2 -> ~/.codex/config.toml
  const codex2Dir = path.join(home, '.ai-accounts', 'codex', '2')
  fs.mkdirSync(codex2Dir, { recursive: true })
  fs.symlinkSync(codexMain, path.join(codex2Dir, 'config.toml'))

  // Claude account 2
  const claude2Dir = path.join(home, '.ai-accounts', 'claude', '2')
  fs.mkdirSync(claude2Dir, { recursive: true })
  fs.writeFileSync(path.join(claude2Dir, '.claude.json'), JSON.stringify({ mcpServers: {} }), 'utf8')

  const execCalls = []
  const fakeExec = (bin, args) => {
    execCalls.push({ bin, args })
    return 'synced'
  }

  const res = syncMcp({ home, exec: fakeExec })
  assert.equal(res.ok, true)
  // stdio1 written ONCE in codexMain (not duplicated via symlinked codex:2)
  assert.equal((fs.readFileSync(codexMain, 'utf8').match(/\[mcp_servers\.stdio1\]/g) || []).length, 1)
  assert.ok(res.skipped.some(s => s.cli === 'codex' && s.name === 'weird'))
  assert.ok(res.skipped.some(s => s.cli === 'agy' && s.name === 'weird'))
  assert.equal(execCalls.length, 1)
  assert.deepEqual(execCalls[0].args, ['sync-mcp'])
  assert.ok(fs.existsSync(path.join(claude2Dir, '.claude.json.bak-ai-link')))

  // Verify CLI entrypoint
  const listOut = JSON.parse(execFileSync('node', [MCP_CLI, 'list'], { env: { ...process.env, HOME: home }, encoding: 'utf8' }))
  assert.equal(listOut.ok, true)
  assert.equal(listOut.servers.find(s => s.name === 'stdio1').in['codex:2'], true)
})
