import Foundation

public enum CrewState: String, Codable, Equatable, Sendable {
    case waiting, working, idle
}

public struct CrewMember: Identifiable, Equatable, Sendable {
    public let id: String
    public let pane: String
    public let whereLoc: String
    public let name: String
    public let cli: String
    public let model: String
    public let state: CrewState
    public let since: Date

    public init(
        id: String,
        pane: String,
        whereLoc: String,
        name: String,
        cli: String,
        model: String,
        state: CrewState,
        since: Date
    ) {
        self.id = id
        self.pane = pane
        self.whereLoc = whereLoc
        self.name = name
        self.cli = cli
        self.model = model
        self.state = state
        self.since = since
    }
}

public struct AccountLimit: Identifiable, Equatable, Codable, Sendable {
    public var id: String { "\(group ?? ""):\(name)" }
    public let group: String?
    public let name: String
    public let pct: Double
    public let resetsAt: String?
    public let off: Bool?

    public init(
        group: String? = nil,
        name: String,
        pct: Double,
        resetsAt: String? = nil,
        off: Bool? = nil
    ) {
        self.group = group
        self.name = name
        self.pct = pct
        self.resetsAt = resetsAt
        self.off = off
    }

    private enum CodingKeys: String, CodingKey { case group, name, pct, resetsAt, off }

    // usage-accounts.json writes resetsAt as an ISO string (Claude, agy) or as a number (Codex: epoch
    // seconds, sometimes ms). Accept both, so one Codex entry cannot break the whole list.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        group = try c.decodeIfPresent(String.self, forKey: .group)
        name = try c.decode(String.self, forKey: .name)
        pct = (try? c.decode(Double.self, forKey: .pct)) ?? 0
        off = try? c.decodeIfPresent(Bool.self, forKey: .off)
        if let s = try? c.decodeIfPresent(String.self, forKey: .resetsAt) {
            resetsAt = s
        } else if let n = try? c.decodeIfPresent(Double.self, forKey: .resetsAt) {
            let secs = n > 1e12 ? n / 1000 : n
            resetsAt = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: secs))
        } else {
            resetsAt = nil
        }
    }
}

public struct UsageAccount: Identifiable, Equatable, Sendable {
    public var id: String { "\(cli):\(account)" }
    public let cli: String
    public let account: String
    public var displayName: String
    public let email: String?
    public let plan: String?
    public let inTmux: Bool
    public let isActiveAgy: Bool
    public let limits: [AccountLimit]

    public init(
        cli: String,
        account: String,
        email: String? = nil,
        plan: String? = nil,
        inTmux: Bool = false,
        isActiveAgy: Bool = false,
        limits: [AccountLimit] = [],
        displayName: String? = nil
    ) {
        self.cli = cli
        self.account = account
        let cleanDisplay = displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.displayName = (cleanDisplay?.isEmpty == false) ? cleanDisplay! : account
        self.email = email
        self.plan = plan
        self.inTmux = inTmux
        self.isActiveAgy = isActiveAgy
        self.limits = limits
    }
}

public struct RoomMessage: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public let who: String
    public let text: String

    public init(
        id: String = UUID().uuidString,
        who: String,
        text: String
    ) {
        self.id = id
        self.who = who
        self.text = text
    }
}

public struct RoomInfo: Equatable, Sendable {
    public let id: String
    public let topic: String
    public let mode: String
    public let status: String
    public let turn: Int
    public let turns: Int
    public let speaking: String
    public let members: [String]
    public let decision: String
    public let summary: String
    public let planPath: String
    public let messages: [RoomMessage]

    public init(
        id: String,
        topic: String = "",
        mode: String = "",
        status: String = "",
        turn: Int = 0,
        turns: Int = 0,
        speaking: String = "",
        members: [String] = [],
        decision: String = "",
        summary: String = "",
        planPath: String = "",
        messages: [RoomMessage] = []
    ) {
        self.id = id
        self.topic = topic
        self.mode = mode
        self.status = status
        self.turn = turn
        self.turns = turns
        self.speaking = speaking
        self.members = members
        self.decision = decision
        self.summary = summary
        self.planPath = planPath
        self.messages = messages
    }
}

