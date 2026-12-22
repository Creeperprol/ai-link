import Foundation

struct Machine: Codable, Identifiable, Equatable, Hashable {
    let mid: String
    let machine: String
    let online: Bool
    let peerCount: Int
    var id: String { mid }
}

struct WatchdogStatus: Codable, Equatable, Hashable {
    let state: String
    let reason: String
    let since: Double?
    let snippet: String?
}

struct PeerInfo: Codable, Identifiable, Equatable, Hashable {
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
    /// Optional tmux session/window name/id if provided by the relay.
    var session: String? = nil
    var window: String? = nil
    var windowName: String? = nil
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
    var cli: String? = nil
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
    var email: String? = nil
    var plan: String? = nil
    var displayName: String? = nil
    var isActiveAgy: Bool? = nil
    var id: String { "\(cli):\(account)" }
    var label: String { account == "main" ? cli.capitalized : "\(cli.capitalized) · \(account)" }
}

struct UsageInfo: Codable, Equatable {
    let limits: [UsageLimit]
    let sessions: [UsageSession]
    let updatedAt: Double?
    var accounts: [UsageAccount]? = nil
}

// MARK: - AI Link Rooms (room.mjs meetings)

struct RoomMember: Codable, Equatable, Identifiable {
    let name: String
    let cli: String
    let pane: String
    var id: String { pane.isEmpty ? name : "\(name):\(pane)" }
}

struct RoomLine: Codable, Equatable, Identifiable {
    let who: String
    let text: String
    var id: String { "\(who):\(text.hashValue)" }

    enum CodingKeys: String, CodingKey {
        case who, text
    }
}

struct RoomSummary: Codable, Identifiable, Equatable {
    let id: String
    let mode: String
    let topic: String
    let status: String
    var speaking: String? = nil
    let turn: Int
    let turns: Int
    let members: [RoomMember]
    let messages: [RoomLine]
    var decision: String? = nil
    var plan: String? = nil
    let updatedAt: Double
}

struct TeamPane: Codable, Identifiable, Equatable, Hashable {
    let pane: String
    var name: String
    var cli: String
    var model: String
    var role: String
    var session: String? = nil
    var window: String? = nil
    var id: String { pane }

    enum CodingKeys: String, CodingKey {
        case pane, name, cli, model, role, session, window
    }

    init(pane: String, name: String, cli: String, model: String, role: String, session: String? = nil, window: String? = nil) {
        self.pane = pane
        self.name = name
        self.cli = cli
        self.model = model
        self.role = role
        self.session = session
        self.window = window
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pane = try c.decode(String.self, forKey: .pane)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        cli = try c.decodeIfPresent(String.self, forKey: .cli) ?? ""
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
        role = try c.decodeIfPresent(String.self, forKey: .role) ?? "worker"
    }
}

struct StatusResponse: Codable {
    let machine: String
    let mid: String
    let httpPort: Int
    let peers: [PeerInfo]
    let tasks: [TaskInfo]
    let updatedAt: Double
    var usage: UsageInfo? = nil
    var rooms: [RoomSummary]? = nil
    var boss: [BossProjectSummary]? = nil
    var studios: [OfficeStudio]? = nil
    var files: [ReceivedFileSummary]? = nil
    var team: [TeamPane]? = nil
    var teamModels: [String: [String]]? = nil
}

struct ReceivedFileSummary: Codable, Identifiable, Equatable {
    let name: String
    let size: Int
    let path: String
    let at: Double
    let ok: Bool
    var id: String { "\(at):\(name):\(path)" }
}

enum FileTargetKind: String, Codable, Hashable {
    case studio
    case session
    case inbox
}

struct FileTarget: Codable, Equatable, Hashable {
    let kind: FileTargetKind
    var id: String? = nil
}

struct FileStartPayload: Codable {
    let name: String
    let size: Int
    let target: FileTarget
    var note: String? = nil
}

struct FileStartResponse: Codable {
    let fid: String
}

struct FileDonePayload: Codable {
    let chunks: Int
}

struct OfficeStudioWorker: Codable, Identifiable, Equatable, Hashable {
    let name: String
    let cli: String
    var dept: String
    let state: String
    let isBoss: Bool
    var id: String { name }
}

struct OfficeStudio: Codable, Identifiable, Equatable, Hashable {
    let id: String
    var name: String
    var folder: String
    let colorIndex: Int
    var departments: [String]? = nil
    var workers: [OfficeStudioWorker]

    var resolvedDepartments: [String] {
        let clean = (departments ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
            .filter { !$0.isEmpty }
        var seen: Set<String> = []
        let deduped = clean.filter { seen.insert($0).inserted }
        return deduped.isEmpty ? ["ENG"] : Array(deduped.prefix(5))
    }
}

enum OfficeDepartments {
    static let all: [String] = ["ENG", "DESIGN", "QA", "OPS", "RESEARCH"]

    static func label(_ d: String) -> String {
        switch d.uppercased() {
        case "ENG": return "Engineering"
        case "DESIGN": return "Design"
        case "QA": return "QA / Testing"
        case "OPS": return "Ops"
        case "RESEARCH": return "Research"
        default:
            let clean = d.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? "Department" : clean.capitalized
        }
    }

    static func colorIndex(_ d: String) -> Int {
        let up = d.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if let idx = all.firstIndex(of: up) { return idx }
        let sum = up.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return 1 + (sum % 5)
    }
}

struct BossTaskSummary: Codable, Identifiable, Equatable {
    let title: String
    let status: String
    let assignee: String
    var id: String { "\(title):\(assignee)" }
}

struct BossProjectSummary: Codable, Identifiable, Equatable {
    let id: String
    let goal: String
    let status: String
    let brief: String
    let report: String
    let tasks: [BossTaskSummary]
    let log: [String]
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

struct RoomActionPayload: Codable {
    let action: String
    var room: String? = nil
    var text: String? = nil
    var topic: String? = nil
    var mode: String? = nil
    var panes: [String]? = nil
    var rounds: Int? = nil
}

struct RoomActionResponse: Codable {
    let ok: Bool
    var id: String? = nil
    var error: String? = nil
}

struct BossGoalPayload: Codable {
    let action: String
    let goal: String
}

struct StudioAddPayload: Codable {
    let action: String
    let name: String
    let folder: String?
}

struct StudioActionPayload: Codable {
    let action: String
    var id: String? = nil
    var name: String? = nil
    var folder: String? = nil
    var dept: String? = nil
    var delta: Int? = nil
}

struct TeamActionArgs: Codable, Equatable {
    var pane: String? = nil
    var model: String? = nil
    var cli: String? = nil
    var name: String? = nil
    var workers: Int? = nil
    var mix: String? = nil
    var dir: String? = nil
    var session: String? = nil
}

struct TeamActionPayload: Codable {
    let kind: String
    let action: String
    var machine: String? = nil
    var pane: String? = nil
    var model: String? = nil
    var cli: String? = nil
    var name: String? = nil
    var workers: Int? = nil
    var mix: String? = nil
    var dir: String? = nil
    var session: String? = nil
}

// MARK: - Studio Grouping (tmux session window)

struct StudioGroup: Identifiable, Hashable {
    let id: String
    let machine: String
    let title: String
    let subtitle: String
    let colorIndex: Int
    let peers: [PeerInfo]

    var hasWaiting: Bool {
        peers.contains { $0.state == "waiting" }
    }

    var workingCount: Int {
        peers.filter { $0.state == "working" }.count
    }
}
