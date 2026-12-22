import AppKit
import Combine
import Darwin
import Foundation

@MainActor
public final class LinkMonitor: ObservableObject {
    @Published public var accounts: [UsageAccount] = []
    @Published public var room: RoomInfo? = nil
    @Published public var vitals: MacVitals = MacVitals()
    @Published public var relay: RelayStatus = RelayStatus()
    @Published public var flashMessage: String? = nil
    @Published public var lastUpdated: Date = Date()
    @Published public var officeWorkers: [OfficeWorker] = []
    @Published public var selectedOfficeWorkerId: String? = nil
    @Published public var officeRooms: [OfficeRoom] = []
    @Published public var selectedRoomId: String? = nil
    @Published public var recentFolders: [String] = []
    @Published public var bossProjects: [BossProject] = []
    @Published public var meetingSetup: MeetingSetup = MeetingSetup()
    @Published public var presentationSlideIndex: Int = 0
    @Published public var teamPanes: [TeamPane] = []
    @Published public var teamModels: [String: [String]] = [:]
    @Published public var deskStats: DeskStats = .empty
    @Published public var deskBoard: [BoardTask] = []
    @Published public var teamPresets: [TeamPreset] = []
    @Published public var skills: [SkillInfo] = []
    @Published public var sharedRules: String = ""
    @Published public var terminalText: String = ""
    @Published public var tmuxTeam: [TmuxMember] = []
    @Published public var tmuxPaneCwds: [String: String] = [:]
    @Published public var tmuxDepartments: [String: String] = [:]
    @Published public var liveTmuxCaptures: [String: String] = [:]

    public var deskVisible: Bool = false {
        didSet {
            if !deskVisible {
                stopDeskPolling()
            } else if !oldValue {
                startDeskPollingIfNeeded()
            }
        }
    }

    public typealias OfficeProcessRunner = @Sendable (_ script: String, _ args: [String], _ linkHome: URL) -> Void
    /// Injectable for tests; nil = run `node office.mjs <args>` via Process.
    public var officeProcessRunner: OfficeProcessRunner? = nil
    public typealias PaneCaptureRunner = @Sendable (_ pane: String) -> String
    /// Injectable for tests; nil = run `tmux capture-pane -p -t <pane>`.
    public var paneCaptureRunner: PaneCaptureRunner? = nil
    public var officeScriptPath: String = ""
    public var teamScriptPath: String = ""