public struct MeetingSetup: Codable, Equatable, Sendable {
    public var mode: String
    public var seats: Int
    public var presentStyle: String

    public init(mode: String = "meeting", seats: Int = 4, presentStyle: String = "slides") {
        let cleanMode = mode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.mode = cleanMode.isEmpty ? "meeting" : cleanMode
        self.seats = min(8, max(2, seats))
        let cleanStyle = presentStyle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.presentStyle = (cleanStyle == "talk") ? "talk" : "slides"
    }

    enum CodingKeys: String, CodingKey {
        case mode, seats, presentStyle
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let m = (try? c.decode(String.self, forKey: .mode)) ?? "meeting"
        let s = (try? c.decode(Int.self, forKey: .seats)) ?? 4
        let p = (try? c.decode(String.self, forKey: .presentStyle)) ?? "slides"
        self.init(mode: m, seats: s, presentStyle: p)
    }
}

public struct MacVitals: Equatable, Sendable {
    public let cpuFrac: Double
    public let memFrac: Double
    public let diskUsedFrac: Double
    public let diskFreeGB: Double
    public let battPct: Int?
    public let battState: String
    public let loadAvg: Double
    public let uptime: String
    public let topProc: String

    public init(
        cpuFrac: Double = 0,
        memFrac: Double = 0,
        diskUsedFrac: Double = 0,
        diskFreeGB: Double = 0,
        battPct: Int? = nil,
        battState: String = "",
        loadAvg: Double = 0,
        uptime: String = "",
        topProc: String = ""
    ) {
        self.cpuFrac = cpuFrac
        self.memFrac = memFrac
        self.diskUsedFrac = diskUsedFrac
        self.diskFreeGB = diskFreeGB
        self.battPct = battPct
        self.battState = battState
        self.loadAvg = loadAvg
        self.uptime = uptime
        self.topProc = topProc
    }

    public static let empty = MacVitals()
}

public struct RelayStatus: Equatable, Sendable {
    public let configured: Bool
    public let agentRunning: Bool
    public let lanRunning: Bool
    public let lanMachines: [String]

    public init(
        configured: Bool = false,
        agentRunning: Bool = false,
        lanRunning: Bool = false,
        lanMachines: [String] = []
    ) {
        self.configured = configured
        self.agentRunning = agentRunning
        self.lanRunning = lanRunning
        self.lanMachines = lanMachines
    }

    public static let empty = RelayStatus()
}

public struct WorkerChatMessage: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let isUser: Bool
    public let text: String

    public init(id: String = UUID().uuidString, isUser: Bool, text: String) {
        self.id = id
        self.isUser = isUser
        self.text = text
    }
}

public struct OfficeRoom: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var folder: String
    public var colorIndex: Int
    public var departments: [String]?
    public var hireLimit: Int?

    public init(
        id: String = UUID().uuidString,
        name: String,
        folder: String = "",
        colorIndex: Int = 0,
        departments: [String]? = nil,
        hireLimit: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.folder = folder
        self.colorIndex = colorIndex
        self.departments = departments
        self.hireLimit = hireLimit
    }
}

