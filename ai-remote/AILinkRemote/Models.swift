import Foundation

struct WatchdogStatus: Codable, Equatable {
    let state: String
    let reason: String
    let since: Double?
    let snippet: String?
}

struct PeerInfo: Codable, Identifiable, Equatable {
    let id: String
    let name: String
    let cli: String
    let cwd: String
    let remote: Bool
    let machine: String
    let pane: String
    let isHost: Bool
    let seen: Double
    let watchdog: WatchdogStatus?
    /// "working", "idle" or "waiting" (a permission prompt), from the Mac's cloud agent.
    var state: String? = nil
    /// The last lines of the session's screen, plain text, for the grid square.
    var tail: String? = nil
    var openTasks: Int? = nil
}

/// A task from the Tasks tab (or a link board task from the LAN server: all fields are optional).
struct TaskInfo: Codable, Identifiable, Equatable {
    let id: String
    var text: String? = nil
    var to: String? = nil
    var toName: String? = nil
    var status: String? = nil
    var at: Double? = nil
    var doneAt: Double? = nil
    var summary: String? = nil
    var files: [String]? = nil
    var urls: [String]? = nil
    var notes: String? = nil
    var tail: String? = nil
    var hasPreview: Bool? = nil
}

struct UsageLimit: Codable, Equatable, Identifiable {
    let kind: String
    let percentUsed: Double
    let resetsAt: Double?
    var id: String { kind }
}

struct UsageSession: Codable, Equatable, Identifiable {
    let id: String
    let name: String
    let model: String
    let effort: String
    let ctxPct: Double
    let ctxUsed: Double
    let ctxLimit: Double
    let costUsd: Double?
    let at: Double?
}

/// One limit of one account: "5h", "wk", "mo" (Codex month), "gem" / "c+g" (agy model groups).
struct AccountLimit: Codable, Equatable, Identifiable {
    let name: String
    let pct: Double
    let resetsAt: Double?
    /// agy only: the model group ("gem", "c+g"); off = agy has switched this window off.
    var group: String? = nil
    var off: Bool? = nil
    var id: String { "\(group ?? "")-\(name)" }
}

/// A Claude, Codex or agy sign-in on the Mac (main, 2, work ...). inTmux: an AI is running on it in tmux now.
struct UsageAccount: Codable, Equatable, Identifiable {
    let cli: String
    let account: String
    let inTmux: Bool
    let at: Double?
    let limits: [AccountLimit]
    var id: String { "\(cli):\(account)" }
    var label: String { account == "main" ? cli.capitalized : "\(cli.capitalized) · \(account)" }
}

struct UsageInfo: Codable, Equatable {
    let limits: [UsageLimit]
    let sessions: [UsageSession]
    let updatedAt: Double?
    var accounts: [UsageAccount]? = nil
}

struct StatusResponse: Codable {
    let machine: String
    let mid: String
    let httpPort: Int
    let peers: [PeerInfo]
    let tasks: [TaskInfo]
    let updatedAt: Double
    var usage: UsageInfo? = nil
}

struct PaneResponse: Codable {
    let id: String
    let name: String
    let pane: String
    let output: String
}

struct PromptPayload: Codable {
    let to: String
    let text: String
    let kind: String
    let fromName: String
}

struct TaskPayload: Codable {
    let to: String
    let text: String
    let cli: String
}

struct TaskCreated: Codable {
    let ok: Bool
    let id: String
}

struct PreviewResponse: Codable {
    let id: String
    let data: String
}

struct PromptDelivery: Codable {
    let id: String
    let name: String
    let via: String
}

struct PromptResponse: Codable {
    let ok: Bool
    let delivered: [PromptDelivery]
}

struct NudgePayload: Codable {
    let action: String
}
