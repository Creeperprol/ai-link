import AppKit
import SwiftUI
import AILinkMacCore

private struct SlashCommand: Identifiable {
    let id: String
    let cmd: String
    let desc: String
}

private let SLASH_COMMANDS: [SlashCommand] = [
    SlashCommand(id: "compact", cmd: "/compact", desc: "Summarize recent chat into new session"),
    SlashCommand(id: "clear", cmd: "/clear", desc: "Clear chat & start fresh session"),
    SlashCommand(id: "model", cmd: "/model", desc: "Change worker model (/model <name>)"),
    SlashCommand(id: "cost", cmd: "/cost", desc: "Show account quota & token estimate"),
    SlashCommand(id: "usage", cmd: "/usage", desc: "Show account usage & token estimate"),
    SlashCommand(id: "status", cmd: "/status", desc: "Show CLI, model, folder & session"),
    SlashCommand(id: "context", cmd: "/context", desc: "Show chat length & token estimate"),
    SlashCommand(id: "export", cmd: "/export", desc: "Write chat to ~/Desktop/<worker>-chat.md"),
    SlashCommand(id: "resume", cmd: "/resume", desc: "Show or set sessionId to resume"),
    SlashCommand(id: "rename", cmd: "/rename", desc: "Rename this worker (/rename <name>)"),
    SlashCommand(id: "cd", cmd: "/cd", desc: "Change worker folder (/cd <folder>)"),
    SlashCommand(id: "stop", cmd: "/stop", desc: "Reset running worker state to idle"),
    SlashCommand(id: "retry", cmd: "/retry", desc: "Resend last user message"),
    SlashCommand(id: "copy", cmd: "/copy", desc: "Copy last reply to clipboard"),
    SlashCommand(id: "help", cmd: "/help", desc: "Show native commands (any other /x goes to AI)"),
    SlashCommand(id: "new", cmd: "/new", desc: "Start a new conversation"),
    SlashCommand(id: "hire", cmd: "/hire", desc: "Hire a new office worker"),
    SlashCommand(id: "room", cmd: "/room", desc: "Open Meeting Room tab"),
    SlashCommand(id: "close", cmd: "/close", desc: "Close this chat panel"),
]

public struct OfficeView: View {
    @ObservedObject public var monitor: LinkMonitor
    public let roomId: String
    public let onNewAccount: () -> Void
    public let onOpenRoom: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isChatFocused: Bool
    @FocusState private var isFloorFocused: Bool
    @StateObject private var walkController = WalkController()
    @AppStorage("officeChatWidth") private var officeChatWidth: Double = 310

    @State private var draftMessage = ""
    @State private var showHire = false
    @State private var hireName = ""
    @State private var hireCli = "agy"
    @State private var hireModel = ""
    @State private var hireSeed = 0
    @State private var hireBoss = false
    @State private var hireDepartment = "ENG"
    @State private var hireJobPrompt = ""
    @State private var hireSuggested = ""
    @State private var hireAccount = "main"
    @State private var hireDir = FileManager.default.homeDirectoryForCurrentUser.path
    @State private var confirmFireId: String? = nil
    @State private var showJobEditor = false
    @State private var jobDraft = ""
    @State private var modelDraft = ""
    @State private var showFloorSettings = false
    @State private var showAppSettings = false
    @State private var showTeamSetup = false
    @State private var selectedTmuxPane: String? = nil
    @State private var showNewTmuxSession = false
    @State private var tmuxStatusMessage: String? = nil

    public init(
        monitor: LinkMonitor,
        roomId: String,
        onNewAccount: @escaping () -> Void,
        onOpenRoom: @escaping () -> Void = {}
    ) {
        self.monitor = monitor
        self.roomId = roomId
        self.onNewAccount = onNewAccount
        self.onOpenRoom = onOpenRoom
    }

    // The room this view was given wins, so a floor change only shows after the elevator doors close.
    private var activeRoomId: String {
        if monitor.officeRooms.contains(where: { $0.id == roomId }) { return roomId }
        if let sid = monitor.selectedRoomId, monitor.officeRooms.contains(where: { $0.id == sid }) {
            return sid
        }
        return roomId
    }

    private var currentRoom: OfficeRoom? {
        monitor.officeRooms.first(where: { $0.id == activeRoomId })
    }

    private var activeRoomIndex: Int? {
        monitor.officeRooms.firstIndex(where: { $0.id == activeRoomId })
    }

    private var prevRoomName: String? {
        guard let idx = activeRoomIndex, idx > 0 else { return nil }
        return monitor.officeRooms[idx - 1].name
    }

    private var nextRoomName: String? {
        guard let idx = activeRoomIndex, idx + 1 < monitor.officeRooms.count else { return nil }
        return monitor.officeRooms[idx + 1].name
    }

    private func switchRoom(delta: Int) {
        let rooms = monitor.officeRooms
        guard let idx = activeRoomIndex else { return }
        let targetIdx = idx + delta
        guard rooms.indices.contains(targetIdx) else { return }
        monitor.closeOfficeChat()
        monitor.selectedRoomId = rooms[targetIdx].id
    }

    private var carpetColor: Color {
        let idx = currentRoom?.colorIndex ?? 0
        let colors = PixelTheme.projectRoomColors
        return colors.isEmpty ? PixelTheme.roomProject : colors[idx % colors.count]
    }

    private var defaultRoomFolder: String {
        let f = currentRoom?.folder ?? ""
        return f.isEmpty ? FileManager.default.homeDirectoryForCurrentUser.path : f
    }

    private var workers: [OfficeWorker] {
        monitor.workers(inRoom: activeRoomId)
    }

    private var roomTmuxMembers: [TmuxMember] {
        monitor.tmuxMembers(inRoom: activeRoomId)
    }

    private var selectedTmuxMember: TmuxMember? {
        guard let pane = selectedTmuxPane else { return nil }
        return roomTmuxMembers.first(where: { $0.pane == pane })
    }

    private var accountsForHireCli: [String] {
        let matching = monitor.accounts
            .filter { $0.cli.lowercased() == hireCli.lowercased() }
            .map(\.account)
        var list = ["main"]
        for acct in matching where !list.contains(acct) {
            list.append(acct)
        }
        return list
    }

    private func accountDisplayName(cli: String, account: String) -> String {
        monitor.accounts.first(where: {
            $0.cli.lowercased() == cli.lowercased() &&
            $0.account.lowercased() == account.lowercased()
        })?.displayName ?? account
    }

    private var selectedWorker: OfficeWorker? {
        guard let id = monitor.selectedOfficeWorkerId else { return nil }
        return workers.first(where: { $0.id == id })
    }

    private var workingCount: Int {
        workers.filter { $0.state == .working }.count + roomTmuxMembers.filter { $0.state.lowercased() == "working" }.count
    }

