# AILinkMac Specification (`~/.claude/mods/ai-link/ai-mac/`)

## 1. Shared `AILinkMacCore` Public API Contract

```swift
import Foundation

public enum CrewState: String, Codable, Equatable {
    case waiting, working, idle
}

public struct CrewMember: Identifiable, Equatable {
    public let id: String
    public let pane: String
    public let whereLoc: String
    public let name: String
    public let cli: String
    public let model: String
    public let state: CrewState
    public let since: Date

    public init(id: String, pane: String, whereLoc: String, name: String, cli: String, model: String, state: CrewState, since: Date)
}

public struct AccountLimit: Identifiable, Equatable, Codable {
    public var id: String { "\(group ?? ""):\(name)" }
    public let group: String?
    public let name: String
    public let pct: Double
    public let resetsAt: String?
    public let off: Bool?

    public init(group: String?, name: String, pct: Double, resetsAt: String?, off: Bool?)
}

public struct UsageAccount: Identifiable, Equatable {
    public var id: String { "\(cli):\(account)" }
    public let cli: String
    public let account: String
    public let inTmux: Bool
    public let isActiveAgy: Bool
    public let limits: [AccountLimit]

    public init(cli: String, account: String, inTmux: Bool, isActiveAgy: Bool, limits: [AccountLimit])
}

public struct RoomMessage: Identifiable, Equatable {
    public let id: String
    public let who: String
    public let text: String

    public init(id: String, who: String, text: String)
}

public struct RoomInfo: Equatable {
    public let id: String
    public let topic: String
    public let mode: String
    public let status: String
    public let speaking: String
    public let turn: Int
    public let turns: Int
    public let members: [String]
    public let summary: String
    public let decision: String
    public let planPath: String
    public let messages: [RoomMessage]

    public init(id: String, topic: String, mode: String, status: String, speaking: String, turn: Int, turns: Int, members: [String], summary: String, decision: String, planPath: String, messages: [RoomMessage])
}

public struct MacVitals: Equatable {
    public let cpuFrac: Double
    public let memFrac: Double
    public let diskUsedFrac: Double
    public let diskFreeGB: Double
    public let battPct: Int?
    public let battState: String
    public let loadAvg: Double
    public let uptime: String
    public let topProc: String

    public init(cpuFrac: Double, memFrac: Double, diskUsedFrac: Double, diskFreeGB: Double, battPct: Int?, battState: String, loadAvg: Double, uptime: String, topProc: String)
    public static let empty: MacVitals
}

public struct RelayStatus: Equatable {
    public let configured: Bool
    public let agentRunning: Bool
    public let lanRunning: Bool
    public let lanMachines: [String]

    public init(configured: Bool, agentRunning: Bool, lanRunning: Bool, lanMachines: [String])
    public static let empty: RelayStatus
}

public enum Parsers {
    public static func isValidAccountName(_ name: String) -> Bool
    public static func nextAccountName(existing: [String]) -> String
    public static func accountCliArg(_ account: String) -> String
    public static func accountLaunchCommand(cli: String, account: String) -> String
    public static func parseAgyKeychain(_ dumpText: String) -> [String]
    public static func detectPaneState(text: String, prevHash: String?) -> (state: CrewState, hash: String)
    public static func parseVmStat(_ output: String, totalBytes: UInt64) -> Double
    public static func parseDf(_ output: String) -> (freeGB: Double, usedFrac: Double)?
    public static func parseBattery(_ output: String) -> (pct: Int, state: String)?
    public static func formatAgo(_ since: Date, now: Date = Date()) -> String
    public static func formatShortReset(_ resetsAt: String?, now: Date = Date()) -> String
}

@MainActor
public final class LinkMonitor: ObservableObject {
    @Published public var crew: [CrewMember]
    @Published public var accounts: [UsageAccount]
    @Published public var room: RoomInfo?
    @Published public var vitals: MacVitals
    @Published public var relay: RelayStatus
    @Published public var flashMessage: String?
    @Published public var lastUpdated: Date

    public init()
    public func start()
    public func stop()
    public func refreshNow()
    public func focusPane(_ member: CrewMember)
    public func approvePane(_ member: CrewMember)
    public func openAccount(cli: String, account: String, inNewWindow: Bool = false)
    public func createAndOpenAccount(cli: String, name: String, inNewWindow: Bool = false) -> String?
    public func removeAccount(cli: String, account: String) -> String?
    public func suggestedNextAccount(for cli: String) -> String
    public func jumpToRoom()
    public func openPlanFile(_ path: String)
}
```

