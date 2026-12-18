# AI Link Windows (`ai-win`) Implementation Plan

## 1. Recommended Stack & Terminal Multiplexer
- **App Stack: Tauri v2 (Rust backend) + React / TypeScript + HTML5 Canvas2D UI.**
  - *Why over Electron / WinUI 3:* Web UI (React + Canvas2D) can be shared directly with a future web/phone view (`ai-remote` web client), whereas WinUI 3 is Windows-only. Tauri v2 produces a ~10–15 MB installer using Windows WebView2 and low idle RAM (critical when running 4–12 AI CLI sessions), vs Electron's ~150+ MB Chromium bundle.
  - *CI from Mac:* GitHub Actions `windows-latest` builds `.msi`/NSIS `.exe` natively with Rust + Node + WebView2, verifiable from macOS without a local Windows PC.
- **Tmux Replacement on Windows: `psmux` (`winget install psmux`, installs `tmux.exe` shim).**
  - *Why over Windows Terminal (`wt` / `win:<pid>`) or raw ConPTY:* `win:<pid>` (`SendKeys` in `link-bridge/proc.mjs`) steals foreground focus and cannot target individual tabs/panes or scrape screen state. Raw ConPTY requires re-implementing a multiplexer. `psmux` speaks `tmux` (`send-keys -l`, `capture-pane -p`, `list-panes`, `split-window`, `respawn-pane`), enabling background typing and state parsing.

## 2. Current Windows Baseline (`link-bridge`)
- **Existing PowerShell scripts (all marked untested on real Windows):**
  - `windows-setup.ps1`: installs `psmux`, Node LTS, Git via `winget`; clones repo; registers `link` MCP; joins `lan.mjs`; adds firewall rules (UDP 47811, TCP 47812); runs `tmux-open.ps1`.
  - `tmux-open.ps1`: opens `psmux` session with Radar sidebar + 1–8 AI panes; resolves `LINK_PANE` via `tmux display-message` when `TMUX_PANE` is unset.
  - `link-grid.ps1`, `agy-worker.ps1`, `claude-worker.ps1`, `codex-worker.ps1`, `codex-agent.ps1`: open standalone `wt` PowerShell windows (`win:<pid>`).
- **Node.js `link-bridge` Windows-safety audit:**
  - *Safe:* `proc.mjs` (`Get-CimInstance Win32_Process`, `windowPid`, `winFocus`, `winType` via `SendKeys`), `server.mjs` (`win:` delivery), `radar.mjs` (`WIN` flag), `picker.mjs` / `model.mjs` (`win32` guards).
  - *Unsafe / macOS-only:* `office.mjs` (`shQuote`, `zsh`-style inline env, `$(cat ...)`), `team.mjs` (`ps -axo`, `sysctl vm.swapusage`, `tmux-radar.sh`), `accounts.mjs` (`zsh -ic`), `notify.mjs` (`process.platform !== 'darwin'` early-return, `osascript`, `process.env.HOME`).

## 3. Feature Mapping: `ai-mac/Sources` → `ai-win`
| Mac Source (`AILinkMacCore` / `AILinkMacApp`) | Windows Module (`ai-win`) | Notes / Key Behaviors |
|---|---|---|
| `Models.swift` | `src/types/models.ts` | Crew, UsageAccount, RoomInfo, OfficeRoom/Worker, BossProject/Task, TeamPreset, DeskStats |
| `Parsers.swift` | `src/core/parsers.ts`, `src-tauri/src/parsers.rs` | Pane/crew state, vitals, usage limits, room log, worker chat, boss office, prompts |
| `LinkMonitor.swift` | `src-tauri/src/monitor.rs`, `src/state/monitorStore.ts` | Watch `~/.ai-link`, poll `psmux`/processes, standalone workers, boss/team/desk state |
| `ANSI.swift` | `src/core/ansi.ts` | ANSI SGR parser for pane/chat rendering |
| `AILinkMacApp.swift`, `MenuBarView.swift` | `src-tauri/src/main.rs`, `tray.rs`, `src/App.tsx`, `TrayPopover.tsx` | Single-instance window, system tray icon/menu, Windows toast notifications |
| `AppSettingsView.swift`, `FolderPicker.swift` | `src/views/AppSettingsView.tsx`, `src-tauri/src/commands.rs` | Notification providers, sounds, 2D/angled toggle, native folder dialog |
| `Sfx.swift`, `Sounds/*.caf` | `src/core/sfx.ts`, `public/sounds/*.wav` | Web Audio API playback; convert 11 `.caf` files to `.wav` |
| `LiveTimeline.swift` | `src/hooks/useAnimationFrame.ts` | Focus/visibility-aware animation throttling |
| `BuildingView.swift`, `FloorSettingsView.swift` | `src/views/BuildingView.tsx`, `src/views/FloorSettingsView.tsx` | HQ cross-section (Boss, Meeting/Server, Studios, Lobby/HR), hire limit, departments |
| `OfficeView.swift`, `WalkAround.swift` | `src/views/OfficeView.tsx`, `src/canvas/walkAround.ts` | Studio floor, hire form, chat drawer, slash commands, collision/walking/strolls |
| `Iso.swift`, `IsoStages.swift` | `src/canvas/iso.ts`, `src/canvas/isoStages.ts` | 2.5D projection math, painter's algorithm, room dioramas |
| `PixelTheme.swift`, `PixelSprites.swift`, `Decor.swift`, `Mascot.swift`, `RichText.swift` | `src/theme/pixelTheme.ts`, `src/canvas/sprites.ts`, `decor.ts`, `mascot.ts`, `src/components/RichText.tsx` | Daytime Pixel HQ palette, bot sprites, props, robot-cat mascot, Markdown renderer |
| `BossOfficeView.swift`, `BossRoomView.swift`, `BossTeamView.swift`, `BossWatchView.swift` | `src/views/BossOfficeView.tsx`, `src/canvas/bossRoom.ts`, `src/components/BossTeamSheet.tsx`, `BossWatchView.tsx` | Boss project kickoff, hire limit enforcement, pixel room, team/watch views |
| `TmuxTeamFloorView.swift`, `TeamSetupView.swift` | `src/views/TmuxTeamFloorView.tsx`, `src/views/TeamSetupView.tsx` | Live `psmux` team floor, preset team builder, model/CLI routing |
| `CrewAndAccountsViews.swift` | `src/views/CrewView.tsx`, `src/views/AccountsView.tsx` | Lobby directory, HR usage bars, account creator/switcher |
| `RoomAndVitalsViews.swift` | `src/views/RoomView.tsx`, `src/views/VitalsView.tsx` | Meeting Room chat/verdict, Server Room (CPU/RAM/disk/LAN relay) |

