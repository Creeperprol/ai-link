# CONTRACT: AI Remote iPhone app, "Pixel HQ" edition (2026-12-17)

Goal: the iPhone app gets the same Daytime Pixel HQ look as the Mac app (read `../ai-mac/DESIGN.md`: colours, components, building world). Unlike the Mac app it stays connected to the terminal: it shows the **tmux sessions** (live panes, chat, terminal, approve) and the **AI Link rooms** (room.mjs meetings), through the existing relay.

## 1. Ownership
- **agy-core**: `link-bridge/cloud-agent.mjs`, `ai-remote/cloud/worker.mjs`, `link-bridge/test.mjs` (room parts only). Mac/relay side.
- **agy-ui**: everything in `ai-remote/AILinkRemote/` (Swift) + `AILinkRemote.xcodeproj` only if a new file must be added to the target.
- **codex-1**: runs builds and checks only, edits nothing.

## 2. Data (relay status gains `rooms`)
`GET /api/status` JSON gets `"rooms": [RoomSummary]`, newest first, at most 5, read from `~/.ai-link/rooms/*/room.json` + `transcript.md`:
```json
{ "id": "r4rzol", "mode": "discuss|meeting|debate|work|review", "topic": "…", "status": "running|paused|done",
  "speaking": "agy-568b", "turn": 4, "turns": 4,
  "members": [{"name":"agy-568b","cli":"agy","pane":"%69"}],
  "messages": [{"who":"agy-568b","text":"…"}],   // last 30 transcript lines, each text <= 600 chars
  "decision": "GO|NO-GO|", "plan": "/path.md or empty", "updatedAt": 1797463000000 }
```
Swift: `struct RoomMember: Codable { name, cli, pane }`, `struct RoomLine: Codable { who, text }`, `struct RoomSummary: Codable, Identifiable` with the fields above (`decision`, `plan`, `speaking` optional). `StatusResponse.rooms: [RoomSummary]? = nil` (old relays omit it).

## 3. Room actions (new endpoint)
`POST /api/room` body `{ "action": "start"|"say"|"stop", "room"?: id, "text"?: string, "topic"?: string, "mode"?: string, "panes"?: ["%3","%4"], "rounds"?: 2 }` → relay queues `{kind:"room", ...}` for the Mac agent, returns `{ok:true,id}` (same auth and queue as /api/prompt).
Mac agent:
- `start`: `tmux new-window -d -n room-<short> "node <link-bridge>/room.mjs <topic> --mode <mode> --rounds <n> --panes <a,b>"` (panes must be live AI panes, from `aiPanes()`; unknown panes dropped; at least one).
- `say`: `humanSay(<room transcript file>, text)` from room.mjs (exported).
- `stop`: send `q` to the room's pane if known, else mark nothing and log.

## 4. iPhone UI (agy-ui)
- Pixel HQ theme in a new `PixelTheme.swift` (port of `../ai-mac/Sources/AILinkMacApp/PixelTheme.swift`: colours, PixelCard, PixelButton, PixelBadge, PixelBar, PixelIcon) + `PixelSprites.swift` (port of the Mac sprites). Light colour scheme.
- Home = the **building** (portrait, full width, scrolls): ROOF (relay status), floor 3 `MEETING` (rooms), floor 2 `STUDIOS` (one room cell per tmux session window: sessions grouped by `machine` + tmux window, each session a walking/sitting sprite), floor 1 `LOBBY` (tasks) and `HR` (usage/accounts). Tap a cell → push that room's screen. Waiting sessions show a crimson `!` on their cell.
- **Studio screen**: pixel office floor with the sessions as sprites at desks (state from `PeerInfo.state`); tap a sprite: hop + speech bubble (like the Mac), then opens the session sheet with Chat / Terminal (existing views restyled), Approve when waiting, and a message box.
- **Meeting screen**: list of `rooms`; a room shows topic, mode badge, status, the members as sprites around a table (the speaking one bounces), the transcript as pixel chat bubbles, a SAY box (`/api/room say`), STOP; `+ NEW MEETING` sheet: topic, mode picker, pick sessions (multi-select from peers with panes), rounds → `/api/room start`.
- Lobby = Tasks tab content, HR = Usage tab content, restyled. Settings stays reachable (gear on the roof).
- Keep pairing, polling, notifications, `-mock` (add 2 mock rooms).

## 5. Checks
- Mac side: `cd link-bridge && node test.mjs` all pass (new tests: rooms summary from a temp rooms dir; /api/room queue → agent action mapping with stubbed tmux).
- iPhone: `xcodebuild -project ai-remote/AILinkRemote.xcodeproj -scheme AILinkRemote -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' build CODE_SIGNING_ALLOWED=NO 2>&1 | tail -3` ends with `** BUILD SUCCEEDED **`.

## 9. Studio settings from the phone (2026-12-17)
- Phone POST `/api/studio` `{action, id?, name?, folder?, dept?, delta?}`; actions:
  `add{name,folder?}` · `rename{id,name}` · `folder{id,folder}` · `delete{id}` ·
  `deptAdd{id,dept}` · `deptRemove{id,dept}` · `deptMove{id,dept,delta:-1|1}`.
  worker.mjs validates (id ≤128, name ≤48, dept 1–12 chars uppercased) and enqueues `{kind:'studio', type:'studio', action, ...}`.
- cloud-agent.mjs `queueStudioAction(cmd)` (replaces/extends queueStudioAdd) writes the same object to `~/.ai-link/studio-inbox/<now>.json`.
- `studiosSummary()` returns ALL rooms (no slice) and adds `departments: [String]` (room.departments or ["ENG"]).
- Mac `pollStudioInbox` handles every action via renameOfficeRoom / room folder setter / removeOfficeRoom / addDepartment / removeDepartment / moveDepartment.
- iPhone: `AILinkClient.studioAction(_ action:String, id:String, name:, folder:, dept:, delta:)`; Studio model gains `departments: [String]?`; StudioView gets a ⚙ SETTINGS button opening `PhoneStudioSettingsSheet` (rename, folder, departments add/remove/▲▼ with presets, delete floor with confirm) — mirrors Mac FloorSettingsView.
- Ownership: codex-1 = worker.mjs, cloud-agent.mjs, link-bridge tests. agy-core = LinkMonitor.pollStudioInbox, ai-remote AILinkClient.swift, Models.swift, StudioView.swift, new PhoneStudioSettingsSheet.swift.
