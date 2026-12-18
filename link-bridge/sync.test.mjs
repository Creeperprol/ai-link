import { test } from 'node:test'
import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { syncSkills, listSkills, newSkill } from './skills-sync.mjs'
import { syncRules, getRules, setRules, START_MARKER, END_MARKER } from './rules-sync.mjs'

const HERE = path.dirname(fileURLToPath(import.meta.url))
const SKILLS_CLI = path.join(HERE, 'skills-sync.mjs')
const RULES_CLI = path.join(HERE, 'rules-sync.mjs')

function mkTempHome(prefix = 'ai-link-sync-') {
  return fs.mkdtempSync(path.join(os.tmpdir(), prefix))
}

function writeSkill(dir, name, desc = 'Test skill', frontmatterDesc) {
  const skillDir = path.join(dir, name)
  fs.mkdirSync(skillDir, { recursive: true })
  const descYaml = frontmatterDesc ?? desc
  fs.writeFileSync(
    path.join(skillDir, 'SKILL.md'),
    `---\nname: ${name}\ndescription: ${descYaml}\n---\n\n# ${name}\n`,
    'utf8',
  )
  return skillDir
}

test('skills-sync links missing symlinks, skips agy alias root, detects conflicts, and never overwrites', () => {
  const home = mkTempHome()
  const claude = path.join(home, '.claude', 'skills')
  const agents = path.join(home, '.agents', 'skills')
  const codex = path.join(home, '.codex', 'skills')
  const agyParent = path.join(home, '.gemini', 'antigravity-cli')
  const agy = path.join(agyParent, 'skills')
  fs.mkdirSync(claude, { recursive: true })
  fs.mkdirSync(agents, { recursive: true })
  fs.mkdirSync(codex, { recursive: true })
  fs.mkdirSync(agyParent, { recursive: true })
  fs.symlinkSync(claude, agy)

  // Dot-dirs and dirs without SKILL.md must be ignored
  fs.mkdirSync(path.join(codex, '.system'), { recursive: true })
  fs.mkdirSync(path.join(claude, 'synced'), { recursive: true })

  // claude real dir + pre-existing symlink in agents
  writeSkill(claude, 'alpha', 'Alpha quoted', '"Alpha tool: one"')
  fs.symlinkSync(path.join(claude, 'alpha'), path.join(agents, 'alpha'))

  // agents real dir with YAML folded description
  writeSkill(agents, 'beta', '', '>\n  Beta folded line one\n  line two')

  // External skill symlinked into claude
  const extDir = path.join(home, 'ext-skills', 'gamma')
  writeSkill(path.join(home, 'ext-skills'), 'gamma', 'Gamma external')
  fs.symlinkSync(extDir, path.join(claude, 'gamma'))

  // Conflict: real dirs in both claude and agents
  writeSkill(claude, 'clash', 'From claude')
  writeSkill(agents, 'clash', 'From agents')

  // Existing broken symlink in codex for alpha should NEVER be overwritten
  fs.symlinkSync('/nonexistent/target', path.join(codex, 'beta'))

  const res = syncSkills({ home })
  assert.equal(res.ok, true)
  assert.equal(res.conflicts.length, 1)
  assert.equal(res.conflicts[0].name, 'clash')
  assert.deepEqual(res.conflicts[0].roots, ['claude', 'agents'])

  // alpha linked only to codex (already in claude + agents; agy aliases claude)
  assert.ok(fs.lstatSync(path.join(codex, 'alpha')).isSymbolicLink())
  assert.equal(fs.realpathSync(path.join(codex, 'alpha')), fs.realpathSync(path.join(claude, 'alpha')))

  // beta linked to claude, codex/beta kept broken symlink untouched
  assert.ok(fs.lstatSync(path.join(claude, 'beta')).isSymbolicLink())
  assert.equal(fs.readlinkSync(path.join(codex, 'beta')), '/nonexistent/target')

  // gamma linked to agents and codex
  assert.equal(fs.realpathSync(path.join(agents, 'gamma')), fs.realpathSync(extDir))
  assert.equal(fs.realpathSync(path.join(codex, 'gamma')), fs.realpathSync(extDir))

  // clash untouched and not linked to codex
  assert.equal(fs.lstatSync(path.join(claude, 'clash')).isDirectory(), true)
  assert.equal(fs.lstatSync(path.join(agents, 'clash')).isDirectory(), true)
  assert.equal(fs.existsSync(path.join(codex, 'clash')), false)

  const list = listSkills({ home })
  assert.equal(list.ok, true)
  const alpha = list.skills.find(s => s.name === 'alpha')
  assert.equal(alpha.description, 'Alpha tool: one')
  assert.deepEqual(alpha.in, { claude: true, codex: true, agents: true, agy: true })

  const beta = list.skills.find(s => s.name === 'beta')
  assert.equal(beta.description, 'Beta folded line one line two')
  assert.deepEqual(beta.in, { claude: true, codex: false, agents: true, agy: true })

  assert.equal(list.skills.some(s => s.name === 'synced'), false)
  assert.equal(list.skills.some(s => s.name === '.system'), false)
})