## 4. Backend Changes Needed in `link-bridge`
1. **Cross-platform command spawning (`office.mjs`, `team.mjs`, `accounts.mjs`):** Replace `shQuote` + `zsh -ic` + `$(cat file)` with `process.platform === 'win32'` PowerShell/Node `execFile` using `env` objects and direct file reads (no POSIX subshells).
2. **Windows process & system metrics (`team.mjs`):** Replace `ps -axo` and `sysctl vm.swapusage` with `os.totalmem()` / `os.freemem()` and `proc.mjs` (`Get-CimInstance Win32_Process`); replace `tmux-radar.sh` with `node radar.mjs`.
3. **Notifications & home path (`notify.mjs`, `accounts.mjs`):** Replace `process.env.HOME` with `os.homedir()`. Add Windows Toast path (WinRT/PowerShell or emit event file for `ai-win` Tauri tray) instead of returning `null` when `platform !== 'darwin'`.
4. **`psmux` compatibility (`server.mjs`, `office.mjs`, `radar.mjs`):** Resolve `psmux`/`tmux.exe` path, fall back to `LINK_PANE` when `TMUX_PANE` is unset, and verify `send-keys -l --` / `@link_name` behavior.

## 5. Task Split (5 Tasks, Disjoint Ownership, `windows-latest` CI)
1. **Task 1 — Scaffold `ai-win` + CI + Audio Assets (Size M)**
   - *Own:* `ai-win/package.json`, `ai-win/src-tauri/**` (base config/main), `ai-win/src/App.tsx`, `ai-win/public/sounds/*.wav`, `.github/workflows/ai-win-ci.yml`.
   - *Done when:* `gh workflow run ai-win-ci.yml` passes `npm run build` + `cargo check --manifest-path ai-win/src-tauri/Cargo.toml` on `windows-latest`.
2. **Task 2 — `link-bridge` Windows Parity (Size M)**
   - *Own:* `link-bridge/office.mjs`, `link-bridge/team.mjs`, `link-bridge/notify.mjs`, `link-bridge/accounts.mjs`, `link-bridge/proc.mjs`.
   - *Done when:* `node --test link-bridge/test.mjs` passes on macOS and `windows-latest` CI.
3. **Task 3 — Core Models, Parsers, Rust Monitor & Tray/Notifications (Size L)**
   - *Own:* `ai-win/src/types/models.ts`, `ai-win/src/core/parsers.ts`, `ai-win/src/core/ansi.ts`, `ai-win/src/state/monitorStore.ts`, `ai-win/src-tauri/src/monitor.rs`, `ai-win/src-tauri/src/tray.rs`, `ai-win/src-tauri/src/commands.rs`.
   - *Done when:* `npm test --prefix ai-win` (parser/store tests) and `cargo test --manifest-path ai-win/src-tauri/Cargo.toml` exit 0.
4. **Task 4 — Pixel/2.5D Canvas Engine, HQ Building & Studios (Size L)**
   - *Own:* `ai-win/src/theme/**`, `ai-win/src/canvas/**`, `ai-win/src/hooks/useAnimationFrame.ts`, `ai-win/src/views/BuildingView.tsx`, `ai-win/src/views/OfficeView.tsx`, `ai-win/src/views/FloorSettingsView.tsx`.
   - *Done when:* `npm run build --prefix ai-win` and `npm test --prefix ai-win` (iso/walkAround geometry tests) exit 0.
5. **Task 5 — Boss, Team, Crew/HR, Room/Vitals, Settings & Packaging (Size L)**
   - *Own:* `ai-win/src/views/Boss*.tsx`, `ai-win/src/views/Team*.tsx`, `ai-win/src/views/CrewView.tsx`, `ai-win/src/views/AccountsView.tsx`, `ai-win/src/views/RoomView.tsx`, `ai-win/src/views/VitalsView.tsx`, `ai-win/src/views/AppSettingsView.tsx`, `ai-win/src/components/**`, `ai-win/src/core/sfx.ts`.
   - *Done when:* `windows-latest` CI `npx tauri build` exits 0 and uploads `.msi`/`.exe` artifact.

## 6. Risks
- **`psmux` vs `tmux` differences:** `TMUX_PANE` may be unset, `@link_name` user options or `send-keys -l --` quoting may differ—must smoke-test `psmux` in `windows-latest` CI early.
- **Windows Security / Firewall:** Unsigned `.exe` triggers SmartScreen; `lan.mjs` (UDP 47811 / TCP 47812) needs Private-network firewall rules.
- **Untested `.ps1` scripts:** All existing `link-bridge/*.ps1` scripts have never run on real Windows; setup/launch flows need live verification.
- **`.caf` Audio Assets:** Core Audio `.caf` files in `ai-mac` do not play in WebView2; must convert to `.wav` in Task 1.