public struct OfficeWorker: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var role: String
    public var department: String
    public var cli: String
    public var workingDir: String
    public var sessionId: String?
    public var state: CrewState
    public var messages: [WorkerChatMessage]
    public var deskIndex: Int
    public var roomId: String?
    public var account: String
    public var isBoss: Bool
    public var jobPrompt: String
    public var hiredByBoss: Bool?
    public var model: String?

    public init(
        id: String = UUID().uuidString,
        name: String,
        role: String = "Engineer",
        department: String = "ENG",
        cli: String,
        workingDir: String,
        sessionId: String? = nil,
        state: CrewState = .idle,
        messages: [WorkerChatMessage] = [],
        deskIndex: Int = 0,
        roomId: String? = nil,
        account: String = "main",
        isBoss: Bool = false,
        jobPrompt: String = "",
        hiredByBoss: Bool? = nil,
        model: String? = nil
    ) {
        self.isBoss = isBoss
        self.id = id
        self.name = name
        self.role = role
        self.department = department
        self.cli = cli
        self.workingDir = workingDir
        self.sessionId = sessionId
        self.state = state
        self.messages = messages
        self.deskIndex = deskIndex
        self.roomId = roomId
        let trimmedAccount = account.trimmingCharacters(in: .whitespacesAndNewlines)
        self.account = trimmedAccount.isEmpty ? "main" : trimmedAccount
        self.jobPrompt = jobPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        self.hiredByBoss = hiredByBoss
        let trimmedModel = model?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.model = (trimmedModel?.isEmpty == false) ? trimmedModel : nil
    }

    enum CodingKeys: String, CodingKey {
        case id, name, role, department, cli, workingDir, sessionId, state, messages, deskIndex, roomId, account, isBoss, jobPrompt, hiredByBoss, model
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        role = (try? c.decode(String.self, forKey: .role)) ?? "Engineer"
        department = (try? c.decode(String.self, forKey: .department)) ?? "ENG"
        cli = try c.decode(String.self, forKey: .cli)
        workingDir = try c.decode(String.self, forKey: .workingDir)
        sessionId = try? c.decodeIfPresent(String.self, forKey: .sessionId)
        state = (try? c.decode(CrewState.self, forKey: .state)) ?? .idle
        messages = (try? c.decode([WorkerChatMessage].self, forKey: .messages)) ?? []
        deskIndex = (try? c.decode(Int.self, forKey: .deskIndex)) ?? 0
        roomId = try? c.decodeIfPresent(String.self, forKey: .roomId)
        let decodedAccount = (try? c.decodeIfPresent(String.self, forKey: .account))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        account = (decodedAccount?.isEmpty == false) ? decodedAccount! : "main"
        isBoss = (try? c.decodeIfPresent(Bool.self, forKey: .isBoss)) ?? false
        jobPrompt = ((try? c.decodeIfPresent(String.self, forKey: .jobPrompt)) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        hiredByBoss = try? c.decodeIfPresent(Bool.self, forKey: .hiredByBoss)
        let decodedModel = (try? c.decodeIfPresent(String.self, forKey: .model))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        model = (decodedModel?.isEmpty == false) ? decodedModel : nil
    }
}

public enum BossTaskStatus: String, Codable, Sendable { case todo, doing, review, done, failed }

public struct BossTask: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var detail: String
    public var dept: String
    public var cli: String
    public var assigneeId: String?
    public var status: BossTaskStatus
    public var result: String
    public var reviewNote: String
    public var tries: Int

    public init(
        id: String = UUID().uuidString,
        title: String,
        detail: String = "",
        dept: String = "ENG",
        cli: String = "",
        assigneeId: String? = nil,
        status: BossTaskStatus = .todo,
        result: String = "",
        reviewNote: String = "",
        tries: Int = 0
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.dept = dept
        self.cli = cli
        self.assigneeId = assigneeId
        self.status = status
        self.result = result
        self.reviewNote = reviewNote
        self.tries = tries
    }

    enum CodingKeys: String, CodingKey {
        case id, title, detail, dept, cli, assigneeId, assignee, status, result, reviewNote, tries
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        detail = (try? c.decode(String.self, forKey: .detail)) ?? ""
        dept = (try? c.decode(String.self, forKey: .dept)) ?? "ENG"
        cli = (try? c.decode(String.self, forKey: .cli)) ?? ""
        assigneeId = (try? c.decodeIfPresent(String.self, forKey: .assigneeId))
            ?? (try? c.decodeIfPresent(String.self, forKey: .assignee))
        status = (try? c.decode(BossTaskStatus.self, forKey: .status)) ?? .todo
        result = (try? c.decode(String.self, forKey: .result)) ?? ""
        reviewNote = (try? c.decode(String.self, forKey: .reviewNote)) ?? ""
        tries = (try? c.decode(Int.self, forKey: .tries)) ?? 0
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(detail, forKey: .detail)
        try c.encode(dept, forKey: .dept)
        try c.encode(cli, forKey: .cli)
        try c.encodeIfPresent(assigneeId, forKey: .assigneeId)
        try c.encode(status, forKey: .status)
        try c.encode(result, forKey: .result)
        try c.encode(reviewNote, forKey: .reviewNote)
        try c.encode(tries, forKey: .tries)
    }
}

