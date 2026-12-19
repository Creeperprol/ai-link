# CONTRACT: Daytime Pixel HQ redesign (2026-12-17)

Read DESIGN.md (look) and PRODUCT.md (purpose) first. Root: `~/.claude/mods/ai-link/ai-mac`.
Check command for both workers: `swift build 2>&1 | tail -3 && swift test 2>&1 | grep Executed | tail -1`.

## 1. Ownership (one owner per file)
- **agy-core** owns: `Sources/AILinkMacCore/Models.swift`, `Sources/AILinkMacCore/LinkMonitor.swift`, `Tests/AILinkMacCoreTests/CoreTests.swift`, `Sources/AILinkMacApp/PixelTheme.swift`, `Sources/AILinkMacApp/PixelSprites.swift`, NEW `Sources/AILinkMacApp/FolderPicker.swift`.
- **agy-ui** owns: `Sources/AILinkMacApp/AILinkMacApp.swift`, `OfficeView.swift`, `CrewAndAccountsViews.swift`, `RoomAndVitalsViews.swift`, `MenuBarView.swift`, NEW `Sources/AILinkMacApp/BuildingView.swift`.
- Nobody touches `Parsers.swift`, `Package.swift`, `Scripts/`, `*.md` (host only).

## 2. Core API (agy-core implements exactly; agy-ui codes against it)
```swift
// Models.swift
public struct OfficeRoom: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var name: String          // e.g. "Studio A", max 14 chars shown
    public var folder: String        // absolute path; "" = none
    public var colorIndex: Int       // 0..5, picks PixelTheme.projectRoomColors[i % 6]
    public init(id: String = UUID().uuidString, name: String, folder: String = "", colorIndex: Int = 0)
}
// OfficeWorker gains: public var roomId: String?   (decode must tolerate it missing: old office-workers.json)

// LinkMonitor.swift (all @MainActor, published)
@Published public var officeRooms: [OfficeRoom]          // persisted ~/.ai-link/office-rooms.json; if file missing, seed one room "Studio A" with folder = home
@Published public var selectedRoomId: String?
@Published public var recentFolders: [String]            // persisted ~/.ai-link/recent-folders.json, newest first, max 8, existing dirs only, no duplicates
public func addOfficeRoom(name: String, folder: String) -> OfficeRoom   // max 3 rooms; returns the new or last room
public func renameOfficeRoom(_ id: String, to name: String)
public func setRoomFolder(_ id: String, folder: String)  // also noteFolderUsed
public func removeOfficeRoom(_ id: String)               // its workers move to the first remaining room; refuse to remove the last room (flashMessage)
public func workers(inRoom id: String) -> [OfficeWorker] // roomId == id, or roomId nil and id == officeRooms.first?.id
public func noteFolderUsed(_ path: String)               // push to recentFolders + save
public func hireOfficeWorker(name: String, cli: String, workingDir: String, role: String = "Engineer", department: String = "ENG", roomId: String? = nil)  // keeps old call sites compiling; calls noteFolderUsed
public func openAccount(cli: String, account: String, inNewWindow: Bool, folder: String? = nil)        // tmux -c uses folder when it is an existing dir, else home; calls noteFolderUsed
public func createAndOpenAccount(cli: String, name: String, inNewWindow: Bool, folder: String? = nil) -> String?
```
Tests (CoreTests.swift): OfficeRoom JSON round-trip; OfficeWorker decodes old JSON without roomId; recent-folder rule (dedupe, newest first, cap 8) via a `nonisolated static func mergeRecent(_ list: [String], adding: String, cap: Int = 8) -> [String]` on LinkMonitor (public so it can be tested; skip the exists-on-disk check inside it).

## 3. FolderPicker (agy-core, `FolderPicker.swift`, SwiftUI, imports AppKit)
```swift
public struct FolderPicker: View {
    public init(title: String, folder: Binding<String>, recent: [String], onPicked: @escaping (String) -> Void = { _ in })
}
```
- Shows: title label (11 mono bold), current folder as a chip (folder pixel icon + last path component in 12 bold, full path below in 10 muted, middle-truncated), a `CHOOSE…` PixelButton that opens `NSOpenPanel` (directories only, single, `directoryURL` = current folder), and up to 5 recent folders as clickable pixel chips (last component). Picking sets the binding and calls `onPicked`.
- Empty folder: chip says `NO FOLDER` in muted.
- Also add `PixelIcon.Kind.folder` (8x8) in PixelTheme.swift.

## 4. Theme (agy-core, PixelTheme.swift + PixelSprites.swift)
- Same public names, new values from DESIGN.md "Colour". Add the new room/world colours as `public static let`, plus `public static let projectRoomColors: [Color]` (6 light carpet colours, first = roomProject).
- PixelCard/PixelButton/PixelBadge/PixelBar restyled per DESIGN.md "Components". Keep their init signatures.
- Sprites: brighter, ink 1px outline, keep the 4 kinds + 3 states and the same view API.

## 5. UI (agy-ui)
- `BuildingView.swift`: `struct BuildingView: View { @ObservedObject var monitor: LinkMonitor; @Binding var place: BuildingPlace }` with `enum BuildingPlace: Hashable { case lobby, hr, meeting, server, project(String) }` (defined in this file). Draw per DESIGN.md "World" with SwiftUI shapes + Canvas, crisp, 232pt wide. `+ ROOM` cell calls `monitor.addOfficeRoom(name: "Studio \(letter)", folder: home)` and selects it.
- `AILinkMacApp.swift`: replace the tab bar with `HStack(spacing: 0) { BuildingView; Divider-ink 2px; room view }`. lobby → CrewView-style live tmux crew list (existing view), hr → AccountsView, meeting → RoomView, server → VitalsView, project(id) → OfficeView for that room. Light colour scheme, `.defaultSize(width: 980, height: 680)`, `minWidth: 820, minHeight: 560`. Menu bar label unchanged in function.
- Room header strip (shared, in AILinkMacApp.swift or BuildingView.swift): wall colour fill, door sign, room title; project rooms add `FolderPicker` for the room folder (calls `setRoomFolder`) and a rename field on double-click.
- `OfficeView.swift`: add `roomId: String` param; floor shows `monitor.workers(inRoom:)` only; hire form uses `FolderPicker` (default = room folder) and passes `roomId`; recolour floor per DESIGN.md (wood floor, sunny windows, carpet = room colour). Keep chat drawer + slash commands working.
- `CrewAndAccountsViews.swift`: account rows get a folder chip that opens a FolderPicker popover; PANE/WIN pass `folder:`. New-account form gets a FolderPicker too.
- `RoomAndVitalsViews.swift`, `MenuBarView.swift`: recolour only (inherit theme; remove hard-coded dark hex).
- No hard-coded dark colours left in agy-ui files: `grep -n 'Color(hex: 0x1[0-9A-F]' Sources/AILinkMacApp/*.swift` should print nothing (except PixelTheme world colours).

## 6. Order
agy-core first lands §2 signatures as compiling stubs within its first edit pass, so agy-ui can build against them. Both workers: never edit the other's files; if you need an API not listed, report it instead.

## 7. Standalone app (2026-12-17, user choice: "Fully standalone app")
The app never touches tmux or Terminal. No `tmux` and no `activateTerminalApp`/osascript to Terminal anywhere in Sources after this round:
`grep -rn '"tmux"\|activateTerminalApp\|Terminal' Sources/` prints nothing.

