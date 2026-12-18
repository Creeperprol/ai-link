# AILinkMac Upgrade Spec: Pixel Office + Worker Chat Box

Goal: Upgrade `AILinkMac` so the main view feels like a **minimal dark pixel-art RPG Office** with different workers at their desks, plus a **Chat Box** at the bottom so the user can read worker output as chat bubbles and type/send messages straight to any worker without typing in the terminal.

---

## 1. `AILinkMacCore` Additions (Owner: `codex-worker` in `%90`)
Do **NOT** touch `Sources/AILinkMacApp/` or `Scripts/`.

### `Sources/AILinkMacCore/Models.swift`
Add:
```swift
public struct WorkerChatMessage: Identifiable, Equatable, Sendable {
    public let id: String
    public let isUser: Bool
    public let text: String

    public init(id: String = UUID().uuidString, isUser: Bool, text: String) {
        self.id = id
        self.isUser = isUser
        self.text = text
    }
}
```

### `Sources/AILinkMacCore/Parsers.swift`
Add ANSI-stripping + pane-to-chat parser:
```swift
public static func stripANSI(_ text: String) -> String
public static func parsePaneChat(_ rawPaneText: String) -> [WorkerChatMessage]
```
Rules for `parsePaneChat(_:)`:
- Strip ANSI escape sequences (`\x1B\[[0-9;?]*[A-Za-z]`, `\x1B\][^\x07]*\x07`, etc.).
- Split into lines, drop pure box-drawing separator lines (e.g. lines made only of `─`, `━`, `═`, `│`, spaces) and CLI footer hints (e.g. `? for shortcuts`, `Press up to edit`, `auto · Gemini`, `GPT-6-Luna`, `bypass permissions`).
- Lines starting with `❯ `, `› `, or `> ` (with non-empty text after the prefix) start a `WorkerChatMessage(isUser: true, text: ...)`.
- Consecutive non-prompt non-empty lines group into `WorkerChatMessage(isUser: false, text: ...)` (trimming leading/trailing blank lines, capping to last ~30 messages so the UI stays fast).

### `Sources/AILinkMacCore/LinkMonitor.swift`
Add to `LinkMonitor`:
- `@Published public var selectedWorkerPane: String? = nil`
- `@Published public var workerChat: [WorkerChatMessage] = []`
- `public func selectWorker(_ member: CrewMember)` — sets `selectedWorkerPane = member.pane` and immediately loads chat for that pane.
- `public func sendMessage(_ text: String, to member: CrewMember)` — trims `text`; if empty, returns. Replaces newlines with spaces (`oneLine`). Optimistically appends `WorkerChatMessage(isUser: true, text: clean)` to `workerChat`. In `Task.detached`: runs `tmux send-keys -t <pane> -l -- <clean>`, sleeps `0.3s` (`Thread.sleep(forTimeInterval: 0.3)`), runs `tmux send-keys -t <pane> Enter`, then triggers `refreshNow()` on MainActor. Sets `flashMessage = "Sent to \(member.name)"` (or error if tmux fails).
- During `refreshNow()`:
  - Auto-select `selectedWorkerPane`: if nil or not in `crew`, pick the first `crew` member's `pane` (if any).
  - If `selectedWorkerPane` is non-empty, capture `tmux capture-pane -p -t <pane> -S -120` off-main-actor and update `self.workerChat = Parsers.parsePaneChat(raw)` on MainActor.

### `Tests/AILinkMacCoreTests/CoreTests.swift`
Add unit tests for `Parsers.stripANSI` and `Parsers.parsePaneChat` (user prompts `❯`/`›`/`>`, assistant blocks, box-line filtering).
Run `swift test --filter AILinkMacCoreTests` (or `swift test`) to verify.

---

## 2. `AILinkMacApp` Upgrades (Owner: `agy-worker` in `%91`)
Do **NOT** touch `Sources/AILinkMacCore/`, `Package.swift`, `Tests/`, or `Scripts/`.

### `Sources/AILinkMacApp/OfficeView.swift` (NEW file)
Create `public struct OfficeView: View` taking `@ObservedObject public var monitor: LinkMonitor` and `public let onNewAccount: () -> Void`:
1. **Header bar:** `PIXEL OFFICE` + worker count badge + waiting `!N` badge + `+ NEW` `PixelButton` (calls `onNewAccount`).
2. **Pixel Office Floor (top section, ~220pt height):**
   - Minimal dark pixel RPG room inside a `PixelCard(padding: 8)`:
     - `Canvas` background drawing subtle dark pixel floor tiles (`#131824` / `#171C28`), a tiny pixel potted plant in the corner, and a pixel coffee/server rack prop.
     - Horizontal `ScrollView(.horizontal, showsIndicators: false)` (or wrapping grid) of **Pixel Worker Desks** (`WorkerDeskTile`), one per `CrewMember` in `monitor.crew`:
       - Each desk draws a crisp pixel desk + tiny pixel monitor (glowing gold/sky/mint when working, crimson when waiting, dim when idle), the animated `PixelSpriteView(kind:state:pixelSize:3)` sitting behind the desk, worker `name` + `cli` badge, and state indicator (`WORK` / `WAIT!` / `IDLE`).
       - Selected worker (`monitor.selectedWorkerPane == member.pane`, or first if nil) has a bright `2px` pixel highlight border in the bot's accent color.
       - Clicking a desk calls `monitor.selectWorker(member)`.
   - Clean empty state if `monitor.crew.isEmpty`.
3. **Worker Chat Box (bottom section, fills remaining height):**
   - Top strip of selected worker: bot icon/name, `pane` badge, `FOCUS` button (`monitor.focusPane(selected)`), and bold crimson `OK` button (`monitor.approvePane(selected)`) when `selected.state == .waiting`.
   - `ScrollViewReader` + `ScrollView` showing `monitor.workerChat` as crisp pixel chat bubbles:
     - User messages (`isUser == true`): right-aligned, `PixelTheme.sky.opacity(0.18)` fill, `2px` `PixelTheme.sky` border.
     - Worker messages (`isUser == false`): left-aligned, `PixelTheme.surface` fill, `2px` `PixelTheme.border` border, monospaced readable text (`.textSelection(.enabled)`).
     - Auto-scrolls to bottom when `workerChat.count` changes.
   - Bottom **Chat Input Bar**:
     - Sharp `0px`-corner dark `TextField("Message \(selected.name)…", text: $draft)` with `2px` `PixelTheme.borderBright` border and `.onSubmit { send() }`.
     - `SEND` `PixelButton(tone: .accent(PixelTheme.mint))` that calls `monitor.sendMessage(draft, to: selected)` and clears `draft`.

### `Sources/AILinkMacApp/AILinkMacApp.swift`
- Rename first tab label from `"CREW"` to `"OFFICE"` (`case crew = "OFFICE"`).
- Replace `CrewView(monitor: monitor)` in `tabBody` with `OfficeView(monitor: monitor)`.
- Increase `.defaultSize(width: 540, height: 740)` and `.frame(minWidth: 440, minHeight: 560)` so the Pixel Office + Chat Box feel spacious.