public enum BossProjectStatus: String, Codable, Sendable { case planning, working, reviewing, done, failed }

public struct BossTeamOptions: Codable, Equatable, Sendable {
    public var maxWorkers: Int
    public var workerIds: [String]
    public var allowHire: Bool
    public var maxParallel: Int

    public init(
        maxWorkers: Int = 3,
        workerIds: [String] = [],
        allowHire: Bool = true,
        maxParallel: Int? = nil
    ) {
        let clampedMax = max(1, min(8, maxWorkers))
        self.maxWorkers = clampedMax
        self.workerIds = workerIds
        self.allowHire = allowHire
        let rawParallel = maxParallel ?? min(3, clampedMax)
        self.maxParallel = max(1, min(clampedMax, rawParallel))
    }

    enum CodingKeys: String, CodingKey {
        case maxWorkers, workerIds, allowHire, maxParallel
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let mw = (try? c.decode(Int.self, forKey: .maxWorkers)) ?? 3
        let ids = (try? c.decode([String].self, forKey: .workerIds)) ?? []
        let hire = (try? c.decode(Bool.self, forKey: .allowHire)) ?? true
        let mp = try? c.decodeIfPresent(Int.self, forKey: .maxParallel)
        self.init(maxWorkers: mw, workerIds: ids, allowHire: hire, maxParallel: mp)
    }
}

public struct BossPane: Codable, Equatable, Sendable {
    public var pane: String
    public var name: String
    public var cli: String
    public var role: String
    public var dept: String
    public var isBoss: Bool

    public init(
        pane: String,
        name: String,
        cli: String = "",
        role: String = "",
        dept: String = "",
        isBoss: Bool = false
    ) {
        self.pane = pane
        self.name = name
        self.cli = cli
        self.role = role
        self.dept = dept
        self.isBoss = isBoss
    }

    enum CodingKeys: String, CodingKey {
        case pane, name, cli, role, dept, isBoss
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pane = (try? c.decode(String.self, forKey: .pane)) ?? ""
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        cli = (try? c.decode(String.self, forKey: .cli)) ?? ""
        role = (try? c.decode(String.self, forKey: .role)) ?? ""
        dept = (try? c.decode(String.self, forKey: .dept)) ?? ""
        isBoss = (try? c.decodeIfPresent(Bool.self, forKey: .isBoss)) ?? false
    }
}

public struct BossTmux: Codable, Equatable, Sendable {
    public var session: String
    public var window: String

    public init(session: String = "office", window: String = "") {
        self.session = session
        self.window = window
    }
}