    private var matchingSlashCommands: [SlashCommand] {
        let trimmed = draftMessage.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("/") else { return [] }
        let q = trimmed.lowercased()
        if q == "/" { return SLASH_COMMANDS }
        return SLASH_COMMANDS.filter { $0.cmd.hasPrefix(q) }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            actionBar

            if showHire {
                hireForm
            }

            if let worker = selectedWorker {
                GeometryReader { geo in
                    let maxChat = max(280, round(geo.size.width - 260 - 8))
                    let effectiveChatWidth = round(min(maxChat, max(280, CGFloat(officeChatWidth))))

                    HStack(spacing: 0) {
                        makeOfficeFloor()
                        .frame(minWidth: 260, maxWidth: .infinity, maxHeight: .infinity)

                        PixelVerticalDividerHandle(
                            width: $officeChatWidth,
                            range: 280...maxChat,
                            defaultWidth: 310,
                            dragSign: -1
                        )

                        chatDrawer(for: worker)
                            .frame(width: effectiveChatWidth)
                            .frame(maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let member = selectedTmuxMember {
                GeometryReader { geo in
                    let maxChat = max(280, round(geo.size.width - 260 - 8))
                    let effectiveChatWidth = round(min(maxChat, max(280, CGFloat(officeChatWidth))))

                    HStack(spacing: 0) {
                        makeOfficeFloor()
                        .frame(minWidth: 260, maxWidth: .infinity, maxHeight: .infinity)

                        PixelVerticalDividerHandle(
                            width: $officeChatWidth,
                            range: 280...maxChat,
                            defaultWidth: 310,
                            dragSign: -1
                        )

                        TmuxPaneDrawerView(
                            monitor: monitor,
                            member: member,
                            roomId: activeRoomId,
                            onClose: {
                                selectedTmuxPane = nil
                                focusFloor()
                            },
                            onStatus: { msg in
                                tmuxStatusMessage = msg
                            }
                        )
                        .frame(width: effectiveChatWidth)
                        .frame(maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                makeOfficeFloor()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(14)
        .onAppear {
            hireDir = defaultRoomFolder
            walkController.onSwitchRoom = { delta in
                switchRoom(delta: delta)
            }
            walkController.onOpenElevator = {
                NotificationCenter.default.post(name: .aiLinkOpenElevatorPicker, object: nil)
            }
            if selectedWorker == nil && !showHire {
                focusFloor()
            }
        }
        .onChange(of: activeRoomId) { _, _ in
            hireDir = defaultRoomFolder
            confirmFireId = nil
            if selectedWorker == nil && !showHire {
                focusFloor()
            }
        }
        .onChange(of: monitor.selectedOfficeWorkerId) { _, next in
            showJobEditor = false
            if let next, let w = monitor.officeWorkers.first(where: { $0.id == next }) {
                jobDraft = w.jobPrompt
                modelDraft = w.model ?? ""
            } else {
                jobDraft = ""
                modelDraft = ""
            }
            if next != nil {
                focusChatField()
            } else if !showHire {
                focusFloor()
            }
        }
        .onDisappear {
            walkController.clearKeys()
            walkController.stopLoop()
        }
        .sheet(isPresented: $showFloorSettings) {
            FloorSettingsView(monitor: monitor, roomId: activeRoomId) {
                showFloorSettings = false
            }
        }
        .sheet(isPresented: $showAppSettings) { AppSettingsView(monitor: monitor) }
        .sheet(isPresented: $showTeamSetup) { TeamSetupView(monitor: monitor) { showTeamSetup = false } }
        .sheet(isPresented: $showNewTmuxSession) {
            NewTmuxSessionSheet(monitor: monitor, defaultFolder: defaultRoomFolder) { msg in
                tmuxStatusMessage = msg
            }
        }
        .onChange(of: monitor.tmuxTeam) { _, members in
            if let pane = selectedTmuxPane, !members.contains(where: { $0.pane == pane }) {
                selectedTmuxPane = nil
                monitor.tmuxWatch(pane: nil)
            }
        }
    }

    private func makeOfficeFloor() -> some View {
        let workerById = Dictionary(uniqueKeysWithValues: workers.map { ($0.id, $0) })
        let hasAppBoss = workers.contains(where: \.isBoss)
        let tmuxMembers = roomTmuxMembers
        let tmuxById = Dictionary(uniqueKeysWithValues: tmuxMembers.map { ($0.pane, $0) })
        let allSeats = workers.map(FloorSeat.init(worker:)) + tmuxMembers.map {
            FloorSeat(
                tmuxMember: $0,
                departmentOverride: monitor.tmuxDepartment(for: $0.name),
                hasAppBoss: hasAppBoss
            )
        }
        var depts = monitor.roomDepartments(activeRoomId)
        for seat in allSeats where !depts.contains(seat.department) {
            depts.append(seat.department)
        }
        return OfficeFloorCanvas(
            roomId: activeRoomId,
            seats: allSeats,
            departments: depts,
            taskTitles: Dictionary(uniqueKeysWithValues: workers.compactMap { w in monitor.bossTaskTitle(forWorker: w.id).map { (w.id, $0) } }),
            selectedSeatId: selectedWorker?.id ?? selectedTmuxPane,
            carpetColor: carpetColor,
            reduceMotion: reduceMotion,
            prevRoomName: prevRoomName,
            nextRoomName: nextRoomName,
            walk: walkController,
            isFloorFocused: $isFloorFocused,
            onSelect: { seat in
                if seat.isTmux, let member = tmuxById[seat.id] {
                    monitor.closeOfficeChat()
                    selectedTmuxPane = member.pane
                } else if let worker = workerById[seat.id] {
                    selectedTmuxPane = nil
                    monitor.tmuxWatch(pane: nil)
                    monitor.selectOfficeWorker(worker)
                    focusChatField()
                }
            },
            onClearSelection: {
                selectedTmuxPane = nil
                monitor.tmuxWatch(pane: nil)
                monitor.closeOfficeChat()
                focusFloor()
            },
            onAssignDepartment: { seat, department in
                let clean = department.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                guard !clean.isEmpty else { return }
                if !monitor.roomDepartments(activeRoomId).contains(clean) {
                    _ = monitor.addDepartment(clean, toRoom: activeRoomId)
                }
                if seat.isTmux {
                    monitor.setTmuxDepartment(name: seat.name, department: clean)
                } else if let worker = workerById[seat.id] {
                    monitor.setWorkerDepartment(worker.id, department: clean)
                }
            },
            backingWorkers: workerById
        )
    }

    private func focusChatField() {
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            isFloorFocused = false
            isChatFocused = true
        }
    }

    private func focusFloor() {
        DispatchQueue.main.async {
            isChatFocused = false
            isFloorFocused = true
        }
    }

    // MARK: - Sub-Header Action Bar

    private var actionBar: some View {
        HStack(spacing: 8) {
            PixelIcon(kind: .room, color: PixelTheme.textPrimary, pixelSize: 1.75)
            Text("FLOOR")
                .font(PixelTheme.mono(11, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(PixelTheme.textPrimary)

            PixelBadge("\(workers.count + roomTmuxMembers.count) WORKERS", color: PixelTheme.textMuted)

            let tmuxSessions = Array(Set(roomTmuxMembers.map(\.session).filter { !$0.isEmpty })).sorted()
            if !tmuxSessions.isEmpty {
                PixelBadge("TMUX: \(tmuxSessions.joined(separator: ", "))", color: PixelTheme.sky)
            }

            if workingCount > 0 {
                PixelBadge("\(workingCount) WORKING", color: PixelTheme.gold, filled: true)
            }

            if let msg = tmuxStatusMessage, !msg.isEmpty {
                Text(msg)
                    .font(PixelTheme.mono(9.5, weight: .medium))
                    .foregroundStyle(PixelTheme.textMuted)
                    .lineLimit(1)
            } else if selectedWorker == nil && selectedTmuxMember == nil && !(workers.isEmpty && roomTmuxMembers.isEmpty) {
                Text("CLICK A WORKER TO CHAT")
                    .font(PixelTheme.mono(10, weight: .medium))
                    .foregroundStyle(PixelTheme.textMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }

            Spacer()

            PixelButton("⚙ FLOOR", tone: .neutral) {
                showFloorSettings = true
            }
            .fixedSize()
            .help("Floor settings")

            PixelButton("TEAM", tone: .accent(PixelTheme.sky)) { showTeamSetup = true }
                .fixedSize()
                .help("Team setup")

            PixelButton("⚙", tone: .neutral) {
                showAppSettings = true
            }
            .help("App settings")

            PixelButton("SESSION", icon: .plus, tone: .accent(PixelTheme.sky)) {
                showNewTmuxSession = true
            }
            .fixedSize()
            .help("Open a new tmux session")

            PixelButton(showHire ? "CLOSE" : "HIRE", icon: showHire ? nil : .plus, tone: .accent(PixelTheme.mint)) {
                if !showHire {
                    hireSeed = 0; hireSuggested = ""; hireName = ""; refreshHireName()
                    hireModel = ""
                    hireDepartment = monitor.roomDepartments(activeRoomId).first ?? "ENG"
                    hireJobPrompt = ""
                    hireAccount = accountsForHireCli.first ?? "main"
                    hireDir = defaultRoomFolder
                }
                showHire.toggle()
            }
        }
    }

    // MARK: - Hire Form

    private func refreshHireName() {
        let typed = !hireName.trimmingCharacters(in: .whitespaces).isEmpty && hireName != hireSuggested
        if typed { return }
        let n = Parsers.suggestWorkerName(cli: hireCli, existing: monitor.officeWorkers.map(\.name), seed: hireSeed)
        hireSuggested = n
        hireName = n
    }

    private var hireForm: some View {
        PixelCard(borderColor: PixelTheme.border, padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Text("HIRE NEW WORKER")
                    .font(PixelTheme.mono(11, weight: .bold))
                    .tracking(0.5)
                    .foregroundStyle(PixelTheme.textPrimary)

                HStack(spacing: 8) {
                    TextField("Name", text: $hireName)
                        .textFieldStyle(.plain)
                        .font(PixelTheme.mono(11, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(PixelTheme.bg)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))

                    Button {
                        hireSeed += 1
                        hireName = ""
                        refreshHireName()
                    } label: {
                        Text("🎲")
                            .font(PixelTheme.mono(12, weight: .bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .background(PixelTheme.bg)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                    }
                    .buttonStyle(.plain)

                    ForEach(["agy", "codex", "claude"], id: \.self) { cli in
                        let sel = hireCli == cli
                        let color = PixelBotKind(kindString: cli).accentColor
                        Button {
                            hireCli = cli
                            hireModel = ""
                            refreshHireName()
                            if !accountsForHireCli.contains(hireAccount) {
                                hireAccount = accountsForHireCli.first ?? "main"
                            }
                        } label: {
                            Text(cli.uppercased())
                                .font(PixelTheme.mono(10, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(sel ? color : PixelTheme.bg)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                        }
                        .buttonStyle(.plain)
                    }
                }

                Button { hireBoss.toggle() } label: {
                    HStack(spacing: 6) {
                        Text(hireBoss ? "[x]" : "[ ]")
                        Text("👔 BOSS (plans goals, delegates, reviews)")
                    }
                    .font(PixelTheme.mono(10, weight: .bold))
                    .foregroundStyle(PixelTheme.textPrimary)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(hireBoss ? PixelTheme.gold : PixelTheme.bg)
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                }
                .buttonStyle(.plain)

                if !hireBoss {
                    HStack(spacing: 6) {
                        Text("DEPT")
                            .font(PixelTheme.mono(10, weight: .bold))
                            .foregroundStyle(PixelTheme.textMuted)
                        ForEach(monitor.roomDepartments(activeRoomId), id: \.self) { dept in
                            let sel = hireDepartment == dept
                            Button {
                                hireDepartment = dept
                            } label: {
                                Text(dept)
                                    .font(PixelTheme.mono(10, weight: .bold))
                                    .foregroundStyle(PixelTheme.textPrimary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 4)
                                    .background(sel ? WalkDepartmentLayout.zoneColor(for: dept) : PixelTheme.bg)
                                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: sel ? 2 : 1.5))
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer(minLength: 0)
                    }
                }

                HStack(spacing: 6) {
                    Text("ACCOUNT")
                        .font(PixelTheme.mono(10, weight: .bold))
                        .foregroundStyle(PixelTheme.textMuted)
                    ForEach(accountsForHireCli, id: \.self) { acct in
                        let sel = hireAccount == acct
                        Button {
                            hireAccount = acct
                        } label: {
                            Text(accountDisplayName(cli: hireCli, account: acct))
                                .font(PixelTheme.mono(10, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(sel ? PixelTheme.roomHR : PixelTheme.bg)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: sel ? 2 : 1.5))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 0)
                }

                modelPickerRow(cli: hireCli, selection: $hireModel, labelSize: 10)

                FolderPicker(
                    title: "WORKING FOLDER",
                    folder: $hireDir,
                    recent: monitor.recentFolders
                )

                if !hireBoss {
                    HStack(spacing: 6) {
                        Text("JOB")
                            .font(PixelTheme.mono(10, weight: .bold))
                            .foregroundStyle(PixelTheme.textMuted)
                        TextField("Optional job instructions…", text: $hireJobPrompt)
                            .textFieldStyle(.plain)
                            .font(PixelTheme.mono(10, weight: .regular))
                            .foregroundStyle(PixelTheme.textPrimary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(PixelTheme.bg)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                    }
                }

                HStack {
                    Spacer()
                    PixelButton("CANCEL", tone: .neutral) {
                        showHire = false
                    }
                    PixelButton("HIRE WORKER", icon: .plus, tone: .accent(PixelTheme.mint)) {
                        let finalName = hireName.trimmingCharacters(in: .whitespaces).isEmpty
                            ? Parsers.suggestWorkerName(cli: hireCli, existing: monitor.officeWorkers.map(\.name), seed: hireSeed)
                            : hireName
                        if hireBoss {
                            monitor.hireBoss(name: finalName, cli: hireCli, account: hireAccount, roomId: activeRoomId)
                            if !hireModel.isEmpty, let hired = monitor.officeWorkers.last {
                                monitor.setWorkerModel(workerId: hired.id, model: hireModel)
                            }
                        } else {
                            monitor.hireOfficeWorker(
                                name: finalName,
                                cli: hireCli,
                                workingDir: hireDir,
                                department: hireDepartment,
                                account: hireAccount,
                                roomId: activeRoomId,
                                jobPrompt: hireJobPrompt,
                                model: hireModel.isEmpty ? nil : hireModel
                            )
                        }
                        hireBoss = false
                        hireModel = ""
                        hireDepartment = "ENG"
                        hireJobPrompt = ""
                        showHire = false
                        Sfx.play(.coin)
                    }
                }
            }
        }
    }

    // MARK: - Right-Side Chat Drawer

    private func chatDrawer(for worker: OfficeWorker) -> some View {
        let bot = PixelBotKind(kindString: worker.cli)
        let isWorking = worker.state == .working
        let folderShort = URL(fileURLWithPath: worker.workingDir).lastPathComponent

        return PixelCard(borderColor: PixelTheme.border, padding: 0) {
            VStack(spacing: 0) {
                // Header with close button & department chips
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        PixelSpriteView(kind: bot, state: PixelBotState(worker.state), pixelSize: 2)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(worker.name)
                                    .font(PixelTheme.mono(12, weight: .bold))
                                    .foregroundStyle(PixelTheme.textPrimary)
                                    .lineLimit(1)
                                PixelBadge(worker.cli, color: bot.accentColor)
                                PixelBadge(accountDisplayName(cli: worker.cli, account: worker.account), color: PixelTheme.roomHR)
                            }
                            Text("model: \((worker.model?.isEmpty == false) ? worker.model! : "default")")
                                .font(PixelTheme.mono(9, weight: .medium))
                                .foregroundStyle(PixelTheme.textMuted)
                                .lineLimit(1)
                            Text(folderShort)
                                .font(PixelTheme.mono(9, weight: .regular))
                                .foregroundStyle(PixelTheme.textMuted)
                                .lineLimit(1)
                        }

                        Spacer()

                        Button {
                            if showJobEditor {
                                showJobEditor = false
                            } else {
                                jobDraft = worker.jobPrompt
                                modelDraft = worker.model ?? ""
                                showJobEditor = true
                            }
                        } label: {
                            Text("JOB")
                                .font(PixelTheme.mono(9, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 3)
                                .background(showJobEditor ? PixelTheme.gold : PixelTheme.surface)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                        }
                        .buttonStyle(.plain)

                        if confirmFireId == worker.id {
                            PixelButton("FIRE?", tone: .danger) {
                                confirmFireId = nil
                                monitor.fireOfficeWorker(worker)
                            }
                        } else {
                            Button {
                                confirmFireId = worker.id
                            } label: {
                                Text("FIRE")
                                    .font(PixelTheme.mono(9, weight: .bold))
                                    .foregroundStyle(PixelTheme.textPrimary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 3)
                                    .background(PixelTheme.surface)
                                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                            }
                            .buttonStyle(.plain)
                        }

                        PixelButton("×", tone: .neutral) {
                            monitor.closeOfficeChat()
                        }
                    }

                    HStack(spacing: 4) {
                        ForEach(monitor.roomDepartments(activeRoomId), id: \.self) { dept in
                            let sel = worker.department.uppercased() == dept
                            Button {
                                monitor.setWorkerDepartment(worker.id, department: dept)
                            } label: {
                                Text(dept)
                                    .font(PixelTheme.mono(8.5, weight: .bold))
                                    .foregroundStyle(PixelTheme.textPrimary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(sel ? WalkDepartmentLayout.zoneColor(for: dept) : PixelTheme.surface.opacity(0.7))
                                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: sel ? 2 : 1))
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(carpetColor.opacity(0.65))

                Rectangle().fill(PixelTheme.border).frame(height: 2)

                if showJobEditor {
                    jobEditorPanel(for: worker)
                    Rectangle().fill(PixelTheme.border).frame(height: 2)
                }

                // Messages
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            if worker.messages.isEmpty && !isWorking {
                                Text("Chat with \(worker.name) (\(worker.cli)) in \(folderShort).\nType / for commands.")
                                    .font(PixelTheme.mono(10, weight: .regular))
                                    .foregroundStyle(PixelTheme.textMuted)
                                    .padding(.vertical, 16)
                                    .frame(maxWidth: .infinity, alignment: .center)
                            } else {
                                ForEach(worker.messages) { msg in
                                    OfficeChatBubble(message: msg, accent: bot.accentColor)
                                        .id(msg.id)
                                }
                            }

                            if isWorking {
                                HStack(spacing: 6) {
                                    PixelSpriteView(kind: bot, state: .working, pixelSize: 1.5)
                                    Text("\(worker.name) is working…")
                                        .font(PixelTheme.mono(10, weight: .bold))
                                        .foregroundStyle(PixelTheme.textPrimary)
                                }
                                .padding(8)
                                .background(PixelTheme.roomHR)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                                .id("working-indicator")
                            }
                        }
                        .padding(10)
                    }
                    .background(PixelTheme.bg)
                    .onChange(of: worker.messages.count) { _, _ in
                        if let last = worker.messages.last {
                            withAnimation(.easeOut(duration: 0.15)) {
                                proxy.scrollTo(last.id, anchor: .bottom)
                            }
                        }
                    }
                    .onChange(of: worker.state) { old, next in
                        if next == .working {
                            proxy.scrollTo("working-indicator", anchor: .bottom)
                        } else if old == .working {
                            Sfx.play(.done)
                        }
                    }
                }

                // Slash command popup
                if !matchingSlashCommands.isEmpty {
                    slashPopup(for: worker)
                }

                Rectangle().fill(PixelTheme.border).frame(height: 2)

                // Quick command chips
                workerCommandChips(for: worker, disabled: isWorking)

                Rectangle().fill(PixelTheme.border).frame(height: 1)

                // Input bar
                HStack(spacing: 6) {
                    TextField("Message, /cmd, or !sh…", text: $draftMessage)
                        .textFieldStyle(.plain)
                        .font(PixelTheme.mono(11, weight: .regular))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .focused($isChatFocused)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .background(PixelTheme.bg)
                        .overlay(
                            Rectangle()
                                .strokeBorder(PixelTheme.border, lineWidth: 2)
                        )
                        .onSubmit {
                            submitDraft(to: worker)
                        }
                        .onAppear {
                            focusChatField()
                        }

                    PixelButton("SEND", icon: .play, tone: .accent(PixelTheme.mint)) {
                        submitDraft(to: worker)
                    }
                    .disabled(isWorking || draftMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(8)
                .background(PixelTheme.surface)
            }
        }
    }

    private func slashPopup(for worker: OfficeWorker) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(PixelTheme.sky).frame(height: 2)
            ForEach(matchingSlashCommands) { item in
                Button {
                    runSlashCommand(item.cmd, worker: worker)
                } label: {
                    HStack(spacing: 8) {
                        Text(item.cmd)
                            .font(PixelTheme.mono(10, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                            .frame(width: 56, alignment: .leading)
                        Text(item.desc)
                            .font(PixelTheme.mono(10, weight: .regular))
                            .foregroundStyle(PixelTheme.textMuted)
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(PixelTheme.surfaceHover)
                }
                .buttonStyle(.plain)
                Rectangle().fill(PixelTheme.border).frame(height: 1)
            }
        }
    }

    private func workerCommandChips(for worker: OfficeWorker, disabled: Bool) -> some View {
        let chips = ["/compact", "/clear", "/model", "/cost", "/status", "/stop", "/retry"]
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(chips, id: \.self) { chip in
                    let chipDisabled = disabled && chip != "/stop"
                    Button {
                        if chip == "/model" {
                            draftMessage = "/model "
                            focusChatField()
                        } else {
                            draftMessage = ""
                            Sfx.play(.typing)
                            focusChatField()
                            Task { _ = await monitor.handleWorkerCommand(worker: worker, text: chip) }
                        }
                    } label: {
                        Text(chip)
                            .font(PixelTheme.mono(9.5, weight: .bold))
                            .foregroundStyle(chipDisabled ? PixelTheme.textMuted : PixelTheme.textPrimary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(PixelTheme.bg)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                    .disabled(chipDisabled)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
        }
        .background(PixelTheme.surface)
    }

    private func runSlashCommand(_ raw: String, worker: OfficeWorker) {
        let cmd = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        draftMessage = ""
        switch cmd {
        case "/hire":
            hireSeed = 0; hireSuggested = ""; hireName = ""; refreshHireName()
            hireModel = ""
            hireDepartment = "ENG"
            hireJobPrompt = ""
            hireAccount = accountsForHireCli.first ?? "main"
            hireDir = defaultRoomFolder
            showHire = true
        case "/room":
            onOpenRoom()
        case "/close":
            monitor.closeOfficeChat()
        case "/model":
            draftMessage = "/model "
            focusChatField()
        case "/new":
            Sfx.play(.typing)
            focusChatField()
            Task { _ = await monitor.handleWorkerCommand(worker: worker, text: "/clear") }
        default:
            Sfx.play(.typing)
            focusChatField()
            Task { _ = await monitor.handleWorkerCommand(worker: worker, text: cmd) }
        }
    }

    private func submitDraft(to worker: OfficeWorker) {
        let clean = draftMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let lower = clean.lowercased()
        if lower == "/stop" {
            draftMessage = ""
            Sfx.play(.typing)
            isChatFocused = true
            Task { _ = await monitor.handleWorkerCommand(worker: worker, text: clean) }
            return
        }
        guard worker.state != .working else { return }
        if clean == "/", let match = matchingSlashCommands.first {
            runSlashCommand(match.cmd, worker: worker)
            return
        }
        if lower == "/hire" || lower == "/room" || lower == "/close" || lower == "/new" {
            runSlashCommand(lower, worker: worker)
            return
        }
        if clean.hasPrefix("/") || clean.hasPrefix("!") {
            draftMessage = ""
            Sfx.play(.typing)
            isChatFocused = true
            Task { _ = await monitor.handleWorkerCommand(worker: worker, text: clean) }
            return
        }
        draftMessage = ""
        Sfx.play(.typing)
        monitor.sendOfficeMessage(clean, to: worker)
        isChatFocused = true
    }

    private func modelPickerRow(cli: String, selection: Binding<String>, labelSize: CGFloat) -> some View {
        let choices = monitor.modelChoices(cli: cli)
        let current = selection.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return HStack(spacing: 6) {
            Text("MODEL")
                .font(PixelTheme.mono(labelSize, weight: .bold))
                .foregroundStyle(PixelTheme.textMuted)

            Picker("MODEL", selection: selection) {
                Text("Default").tag("")
                if !current.isEmpty && !choices.contains(current) {
                    Text(current).tag(current)
                }
                ForEach(choices, id: \.self) { m in
                    Text(m).tag(m)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .font(PixelTheme.mono(labelSize, weight: .medium))

            Spacer(minLength: 0)
        }
    }

    private func jobEditorPanel(for worker: OfficeWorker) -> some View {
        var previewWorker = worker
        previewWorker.jobPrompt = jobDraft
        previewWorker.model = modelDraft.isEmpty ? nil : modelDraft
        let generated = monitor.systemPrompt(for: previewWorker)

        return VStack(alignment: .leading, spacing: 6) {
            Text("SYSTEM PROMPT (READ-ONLY)")
                .font(PixelTheme.mono(9, weight: .bold))
                .foregroundStyle(PixelTheme.textMuted)

            ScrollView {
                Text(generated)
                    .font(PixelTheme.mono(9, weight: .regular))
                    .foregroundStyle(PixelTheme.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 96)
            .padding(6)
            .background(PixelTheme.bg)
            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))

            modelPickerRow(cli: worker.cli, selection: $modelDraft, labelSize: 9)

            Text("EXTRA INSTRUCTIONS")
                .font(PixelTheme.mono(9, weight: .bold))
                .foregroundStyle(PixelTheme.textMuted)

            TextField("Extra instructions…", text: $jobDraft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(PixelTheme.mono(10, weight: .regular))
                .foregroundStyle(PixelTheme.textPrimary)
                .lineLimit(1...3)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(PixelTheme.bg)
                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))

            HStack(spacing: 6) {
                Spacer()
                PixelButton("CANCEL", tone: .neutral) {
                    showJobEditor = false
                }
                PixelButton("SAVE", tone: .accent(PixelTheme.mint)) {
                    monitor.setJobPrompt(worker.id, jobDraft)
                    monitor.setWorkerModel(workerId: worker.id, model: modelDraft.isEmpty ? nil : modelDraft)
                    showJobEditor = false
                }
            }
        }
        .padding(10)
        .background(PixelTheme.surfaceHover)
    }
}

// MARK: - Living Pixel Office Floor (Daytime Wood + Carpet + Sunny Windows + Props)

struct LivingOfficeFloor: View {
    let roomId: String
    let workers: [OfficeWorker]
    let departments: [String]
    var taskTitles: [String: String] = [:]
    let selectedWorkerId: String?
    let carpetColor: Color
    let reduceMotion: Bool
    let prevRoomName: String?
    let nextRoomName: String?
    @ObservedObject var walk: WalkController
    var isFloorFocused: FocusState<Bool>.Binding
    let onSelect: (OfficeWorker) -> Void
    let onClearSelection: () -> Void
    let onAssignDepartment: (OfficeWorker, String) -> Void

    private struct WorkerClickEffect: Equatable {
        let workerId: String
        let text: String
        let color: Color
        let startedAt: TimeInterval
    }

    private struct FloorDustEffect: Equatable {
        let point: CGPoint
        let startedAt: TimeInterval
    }

    @State private var clickEffect: WorkerClickEffect? = nil
    @State private var dustEffect: FloorDustEffect? = nil
    @State private var clickCounts: [String: Int] = [:]
    @State private var draggingWorkerId: String? = nil
    @State private var dragLocation: CGPoint? = nil
    @State private var dragHoverDept: String? = nil
    @State private var stroll = WorkerStrollManager()
    @AppStorage(ViewStyle.key) private var viewStyle: String = ViewStyle.iso
    private var isoOn: Bool { ViewStyle.isIso(viewStyle) }

    var body: some View {
        GeometryReader { outer in
            let maxFloorH: CGFloat = departments.count <= 3 ? 400 : 460
            let cappedH = max(220, min(maxFloorH, round(outer.size.height * 0.8)))
            let zoom = outer.size.height / max(1, cappedH)
            let logicalSize = CGSize(width: outer.size.width / zoom, height: cappedH)
            PixelCard(borderColor: PixelTheme.border, padding: 0) {
                ZStack {
                    if reduceMotion {
                        floorContent(time: Date().timeIntervalSinceReferenceDate)
                            .frame(width: logicalSize.width, height: logicalSize.height)
                    } else {
                        LiveTimeline(by: 0.2) { context in
                            floorContent(time: context.date.timeIntervalSinceReferenceDate)
                                .frame(width: logicalSize.width, height: logicalSize.height)
                        }
                    }
                }
                .frame(width: logicalSize.width, height: logicalSize.height)
                .scaleEffect(zoom)
                .frame(width: outer.size.width, height: outer.size.height)
                .clipped()
            }
            .frame(maxWidth: .infinity)
            .frame(width: outer.size.width, height: outer.size.height)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusable()
        .focused(isFloorFocused)
        .focusEffectDisabled()
        .onKeyPress(phases: [.down, .repeat, .up]) { keyPress in
            walk.handleKeyPress(keyPress) { targetWorker in
                triggerWorkerClick(targetWorker)
            }
        }
        .onChange(of: isFloorFocused.wrappedValue) { _, focused in
            if !focused {
                walk.clearKeys()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            walk.clearKeys()
        }
    }

    private func buildFloorScene(
        floorPlan: WalkFloorPlan,
        placements: [WalkWorkerPlacement],
        deskCenters: [CGPoint],
        size: CGSize
    ) -> (decor: DecorScene, fill: StudioFillScene, obstacles: [CGRect]) {
        let rawDecor = OfficeDecor.buildScene(
            floorPlan: floorPlan,
            deskCenters: deskCenters,
            size: size,
            hasPrevRoom: prevRoomName != nil,
            hasNextRoom: nextRoomName != nil
        )

        // Keep back-wall strip (windows/clock/pictures/logo) only; StudioFill supplies coffee break + bookshelves.
        let keptProps = rawDecor.props.filter { $0.rect.minY < 54 }
        let filteredDecor = DecorScene(
            rugs: [],
            loungeRugs: [],
            props: keptProps,
            solidRects: []
        )
        let fill = StudioFillBuilder.build(
            roomId: roomId,
            floorPlan: floorPlan,
            placements: placements,
            decorSolids: filteredDecor.solidRects,
            size: size,
            hasPrevRoom: prevRoomName != nil,
            hasNextRoom: nextRoomName != nil
        )
        return (filteredDecor, fill, filteredDecor.solidRects + fill.solidRects)
    }

    private func floorContent(time t: TimeInterval) -> some View {
        GeometryReader { geo in
            let useIso = isoOn
            let wallH: CGFloat = 52
            // §20: the old 2D layout runs in a taller logical space; the angled view squashes it back to fit the screen.
            let lsize = useIso ? Iso.logicalSize(for: geo.size, topInset: 52, wallHeight: wallH, margin: 4) : geo.size
            let w = lsize.width
            let h = lsize.height
            let floorPlan = WalkDepartmentLayout.floorPlan(for: workers, departments: departments, size: lsize)
            let zones = floorPlan.zones
            let placements = WalkDepartmentLayout.placeWorkers(workers, in: zones)
            let deskCenters = placements.map(\.deskCenter)
            let scene = buildFloorScene(floorPlan: floorPlan, placements: placements, deskCenters: deskCenters, size: lsize)
            let decorScene = scene.decor
            let studioFill = scene.fill
            let allObstacles = scene.obstacles
            let positions = computePositions(
                placements: placements,
                decorScene: decorScene,
                studioFill: studioFill,
                floorPlan: floorPlan,
                size: lsize,
                time: t
            )
            let workerTargets = positions.map { WalkWorkerTarget(worker: $0.worker, point: CGPoint(x: $0.x, y: $0.y)) }
            let playerPos = walk.displayedPosition(
                for: roomId,
                size: lsize,
                floorPlan: floorPlan,
                deskCenters: deskCenters,
                propObstacles: allObstacles
            )
            let nearbyWorker = walk.nearestWorker(in: workerTargets, from: playerPos)
            let isoFloor = CGRect(x: 0, y: 52, width: w, height: max(40, h - 52))
            let iso = Iso.fit(floor: isoFloor, in: geo.size, wallHeight: wallH, margin: 4)
            // screen position of a floor point (identity in 2d)
            let sp: (CGFloat, CGFloat) -> CGPoint = { x, y in useIso ? iso.project(x, y) : CGPoint(x: x, y: y) }
            let _ = walk.updateRuntimeScene(
                size: lsize,
                floorPlan: floorPlan,
                deskCenters: deskCenters,
                propObstacles: allObstacles,
                workers: workerTargets,
                hasPrevRoom: prevRoomName != nil,
                hasNextRoom: nextRoomName != nil
            )

            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    if useIso {
                        drawIsoScene(
                            in: &ctx, iso: iso, size: lsize, screen: size, floorRect: isoFloor, wallH: wallH, time: t,
                            floorPlan: floorPlan, placements: placements, decorScene: decorScene, studioFill: studioFill,
                            positions: positions, playerPos: playerPos
                        )
                        return
                    }
                    drawRoomBackground(in: &ctx, size: size, time: t)
                    WalkAroundRenderer.drawDepartmentZones(
                        in: &ctx,
                        floorPlan: floorPlan,
                        hoveredDepartment: dragHoverDept
                    )
                    OfficeDecor.drawRugs(in: &ctx, scene: decorScene)
                    WalkAroundRenderer.drawStudioRugs(in: &ctx, fill: studioFill)
                    WalkAroundRenderer.drawDoors(
                        in: &ctx,
                        size: size,
                        floorPlan: floorPlan,
                        prevRoomName: prevRoomName,
                        nextRoomName: nextRoomName,
                        playerPos: playerPos,
                        time: t,
                        reduceMotion: reduceMotion
                    )
                    drawProps(in: &ctx, size: size, time: t)
                    OfficeDecor.drawProps(in: &ctx, scene: decorScene, time: t, reduceMotion: reduceMotion)
                    WalkAroundRenderer.drawStudioFillProps(in: &ctx, fill: studioFill, time: t, reduceMotion: reduceMotion)
                    for p in placements {
                        drawDesk(in: &ctx, at: p.deskCenter, worker: p.worker, selected: p.worker.id == selectedWorkerId, time: t)
                    }
                    if !reduceMotion, let dust = dustEffect {
                        drawDustPuff(in: &ctx, dust: dust, time: t)
                    }
                    if let target = walk.walkTarget {
                        WalkAroundRenderer.drawWalkTargetMarker(
                            in: &ctx,
                            target: target,
                            time: t,
                            reduceMotion: reduceMotion
                        )
                    }
                    for pos in positions where !reduceMotion {
                        if let eff = clickEffect, eff.workerId == pos.worker.id {
                            drawClickPulseRing(in: &ctx, at: pos, effect: eff, time: t)
                        }
                    }
                    for pos in positions where pos.y < playerPos.y && pos.worker.id != draggingWorkerId {
                        drawWalkingWorker(in: &ctx, pos: pos, selected: pos.worker.id == selectedWorkerId, time: t)
                    }
                    WalkAroundRenderer.drawPlayerAvatar(
                        in: &ctx,
                        at: playerPos,
                        facing: walk.facing,
                        isMoving: walk.isMoving,
                        walkPhase: walk.walkPhase,
                        reduceMotion: reduceMotion
                    )
                    for pos in positions where pos.y >= playerPos.y && pos.worker.id != draggingWorkerId {
                        drawWalkingWorker(in: &ctx, pos: pos, selected: pos.worker.id == selectedWorkerId, time: t)
                    }
                    if let dragId = draggingWorkerId,
                       let dragLoc = dragLocation,
                       let dragged = workers.first(where: { $0.id == dragId }) {
                        WalkAroundRenderer.drawDraggedWorkerGhost(
                            in: &ctx,
                            worker: dragged,
                            at: dragLoc,
                            targetDepartment: dragHoverDept
                        )
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { screenLoc in
                    // §19: hit tests run in floor space; in 2.5d the click is unprojected first.
                    let loc = useIso ? iso.unproject(screenLoc) : screenLoc
                    if WalkLayout.elevatorTriggerRect(size: lsize, hasNextRoom: nextRoomName != nil).contains(loc)
                        || (useIso && WalkAroundRenderer.isoElevatorScreenRect(iso, size: lsize, hasNextRoom: nextRoomName != nil).contains(screenLoc)) {
                        walk.openElevatorPicker()
                        return
                    }
                    if useIso {
                        // sprites stand upright: compare in screen space around the body
                        if let hit = positions.min(by: {
                            hypot(sp($0.x, $0.y).x - screenLoc.x, sp($0.x, $0.y).y - 8 - screenLoc.y) < hypot(sp($1.x, $1.y).x - screenLoc.x, sp($1.x, $1.y).y - 8 - screenLoc.y)
                        }), hypot(sp(hit.x, hit.y).x - screenLoc.x, sp(hit.x, hit.y).y - 8 - screenLoc.y) < 34 {
                            triggerWorkerClick(hit.worker)
                            return
                        }
                        let atDesk = iso.unproject(screenLoc, z: 9)
                        for p in placements where abs(p.deskCenter.x - atDesk.x) < 28 && abs(p.deskCenter.y - atDesk.y) < 16 {
                            triggerWorkerClick(p.worker)
                            return
                        }
                        guard isoFloor.insetBy(dx: -4, dy: -4).contains(loc) else { return }
                        triggerEmptyFloorClick(at: loc)
                        return
                    }
                    if let hit = positions.min(by: { hypot($0.x - loc.x, $0.y - loc.y) < hypot($1.x - loc.x, $1.y - loc.y) }),
                       hypot(hit.x - loc.x, hit.y - loc.y) < 40 {
                        triggerWorkerClick(hit.worker)
                        return
                    }
                    for p in placements {
                        if hypot(p.deskCenter.x - loc.x, p.deskCenter.y - loc.y) < 36 {
                            triggerWorkerClick(p.worker)
                            return
                        }
                    }
                    triggerEmptyFloorClick(at: loc)
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 8, coordinateSpace: .local)
                        .onChanged { value in
                            if draggingWorkerId == nil {
                                let start = value.startLocation
                                guard let hit = positions.min(by: {
                                    hypot(sp($0.x, $0.y).x - start.x, sp($0.x, $0.y).y - (useIso ? 8 : 0) - start.y) <
                                        hypot(sp($1.x, $1.y).x - start.x, sp($1.x, $1.y).y - (useIso ? 8 : 0) - start.y)
                                }), hypot(sp(hit.x, hit.y).x - start.x, sp(hit.x, hit.y).y - (useIso ? 8 : 0) - start.y) < (useIso ? 34 : 40) else {
                                    return
                                }
                                draggingWorkerId = hit.worker.id
                            }
                            dragLocation = value.location
                            let floorLoc = useIso ? iso.unproject(value.location) : value.location
                            dragHoverDept = zones.first(where: { $0.rect.contains(floorLoc) })?.department
                        }
                        .onEnded { value in
                            if let dragId = draggingWorkerId,
                               let worker = workers.first(where: { $0.id == dragId }),
                               let targetDept = zones.first(where: { $0.rect.contains(useIso ? iso.unproject(value.location) : value.location) })?.department,
                               WalkDepartmentLayout.normalized(worker.department) != targetDept {
                                onAssignDepartment(worker, targetDept)
                                Sfx.play(.hop)
                            }
                            draggingWorkerId = nil
                            dragLocation = nil
                            dragHoverDept = nil
                        }
                )

                // Labels are laid out together so name / task / YOU / TALK never pile up.
                let labels = layoutLabels(positions: positions, playerPos: playerPos, nearby: nearbyWorker, sp: sp, screen: geo.size)
                ForEach(positions, id: \.worker.id) { pos in
                    let isSel = pos.worker.id == selectedWorkerId
                    let color = PixelBotKind(kindString: pos.worker.cli).accentColor
                    if let tp = labels.task[pos.worker.id], let tt = taskTitles[pos.worker.id] {
                        Text("📋 \(String(tt.prefix(22)))")
                            .font(PixelTheme.mono(8, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                            .lineLimit(1)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(PixelTheme.gold)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                            .position(tp)
                            .allowsHitTesting(false)
                    }
                    if let np = labels.name[pos.worker.id] {
                        HStack(spacing: 3) {
                            Text((pos.worker.isBoss ? "👔 " : "") + pos.worker.name)
                                .font(PixelTheme.mono(9, weight: .bold))
                                .foregroundStyle(isSel ? PixelTheme.ink : PixelTheme.textPrimary)
                                .lineLimit(1)
                            if pos.worker.role == "tmux" {
                                Text("tmux")
                                    .font(PixelTheme.mono(7, weight: .heavy))
                                    .foregroundStyle(PixelTheme.ink)
                                    .padding(.horizontal, 3)
                                    .padding(.vertical, 0.5)
                                    .background(PixelTheme.sky)
                                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                            }
                        }
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(isSel ? color : PixelTheme.surface)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: isSel ? 2 : 1.5))
                        .position(np)
                        .contextMenu {
                            let currentDept = WalkDepartmentLayout.normalized(pos.worker.department)
                            Menu("Department") {
                                ForEach(departments, id: \.self) { dept in
                                    Button {
                                        onAssignDepartment(pos.worker, dept)
                                    } label: {
                                        Text(currentDept == dept ? "✓ \(dept)" : dept)
                                    }
                                }
                                if pos.worker.role == "tmux",
                                   let suggestion = LinkMonitor.suggestedTmuxDepartment(for: pos.worker.name),
                                   !departments.contains(suggestion) {
                                    Divider()
                                    Button("Suggested: \(suggestion)") {
                                        onAssignDepartment(pos.worker, suggestion)
                                    }
                                }
                            }
                        }
                    }
                }

                // "YOU" tag by the player sprite
                WalkPlayerNameplate()
                    .position(labels.you)
                    .allowsHitTesting(false)

                // "⏎ TALK" prompt bubble above nearby worker
                if let nearby = nearbyWorker,
                   let tp = labels.talk,
                   !(clickEffect?.workerId == nearby.id && (t - (clickEffect?.startedAt ?? 0)) < 1.65) {
                    WalkTalkBubble()
                        .position(tp)
                        .allowsHitTesting(false)
                }

                // Pixel speech bubble above clicked worker (~1.6s)
                if let eff = clickEffect,
                   (t - eff.startedAt) < 1.65,
                   let pos = positions.first(where: { $0.worker.id == eff.workerId }) {
                    let bubbleX = min(max(58, sp(pos.x, pos.y).x), max(58, w - 58))
                    let bubbleY = max(24, sp(pos.x, pos.y).y - 36)
                    VStack(spacing: 0) {
                        Text(eff.text)
                            .font(PixelTheme.mono(9, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(PixelTheme.surface)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                            .background(
                                Rectangle()
                                    .fill(PixelTheme.shadow)
                                    .offset(x: 2, y: 2)
                            )
                        Rectangle()
                            .fill(PixelTheme.border)
                            .frame(width: 4, height: 3)
                    }
                    .position(x: bubbleX, y: bubbleY)
                    .allowsHitTesting(false)
                }
            }
            .onAppear {
                walk.syncRoomAndBounds(roomId: roomId, size: lsize, floorPlan: floorPlan, deskCenters: deskCenters, propObstacles: allObstacles, reduceMotion: reduceMotion)
            }
            .onChange(of: geo.size) { _, rawSize in
                let newSize = useIso ? Iso.logicalSize(for: rawSize, topInset: 52, wallHeight: wallH, margin: 4) : rawSize
                let newPlan = WalkDepartmentLayout.floorPlan(for: workers, departments: departments, size: newSize)
                let newPlacements = WalkDepartmentLayout.placeWorkers(workers, in: newPlan.zones)
                let newDesks = newPlacements.map(\.deskCenter)
                let newScene = buildFloorScene(floorPlan: newPlan, placements: newPlacements, deskCenters: newDesks, size: newSize)
                walk.syncRoomAndBounds(roomId: roomId, size: newSize, floorPlan: newPlan, deskCenters: newDesks, propObstacles: newScene.obstacles, reduceMotion: reduceMotion)
            }
            .onChange(of: roomId) { _, nextRoomId in
                walk.syncRoomAndBounds(roomId: nextRoomId, size: lsize, floorPlan: floorPlan, deskCenters: deskCenters, propObstacles: allObstacles, reduceMotion: reduceMotion)
            }
            .onChange(of: departments) { _, newDepts in
                let newPlan = WalkDepartmentLayout.floorPlan(for: workers, departments: newDepts, size: lsize)
                let newPlacements = WalkDepartmentLayout.placeWorkers(workers, in: newPlan.zones)
                let newDesks = newPlacements.map(\.deskCenter)
                let newScene = buildFloorScene(floorPlan: newPlan, placements: newPlacements, deskCenters: newDesks, size: lsize)
                walk.syncRoomAndBounds(roomId: roomId, size: lsize, floorPlan: newPlan, deskCenters: newDesks, propObstacles: newScene.obstacles, reduceMotion: reduceMotion)
            }
            .onChange(of: workers.map { "\($0.id):\($0.department):\($0.deskIndex)" }) { _, _ in
                let newPlan = WalkDepartmentLayout.floorPlan(for: workers, departments: departments, size: lsize)
                let newPlacements = WalkDepartmentLayout.placeWorkers(workers, in: newPlan.zones)
                let newDesks = newPlacements.map(\.deskCenter)
                let newScene = buildFloorScene(floorPlan: newPlan, placements: newPlacements, deskCenters: newDesks, size: lsize)
                walk.syncRoomAndBounds(roomId: roomId, size: lsize, floorPlan: newPlan, deskCenters: newDesks, propObstacles: newScene.obstacles, reduceMotion: reduceMotion)
            }
        }
    }

    private struct FloorLabelLayout {
        var name: [String: CGPoint] = [:]
        var task: [String: CGPoint] = [:]
        var you: CGPoint = .zero
        var talk: CGPoint?
    }

    /// Greedy label placement: every label tries a few offsets and takes the first one that touches no label placed before it.
    private func layoutLabels(positions: [WorkerPos], playerPos: CGPoint, nearby: OfficeWorker?,
                              sp: (CGFloat, CGFloat) -> CGPoint, screen: CGSize) -> FloorLabelLayout {
        var out = FloorLabelLayout()
        var placed: [CGRect] = []
        func put(_ size: CGSize, _ base: CGPoint, _ tries: [CGPoint]) -> CGPoint {
            var firstFit: CGPoint?
            for off in tries {
                var c = CGPoint(x: base.x + off.x, y: base.y + off.y)
                c.x = min(max(size.width / 2 + 2, c.x), max(size.width / 2 + 2, screen.width - size.width / 2 - 2))
                c.y = min(max(size.height / 2 + 2, c.y), max(size.height / 2 + 2, screen.height - size.height / 2 - 2))
                if firstFit == nil { firstFit = c }
                let r = CGRect(x: c.x - size.width / 2, y: c.y - size.height / 2, width: size.width, height: size.height)
                if !placed.contains(where: { $0.intersects(r.insetBy(dx: 1, dy: 1)) }) {
                    placed.append(r)
                    return c
                }
            }
            let c = firstFit ?? base
            placed.append(CGRect(x: c.x - size.width / 2, y: c.y - size.height / 2, width: size.width, height: size.height))
            return c
        }
        // YOU first: it is small and must stay next to the player
        let pp = sp(playerPos.x, playerPos.y)
        out.you = put(CGSize(width: 30, height: 14), pp, [CGPoint(x: 0, y: 20), CGPoint(x: 0, y: -42), CGPoint(x: 34, y: 6), CGPoint(x: -34, y: 6)])
        for pos in positions.sorted(by: { $0.y > $1.y }) {
            let f = sp(pos.x, pos.y)
            let nw = CGFloat(min(pos.worker.name.count, 14)) * 5.6 + (pos.worker.isBoss ? 14 : 0) + 12
            let nsize = CGSize(width: nw, height: 15)
            let wide = nw / 2 + 14
            let c = put(nsize, f, [CGPoint(x: 0, y: 20), CGPoint(x: 0, y: 36), CGPoint(x: wide, y: 12), CGPoint(x: -wide, y: 12), CGPoint(x: 0, y: 52)])
            out.name[pos.worker.id] = c
            if let tt = taskTitles[pos.worker.id] {
                let tw = CGFloat(min(tt.count, 22)) * 4.9 + 22
                out.task[pos.worker.id] = put(CGSize(width: tw, height: 12), c, [CGPoint(x: 0, y: 14), CGPoint(x: 0, y: 28), CGPoint(x: 0, y: -16)])
            }
        }
        if let nb = nearby, let np = positions.first(where: { $0.worker.id == nb.id }) {
            let f = sp(np.x, np.y)
            let up: CGFloat = nb.state == .waiting ? -50 : -44
            out.talk = put(CGSize(width: 56, height: 22), f, [CGPoint(x: 0, y: up), CGPoint(x: 0, y: up - 24), CGPoint(x: 50, y: up + 14), CGPoint(x: -50, y: up + 14)])
        }
        return out
    }

    private func triggerWorkerClick(_ worker: OfficeWorker) {
        walk.clearKeys()
        walk.clearWalkTarget()
        let now = Date().timeIntervalSinceReferenceDate
        let line = nextSpeechLine(for: worker)
        let color = PixelBotKind(kindString: worker.cli).accentColor
        clickEffect = WorkerClickEffect(workerId: worker.id, text: line, color: color, startedAt: now)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.65) {
            if clickEffect?.startedAt == now {
                clickEffect = nil
            }
        }
        onSelect(worker)
        Sfx.play(.click)
    }

    private func triggerEmptyFloorClick(at point: CGPoint) {
        Sfx.play(.hop)
        isFloorFocused.wrappedValue = true
        walk.setWalkTarget(point)
        if !reduceMotion {
            let now = Date().timeIntervalSinceReferenceDate
            dustEffect = FloorDustEffect(point: point, startedAt: now)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                if dustEffect?.startedAt == now {
                    dustEffect = nil
                }
            }
        }
        onClearSelection()
    }

    private func nextSpeechLine(for worker: OfficeWorker) -> String {
        let count = clickCounts[worker.id, default: 0]
        clickCounts[worker.id] = count + 1
        let kind = PixelBotKind(kindString: worker.cli)
        let lines: [String]
        switch worker.state {
        case .waiting:
            lines = ["Need you!", "Check this!", "Your turn!"]
        case .working:
            switch kind {
            case .claude: lines = ["Busy coding…", "Deep in thought…", "On it!"]
            case .codex: lines = ["Busy coding…", "Running tasks…", "On it!"]
            case .agy: lines = ["On it!", "Busy coding…", "Working…"]
            case .other: lines = ["Busy coding…", "On it!"]
            }
        case .idle:
            switch kind {
            case .claude: lines = ["Hi boss!", "Ready to think!", "What's up?"]
            case .codex: lines = ["Ready!", "What's up?", "Standing by!"]
            case .agy: lines = ["Hi boss!", "What's up?", "Ready!"]
            case .other: lines = ["Hi boss!", "What's up?", "Ready!"]
            }
        }
        return lines[count % lines.count]
    }

    private func drawClickPulseRing(in ctx: inout GraphicsContext, at pos: WorkerPos, effect: WorkerClickEffect, time: TimeInterval) {
        let elapsed = time - effect.startedAt
        guard elapsed >= 0, elapsed < 0.45 else { return }
        let p = CGFloat(elapsed / 0.45)
        let rw = 20 + 26 * p
        let rh = 10 + 16 * p
        let rect = CGRect(x: pos.x - rw * 0.5, y: pos.y + 4 - rh * 0.5, width: rw, height: rh)
        ctx.stroke(Path(rect), with: .color(effect.color.opacity(1.0 - Double(p) * 0.8)), lineWidth: 2)
    }

    private func drawDustPuff(in ctx: inout GraphicsContext, dust: FloorDustEffect, time: TimeInterval) {
        let elapsed = time - dust.startedAt
        guard elapsed >= 0, elapsed < 0.42 else { return }
        let p = CGFloat(elapsed / 0.42)
        let alpha = 1.0 - Double(p) * 0.85
        let spread = 4 + 10 * p
        let offsets: [(CGFloat, CGFloat)] = [
            (-spread, -spread * 0.4),
            (spread, -spread * 0.4),
            (-spread * 0.6, spread * 0.6),
            (spread * 0.6, spread * 0.6),
            (0, -spread * 0.8)
        ]
        for (dx, dy) in offsets {
            let rect = CGRect(x: dust.point.x + dx - 2, y: dust.point.y + dy - 2, width: 4, height: 4)
            ctx.fill(Path(rect), with: .color(PixelTheme.surface.opacity(alpha)))
            ctx.stroke(Path(rect), with: .color(PixelTheme.border.opacity(alpha * 0.7)), lineWidth: 1)
        }
    }

    private struct WorkerPos {
        let worker: OfficeWorker
        let x: CGFloat
        let y: CGFloat
        let moving: Bool
        let facingLeft: Bool
    }

    private func computePositions(
        placements: [WalkWorkerPlacement],
        decorScene: DecorScene,
        studioFill: StudioFillScene,
        floorPlan: WalkFloorPlan,
        size: CGSize,
        time: TimeInterval
    ) -> [WorkerPos] {
        stroll.updateAndPoses(
            roomId: roomId,
            placements: placements,
            decorScene: decorScene,
            floorPlan: floorPlan,
            size: size,
            time: time,
            reduceMotion: reduceMotion,
            extraObstacles: studioFill.solidRects,
            extraSpots: studioFill.strollSpots
        ).map { pose in
            WorkerPos(
                worker: pose.worker,
                x: pose.point.x,
                y: pose.point.y,
                moving: pose.moving,
                facingLeft: pose.facingLeft
            )
        }
    }

    private func drawRoomBackground(in ctx: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        // Cream wall + ink wainscoting line
        ctx.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: 52)), with: .color(PixelTheme.bg))
        ctx.fill(Path(CGRect(x: 0, y: 49, width: size.width, height: 3)), with: .color(PixelTheme.border))

        // Two sunny windows with bright sky, drifting cloud, and sunbeam
        let winOffsets: [CGFloat] = [-76, 20]
        for (wIdx, dx) in winOffsets.enumerated() {
            let winX = size.width * 0.5 + dx
            let frameRect = CGRect(x: winX, y: 8, width: 56, height: 30)
            let paneRect = frameRect.insetBy(dx: 3, dy: 3)
            ctx.fill(Path(frameRect), with: .color(PixelTheme.surface))
            ctx.fill(Path(paneRect), with: .color(PixelTheme.worldSky))

            // Sun in first window, drifting cloud across pane
            if wIdx == 0 {
                ctx.fill(Path(CGRect(x: paneRect.minX + 4, y: paneRect.minY + 3, width: 7, height: 7)), with: .color(PixelTheme.gold))
            }
            let cloudShift = reduceMotion ? 18 : CGFloat((time * 5 + Double(wIdx) * 14).truncatingRemainder(dividingBy: 34))
            let cx = paneRect.minX + 6 + cloudShift * 0.7
            ctx.fill(Path(CGRect(x: cx, y: paneRect.minY + 12, width: 14, height: 5)), with: .color(PixelTheme.cloud))
            ctx.fill(Path(CGRect(x: cx + 3, y: paneRect.minY + 9, width: 8, height: 4)), with: .color(PixelTheme.cloud))

            // Window crossbars + crisp ink frame
            ctx.fill(Path(CGRect(x: paneRect.midX - 1.5, y: paneRect.minY, width: 3, height: paneRect.height)), with: .color(PixelTheme.surface))
            ctx.fill(Path(CGRect(x: paneRect.minX, y: paneRect.midY - 1, width: paneRect.width, height: 2)), with: .color(PixelTheme.surface))
            ctx.stroke(Path(frameRect), with: .color(PixelTheme.border), lineWidth: 2)
        }

        // Wood plank floor
        let plankH: CGFloat = 16
        let plankW: CGFloat = 44
        var y: CGFloat = 52
        var row = 0
        while y < size.height {
            let offset: CGFloat = (row % 2 == 0) ? 0 : plankW * 0.5
            ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: plankH)), with: .color(PixelTheme.wood))
            ctx.fill(Path(CGRect(x: 0, y: y + plankH - 1.5, width: size.width, height: 1.5)), with: .color(PixelTheme.woodDark.opacity(0.65)))
            var x: CGFloat = -offset
            while x < size.width {
                if x > 0 {
                    ctx.fill(Path(CGRect(x: x, y: y, width: 1.5, height: plankH)), with: .color(PixelTheme.woodDark.opacity(0.55)))
                }
                x += plankW
            }
            y += plankH
            row += 1
        }
    }

    private func drawProps(in ctx: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        // Bookshelf against back wall (left)
        let bx: CGFloat = 16, by: CGFloat = 12
        let shelfRect = CGRect(x: bx, y: by, width: 34, height: 36)
        ctx.fill(Path(shelfRect), with: .color(PixelTheme.woodDark))
        ctx.stroke(Path(shelfRect), with: .color(PixelTheme.border), lineWidth: 2)
        ctx.fill(Path(CGRect(x: bx + 2, y: by + 16, width: 30, height: 3)), with: .color(PixelTheme.wood))
        let bookColors = [PixelTheme.coral, PixelTheme.mint, PixelTheme.sky, PixelTheme.gold, PixelTheme.lavender]
        for i in 0..<5 {
            ctx.fill(Path(CGRect(x: bx + 4 + CGFloat(i) * 5, y: by + 4, width: 4, height: 11)), with: .color(bookColors[i]))
            ctx.fill(Path(CGRect(x: bx + 4 + CGFloat(i) * 5, y: by + 21, width: 4, height: 11)), with: .color(bookColors[(i + 2) % 5]))
        }

        // Plant on back wall (right)
        drawPottedPlant(in: &ctx, x: max(60, size.width - 36), y: 24)
    }

    private func drawPottedPlant(in ctx: inout GraphicsContext, x: CGFloat, y: CGFloat) {
        let pot = CGRect(x: x + 3, y: y + 12, width: 12, height: 10)
        ctx.fill(Path(pot), with: .color(PixelTheme.coral))
        ctx.stroke(Path(pot), with: .color(PixelTheme.border), lineWidth: 1.5)
        let leafLower = CGRect(x: x, y: y + 4, width: 18, height: 8)
        let leafTop = CGRect(x: x + 4, y: y - 2, width: 10, height: 7)
        ctx.fill(Path(leafLower), with: .color(PixelTheme.plant))
        ctx.fill(Path(leafTop), with: .color(PixelTheme.plant))
        ctx.stroke(Path(leafLower), with: .color(PixelTheme.border), lineWidth: 1.5)
        ctx.stroke(Path(leafTop), with: .color(PixelTheme.border), lineWidth: 1.5)
    }

    private func drawDesk(in ctx: inout GraphicsContext, at pt: CGPoint, worker: OfficeWorker, selected: Bool, time: TimeInterval) {
        let accent = PixelBotKind(kindString: worker.cli).accentColor
        let deskRect = CGRect(x: pt.x - 24, y: pt.y - 10, width: 48, height: 18)
        ctx.fill(Path(deskRect), with: .color(PixelTheme.woodDark))
        ctx.fill(Path(CGRect(x: pt.x - 22, y: pt.y - 8, width: 44, height: 5)), with: .color(PixelTheme.wood))
        ctx.stroke(Path(deskRect), with: .color(selected ? accent : PixelTheme.border), lineWidth: 2)

        // Desk items: papers (left) + keyboard (center) + coffee mug (right)
        let paperRect = CGRect(x: pt.x - 20, y: pt.y - 7, width: 8, height: 6)
        ctx.fill(Path(paperRect), with: .color(PixelTheme.surface))
        ctx.stroke(Path(paperRect), with: .color(PixelTheme.border), lineWidth: 1)
        ctx.fill(Path(CGRect(x: paperRect.minX + 1.5, y: paperRect.minY + 2, width: 5, height: 1)), with: .color(PixelTheme.textMuted))

        let kbRect = CGRect(x: pt.x - 7, y: pt.y - 6, width: 14, height: 4)
        ctx.fill(Path(kbRect), with: .color(PixelTheme.surfaceHover))
        ctx.stroke(Path(kbRect), with: .color(PixelTheme.border), lineWidth: 1)

        let mugRect = CGRect(x: pt.x + 14, y: pt.y - 7, width: 5, height: 5)
        ctx.fill(Path(mugRect), with: .color(PixelTheme.coral))
        ctx.stroke(Path(mugRect), with: .color(PixelTheme.border), lineWidth: 1)

        let monRect = CGRect(x: pt.x - 10, y: pt.y - 22, width: 20, height: 14)
        let screenColor: Color = {
            if worker.state == .working {
                return (!reduceMotion && Int(time * 4) % 2 == 0) ? accent : PixelTheme.gold
            } else if worker.state == .waiting {
                return PixelTheme.crimson
            }
            return PixelTheme.glass
        }()
        if worker.state == .working {
            let glowOpacity = (!reduceMotion && Int(time * 4) % 2 == 0) ? 0.34 : 0.20
            ctx.fill(Path(monRect.insetBy(dx: -4, dy: -3)), with: .color(screenColor.opacity(glowOpacity)))
        }
        ctx.fill(Path(monRect), with: .color(PixelTheme.surface))
        ctx.stroke(Path(monRect), with: .color(PixelTheme.border), lineWidth: 1.5)
        ctx.fill(Path(monRect.insetBy(dx: 2.5, dy: 2.5)), with: .color(screenColor))
    }

    private func drawWalkingWorker(in ctx: inout GraphicsContext, pos: WorkerPos, selected: Bool, time: TimeInterval, seated: Bool = false) {
        let bot = PixelBotKind(kindString: pos.worker.cli)
        let walkStep = (!reduceMotion && pos.moving) ? (Int(time * 6) % 2) : 0
        let hopOffset: CGFloat = {
            guard !reduceMotion, let eff = clickEffect, eff.workerId == pos.worker.id else { return 0 }
            let elapsed = time - eff.startedAt
            if elapsed >= 0 && elapsed < 0.18 { return -4 }
            if elapsed >= 0.18 && elapsed < 0.35 { return -2 }
            return 0
        }()
        let bob: CGFloat = (!reduceMotion && pos.moving)
            ? (walkStep == 0 ? 0 : -2)
            : ((!reduceMotion && pos.worker.state == .working && Int(time * 3) % 2 == 0) ? -1 : 0)
        let x = pos.x
        let y = pos.y + bob + hopOffset

        if selected {
            ctx.stroke(Path(CGRect(x: x - 14, y: pos.y + 4, width: 28, height: 10)), with: .color(PixelTheme.border), lineWidth: 2)
        }

        // Ground shadow
        ctx.fill(Path(CGRect(x: x - 9, y: pos.y + 8, width: 18, height: 4)), with: .color(PixelTheme.border.opacity(0.25)))

        // Head with 1.5px ink outline
        let headRect = CGRect(x: x - 9, y: y - 14, width: 18, height: 14)
        ctx.fill(Path(headRect), with: .color(bot.accentColor))
        ctx.fill(Path(CGRect(x: x - 7, y: y - 12, width: 14, height: 4)), with: .color(bot.highlightColor))
        ctx.stroke(Path(headRect), with: .color(PixelTheme.border), lineWidth: 1.5)

        if seated {
            // seen from behind, facing the monitor: no eyes, a hair band on top of the head
            ctx.fill(Path(CGRect(x: x - 8, y: y - 13, width: 16, height: 6)), with: .color(bot.shadowColor.opacity(0.85)))
            ctx.fill(Path(CGRect(x: x - 2, y: y - 6, width: 4, height: 2)), with: .color(bot.shadowColor.opacity(0.6)))
        } else {
            let eyeShift: CGFloat = pos.facingLeft ? -2 : 0
            ctx.fill(Path(CGRect(x: x - 5 + eyeShift, y: y - 7, width: 3, height: 3)), with: .color(PixelTheme.border))
            ctx.fill(Path(CGRect(x: x + 2 + eyeShift, y: y - 7, width: 3, height: 3)), with: .color(PixelTheme.border))
        }

        // Body with ink outline
        let bodyRect = CGRect(x: x - 7, y: y, width: 14, height: 7)
        ctx.fill(Path(bodyRect), with: .color(bot.shadowColor))
        ctx.stroke(Path(bodyRect), with: .color(PixelTheme.border), lineWidth: 1.5)

        let legL: CGFloat = walkStep == 1 ? -2 : 0
        let legR: CGFloat = walkStep == 1 ? 2 : 0
        let leftFoot = CGRect(x: x - 6, y: y + 7 + legL, width: 4, height: 4)
        let rightFoot = CGRect(x: x + 2, y: y + 7 + legR, width: 4, height: 4)
        ctx.fill(Path(leftFoot), with: .color(PixelTheme.border))
        ctx.fill(Path(rightFoot), with: .color(PixelTheme.border))

        if pos.worker.state == .working && !pos.moving {
            let tapPhase = (!reduceMotion && Int(time * 7) % 2 == 0)
            let handLY: CGFloat = tapPhase ? -2 : 0
            let handRY: CGFloat = tapPhase ? 0 : -2
            ctx.fill(Path(CGRect(x: x - 6, y: y - 1 + handLY, width: 3, height: 3)), with: .color(bot.highlightColor))
            ctx.stroke(Path(CGRect(x: x - 6, y: y - 1 + handLY, width: 3, height: 3)), with: .color(PixelTheme.border), lineWidth: 1)
            ctx.fill(Path(CGRect(x: x + 3, y: y - 1 + handRY, width: 3, height: 3)), with: .color(bot.highlightColor))
            ctx.stroke(Path(CGRect(x: x + 3, y: y - 1 + handRY, width: 3, height: 3)), with: .color(PixelTheme.border), lineWidth: 1)

            let sx = (!reduceMotion && Int(time * 4) % 2 == 0) ? x - 11 : x + 9
            ctx.fill(Path(CGRect(x: sx, y: y - 20, width: 4, height: 4)), with: .color(PixelTheme.gold))
        } else if pos.worker.state == .waiting {
            ctx.fill(Path(CGRect(x: x - 2, y: y - 25, width: 4, height: 6)), with: .color(PixelTheme.crimson))
            ctx.fill(Path(CGRect(x: x - 2, y: y - 18, width: 4, height: 3)), with: .color(PixelTheme.crimson))
        }
    }
}

// MARK: - 2.5D (CONTRACT §19) studio floor scene

extension LivingOfficeFloor {
    private func drawIsoScene(
        in ctx: inout GraphicsContext,
        iso: Iso,
        size: CGSize,
        screen: CGSize,
        floorRect r: CGRect,
        wallH: CGFloat,
        time t: TimeInterval,
        floorPlan: WalkFloorPlan,
        placements: [WalkWorkerPlacement],
        decorScene: DecorScene,
        studioFill: StudioFillScene,
        positions: [WorkerPos],
        playerPos: CGPoint
    ) {
        let ink = PixelTheme.border
        ctx.fill(Path(CGRect(origin: .zero, size: screen)), with: .color(PixelTheme.bg))

        // 1. floor planks first (walls overdraw their edges), then back wall + thin slanted side strips
        var plank = ctx
        plank.concatenate(iso.floorAffine)
        isoFloorPlanks(in: &plank, rect: r)
        iso.drawWalls(&ctx, floor: r, wallHeight: wallH, wall: PixelTheme.bg)
        let fl0 = iso.project(r.minX, r.maxY), fl1 = iso.project(r.maxX, r.maxY)
        let lip = iso.polygon([fl0, fl1, CGPoint(x: fl1.x, y: fl1.y + 6), CGPoint(x: fl0.x, y: fl0.y + 6)])
        ctx.fill(lip, with: .color(PixelTheme.woodDark))
        ctx.stroke(lip, with: .color(ink), lineWidth: 2)

        // 2. back-wall art lives on the wall plane (windows, clock, pictures, logo)
        var bw = ctx
        bw.concatenate(iso.backWallAffine(y0: r.minY, height: wallH))
        isoDrawWindows(in: &bw, width: size.width, time: t)
        OfficeDecor.drawProps(in: &bw, scene: decorScene, time: t, reduceMotion: reduceMotion)

        // 3. floor plane: planks, zones, rugs
        var flat = ctx
        flat.concatenate(iso.floorAffine)
        WalkAroundRenderer.drawIsoZonesFlat(in: &flat, floorPlan: floorPlan, hoveredDepartment: dragHoverDept)
        WalkAroundRenderer.drawStudioRugs(in: &flat, fill: studioFill)
        WalkAroundRenderer.drawIsoRugOutlines(in: &ctx, iso: iso, fill: studioFill)
        for z in floorPlan.zones {
            ctx.stroke(iso.floorPath(z.interiorRect), with: .color(ink.opacity(0.35)), lineWidth: 1)
            if dragHoverDept == z.department {
                ctx.stroke(iso.floorPath(z.rect.insetBy(dx: 1, dy: 1)), with: .color(PixelTheme.gold), lineWidth: 3)
            }
        }
        ctx.stroke(iso.floorPath(r), with: .color(ink), lineWidth: 2)
        // door mats + walk target flat on the floor
        let cy = WalkLayout.doorY(for: size, floorPlan: floorPlan)
        if prevRoomName != nil {
            flat.fill(Path(CGRect(x: 0, y: cy - 15, width: 24, height: 30)), with: .color(PixelTheme.roomHR.opacity(0.85)))
        }
        if nextRoomName != nil {
            flat.fill(Path(CGRect(x: size.width - 24, y: cy - 15, width: 24, height: 30)), with: .color(PixelTheme.roomHR.opacity(0.85)))
        }
        if let target = walk.walkTarget {
            let pulse: CGFloat = (!reduceMotion && Int(t * 6) % 2 == 0) ? 1 : 0
            flat.stroke(Path(ellipseIn: CGRect(x: target.x - 7 - pulse, y: target.y - 5 - pulse, width: 14 + pulse * 2, height: 10 + pulse * 2)), with: .color(PixelTheme.gold), lineWidth: 2.5)
        }

        // 4. everything standing up, painter-sorted by y (front items draw later)
        var items: [IsoItem] = []
        for z in floorPlan.zones { items.append(contentsOf: WalkAroundRenderer.isoZoneWalls(iso, z)) }
        items.append(contentsOf: WalkAroundRenderer.isoDoorItems(iso, size: size, floorPlan: floorPlan, prevRoomName: prevRoomName, nextRoomName: nextRoomName, playerPos: playerPos, time: t, reduceMotion: reduceMotion))
        var seats: [String: CGPoint] = [:]
        for p in placements {
            let seat = CGPoint(x: p.deskCenter.x, y: p.deskCenter.y + 10)
            seats[p.worker.id] = seat
            items.append(IsoItem(key: Iso.depth(p.deskCenter.x, p.deskCenter.y + 8)) { c in
                drawIsoDesk(in: &c, iso: iso, at: p.deskCenter, worker: p.worker, selected: p.worker.id == selectedWorkerId, time: t)
            })
            // chair under the seated worker (seat cushion), its backrest is drawn after the worker
            items.append(IsoItem(key: Iso.depth(seat.x, seat.y - 4)) { c in
                iso.box(&c, x: seat.x - 8, y: seat.y - 4, w: 16, d: 9, h: 5, color: PixelTheme.street, lineWidth: 1.5)
            })
            items.append(IsoItem(key: Iso.depth(seat.x, seat.y + 6)) { c in
                let seated = positions.first(where: { $0.worker.id == p.worker.id }).map { !$0.moving && hypot($0.x - seat.x, $0.y - seat.y) < 3 } ?? false
                guard seated else { return }
                iso.box(&c, x: seat.x - 8, y: seat.y + 3, w: 16, d: 2.5, h: 9, color: PixelTheme.street, z: 3, lineWidth: 1.5)
            })
        }
        for prop in studioFill.props {
            items.append(IsoItem(key: Iso.depth(prop.rect.midX, prop.rect.maxY - 1)) { c in
                WalkAroundRenderer.drawIsoStudioProp(prop, in: &c, iso: iso, time: t, reduceMotion: reduceMotion)
            })
        }
        // bookshelf against the back wall + plant in the corner
        items.append(IsoItem(key: Iso.depth(32, r.minY + 11)) { c in
            iso.box(&c, x: 16, y: r.minY + 1, w: 34, d: 10, h: 36, color: PixelTheme.woodDark)
            let colors = [PixelTheme.coral, PixelTheme.mint, PixelTheme.sky, PixelTheme.gold, PixelTheme.lavender]
            for i in 0..<5 { iso.box(&c, x: 19 + CGFloat(i) * 5.6, y: r.minY + 2, w: 4, d: 8, h: 6, color: colors[i], z: 36, lineWidth: 1) }
        })
        items.append(IsoItem(key: Iso.depth(size.width - 30, r.minY + 20)) { c in
            iso.box(&c, x: size.width - 38, y: r.minY + 8, w: 12, d: 12, h: 9, color: PixelTheme.coral, lineWidth: 1.5)
            iso.box(&c, x: size.width - 40, y: r.minY + 6, w: 16, d: 16, h: 13, color: PixelTheme.plant, z: 9, lineWidth: 1.5)
        })
        let elevRect = WalkAroundRenderer.isoElevatorRect(size: size, hasNextRoom: nextRoomName != nil)
        items.append(IsoItem(key: Iso.depth(elevRect.midX, elevRect.maxY)) { c in
            WalkAroundRenderer.drawIsoElevator(in: &c, iso: iso, size: size, hasNextRoom: nextRoomName != nil, playerPos: playerPos, time: t, reduceMotion: reduceMotion)
        })
        func isSeated(_ pos: WorkerPos) -> Bool {
            guard let seat = seats[pos.worker.id] else { return false }
            return !pos.moving && hypot(pos.x - seat.x, pos.y - seat.y) < 3
        }
        for pos in positions where pos.worker.id != draggingWorkerId {
            let seated = isSeated(pos)
            items.append(IsoItem(key: Iso.depth(pos.x, pos.y, 1)) { c in
                if !reduceMotion, let eff = clickEffect, eff.workerId == pos.worker.id {
                    var f = c
                    f.concatenate(iso.floorAffine)
                    drawClickPulseRing(in: &f, at: pos, effect: eff, time: t)
                }
                var u = iso.upright(c, foot: CGPoint(x: pos.x, y: pos.y), z: seated ? -3 : 0)
                drawWalkingWorker(in: &u, pos: pos, selected: pos.worker.id == selectedWorkerId, time: t, seated: seated)
            })
        }
        items.append(IsoItem(key: Iso.depth(playerPos.x, playerPos.y, 2)) { c in
            var u = iso.upright(c, foot: playerPos)
            WalkAroundRenderer.drawPlayerAvatar(in: &u, at: playerPos, facing: walk.facing, isMoving: walk.isMoving, walkPhase: walk.walkPhase, reduceMotion: reduceMotion)
        })
        for it in items.sorted(by: { $0.key < $1.key }) { it.draw(&ctx) }

        // anybody standing behind a tall prop (elevator, bookshelf, arcade) is redrawn faintly on top so nobody is ever hidden
        func isoScreenRect(_ rect: CGRect, h: CGFloat) -> CGRect {
            let a = iso.project(rect.minX, rect.maxY, 0)
            let b = iso.project(rect.maxX, rect.minY, h)
            return CGRect(x: min(a.x, b.x) - 2, y: min(a.y, b.y) - 2, width: abs(b.x - a.x) + 4, height: abs(b.y - a.y) + 6)
        }
        var occluders: [(key: CGFloat, screen: CGRect)] = [
            (Iso.depth(elevRect.midX, elevRect.maxY), WalkAroundRenderer.isoElevatorScreenRect(iso, size: size, hasNextRoom: nextRoomName != nil)),
            (Iso.depth(32, r.minY + 11), isoScreenRect(CGRect(x: 16, y: r.minY + 1, width: 34, height: 10), h: 36))
        ]
        for prop in studioFill.props {
            switch prop.kind {
            case .bookshelf:
                occluders.append((Iso.depth(prop.rect.midX, prop.rect.maxY - 1), isoScreenRect(prop.rect, h: 30)))
            case .arcadeCabinet:
                occluders.append((Iso.depth(prop.rect.midX, prop.rect.maxY - 1), isoScreenRect(prop.rect, h: 32)))
            default:
                break
            }
        }
        for pos in positions where pos.worker.id != draggingWorkerId && !isSeated(pos) {
            let k = Iso.depth(pos.x, pos.y, 1)
            let f = iso.project(pos.x, pos.y)
            let body = CGRect(x: f.x - 10, y: f.y - 28, width: 20, height: 40)
            if occluders.contains(where: { $0.key > k && $0.screen.intersects(body) }) {
                var g = iso.upright(ctx, foot: CGPoint(x: pos.x, y: pos.y))
                g.opacity = 0.55
                drawWalkingWorker(in: &g, pos: pos, selected: pos.worker.id == selectedWorkerId, time: t)
            }
        }
        let pk = Iso.depth(playerPos.x, playerPos.y, 2)
        let pf = iso.project(playerPos.x, playerPos.y)
        let playerBody = CGRect(x: pf.x - 10, y: pf.y - 28, width: 20, height: 40)
        if occluders.contains(where: { $0.key > pk && $0.screen.intersects(playerBody) }) {
            var g = iso.upright(ctx, foot: playerPos)
            g.opacity = 0.55
            WalkAroundRenderer.drawPlayerAvatar(in: &g, at: playerPos, facing: walk.facing, isMoving: walk.isMoving, walkPhase: walk.walkPhase, reduceMotion: reduceMotion)
        }

        if !reduceMotion, let dust = dustEffect {
            var u = iso.upright(ctx, foot: dust.point)
            drawDustPuff(in: &u, dust: dust, time: t)
        }
        for z in floorPlan.zones {
            WalkAroundRenderer.drawIsoZoneSign(in: &ctx, iso: iso, zone: z, hovered: dragHoverDept == z.department)
        }
        if let dragId = draggingWorkerId, let dragLoc = dragLocation, let dragged = workers.first(where: { $0.id == dragId }) {
            WalkAroundRenderer.drawDraggedWorkerGhost(in: &ctx, worker: dragged, at: dragLoc, targetDepartment: dragHoverDept)
        }
    }

    fileprivate func isoFloorPlanks(in ctx: inout GraphicsContext, rect r: CGRect) {
        ctx.fill(Path(r), with: .color(PixelTheme.wood))
        let plankH: CGFloat = 16, plankW: CGFloat = 44
        var y = r.minY
        var row = 0
        while y < r.maxY {
            let h = min(plankH, r.maxY - y)
            ctx.fill(Path(CGRect(x: r.minX, y: y + h - 1.5, width: r.width, height: 1.5)), with: .color(PixelTheme.woodDark.opacity(0.65)))
            var x = r.minX - ((row % 2 == 0) ? 0 : plankW * 0.5)
            while x < r.maxX {
                if x > r.minX { ctx.fill(Path(CGRect(x: x, y: y, width: 1.5, height: h)), with: .color(PixelTheme.woodDark.opacity(0.55))) }
                x += plankW
            }
            y += plankH
            row += 1
        }
    }

    fileprivate func isoDrawWindows(in ctx: inout GraphicsContext, width: CGFloat, time: TimeInterval) {
        let winOffsets: [CGFloat] = [-76, 20]
        for (wIdx, dx) in winOffsets.enumerated() {
            let frameRect = CGRect(x: width * 0.5 + dx, y: 8, width: 56, height: 30)
            let paneRect = frameRect.insetBy(dx: 3, dy: 3)
            ctx.fill(Path(frameRect), with: .color(PixelTheme.surface))
            ctx.fill(Path(paneRect), with: .color(PixelTheme.worldSky))
            if wIdx == 0 { ctx.fill(Path(CGRect(x: paneRect.minX + 4, y: paneRect.minY + 3, width: 7, height: 7)), with: .color(PixelTheme.gold)) }
            let cloudShift = reduceMotion ? 18 : CGFloat((time * 5 + Double(wIdx) * 14).truncatingRemainder(dividingBy: 34))
            let cx = paneRect.minX + 6 + cloudShift * 0.7
            ctx.fill(Path(CGRect(x: cx, y: paneRect.minY + 12, width: 14, height: 5)), with: .color(PixelTheme.cloud))
            ctx.fill(Path(CGRect(x: paneRect.midX - 1.5, y: paneRect.minY, width: 3, height: paneRect.height)), with: .color(PixelTheme.surface))
            ctx.fill(Path(CGRect(x: paneRect.minX, y: paneRect.midY - 1, width: paneRect.width, height: 2)), with: .color(PixelTheme.surface))
            ctx.stroke(Path(frameRect), with: .color(PixelTheme.border), lineWidth: 2.5)
        }
    }

    fileprivate func drawIsoDesk(in ctx: inout GraphicsContext, iso: Iso, at pt: CGPoint, worker: OfficeWorker, selected: Bool, time: TimeInterval) {
        let accent = PixelBotKind(kindString: worker.cli).accentColor
        iso.box(&ctx, x: pt.x - 24, y: pt.y - 10, w: 48, d: 18, h: 10, color: PixelTheme.woodDark,
                ink: selected ? accent : PixelTheme.border, lineWidth: selected ? 3 : 2, topColor: PixelTheme.wood)
        iso.box(&ctx, x: pt.x - 7, y: pt.y - 4, w: 14, d: 4, h: 1.5, color: PixelTheme.surfaceHover, z: 10, lineWidth: 1)
        iso.box(&ctx, x: pt.x + 14, y: pt.y - 5, w: 5, d: 5, h: 5, color: PixelTheme.coral, z: 10, lineWidth: 1)
        iso.box(&ctx, x: pt.x - 10, y: pt.y - 9, w: 20, d: 3, h: 13, color: PixelTheme.surface, z: 10, lineWidth: 1.5)
        let screenColor: Color = {
            if worker.state == .working { return (!reduceMotion && Int(time * 4) % 2 == 0) ? accent : PixelTheme.gold }
            if worker.state == .waiting { return PixelTheme.crimson }
            return PixelTheme.glass
        }()
        let face = iso.polygon([iso.project(pt.x - 8, pt.y - 6, 22), iso.project(pt.x + 8, pt.y - 6, 22),
                                iso.project(pt.x + 8, pt.y - 6, 13), iso.project(pt.x - 8, pt.y - 6, 13)])
        if worker.state == .working {
            ctx.fill(iso.polygon([iso.project(pt.x - 12, pt.y - 6, 26), iso.project(pt.x + 12, pt.y - 6, 26), iso.project(pt.x + 12, pt.y - 6, 10), iso.project(pt.x - 12, pt.y - 6, 10)]),
                     with: .color(screenColor.opacity((!reduceMotion && Int(time * 4) % 2 == 0) ? 0.30 : 0.18)))
        }
        ctx.fill(face, with: .color(screenColor))
    }
}

private struct OfficeChatBubble: View {
    let message: WorkerChatMessage
    let accent: Color

    var body: some View {
        HStack {
            if message.isUser { Spacer(minLength: 28) }

            ChatText(text: message.text, size: 12.5)
                .foregroundStyle(PixelTheme.textPrimary)
                .textSelection(.enabled)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(message.isUser ? PixelTheme.roomLobby : PixelTheme.surface)
                .overlay(
                    Rectangle()
                        .strokeBorder(message.isUser ? PixelTheme.border : accent, lineWidth: 2)
                )

            if !message.isUser { Spacer(minLength: 28) }
        }
    }
}