### Core (agy-core: Models.swift, LinkMonitor.swift, CoreTests.swift)
- Remove: `crew` scanning (tmux capture), `selectWorker`, `sendMessage(_:to: CrewMember)`, `loadWorkerChat`, `focusPane`, `approvePane`, `jumpToRoom`, `openAccount`, `createAndOpenAccount`, `activateTerminalApp`. Keep `CrewMember`/`CrewState` types (CrewState is used by office workers). `crew` may stay as an always-empty published array ONLY until agy-ui drops its uses; final state: removed.
- `OfficeWorker` gains `public var account: String` (default "main"; tolerant decode when missing).
- `hireOfficeWorker(..., account: String = "main", roomId: String? = nil)`.
- `runStandaloneWorker` uses the account: claude non-main → env `CLAUDE_CONFIG_DIR=~/.ai-accounts/claude/<account>`; codex non-main → env `CODEX_HOME=~/.ai-accounts/codex/<account>`; agy → only "main" supported (non-main: reply "agy accounts other than main are not supported yet", state .waiting). Also fix: read stdout and stderr concurrently (no pipe deadlock) and add a 15-minute timeout that terminates the process and replies "Timed out after 15 min".
- New: `public func createAccount(cli: String, name: String) -> String?` (creates the dir for claude/codex, validates, no launch; returns error text or nil). Keep `removeAccount`, `accounts`, `suggestedNextAccount`.
- New: `public var allWorkers: [OfficeWorker] { officeWorkers }` sorted waiting first, then working, then idle (for Lobby + menu bar).
- `room`/RoomInfo from `~/.ai-link/rooms` (tmux rooms) is no longer shown: MEETING uses only the app room functions already in LinkMonitor (`startAppRoom`, `sayInAppRoom`, `pauseAppRoom`, `resumeAppRoom`, `endAppRoomAndWriteMinutes`) and its published app-room state.

### UI (agy-ui: AILinkMacApp, BuildingView, OfficeView, CrewAndAccountsViews, RoomAndVitalsViews, MenuBarView)
- LOBBY = reception: a directory of every office worker in every room (name, CLI sprite, room name, account, state, last message preview). Click → `place = .project(roomId)` and `selectOfficeWorker`.
- HR = accounts: per account show usage bars; buttons become `HIRE HERE` (opens a hire form prefilled with that CLI + account + room folder picker + room choice). `+ NEW ACCOUNT` calls `createAccount` (no launch). Remove PANE/WIN buttons and the folder chip that launched tmux.
- MEETING: app-room UI only (start with topic + pick office workers, live transcript, say, pause/resume, end → minutes). Remove `JUMP TO ROOM`.
- Hire form (OfficeView): add account picker (accounts for the chosen CLI from `monitor.accounts`, default "main").
- Menu bar: list `allWorkers` (up to 6) with state; click opens the main window on that worker. No tmux approve.
- Building occupant dots: LOBBY shows a dot per worker who is waiting; no tmux crew anywhere.

## 8. Add + rename accounts (2026-12-17)
Rename is a display name only (the folder under ~/.ai-accounts and agy keychain names never change, so sessions and logins keep working).
- Core (agy-core, LinkMonitor.swift + Models.swift + CoreTests.swift):
  - `UsageAccount` gains `public var displayName: String` (= account name when no nickname).
  - Nicknames persisted in `~/.ai-link/account-names.json` as `{"claude:work": "Work Max", ...}`.
  - `public func renameAccount(cli: String, account: String, to name: String) -> String?` (trim, 1-24 chars, any letters incl. Thai/emoji, unique per CLI; empty = reset to the real name; returns error text or nil; reloads accounts).
  - `createAccount(cli:name:)` already exists: make sure agy is allowed too (it records the name in account-names.json style list `~/.ai-link/agy-accounts.json` so it shows in HR even before the first login), and the new account appears in `accounts` right away (refresh).
  - Tests: nickname round-trip; validation (empty resets, 25 chars rejected, duplicate rejected).
- UI (agy-ui, CrewAndAccountsViews.swift + OfficeView.swift hire account picker):
  - HR: a visible `+ ADD ACCOUNT` button per CLI group (opens the inline creator with that CLI preselected and the suggested name).
  - Each account row: show `displayName` big, real name small muted when different; a pencil `RENAME` button (and double-click on the name) turns the name into an inline TextField; Enter/✓ saves via renameAccount, Esc/× cancels, errors inline in crimson.
  - Hire form account picker and Lobby use `displayName`.

## 9. Boss office (2026-12-17, user choices: Full auto, boss AI picked when hiring, Mac + iPhone)
Real-company loop (kickoff → delegate → work → review → report), as in ChatDev's CEO/CTO chat chain.

### 9.1 Models (agy-core, Models.swift)
- `OfficeWorker.isBoss: Bool` (default false; decoding a file without it = false).
- `public enum BossTaskStatus: String, Codable, Sendable { case todo, doing, review, done, failed }`
- `public struct BossTask: Identifiable, Codable, Equatable, Sendable { id: String; title: String; detail: String; dept: String; cli: String; assigneeId: String?; status: BossTaskStatus; result: String; reviewNote: String; tries: Int }`
- `public enum BossProjectStatus: String, Codable, Sendable { case planning, working, reviewing, done, failed }`
- `public struct BossProject: Identifiable, Codable, Equatable, Sendable { id: String; goal: String; roomId: String?; bossId: String; status: BossProjectStatus; brief: String; tasks: [BossTask]; log: [String]; report: String; createdAt: Date; updatedAt: Date }`
- Saved to `~/.ai-link/boss-projects.json` (array, newest first, keep 20). Dates encode as ISO8601.

### 9.2 Parsers (agy-core)
- `Parsers.bossPlanPrompt(goal:, folder:, team: [OfficeWorker]) -> String` asks for ONLY JSON:
  `{"brief":"…","tasks":[{"title":"…","detail":"…","dept":"ENG|DESIGN|QA|OPS|RESEARCH","cli":"claude|codex|agy"}]}` (1–6 tasks).