public struct BossProject: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var goal: String
    public var roomId: String?
    public var bossId: String
    public var status: BossProjectStatus
    public var brief: String
    public var tasks: [BossTask]
    public var log: [String]
    public var report: String
    public var team: BossTeamOptions
    public var tmux: BossTmux?
    public var panes: [BossPane]
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: String = UUID().uuidString,
        goal: String,
        roomId: String? = nil,
        bossId: String = "",
        status: BossProjectStatus = .planning,
        brief: String = "",
        tasks: [BossTask] = [],
        log: [String] = [],
        report: String = "",
        team: BossTeamOptions = .init(),
        tmux: BossTmux? = nil,
        panes: [BossPane] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.goal = goal
        self.roomId = roomId
        self.bossId = bossId
        self.status = status
        self.brief = brief
        self.tasks = tasks
        self.log = log
        self.report = report
        self.team = team
        self.tmux = tmux
        self.panes = panes
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, goal, roomId, bossId, status, brief, tasks, log, report, team, tmux, panes, createdAt, updatedAt
    }

    private static func decodeFlexibleDate(_ c: KeyedDecodingContainer<CodingKeys>, key: CodingKeys) -> Date? {
        if let d = try? c.decode(Date.self, forKey: key) { return d }
        if let num = try? c.decode(Double.self, forKey: key) {
            return Date(timeIntervalSince1970: num > 1e12 ? num / 1000.0 : num)
        }
        if let str = try? c.decode(String.self, forKey: key) {
            let isoFrac = ISO8601DateFormatter()
            isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = isoFrac.date(from: str) { return d }
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime]
            return iso.date(from: str)
        }
        return nil
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        goal = try c.decode(String.self, forKey: .goal)
        roomId = try? c.decodeIfPresent(String.self, forKey: .roomId)
        bossId = (try? c.decode(String.self, forKey: .bossId)) ?? ""
        status = (try? c.decode(BossProjectStatus.self, forKey: .status)) ?? .planning
        brief = (try? c.decode(String.self, forKey: .brief)) ?? ""
        tasks = (try? c.decode([BossTask].self, forKey: .tasks)) ?? []
        log = (try? c.decode([String].self, forKey: .log)) ?? []
        report = (try? c.decode(String.self, forKey: .report)) ?? ""
        team = (try? c.decodeIfPresent(BossTeamOptions.self, forKey: .team)) ?? BossTeamOptions()
        tmux = try? c.decodeIfPresent(BossTmux.self, forKey: .tmux)
        panes = (try? c.decodeIfPresent([BossPane].self, forKey: .panes)) ?? []
        createdAt = Self.decodeFlexibleDate(c, key: .createdAt) ?? Date()
        updatedAt = Self.decodeFlexibleDate(c, key: .updatedAt) ?? Date()
    }
}

public enum OfficeDepartments {
    public static let all: [String] = ["ENG", "DESIGN", "QA", "OPS", "RESEARCH"]

    public static func label(_ d: String) -> String {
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

    public static func colorIndex(_ d: String) -> Int {
        let up = d.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if let idx = all.firstIndex(of: up) { return idx }
        let sum = up.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return 1 + (sum % 5)
    }
}

public struct TeamPane: Codable, Identifiable, Equatable, Sendable {
    public var pane: String
    public var name: String
    public var cli: String
    public var model: String
    public var role: String
    public var session: String
    public var window: String
    public var cwd: String
    public var id: String { pane }

    private enum CodingKeys: String, CodingKey {
        case pane, name, cli, model, role, session, window, cwd
    }

    public init(
        pane: String,
        name: String,
        cli: String,
        model: String,
        role: String,
        session: String = "",
        window: String = "",
        cwd: String = ""
    ) {
        self.pane = pane
        self.name = name
        self.cli = cli
        self.model = model
        self.role = role
        self.session = session
        self.window = window
        self.cwd = cwd
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pane = try c.decode(String.self, forKey: .pane)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        cli = (try? c.decodeIfPresent(String.self, forKey: .cli)) ?? ""
        model = (try? c.decodeIfPresent(String.self, forKey: .model)) ?? ""
        role = (try? c.decodeIfPresent(String.self, forKey: .role)) ?? ""
        session = (try? c.decodeIfPresent(String.self, forKey: .session)) ?? ""
        window = (try? c.decodeIfPresent(String.self, forKey: .window)) ?? ""
        cwd = (try? c.decodeIfPresent(String.self, forKey: .cwd)) ?? ""
    }
}

public struct PaneProc: Codable, Identifiable, Equatable, Sendable {
    public var pid: Int
    public var etime: String
    public var secs: Int
    public var cpu: Double
    public var memMB: Double
    public var cmd: String
    public var id: Int { pid }

    private enum CodingKeys: String, CodingKey {
        case pid, etime, secs, cpu, memMB, cmd
    }

