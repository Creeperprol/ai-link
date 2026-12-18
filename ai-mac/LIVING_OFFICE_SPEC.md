# AILinkMac Living Pixel Office Spec (Standalone App, No Terminal Link)

Goal: Make `AILinkMac.app` its own self-contained **Living Pixel Office** with workers walking around the office floor and a **Chat Box** below — completely independent of already-open Terminal/tmux sessions.

---

## 1. `AILinkMacCore` Public API Contract

### `Models.swift`
```swift
public struct OfficeWorker: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var cli: String          // "agy", "codex", "claude"
    public var workingDir: String   // folder path for this worker
    public var sessionId: String?   // conversation_id / thread_id / session_id for --resume
    public var state: CrewState     // .idle, .working, .waiting (error/unread)
    public var messages: [WorkerChatMessage]
    public var deskIndex: Int
}
```
(Keep `WorkerChatMessage(id:isUser:text:)`.)

### `Parsers.swift`
- `public static func parseAgyJson(_ raw: String) -> (sessionId: String?, reply: String)?`
- `public static func parseCodexJsonl(_ raw: String) -> (sessionId: String?, reply: String)?`
- `public static func parseClaudeJson(_ raw: String) -> (sessionId: String?, reply: String)?`

### `LinkMonitor.swift`
Standalone Office Worker state & methods (NO `tmux` / `Terminal.app` calls for office workers!):
- `@Published public var officeWorkers: [OfficeWorker] = []`
- `@Published public var selectedOfficeWorkerId: String? = nil`
- `public func selectOfficeWorker(_ worker: OfficeWorker)`
- `public func hireOfficeWorker(name: String, cli: String, workingDir: String)`
- `public func fireOfficeWorker(_ worker: OfficeWorker)`
- `public func clearOfficeChat(_ worker: OfficeWorker)`
- `public func sendOfficeMessage(_ text: String, to worker: OfficeWorker)` — appends user `WorkerChatMessage`, sets worker `.working`, runs `agy -p` / `codex exec` / `claude -p` (with `--resume <sessionId>` if present) in `Task.detached` with `currentDirectoryURL = URL(fileURLWithPath: worker.workingDir)`, parses reply + `sessionId`, appends worker `WorkerChatMessage`, sets `.idle` (or `.waiting` on error), and saves `~/.ai-link/office-workers.json`.

---

## 2. `AILinkMacApp` UI (Owner: `agy-worker` in `%91`)
Do **NOT** touch `Sources/AILinkMacCore/`, `Tests/`, or `Scripts/`.

### `Sources/AILinkMacApp/OfficeView.swift`
1. **Header bar:**
   - `PIXEL OFFICE` + worker count badge + working count badge (`N WORKING` in gold) + `+ HIRE` `PixelButton(tone: .accent(PixelTheme.mint))`.
2. **Living Pixel Office Floor (~250pt height, `TimelineView(.periodic(from: .now, by: 0.14))`):**
   - Crisp dark pixel RPG room inside `PixelCard(padding: 0)`:
     - Drawn in `Canvas` on an integer pixel grid:
       - Top wall strip (`#171C28`) with a pixel window (starry night sky), bookshelf, and framed pixel poster.
       - Checkered dark tile floor (`#111520` / `#141926`) + cozy central rug (`#1E2536` with border).
       - Props: pixel **coffee machine**, **water cooler**, and **potted plants** in corners.
       - **Desks** arranged cleanly (up to 4–6 desks in 1 or 2 rows): each desk has a pixel table, chair, keyboard, and monitor (glowing gold/sky/mint with flickering screen pixels when its worker is `.working`, dim when `.idle`, crimson `!` when `.waiting`).
       - **Walking & Sitting Workers:**
         - Each `OfficeWorker` has an animated position:
           - If `.working`: sits right at their desk (`deskPos`), bouncing 1px with golden/sky typing sparkles!
           - If `.idle`: **walks smoothly** between waypoints (their desk, coffee machine, plant, bookshelf, lounge rug) using deterministic/smooth time-based interpolation (`TimelineView` date), with a 2-frame pixel leg-walk cycle and facing left/right!
           - If `.waiting`: stands near desk with a pulsing crimson `!` speech bubble.
         - **Boss Avatar (You):** a small pixel character with a gold crown standing in the lounge or walking over beside the currently selected worker!
         - Each worker has a crisp tiny pixel nameplate pill (`name`) below their feet and a bright selection box when `monitor.selectedOfficeWorkerId == worker.id`.
       - **Click-to-select:** clicking anywhere near a worker (or their desk) selects that worker (`monitor.selectOfficeWorker(worker)`).
3. **Inline `+ HIRE WORKER` Bar/Sheet (when `+ HIRE` is toggled):**
   - Crisp pixel card: Name `TextField` (e.g. `Nova`), Engine selector pills (`AGY` / `CODEX` / `CLAUDE`), Folder path `TextField` + `CHOOSE` button (using `NSOpenPanel` directory picker!), `HIRE` and `CANCEL` buttons.
4. **Standalone Worker Chat Box (bottom half, fills remaining space):**
   - Selected worker header: pixel sprite icon, `name`, `cli` badge, shortened `workingDir` badge, `NEW CHAT` (`clearOfficeChat`), and `×` (`fireOfficeWorker` with 2-click confirm or inline confirm).
   - `ScrollViewReader` + `ScrollView` of crisp pixel chat bubbles (`worker.messages`):
     - User bubbles on right (`PixelTheme.sky` border/tint).
     - Worker replies on left (`PixelTheme.surface` / `PixelTheme.border`, `.textSelection(.enabled)`).
     - Typing indicator bubble (`... thinking ...`) when `worker.state == .working`.
     - Auto-scrolls to bottom on new messages.
   - Bottom **Chat Input Bar**:
     - Dark `0px`-corner `TextField("Ask \(worker.name) to do something…", text: $draft)` with `2px` `PixelTheme.borderBright` border + `.onSubmit { send() }`.
     - `SEND` `PixelButton(tone: .accent(PixelTheme.mint))` (disabled while `worker.state == .working` or `draft` empty).