test('skills-sync new creates SKILL.md, syncs, and refuses existing skill', () => {
  const home = mkTempHome()
  fs.mkdirSync(path.join(home, '.claude', 'skills'), { recursive: true })
  fs.mkdirSync(path.join(home, '.agents', 'skills'), { recursive: true })
  fs.mkdirSync(path.join(home, '.codex', 'skills'), { recursive: true })

  const created = newSkill({ home, name: 'quick-check', description: 'Run quick checks' })
  assert.equal(created.ok, true)
  assert.ok(fs.existsSync(path.join(home, '.claude', 'skills', 'quick-check', 'SKILL.md')))
  assert.ok(fs.lstatSync(path.join(home, '.codex', 'skills', 'quick-check')).isSymbolicLink())

  assert.throws(() => newSkill({ home, name: 'quick-check', description: 'dup' }), /already exists/)

  const out = JSON.parse(execFileSync('node', [SKILLS_CLI, 'list'], { env: { ...process.env, HOME: home }, encoding: 'utf8' }))
  assert.equal(out.ok, true)
  assert.equal(out.skills.length, 1)
  assert.equal(out.skills[0].name, 'quick-check')
})

test('rules-sync bootstraps shared-rules.md, backs up once, preserves unrelated text, and handles set/get', () => {
  const home = mkTempHome('ai-link-rules-')
  fs.mkdirSync(path.join(home, '.claude'), { recursive: true })
  fs.mkdirSync(path.join(home, '.codex'), { recursive: true })
  fs.mkdirSync(path.join(home, '.gemini'), { recursive: true })

  const makeOrig = cli =>
    `# Header for ${cli}\n\n## Notifications\nWhen finished run:\n\`~/.local/bin/ai-notify ${cli} "done"\`\n\n# Footer for ${cli}\n`

  const claudeFile = path.join(home, '.claude', 'CLAUDE.md')
  const codexFile = path.join(home, '.codex', 'AGENTS.md')
  const geminiFile = path.join(home, '.gemini', 'GEMINI.md')

  const origClaude = makeOrig('claude')
  const origCodex = makeOrig('codex')
  // Customized GEMINI.md with modified Notifications text: must NOT be deleted on first sync
  const origGemini = '# Custom Gemini\n\n## Notifications\nDifferent wording keep me.\n'

  fs.writeFileSync(claudeFile, origClaude, 'utf8')
  fs.writeFileSync(codexFile, origCodex, 'utf8')
  fs.writeFileSync(geminiFile, origGemini, 'utf8')

  const r1 = syncRules({ home })
  assert.equal(r1.ok, true)

  // Backups exist with exact original bytes
  assert.equal(fs.readFileSync(`${claudeFile}.bak-ai-link`, 'utf8'), origClaude)
  assert.equal(fs.readFileSync(`${codexFile}.bak-ai-link`, 'utf8'), origCodex)
  assert.equal(fs.readFileSync(`${geminiFile}.bak-ai-link`, 'utf8'), origGemini)

  // shared-rules.md created with {{cli}}
  const got = getRules({ home })
  assert.equal(got.ok, true)
  assert.match(got.text, /ai-notify \{\{cli\}\}/)

  // Markers present, surrounding headers/footers intact, custom gemini section kept
  const codexSynced = fs.readFileSync(codexFile, 'utf8')
  assert.ok(codexSynced.includes(START_MARKER))
  assert.ok(codexSynced.includes(END_MARKER))
  assert.ok(codexSynced.includes('# Header for codex'))
  assert.ok(codexSynced.includes('# Footer for codex'))
  assert.ok(codexSynced.includes('ai-notify codex'))
  assert.equal(codexSynced.match(/ai-notify codex/g).length, 1)

  const geminiSynced = fs.readFileSync(geminiFile, 'utf8')
  assert.ok(geminiSynced.includes('Different wording keep me.'))
  assert.ok(geminiSynced.includes('ai-notify agy'))

  // Update via CLI `set --file` and verify backups are NOT overwritten
  const newRulesPath = path.join(home, 'new-rules.md')
  fs.writeFileSync(newRulesPath, '## Notifications\nUpdated for {{cli}}!\n', 'utf8')
  const setOut = JSON.parse(
    execFileSync('node', [RULES_CLI, 'set', '--file', newRulesPath], {
      env: { ...process.env, HOME: home },
      encoding: 'utf8',
    }),
  )
  assert.equal(setOut.ok, true)
  assert.equal(fs.readFileSync(`${codexFile}.bak-ai-link`, 'utf8'), origCodex)
  const codexUpdated = fs.readFileSync(codexFile, 'utf8')
  assert.ok(codexUpdated.includes('Updated for codex!'))
  assert.ok(codexUpdated.includes('# Header for codex'))
  assert.ok(codexUpdated.includes('# Footer for codex'))
  assert.equal(codexUpdated.includes('When finished run:'), false)
})