    public init(pid: Int, etime: String, secs: Int, cpu: Double, memMB: Double, cmd: String) {
        self.pid = pid
        self.etime = etime
        self.secs = secs
        self.cpu = cpu
        self.memMB = memMB
        self.cmd = cmd
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let n = try? c.decode(Int.self, forKey: .pid) {
            pid = n
        } else if let s = try? c.decode(String.self, forKey: .pid), let n = Int(s) {
            pid = n
        } else {
            pid = 0
        }
        etime = (try? c.decodeIfPresent(String.self, forKey: .etime)) ?? ""
        if let s = try? c.decode(Int.self, forKey: .secs) {
            secs = s
        } else if let d = try? c.decode(Double.self, forKey: .secs) {
            secs = Int(d)
        } else {
            secs = 0
        }
        cpu = (try? c.decodeIfPresent(Double.self, forKey: .cpu)) ?? 0
        memMB = (try? c.decodeIfPresent(Double.self, forKey: .memMB)) ?? 0
        cmd = (try? c.decodeIfPresent(String.self, forKey: .cmd)) ?? ""
    }
}

public struct PaneStats: Codable, Identifiable, Equatable, Sendable {
    public var pane: String
    public var name: String
    public var cpu: Double
    public var memMB: Double
    public var procs: [PaneProc]
    public var id: String { pane }

    private enum CodingKeys: String, CodingKey {
        case pane, name, cpu, memMB, procs
    }

    public init(pane: String, name: String, cpu: Double, memMB: Double, procs: [PaneProc] = []) {
        self.pane = pane
        self.name = name
        self.cpu = cpu
        self.memMB = memMB
        self.procs = procs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pane = try c.decode(String.self, forKey: .pane)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        cpu = (try? c.decodeIfPresent(Double.self, forKey: .cpu)) ?? 0
        memMB = (try? c.decodeIfPresent(Double.self, forKey: .memMB)) ?? 0
        procs = (try? c.decodeIfPresent([PaneProc].self, forKey: .procs)) ?? []
    }
}

public struct MacLoad: Codable, Equatable, Sendable {
    public var load1: Double
    public var memFreePct: Double
    public var swapUsedMB: Double

    public static let empty = MacLoad(load1: 0, memFreePct: 0, swapUsedMB: 0)

    private enum CodingKeys: String, CodingKey {
        case load1, memFreePct, swapUsedMB
    }

    public init(load1: Double, memFreePct: Double, swapUsedMB: Double) {
        self.load1 = load1
        self.memFreePct = memFreePct
        self.swapUsedMB = swapUsedMB
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        load1 = (try? c.decodeIfPresent(Double.self, forKey: .load1)) ?? 0
        memFreePct = (try? c.decodeIfPresent(Double.self, forKey: .memFreePct)) ?? 0
        swapUsedMB = (try? c.decodeIfPresent(Double.self, forKey: .swapUsedMB)) ?? 0
    }
}

public struct DeskStats: Codable, Equatable, Sendable {
    public var panes: [PaneStats]
    public var mac: MacLoad

    public static let empty = DeskStats(panes: [], mac: .empty)

    private enum CodingKeys: String, CodingKey {
        case panes, mac
    }

    public init(panes: [PaneStats], mac: MacLoad) {
        self.panes = panes
        self.mac = mac
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        panes = (try? c.decodeIfPresent([PaneStats].self, forKey: .panes)) ?? []
        mac = (try? c.decodeIfPresent(MacLoad.self, forKey: .mac)) ?? .empty
    }
}

public struct BoardTask: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var worker: String
    public var status: String
    public var title: String
    public var at: Double
    public var doneAt: Double?
    public var result: String

    public var atDate: Date {
        Date(timeIntervalSince1970: at > 1e12 ? at / 1000.0 : at)
    }

    public var doneAtDate: Date? {
        guard let doneAt else { return nil }
        return Date(timeIntervalSince1970: doneAt > 1e12 ? doneAt / 1000.0 : doneAt)
    }

    private enum CodingKeys: String, CodingKey {
        case id, worker, status, title, at, doneAt, result
    }