---

## 2. Worker `agy-568b` (task `t1d37`)
Owns **ONLY**:
1. `Package.swift` (`// swift-tools-version: 5.9`, `platforms: [.macOS(.v14)]`, library target `AILinkMacCore`, executable target `AILinkMacApp` depending on `AILinkMacCore`, testTarget `AILinkMacCoreTests` depending on `AILinkMacCore`).
2. `Sources/AILinkMacCore/Models.swift`
3. `Sources/AILinkMacCore/Parsers.swift`
4. `Sources/AILinkMacCore/LinkMonitor.swift`
5. `Tests/AILinkMacCoreTests/CoreTests.swift`

Do **NOT** touch `Sources/AILinkMacApp/` or `Scripts/`.
- Reference `~/.claude/mods/ai-link/link-bridge/{accounts,radar,room}.mjs` for exact file formats (`~/.ai-link/peers/*.json`, `~/.ai-link/usage-accounts.json`, `~/.ai-accounts/{claude,codex,agy}`, `~/.ai-link/rooms/*/room.json`, `~/.ai-link/cloud.json`).
- `accountLaunchCommand(cli: "claude", ...)` **MUST** use shell `unset CLAUDECODE CLAUDE_CODE_CHILD_SESSION CLAUDE_CODE_SESSION_ID CLAUDE_CODE_SESSION_ATTENDED CLAUDE_CODE_ENTRYPOINT;` (NOT `env -u`) before `LINK_CLI=claude claude ...` so zsh runs the `~/.zshrc` `claude()` function.
- `focusPane(_:)` selects the tmux window & pane and activates Terminal.app.
- `approvePane(_:)` runs `tmux send-keys -t <pane> Enter`.
- Run shell processes off the main actor (background `Task`/`Process` with `PATH` including `/opt/homebrew/bin:/Users/peemaimac/.local/bin:/usr/local/bin:/usr/bin:/bin`).
- Verify `AILinkMacCore` compiles cleanly and `swift test --filter AILinkMacCoreTests` passes (if `AILinkMacApp` files are ready), then report via `link_report`.

---

## 3. Worker `agy-pixel` (task `t9ffc`)
Owns **ONLY** the 6 files in `Sources/AILinkMacApp/` (do **NOT** touch `Package.swift`, `Sources/AILinkMacCore/`, `Tests/`, or `Scripts/`):

1. `PixelTheme.swift`: Minimal dark pixel RPG / PICO-8 design system.
   - Palette: `bg=#10131C`, `surface=#171C28`, `surfaceHover=#1E2536`, `border=#2D3750`, `borderBright=#4B5B82`, `shadow=#07090F`, `textPrimary=#EDF2FF`, `textMuted=#8A96B5`, `coral=#FF6B5A` (Claude), `mint=#4ADE80` (Codex), `sky=#52A8FF` (agy), `lavender=#B794F6` (other), `gold=#FBBF24` (working), `crimson=#FF4D6D` (needs you).
   - Reusable views: `PixelCard` (0px corners, 2px solid border, 2px hard offset shadow), `PixelButton` (compact crisp pixel button with press state), `PixelBadge` (tiny uppercase monospaced tag), `PixelBar` (segmented 10-block RPG HP/MP bar, color shifts green→gold→crimson), `PixelIcon` (crisp 8x8 integer-grid `Canvas` pixel icons for crew, accounts, room, vitals, plus, play, check, refresh).
