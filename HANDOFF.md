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
- Done + pushed (`9c9a562`): multi-session `team.mjs list --all`, LinkOffice live `TmuxWorkspaceView` + size-sync/controls, iPhone separated tmux session floors + session rename, Radar rename, atomic writes in `link-bridge`, iPhone Night palette.
- Done: neither side pane opens by itself any more (`/link` = Sessions, `/usage-bar` = Usage). Background music code on Mac + iPhone; `bgm.caf` itself is NOT in git until its source/licence is in `Sounds/CREDITS.md` (the apps stay silent without it). Also account subscription plan badges (`Pro`, `Free`, `AI Pro`, `Starter`) across Radar/bridge/Mac/iPhone, Radar `rename` client-target fix.
- Done: tmux extras (`ai-link.conf` = bar, ≡, menus, titles; `ai` → `ai.mjs` → `screens.mjs` = pop-ups, drawn by `tui.mjs`; `fleet.mjs` = finding AIs, reading their questions, typing safely; `nap.mjs`, `savepoint.mjs`, `history.mjs`, `wrapped.mjs`, `themes.mjs`; `keeper.mjs` = what Radar's leader does for them). No program of their own. Guide: TMUX.md §6. Tests: `node --test link-bridge/test-extras.mjs`.
- Know: tmux fills in `#{…}` of a pop-up's command only when it comes from a menu; for a direct click use `run-shell -C`. Never `switch-client` to another session, use `jump()`. Everything that types into an AI goes through `typeInto()` in `fleet.mjs`.
- Know: a Codex started without `-c` options runs on Codex's shared background server, which holds the chat file; its chat is found by the text on its screen (`chatOnScreen`) and must be opened through that server again (`shared`), or Codex says "open in another app". A few seconds after its start Codex can put "Update available · 1. Update now" over the input box: never send Enter or 1 there.
- Done: Radar load. One leader (`~/.ai-link/radar-leader.json`) does agy usage (every 5 min), relay/LAN healing and rings; the others read its cache; one tmux capture call for all panes; Radars in detached sessions scan every 15 s. Measured 23% -> 11% (leader) and 4% (others) of a core, helpers included.
- Done: rename is answered by tmux itself (Radar's rename button, double-click on the bottom-left session name, double-click on a pane name); through Radar it took 6-14 s on a busy Mac.
- Fixed: `link_assign` staying unsent in a Codex pane that is still starting. Known bug: agy-2 fails every task with INVALID_ARGUMENT (a connected MCP tool with `ops`/`blocks` arrays lacking `items`, probably 21st `create`).
- Not ai-link code, needs the user: every AI starts its own Blender, Chrome and Roblox MCP servers (~94 processes on 2026-12-22).
- Done: pane border = name + pane code, coloured by AI; double-click it or `/rename` in Claude to rename the pane. A running Radar keeps old code: `tmux respawn-pane -k` it after editing radar.mjs.
- Done: tab names have a dot per AI (🟠 Claude 🟢 Codex 🔵 agy); outside tmux `ai-tab-title.py`, wired in this Mac's `~/.zshrc`, `statusline-context.py` and agy settings (backups in `~/.ai-link/backup-tab-titles`).
- Done: Terminal tab/window title = tmux session name only (`set-titles` in tmux-radar.sh/install.sh, `terminal-simple-title.sh` makes a `<profile> Simple` Terminal profile). This Mac uses `Clear Dark Simple`; `Clear Dark` is untouched.
- Fixed: long `link_assign` tasks reaching agy cut off (they are pasted now, not typed key by key).
- Active tmux session renamed `25` → `ai-link`. Workers: `agy-1` (`%293`, agy 4), `agy-2` (`%292`, agy 4, window `ai-link:25`), `codex-runner` (`%114`, command runner), `codex-2` (`%439`).
- Checks: Mac `bash ai-mac/Scripts/build-app.sh` = Build complete + installed; `node --test --test-name-pattern="subscription plan|rename-session" link-bridge/test.mjs` = pass; iPhone simulator-SDK build OK.
- Not verified: anything on the phone (new build never installed), live two-Mac relay run, relay `worker.mjs` deploy for `rename-session`.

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