    public init(
        id: String,
        worker: String,
        status: String,
        title: String,
        at: Double,
        doneAt: Double? = nil,
        result: String = ""
    ) {
        self.id = id
        self.worker = worker
        self.status = status
        self.title = title
        self.at = at
        self.doneAt = doneAt
        self.result = result
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        worker = (try? c.decodeIfPresent(String.self, forKey: .worker)) ?? ""
        status = (try? c.decodeIfPresent(String.self, forKey: .status)) ?? "open"
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        at = (try? c.decodeIfPresent(Double.self, forKey: .at)) ?? 0
        doneAt = try? c.decodeIfPresent(Double.self, forKey: .doneAt)
        result = (try? c.decodeIfPresent(String.self, forKey: .result)) ?? ""
    }
}

public struct PresetWorker: Codable, Identifiable, Equatable, Sendable {
    public var cli: String
    public var model: String
    public var name: String
    public var id: String { "\(cli):\(name):\(model)" }

    private enum CodingKeys: String, CodingKey {
        case cli, model, name
    }

    public init(cli: String, model: String = "", name: String = "") {
        self.cli = cli
        self.model = model
        self.name = name
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cli = (try? c.decodeIfPresent(String.self, forKey: .cli)) ?? "claude"
        model = (try? c.decodeIfPresent(String.self, forKey: .model)) ?? ""
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
    }
}

public struct TeamPreset: Codable, Identifiable, Equatable, Sendable {
    public var name: String
    public var hostModel: String
    public var dir: String
    public var workers: [PresetWorker]
    public var id: String { name }

    private enum CodingKeys: String, CodingKey {
        case name, hostModel, dir, workers
    }

    public init(name: String, hostModel: String = "sonnet", dir: String = "~", workers: [PresetWorker] = []) {
        self.name = name
        self.hostModel = hostModel
        self.dir = dir
        self.workers = workers
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        hostModel = (try? c.decodeIfPresent(String.self, forKey: .hostModel)) ?? "sonnet"
        dir = (try? c.decodeIfPresent(String.self, forKey: .dir)) ?? "~"
        workers = (try? c.decodeIfPresent([PresetWorker].self, forKey: .workers)) ?? []
    }
}

public struct SkillInfo: Codable, Identifiable, Equatable, Sendable {
    public var name: String
    public var description: String
    public var home: String
    public var `in`: [String: Bool]
    public var id: String { name }

    private enum CodingKeys: String, CodingKey {
        case name, description, home
        case `in` = "in"
    }

    public init(name: String, description: String = "", home: String = "", in targets: [String: Bool] = [:]) {
        self.name = name
        self.description = description
        self.home = home
        self.in = targets
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        description = (try? c.decodeIfPresent(String.self, forKey: .description)) ?? ""
        home = (try? c.decodeIfPresent(String.self, forKey: .home)) ?? ""
        self.in = (try? c.decodeIfPresent([String: Bool].self, forKey: .in)) ?? [:]
    }
}

public struct TmuxMember: Codable, Identifiable, Equatable, Sendable {
    public var name: String
    public var pane: String
    public var cli: String
    public var model: String
    public var role: String
    public var state: String
    public var since: Date
    public var session: String
    public var id: String { pane }

    private enum CodingKeys: String, CodingKey {
        case name, pane, cli, model, role, state, since, session
    }

    public init(
        name: String,
        pane: String,
        cli: String,
        model: String = "",
        role: String = "worker",
        state: String = "idle",
        since: Date = Date(),
        session: String = ""
    ) {
        self.name = name
        self.pane = pane
        self.cli = cli
        self.model = model
        self.role = role
        self.state = state
        self.since = since
        self.session = session
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        pane = try c.decode(String.self, forKey: .pane)
        cli = (try? c.decodeIfPresent(String.self, forKey: .cli)) ?? ""
        model = (try? c.decodeIfPresent(String.self, forKey: .model)) ?? ""
        role = (try? c.decodeIfPresent(String.self, forKey: .role)) ?? "worker"
        state = (try? c.decodeIfPresent(String.self, forKey: .state)) ?? "idle"
        since = (try? c.decodeIfPresent(Date.self, forKey: .since)) ?? Date()
        session = (try? c.decodeIfPresent(String.self, forKey: .session)) ?? ""
    }
}