- `Parsers.parseBossPlan(_ reply: String) -> (brief: String, tasks: [BossTask])?` — takes the first {...} JSON (fenced or not), clamps to 6 tasks, unknown cli → "" (= boss's cli).
- `Parsers.bossReviewPrompt(project:) -> String` asks for ONLY JSON `{"reviews":[{"id":"<task id>","ok":true,"note":"…"}],"report":"…"}`.
- `Parsers.parseBossReview(_ reply: String) -> (reviews: [(id: String, ok: Bool, note: String)], report: String)?`

### 9.3 LinkMonitor (agy-core)
- `@Published public var bossProjects: [BossProject]`
- `public func hireBoss(name:, cli:, account:, roomId:)` = hireOfficeWorker with role "Boss", department "BOSS", isBoss true.
- `public var bosses: [OfficeWorker]` (isBoss).
- `public func startBossProject(goal: String, bossId: String? = nil, roomId: String? = nil)` — FULL AUTO, no approval:
  1 planning: run the boss (runStandaloneWorker, its own session/account/folder = room folder or boss folder) with bossPlanPrompt; append prompt+reply to the boss chat; parse; on parse failure status failed + log.
  2 working: per task pick an idle non-boss worker in the room with same cli (cli "" = boss cli) not already assigned in this project, else hire one (name via Parsers.suggestWorkerName, role from dept, account = boss's account if same cli else "main", same room). Send each task as a chat message (task title + detail + "Reply with what you did."). Max 3 at once. Task status doing → review with result = reply.
  3 reviewing: bossReviewPrompt with all results; ok → done; not ok and tries < 2 → send note back to the same worker, re-review once; else failed.
  4 done: project.report = boss report; also appended to boss chat; flashMessage "Boss: <goal> done".
  Every step appends a short line to project.log and saves. Workers' state shows working while busy.
- `public func cancelBossProject(_ id: String)` → status failed, log "cancelled", stops scheduling new tasks.
- Phone inbox: every refresh, read & delete `~/.ai-link/boss-inbox/*.json` (`{"goal":"…","roomId":"…?","bossId":"…?"}`) → startBossProject. No boss hired → log a failed project "hire a boss first".
- Tests must never run real CLIs: make the runner injectable (`var bossRunner: ((cli, account, prompt, dir, sessionId) async -> (ok, sessionId, reply))?` defaulting to runStandaloneWorker).

### 9.4 Mac UI (agy-ui)
- Building gets a top floor "BOSS OFFICE" (above all floors) – gold/purple pixel room with a big desk; bosses sit there.
- Hire form: a "Boss" toggle (CLI + account + model pickers stay; picked when hiring).
- Boss office panel: goal text field + "GIVE GOAL" button (room picker = target room), list of projects; each project shows status chip, brief, a 4-column board TO DO / DOING / REVIEW / DONE (failed = red card) with assignee sprite + name, the log, the final report, CANCEL button while running.
- Workers working on a boss task show a small "📋 <task title>" tag.

### 9.5 Phone + relay (codex-1)
- cloud-agent.mjs: `bossSummary(file)` → last 5 projects `{id, goal, status, brief, report, tasks:[{title,status,assignee}] , log: last 8}`; add `boss: bossSummary()` to the status POST. `handle`: cmd.kind==='boss' && action==='goal' → write `~/.ai-link/boss-inbox/<ts>.json` with {goal, roomId?}.
- ai-remote/cloud/worker.mjs: `POST /api/boss {action:"goal", goal, roomId?}` → queued cmd `{kind:"boss", action:"goal", …}` (same auth + queue as /api/room); status passes `boss` through.
- iPhone: `Models.swift` decode `boss` (optional, default []), `AILinkClient.sendBossGoal(_ goal:)`, new `BossView.swift` (Pixel HQ style: goal field + SEND, project cards with board columns and report), reachable from BuildingHomeView as a top floor "BOSS".

## 10. Departments + easier bosses (2026-12-17)
User: "give goal fails, can't select boss; no department in studio; rooms with departments, assign employee to department".

### 10.1 Core (agy-core: Models.swift, LinkMonitor.swift, CoreTests.swift)
- `public enum OfficeDepartments { public static let all: [String] = ["ENG", "DESIGN", "QA", "OPS", "RESEARCH"] ; public static func label(_ d: String) -> String /* "Engineering","Design","QA / Testing","Ops","Research" */ ; public static func colorIndex(_ d: String) -> Int /* 0-4 stable */ }`. Old workers with other department strings are shown as-is; "BOSS" stays for bosses.
- `public func setWorkerDepartment(_ workerId: String, department: String)` — uppercases; picks a free desk index inside that department in the same room; saves.
- `public func makeBoss(_ workerId: String, _ on: Bool)` — toggles isBoss (role "Boss"/dept "BOSS" when on; back to "Engineer"/"ENG" when off); saves.
- `hireBoss(...)` unchanged; `hireOfficeWorker` gains `department` usage already present.
- `public func workers(inRoom:department:) -> [OfficeWorker]`.
- Boss loop: for each task pick an idle non-boss worker in the room whose department == task.dept (cli match preferred, else any cli in that dept); else hire into task.dept.
- `startBossProject` with no boss: instead of failing silently, if exactly zero bosses → `flashMessage = "Hire a boss first (Boss Office → HIRE BOSS)"` and return without creating a failed project.

### 10.2 Boss office (agy-ui: BossOfficeView.swift only)
- Bosses card: a "HIRE BOSS" button right there (inline mini form: name prefilled via Parsers.suggestWorkerName, CLI picker, account picker from monitor.accounts for that cli, room picker) → monitor.hireBoss.
- "MAKE BOSS" list: existing non-boss workers with a small button → monitor.makeBoss(id, true); each boss chip has "×" to demote.
- GIVE GOAL button disabled with a hint when no boss; boss auto-selected when only one.

### 10.3 Studio floor departments (agy-walk: OfficeView.swift + WalkAround.swift)
- The studio floor is split into department zones (one per department that has workers, plus ENG always; max 5), each a tinted rug area with a pixel sign "ENG", "DESIGN"… (color from OfficeDepartments.colorIndex). Workers sit at desks inside their department zone.
- Assign: drag a worker sprite onto another zone → monitor.setWorkerDepartment; also a department picker (chips) in the worker chat header and in the HIRE form (default ENG).
- Walk collision/talk keeps working with zones.

## 11. Studios from the phone (2026-12-17)
User: "i cant create studio on phone". Phone "studios" were tmux windows; make them the Mac app's office rooms.
- cloud-agent.mjs: status gains `studios: studiosSummary()` = office-rooms.json `[{id,name,folder,colorIndex, workers:[{name,cli,dept,state,isBoss}]}]` (workers from office-workers.json by roomId). Command `{kind:"studio", action:"add", name, folder?}` → write `~/.ai-link/studio-inbox/<ts>.json` `{action:"add",name,folder}`.
- worker.mjs: `POST /api/studio {action:"add", name, folder?}` → enqueue `{kind:"studio",type:"studio",action:"add",name,folder}`; status passes `studios` through.
- Mac core (LinkMonitor): every refresh read+delete `studio-inbox/*.json`; action add → addOfficeRoom(name:, folder: folder or home). Same cap rule as the Mac.
- iPhone: 2F STUDIOS floor shows `status.studios` (name, worker sprites, dept colors); the + cell becomes "+ STUDIO" (name field, optional folder) → AILinkClient.addStudio(name:folder:). Opening a studio lists its workers. The old per-tmux-window sessions move to a "TMUX" list inside SERVER (keep their existing views).

## 12. Send files from the phone (2026-12-17)
- iPhone: "SEND FILE" (Files picker + Photos picker, ≤ 20 MB) from a studio or a session; pick target: a studio (Mac office room → its folder) or a running AI session (file goes to ~/AI Link Inbox and the session gets "[phone file] <path>" typed in), optional note.
- Relay worker.mjs: `POST /api/file/start {name,size,target:{kind:"studio"|"session"|"inbox",id?},note?}` → `{fid}`; `PUT /api/file/<fid>/<n>` raw chunk ≤ 1 MB stored in DO storage key `file:<fid>:<n>`; `POST /api/file/<fid>/done {chunks}` → enqueue `{kind:"file",fid,name,size,chunks,target,note}`. `GET /api/file/<fid>/<n>` (agent only, same auth) returns the chunk; `DELETE /api/file/<fid>` frees it. Files older than 1 h are deleted on the next request.
- cloud-agent.mjs: on kind "file": download chunks in order, write to target folder (studio → office-rooms.json folder; inbox/session → ~/AI Link Inbox), safe filename (no "/" or "..", add " (2)" if exists), size check, then DELETE; for target session type `[phone file] <path> <note>` into that pane. Status gains `files: last 10 {name,size,path,at,ok}`.
- iPhone shows progress per chunk and the received list (from status.files).

## 13. Job system prompts (2026-12-17)
User: "add system prompt so ai know their job".
- `OfficeWorker.jobPrompt: String` (default ""; decodes missing as "") — the user's own job description, editable.
- `Parsers.workerSystemPrompt(worker: OfficeWorker, roomName: String, folder: String, teammates: [OfficeWorker], bossName: String?) -> String` — short (≤ 900 chars), plain: who you are ("You are <name>, <role> in the <dept label> department of the AI Link office, studio <room>."), your job (dept default duties: ENG writes and fixes code; DESIGN UI/visuals/copy; QA tests and reviews, reports bugs with repro; OPS builds, runs commands, deploys only when told; RESEARCH reads, compares, summarises with sources; BOSS plans, delegates, reviews), working folder, teammates (name – role – dept, max 8), who you report to, rules (stay in the folder, keep answers short, say what you verified), then the user's jobPrompt if any.
- runStandaloneWorker gets `systemPrompt: String`: claude → `--append-system-prompt <text>` on every call; codex and agy → prepend "[YOUR JOB]\n<text>\n[/YOUR JOB]\n\n" to the prompt only on the first turn (sessionId == nil). Boss planning/review prompts also get the boss's system prompt.
- `public func setJobPrompt(_ workerId: String, _ text: String)` saves.
- UI: worker chat header gets a "JOB" button → small editor (shows the generated prompt read-only + an editable "Extra instructions" field = jobPrompt). Hire form gets an optional "Job" field.

## 14. Boss team select screen (2026-12-17)
User: "select screen on boss: limit of workers and worker selection".
- `public struct BossTeamOptions: Codable, Equatable, Sendable { maxWorkers: Int /*1-8, default 3*/; workerIds: [String] /*picked existing workers; empty = any in the room*/; allowHire: Bool /*default true*/; maxParallel: Int /*1-maxWorkers, default min(3,maxWorkers)*/ }` (Models.swift). `BossProject.team: BossTeamOptions` (decode missing = default).
- `startBossProject(goal:bossId:roomId:team: BossTeamOptions = .init())`.
- Loop rules: the boss uses at most `maxWorkers` distinct workers for the project. Pick order per task: picked workers (workerIds) matching dept, then any picked worker, then (if workerIds empty) idle room workers by dept; hire only when allowHire and distinct count < maxWorkers; otherwise queue the task on the least-busy already used worker. Run at most maxParallel tasks at once. bossPlanPrompt tells the boss the team: names/roles/depts of the picked workers and "at most N workers".
- UI (BossOfficeView): GIVE GOAL opens a "TEAM" step (sheet or inline panel) before starting: worker limit stepper 1–8, parallel stepper, toggle "Boss may hire new workers", and a selectable grid of existing workers (sprite + name + dept chip, tap to toggle, SELECT ALL / NONE, grouped by department) — then START. Each project card shows "team 2/3 · picked: Byte, Pip".

## 15. Boss = real AI Link host in tmux (2026-12-17, user chose "Boss = tmux host")
Replaces the hidden in-app runner for boss projects (the app no longer runs the boss or its workers itself).

### 15.1 Files (one per project, written ONLY by office.mjs; the app reads them)
`~/.ai-link/office/projects/<pid>.json` = BossProject JSON shape of 9.1 plus `team` (14), `tmux: {session:"office", window:"boss-<pid6>"}`, `panes: [{pane, name, cli, role, dept, isBoss}]`, `updatedAt` (ms). Dates ISO8601.
`~/.ai-link/office/requests/<pid>.json` = what the app asks for: `{pid, goal, folder, roomId, boss:{name,cli,account,jobPrompt}, team:BossTeamOptions, workers:[{name,cli,account,role,dept,jobPrompt}] /*picked*/, createdAt}`.

### 15.2 office.mjs (codex-1) — link-bridge/office.mjs, CLI + exported functions, tests in test.mjs
- `node office.mjs start <pid>`: read request, create project file (status planning), tmux session "office" (detached; create if missing), new window `boss-<pid6>` running the boss CLI via the same zsh -ic account wrapper as cloud-agent sessionCommand, with env `LINK_NAME=boss-<name>` and the boss brief: claude → `--append-system-prompt` (brief text from a file `~/.ai-link/office/briefs/<pid>-boss.md`), codex/agy → first prompt typed in after the session registers. Then types the kickoff prompt into the boss pane (wait for the peer to register in ~/.ai-link/peers with that pane, up to 60 s).
- Boss brief (generated): you are the Boss (host); call link_host on:true first; goal; folder; team rules (max workers, parallel, may hire, picked workers); how to hire: `node <path>/office.mjs hire <pid> <cli> <account> <name> <dept> [role]` (opens a worker pane in the boss window, tiled, with its own job brief; prints the worker's link name once registered); how to assign: link_assign to that name with a self-contained task; how to update the board: `node office.mjs task <pid> add "<title>" <dept>` → prints task id; `node office.mjs task <pid> <tid> doing|review|done|failed "<note>" [assigneeName]`; `node office.mjs status <pid> planning|working|reviewing|done|failed`; `node office.mjs report <pid> "<text>"`; `node office.mjs log <pid> "<line>"`. Review every report yourself before done. Never use headless/print-mode AI. Picked workers that are already open tmux sessions are assigned by their link names.
- `hire` enforces team.maxWorkers (refuses with a message) and allowHire.
- `node office.mjs stop <pid>`: kill the window, status failed + log "cancelled".
- All writes atomic (tmp + rename).

### 15.3 Mac core (agy-core)
- startBossProject writes the request file and runs `node office.mjs start <pid>` (Process, no Terminal, PATH incl. /opt/homebrew/bin); cancelBossProject runs `stop`. bossProjects = read `~/.ai-link/office/projects/*.json` every refresh (newest first, 20). Keep the old fake-runner path only for tests (or remove it with its tests replaced).
- `public func bossPanePreview(_ pid: String) -> [(name: String, text: String)]` via `tmux capture-pane -p -t <pane> | tail -15` for each pane in the project.
- The boss-inbox (phone goals) also goes through this path.

### 15.4 UI (agy-ui)
- Project card: board as before (from the file), plus a "WATCH" section with live previews of the boss + worker panes (refresh 2 s while open) and a copyable `tmux attach -t office` line. CANCEL → cancelBossProject.

## 16. AIs can see where they are (2026-12-17)
User: "AI got no context of where it is, what it does, no way to see what is in its studio".
- New link MCP tool `link_office` (link-bridge/server.mjs, agy-ui) — any AI calls it, no args (optional `studio`):
  - WHO AM I: matched by env `AI_LINK_WORKER_ID` (office worker id), else by tmux pane in an office project's `panes`, else by LINK_NAME/peer name → name, role, dept, studio, folder, boss, current task(s) from the board, job brief text.
  - MY STUDIO: studio name + folder; departments → workers (name, cli, role, state, current task); the boss project(s) for this studio with the board (todo/doing/review/done with assignee); top-level listing of the studio folder (max 40 entries, dirs marked /) and the 5 most recently changed files (path, size, mtime).
  - THE BUILDING: other studios (name, worker count), Boss Office projects (goal + status).
  - Plain text, ≤ 4000 chars. Sources: ~/.ai-link/office-workers.json, office-rooms.json, office/projects/*.json, peers/*.json.
- `link_peers` adds one line: "Office: call link_office to see your studio, team and tasks."
- Mac core (whoever owns LinkMonitor): runStandaloneWorker sets env `AI_LINK_WORKER_ID=<worker id>` and `LINK_NAME=<worker name>`; office.mjs sets `AI_LINK_WORKER_ID` for panes it opens (boss: "boss:<pid>", workers: "<pid>:<name>").
- Job briefs (13 and 15.2) end with: "First call the link tool link_office to see your studio, team, tasks and files."

## §17 Meeting room setup + Presentation mode (host, 2026-12-17)

Mode ids: meeting, discuss, debate, work, review, **present** (label "Presentation", room sign "PRESENTATION").
Sign text per mode: MEETING, DISCUSSION, AI DEBATE, AI WORK, REVIEW, PRESENTATION.

Core (LinkMonitor.swift / Models.swift, owner agy-core):
- `public struct MeetingSetup: Codable, Equatable { public var mode: String; public var seats: Int; public var presentStyle: String }`
  defaults mode "meeting", seats 4, presentStyle "slides" ("slides" | "talk"). Saved to ~/.ai-link/meeting-setup.json.
- `@Published public var meetingSetup: MeetingSetup` loaded at init.
- `public func setMeetingMode(_ mode: String)`, `public func setMeetingSeats(_ n: Int)` (clamp 2...8), `public func setPresentStyle(_ s: String)`.
- `startAppRoom(topic:mode:workers:presentStyle: String = "slides")`.
- present loop: member[0] = presenter, others = watchers.
  1. Presenter writes ~/.ai-link/rooms/<room.id>/script.md (spoken script) and, if style "slides", slides.md (slides split by a line "---", each starts "# Title", max ~6 bullets), then posts a short "presenting" message.
  2. Presenter presents: one message per slide (or the script in 2-4 parts for talk).
  3. Each watcher posts one question or feedback. 4. Presenter answers all. 5. Summary = feedback + score.
- `public func presentationSlides() -> [String]` (slides of current room, [] if none); `public var presentationSlideIndex: Int` (@Published, which slide is showing, advanced as the presenter speaks).

UI (RoomAndVitalsViews.swift, owner agy-walk): meeting scene is interactive:
- Clicking the room scene opens a setup panel: seat stepper (2–8) → table length + chairs update live; mode picker → wall sign text updates live; present → style toggle SLIDES / TALK.
- In present mode the scene becomes a presentation room: podium + presenter, projector screen showing current slide (title + bullets) from presentationSlides()[presentationSlideIndex], watchers in rows of chairs facing the screen.

Relay CLI (link-bridge/room.mjs, owner codex-1): MODES.present = { label: 'Presentation', short: 'present', file: 'presentation', result: 'feedback' }, same flow, `--style slides|talk`.

## §18 Floor settings + per-studio departments + UX 2/5/7/10 (host, 2026-12-17)

Core (agy-core): `OfficeRoom.departments: [String]?` (Codable optional; nil = auto = depts with workers + ENG, old files still decode).
LinkMonitor: `public func roomDepartments(_ roomId: String) -> [String]` (explicit list, else auto; max 5),
`public func addDepartment(_ name: String, toRoom roomId: String) -> Bool` (uppercase, trim, 1–12 chars, no dupes, max 5),
`public func removeDepartment(_ name: String, fromRoom roomId: String) -> Bool` (refuse last one; its workers move to the first remaining dept),
`public func moveDepartment(_ name: String, inRoom roomId: String, by delta: Int)`. `OfficeDepartments.label` returns custom names capitalized.
New view `FloorSettingsView(monitor:roomId:onClose:)` in Sources/AILinkMacApp/FloorSettingsView.swift: floor name rename, folder, pixel layout preview of the department rooms in order, department list (worker count, ▲▼ reorder, DELETE with confirm), ADD DEPARTMENT field (suggest ENG/DESIGN/QA/OPS/RESEARCH + custom), DELETE FLOOR (confirm).
UI (agy-walk): WalkAround zones come from `monitor.roomDepartments(roomId)` in that order; OfficeView FLOOR bar gets a "⚙ FLOOR SETTINGS" button opening FloorSettingsView as a sheet; #7 after an elevator arrival on a studio, YOU starts at the elevator door (bottom-right) and walks a few steps in.
Nav (codex-1): #2 keyboard ↑/↓ ride one floor, 1–9 jump to that floor (lowest room on it) — ignored while a text field has focus; #10 floors with a waiting "!" make their elevator floor light flash red; #5 Lobby directory board in CrewView listing every floor top-down (number, name, workers, waiting) with click to ride.
Elevator ordering rule (host fix): main content + RoomHeaderStrip show `displayedPlace`; only change displayed content after the doors close.

## 19. 2.5D angled top view, whole UI, Mac + iPhone (2026-12-17)
- Look: isometric-ish office game, 2:1 dimetric (tile w = 2h), camera from front-left above. Floors are diamonds/parallelograms; walls are extruded back (top) and left walls only, front walls cut away (dollhouse). Objects have a top face + two side faces (side faces = base colour darkened 15% / 30%). Pixel style, PixelTheme colours, 2px ink outlines kept.
- One projection helper per app, the only place with the math:
  Mac `Sources/AILinkMacApp/Iso.swift`, iPhone `AILinkRemote/Iso.swift` (same API):
  `struct Iso { var tile: CGFloat; var origin: CGPoint; func project(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat = 0) -> CGPoint; func unproject(_ p: CGPoint) -> CGPoint /* z=0 */ ; func box(_ ctx: inout GraphicsContext, x:, y:, w:, d:, h:, color:) }`
  Draw order: painter's algorithm, sort by (x + y) then z.
- Logic coordinates (desks, stroll spots, YOU walking, hit testing) stay in today's 2D floor space; only rendering projects. Clicks/taps: unproject, then reuse existing hit tests. Keyboard walking: arrows map to screen directions.
- Scope: studio floor, boss room, meeting/presentation room, server room, lobby, HR, building side panel (each floor drawn as an iso slab stacked, elevator shaft as an iso column), elevator door transition. Mac and iPhone.
- Setting `viewStyle` "2.5d" (default) | "2d" (@AppStorage key `viewStyle`), toggle button next to the sound button, so the old 2D can be compared.
- Owner: claude-156 (Sonnet high) for all of §19. codex-1 holds BuildingView/WalkAround/OfficeView until its elevator task t4d67 ends; host will say when.

## 20. Replace 2.5D iso with "2D at an angle" + HR money + lobby staff (2026-12-17, supersedes §19 look)
- View: NOT diamond isometric. Use the 2D floor plans (same layout as the 2D mode) seen from the front at an angle (3/4 top-down, like classic pixel RPG/office sims): floor is a rectangle foreshortened vertically (y scale ~0.6), back wall visible as a tall strip at top, side walls as thin slanted strips, objects show front face + top face (height drawn upward), sorted by y. Keep Iso.swift API name but switch projection to oblique: project(x,y,z) = (x, y*0.6 - z). Default viewStyle = this angled 2D; "2d" flat stays as toggle.
- Fix from §19 screenshot: workers sit at their desks (in front of monitor), nobody hidden behind props, labels never overlap (stack/offset), no heavy dark partition wall across the room.
- HR = money management look: like a budget/finance dashboard. Each account = a "wallet/bank card" (CLI colour, email/name, plan), usage shown as budget spent vs left (progress bar like spending), reset countdown as "next payday", a total "company budget" summary at top, cost-style ledger list of sessions (who used what), warnings when an account is near empty. Mac HR view + iPhone HRUsageView.
- Lobby: has people — a receptionist AI assistant at the front desk (mascot-style bot, speech bubble greeting, click/tap opens a quick ask box that sends the question to the Boss/an idle worker via existing boss goal or say path), plus visitor/worker sprites waiting on sofas and walking in/out the doors. Mac + iPhone.

## §21 Team setup panel: models, start host+workers, add/remove, iPhone (host, 2026-12-18)
One CLI does all tmux work; the Mac app and the relay only call it.

### team.mjs (link-bridge/team.mjs, owner codex-1) — prints ONE JSON line to stdout, exit 0 on ok
- `node team.mjs list [--session S]` → `{"ok":true,"session":"25","window":"25:0","panes":[{"pane":"%118","name":"agy-core","cli":"agy|codex|claude","model":"gemini-4-hydrogen-high","role":"host|worker|radar|room"}]}`
  - session default: the tmux session whose window has option `@link_host` or a pane titled "host"; else first session. name = LINK_NAME from the pane start command, else pane title. model from `--model X` / `-m X` in the start command, else model.mjs lookup, else "".
- `node team.mjs models` → `{"ok":true,"models":{"agy":[...from `agy models`, cached 1 h in ~/.ai-link/models-cache.json],"codex":["gpt-6-luna"],"claude":["haiku","sonnet","opus"]}}`
- `node team.mjs model --pane %ID --model M` → `tmux respawn-pane -k` with the SAME start command but the model flag replaced/added (agy `--model M`, codex `-m M`, claude `--model M`), keeps LINK_NAME. Refuses role host/radar/room.
- `node team.mjs add --cli agy|codex|claude --model M [--name N] [--session S] [--dir D]` → split a pane in the host window (cwd D, default $HOME — trusted), start command built exactly like link-grid.sh line 35-37 + model flag, LINK_NAME = N or `<cli>-<next free n>`; then run tmux-tidy.mjs. Returns `{"ok":true,"pane":"%NNN","name":...}`.
- `node team.mjs remove --pane %ID` → kill-pane (refuse host/radar/room), then tidy.
- `node team.mjs start --workers N --mix agy|codex|claude|mix [--model M] [--dir D] [--session S]` → if session S (default "team") exists, refuse with reason "exists"; else new session: host pane = `claude` titled "host" with `@link_host` on, then tmux-radar.sh for radar/room, then N workers like `add`, then tidy. Codex panes 12 s apart. Never attaches; returns `{"ok":true,"session":S}`.
- Errors: `{"ok":false,"reason":"..."}` exit 1. All tmux calls via execFile, never a shell string with user text. Model/name must match `^[A-Za-z0-9._-]{1,40}$`.

### Relay (owner codex-1): cloud-agent.mjs `handle`: `cmd.kind==='team'` → run team.mjs with `cmd.action` in [model, add, remove, start] and its args; heartbeat body gets `team: <team.mjs list result panes>` and `teamModels` (models, cached). worker.mjs passes kind 'team' through like 'studio'.

### Mac (LinkMonitor owner agy-core; view owner agy-ui)
- LinkMonitor (AILinkMacCore): `@Published teamPanes: [TeamPane]`, `@Published teamModels: [String:[String]]`, `refreshTeam()` (runs `node team.mjs list` on slowTick only, models once at start + on demand), `teamAction(_ args:[String]) async -> (ok:Bool, reason:String)`. Struct `TeamPane: Codable, Identifiable, Equatable {pane,name,cli,model,role; id=pane}` in Models.swift. Node path /opt/homebrew/bin/node, script = mod link-bridge/team.mjs (same way the app finds other link-bridge scripts).
- View: new `TeamSetupView.swift`, opened from a "TEAM" button next to the existing settings/elevator controls AND a "Team" tab in AppSettingsView. Rows per pane: logo, name, role; model `Picker` (workers only) → teamAction(["model","--pane",p,"--model",m]); ✕ remove (workers). Footer: "+ Add worker" (CLI segmented + model picker + optional name). "Start host + workers" card: N stepper 1-8, mix picker, model, folder → teamAction start. Pixel style (PixelTheme, PixelCard) like the rest.

### iPhone (owner agy-gemini): `TeamSheet.swift` opened from Settings + a TEAM button in BuildingHomeView top bar; reads heartbeat `team`/`teamModels` from AILinkClient (add fields to Models.swift `Machine`/summary decode, optional), sends `{kind:"team", action, pane, model, cli, name, workers, mix, dir}` through the existing send-command path. Same rows/controls as Mac.

## §22 AI DESK: terminal + chat in app, task board, resources, presets, shared skills + rules (host, 2026-12-18)
Goal: everything done in the tmux terminal can be done in the app. Keep it light (see §21 perf rules: no per-2s process spawns except the one open terminal pane).

### A. link-bridge (codex-1): extend team.mjs (same one-JSON-line output)
- `stats [--session S]` → `{"ok":true,"panes":[{"pane","name","cpu":12.3,"memMB":210,"procs":[{"pid","etime":"22:33:25","secs":81205,"cpu","memMB","cmd":"node --test ..."}]}],"mac":{"load1","memFreePct","swapUsedMB"}}` — procs = descendants of the pane's AI process (NOT the AI CLI itself, not MCP servers like link-bridge/server.mjs), sorted by secs desc. ONE `ps -axo pid,ppid,etime,%cpu,rss,command` call, tree built in JS.
- `kill --pid P` → only if P is in some pane's `procs` list (re-check), SIGTERM then SIGKILL after 3 s. Else `{"ok":false,"reason":"not a worker child"}`.
- `board` → tasks the link host assigned, newest first, max 50: `{"ok":true,"tasks":[{"id","worker","status":"open|done|failed","title":"first line","at":ms,"doneAt":ms|null,"result":"first 300 chars"}]}` (read whatever store link_assign/link_board use; find it in server.mjs).
- `preset list|save|delete|start`: file ~/.ai-link/team-presets.json `[{"name","hostModel":"sonnet","dir":"~","workers":[{"cli","model","name"}]}]`. `save --name N --spec '<json>'`, `delete --name N`, `start --name N [--session S]` (reuse start logic, generalized to a worker list). Names `^[A-Za-z0-9._ -]{1,30}$`.
- Tests in test.mjs for stats tree filter, kill refusal, preset save/list/delete (temp HOME).

### B. Shared skills + rules (agy-walk): link-bridge/skills-sync.mjs + link-bridge/rules-sync.mjs (new files only)
- Skills roots: claude `~/.claude/skills` (main source), codex/agents `~/.agents/skills`, `~/.codex/skills`, agy `~/.gemini/antigravity-cli/skills` (currently a symlink to ~/.claude/skills: if a root resolves to another root, skip it).
- `node skills-sync.mjs sync` → for every skill dir (has SKILL.md) that is a REAL dir in some root, create a symlink in each other root where the name is missing. NEVER delete, move or overwrite anything; same name as real dirs in 2 roots = report in `conflicts`. Output `{"ok":true,"linked":[...],"conflicts":[...]}`.
- `node skills-sync.mjs list` → `{"ok":true,"skills":[{"name","description":"from SKILL.md frontmatter","home":"<real path>","in":{"claude":true,"codex":true,"agents":true,"agy":true}}]}`.
- `node skills-sync.mjs new --name N --description D` → creates ~/.claude/skills/N/SKILL.md (frontmatter name/description + short body), then sync. Refuse existing.
- Rules: source `~/.ai-link/shared-rules.md` (create from the current "## Notifications" section of ~/.claude/CLAUDE.md with `claude` replaced by `{{cli}}`). `node rules-sync.mjs sync` writes the source into ~/.claude/CLAUDE.md, ~/.codex/AGENTS.md, ~/.gemini/GEMINI.md between `<!-- ai-link:shared-rules start -->` and `<!-- ai-link:shared-rules end -->` with {{cli}} = claude|codex|agy. First run: remove the old identical "## Notifications" section it replaces (only if it matches exactly). Back up each file to `<file>.bak-ai-link` once. `get` → `{"ok":true,"text":...}`, `set --file F` → copy F to source then sync.
- Tests: node --test file link-bridge/sync.test.mjs with a temp HOME.

### C. Mac core (agy-core): LinkMonitor "// MARK: - Desk"
- Terminal: `openTerminal(pane:)` / `closeTerminal()`; while open AND AnimationGate visible, every 0.5 s run `/opt/homebrew/bin/tmux capture-pane -p -e -J -t <pane> -S -300` DIRECTLY (no node), publish `@Published terminalText: String` only when changed. `sendToPane(_ pane:, text:, enter: Bool)` → `tmux send-keys -t P -l <text>` then `send-keys -t P Enter`; `sendKey(_ pane:, key:)` whitelist [Enter, Escape, C-c, C-d, Up, Down, Left, Right, Tab, BTab, BSpace, PageUp, PageDown].
- `@Published deskStats`, `deskBoard`, `teamPresets`, `skills`, `sharedRules` — each loaded by its node command ONLY when its tab is visible (`loadDesk(tab:)`), stats every 5 s while visible, others on open + after actions. `deskAction(script: String, args: [String]) async -> (ok, reason)` generic runner for team.mjs / skills-sync.mjs / rules-sync.mjs.
- Codable models in Models.swift: `PaneStats, PaneProc, MacLoad, BoardTask, TeamPreset, PresetWorker, SkillInfo`.
- `ANSIParser.attributed(_ text: String) -> AttributedString` (AILinkMacCore/ANSI.swift): SGR colors 30-37/90-97/40-47/38;5;n/38;2;r;g;b, bold, reset. Unit test.

### D. Mac UI shell + terminal/chat (agy-ui)
- New `DeskView.swift`: window/sheet "AI DESK" opened by a "DESK" button next to TEAM in OfficeView (and Cmd-Shift-D menu command in AILinkMacApp.swift). Left: pane list from `monitor.teamPanes` (logo, name, model, role, cpu from deskStats). Top tabs: TERMINAL | CHAT | BOARD | RESOURCES | PRESETS | SKILLS | RULES. BOARD..RULES call views from E (`DeskBoardView(monitor:)`, `DeskResourcesView(monitor:)`, `DeskPresetsView(monitor:)`, `DeskSkillsView(monitor:)`, `DeskRulesView(monitor:)`); until E lands, use placeholders in YOUR file only if needed to build, then remove.
- `DeskTerminalView.swift`: dark monospaced ScrollView of `ANSIParser.attributed(monitor.terminalText)` auto-scrolled to bottom; input line (Enter sends text+Enter); key buttons Esc, Ctrl-C, ↑, ↓, Tab, Enter; same as typing in tmux.
- `DeskChatView.swift`: chat bubbles: user prompts sent from the app (kept per pane in memory) + AI bubble = pane text after the last prompt, ANSI stripped, box-drawing/footer lines removed. Same send path.

### E. Mac UI tabs (agy-gemini): new files only: DeskBoardView.swift, DeskResourcesView.swift (per-pane CPU/RAM bars, Mac load/swap line, red warning when load1 > cores*2 or swap > 2 GB, list procs with age; "KILL" on procs older than 30 min with confirm → deskAction team.mjs kill), DeskPresetsView.swift (list, start, delete, "save current team" built from teamPanes), DeskSkillsView.swift (list with in-claude/codex/agy badges, SYNC button, NEW skill form), DeskRulesView.swift (TextEditor of shared rules + SAVE & SYNC). Pixel style; no TimelineView.
- Markdown: every AI text in chat/bubbles uses `ChatText(text:size:)` / `RichText.attributed(_:)` from AILinkMacApp/RichText.swift (host, done). DeskChatView AI bubbles must use it too (after ANSI strip).

## §23 Boss stays on its own floor + boss can hire, user sets the limit (host, 2026-12-18)
- OfficeRoom gets `public var hireLimit: Int?` (nil = 0 = boss cannot hire). Max workers a boss may add on that floor (counts workers with `hiredByBoss == true` in that room). OfficeWorker gets `public var hiredByBoss: Bool?`.
- Boss prompt (Parsers.workerSystemPrompt, boss only; keep total <= 899 chars, trim teammates first): "Only work with your floor's team (studio <room>): <names>. Never assign to or message other link sessions (host, codex-*, agy-*, claude-* windows not in your team). Need more hands? Call link_hire (you may hire <left> more; limit <N>, set by the user)." When limit is 0: "You cannot hire; ask the user."
- link tool `link_hire` (link-bridge/server.mjs, owner codex-1): input `{ name?: string, cli: 'claude'|'codex'|'agy', department?: string, job: string }`; caller must be a boss (its LINK_NAME/peer name matches an office-workers.json entry with isBoss true, or AI_LINK_WORKER_ID starts with "boss:"); writes `~/.ai-link/studio-inbox/<ms>.json` = `{action:"hire", roomId, bossId, name, cli, department, job}` and returns "Hire requested: <name> (<used+1>/<limit>)" or a refusal "Hire limit reached (<used>/<limit>) — ask the user" (check limit from office-rooms.json + office-workers.json before writing).
- Mac core (agy-core): pollStudioInbox handles action "hire": re-check limit, create OfficeWorker in roomId with hiredByBoss true, department (default ENG), jobPrompt = job, cli; save; flashMessage "<boss> hired <name>". Studio action `hireLimit` `{action:"hireLimit", id, limit}` sets OfficeRoom.hireLimit (0-8). Tests for both.
- UI (agy-walk): FloorSettingsView.swift: "BOSS CAN HIRE UP TO" stepper 0-8 per floor (writes via monitor method `setHireLimit(roomId:limit:)` from agy-core), show "hired by boss: N".

## §24 Run the whole tmux session INSIDE the app; tmux stays hidden (host, 2026-12-18)
User: "I only want to move this tmux session to the app, not the tmux." So the app is the only window; tmux runs invisibly behind it (keeps link_assign/radar working).
- Add SwiftPM dependency SwiftTerm (https://github.com/migueldeicaza/SwiftTerm, from: "1.2.0") to the AILinkMacApp target in Package.swift.
- New `AILinkMacApp/TmuxSessionView.swift`: NSViewRepresentable around SwiftTerm `LocalProcessTerminalView` running `/opt/homebrew/bin/tmux attach-session -t <session>` (env TERM=xterm-256color, LANG=en_US.UTF-8, PATH incl /opt/homebrew/bin), font Menlo/SF Mono 12, dark theme, mouse on (tmux already has mouse). Restart the process if it exits (session gone → show "No session — START" button calling `monitor.teamAction(["start", ...])`).
- Session to attach: the host session from `monitor.teamPanes`' session (team.mjs list "session"), fallback first tmux session.
- DeskView: new first tab "SESSION" (default) showing TmuxSessionView full size; existing TERMINAL/CHAT tabs stay. Also an "Open full window" button → a separate resizable window "AI LINK SESSION" (Cmd-Shift-T) with only TmuxSessionView.
- Resource rule: only one attached client at a time per window; detach (kill the attach process, NOT the tmux session) when the view disappears. Never kill tmux sessions/panes from this view.

## §25 App workers: pick a model; app AIs stay inside the app (host, 2026-12-18)
User: "let me change model" + "AI in the app must know it is in the app and not use outside sessions (it found tmux peers and used them)".
- Core (agy-core): `OfficeWorker.model: String?` (optional decode; nil/"" = CLI default). standalone worker args add the model: claude `--model M`, codex `-m M` (after `exec`/`exec resume`… flags, before the prompt), agy `--model M`. Model must match `^[A-Za-z0-9._:-]{1,40}$` else ignored. `public func setWorkerModel(workerId:, model:)` (saves; clears sessionId only if the CLI cannot resume across models — keep it simple: keep sessionId). `public func modelChoices(cli:) -> [String]` from `teamModels` (team.mjs models), fallback claude [haiku,sonnet,opus], codex [gpt-6-luna, gpt-5.6-terra, gpt-5.6-luna], agy [gemini-4-hydrogen-low/medium/high, claude-sonnet-5-5-low/medium/high]; make sure teamModels loads once at app start even if the TEAM panel was never opened. Prompt (Parsers.workerSystemPrompt, ALL workers, first rule line, keep <=899): "You run inside the AI Link app. Your team is only the people listed here. Never use link_peers, link_tell, link_assign or other sessions outside the app; if you need help, say so to <boss or the user>." Tests: args include model per CLI; prompt has "inside the AI Link app".
- UI (agy-ui): in the EXISTING worker editor in OfficeView.swift (where jobDraft/jobPrompt is edited, ~line 200-540 and 763) and in the HIRE form: a MODEL picker (menu) from `monitor.modelChoices(cli:)` + "Default". Show the model under the worker name in the chat header. No new windows.
- Server (codex-1, small): link-bridge/server.mjs: when `process.env.AI_LINK_WORKER_ID` is set (an app worker), `link_peers` returns "You are inside the AI Link app: your team is in link_office; outside sessions are off-limits." and `link_tell`, `link_tellall`, `link_assign`, `link_host` refuse with the same text. link_office/link_hire/link_report unchanged. Test in test.mjs.

## §26 Same MCP servers for every AI + "TMUX TEAM" floor (host, 2026-12-18)
### A. link-bridge/mcp-sync.mjs (owner agy-walk, new file + mcp-sync.test.mjs)
- Source of truth: Claude user servers in ~/.claude.json `mcpServers` (stdio {command,args,env} and http {url,headers}).
- Targets (add missing only; never delete or change an existing entry; back up each file once to `<file>.bak-ai-link`):
  - Codex: ~/.codex/config.toml AND every ~/.ai-accounts/codex/*/config.toml → `[mcp_servers.<name>]` command/args/[env]; http → `url` (+ `http_headers` if supported, else skip headers and report).
  - agy: find where agy (Antigravity CLI 1.4.x) reads MCP servers (look in ~/.gemini/antigravity-cli/settings.json, `agy mcp --help`, docs in the agy install); add missing servers there in its format.
  - Claude accounts: run `ai-account sync-mcp` (existing) for ~/.ai-accounts/claude/*.
  - Name clashes ignoring case/_/- (e.g. Roblox_Studio vs roblox-studio, chrome_devtools vs chrome-devtools) count as present.
- `node mcp-sync.mjs list` → `{"ok":true,"servers":[{"name","type","in":{"claude":true,"codex":true,"codex:2":false,"agy":true}}]}`; `node mcp-sync.mjs sync` → `{"ok":true,"added":[{"cli","name"}],"skipped":[...]}`.
- The link server env (LINK_NAME etc.) must NOT be copied as fixed values for codex panes (keep their existing link entry).
### B. TMUX TEAM floor (UI owner agy-ui; core owner agy-core)
- Core: `@Published tmuxTeam: [TmuxMember]` (name, pane, cli, model, role, state "working|idle|waiting|offline", since) built on slowTick from `teamPanes` + the state the radar/peers already know (find it: ~/.ai-link/peers/*.json and/or radar's state file); `public func tmuxSend(pane:, text:)` = existing sendToPane(enter: true); `public func tmuxWatch(pane: String?)` opens/closes the existing capture stream (sets deskVisible accordingly).
- UI: a new floor in the EXISTING building (BuildingView floor list + elevator picker) named "TMUX TEAM", same pixel office style as a studio floor: one desk per member (host at a bigger desk), sprite state from `state`, name + model label. Click a member → the existing chat drawer style panel: shows the pane's latest reply (ANSIParser.strip(terminalText) with status/footer/tip/spinner lines removed, rendered with ChatText) and a text box that sends via tmuxSend. No terminal view, no new windows.

## §27 Slash commands + terminal commands work from the app chats (host, 2026-12-18)
User: "most / and terminal commands can't be used in the app".
- Chat input rules (Mac office worker chat, Mac TMUX TEAM chat, iPhone session chat):
  - **tmux AI (TMUX TEAM floor, iPhone sessions)**: text starting with `/` or `!` is sent to the pane exactly as typed (send-keys -l), then wait ~400 ms (slash menus autocomplete), then Enter. Add quick chips: /compact, /clear, /model, /cost, Esc, Enter, ↑, ↓ (menus need arrows/Enter). Show the pane's latest screen text (ANSI stripped) after a `/` command, since menus aren't "replies".
  - **App office workers (headless runs)**: `/clear` → new session (sessionId = nil, note in chat); `/compact` → new session seeded with a short summary of the last messages; `/model <name>` → setWorkerModel; `/help` → list of supported commands; `!<cmd>` → run `/bin/zsh -lc <cmd>` in the worker folder (timeout 60 s, output max 4 KB, shown in chat as a code block); any other `/x` → "Not available for app workers — supported: /clear /compact /model /help !cmd".
- Never block the main thread; show a spinner while running.

## §28 Two computers, one iPhone (host, 2026-12-19)
Relay today keeps ONE status (worker.mjs `this.status`), so two computers pushing the same key overwrite each other.
Contract:
- Each cloud-agent already sends `machine` (name) + `mid` (unique id). Relay stores `statuses[mid] = {…status, seenAt}` (prune > 10 min). 
- `GET /api/machines` → `[{mid, machine, online(seenAt<20s), peerCount}]` sorted by machine name.
- `GET /api/status?machine=<mid>`: that machine; no param = the most recently seen online machine (back-compat for old phone builds). Response unchanged plus `machines` list is NOT added (separate endpoint).
- Every action route (/api/prompt, /api/nudge/:id, /api/spawn, /api/pane/:id, /api/team, /api/file*, studio/boss/hire actions…) accepts `machine=<mid>` (query or JSON body); the relay queues the command for THAT machine's agent only; an agent only pulls commands for its own mid. No machine param = the default machine above.
- Same relay key for all computers (one account). Auth unchanged.
- iPhone: `AILinkClient.machines`, `selectedMid` (persisted); fetch /api/machines with each poll; a MACHINE picker chip in the home header ("MAC · name") shown only when >1 machine; every request adds `machine=selectedMid`. Status dedupe signature must include selectedMid.
- Setup doc: link-bridge/SECOND-COMPUTER.md (pair steps: install link-bridge, write ~/.ai-link/cloud.json {url,key}, run cloud-agent.mjs; the machine name comes from hostname).