2. `PixelSprites.swift`: Crisp integer-grid `Canvas` 12x12 pixel-art mascot sprites for Claude (coral cute rounded bot), Codex (mint boxy terminal bot), agy (sky-blue starry bot), and Other (lavender bot). Animate via `TimelineView(.periodic(from: .now, by: 0.45))`: idle subtle blink, working 1-pixel bounce + sparkle pixel, waiting pulsing crimson `!` badge above head.
3. `CrewAndAccountsViews.swift`:
   - `CrewView(monitor: LinkMonitor, onNewAccount: () -> Void)`: Minimal list of live `CrewMember` pixel cards (animated `PixelSprite`, name, cli/pane badge, model/whereLoc, `Parsers.formatAgo(m.since)`, state badge). Clicking card calls `monitor.focusPane(m)`. Waiting cards show a bold crimson `OK` `PixelButton` calling `monitor.approvePane(m)`. Top header has `+ NEW` button calling `onNewAccount`. Clean empty state with pixel mascot when no crew.
   - `AccountsView(monitor: LinkMonitor, showNewSheet: Binding<Bool>)`: Grouped by `CLAUDE` / `CODEX` / `AGY`. Each `UsageAccount` shows live dot, name, active badge, segmented `PixelBar` per `AccountLimit` (with `FULL` + `Parsers.formatShortReset` when `>=100%`, `OFF` when `off == true`), `PANE` button (`openAccount(..., inNewWindow: false)`), `WIN` button (`openAccount(..., inNewWindow: true)`), and subtle delete `×` with inline confirm for non-`main` accounts. Includes prominent `+ NEW ACCOUNT` `PixelButton` opening a crisp pixel inline/sheet creator: CLI selector pills (`CLAUDE` / `CODEX` / `AGY`), name `TextField` pre-filled with `monitor.suggestedNextAccount(for: cli)`, inline validation error, `CREATE IN PANE` and `CREATE IN WIN` buttons calling `monitor.createAndOpenAccount`.
4. `RoomAndVitalsViews.swift`:
   - `RoomView(monitor: LinkMonitor)`: Shows `monitor.room` (topic, mode badge, status, turn count, animated speaking mascot sprite, members list, recent messages or summary, GO/NO-GO decision badge, `JUMP TO ROOM` button calling `monitor.jumpToRoom()`, and `OPEN PLAN` button calling `monitor.openPlanFile` if `planPath` non-empty). Clean empty state if no room.
   - `VitalsView(monitor: LinkMonitor)`: Minimal RPG HUD with `PixelBar`s for CPU, MEM, DISK (with free GB), BATT (if present), plus load/uptime/topProc, and `LINK STATUS` card showing Phone Relay (`configured`/`agentRunning`) and LAN (`lanRunning` + `lanMachines`).
5. `MenuBarView.swift`: Ultra-compact pixel popover (width 300) for `MenuBarExtra`: top header + waiting count, up to 6 `CrewMember` rows (tiny pixel sprite, name, 1-click `OK` approve if waiting or jump on click), quick `+ OPEN ACCOUNT` row, `OPEN WINDOW` button (using `@Environment(\.openWindow)`), and `QUIT` button.
6. `AILinkMacApp.swift`: `@main struct AILinkMacApp: App` with `@StateObject private var monitor = LinkMonitor()`, `WindowGroup("AI Link", id: "main")` (defaultSize width: 470, height: 660, minWidth: 380, minHeight: 500, dark `colorScheme`, `.hiddenTitleBar` window style, minimal 4-tab pixel nav bar `CREW | ACCTS | ROOM | MAC` + flash toast banner + refresh button; calls `monitor.start()` on appear) AND `MenuBarExtra` with dynamic pixel label (showing `!N` if any waiting, else crew count) rendering `MenuBarView`.
