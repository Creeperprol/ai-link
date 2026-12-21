# LinkOffice handoff (read first)

Project: ~/.claude/mods/ai-link  | git: github.com/Creeperprol/ai-link (main, in sync)
Parts: Mac app `ai-mac` (LinkOffice), iPhone `ai-remote/AILinkRemote` (LinkOffice Remote), relay `ai-remote/cloud/worker.mjs` (deployed, multi-machine), link tools `link-bridge`, hooks `hooks/register.tsx`, skill `skills/multi-window`.
Contract: `ai-mac/CONTRACT.md` (§27 chat commands, §28 multi-machine). Audits: AUDIT-MAC.md, AUDIT-IPHONE.md.

## Rules from the user
- Tmux only for workers; never headless AI; summon exactly the number asked.
- Verify every worker report yourself (re-run builds/tests). Host answers in few words; while workers run reply ".".
- Host reads code and fixes bugs; workers do feature work. Codex gets small (S) tasks only.
- Never boot the iOS Simulator. Deploy only when the user asks. Never print the relay key (`~/.ai-link/cloud.json`).
- App is the front end, tmux is a hidden backend. No terminal emulator in the app, no new app.

## State
- Done + pushed: rename LinkOffice, Night mode, tmux panes merged into Studio floor with departments, chat slash/`!` commands, gemini-web bridge (selectors for reply/send/stop still broken), multi-machine relay + iPhone machine picker, agy account fixes (ai-account lock, unified token file, no switch on `new`).
- Checks: Mac `bash ai-mac/Scripts/build-app.sh` = 62 tests pass; `cd link-bridge && node test.mjs` = 76 pass; iPhone simulator-SDK build OK.
- Not verified: anything on the phone (new build never installed), live two-Mac relay run, gemini-web live reply.

## Open work (pick by priority)
1. Install new iPhone build when phone is reachable (needs "install" from user).
2. iPhone Night palette: soften like the Mac (bg 0x1C1630, surface 0x2B2245, border 0x0B0814).
3. Audit bugs not fixed: rooms `prefix(3)` data loss, non-atomic inbox/json writes (listen/hosts/radar/cloud-agent), MainActor file IO every 2 s, hardcoded PATH in 5 places, API key in UserDefaults, relay input validation (/api/nudge, /api/spawn), ailink://pair confirm.
4. team.mjs still switches agy accounts without the lock.
5. Company-feel rooms (Reception, Boardroom, Payroll/HR, CEO Office) not approved yet.
6. Windows app: `ai-win/PLAN.md`, wait for user "go".
7. Header polish: "HIRE" and "6 WORKERS" wrap; name tags overlap on crowded floors.

## agy accounts
Keychain holds ONE live agy login. `agy N` switches it. Account 3/main are at the Gemini weekly limit until Dec 24; account 2 ~85% weekly. Account 4 is empty (needs user sign-in). Never switch accounts while agy panes run.