    public var allWorkers: [OfficeWorker] {
        let order: [CrewState: Int] = [.waiting: 0, .working: 1, .idle: 2]
        return officeWorkers.sorted { lhs, rhs in
            let lo = order[lhs.state] ?? 9
            let ro = order[rhs.state] ?? 9
            if lo != ro { return lo < ro }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private let linkHome: URL
    private let accountsRoot: URL
    private let homeDir: URL

    private var timer: Timer?
    private var isRefreshing = false
    private var isRefreshingTeam = false
    private var teamModelsLoaded = false
    private var activeTerminalPane: String? = nil
    private var activeDeskTab: String? = nil
    private var terminalPollTask: Task<Void, Never>? = nil
    private var deskStatsTask: Task<Void, Never>? = nil
    private var tmuxWorkspacePollTask: Task<Void, Never>? = nil
    private var isRefreshingTmuxTeam = false
    private var tmuxPaneStateCache: [String: TmuxPaneSnapshot] = [:]
    private var tickCount = 0
    private var appRoomTask: Task<Void, Never>?
    private var appRoomPaused = false
    private var appRoomWorkers: [OfficeWorker] = []
    private var appRoomId: String? = nil
    private var appRoomPresentStyle: String = "slides"
    private var presentPhase: Int = 0
    private var presentScriptParts: [String] = []
    private var presentSlideCursor: Int = 0
    private var presentWatcherCursor: Int = 0

    private var prevCpuTicks: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?

    public init(linkHome: URL? = nil, accountsRoot: URL? = nil) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.homeDir = home
        if let linkHome {
            self.linkHome = linkHome
        } else if let env = ProcessInfo.processInfo.environment["LINK_HOME"], !env.isEmpty {
            self.linkHome = URL(fileURLWithPath: env)
        } else {
            self.linkHome = home.appendingPathComponent(".ai-link")
        }
        self.accountsRoot = accountsRoot ?? home.appendingPathComponent(".ai-accounts")
        self.officeWorkers = Self.loadOfficeWorkers(linkHome: self.linkHome, homeDir: home)
        self.selectedOfficeWorkerId = nil
        let loadedRooms = Self.loadOfficeRooms(linkHome: self.linkHome, homeDir: home)
        self.officeRooms = loadedRooms
        self.selectedRoomId = loadedRooms.first?.id
        self.recentFolders = Self.loadRecentFolders(linkHome: self.linkHome)
        self.bossProjects = Self.loadBossProjects(linkHome: self.linkHome)
        self.meetingSetup = Self.loadMeetingSetup(linkHome: self.linkHome)
        self.tmuxDepartments = Self.loadTmuxDepartments(linkHome: self.linkHome)
    }

    public func start() {
        guard timer == nil else { return }
        refreshNow()
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshNow()
            }
        }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    public func refreshNow() {
        pollBossInbox()
        pollStudioInbox()
        refreshBossProjects()
        guard !isRefreshing else { return }
        isRefreshing = true
        tickCount += 1
        let slowTick = (tickCount == 1) || (tickCount % 5 == 0)
        if slowTick {
            refreshTeam()
            refreshTmuxTeam()
        }

        let linkHome = self.linkHome
        let accountsRoot = self.accountsRoot
        let homeDir = self.homeDir
        let prevCpu = self.prevCpuTicks
        let currentVitals = self.vitals
        let currentAccounts = self.accounts
        let currentRelay = self.relay

        Task.detached(priority: .utility) { [weak self] in
            // Accounts and relay change rarely: reload them every 5th tick (~10 s), not every 2 s.
            let accountsResult = slowTick || currentAccounts.isEmpty
                ? Self.loadAccounts(linkHome: linkHome, accountsRoot: accountsRoot, homeDir: homeDir)
                : currentAccounts
            let relayResult = slowTick ? Self.loadRelayStatus(linkHome: linkHome) : currentRelay

            var nextVitals = currentVitals
            var nextCpu = prevCpu
            if slowTick {
                let (v, cpu) = Self.sampleVitals(prevCpu: prevCpu)
                nextVitals = v
                nextCpu = cpu
            } else {
                let (cpuFrac, cpu) = Self.sampleCpu(prev: prevCpu)
                nextCpu = cpu
                nextVitals = MacVitals(
                    cpuFrac: cpuFrac,
                    memFrac: currentVitals.memFrac,
                    diskUsedFrac: currentVitals.diskUsedFrac,
                    diskFreeGB: currentVitals.diskFreeGB,
                    battPct: currentVitals.battPct,
                    battState: currentVitals.battState,
                    loadAvg: currentVitals.loadAvg,
                    uptime: currentVitals.uptime,
                    topProc: currentVitals.topProc
                )
            }

            let finalVitals = nextVitals
            let finalCpu = nextCpu

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.accounts = accountsResult
                self.relay = relayResult
                self.vitals = finalVitals
                self.prevCpuTicks = finalCpu
                self.lastUpdated = Date()
                self.isRefreshing = false
            }
        }
    }

    // MARK: - Standalone Office Workers

    public func selectOfficeWorker(_ worker: OfficeWorker) {
        selectedOfficeWorkerId = worker.id
    }

    public func closeOfficeChat() {
        selectedOfficeWorkerId = nil
    }

    public func appendLocalOfficeNote(_ text: String, to worker: OfficeWorker) {
        guard let idx = officeWorkers.firstIndex(where: { $0.id == worker.id }) else { return }
        officeWorkers[idx].messages.append(WorkerChatMessage(isUser: false, text: text))
        saveOfficeWorkers()
    }

    public nonisolated static func mergeRecent(_ list: [String], adding: String, cap: Int = 8) -> [String] {
        let trimmed = adding.trimmingCharacters(in: .whitespacesAndNewlines)
        var deduped: [String] = []
        var seen = Set<String>()
        if !trimmed.isEmpty {
            deduped.append(trimmed)
            seen.insert(trimmed)
        }
        for item in list {
            let clean = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, !seen.contains(clean) else { continue }
            deduped.append(clean)
            seen.insert(clean)
        }
        return Array(deduped.prefix(max(0, cap)))
    }

    public func noteFolderUsed(_ path: String) {
        let clean = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: clean, isDirectory: &isDir), isDir.boolValue else { return }
        recentFolders = Self.mergeRecent(recentFolders, adding: clean, cap: 8)
        saveRecentFolders()
    }

    @discardableResult
    public func addOfficeRoom(name: String, folder: String) -> OfficeRoom {
        if officeRooms.count >= 3, let last = officeRooms.last {
            flashMessage = "Max 3 project rooms"
            return last
        }
        let clean = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(14))
        let finalName = clean.isEmpty ? "Studio \(officeRooms.count + 1)" : clean
        let dir = folder.trimmingCharacters(in: .whitespacesAndNewlines)
        let usedColors = Set(officeRooms.map { $0.colorIndex % 6 })
        let nextColor = (0..<6).first(where: { !usedColors.contains($0) }) ?? (officeRooms.count % 6)
        let room = OfficeRoom(name: finalName, folder: dir, colorIndex: nextColor)
        officeRooms.append(room)
        selectedRoomId = room.id
        saveOfficeRooms()
        return room
    }

    public func renameOfficeRoom(_ id: String, to name: String) {
        guard let idx = officeRooms.firstIndex(where: { $0.id == id }) else { return }
        let clean = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(14))
        guard !clean.isEmpty else { return }
        officeRooms[idx].name = clean
        saveOfficeRooms()
    }

    public func setRoomFolder(_ id: String, folder: String) {
        guard let idx = officeRooms.firstIndex(where: { $0.id == id }) else { return }
        let clean = folder.trimmingCharacters(in: .whitespacesAndNewlines)
        officeRooms[idx].folder = clean
        saveOfficeRooms()
        noteFolderUsed(clean)
    }

    public func setHireLimit(roomId: String, limit: Int) {
        guard let idx = officeRooms.firstIndex(where: { $0.id == roomId }) else { return }
        officeRooms[idx].hireLimit = max(0, min(8, limit))
        saveOfficeRooms()
    }

    public func hiredCount(roomId: String) -> Int {
        workers(inRoom: roomId).filter { $0.hiredByBoss == true }.count
    }

    public func removeOfficeRoom(_ id: String) {
        guard officeRooms.count > 1 else {
            flashMessage = "Cannot remove the last room"
            return
        }
        guard let idx = officeRooms.firstIndex(where: { $0.id == id }) else { return }
        officeRooms.remove(at: idx)
        let fallbackId = officeRooms[0].id
        var workersChanged = false
        for i in officeWorkers.indices where officeWorkers[i].roomId == id {
            officeWorkers[i].roomId = fallbackId
            workersChanged = true
        }
        if workersChanged {
            saveOfficeWorkers()
        }
        if selectedRoomId == id {
            selectedRoomId = fallbackId
        }
        saveOfficeRooms()
    }

    public func workers(inRoom id: String) -> [OfficeWorker] {
        let firstId = officeRooms.first?.id
        return officeWorkers.filter { w in
            w.roomId == id || (w.roomId == nil && id == firstId)
        }
    }

    public func roomDepartments(_ roomId: String) -> [String] {
        if let explicit = officeRooms.first(where: { $0.id == roomId })?.departments {
            var cleaned: [String] = []
            for raw in explicit {
                let norm = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                guard !norm.isEmpty, !cleaned.contains(norm) else { continue }
                cleaned.append(norm)
                if cleaned.count >= 5 { break }
            }
            if !cleaned.isEmpty { return cleaned }
        }

        let roomWorkers = workers(inRoom: roomId)
        let present = Set(roomWorkers.map { w -> String in
            let d = w.department.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            return d.isEmpty ? "ENG" : d
        })
        var ordered: [String] = []
        for dept in OfficeDepartments.all {
            if dept == "ENG" || present.contains(dept) {
                ordered.append(dept)
            }
        }
        for w in roomWorkers {
            let raw = w.department.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let dept = raw.isEmpty ? "ENG" : raw
            if !ordered.contains(dept), ordered.count < 5 {
                ordered.append(dept)
            }
        }
        return ordered.isEmpty ? ["ENG"] : Array(ordered.prefix(5))
    }

    @discardableResult
    public func addDepartment(_ name: String, toRoom roomId: String) -> Bool {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !clean.isEmpty, clean.count <= 12 else { return false }
        guard let idx = officeRooms.firstIndex(where: { $0.id == roomId }) else { return false }
        var current = roomDepartments(roomId)
        guard current.count < 5 else {
            flashMessage = "Max 5 departments per floor"
            return false
        }
        guard !current.contains(clean) else { return false }
        current.append(clean)
        officeRooms[idx].departments = current
        saveOfficeRooms()
        return true
    }

    @discardableResult
    public func removeDepartment(_ name: String, fromRoom roomId: String) -> Bool {
        let target = name.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard let idx = officeRooms.firstIndex(where: { $0.id == roomId }) else { return false }
        var current = roomDepartments(roomId)
        guard let removeIdx = current.firstIndex(of: target) else { return false }
        guard current.count > 1 else {
            flashMessage = "Cannot remove the last department"
            return false
        }
        current.remove(at: removeIdx)
        let fallbackDept = current[0]
        officeRooms[idx].departments = current
        saveOfficeRooms()

        let firstRoomId = officeRooms.first?.id
        var workersChanged = false
        for wi in officeWorkers.indices {
            let w = officeWorkers[wi]
            let inRoom = w.roomId == roomId || (w.roomId == nil && roomId == firstRoomId)
            let wDeptRaw = w.department.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let wDept = wDeptRaw.isEmpty ? "ENG" : wDeptRaw
            if inRoom && wDept == target {
                let usedDesks = Set(officeWorkers.indices.compactMap { oi -> Int? in
                    guard oi != wi else { return nil }
                    let o = officeWorkers[oi]
                    let oInRoom = o.roomId == roomId || (o.roomId == nil && roomId == firstRoomId)
                    let oDeptRaw = o.department.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                    let oDept = oDeptRaw.isEmpty ? "ENG" : oDeptRaw
                    return (oInRoom && oDept == fallbackDept) ? o.deskIndex : nil
                })
                var nextDesk = 0
                while usedDesks.contains(nextDesk) { nextDesk += 1 }
                officeWorkers[wi].department = fallbackDept
                officeWorkers[wi].deskIndex = nextDesk
                workersChanged = true
            }
        }
        if workersChanged {
            saveOfficeWorkers()
        }
        return true
    }

    public func moveDepartment(_ name: String, inRoom roomId: String, by delta: Int) {
        guard delta != 0, let idx = officeRooms.firstIndex(where: { $0.id == roomId }) else { return }
        let target = name.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        var current = roomDepartments(roomId)
        guard let fromIdx = current.firstIndex(of: target) else { return }
        let toIdx = min(current.count - 1, max(0, fromIdx + delta))
        guard toIdx != fromIdx else { return }
        let moved = current.remove(at: fromIdx)
        current.insert(moved, at: toIdx)
        officeRooms[idx].departments = current
        saveOfficeRooms()
    }

    public func hireOfficeWorker(
        name: String,
        cli: String,
        workingDir: String,
        role: String = "Engineer",
        department: String = "ENG",
        account: String = "main",
        roomId: String? = nil,
        jobPrompt: String = "",
        model: String? = nil
    ) {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = cleanName.isEmpty ? "Employee \(officeWorkers.count + 1)" : cleanName
        let cleanRole = role.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Engineer" : role.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDept = department.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "ENG" : department.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let cleanCli = ["agy", "codex", "claude"].contains(cli.lowercased()) ? cli.lowercased() : "agy"
        let trimmedAccount = account.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAccount = trimmedAccount.isEmpty ? "main" : trimmedAccount
        let dir = workingDir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? homeDir.path : workingDir
        let targetRoomId = roomId ?? selectedRoomId ?? officeRooms.first?.id
        let roomWorkers = targetRoomId.map { workers(inRoom: $0) } ?? officeWorkers
        let usedDesks = Set(roomWorkers.map(\.deskIndex))
        var desk = 0
        while usedDesks.contains(desk) { desk += 1 }
        let worker = OfficeWorker(
            name: finalName,
            role: cleanRole,
            department: cleanDept,
            cli: cleanCli,
            workingDir: dir,
            deskIndex: desk,
            roomId: targetRoomId,
            account: cleanAccount,
            jobPrompt: jobPrompt,
            model: Self.sanitizedModel(model)
        )
        officeWorkers.append(worker)
        selectedOfficeWorkerId = worker.id
        saveOfficeWorkers()
        noteFolderUsed(dir)
        flashMessage = "Hired \(finalName) (\(cleanRole))"
    }

    public func fireOfficeWorker(_ worker: OfficeWorker) {
        officeWorkers.removeAll { $0.id == worker.id }
        if selectedOfficeWorkerId == worker.id {
            selectedOfficeWorkerId = officeWorkers.first?.id
        }
        saveOfficeWorkers()
        flashMessage = "Dismissed \(worker.name)"
    }

    public func clearOfficeChat(_ worker: OfficeWorker) {
        guard let idx = officeWorkers.firstIndex(where: { $0.id == worker.id }) else { return }
        officeWorkers[idx].messages = []
        officeWorkers[idx].sessionId = nil
        officeWorkers[idx].state = .idle
        saveOfficeWorkers()
    }

    public func sendOfficeMessage(_ text: String, to worker: OfficeWorker) {
        let prompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        guard let idx = officeWorkers.firstIndex(where: { $0.id == worker.id }) else { return }

        selectedOfficeWorkerId = worker.id
        officeWorkers[idx].messages.append(WorkerChatMessage(isUser: true, text: prompt))
        officeWorkers[idx].state = .working
        saveOfficeWorkers()

        let workerId = worker.id
        let workerName = officeWorkers[idx].name
        let cli = officeWorkers[idx].cli
        let account = officeWorkers[idx].account
        let workDir = officeWorkers[idx].workingDir
        let prevSessionId = officeWorkers[idx].sessionId
        let workerModel = officeWorkers[idx].model
        let sysPrompt = systemPrompt(for: officeWorkers[idx])
        let accountsRoot = self.accountsRoot

        Task.detached(priority: .userInitiated) { [weak self] in
            let res = Self.runStandaloneWorker(
                cli: cli,
                account: account,
                accountsRoot: accountsRoot,
                prompt: prompt,
                workingDir: workDir,
                sessionId: prevSessionId,
                systemPrompt: sysPrompt,
                model: workerModel,
                workerId: workerId,
                workerName: workerName
            )
            await MainActor.run { [weak self] in
                guard let self, let i = self.officeWorkers.firstIndex(where: { $0.id == workerId }) else { return }
                if let sid = res.sessionId, !sid.isEmpty {
                    self.officeWorkers[i].sessionId = sid
                }
                self.officeWorkers[i].messages.append(WorkerChatMessage(isUser: false, text: res.reply))
                self.officeWorkers[i].state = res.ok ? .idle : .waiting
                self.saveOfficeWorkers()
            }
        }
    }

    private func saveOfficeWorkers() {
        let url = linkHome.appendingPathComponent("office-workers.json")
        let snapshot = officeWorkers.map { w -> OfficeWorker in
            var copy = w
            if copy.state == .working { copy.state = .idle }
            return copy
        }
        if let data = try? JSONEncoder().encode(snapshot) {
            try? FileManager.default.createDirectory(at: linkHome, withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    private func saveOfficeRooms() {
        let url = linkHome.appendingPathComponent("office-rooms.json")
        if let data = try? JSONEncoder().encode(officeRooms) {
            try? FileManager.default.createDirectory(at: linkHome, withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    private func saveRecentFolders() {
        let url = linkHome.appendingPathComponent("recent-folders.json")
        if let data = try? JSONEncoder().encode(recentFolders) {
            try? FileManager.default.createDirectory(at: linkHome, withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    nonisolated private static func loadOfficeRooms(linkHome: URL, homeDir: URL) -> [OfficeRoom] {
        let url = linkHome.appendingPathComponent("office-rooms.json")
        if let data = try? Data(contentsOf: url),
           let loaded = try? JSONDecoder().decode([OfficeRoom].self, from: data),
           !loaded.isEmpty {
            return Array(loaded.prefix(3))
        }
        return [OfficeRoom(name: "Studio A", folder: homeDir.path, colorIndex: 0)]
    }

    nonisolated private static func loadRecentFolders(linkHome: URL) -> [String] {
        let url = linkHome.appendingPathComponent("recent-folders.json")
        guard let data = try? Data(contentsOf: url),
              let loaded = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        var result: [String] = []
        var seen = Set<String>()
        for raw in loaded {
            let path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty, !seen.contains(path) else { continue }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { continue }
            result.append(path)
            seen.insert(path)
            if result.count >= 8 { break }
        }
        return result
    }

    nonisolated private static func loadOfficeWorkers(linkHome: URL, homeDir: URL) -> [OfficeWorker] {
        let url = linkHome.appendingPathComponent("office-workers.json")
        if let data = try? Data(contentsOf: url),
           var loaded = try? JSONDecoder().decode([OfficeWorker].self, from: data),
           !loaded.isEmpty {
            for i in loaded.indices where loaded[i].state == .working {
                loaded[i].state = .idle
            }
            return loaded
        }
        return [
            OfficeWorker(name: "Nova", role: "Staff Engineer", department: "ENG", cli: "agy", workingDir: homeDir.path, deskIndex: 0),
            OfficeWorker(name: "Byte", role: "Systems Dev", department: "ENG", cli: "codex", workingDir: homeDir.path, deskIndex: 1),
            OfficeWorker(name: "Pip", role: "Product Lead", department: "OPS", cli: "claude", workingDir: homeDir.path, deskIndex: 2),
        ]
    }

    private final class DataBox: @unchecked Sendable {
        var data = Data()
    }

    nonisolated public static func accountEnvironment(
        cli: String,
        account: String,
        accountsRoot: URL
    ) -> (env: [String: String], unsupportedError: String?) {
        let cleanCli = cli.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let trimmed = account.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAccount = trimmed.isEmpty ? "main" : trimmed
        // agy main is not always the live login, so agy goes through agy-home.sh for every account.
        guard cleanAccount.lowercased() != "main" || cleanCli == "agy" else {
            return ([:], nil)
        }
        switch cleanCli {
        case "claude":
            let dir = accountsRoot.appendingPathComponent("claude").appendingPathComponent(cleanAccount).path
            return (["CLAUDE_CONFIG_DIR": dir], nil)
        case "codex":
            let dir = accountsRoot.appendingPathComponent("codex").appendingPathComponent(cleanAccount).path
            return (["CODEX_HOME": dir], nil)
        case "agy":
            // agy has one keychain login per Mac; other accounts run from their own home
            // (~/.ai-accounts/agy/<n>/home) made by link-bridge/agy-home.sh, so several run at once.
            let realHome = accountsRoot.deletingLastPathComponent()
            let script = realHome.appendingPathComponent(".claude/mods/ai-link/link-bridge/agy-home.sh").path
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/bash")
            proc.arguments = [script, cleanAccount]
            var env = ProcessInfo.processInfo.environment
            env["AI_REAL_HOME"] = realHome.path
            proc.environment = env
            let out = Pipe(), err = Pipe()
            proc.standardOutput = out
            proc.standardError = err
            do { try proc.run() } catch {
                return ([:], "agy account \(cleanAccount): cannot run agy-home.sh")
            }
            proc.waitUntilExit()
            let home = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard proc.terminationStatus == 0, !home.isEmpty else {
                let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return ([:], msg.isEmpty ? "agy account \(cleanAccount) is not set up" : msg)
            }
            return home == realHome.path ? ([:], nil) : (["HOME": home], nil)
        default:
            return ([:], nil)
        }
    }

    public nonisolated static func sanitizedModel(_ model: String?) -> String? {
        let clean = (model ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty,
              clean.count <= 40,
              clean.range(of: #"^[A-Za-z0-9._:-]{1,40}$"#, options: .regularExpression) != nil else {
            return nil
        }
        return clean
    }

    public nonisolated static func standaloneWorkerArguments(
        cli: String,
        prompt: String,
        workingDir: String,
        sessionId: String?,
        systemPrompt: String = "",
        model: String? = nil
    ) -> [String] {
        let sys = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let sid = sessionId?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasSession = (sid?.isEmpty == false)
        let validModel = sanitizedModel(model)

        switch cli {
        case "codex":
            let effectivePrompt = (!hasSession && !sys.isEmpty)
                ? "[YOUR JOB]\n\(sys)\n[/YOUR JOB]\n\n\(prompt)"
                : prompt
            if let sid, !sid.isEmpty {
                var args = ["codex", "exec", "resume", sid, "--dangerously-bypass-approvals-and-sandbox", "--json"]
                if let validModel { args += ["-m", validModel] }
                args.append(effectivePrompt)
                return args
            } else {
                var args = ["codex", "exec", "--dangerously-bypass-approvals-and-sandbox", "--json", "-C", workingDir]
                if let validModel { args += ["-m", validModel] }
                args.append(effectivePrompt)
                return args
            }
        case "claude":
            var args = ["claude", "-p", prompt, "--output-format", "json", "--dangerously-skip-permissions"]
            if let validModel {
                args += ["--model", validModel]
            }
            if !sys.isEmpty {
                args += ["--append-system-prompt", sys]
            }
            if let sid, !sid.isEmpty {
                args += ["--resume", sid]
            }
            return args
        default: // "agy"
            let effectivePrompt = (!hasSession && !sys.isEmpty)
                ? "[YOUR JOB]\n\(sys)\n[/YOUR JOB]\n\n\(prompt)"
                : prompt
            var args = ["agy", "-p", effectivePrompt, "--output-format", "json", "--dangerously-skip-permissions"]
            if let validModel {
                args += ["--model", validModel]
            }
            if let sid, !sid.isEmpty {
                args += ["--resume", sid]
            }
            return args
        }
    }

    public nonisolated static func standaloneWorkerEnvironment(
        cli: String,
        account: String = "main",
        accountsRoot: URL? = nil,
        workerId: String = "",
        workerName: String = ""
    ) -> (env: [String: String], unsupportedError: String?) {
        let resolvedAccountsRoot = accountsRoot ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ai-accounts")
        let acctEnv = accountEnvironment(cli: cli, account: account, accountsRoot: resolvedAccountsRoot)
        if let err = acctEnv.unsupportedError {
            return ([:], err)
        }
        var env = ProcessInfo.processInfo.environment
        let extra = "/opt/homebrew/bin:/Users/peemaimac/.local/bin:/usr/local/bin:/usr/bin:/bin"
        env["PATH"] = env["PATH"].map { "\(extra):\($0)" } ?? extra
        env.removeValue(forKey: "TMUX_PANE")
        env.removeValue(forKey: "LINK_PANE")
        env.removeValue(forKey: "CLAUDECODE")
        env.removeValue(forKey: "CLAUDE_CODE_CHILD_SESSION")
        env.removeValue(forKey: "CLAUDE_CODE_SESSION_ID")
        env.removeValue(forKey: "CLAUDE_CODE_SESSION_ATTENDED")
        env.removeValue(forKey: "CLAUDE_CODE_ENTRYPOINT")
        for (k, v) in acctEnv.env {
            env[k] = v
        }
        let cleanId = workerId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanId.isEmpty { env["AI_LINK_WORKER_ID"] = cleanId }
        let cleanName = workerName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanName.isEmpty { env["LINK_NAME"] = cleanName }
        return (env, nil)
    }

    nonisolated private static func runStandaloneWorker(
        cli: String,
        account: String = "main",
        accountsRoot: URL? = nil,
        prompt: String,
        workingDir: String,
        sessionId: String?,
        systemPrompt: String = "",
        model: String? = nil,
        workerId: String = "",
        workerName: String = "",
        timeoutSeconds: TimeInterval = 15 * 60
    ) -> (ok: Bool, sessionId: String?, reply: String) {
        let built = standaloneWorkerEnvironment(
            cli: cli,
            account: account,
            accountsRoot: accountsRoot,
            workerId: workerId,
            workerName: workerName
        )
        if let err = built.unsupportedError {
            return (false, sessionId, err)
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.environment = built.env

        let dirURL = URL(fileURLWithPath: FileManager.default.fileExists(atPath: workingDir) ? workingDir : FileManager.default.homeDirectoryForCurrentUser.path)
        proc.currentDirectoryURL = dirURL

        proc.arguments = standaloneWorkerArguments(
            cli: cli,
            prompt: prompt,
            workingDir: dirURL.path,
            sessionId: sessionId,
            systemPrompt: systemPrompt,
            model: model
        )

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        let exitSem = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in
            exitSem.signal()
        }

        do {
            try proc.run()
        } catch {
            return (false, sessionId, "Failed to start \(cli): \(error.localizedDescription)")
        }

        let outBox = DataBox()
        let errBox = DataBox()
        let ioGroup = DispatchGroup()

        ioGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            outBox.data = outPipe.fileHandleForReading.readDataToEndOfFile()
            ioGroup.leave()
        }

        ioGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            errBox.data = errPipe.fileHandleForReading.readDataToEndOfFile()
            ioGroup.leave()
        }

        if exitSem.wait(timeout: .now() + timeoutSeconds) == .timedOut {
            proc.terminate()
            _ = exitSem.wait(timeout: .now() + 2.0)
            if proc.isRunning {
                kill(proc.processIdentifier, SIGKILL)
            }
            _ = ioGroup.wait(timeout: .now() + 1.0)
            return (false, sessionId, "Timed out after 15 min")
        }

        ioGroup.wait()

        let outStr = String(data: outBox.data, encoding: .utf8) ?? ""
        let errStr = String(data: errBox.data, encoding: .utf8) ?? ""

        let parsed: (sessionId: String?, reply: String)?
        switch cli {
        case "codex": parsed = Parsers.parseCodexJsonl(outStr)
        case "claude": parsed = Parsers.parseClaudeJson(outStr)
        default: parsed = Parsers.parseAgyJson(outStr)
        }

        if let p = parsed, !p.reply.isEmpty {
            return (proc.terminationStatus == 0, p.sessionId ?? sessionId, p.reply)
        }
        let fallback = (outStr.isEmpty ? errStr : outStr).trimmingCharacters(in: .whitespacesAndNewlines)
        return (
            proc.terminationStatus == 0,
            parsed?.sessionId ?? sessionId,
            fallback.isEmpty ? (proc.terminationStatus == 0 ? "(done)" : "Exited with status \(proc.terminationStatus)") : fallback
        )
    }

    // MARK: - Meeting Setup & Standalone App Meeting Room

    public func setMeetingMode(_ mode: String) {
        let clean = mode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        meetingSetup.mode = clean.isEmpty ? "meeting" : clean
        saveMeetingSetup()
    }

    public func setMeetingSeats(_ n: Int) {
        meetingSetup.seats = min(8, max(2, n))
        saveMeetingSetup()
    }

    public func setPresentStyle(_ s: String) {
        let clean = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        meetingSetup.presentStyle = (clean == "talk") ? "talk" : "slides"
        saveMeetingSetup()
    }

    public func presentationSlides() -> [String] {
        guard let roomId = room?.id ?? appRoomId, !roomId.isEmpty else { return [] }
        let file = linkHome.appendingPathComponent("rooms/\(roomId)/slides.md")
        guard let raw = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return Self.parseSlides(raw)
    }

    nonisolated public static func parseSlides(_ markdown: String) -> [String] {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var slides: [String] = []
        var buffer: [String] = []
        for line in lines {
            if line.trimmingCharacters(in: .whitespaces) == "---" {
                let chunk = buffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !chunk.isEmpty { slides.append(chunk) }
                buffer = []
            } else {
                buffer.append(line)
            }
        }
        let tail = buffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { slides.append(tail) }
        return slides
    }

    private func saveMeetingSetup() {
        let dir = linkHome
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("meeting-setup.json")
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(meetingSetup) {
            try? data.write(to: url, options: .atomic)
        }
    }

    nonisolated private static func loadMeetingSetup(linkHome: URL) -> MeetingSetup {
        let url = linkHome.appendingPathComponent("meeting-setup.json")
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(MeetingSetup.self, from: data) else {
            return MeetingSetup()
        }
        return MeetingSetup(mode: decoded.mode, seats: decoded.seats, presentStyle: decoded.presentStyle)
    }

    public func startAppRoom(topic: String, mode: String, workers: [OfficeWorker], presentStyle: String = "slides") {
        let cleanTopic = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        let participants = workers.isEmpty ? officeWorkers : workers
        guard !cleanTopic.isEmpty, !participants.isEmpty else {
            flashMessage = "Enter a topic and pick at least 1 worker"
            return
        }

        appRoomTask?.cancel()
        appRoomPaused = false
        appRoomWorkers = participants
        let cleanStyle = presentStyle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        appRoomPresentStyle = (cleanStyle == "talk") ? "talk" : "slides"
        presentationSlideIndex = 0
        presentPhase = 0
        presentScriptParts = []
        presentSlideCursor = 0
        presentWatcherCursor = 0

        let roomId = "app-\(Int(Date().timeIntervalSince1970))"
        appRoomId = roomId
        let maxTurns = (mode == "meeting" || mode == "present") ? 0 : participants.count * 2
        let names = participants.map(\.name)

        let info = RoomInfo(
            id: roomId,
            topic: cleanTopic,
            mode: mode,
            status: "talking",
            turn: 0,
            turns: maxTurns,
            speaking: participants[0].name,
            members: names,
            decision: "",
            summary: "",
            planPath: "",
            messages: []
        )
        self.room = info
        persistAppRoom(info, transcript: "# \(cleanTopic)\n")
        flashMessage = "Started \(mode) room"
        runAppRoomLoop()
    }

    public func sayInAppRoom(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let current = room else { return }
        let msg = RoomMessage(who: "you", text: clean)
        var msgs = current.messages
        msgs.append(msg)
        let updated = RoomInfo(
            id: current.id,
            topic: current.topic,
            mode: current.mode,
            status: current.status,
            turn: current.turn,
            turns: current.turns,
            speaking: current.speaking,
            members: current.members,
            decision: current.decision,
            summary: current.summary,
            planPath: current.planPath,
            messages: msgs
        )
        self.room = updated
        persistAppRoom(updated)
    }

    public func pauseAppRoom() {
        appRoomPaused = true
        appRoomTask?.cancel()
        guard let current = room else { return }
        let updated = RoomInfo(
            id: current.id, topic: current.topic, mode: current.mode, status: "paused",
            turn: current.turn, turns: current.turns, speaking: "",
            members: current.members, decision: current.decision, summary: current.summary,
            planPath: current.planPath, messages: current.messages
        )
        self.room = updated
        persistAppRoom(updated)
    }

    public func resumeAppRoom() {
        guard let current = room, !appRoomWorkers.isEmpty else { return }
        appRoomPaused = false
        let updated = RoomInfo(
            id: current.id, topic: current.topic, mode: current.mode, status: "talking",
            turn: current.turn, turns: current.turns, speaking: appRoomWorkers[current.turn % appRoomWorkers.count].name,
            members: current.members, decision: current.decision, summary: current.summary,
            planPath: current.planPath, messages: current.messages
        )
        self.room = updated
        persistAppRoom(updated)
        runAppRoomLoop()
    }

    public func endAppRoomAndWriteMinutes() {
        appRoomPaused = true
        appRoomTask?.cancel()
        guard let current = room else { return }
        let chair = appRoomWorkers.first ?? officeWorkers.first
        let transcriptText = current.messages.map { "- **\($0.who):** \($0.text)" }.joined(separator: "\n")

        let writing = RoomInfo(
            id: current.id, topic: current.topic, mode: current.mode, status: "writing minutes",
            turn: current.turn, turns: current.turns, speaking: chair?.name ?? "",
            members: current.members, decision: current.decision, summary: current.summary,
            planPath: current.planPath, messages: current.messages
        )
        self.room = writing
        persistAppRoom(writing)

        let slug = current.topic.lowercased()
            .replacingOccurrences(of: #"[^a-z0-9]+"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let planFile = linkHome.appendingPathComponent("rooms/\(current.id)/\(current.mode)-\(slug.isEmpty ? "room" : String(slug.prefix(32))).md")

        let accountsRoot = self.accountsRoot

        Task.detached(priority: .userInitiated) { [weak self] in
            var summary = "Meeting ended (\(current.messages.count) messages)."
            var decision = current.decision
            if let chair {
                let prompt: String
                if current.mode == "present" {
                    prompt = """
                    Summarize this presentation on "\(current.topic)" concisely: audience feedback highlights, presenter answers, and an overall score (Score: X/10).
                    Transcript:
                    \(transcriptText)
                    """
                } else {
                    prompt = """
                    Summarize this \(current.mode) meeting on "\(current.topic)" concisely in 3-5 bullet points (Decisions, Action items, and if review: Decision: GO or NO-GO).
                    Transcript:
                    \(transcriptText)
                    """
                }
                let res = Self.runStandaloneWorker(
                    cli: chair.cli,
                    account: chair.account,
                    accountsRoot: accountsRoot,
                    prompt: prompt,
                    workingDir: chair.workingDir,
                    sessionId: nil,
                    workerId: chair.id,
                    workerName: chair.name
                )
                if !res.reply.isEmpty {
                    summary = res.reply
                    if summary.uppercased().contains("NO-GO") { decision = "NO-GO" }
                    else if summary.uppercased().contains("GO") && current.mode == "review" { decision = "GO" }
                }
            }
            let md = "# \(current.topic)\n\nMode: \(current.mode)\n\n## Minutes\n\n\(summary)\n\n## Transcript\n\n\(transcriptText)\n"
            try? md.write(to: planFile, atomically: true, encoding: .utf8)

            let finalSummary = summary
            let finalDecision = decision

            await MainActor.run { [weak self] in
                guard let self, let cur = self.room, cur.id == current.id else { return }
                let done = RoomInfo(
                    id: cur.id, topic: cur.topic, mode: cur.mode, status: "done",
                    turn: cur.turn, turns: cur.turns, speaking: "",
                    members: cur.members, decision: finalDecision, summary: finalSummary,
                    planPath: planFile.path, messages: cur.messages
                )
                self.room = done
                self.persistAppRoom(done)
                self.flashMessage = "Minutes saved"
            }
        }
    }

    private func runAppRoomLoop() {
        guard let roomId = appRoomId else { return }
        let workers = appRoomWorkers
        guard !workers.isEmpty else { return }

        if room?.mode == "present" {
            runPresentRoomLoop(roomId: roomId, workers: workers)
            return
        }

        appRoomTask = Task { [weak self] in
            while let self, !Task.isCancelled, !self.appRoomPaused {
                guard let current = self.room, current.id == roomId else { break }
                if current.turns > 0 && current.turn >= current.turns {
                    self.endAppRoomAndWriteMinutes()
                    break
                }
                let worker = workers[current.turn % workers.count]
                let speakingRoom = RoomInfo(
                    id: current.id, topic: current.topic, mode: current.mode, status: "talking",
                    turn: current.turn, turns: current.turns, speaking: worker.name,
                    members: current.members, decision: current.decision, summary: current.summary,
                    planPath: current.planPath, messages: current.messages
                )
                self.room = speakingRoom
                self.persistAppRoom(speakingRoom)

                let recent = current.messages.suffix(10).map { "\($0.who): \($0.text)" }.joined(separator: "\n")
                let others = workers.filter { $0.id != worker.id }.map(\.name).joined(separator: ", ")
                let prompt = """
                You are \(worker.name) in a \(current.mode) meeting on topic: "\(current.topic)".
                Other members: \(others.isEmpty ? "none" : others) (and the human user "you").
                Recent dialogue:
                \(recent.isEmpty ? "(No messages yet — open the discussion!)" : recent)
                Reply concisely in 1-3 short sentences with your concrete point.
                """

                let accountsRoot = self.accountsRoot
                let replyText = await Task.detached(priority: .userInitiated) {
                    Self.runStandaloneWorker(
                        cli: worker.cli,
                        account: worker.account,
                        accountsRoot: accountsRoot,
                        prompt: prompt,
                        workingDir: worker.workingDir,
                        sessionId: nil,
                        workerId: worker.id,
                        workerName: worker.name
                    ).reply
                }.value

                if Task.isCancelled || self.appRoomPaused { break }
                guard let latest = self.room, latest.id == roomId else { break }

                var msgs = latest.messages
                msgs.append(RoomMessage(who: worker.name, text: replyText))
                let nextTurn = latest.turn + 1
                let nextSpeaker = (latest.turns > 0 && nextTurn >= latest.turns) ? "" : workers[nextTurn % workers.count].name
                let after = RoomInfo(
                    id: latest.id, topic: latest.topic, mode: latest.mode, status: "talking",
                    turn: nextTurn, turns: latest.turns, speaking: nextSpeaker,
                    members: latest.members, decision: latest.decision, summary: latest.summary,
                    planPath: latest.planPath, messages: msgs
                )
                self.room = after
                self.persistAppRoom(after)

                try? await Task.sleep(nanoseconds: 600_000_000)
            }
        }
    }

    private func runPresentRoomLoop(roomId: String, workers: [OfficeWorker]) {
        let presenter = workers[0]
        let watchers = Array(workers.dropFirst())
        let style = appRoomPresentStyle
        let roomDir = linkHome.appendingPathComponent("rooms/\(roomId)")
        let accountsRoot = self.accountsRoot

        appRoomTask = Task { [weak self] in
            while let self, !Task.isCancelled, !self.appRoomPaused {
                guard let current = self.room, current.id == roomId else { break }

                switch self.presentPhase {
                case 0:
                    // Phase 0: Presenter writes script.md (+ slides.md if slides) and announces presenting
                    self.setRoomSpeaker(presenter.name, roomId: roomId)
                    let prepPrompt: String
                    if style == "slides" {
                        prepPrompt = """
                        You are \(presenter.name) preparing a slide presentation on "\(current.topic)".
                        Output TWO sections using these exact markers:
                        [SLIDES]
                        Write 3-5 slides separated by a line containing only `---`. Each slide starts with `# Title` and has at most 6 short bullets.
                        [SCRIPT]
                        Write the spoken script for each slide, separated by `---` (matching the slide count).
                        """
                    } else {
                        prepPrompt = """
                        You are \(presenter.name) preparing a short spoken talk on "\(current.topic)".
                        Write 3 concise spoken parts separated by a line containing only `---`.
                        """
                    }

                    let prepReply = await Task.detached(priority: .userInitiated) {
                        Self.runStandaloneWorker(
                            cli: presenter.cli,
                            account: presenter.account,
                            accountsRoot: accountsRoot,
                            prompt: prepPrompt,
                            workingDir: presenter.workingDir,
                            sessionId: nil,
                            workerId: presenter.id,
                            workerName: presenter.name
                        ).reply
                    }.value

                    if Task.isCancelled || self.appRoomPaused { break }
                    let extracted = Self.extractPresentationDocs(
                        raw: prepReply,
                        topic: current.topic,
                        style: style
                    )
                    try? FileManager.default.createDirectory(at: roomDir, withIntermediateDirectories: true)
                    try? extracted.script.write(to: roomDir.appendingPathComponent("script.md"), atomically: true, encoding: .utf8)
                    if style == "slides" {
                        try? extracted.slides.write(to: roomDir.appendingPathComponent("slides.md"), atomically: true, encoding: .utf8)
                    }

                    self.presentScriptParts = extracted.parts
                    self.presentSlideCursor = 0
                    self.presentationSlideIndex = 0
                    self.presentPhase = 1

                    let kindWord = style == "slides" ? "\(max(1, Self.parseSlides(extracted.slides).count))-slide presentation" : "talk"
                    self.appendAppRoomMessage(who: presenter.name, text: "Presenting \(current.topic) (\(kindWord)).", roomId: roomId, nextSpeaker: presenter.name)
                    try? await Task.sleep(nanoseconds: 500_000_000)

                case 1:
                    // Phase 1: Present slide by slide (or script parts), advancing presentationSlideIndex
                    if self.presentSlideCursor < self.presentScriptParts.count {
                        let idx = self.presentSlideCursor
                        self.presentationSlideIndex = idx
                        let part = self.presentScriptParts[idx]
                        self.presentSlideCursor += 1
                        let nextSpk = self.presentSlideCursor < self.presentScriptParts.count
                            ? presenter.name
                            : (watchers.first?.name ?? presenter.name)
                        self.appendAppRoomMessage(who: presenter.name, text: part, roomId: roomId, nextSpeaker: nextSpk)
                        try? await Task.sleep(nanoseconds: 700_000_000)
                    } else {
                        self.presentWatcherCursor = 0
                        self.presentPhase = watchers.isEmpty ? 4 : 2
                    }

                case 2:
                    // Phase 2: Each watcher posts one question or feedback
                    if self.presentWatcherCursor < watchers.count {
                        let watcher = watchers[self.presentWatcherCursor]
                        self.setRoomSpeaker(watcher.name, roomId: roomId)
                        let recent = current.messages.suffix(8).map { "\($0.who): \($0.text)" }.joined(separator: "\n")
                        let qPrompt = """
                        You are \(watcher.name) watching \(presenter.name)'s presentation on "\(current.topic)".
                        Presentation transcript:
                        \(recent)
                        Post ONE concise question or piece of constructive feedback (1-2 sentences).
                        """
                        let reply = await Task.detached(priority: .userInitiated) {
                            Self.runStandaloneWorker(
                                cli: watcher.cli,
                                account: watcher.account,
                                accountsRoot: accountsRoot,
                                prompt: qPrompt,
                                workingDir: watcher.workingDir,
                                sessionId: nil,
                                workerId: watcher.id,
                                workerName: watcher.name
                            ).reply
                        }.value

                        if Task.isCancelled || self.appRoomPaused { break }
                        self.presentWatcherCursor += 1
                        let nextSpk = self.presentWatcherCursor < watchers.count
                            ? watchers[self.presentWatcherCursor].name
                            : presenter.name
                        self.appendAppRoomMessage(who: watcher.name, text: reply, roomId: roomId, nextSpeaker: nextSpk)
                        try? await Task.sleep(nanoseconds: 600_000_000)
                    } else {
                        self.presentPhase = 3
                    }

                case 3:
                    // Phase 3: Presenter answers all watcher questions/feedback
                    self.setRoomSpeaker(presenter.name, roomId: roomId)
                    let recent = current.messages.suffix(watchers.count + 2).map { "\($0.who): \($0.text)" }.joined(separator: "\n")
                    let aPrompt = """
                    You are \(presenter.name), the presenter of "\(current.topic)".
                    Answer all audience questions and feedback concisely:
                    \(recent)
                    """
                    let answer = await Task.detached(priority: .userInitiated) {
                        Self.runStandaloneWorker(
                            cli: presenter.cli,
                            account: presenter.account,
                            accountsRoot: accountsRoot,
                            prompt: aPrompt,
                            workingDir: presenter.workingDir,
                            sessionId: nil,
                            workerId: presenter.id,
                            workerName: presenter.name
                        ).reply
                    }.value

                    if Task.isCancelled || self.appRoomPaused { break }
                    self.appendAppRoomMessage(who: presenter.name, text: answer, roomId: roomId, nextSpeaker: presenter.name)
                    self.presentPhase = 4
                    try? await Task.sleep(nanoseconds: 500_000_000)

                default:
                    // Phase 4: Summary = feedback + score
                    self.endAppRoomAndWriteMinutes()
                    return
                }
            }
        }
    }

    private func setRoomSpeaker(_ speaker: String, roomId: String) {
        guard let current = room, current.id == roomId else { return }
        let updated = RoomInfo(
            id: current.id, topic: current.topic, mode: current.mode, status: "talking",
            turn: current.turn, turns: current.turns, speaking: speaker,
            members: current.members, decision: current.decision, summary: current.summary,
            planPath: current.planPath, messages: current.messages
        )
        self.room = updated
        persistAppRoom(updated)
    }

    private func appendAppRoomMessage(who: String, text: String, roomId: String, nextSpeaker: String) {
        guard let latest = room, latest.id == roomId else { return }
        var msgs = latest.messages
        msgs.append(RoomMessage(who: who, text: text))
        let after = RoomInfo(
            id: latest.id, topic: latest.topic, mode: latest.mode, status: "talking",
            turn: latest.turn + 1, turns: latest.turns, speaking: nextSpeaker,
            members: latest.members, decision: latest.decision, summary: latest.summary,
            planPath: latest.planPath, messages: msgs
        )
        self.room = after
        persistAppRoom(after)
    }

    nonisolated private static func extractPresentationDocs(raw: String, topic: String, style: String) -> (slides: String, script: String, parts: [String]) {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if style != "slides" {
            let split = parseSlides(normalized)
            let parts = split.isEmpty ? [normalized.isEmpty ? "Talking through \(topic)." : normalized] : Array(split.prefix(4))
            let script = parts.joined(separator: "\n\n---\n\n")
            return ("", script, parts)
        }

        var slidesBlock = ""
        var scriptBlock = ""
        if let slidesRange = normalized.range(of: "[SLIDES]"),
           let scriptRange = normalized.range(of: "[SCRIPT]"),
           slidesRange.upperBound <= scriptRange.lowerBound {
            slidesBlock = String(normalized[slidesRange.upperBound..<scriptRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            scriptBlock = String(normalized[scriptRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            slidesBlock = normalized
            scriptBlock = normalized
        }

        var slideList = parseSlides(slidesBlock)
        if slideList.isEmpty {
            slideList = ["# \(topic)\n- Overview\n- Key goals", "# Details\n- Implementation plan\n- Next steps"]
            slidesBlock = slideList.joined(separator: "\n---\n")
        }
        var scriptParts = parseSlides(scriptBlock)
        if scriptParts.count != slideList.count {
            scriptParts = slideList.enumerated().map { idx, slide in
                if idx < scriptParts.count { return scriptParts[idx] }
                let firstLine = slide.split(separator: "\n").first.map { String($0).replacingOccurrences(of: "#", with: "").trimmingCharacters(in: .whitespaces) } ?? topic
                return "Slide \(idx + 1): \(firstLine)"
            }
        }
        let finalScript = scriptBlock.isEmpty ? scriptParts.joined(separator: "\n\n---\n\n") : scriptBlock
        return (slidesBlock, finalScript, scriptParts)
    }

    private func persistAppRoom(_ info: RoomInfo, transcript: String? = nil) {
        let dir = linkHome.appendingPathComponent("rooms/\(info.id)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let md = transcript ?? ("# \(info.topic)\n\n" + info.messages.map { "- **\($0.who):** \($0.text)" }.joined(separator: "\n") + "\n")
        try? md.write(to: dir.appendingPathComponent("transcript.md"), atomically: true, encoding: .utf8)

        let membersArr = info.members.map { ["name": $0] }
        let jsonObj: [String: Any] = [
            "id": info.id,
            "topic": info.topic,
            "mode": info.mode,
            "status": info.status,
            "turn": info.turn,
            "turns": info.turns,
            "speaking": info.speaking,
            "members": membersArr,
            "decision": info.decision,
            "summary": info.summary,
            "plan": info.planPath,
            "updatedAt": Date().timeIntervalSince1970 * 1000.0
        ]
        if let data = try? JSONSerialization.data(withJSONObject: jsonObj, options: [.prettyPrinted]) {
            try? data.write(to: dir.appendingPathComponent("room.json"), options: .atomic)
        }
    }

    public func openPlanFile(_ path: String) {
        guard !path.isEmpty else { return }
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.open(url)
        } else {
            flashMessage = "Plan file not found"
        }
    }

    public func suggestedNextAccount(for cli: String) -> String {
        let existing = accounts
            .filter { $0.cli.lowercased() == cli.lowercased() }
            .map(\.account)
        return Parsers.nextAccountName(existing: existing)
    }

    public func createAccount(cli: String, name: String) -> String? {
        let cleanCli = cli.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Parsers.isValidAccountName(trimmed) else {
            return "Invalid account name: use 1-24 chars [A-Za-z0-9_-]"
        }
        // Re-creating an account that was removed earlier brings it back.
        var removedKeys = Self.loadRemovedAccounts(linkHome: linkHome)
        if removedKeys.remove("\(cleanCli):\(trimmed)") != nil {
            Self.saveRemovedAccounts(removedKeys, linkHome: linkHome)
        }
        let existingNames = Self.loadAccounts(linkHome: linkHome, accountsRoot: accountsRoot, homeDir: homeDir)
        if existingNames.contains(where: { $0.cli.lowercased() == cleanCli && $0.account.lowercased() == trimmed.lowercased() }) {
            return "Account '\(trimmed)' already exists for \(cleanCli)"
        }

        if cleanCli == "claude" || cleanCli == "codex" {
            let dir = accountsRoot.appendingPathComponent(cleanCli).appendingPathComponent(trimmed)
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            } catch {
                return "Failed to create directory: \(error.localizedDescription)"
            }
        } else if cleanCli == "agy" {
            var agyList = Self.loadAgyAccountNames(linkHome: linkHome)
            if !agyList.contains(where: { $0.lowercased() == trimmed.lowercased() }) {
                agyList.append(trimmed)
                Self.saveAgyAccountNames(agyList, linkHome: linkHome)
            }
        } else {
            return "Unsupported CLI '\(cli)'"
        }

        accounts = Self.loadAccounts(linkHome: linkHome, accountsRoot: accountsRoot, homeDir: homeDir)
        flashMessage = "Created \(cleanCli):\(trimmed)"
        openLogin(cli: cleanCli, account: trimmed)
        return nil
    }

    /// The shell line that signs in one account, using the ~/.zshrc wrappers (claude/codex/agy <account>).
    public nonisolated static func loginShellCommand(cli: String, account: String) -> String? {
        let cleanCli = cli.lowercased()
        guard ["claude", "codex", "agy"].contains(cleanCli),
              account == "main" || Parsers.isValidAccountName(account) else { return nil }
        let arg = Parsers.accountCliArg(account)
        let base = arg.isEmpty ? cleanCli : "\(cleanCli) \(arg)"
        return cleanCli == "codex" ? "\(base) login" : base
    }

    /// Opens one Terminal window that runs the CLI's own sign-in for this account. This is the only
    /// place the app opens a terminal: a login needs the CLI's interactive screen.
    private var lastLoginOpened: [String: Date] = [:]

    /// Tests turn this off: a test that creates accounts must never open real Terminal windows.
    nonisolated(unsafe) public static var opensLoginWindows: Bool = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
        && !CommandLine.arguments.contains(where: { $0.hasSuffix(".xctest") || $0.contains("xctest") })

    public func openLogin(cli: String, account: String) {
        guard Self.opensLoginWindows else { return }
        guard let cmd = Self.loginShellCommand(cli: cli, account: account) else {
            flashMessage = "Cannot sign in \(cli):\(account)"
            return
        }
        // One sign-in window per account at a time: a second click within 60 s does nothing.
        let key = "\(cli.lowercased()):\(account)"
        if let last = lastLoginOpened[key], Date().timeIntervalSince(last) < 60 {
            flashMessage = "The sign-in window for \(key) is already open"
            return
        }
        lastLoginOpened[key] = Date()
        let dir = linkHome.appendingPathComponent("login", isDirectory: true)
        let file = dir.appendingPathComponent("\(cli.lowercased())-\(account).command")
        let script = """
        #!/bin/zsh
        clear
        echo "AI Link: sign in to \(cli.lowercased()) account '\(account)'. Close this window when you are signed in."
        echo
        # NO_TMUX: ~/.zshrc would otherwise turn this Terminal window into the tmux "main" session.
        export NO_TMUX=1
        /bin/zsh -ic '\(cmd)'
        echo
        echo "Done. You can close this window."
        exit 0

        """
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try script.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        } catch {
            flashMessage = "Could not prepare sign-in: \(error.localizedDescription)"
            return
        }
        // One-time marker read by ~/.zshrc: the login shell Terminal starts for this window skips the
        // tmux auto-attach (it runs before the script, so NO_TMUX inside the script comes too late).
        FileManager.default.createFile(atPath: dir.appendingPathComponent(".skip-tmux").path, contents: Data())
        let path = file.path
        let label = "\(cli.lowercased()):\(account)"
        Task.detached { [weak self] in
            let res = Self.runCommand("/usr/bin/open", args: ["-a", "Terminal", path])
            await MainActor.run { [weak self] in
                self?.flashMessage = res.status == 0
                    ? "Sign in to \(label) in the Terminal window, then come back"
                    : "Could not open Terminal for \(label)"
            }
        }
    }

    public func renameAccount(cli: String, account: String, to name: String) -> String? {
        let cleanCli = cli.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = "\(cleanCli):\(account)"
        var nicknames = Self.loadAccountNames(linkHome: linkHome)

        if trimmed.isEmpty {
            nicknames.removeValue(forKey: key)
            Self.saveAccountNames(nicknames, linkHome: linkHome)
            accounts = Self.loadAccounts(linkHome: linkHome, accountsRoot: accountsRoot, homeDir: homeDir)
            flashMessage = "Reset name for \(key)"
            return nil
        }

        guard trimmed.count <= 24 else {
            return "Display name must be 1-24 characters"
        }

        let currentAccounts = accounts.isEmpty
            ? Self.loadAccounts(linkHome: linkHome, accountsRoot: accountsRoot, homeDir: homeDir)
            : accounts
        if currentAccounts.contains(where: {
            $0.cli.lowercased() == cleanCli
                && $0.account != account
                && $0.displayName.lowercased() == trimmed.lowercased()
        }) {
            return "Name '\(trimmed)' is already used in \(cleanCli)"
        }

        nicknames[key] = trimmed
        Self.saveAccountNames(nicknames, linkHome: linkHome)
        accounts = Self.loadAccounts(linkHome: linkHome, accountsRoot: accountsRoot, homeDir: homeDir)
        flashMessage = "Renamed \(key) to \(trimmed)"
        return nil
    }

    public func removeAccount(cli: String, account: String) -> String? {
        guard account.lowercased() != "main" else {
            return "Cannot remove main account"
        }
        guard Parsers.isValidAccountName(account) else {
            return "Invalid account name"
        }

        let cleanCli = cli.lowercased()
        if cleanCli == "claude" || cleanCli == "codex" {
            let dir = accountsRoot.appendingPathComponent(cleanCli).appendingPathComponent(account)
            if FileManager.default.fileExists(atPath: dir.path) {
                do {
                    try FileManager.default.removeItem(at: dir)
                } catch {
                    return "Failed to remove account: \(error.localizedDescription)"
                }
            }
        } else if cleanCli == "agy" {
            for svc in ["ai-account.agy", "ai-account.agy-unified", "ai-account.agy-file", "ai-account.agy-file-unified"] {
                _ = Self.runCommand("security", args: ["delete-generic-password", "-s", svc, "-a", account])
            }
            var agyList = Self.loadAgyAccountNames(linkHome: linkHome)
            agyList.removeAll { $0 == account }
            Self.saveAgyAccountNames(agyList, linkHome: linkHome)
        }

        var nicknames = Self.loadAccountNames(linkHome: linkHome)
        if nicknames.removeValue(forKey: "\(cleanCli):\(account)") != nil {
            Self.saveAccountNames(nicknames, linkHome: linkHome)
        }

        let removedKey = "\(cleanCli):\(account)"
        var removed = Self.loadRemovedAccounts(linkHome: linkHome)
        removed.insert(removedKey)
        Self.saveRemovedAccounts(removed, linkHome: linkHome)
        Self.dropFromUsageCache(key: removedKey, linkHome: linkHome)

        accounts.removeAll { $0.cli.lowercased() == cleanCli && $0.account == account }
        flashMessage = "Removed \(cleanCli):\(account)"
        return nil
    }

    // MARK: - Background Scanners

    private struct PeerRecord: Decodable {
        let name: String?
        let cli: String?
        let model: String?
        let pane: String?
        let remote: Bool?
        let machine: String?
        let seen: Double?
    }

    private struct CachedAccount: Decodable {
        let cli: String
        let account: String
        let plan: String?
        let limits: [AccountLimit]?
        let inTmux: Bool?
    }

    // "cli:account" keys removed in HR (~/.ai-link/removed-accounts.json). Radar reads the same file,
    // so a removed account does not come back from the usage cache.
    nonisolated static func loadRemovedAccounts(linkHome: URL) -> Set<String> {
        let url = linkHome.appendingPathComponent("removed-accounts.json")
        guard let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Set(list)
    }

    nonisolated static func saveRemovedAccounts(_ keys: Set<String>, linkHome: URL) {
        let url = linkHome.appendingPathComponent("removed-accounts.json")
        try? FileManager.default.createDirectory(at: linkHome, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(keys.sorted()) { try? data.write(to: url, options: .atomic) }
    }

    /// Drops one account from usage-accounts.json, keeping every other entry exactly as it is.
    nonisolated static func dropFromUsageCache(key: String, linkHome: URL) {
        let url = linkHome.appendingPathComponent("usage-accounts.json")
        guard let data = try? Data(contentsOf: url),
              let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
        let kept = items.filter { "\($0["cli"] as? String ?? ""):\($0["account"] as? String ?? "")" != key }
        guard kept.count != items.count,
              let out = try? JSONSerialization.data(withJSONObject: kept, options: [.prettyPrinted]) else { return }
        try? out.write(to: url, options: .atomic)
    }

    nonisolated private static func loadAccountNames(linkHome: URL) -> [String: String] {
        let url = linkHome.appendingPathComponent("account-names.json")
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return decoded
    }

    nonisolated private static func saveAccountNames(_ names: [String: String], linkHome: URL) {
        let url = linkHome.appendingPathComponent("account-names.json")
        if let data = try? JSONEncoder().encode(names) {
            try? FileManager.default.createDirectory(at: linkHome, withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    nonisolated private static func loadAgyAccountNames(linkHome: URL) -> [String] {
        let url = linkHome.appendingPathComponent("agy-accounts.json")
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return decoded.filter { Parsers.isValidAccountName($0) }
    }

    nonisolated private static func saveAgyAccountNames(_ names: [String], linkHome: URL) {
        let url = linkHome.appendingPathComponent("agy-accounts.json")
        if let data = try? JSONEncoder().encode(names) {
            try? FileManager.default.createDirectory(at: linkHome, withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    nonisolated private static func loadAgyEmails(linkHome: URL) -> [String: String] {
        let url = linkHome.appendingPathComponent("agy-emails.json")
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return decoded
    }

    nonisolated private static func saveAgyEmails(_ emails: [String: String], linkHome: URL) {
        let url = linkHome.appendingPathComponent("agy-emails.json")
        if let data = try? JSONEncoder().encode(emails) {
            try? FileManager.default.createDirectory(at: linkHome, withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    public nonisolated static func autoDisplayName(account: String, email: String?, nickname: String?) -> String {
        if let nick = nickname?.trimmingCharacters(in: .whitespacesAndNewlines), !nick.isEmpty {
            return nick
        }
        // The account name (main, 2, work) is the title; the email is shown under it, not instead of it.
        return account
    }

    nonisolated private static func readClaudePlan(account: String, accountsRoot: URL, homeDir: URL) -> String? {
        let file = account == "main"
            ? homeDir.appendingPathComponent(".claude.json")
            : accountsRoot.appendingPathComponent("claude").appendingPathComponent(account).appendingPathComponent(".claude.json")
        guard let data = try? Data(contentsOf: file),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = json["oauthAccount"] as? [String: Any] else { return nil }
        for candidate in [oauth["organizationRateLimitTier"], oauth["seatTier"], oauth["organizationType"]] {
            let raw = (candidate as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if raw.contains("max_20x") || raw.contains("20x") { return "Max 20x" }
            if raw.contains("max_5x") || raw.contains("5x") { return "Max 5x" }
            if raw.contains("max") { return "Max" }
            if raw.contains("pro") { return "Pro" }
            if raw.contains("team") { return "Team" }
            if raw.contains("enterprise") { return "Enterprise" }
            if raw.contains("free") { return "Free" }
        }
        return nil
    }

    nonisolated private static func loadAccounts(linkHome: URL, accountsRoot: URL, homeDir: URL) -> [UsageAccount] {
        let nicknames = loadAccountNames(linkHome: linkHome)
        let activeAgy = (try? String(contentsOf: accountsRoot.appendingPathComponent("agy/current"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let activeAgyName = (activeAgy?.isEmpty == false) ? activeAgy! : "main"

        let cacheURL = linkHome.appendingPathComponent("usage-accounts.json")
        var byKey: [String: UsageAccount] = [:]

        if let data = try? Data(contentsOf: cacheURL),
           let rawItems = try? JSONSerialization.jsonObject(with: data) as? [Any] {
            // Decode item by item: one malformed entry must not hide the other accounts.
            let cached: [CachedAccount] = rawItems.compactMap { obj in
                guard let d = try? JSONSerialization.data(withJSONObject: obj) else { return nil }
                return try? JSONDecoder().decode(CachedAccount.self, from: d)
            }
            for item in cached {
                let email = Parsers.readAccountEmail(cli: item.cli, account: item.account, accountsRoot: accountsRoot, homeDir: homeDir)
                let key = "\(item.cli):\(item.account)"
                let resolvedPlan: String? = {
                    if let p = item.plan, !p.isEmpty { return p }
                    if item.cli == "claude" {
                        return readClaudePlan(account: item.account, accountsRoot: accountsRoot, homeDir: homeDir)
                    }
                    if item.cli == "agy", let lims = item.limits, !lims.isEmpty {
                        return lims.contains(where: { $0.group == "c+g" }) ? "AI Pro" : "Starter"
                    }
                    return nil
                }()
                let acct = UsageAccount(
                    cli: item.cli,
                    account: item.account,
                    email: email,
                    plan: resolvedPlan,
                    inTmux: item.inTmux ?? false,
                    isActiveAgy: item.cli == "agy" && item.account == activeAgyName,
                    limits: item.limits ?? [],
                    displayName: autoDisplayName(account: item.account, email: email, nickname: nicknames[key])
                )
                byKey[acct.id] = acct
            }
        }

        for cli in ["claude", "codex"] {
            let mainKey = "\(cli):main"
            if byKey[mainKey] == nil {
                let email = Parsers.readAccountEmail(cli: cli, account: "main", accountsRoot: accountsRoot, homeDir: homeDir)
                byKey[mainKey] = UsageAccount(
                    cli: cli,
                    account: "main",
                    email: email,
                    displayName: autoDisplayName(account: "main", email: email, nickname: nicknames[mainKey])
                )
            }
            let dir = accountsRoot.appendingPathComponent(cli)
            if let entries = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                for entry in entries {
                    let name = entry.lastPathComponent
                    guard Parsers.isValidAccountName(name) else { continue }
                    let key = "\(cli):\(name)"
                    if byKey[key] == nil {
                        let email = Parsers.readAccountEmail(cli: cli, account: name, accountsRoot: accountsRoot, homeDir: homeDir)
                        byKey[key] = UsageAccount(
                            cli: cli,
                            account: name,
                            email: email,
                            displayName: autoDisplayName(account: name, email: email, nickname: nicknames[key])
                        )
                    }
                }
            }
        }

        var agyEmails = loadAgyEmails(linkHome: linkHome)
        if let activeEmail = Parsers.readAccountEmail(cli: "agy", account: activeAgyName, accountsRoot: accountsRoot, homeDir: homeDir),
           agyEmails[activeAgyName] != activeEmail {
            agyEmails[activeAgyName] = activeEmail
            saveAgyEmails(agyEmails, linkHome: linkHome)
        }

        let agyNames = Set(["main", activeAgyName] + cachedKeychainAgyNames() + loadAgyAccountNames(linkHome: linkHome) + agyEmails.keys.filter { Parsers.isValidAccountName($0) })
        // Inactive agy logins are saved by ai-account in the keychain (service "ai-account.agy");
        // read only the email out of each and remember it. The token itself is never kept.
        var learned = false
        for name in agyNames where agyEmails[name] == nil && name != activeAgyName {
            let email = ["ai-account.agy", "ai-account.agy-unified"].lazy.compactMap { service in
                Parsers.agyEmailFromKeychainBlob(runCommand("security", args: ["find-generic-password", "-s", service, "-a", name, "-w"]).output)
            }.first
            if let email {
                agyEmails[name] = email
                learned = true
            }
        }
        if learned { saveAgyEmails(agyEmails, linkHome: linkHome) }

        for name in agyNames {
            let key = "agy:\(name)"
            let resolvedEmail = agyEmails[name]
            if let existing = byKey[key] {
                if existing.email == nil, let resolvedEmail {
                    byKey[key] = UsageAccount(
                        cli: existing.cli,
                        account: existing.account,
                        email: resolvedEmail,
                        plan: existing.plan,
                        inTmux: existing.inTmux,
                        isActiveAgy: existing.isActiveAgy,
                        limits: existing.limits,
                        displayName: autoDisplayName(account: existing.account, email: resolvedEmail, nickname: nicknames[key])
                    )
                }
            } else {
                byKey[key] = UsageAccount(
                    cli: "agy",
                    account: name,
                    email: resolvedEmail,
                    isActiveAgy: name == activeAgyName,
                    displayName: autoDisplayName(account: name, email: resolvedEmail, nickname: nicknames[key])
                )
            }
        }

        for key in loadRemovedAccounts(linkHome: linkHome) where !key.hasSuffix(":main") {
            byKey.removeValue(forKey: key)
        }

        let order = ["claude": 0, "codex": 1, "agy": 2]
        return byKey.values.sorted { lhs, rhs in
            let lo = order[lhs.cli] ?? 9
            let ro = order[rhs.cli] ?? 9
            if lo != ro { return lo < ro }
            if lhs.account == "main" && rhs.account != "main" { return true }
            if rhs.account == "main" && lhs.account != "main" { return false }
            return lhs.account.localizedCaseInsensitiveCompare(rhs.account) == .orderedAscending
        }
    }

    // `security dump-keychain` takes ~4 s and keeps securityd busy: run it at most every 5 minutes.
    nonisolated private static let keychainLock = NSLock()
    nonisolated(unsafe) private static var keychainCache: (at: Date, names: [String])? = nil

    nonisolated private static func cachedKeychainAgyNames() -> [String] {
        keychainLock.lock()
        if let c = keychainCache, Date().timeIntervalSince(c.at) < 300 { keychainLock.unlock(); return c.names }
        keychainLock.unlock()
        let names = Parsers.parseAgyKeychain(runCommand("security", args: ["dump-keychain"]).output)
        keychainLock.lock(); keychainCache = (Date(), names); keychainLock.unlock()
        return names
    }

    nonisolated private static func loadRelayStatus(linkHome: URL) -> RelayStatus {
        let configured = FileManager.default.fileExists(atPath: linkHome.appendingPathComponent("cloud.json").path)
        let agentRunning = runCommand("pgrep", args: ["-f", "cloud-agent.mjs"]).status == 0
        let hasLanKey = FileManager.default.fileExists(atPath: linkHome.appendingPathComponent("lan.key").path)
        let lanRunning = hasLanKey && runCommand("pgrep", args: ["-f", "lan.mjs"]).status == 0

        var machines = Set<String>()
        let nowMs = Date().timeIntervalSince1970 * 1000.0
        let peersDir = linkHome.appendingPathComponent("peers")
        if let files = try? FileManager.default.contentsOfDirectory(at: peersDir, includingPropertiesForKeys: nil) {
            for file in files where file.pathExtension == "json" {
                guard let data = try? Data(contentsOf: file),
                      let peer = try? JSONDecoder().decode(PeerRecord.self, from: data),
                      peer.remote == true,
                      let machine = peer.machine, !machine.isEmpty,
                      let seen = peer.seen, (nowMs - seen) <= 60_000 else {
                    continue
                }
                machines.insert(machine)
            }
        }

        return RelayStatus(
            configured: configured,
            agentRunning: agentRunning,
            lanRunning: lanRunning,
            lanMachines: machines.sorted()
        )
    }

    nonisolated private static func sampleCpu(
        prev: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?
    ) -> (Double, (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?) {
        var numCPUs: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCpuInfo: mach_msg_type_number_t = 0
        let result = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &numCPUs,
            &cpuInfo,
            &numCpuInfo
        )
        guard result == KERN_SUCCESS, let cpuInfo else {
            return (0, prev)
        }
        defer {
            let size = vm_size_t(Int(numCpuInfo) * MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: cpuInfo), size)
        }

        var user: UInt64 = 0
        var system: UInt64 = 0
        var idle: UInt64 = 0
        var nice: UInt64 = 0

        for i in 0..<Int(numCPUs) {
            let base = i * Int(CPU_STATE_MAX)
            user += UInt64(UInt32(bitPattern: cpuInfo[base + Int(CPU_STATE_USER)]))
            system += UInt64(UInt32(bitPattern: cpuInfo[base + Int(CPU_STATE_SYSTEM)]))
            idle += UInt64(UInt32(bitPattern: cpuInfo[base + Int(CPU_STATE_IDLE)]))
            nice += UInt64(UInt32(bitPattern: cpuInfo[base + Int(CPU_STATE_NICE)]))
        }

        let current = (user: user, system: system, idle: idle, nice: nice)
        guard let prev else {
            return (0, current)
        }
        let dUser = user >= prev.user ? user - prev.user : 0
        let dSys = system >= prev.system ? system - prev.system : 0
        let dIdle = idle >= prev.idle ? idle - prev.idle : 0
        let dNice = nice >= prev.nice ? nice - prev.nice : 0
        let total = dUser + dSys + dIdle + dNice
        guard total > 0 else { return (0, current) }
        let busy = Double(dUser + dSys + dNice)
        return (min(1.0, max(0.0, busy / Double(total))), current)
    }

    nonisolated private static func sampleVitals(
        prevCpu: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?
    ) -> (MacVitals, (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?) {
        let (cpuFrac, nextCpu) = sampleCpu(prev: prevCpu)

        let vmOut = runCommand("vm_stat", args: []).output
        let memFrac = Parsers.parseVmStat(vmOut, totalBytes: ProcessInfo.processInfo.physicalMemory)

        let diskPath = FileManager.default.fileExists(atPath: "/System/Volumes/Data") ? "/System/Volumes/Data" : "/"
        let dfOut = runCommand("df", args: ["-k", diskPath]).output
        let disk = Parsers.parseDf(dfOut)

        let battOut = runCommand("pmset", args: ["-g", "batt"]).output
        let batt = Parsers.parseBattery(battOut)

        let uptimeOut = runCommand("uptime", args: []).output
        let (uptimeStr, loadAvg) = Parsers.parseUptimeLoad(uptimeOut)

        let topOut = runCommand("ps", args: ["-Ao", "pcpu=,comm=", "-r"]).output
        var topProc = ""
        if let firstLine = topOut.components(separatedBy: .newlines).first?.trimmingCharacters(in: .whitespaces),
           !firstLine.isEmpty {
            let parts = firstLine.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
            if parts.count == 2, let pct = Double(parts[0]) {
                let procName = URL(fileURLWithPath: String(parts[1])).lastPathComponent
                topProc = "\(String(procName.prefix(14))) \(Int(pct.rounded()))%"
            }
        }

        let vitals = MacVitals(
            cpuFrac: cpuFrac,
            memFrac: memFrac,
            diskUsedFrac: disk?.usedFrac ?? 0,
            diskFreeGB: disk?.freeGB ?? 0,
            battPct: batt?.pct,
            battState: batt?.state ?? "",
            loadAvg: loadAvg,
            uptime: uptimeStr,
            topProc: topProc
        )
        return (vitals, nextCpu)
    }

    // MARK: - Shell & App Helpers

    private struct CommandResult {
        let status: Int32
        let output: String
    }

    nonisolated private static func runCommand(_ executable: String, args: [String]) -> CommandResult {
        let process = Process()
        if executable.hasPrefix("/") {
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = args
        } else {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = [executable] + args
        }

        var env = ProcessInfo.processInfo.environment
        let defaultPath = "/opt/homebrew/bin:/Users/peemaimac/.local/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        if let existing = env["PATH"], !existing.isEmpty {
            env["PATH"] = "\(defaultPath):\(existing)"
        } else {
            env["PATH"] = defaultPath
        }
        process.environment = env

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let output = String(data: data, encoding: .utf8) ?? ""
            return CommandResult(status: process.terminationStatus, output: output)
        } catch {
            return CommandResult(status: -1, output: "")
        }
    }
}

// MARK: - Boss office

extension LinkMonitor {
    public var bosses: [OfficeWorker] { officeWorkers.filter { $0.isBoss } }

    public func hireBoss(name: String, cli: String, account: String, roomId: String?) {
        hireOfficeWorker(
            name: name, cli: cli, workingDir: "", role: "Boss", department: "BOSS",
            account: account, roomId: roomId
        )
        if let idx = officeWorkers.indices.last {
            officeWorkers[idx].isBoss = true
            saveOfficeWorkersPublic()
        }
    }

    public func workers(inRoom id: String, department: String) -> [OfficeWorker] {
        let d = department.uppercased()
        return workers(inRoom: id).filter { $0.department.uppercased() == d }
    }

    public func setWorkerDepartment(_ workerId: String, department: String) {
        let d = department.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !d.isEmpty, let idx = officeWorkers.firstIndex(where: { $0.id == workerId }) else { return }
        let w = officeWorkers[idx]
        let rid = w.roomId ?? officeRooms.first?.id
        let used = Set(officeWorkers.filter { o in
            o.id != workerId && o.department.uppercased() == d
                && (o.roomId ?? officeRooms.first?.id) == rid
        }.map(\.deskIndex))
        var desk = 0
        while used.contains(desk) { desk += 1 }
        officeWorkers[idx].department = d
        officeWorkers[idx].deskIndex = desk
        saveOfficeWorkers()
    }

    public func setJobPrompt(_ workerId: String, _ text: String) {
        guard let idx = officeWorkers.firstIndex(where: { $0.id == workerId }) else { return }
        officeWorkers[idx].jobPrompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
        saveOfficeWorkers()
    }

    public func setWorkerModel(workerId: String, model: String?) {
        guard let idx = officeWorkers.firstIndex(where: { $0.id == workerId }) else { return }
        officeWorkers[idx].model = Self.sanitizedModel(model)
        saveOfficeWorkers()
    }

    public func modelChoices(cli: String) -> [String] {
        let key = cli.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let loaded = teamModels[key], !loaded.isEmpty {
            return loaded
        }
        switch key {
        case "claude":
            return ["haiku", "sonnet", "opus"]
        case "codex":
            return ["gpt-6-luna", "gpt-5.6-terra", "gpt-5.6-luna"]
        default: // "agy"
            return [
                "gemini-4-hydrogen-low",
                "gemini-4-hydrogen-medium",
                "gemini-4-hydrogen-high",
                "claude-sonnet-5-5-low",
                "claude-sonnet-5-5-medium",
                "claude-sonnet-5-5-high",
            ]
        }
    }

    public func systemPrompt(for worker: OfficeWorker, folderOverride: String? = nil) -> String {
        let rid = worker.roomId ?? selectedRoomId ?? officeRooms.first?.id
        let room = rid.flatMap { id in officeRooms.first(where: { $0.id == id }) }
        let roomName = room?.name ?? "Studio"
        let cleanOverride = folderOverride?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanWorkerDir = worker.workingDir.trimmingCharacters(in: .whitespacesAndNewlines)
        let folder = !cleanOverride.isEmpty
            ? cleanOverride
            : (!cleanWorkerDir.isEmpty ? cleanWorkerDir : (room?.folder ?? homeDir.path))
        let roomCrew = rid.map { workers(inRoom: $0) } ?? officeWorkers
        let teammates = roomCrew.filter { $0.id != worker.id }
        let bossName = (roomCrew.first(where: { $0.isBoss }) ?? officeWorkers.first(where: { $0.isBoss }))?.name
        let hireLimit = max(0, min(8, room?.hireLimit ?? 0))
        let bossHired = rid.map { hiredCount(roomId: $0) } ?? 0
        return Parsers.workerSystemPrompt(
            worker: worker,
            roomName: roomName,
            folder: folder,
            teammates: teammates,
            bossName: bossName,
            hireLimit: hireLimit,
            hiredByBossCount: bossHired
        )
    }

    public func makeBoss(_ workerId: String, _ on: Bool) {
        guard let idx = officeWorkers.firstIndex(where: { $0.id == workerId }) else { return }
        officeWorkers[idx].isBoss = on
        officeWorkers[idx].role = on ? "Boss" : "Engineer"
        officeWorkers[idx].department = on ? "BOSS" : "ENG"
        saveOfficeWorkers()
    }

    fileprivate func saveOfficeWorkersPublic() { saveOfficeWorkers() }

    nonisolated fileprivate static func loadBossProjects(linkHome: URL) -> [BossProject] {
        let dir = linkHome.appendingPathComponent("office/projects")
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        var list: [BossProject] = []
        for f in files where f.pathExtension == "json" {
            guard let data = try? Data(contentsOf: f),
                  let project = try? dec.decode(BossProject.self, from: data) else { continue }
            list.append(project)
        }
        list.sort { $0.createdAt > $1.createdAt }
        return Array(list.prefix(20))
    }

    private func refreshBossProjects() {
        let dir = linkHome.appendingPathComponent("office/projects")
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil),
              files.contains(where: { $0.pathExtension == "json" }) else { return }
        bossProjects = Self.loadBossProjects(linkHome: linkHome)
    }

    private func resolvedOfficeScriptPath() -> String {
        if !officeScriptPath.isEmpty { return officeScriptPath }
        if let env = ProcessInfo.processInfo.environment["LINK_OFFICE_SCRIPT"], !env.isEmpty {
            return env
        }
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("office.mjs"),
           FileManager.default.fileExists(atPath: bundled.path) {
            return bundled.path
        }
        return homeDir.appendingPathComponent(".claude/mods/ai-link/link-bridge/office.mjs").path
    }

    private func runOfficeCommand(_ args: [String]) {
        let script = resolvedOfficeScriptPath()
        let home = self.linkHome
        if let runner = officeProcessRunner {
            runner(script, args, home)
            return
        }
        Task.detached(priority: .userInitiated) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            proc.arguments = ["node", script] + args
            var env = ProcessInfo.processInfo.environment
            let extra = "/opt/homebrew/bin:/Users/peemaimac/.local/bin:/usr/local/bin:/usr/bin:/bin"
            env["PATH"] = env["PATH"].map { "\(extra):\($0)" } ?? extra
            env["LINK_HOME"] = home.path
            proc.environment = env
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            try? proc.run()
            proc.waitUntilExit()
        }
    }

    private struct BossRequestBoss: Encodable {
        let name: String
        let cli: String
        let account: String
        let jobPrompt: String
    }

    private struct BossRequestWorker: Encodable {
        let name: String
        let cli: String
        let account: String
        let role: String
        let dept: String
        let jobPrompt: String
    }

    private struct BossRequestPayload: Encodable {
        let pid: String
        let goal: String
        let folder: String
        let roomId: String?
        let boss: BossRequestBoss
        let team: BossTeamOptions
        let workers: [BossRequestWorker]
        let createdAt: Date
    }

    public func startBossProject(goal: String, bossId: String? = nil, roomId: String? = nil, team: BossTeamOptions = .init()) {
        let cleanGoal = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanGoal.isEmpty else { return }
        let boss = officeWorkers.first(where: { $0.isBoss && $0.id == bossId })
            ?? bosses.first(where: { roomId != nil && $0.roomId == roomId })
            ?? bosses.first
        guard let boss else {
            flashMessage = "Hire a boss first (Boss Office → HIRE BOSS)"
            return
        }
        let clampedTeam = BossTeamOptions(
            maxWorkers: team.maxWorkers,
            workerIds: team.workerIds,
            allowHire: team.allowHire,
            maxParallel: team.maxParallel
        )
        let pid = UUID().uuidString
        let targetRoomId = roomId ?? boss.roomId
        let folder: String
        if let rid = targetRoomId, let room = officeRooms.first(where: { $0.id == rid }),
           !room.folder.trimmingCharacters(in: .whitespaces).isEmpty {
            folder = room.folder
        } else {
            folder = boss.workingDir
        }
        let pickedSet = Set(clampedTeam.workerIds)
        let pickedWorkers = pickedSet.isEmpty
            ? []
            : officeWorkers.filter { !$0.isBoss && pickedSet.contains($0.id) }.map { w in
                BossRequestWorker(
                    name: w.name,
                    cli: w.cli,
                    account: w.account,
                    role: w.role,
                    dept: w.department,
                    jobPrompt: systemPrompt(for: w, folderOverride: folder)
                )
            }
        let req = BossRequestPayload(
            pid: pid,
            goal: cleanGoal,
            folder: folder,
            roomId: targetRoomId,
            boss: BossRequestBoss(
                name: boss.name,
                cli: boss.cli,
                account: boss.account,
                jobPrompt: systemPrompt(for: boss, folderOverride: folder)
            ),
            team: clampedTeam,
            workers: pickedWorkers,
            createdAt: Date()
        )
        let reqDir = linkHome.appendingPathComponent("office/requests")
        let reqURL = reqDir.appendingPathComponent("\(pid).json")
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(req) {
            try? FileManager.default.createDirectory(at: reqDir, withIntermediateDirectories: true)
            try? data.write(to: reqURL, options: .atomic)
        }
        let project = BossProject(
            id: pid,
            goal: cleanGoal,
            roomId: targetRoomId,
            bossId: boss.id,
            status: .planning,
            log: ["goal: \(cleanGoal)"],
            team: clampedTeam
        )
        bossProjects.insert(project, at: 0)
        if bossProjects.count > 20 { bossProjects = Array(bossProjects.prefix(20)) }
        runOfficeCommand(["start", pid])
    }

    public func cancelBossProject(_ id: String) {
        if let i = bossProjects.firstIndex(where: { $0.id == id }) {
            bossProjects[i].status = .failed
            bossProjects[i].log.append("cancelled")
            bossProjects[i].updatedAt = Date()
        }
        runOfficeCommand(["stop", id])
    }

    public func bossPanePreview(_ pid: String) -> [(name: String, text: String)] {
        guard let project = bossProjects.first(where: { $0.id == pid }) else { return [] }
        return project.panes.compactMap { paneInfo in
            guard !paneInfo.pane.isEmpty else { return nil }
            let raw = paneCaptureRunner?(paneInfo.pane) ?? Self.captureTmuxPane(paneInfo.pane)
            let lines = raw.split(separator: "\n", omittingEmptySubsequences: false).suffix(15)
            return (name: paneInfo.name, text: lines.joined(separator: "\n"))
        }
    }

    nonisolated private static func captureTmuxPane(_ pane: String) -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = ["tmux", "capture-pane", "-p", "-t", pane]
        var env = ProcessInfo.processInfo.environment
        let extra = "/opt/homebrew/bin:/Users/peemaimac/.local/bin:/usr/local/bin:/usr/bin:/bin"
        env["PATH"] = env["PATH"].map { "\(extra):\($0)" } ?? extra
        proc.environment = env
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            return String(data: data, encoding: .utf8) ?? ""
        } catch {
            return ""
        }
    }

    func pollStudioInbox() {
        let dir = linkHome.appendingPathComponent("studio-inbox")
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for f in files.filter({ $0.pathExtension == "json" }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let data = try? Data(contentsOf: f)
            try? FileManager.default.removeItem(at: f)
            guard let data,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let action = obj["action"] as? String else { continue }
            switch action {
            case "add":
                let name = (obj["name"] as? String) ?? ""
                let folder = ((obj["folder"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                _ = addOfficeRoom(name: name, folder: folder.isEmpty ? homeDir.path : folder)
            case "rename":
                if let id = obj["id"] as? String, let name = obj["name"] as? String {
                    renameOfficeRoom(id, to: name)
                }
            case "folder":
                if let id = obj["id"] as? String, let folder = obj["folder"] as? String {
                    setRoomFolder(id, folder: folder)
                }
            case "delete":
                if let id = obj["id"] as? String {
                    removeOfficeRoom(id)
                }
            case "deptAdd":
                if let id = obj["id"] as? String, let dept = obj["dept"] as? String {
                    _ = addDepartment(dept, toRoom: id)
                }
            case "deptRemove":
                if let id = obj["id"] as? String, let dept = obj["dept"] as? String {
                    _ = removeDepartment(dept, fromRoom: id)
                }
            case "deptMove":
                if let id = obj["id"] as? String,
                   let dept = obj["dept"] as? String,
                   let delta = (obj["delta"] as? Int) ?? (obj["delta"] as? NSNumber)?.intValue {
                    moveDepartment(dept, inRoom: id, by: delta)
                }
            case "hireLimit":
                if let id = (obj["id"] as? String) ?? (obj["roomId"] as? String),
                   let limit = (obj["limit"] as? Int) ?? (obj["limit"] as? NSNumber)?.intValue {
                    setHireLimit(roomId: id, limit: limit)
                }
            case "hire":
                let bossIdRaw = ((obj["bossId"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let matchedBoss = officeWorkers.first { w in
                    guard !bossIdRaw.isEmpty else { return false }
                    return w.id == bossIdRaw || (w.isBoss && w.name.caseInsensitiveCompare(bossIdRaw) == .orderedSame)
                } ?? officeWorkers.first { $0.isBoss && !bossIdRaw.isEmpty && $0.name == bossIdRaw }
                let requestedRoom = (obj["roomId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                guard let targetRoomId = requestedRoom ?? matchedBoss?.roomId ?? officeRooms.first?.id,
                      let room = officeRooms.first(where: { $0.id == targetRoomId }) else {
                    continue
                }
                let bossName = matchedBoss?.name ?? (bossIdRaw.isEmpty ? "Boss" : bossIdRaw)
                let limit = max(0, min(8, room.hireLimit ?? 0))
                let used = hiredCount(roomId: targetRoomId)
                guard used < limit else {
                    flashMessage = "\(bossName) hit hire limit (\(used)/\(limit))"
                    continue
                }
                let rawCli = ((obj["cli"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let cleanCli = ["agy", "codex", "claude"].contains(rawCli) ? rawCli : (matchedBoss?.cli ?? "claude")
                let rawName = ((obj["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let finalName = rawName.isEmpty
                    ? Parsers.suggestWorkerName(cli: cleanCli, existing: officeWorkers.map(\.name))
                    : rawName
                let rawDept = ((obj["department"] as? String) ?? (obj["dept"] as? String) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                let cleanDept = rawDept.isEmpty ? "ENG" : rawDept
                let role: String = cleanDept == "ENG" ? "Engineer" : OfficeDepartments.label(cleanDept)
                let job = ((obj["job"] as? String) ?? (obj["jobPrompt"] as? String) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let roomFolder = room.folder.trimmingCharacters(in: .whitespacesAndNewlines)
                let workingDir = roomFolder.isEmpty ? homeDir.path : roomFolder
                let account = (matchedBoss?.cli == cleanCli) ? (matchedBoss?.account ?? "main") : "main"
                let usedDesks = Set(workers(inRoom: targetRoomId).map(\.deskIndex))
                var desk = 0
                while usedDesks.contains(desk) { desk += 1 }
                let hired = OfficeWorker(
                    name: finalName,
                    role: role,
                    department: cleanDept,
                    cli: cleanCli,
                    workingDir: workingDir,
                    deskIndex: desk,
                    roomId: targetRoomId,
                    account: account,
                    isBoss: false,
                    jobPrompt: job,
                    hiredByBoss: true
                )
                officeWorkers.append(hired)
                saveOfficeWorkers()
                flashMessage = "\(bossName) hired \(finalName)"
            default:
                break
            }
        }
    }

    fileprivate func pollBossInbox() {
        let dir = linkHome.appendingPathComponent("boss-inbox")
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for f in files.filter({ $0.pathExtension == "json" }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let data = try? Data(contentsOf: f)
            try? FileManager.default.removeItem(at: f)
            guard let data, let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let goal = obj["goal"] as? String else { continue }
            let room = (obj["roomId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let boss = (obj["bossId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            startBossProject(goal: goal, bossId: boss, roomId: room)
        }
    }
}

// MARK: - Team

extension LinkMonitor {
    private struct TeamListPayload: Decodable {
        let ok: Bool
        let session: String?
        let window: String?
        let panes: [TeamPane]?
        let reason: String?
    }

    private struct TeamModelsPayload: Decodable {
        let ok: Bool
        let models: [String: [String]]?
        let reason: String?
    }

    private struct TeamActionPayload: Decodable {
        let ok: Bool
        let reason: String?
    }

    nonisolated private static func lastJSONLineData(from output: String) -> Data? {
        guard let line = output
            .components(separatedBy: .newlines)
            .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            .last(where: { !$0.isEmpty }) else {
            return nil
        }
        return line.data(using: .utf8)
    }

    nonisolated public static func parseTeamList(_ output: String) -> [TeamPane]? {
        guard let data = lastJSONLineData(from: output),
              let payload = try? JSONDecoder().decode(TeamListPayload.self, from: data) else {
            return nil
        }
        if payload.ok {
            return payload.panes ?? []
        }
        return []
    }

    nonisolated public static func parseTeamModels(_ output: String) -> [String: [String]]? {
        guard let data = lastJSONLineData(from: output),
              let payload = try? JSONDecoder().decode(TeamModelsPayload.self, from: data),
              payload.ok else {
            return nil
        }
        return payload.models ?? [:]
    }

    nonisolated private static func parseTeamAction(_ output: String, status: Int32) -> (ok: Bool, reason: String) {
        guard let data = lastJSONLineData(from: output),
              let payload = try? JSONDecoder().decode(TeamActionPayload.self, from: data) else {
            let trimmed = output
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .last(where: { !$0.isEmpty }) ?? ""
            let fallback = trimmed.isEmpty ? "team.mjs failed (exit \(status))" : trimmed
            return (false, fallback)
        }
        return (payload.ok, payload.reason ?? (payload.ok ? "" : "team.mjs error"))
    }

    nonisolated private static func resolvedTeamScriptPath(overridePath: String, homeDir: URL) -> String {
        if !overridePath.isEmpty { return overridePath }
        if let env = ProcessInfo.processInfo.environment["LINK_TEAM_SCRIPT"], !env.isEmpty {
            return env
        }
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("team.mjs"),
           FileManager.default.fileExists(atPath: bundled.path) {
            return bundled.path
        }
        return homeDir.appendingPathComponent(".claude/mods/ai-link/link-bridge/team.mjs").path
    }

    nonisolated private static func runTeamProcess(script: String, args: [String], linkHome: URL) -> (status: Int32, output: String) {
        guard FileManager.default.fileExists(atPath: script) else {
            return (-1, "{\"ok\":false,\"reason\":\"team.mjs missing\"}")
        }
        let nodePath = FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/node")
            ? "/opt/homebrew/bin/node"
            : "/usr/bin/env"
        let processArgs = nodePath == "/usr/bin/env" ? (["node", script] + args) : ([script] + args)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: nodePath)
        proc.arguments = processArgs
        var env = ProcessInfo.processInfo.environment
        let extra = "/opt/homebrew/bin:/Users/peemaimac/.local/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = env["PATH"].map { "\(extra):\($0)" } ?? extra
        env["LINK_HOME"] = linkHome.path
        proc.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        do {
            try proc.run()
            // Drain stderr on another thread so a chatty script cannot fill the pipe and deadlock.
            var errData = Data()
            let errDone = DispatchSemaphore(value: 0)
            DispatchQueue.global(qos: .utility).async {
                errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                errDone.signal()
            }
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            errDone.wait()
            proc.waitUntilExit()
            let out = String(data: data, encoding: .utf8) ?? ""
            if !out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return (proc.terminationStatus, out)
            }
            let err = String(data: errData, encoding: .utf8) ?? ""
            return (proc.terminationStatus, err)
        } catch {
            return (-1, "{\"ok\":false,\"reason\":\"\(error.localizedDescription)\"}")
        }
    }

    public func refreshTeam(forceModels: Bool = false) {
        guard !isRefreshingTeam else { return }
        isRefreshingTeam = true

        let script = Self.resolvedTeamScriptPath(overridePath: teamScriptPath, homeDir: homeDir)
        let linkHome = self.linkHome
        let loadModels = forceModels || !teamModelsLoaded

        Task.detached(priority: .utility) { [weak self] in
            guard FileManager.default.fileExists(atPath: script) else {
                await MainActor.run { [weak self] in
                    self?.isRefreshingTeam = false
                }
                return
            }

            let listRes = Self.runTeamProcess(script: script, args: ["list", "--all"], linkHome: linkHome)
            let parsedPanes = Self.parseTeamList(listRes.output)

            var parsedModels: [String: [String]]? = nil
            if loadModels {
                let modelsRes = Self.runTeamProcess(script: script, args: ["models"], linkHome: linkHome)
                parsedModels = Self.parseTeamModels(modelsRes.output)
            }

            await MainActor.run { [weak self] in
                guard let self else { return }
                if let parsedPanes {
                    self.teamPanes = parsedPanes
                    self.refreshTmuxTeam()
                }
                if let parsedModels {
                    self.teamModels = parsedModels
                    self.teamModelsLoaded = true
                }
                self.isRefreshingTeam = false
            }
        }
    }

    public func teamAction(_ args: [String]) async -> (ok: Bool, reason: String) {
        let script = Self.resolvedTeamScriptPath(overridePath: teamScriptPath, homeDir: homeDir)
        let linkHome = self.linkHome

        let outcome: (result: (ok: Bool, reason: String), panes: [TeamPane]?) = await Task.detached(priority: .userInitiated) {
            let res = Self.runTeamProcess(script: script, args: args, linkHome: linkHome)
            let parsed = Self.parseTeamAction(res.output, status: res.status)
            var updatedPanes: [TeamPane]? = nil
            if parsed.ok {
                let listRes = Self.runTeamProcess(script: script, args: ["list", "--all"], linkHome: linkHome)
                updatedPanes = Self.parseTeamList(listRes.output)
            }
            return (parsed, updatedPanes)
        }.value

        if let panes = outcome.panes {
            self.teamPanes = panes
        }
        return outcome.result
    }
}

// MARK: - Desk

extension LinkMonitor {
    nonisolated private static let allowedDeskScripts: Set<String> = [
        "team.mjs",
        "skills-sync.mjs",
        "rules-sync.mjs",
    ]

    nonisolated private static let allowedTerminalKeys: Set<String> = [
        "Enter", "Escape", "C-c", "C-d", "Up", "Down", "Left", "Right",
        "Tab", "BTab", "BSpace", "PageUp", "PageDown",
    ]

    private struct DeskStatsPayload: Decodable {
        let ok: Bool
        let panes: [PaneStats]?
        let mac: MacLoad?
    }

    private struct DeskBoardPayload: Decodable {
        let ok: Bool
        let tasks: [BoardTask]?
    }

    private struct TeamPresetsPayload: Decodable {
        let ok: Bool
        let presets: [TeamPreset]?
        let items: [TeamPreset]?
    }

    private struct SkillsListPayload: Decodable {
        let ok: Bool
        let skills: [SkillInfo]?
    }

    private struct SharedRulesPayload: Decodable {
        let ok: Bool
        let text: String?
    }

    nonisolated private static var resolvedTmuxPath: String {
        let homebrew = "/opt/homebrew/bin/tmux"
        if FileManager.default.isExecutableFile(atPath: homebrew) { return homebrew }
        return "/usr/bin/env"
    }

    nonisolated private static func runTmuxDirect(_ args: [String]) -> (status: Int32, output: String) {
        let tmuxPath = resolvedTmuxPath
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: tmuxPath)
        proc.arguments = tmuxPath == "/usr/bin/env" ? (["tmux"] + args) : args
        var env = ProcessInfo.processInfo.environment
        let extra = "/opt/homebrew/bin:/Users/peemaimac/.local/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = env["PATH"].map { "\(extra):\($0)" } ?? extra
        proc.environment = env

        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            return (proc.terminationStatus, String(data: data, encoding: .utf8) ?? "")
        } catch {
            return (-1, "")
        }
    }

    nonisolated private static func captureTmuxTerminal(pane: String) -> String? {
        guard !pane.isEmpty else { return nil }
        let res = runTmuxDirect(["capture-pane", "-p", "-e", "-J", "-t", pane, "-S", "-300"])
        guard res.status == 0 else { return nil }
        return res.output
    }

    nonisolated private static func resolvedDeskScriptPath(script: String, teamOverride: String, homeDir: URL) -> String? {
        let fileName = (script as NSString).lastPathComponent
        let normalized = fileName.hasSuffix(".mjs") ? fileName : "\(fileName).mjs"
        guard allowedDeskScripts.contains(normalized) else { return nil }

        if normalized == "team.mjs", !teamOverride.isEmpty {
            return teamOverride
        }
        if let dir = ProcessInfo.processInfo.environment["LINK_DESK_SCRIPT_DIR"], !dir.isEmpty {
            return URL(fileURLWithPath: dir).appendingPathComponent(normalized).path
        }
        if normalized == "team.mjs",
           let env = ProcessInfo.processInfo.environment["LINK_TEAM_SCRIPT"], !env.isEmpty {
            return env
        }
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent(normalized),
           FileManager.default.fileExists(atPath: bundled.path) {
            return bundled.path
        }
        return homeDir.appendingPathComponent(".claude/mods/ai-link/link-bridge/\(normalized)").path
    }

    nonisolated public static func parseDeskStats(_ output: String) -> DeskStats? {
        guard let data = lastJSONLineData(from: output),
              let payload = try? JSONDecoder().decode(DeskStatsPayload.self, from: data),
              payload.ok else {
            return nil
        }
        return DeskStats(panes: payload.panes ?? [], mac: payload.mac ?? .empty)
    }

    nonisolated public static func parseDeskBoard(_ output: String) -> [BoardTask]? {
        guard let data = lastJSONLineData(from: output),
              let payload = try? JSONDecoder().decode(DeskBoardPayload.self, from: data),
              payload.ok else {
            return nil
        }
        return payload.tasks ?? []
    }

    nonisolated public static func parseTeamPresets(_ output: String) -> [TeamPreset]? {
        guard let data = lastJSONLineData(from: output) else { return nil }
        if let payload = try? JSONDecoder().decode(TeamPresetsPayload.self, from: data) {
            guard payload.ok else { return nil }
            return payload.presets ?? payload.items ?? []
        }
        if let direct = try? JSONDecoder().decode([TeamPreset].self, from: data) {
            return direct
        }
        return nil
    }

    nonisolated public static func parseSkillsList(_ output: String) -> [SkillInfo]? {
        guard let data = lastJSONLineData(from: output),
              let payload = try? JSONDecoder().decode(SkillsListPayload.self, from: data),
              payload.ok else {
            return nil
        }
        return payload.skills ?? []
    }

    nonisolated public static func parseSharedRules(_ output: String) -> String? {
        guard let data = lastJSONLineData(from: output),
              let payload = try? JSONDecoder().decode(SharedRulesPayload.self, from: data),
              payload.ok else {
            return nil
        }
        return payload.text ?? ""
    }

    public func openTerminal(pane: String) {
        let trimmed = pane.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if activeTerminalPane != trimmed {
            terminalText = ""
        }
        activeTerminalPane = trimmed
        startTerminalLoop(for: trimmed)
    }

    public func closeTerminal() {
        activeTerminalPane = nil
        terminalPollTask?.cancel()
        terminalPollTask = nil
    }

    public func sendToPane(_ pane: String, text: String, enter: Bool = true) {
        let trimmed = pane.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        Task.detached(priority: .userInitiated) { [weak self] in
            if !text.isEmpty {
                _ = Self.runTmuxDirect(["send-keys", "-t", trimmed, "-l", "--", text])
            }
            if enter {
                _ = Self.runTmuxDirect(["send-keys", "-t", trimmed, "Enter"])
            }
            await MainActor.run { [weak self] in
                guard let self, self.deskVisible, self.activeTerminalPane == trimmed else { return }
                self.captureTerminalOnce(pane: trimmed)
            }
        }
    }

    public func sendKey(_ pane: String, key: String) {
        let trimmed = pane.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, Self.allowedTerminalKeys.contains(key) else { return }
        Task.detached(priority: .userInitiated) { [weak self] in
            _ = Self.runTmuxDirect(["send-keys", "-t", trimmed, key])
            await MainActor.run { [weak self] in
                guard let self, self.deskVisible, self.activeTerminalPane == trimmed else { return }
                self.captureTerminalOnce(pane: trimmed)
            }
        }
    }

    public func loadDesk(tab: String) {
        let normalized = tab.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        activeDeskTab = normalized
        if normalized != "resources" {
            deskStatsTask?.cancel()
            deskStatsTask = nil
        }

        let teamOverride = teamScriptPath
        let homeDir = self.homeDir
        let linkHome = self.linkHome

        switch normalized {
        case "resources":
            startDeskStatsLoop()
        case "board":
            guard let script = Self.resolvedDeskScriptPath(script: "team.mjs", teamOverride: teamOverride, homeDir: homeDir) else { return }
            Task.detached(priority: .utility) { [weak self] in
                let res = Self.runTeamProcess(script: script, args: ["board"], linkHome: linkHome)
                guard let parsed = Self.parseDeskBoard(res.output) else { return }
                await MainActor.run { [weak self] in
                    self?.deskBoard = parsed
                }
            }
        case "presets":
            guard let script = Self.resolvedDeskScriptPath(script: "team.mjs", teamOverride: teamOverride, homeDir: homeDir) else { return }
            Task.detached(priority: .utility) { [weak self] in
                let res = Self.runTeamProcess(script: script, args: ["preset", "list"], linkHome: linkHome)
                guard let parsed = Self.parseTeamPresets(res.output) else { return }
                await MainActor.run { [weak self] in
                    self?.teamPresets = parsed
                }
            }
        case "skills":
            guard let script = Self.resolvedDeskScriptPath(script: "skills-sync.mjs", teamOverride: teamOverride, homeDir: homeDir) else { return }
            Task.detached(priority: .utility) { [weak self] in
                let res = Self.runTeamProcess(script: script, args: ["list"], linkHome: linkHome)
                guard let parsed = Self.parseSkillsList(res.output) else { return }
                await MainActor.run { [weak self] in
                    self?.skills = parsed
                }
            }
        case "rules":
            guard let script = Self.resolvedDeskScriptPath(script: "rules-sync.mjs", teamOverride: teamOverride, homeDir: homeDir) else { return }
            Task.detached(priority: .utility) { [weak self] in
                let res = Self.runTeamProcess(script: script, args: ["get"], linkHome: linkHome)
                guard let parsed = Self.parseSharedRules(res.output) else { return }
                await MainActor.run { [weak self] in
                    self?.sharedRules = parsed
                }
            }
        default:
            break
        }
    }

    public func deskAction(script: String, args: [String]) async -> (ok: Bool, reason: String) {
        guard let scriptPath = Self.resolvedDeskScriptPath(script: script, teamOverride: teamScriptPath, homeDir: homeDir) else {
            return (false, "Unsupported desk script: \(script)")
        }
        let linkHome = self.linkHome
        let scriptName = (scriptPath as NSString).lastPathComponent

        let outcome: (result: (ok: Bool, reason: String), stats: DeskStats?, board: [BoardTask]?, presets: [TeamPreset]?, skills: [SkillInfo]?, rules: String?, panes: [TeamPane]?) =
            await Task.detached(priority: .userInitiated) {
                let res = Self.runTeamProcess(script: scriptPath, args: args, linkHome: linkHome)
                let parsed = Self.parseTeamAction(res.output, status: res.status)
                guard parsed.ok else {
                    return (parsed, nil, nil, nil, nil, nil, nil)
                }

                var nextStats: DeskStats? = nil
                var nextBoard: [BoardTask]? = nil
                var nextPresets: [TeamPreset]? = nil
                var nextSkills: [SkillInfo]? = nil
                var nextRules: String? = nil
                var nextPanes: [TeamPane]? = nil

                switch scriptName {
                case "team.mjs":
                    let sub = args.first ?? ""
                    if sub == "preset" {
                        let listRes = Self.runTeamProcess(script: scriptPath, args: ["preset", "list"], linkHome: linkHome)
                        nextPresets = Self.parseTeamPresets(listRes.output)
                        if args.contains("start") {
                            let teamRes = Self.runTeamProcess(script: scriptPath, args: ["list"], linkHome: linkHome)
                            nextPanes = Self.parseTeamList(teamRes.output)
                        }
                    } else if sub == "kill" {
                        let statsRes = Self.runTeamProcess(script: scriptPath, args: ["stats"], linkHome: linkHome)
                        nextStats = Self.parseDeskStats(statsRes.output)
                    } else if sub == "board" {
                        let boardRes = Self.runTeamProcess(script: scriptPath, args: ["board"], linkHome: linkHome)
                        nextBoard = Self.parseDeskBoard(boardRes.output)
                    } else if ["model", "add", "remove", "start"].contains(sub) {
                        let teamRes = Self.runTeamProcess(script: scriptPath, args: ["list"], linkHome: linkHome)
                        nextPanes = Self.parseTeamList(teamRes.output)
                    }
                case "skills-sync.mjs":
                    let listRes = Self.runTeamProcess(script: scriptPath, args: ["list"], linkHome: linkHome)
                    nextSkills = Self.parseSkillsList(listRes.output)
                case "rules-sync.mjs":
                    let getRes = Self.runTeamProcess(script: scriptPath, args: ["get"], linkHome: linkHome)
                    nextRules = Self.parseSharedRules(getRes.output)
                default:
                    break
                }

                return (parsed, nextStats, nextBoard, nextPresets, nextSkills, nextRules, nextPanes)
            }.value

        if let s = outcome.stats { self.deskStats = s }
        if let b = outcome.board { self.deskBoard = b }
        if let p = outcome.presets { self.teamPresets = p }
        if let k = outcome.skills { self.skills = k }
        if let r = outcome.rules { self.sharedRules = r }
        if let panes = outcome.panes { self.teamPanes = panes }
        return outcome.result
    }

    private func captureTerminalOnce(pane: String) {
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let captured = Self.captureTmuxTerminal(pane: pane) else { return }
            await MainActor.run { [weak self] in
                guard let self, self.deskVisible, self.activeTerminalPane == pane else { return }
                if captured != self.terminalText {
                    self.terminalText = captured
                }
            }
        }
    }

    private func startTerminalLoop(for pane: String) {
        terminalPollTask?.cancel()
        guard deskVisible, !pane.isEmpty else {
            terminalPollTask = nil
            return
        }
        terminalPollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.deskVisible, self.activeTerminalPane == pane else { break }
                let captured = await Task.detached(priority: .userInitiated) {
                    Self.captureTmuxTerminal(pane: pane)
                }.value
                guard !Task.isCancelled, self.deskVisible, self.activeTerminalPane == pane else { break }
                if let captured, captured != self.terminalText {
                    self.terminalText = captured
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    private func startDeskStatsLoop() {
        deskStatsTask?.cancel()
        guard deskVisible, activeDeskTab == "resources" else {
            deskStatsTask = nil
            return
        }
        guard let script = Self.resolvedDeskScriptPath(script: "team.mjs", teamOverride: teamScriptPath, homeDir: homeDir) else {
            deskStatsTask = nil
            return
        }
        let linkHome = self.linkHome
        deskStatsTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.deskVisible, self.activeDeskTab == "resources" else { break }
                if FileManager.default.fileExists(atPath: script) {
                    let parsed = await Task.detached(priority: .utility) {
                        let res = Self.runTeamProcess(script: script, args: ["stats"], linkHome: linkHome)
                        return Self.parseDeskStats(res.output)
                    }.value
                    guard !Task.isCancelled, self.deskVisible, self.activeDeskTab == "resources" else { break }
                    if let parsed {
                        self.deskStats = parsed
                    }
                }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    private func startDeskPollingIfNeeded() {
        if let pane = activeTerminalPane {
            startTerminalLoop(for: pane)
        }
        if activeDeskTab == "resources" {
            startDeskStatsLoop()
        }
    }

    private func stopDeskPolling() {
        terminalPollTask?.cancel()
        terminalPollTask = nil
        deskStatsTask?.cancel()
        deskStatsTask = nil
    }
}

// MARK: - Tmux team

extension LinkMonitor {
    public struct TmuxPaneSnapshot: Sendable {
        public let hash: String
        public let state: String
        public let since: Date

        public init(hash: String, state: String, since: Date) {
            self.hash = hash
            self.state = state
            self.since = since
        }
    }

    private struct PeerPresenceRecord: Decodable {
        let id: String?
        let name: String?
        let pane: String?
        let seen: Double?
        let state: String?
        let cwd: String?
    }

    /// Returns the studio room ID whose `folder` is the longest path-prefix match for `cwd`,
    /// falling back to the first room when no folder matches.
    nonisolated public static func studioRoomId(forCwd cwd: String, rooms: [OfficeRoom]) -> String? {
        guard !rooms.isEmpty else { return nil }
        let normalizedCwd = normalizePathPrefix(cwd)
        if normalizedCwd.isEmpty {
            return rooms.first?.id
        }
        var bestId: String? = nil
        var bestLen = -1
        for room in rooms {
            let folder = normalizePathPrefix(room.folder ?? "")
            guard !folder.isEmpty else { continue }
            if normalizedCwd == folder || normalizedCwd.hasPrefix(folder + "/") {
                if folder.count > bestLen {
                    bestLen = folder.count
                    bestId = room.id
                }
            }
        }
        return bestId ?? rooms.first?.id
    }

    nonisolated private static func normalizePathPrefix(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.count > 1 && s.hasSuffix("/") {
            s.removeLast()
        }
        return s
    }

    nonisolated public static func tmuxPaneCwdMap(linkHome: URL) -> [String: String] {
        let peersDir = linkHome.appendingPathComponent("peers")
        var map: [String: String] = [:]
        guard let files = try? FileManager.default.contentsOfDirectory(at: peersDir, includingPropertiesForKeys: nil) else {
            return map
        }
        let dec = JSONDecoder()
        for f in files where f.pathExtension == "json" {
            guard let data = try? Data(contentsOf: f),
                  let rec = try? dec.decode(PeerPresenceRecord.self, from: data),
                  let pane = rec.pane, !pane.isEmpty,
                  let cwd = rec.cwd, !cwd.isEmpty else { continue }
            map[pane] = cwd
        }
        return map
    }

    public var tmuxSessions: [String] {
        Array(Set(tmuxTeam.map(\.session).filter { !$0.isEmpty })).sorted()
    }

    public func tmuxMembers(inRoom roomId: String) -> [TmuxMember] {
        let rooms = officeRooms
        return tmuxTeam.filter { member in
            Self.studioRoomId(forCwd: tmuxPaneCwds[member.pane] ?? "", rooms: rooms) == roomId
        }
    }

    // MARK: - Tmux session departments (~/.ai-link/tmux-departments.json)

    nonisolated public static func loadTmuxDepartments(linkHome: URL) -> [String: String] {
        let url = linkHome.appendingPathComponent("tmux-departments.json")
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return decoded
    }

    nonisolated public static func saveTmuxDepartments(_ map: [String: String], linkHome: URL) {
        let url = linkHome.appendingPathComponent("tmux-departments.json")
        try? FileManager.default.createDirectory(at: linkHome, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(map) {
            try? data.write(to: url, options: .atomic)
        }
    }

    public func tmuxDepartment(for name: String) -> String? {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty,
              let raw = tmuxDepartments[key] ?? tmuxDepartments[key.lowercased()] else { return nil }
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return clean.isEmpty ? nil : clean
    }

    public func setTmuxDepartment(name: String, department: String) {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        let clean = department.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if clean.isEmpty {
            tmuxDepartments.removeValue(forKey: key)
        } else {
            tmuxDepartments[key] = clean
        }
        Self.saveTmuxDepartments(tmuxDepartments, linkHome: linkHome)
    }

    nonisolated public static func suggestedTmuxDepartment(for name: String) -> String? {
        let lower = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return nil }
        if lower == "agy-core" || lower.contains("core") { return "CORE" }
        if lower == "agy-ui" || lower.hasSuffix("-ui") || lower.contains("-ui-") { return "UI" }
        if lower == "agy-walk" || lower.contains("walk") { return "TOOLS" }
        if lower == "agy-gemini" || lower.contains("gemini") { return "MOBILE" }
        return nil
    }

    private struct PeerTaskRecord: Decodable {
        let toId: String?
        let toName: String?
        let status: String?
        let at: Double?
    }

    nonisolated public static func buildTmuxTeam(
        panes: [TeamPane],
        linkHome: URL,
        now: Date = Date(),
        prevCache: [String: TmuxPaneSnapshot] = [:],
        capturePane: ((String) -> String?)? = nil
    ) -> (members: [TmuxMember], cache: [String: TmuxPaneSnapshot]) {
        let peersDir = linkHome.appendingPathComponent("peers")
        var peerByPane: [String: PeerPresenceRecord] = [:]
        var peerByName: [String: PeerPresenceRecord] = [:]
        if let files = try? FileManager.default.contentsOfDirectory(at: peersDir, includingPropertiesForKeys: nil) {
            let dec = JSONDecoder()
            for f in files where f.pathExtension == "json" {
                guard let data = try? Data(contentsOf: f),
                      let rec = try? dec.decode(PeerPresenceRecord.self, from: data) else { continue }
                if let p = rec.pane, !p.isEmpty { peerByPane[p] = rec }
                if let n = rec.name, !n.isEmpty { peerByName[n] = rec }
            }
        }

        let tasksDir = linkHome.appendingPathComponent("tasks")
        var openTaskAtById: [String: Double] = [:]
        var openTaskAtByName: [String: Double] = [:]
        if let files = try? FileManager.default.contentsOfDirectory(at: tasksDir, includingPropertiesForKeys: nil) {
            let dec = JSONDecoder()
            for f in files where f.pathExtension == "json" {
                guard let data = try? Data(contentsOf: f),
                      let rows = try? dec.decode([PeerTaskRecord].self, from: data) else { continue }
                for r in rows {
                    let st = (r.status ?? "open").lowercased()
                    guard st != "done" && st != "failed" else { continue }
                    let ts = r.at ?? (now.timeIntervalSince1970 * 1000.0)
                    if let tid = r.toId, !tid.isEmpty {
                        openTaskAtById[tid] = min(openTaskAtById[tid] ?? ts, ts)
                    }
                    if let tname = r.toName, !tname.isEmpty {
                        openTaskAtByName[tname] = min(openTaskAtByName[tname] ?? ts, ts)
                    }
                }
            }
        }

        let nowMs = now.timeIntervalSince1970 * 1000.0
        var nextCache: [String: TmuxPaneSnapshot] = [:]
        var result: [TmuxMember] = []

        for tp in panes {
            let roleLower = tp.role.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if roleLower == "radar" || roleLower == "room" { continue }

            let peer = peerByPane[tp.pane] ?? peerByName[tp.name]
            let prev = prevCache[tp.pane]
            let peerAlive = peer?.seen.map { (nowMs - $0) <= 180_000 } ?? true
            let hasOpenTask = (peer?.id.flatMap { openTaskAtById[$0] } ?? openTaskAtByName[tp.name]) != nil
            let captured = capturePane?(tp.pane)

            var nextHash = prev?.hash ?? ""
            var state = "idle"

            if let captured, !captured.isEmpty {
                let parsed = Parsers.paneState(text: captured, prevHash: prev?.hash)
                nextHash = parsed.hash
                switch parsed.state {
                case .waiting: state = "waiting"
                case .working: state = "working"
                case .idle: state = hasOpenTask ? "working" : "idle"
                }
            } else if let explicit = peer?.state?.lowercased(),
                      ["working", "idle", "waiting", "offline"].contains(explicit) {
                state = explicit
            } else if !peerAlive {
                state = "offline"
            } else if hasOpenTask {
                state = "working"
            } else if captured != nil && (captured?.isEmpty == true) && peer == nil {
                state = "offline"
            } else {
                state = "idle"
            }

            let since: Date
            if let prev, prev.state == state {
                since = prev.since
            } else if state == "working",
                      let taskMs = peer?.id.flatMap({ openTaskAtById[$0] }) ?? openTaskAtByName[tp.name] {
                since = Date(timeIntervalSince1970: taskMs > 1e12 ? taskMs / 1000.0 : taskMs)
            } else {
                since = now
            }

            nextCache[tp.pane] = TmuxPaneSnapshot(hash: nextHash, state: state, since: since)
            result.append(TmuxMember(
                name: tp.name.isEmpty ? (peer?.name ?? tp.cli) : tp.name,
                pane: tp.pane,
                cli: tp.cli,
                model: tp.model,
                role: tp.role.isEmpty ? "worker" : tp.role,
                state: state,
                since: since,
                session: tp.session
            ))
        }

        let order: [String: Int] = ["waiting": 0, "working": 1, "idle": 2, "offline": 3]
        result.sort { lhs, rhs in
            if (lhs.role == "host") != (rhs.role == "host") { return lhs.role == "host" }
            let lo = order[lhs.state] ?? 9
            let ro = order[rhs.state] ?? 9
            if lo != ro { return lo < ro }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
        return (result, nextCache)
    }

    public func refreshTmuxTeam() {
        guard !isRefreshingTmuxTeam else { return }
        isRefreshingTmuxTeam = true
        let panes = self.teamPanes
        let linkHome = self.linkHome
        let prevCache = self.tmuxPaneStateCache

        Task.detached(priority: .utility) { [weak self] in
            let built = Self.buildTmuxTeam(
                panes: panes,
                linkHome: linkHome,
                now: Date(),
                prevCache: prevCache,
                capturePane: { pane in
                    let res = Self.runTmuxDirect(["capture-pane", "-p", "-t", pane])
                    return res.status == 0 ? res.output : nil
                }
            )
            var cwdMap = Self.tmuxPaneCwdMap(linkHome: linkHome)
            for p in panes where !p.cwd.isEmpty && (cwdMap[p.pane]?.isEmpty ?? true) {
                cwdMap[p.pane] = p.cwd
            }
            let finalCwds = cwdMap
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.tmuxPaneStateCache = built.cache
                self.tmuxPaneCwds = finalCwds
                self.tmuxTeam = built.members
                self.isRefreshingTmuxTeam = false
            }
        }
    }

    public func tmuxSend(pane: String, text: String) {
        sendToPane(pane, text: text, enter: true)
    }

    public func tmuxWatch(pane: String?) {
        let trimmed = pane?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            deskVisible = false
            closeTerminal()
        } else {
            deskVisible = true
            openTerminal(pane: trimmed)
        }
    }

    public enum TmuxNudgeAction: String, CaseIterable, Sendable, Identifiable {
        case yes
        case enter
        case up
        case down
        case left
        case right
        case esc
        case ctrlC = "ctrl-c"
        case tab

        public var id: String { rawValue }

        public var label: String {
            switch self {
            case .yes: return "Yes"
            case .enter: return "Enter"
            case .up: return "↑"
            case .down: return "↓"
            case .left: return "←"
            case .right: return "→"
            case .esc: return "Esc"
            case .ctrlC: return "Ctrl-C"
            case .tab: return "Tab"
            }
        }
    }

    /// Maps a phone-compatible nudge action to exact tmux `send-keys` argument lists.
    nonisolated public static func tmuxNudgeCommands(pane: String, action: TmuxNudgeAction) -> [[String]] {
        let trimmed = pane.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        switch action {
        case .yes:
            return [
                ["send-keys", "-t", trimmed, "-l", "y"],
                ["send-keys", "-t", trimmed, "Enter"],
            ]
        case .enter:
            return [["send-keys", "-t", trimmed, "Enter"]]
        case .up:
            return [["send-keys", "-t", trimmed, "Up"]]
        case .down:
            return [["send-keys", "-t", trimmed, "Down"]]
        case .left:
            return [["send-keys", "-t", trimmed, "Left"]]
        case .right:
            return [["send-keys", "-t", trimmed, "Right"]]
        case .esc:
            return [["send-keys", "-t", trimmed, "Escape"]]
        case .ctrlC:
            return [["send-keys", "-t", trimmed, "C-c"]]
        case .tab:
            return [["send-keys", "-t", trimmed, "Tab"]]
        }
    }

    public func tmuxNudge(pane: String, action: TmuxNudgeAction, onComplete: (@MainActor () -> Void)? = nil) {
        let commands = Self.tmuxNudgeCommands(pane: pane, action: action)
        guard !commands.isEmpty else { return }
        let trimmed = pane.trimmingCharacters(in: .whitespacesAndNewlines)
        Task.detached(priority: .userInitiated) { [weak self] in
            for args in commands {
                _ = Self.runTmuxDirect(args)
            }
            try? await Task.sleep(nanoseconds: 120_000_000)
            let captured = Self.captureTmuxTerminal(pane: trimmed)
            await MainActor.run { [weak self] in
                if let self, let captured, self.deskVisible, self.activeTerminalPane == trimmed {
                    self.terminalText = captured
                }
                onComplete?()
            }
        }
    }

    /// Strips ANSI codes, normalizes line endings, trims trailing empty lines, and keeps the last `maxLines`.
    nonisolated public static func cleanScreenCapture(_ raw: String, maxLines: Int = 60) -> String {
        let stripped = ANSIParser.strip(raw)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "")
        let trimmedLines = stripped
            .components(separatedBy: "\n")
            .reversed()
            .drop(while: { $0.trimmingCharacters(in: .whitespaces).isEmpty })
            .reversed()
        let limit = max(1, maxLines)
        return Array(trimmedLines.suffix(limit)).joined(separator: "\n")
    }

    /// Captures the last `lines` of plain ANSI-stripped text from a tmux pane.
    public func captureTmuxScreen(pane: String, lines: Int = 60) async -> String? {
        let trimmed = pane.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lineCount = max(1, lines)
        return await Task.detached(priority: .userInitiated) {
            let res = Self.runTmuxDirect(["capture-pane", "-p", "-t", trimmed, "-S", "-\(lineCount)"])
            guard res.status == 0 else { return nil }
            return Self.cleanScreenCapture(res.output, maxLines: lineCount)
        }.value
    }

    /// Builds `link-bridge/team.mjs add` arguments after validating CLI and trimming optional fields.
    nonisolated public static func tmuxAddArgs(
        cli: String,
        dir: String,
        model: String = "",
        name: String = "",
        session: String = "",
        account: String = ""
    ) -> [String]? {
        let cleanCLI = cli.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard ["claude", "codex", "agy"].contains(cleanCLI) else { return nil }
        var args = ["add", "--cli", cleanCLI]
        let cleanDir = dir.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanDir.isEmpty {
            args += ["--dir", cleanDir]
        }
        let cleanAccount = account.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanAccount.isEmpty, cleanAccount.lowercased() != "default", cleanAccount.lowercased() != "main" {
            args += ["--account", cleanAccount]
        }
        let cleanModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanModel.isEmpty {
            args += ["--model", cleanModel]
        }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanName.isEmpty {
            args += ["--name", cleanName]
        }
        let cleanSession = session.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanSession.isEmpty {
            args += ["--session", cleanSession]
        }
        return args
    }

    public func tmuxAddSession(
        cli: String,
        dir: String,
        model: String = "",
        name: String = "",
        session: String = "",
        account: String = ""
    ) async -> (ok: Bool, reason: String) {
        guard let args = Self.tmuxAddArgs(cli: cli, dir: dir, model: model, name: name, session: session, account: account) else {
            return (false, "Invalid CLI (expected claude, codex, or agy)")
        }
        let result = await teamAction(args)
        if result.ok {
            refreshTmuxTeam()
        }
        return result
    }

    nonisolated public static func tmuxCanRemove(role: String) -> Bool {
        let r = role.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !["host", "radar", "room"].contains(r)
    }

    nonisolated public static func tmuxRemoveArgs(pane: String, role: String) -> [String]? {
        let cleanPane = pane.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPane.isEmpty, tmuxCanRemove(role: role) else { return nil }
        return ["remove", "--pane", cleanPane]
    }

    public func tmuxRemoveSession(pane: String, role: String) async -> (ok: Bool, reason: String) {
        guard let args = Self.tmuxRemoveArgs(pane: pane, role: role) else {
            return (false, "Cannot send home host, radar, or room pane")
        }
        let result = await teamAction(args)
        if result.ok {
            refreshTmuxTeam()
        }
        return result
    }

    nonisolated public static func tmuxRenameCommands(pane: String, name: String) -> [[String]] {
        let cleanPane = pane.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPane.isEmpty, !cleanName.isEmpty else { return [] }
        return [
            ["select-pane", "-t", cleanPane, "-T", cleanName],
            ["set-option", "-p", "-t", cleanPane, "@link_name", cleanName],
        ]
    }

    public func tmuxRename(pane: String, name: String) async -> Bool {
        let commands = Self.tmuxRenameCommands(pane: pane, name: name)
        guard !commands.isEmpty else { return false }
        let ok = await Task.detached(priority: .userInitiated) {
            var allOk = true
            for args in commands {
                if Self.runTmuxDirect(args).status != 0 {
                    allOk = false
                }
            }
            return allOk
        }.value
        if ok {
            refreshTmuxTeam()
        }
        return ok
    }

    nonisolated public static func tmuxSetModelArgs(pane: String, model: String) -> [String]? {
        let cleanPane = pane.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPane.isEmpty, !cleanModel.isEmpty else { return nil }
        return ["model", "--pane", cleanPane, "--model", cleanModel]
    }

    public func tmuxSetModel(pane: String, model: String) async -> (ok: Bool, reason: String) {
        guard let args = Self.tmuxSetModelArgs(pane: pane, model: model) else {
            return (false, "Pane and model are required")
        }
        let result = await teamAction(args)
        if result.ok {
            refreshTmuxTeam()
        }
        return result
    }

    // MARK: - Live multi-pane tmux workspace API

    nonisolated public static let allowedTmuxLayouts: Set<String> = [
        "tiled",
        "even-horizontal",
        "even-vertical",
        "main-vertical",
        "main-horizontal",
    ]

    public func startTmuxWorkspacePolling(panes: [String]) {
        tmuxWorkspacePollTask?.cancel()
        var seen = Set<String>()
        let uniquePanes = panes
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        guard !uniquePanes.isEmpty else {
            tmuxWorkspacePollTask = nil
            return
        }
        tmuxWorkspacePollTask = Task.detached(priority: .userInitiated) { [weak self] in
            while !Task.isCancelled {
                var captures: [String: String] = [:]
                for pane in uniquePanes {
                    guard !Task.isCancelled else { return }
                    let res = Self.runTmuxDirect(["capture-pane", "-p", "-e", "-J", "-t", pane, "-S", "-120"])
                    if res.status == 0 {
                        captures[pane] = res.output
                    }
                }
                guard !Task.isCancelled else { return }
                let snapshot = captures
                await MainActor.run { [weak self] in
                    guard let self, !Task.isCancelled else { return }
                    if snapshot != self.liveTmuxCaptures {
                        self.liveTmuxCaptures = snapshot
                    }
                }
                try? await Task.sleep(nanoseconds: 750_000_000)
            }
        }
    }

    public func stopTmuxWorkspacePolling() {
        tmuxWorkspacePollTask?.cancel()
        tmuxWorkspacePollTask = nil
    }

    nonisolated public static func tmuxSplitPaneArgs(_ pane: String, horizontal: Bool) -> [String]? {
        let cleanPane = pane.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPane.isEmpty, !cleanPane.hasPrefix("-") else { return nil }
        return ["split-window", "-d", "-t", cleanPane, horizontal ? "-h" : "-v"]
    }

    public func tmuxSplitPane(_ pane: String, horizontal: Bool) async -> Bool {
        guard let args = Self.tmuxSplitPaneArgs(pane, horizontal: horizontal) else { return false }
        let ok = await Task.detached(priority: .userInitiated) {
            Self.runTmuxDirect(args).status == 0
        }.value
        if ok {
            refreshTeam()
        }
        return ok
    }

    nonisolated public static func tmuxSwapPaneArgs(_ source: String, with target: String) -> [String]? {
        let cleanSource = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTarget = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSource.isEmpty, !cleanSource.hasPrefix("-"),
              !cleanTarget.isEmpty, !cleanTarget.hasPrefix("-") else {
            return nil
        }
        return ["swap-pane", "-s", cleanSource, "-t", cleanTarget]
    }

    public func tmuxSwapPane(_ source: String, with target: String) async -> Bool {
        guard let args = Self.tmuxSwapPaneArgs(source, with: target) else { return false }
        let ok = await Task.detached(priority: .userInitiated) {
            Self.runTmuxDirect(args).status == 0
        }.value
        if ok {
            refreshTeam()
        }
        return ok
    }

    nonisolated public static func tmuxSelectLayoutArgs(session: String, layout: String) -> [String]? {
        let cleanSession = session.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanLayout = layout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSession.isEmpty, !cleanSession.hasPrefix("-"),
              allowedTmuxLayouts.contains(cleanLayout) else {
            return nil
        }
        return ["select-layout", "-t", "\(cleanSession):0", cleanLayout]
    }

    public func tmuxSelectLayout(session: String, layout: String) async -> Bool {
        guard let args = Self.tmuxSelectLayoutArgs(session: session, layout: layout) else { return false }
        return await Task.detached(priority: .userInitiated) {
            Self.runTmuxDirect(args).status == 0
        }.value
    }

    nonisolated public static func tmuxKillPaneArgs(_ pane: String) -> [String]? {
        let cleanPane = pane.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanPane.range(of: #"^%\d+$"#, options: .regularExpression) != nil else {
            return nil
        }
        return ["kill-pane", "-t", cleanPane]
    }

    public func tmuxKillPane(_ pane: String) async -> Bool {
        guard let args = Self.tmuxKillPaneArgs(pane) else { return false }
        let ok = await Task.detached(priority: .userInitiated) {
            Self.runTmuxDirect(args).status == 0
        }.value
        if ok {
            refreshTeam()
        }
        return ok
    }

    nonisolated public static func tmuxNewSessionArgs(name: String, folder: String) -> [String]? {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanName.range(of: #"^[A-Za-z0-9._-]{1,32}$"#, options: .regularExpression) != nil else {
            return nil
        }
        let cleanFolder = folder.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanFolder.isEmpty {
            return ["new-session", "-d", "-s", cleanName]
        }
        return ["new-session", "-d", "-s", cleanName, "-c", cleanFolder]
    }

    public func tmuxNewSession(name: String, folder: String) async -> Bool {
        guard let args = Self.tmuxNewSessionArgs(name: name, folder: folder) else { return false }
        let ok = await Task.detached(priority: .userInitiated) {
            Self.runTmuxDirect(args).status == 0
        }.value
        if ok {
            refreshTeam()
        }
        return ok
    }

    nonisolated public static func tmuxSyncSizeArgs(session: String, pane: String?, cols: Int, rows: Int) -> [[String]] {
        let cleanSession = session.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanSession.range(of: #"^[A-Za-z0-9._-]{1,32}$"#, options: .regularExpression) != nil else {
            return []
        }
        let c = min(300, max(40, cols))
        let r = min(120, max(12, rows))
        let windowTarget = "\(cleanSession):0"
        var cmds: [[String]] = [
            ["set-window-option", "-t", windowTarget, "window-size", "manual"],
            ["resize-window", "-t", windowTarget, "-x", String(c), "-y", String(r)],
        ]
        if let cleanPane = pane?.trimmingCharacters(in: .whitespacesAndNewlines),
           cleanPane.range(of: #"^%\d+$"#, options: .regularExpression) != nil {
            cmds.append(["resize-pane", "-t", cleanPane, "-x", String(c), "-y", String(r)])
        }
        return cmds
    }

    public func tmuxSyncSize(session: String, pane: String?, cols: Int, rows: Int) async {
        let cmds = Self.tmuxSyncSizeArgs(session: session, pane: pane, cols: cols, rows: rows)
        guard !cmds.isEmpty else { return }
        await Task.detached(priority: .userInitiated) {
            for args in cmds {
                _ = Self.runTmuxDirect(args)
            }
        }.value
    }

    public func hideTerminalApp() {
        Task.detached(priority: .utility) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            proc.arguments = [
                "-e",
                "tell application \"System Events\" to if exists process \"Terminal\" then set visible of process \"Terminal\" to false",
            ]
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            do {
                try proc.run()
                proc.waitUntilExit()
            } catch {}
        }
    }

    public func tmuxAddPane(session: String, cli: String, model: String, name: String) async -> (ok: Bool, reason: String) {
        let cleanSession = session.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanSession.range(of: #"^[A-Za-z0-9._-]{1,32}$"#, options: .regularExpression) != nil else {
            return (false, "Invalid session name")
        }
        var args = ["add", "--session", "\(cleanSession):0", "--cli", cli]
        let cleanModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanModel.isEmpty {
            args += ["--model", cleanModel]
        }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanName.isEmpty {
            args += ["--name", cleanName]
        }
        return await teamAction(args)
    }

    nonisolated public static func tmuxKillSessionArgs(_ session: String) -> [String]? {
        let cleanSession = session.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanSession.range(of: #"^[A-Za-z0-9._-]{1,32}$"#, options: .regularExpression) != nil else {
            return nil
        }
        return ["kill-session", "-t", cleanSession]
    }

    public func tmuxKillSession(_ session: String) async -> Bool {
        guard let args = Self.tmuxKillSessionArgs(session) else { return false }
        let ok = await Task.detached(priority: .userInitiated) {
            Self.runTmuxDirect(args).status == 0
        }.value
        if ok {
            refreshTeam()
        }
        return ok
    }

    // MARK: - Chat commands

    public enum WorkerChatCommand: Equatable, Sendable {
        case clear
        case compact
        case model(String?)
        case help
        case cost
        case usage
        case status
        case context
        case export
        case resume(String?)
        case rename(String?)
        case cd(String?)
        case stop
        case retry
        case copy
        case shell(String)
        case passthrough(String)
    }

    public nonisolated static let supportedNativeCommandsSummary =
        "/clear /compact /model /cost /usage /status /context /export /resume /rename /cd /stop /retry /copy /help !cmd"

    public nonisolated static func parseWorkerCommand(_ text: String) -> WorkerChatCommand? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("!") {
            let cmd = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            return .shell(cmd)
        }

        guard trimmed.hasPrefix("/") else { return nil }
        let parts = trimmed.split(maxSplits: 1, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
        let head = String(parts.first ?? "").lowercased()
        let arg = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines) : ""

        switch head {
        case "/clear":
            return .clear
        case "/compact":
            return .compact
        case "/model":
            return .model(arg.isEmpty ? nil : arg)
        case "/help":
            return .help
        case "/cost":
            return .cost
        case "/usage":
            return .usage
        case "/status":
            return .status
        case "/context":
            return .context
        case "/export":
            return .export
        case "/resume":
            return .resume(arg.isEmpty ? nil : arg)
        case "/rename":
            return .rename(arg.isEmpty ? nil : arg)
        case "/cd":
            return .cd(arg.isEmpty ? nil : arg)
        case "/stop":
            return .stop
        case "/retry":
            return .retry
        case "/copy":
            return .copy
        default:
            return .passthrough(trimmed)
        }
    }

    public func handleWorkerCommand(worker: OfficeWorker, text: String) async -> Bool {
        guard let cmd = Self.parseWorkerCommand(text) else { return false }
        guard let idx = officeWorkers.firstIndex(where: { $0.id == worker.id }) else { return true }

        switch cmd {
        case .clear:
            clearOfficeChat(worker)
            appendLocalOfficeNote("Started a fresh session (/clear).", to: worker)

        case .compact:
            let history = officeWorkers[idx].messages
            guard !history.isEmpty else {
                appendLocalOfficeNote("Nothing to compact yet.", to: worker)
                return true
            }
            let recentLines = history.suffix(8).map { msg -> String in
                let role = msg.isUser ? "User" : "Assistant"
                let body = msg.text.trimmingCharacters(in: .whitespacesAndNewlines)
                let clipped = body.count > 240 ? String(body.prefix(240)) + "…" : body
                return "\(role): \(clipped)"
            }
            let transcript = recentLines.joined(separator: "\n")
            let compactPrompt = "Continue from this compacted summary of our conversation. Reply with a short 1-2 line summary of the current state:\n\n\(transcript)"

            officeWorkers[idx].state = .working
            saveOfficeWorkers()

            let workerId = worker.id
            let workerName = officeWorkers[idx].name
            let cli = officeWorkers[idx].cli
            let account = officeWorkers[idx].account
            let workDir = officeWorkers[idx].workingDir
            let workerModel = officeWorkers[idx].model
            let sysPrompt = systemPrompt(for: officeWorkers[idx])
            let accountsRoot = self.accountsRoot

            let res = await Task.detached(priority: .userInitiated) {
                Self.runStandaloneWorker(
                    cli: cli,
                    account: account,
                    accountsRoot: accountsRoot,
                    prompt: compactPrompt,
                    workingDir: workDir,
                    sessionId: nil,
                    systemPrompt: sysPrompt,
                    model: workerModel,
                    workerId: workerId,
                    workerName: workerName
                )
            }.value

            if let i = officeWorkers.firstIndex(where: { $0.id == workerId }) {
                officeWorkers[i].sessionId = (res.ok && !(res.sessionId ?? "").isEmpty) ? res.sessionId : nil
                let summaryText = res.reply.trimmingCharacters(in: .whitespacesAndNewlines)
                let note = summaryText.isEmpty ? "Compacted into a new session." : "Compacted into a new session:\n\(summaryText)"
                officeWorkers[i].messages = [WorkerChatMessage(isUser: false, text: note)]
                officeWorkers[i].state = .idle
                saveOfficeWorkers()
            }

        case .model(let arg):
            if let name = arg, !name.isEmpty {
                if name.lowercased() == "default" {
                    setWorkerModel(workerId: worker.id, model: nil)
                    appendLocalOfficeNote("Model reset to default.", to: worker)
                } else {
                    setWorkerModel(workerId: worker.id, model: name)
                    appendLocalOfficeNote("Model set to \(name).", to: worker)
                }
            } else {
                let current = officeWorkers[idx].model ?? "default"
                let choices = modelChoices(cli: officeWorkers[idx].cli).joined(separator: ", ")
                appendLocalOfficeNote("Current model: \(current)\nAvailable (\(officeWorkers[idx].cli)): \(choices)\nUsage: /model <name>", to: worker)
            }

        case .cost, .usage:
            let w = officeWorkers[idx]
            let chars = w.messages.reduce(0) { $0 + $1.text.count }
            let estTokens = chars > 0 ? max(1, chars / 4) : 0
            let acct = accounts.first(where: {
                $0.cli.lowercased() == w.cli.lowercased() && $0.account.lowercased() == w.account.lowercased()
            }) ?? accounts.first(where: { $0.cli.lowercased() == w.cli.lowercased() })

            if let acct, !acct.limits.isEmpty {
                let limitsText = acct.limits.map { "\($0.name): \(Int($0.pct.rounded()))%" }.joined(separator: ", ")
                appendLocalOfficeNote(
                    "Usage (\(w.cli)/\(acct.account)): \(limitsText)\nChat estimate: ~\(estTokens) tokens (\(w.messages.count) messages)",
                    to: worker
                )
            } else {
                appendLocalOfficeNote(
                    "Usage (\(w.cli)/\(w.account)): no account quota data loaded\nChat estimate: ~\(estTokens) tokens (\(w.messages.count) messages)",
                    to: worker
                )
            }

        case .status:
            let w = officeWorkers[idx]
            let modelStr = (w.model ?? "").isEmpty ? "default" : (w.model ?? "default")
            let sidStr = (w.sessionId ?? "").isEmpty ? "none" : (w.sessionId ?? "none")
            let runningStr = w.state == .working ? "yes (working)" : "no (\(w.state.rawValue))"
            appendLocalOfficeNote(
                "Status for \(w.name):\nCLI: \(w.cli) (\(w.account))\nModel: \(modelStr)\nFolder: \(w.workingDir)\nSession: \(sidStr)\nRunning: \(runningStr)",
                to: worker
            )

        case .context:
            let msgs = officeWorkers[idx].messages
            let chars = msgs.reduce(0) { $0 + $1.text.count }
            let estTokens = chars > 0 ? max(1, chars / 4) : 0
            appendLocalOfficeNote(
                "Context: \(msgs.count) messages, \(chars) chars (~\(estTokens) tokens)",
                to: worker
            )

        case .export:
            let w = officeWorkers[idx]
            let rawName = w.name.lowercased().map { ch -> Character in
                (ch.isLetter || ch.isNumber || ch == "-" || ch == "_") ? ch : "-"
            }
            let safeName = String(rawName).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            let fileName = "\(safeName.isEmpty ? "worker" : safeName)-chat.md"
            let dest = homeDir.appendingPathComponent("Desktop").appendingPathComponent(fileName)
            let body = w.messages.map { msg in
                let who = msg.isUser ? "User" : w.name
                return "## \(who)\n\n\(msg.text)\n"
            }.joined(separator: "\n")
            let md = "# \(w.name) (\(w.cli)) Chat\n\n\(body)"
            do {
                try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try md.write(to: dest, atomically: true, encoding: .utf8)
                appendLocalOfficeNote("Exported \(w.messages.count) messages to \(dest.path)", to: worker)
            } catch {
                appendLocalOfficeNote("Export failed: \(error.localizedDescription)", to: worker)
            }

        case .resume(let arg):
            if let sid = arg, !sid.isEmpty {
                officeWorkers[idx].sessionId = sid
                saveOfficeWorkers()
                appendLocalOfficeNote("Session set to \(sid) (next message will resume it).", to: worker)
            } else if let sid = officeWorkers[idx].sessionId, !sid.isEmpty {
                appendLocalOfficeNote("Active session: \(sid) (next message will resume it).", to: worker)
            } else {
                appendLocalOfficeNote("No previous sessionId stored. Send a message or use /resume <sessionId>.", to: worker)
            }

        case .rename(let arg):
            guard let newName = arg, !newName.isEmpty else {
                appendLocalOfficeNote("Usage: /rename <name>", to: worker)
                return true
            }
            let oldName = officeWorkers[idx].name
            officeWorkers[idx].name = newName
            saveOfficeWorkers()
            appendLocalOfficeNote("Renamed \(oldName) → \(newName).", to: worker)

        case .cd(let arg):
            guard let rawPath = arg, !rawPath.isEmpty else {
                appendLocalOfficeNote("Current folder: \(officeWorkers[idx].workingDir)\nUsage: /cd <folder>", to: worker)
                return true
            }
            let expanded = (rawPath as NSString).expandingTildeInPath
            let resolved: String
            if expanded.hasPrefix("/") {
                resolved = URL(fileURLWithPath: expanded).standardizedFileURL.path
            } else {
                resolved = URL(fileURLWithPath: officeWorkers[idx].workingDir)
                    .appendingPathComponent(expanded)
                    .standardizedFileURL.path
            }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: resolved, isDirectory: &isDir), isDir.boolValue else {
                appendLocalOfficeNote("Directory not found: \(resolved)", to: worker)
                return true
            }
            officeWorkers[idx].workingDir = resolved
            saveOfficeWorkers()
            appendLocalOfficeNote("Folder set to \(resolved).", to: worker)

        case .stop:
            officeWorkers[idx].state = .idle
            saveOfficeWorkers()
            appendLocalOfficeNote("Stopped — worker state reset to idle.", to: worker)

        case .retry:
            guard let lastUser = officeWorkers[idx].messages.last(where: { $0.isUser }) else {
                appendLocalOfficeNote("No previous user message to retry.", to: worker)
                return true
            }
            sendOfficeMessage(lastUser.text, to: officeWorkers[idx])

        case .copy:
            guard let lastReply = officeWorkers[idx].messages.last(where: { !$0.isUser }) else {
                appendLocalOfficeNote("No reply to copy yet.", to: worker)
                return true
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(lastReply.text, forType: .string)
            appendLocalOfficeNote("Copied last reply (\(lastReply.text.count) chars) to clipboard.", to: worker)

        case .help:
            appendLocalOfficeNote(
                """
                Native commands:
                /clear — start a fresh session
                /compact — compact recent messages into a new session
                /model [name] — show or change worker model
                /cost, /usage — show account quota & chat token estimate
                /status — show CLI, model, folder, session & state
                /context — show message & token estimate
                /export — write chat to ~/Desktop/<worker>-chat.md
                /resume [id] — show or set sessionId to resume
                /rename <name> — rename worker
                /cd <folder> — change worker folder
                /stop — reset running worker state to idle
                /retry — resend last user message
                /copy — copy last reply to clipboard
                /help — show this list
                !<cmd> — run shell command in worker folder
                Any other /x goes to the AI.
                """,
                to: worker
            )

        case .shell(let shellCmd):
            if shellCmd.isEmpty {
                appendLocalOfficeNote("Usage: !<command>", to: worker)
                return true
            }
            let workerId = worker.id
            let workDir = officeWorkers[idx].workingDir
            officeWorkers[idx].messages.append(WorkerChatMessage(isUser: true, text: "!\(shellCmd)"))
            officeWorkers[idx].state = .working
            saveOfficeWorkers()

            let output = await Task.detached(priority: .userInitiated) {
                Self.runShellCommand(shellCmd, workingDir: workDir)
            }.value

            if let i = officeWorkers.firstIndex(where: { $0.id == workerId }) {
                officeWorkers[i].messages.append(WorkerChatMessage(isUser: false, text: output))
                officeWorkers[i].state = .idle
                saveOfficeWorkers()
            }

        case .passthrough(let rawCommand):
            let workerId = worker.id
            let workerName = officeWorkers[idx].name
            let cli = officeWorkers[idx].cli
            let account = officeWorkers[idx].account
            let workDir = officeWorkers[idx].workingDir
            let prevSessionId = officeWorkers[idx].sessionId
            let workerModel = officeWorkers[idx].model
            let sysPrompt = systemPrompt(for: officeWorkers[idx])
            let accountsRoot = self.accountsRoot

            selectedOfficeWorkerId = workerId
            officeWorkers[idx].messages.append(WorkerChatMessage(isUser: true, text: rawCommand))
            officeWorkers[idx].state = .working
            saveOfficeWorkers()

            let res = await Task.detached(priority: .userInitiated) {
                Self.runStandaloneWorker(
                    cli: cli,
                    account: account,
                    accountsRoot: accountsRoot,
                    prompt: rawCommand,
                    workingDir: workDir,
                    sessionId: prevSessionId,
                    systemPrompt: sysPrompt,
                    model: workerModel,
                    workerId: workerId,
                    workerName: workerName
                )
            }.value

            if let i = officeWorkers.firstIndex(where: { $0.id == workerId }) {
                if let sid = res.sessionId, !sid.isEmpty {
                    officeWorkers[i].sessionId = sid
                }
                let lower = res.reply.lowercased()
                let isUnknownReply = lower.contains("unknown command")
                    || lower.contains("unknown slash command")
                    || lower.contains("unrecognized command")
                let finalReply = isUnknownReply
                    ? "\(res.reply)\n\nSupported native commands: \(Self.supportedNativeCommandsSummary)"
                    : res.reply
                officeWorkers[i].messages.append(WorkerChatMessage(isUser: false, text: finalReply))
                officeWorkers[i].state = res.ok ? .idle : .waiting
                saveOfficeWorkers()
            }
        }

        return true
    }

    public func tmuxCommand(pane: String, text: String) {
        let trimmedPane = pane.trimmingCharacters(in: .whitespacesAndNewlines)
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPane.isEmpty, !clean.isEmpty else { return }

        Task.detached(priority: .userInitiated) { [weak self] in
            _ = Self.runTmuxDirect(["send-keys", "-t", trimmedPane, "-l", "--", clean])
            try? await Task.sleep(nanoseconds: 400_000_000)
            _ = Self.runTmuxDirect(["send-keys", "-t", trimmedPane, "Enter"])
            try? await Task.sleep(nanoseconds: 250_000_000)
            let captured = Self.captureTmuxTerminal(pane: trimmedPane)
            await MainActor.run { [weak self] in
                guard let self else { return }
                if let captured, self.deskVisible, self.activeTerminalPane == trimmedPane {
                    self.terminalText = captured
                }
            }
        }
    }

    nonisolated public static func formatShellOutput(data: Data, exitCode: Int32, timedOut: Bool, maxBytes: Int = 4096) -> String {
        let truncated = data.count > maxBytes
        let slice = truncated ? data.prefix(maxBytes) : data[...]
        var body = String(decoding: slice, as: UTF8.self).trimmingCharacters(in: .newlines)
        if body.isEmpty {
            body = "(no output)"
        }
        if truncated {
            body += "\n… (truncated to \(maxBytes / 1024) KB)"
        }
        var block = "```\n\(body)\n```"
        if timedOut {
            block += "\nTimed out after 60 s"
        } else if exitCode != 0 {
            block += "\nExit \(exitCode)"
        }
        return block
    }

    nonisolated private static func runShellCommand(
        _ command: String,
        workingDir: String,
        timeoutSeconds: TimeInterval = 60,
        maxBytes: Int = 4096
    ) -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
        proc.arguments = ["-lc", command]

        let dirPath = FileManager.default.fileExists(atPath: workingDir)
            ? workingDir
            : FileManager.default.homeDirectoryForCurrentUser.path
        proc.currentDirectoryURL = URL(fileURLWithPath: dirPath)

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        proc.standardInput = FileHandle.nullDevice

        let exitSem = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in exitSem.signal() }

        do {
            try proc.run()
        } catch {
            return "```\nFailed to launch zsh: \(error.localizedDescription)\n```"
        }

        let box = DataBox()
        let ioGroup = DispatchGroup()
        ioGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            box.data = pipe.fileHandleForReading.readDataToEndOfFile()
            ioGroup.leave()
        }

        var timedOut = false
        if exitSem.wait(timeout: .now() + timeoutSeconds) == .timedOut {
            timedOut = true
            proc.terminate()
            _ = exitSem.wait(timeout: .now() + 2.0)
            if proc.isRunning {
                kill(proc.processIdentifier, SIGKILL)
            }
            _ = ioGroup.wait(timeout: .now() + 1.0)
        } else {
            ioGroup.wait()
        }

        return formatShellOutput(data: box.data, exitCode: proc.terminationStatus, timedOut: timedOut, maxBytes: maxBytes)
    }
}
