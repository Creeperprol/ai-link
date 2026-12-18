import SwiftUI
import AILinkMacCore

extension LinkMonitor {
    /// Title of the boss task a worker is currently doing, if any.
    func bossTaskTitle(forWorker id: String) -> String? {
        for p in bossProjects where p.status == .working || p.status == .planning || p.status == .reviewing {
            if let t = p.tasks.first(where: { $0.assigneeId == id && ($0.status == .doing || $0.status == .review) }) {
                return t.title
            }
        }
        return nil
    }
}

struct BossOfficeView: View {
    @ObservedObject var monitor: LinkMonitor

    @State private var goal = ""
    @State private var roomId = ""
    @State private var bossId = ""
    @State private var showHireBoss = false
    @State private var hireName = ""
    @State private var hireCli = "agy"
    @State private var hireAccount = "main"
    @State private var hireRoom = ""
    @State private var hireSeed = 0
    @State private var showTeamSheet = false
    @State private var stagedGoal = ""
    @AppStorage("bossChatWidth") private var bossChatWidth: Double = 300

    private var running: (BossProject) -> Bool = { [.planning, .working, .reviewing].contains($0.status) }

    private var selectedBoss: OfficeWorker? {
        guard let id = monitor.selectedOfficeWorkerId else { return nil }
        return monitor.bosses.first(where: { $0.id == id })
    }

    init(monitor: LinkMonitor) { self.monitor = monitor }

    var body: some View {
        Group {
            if let boss = selectedBoss {
                GeometryReader { geo in
                    let maxChat = max(260, round(geo.size.width - 300 - 8))
                    let effectiveChatWidth = round(min(maxChat, max(260, CGFloat(bossChatWidth))))

                    HStack(spacing: 0) {
                        bossScrollBody
                            .frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)

                        PixelVerticalDividerHandle(
                            width: $bossChatWidth,
                            range: 260...maxChat,
                            defaultWidth: 300,
                            dragSign: -1
                        )

                        BossChatDrawer(monitor: monitor, boss: boss)
                            .padding(.vertical, 14)
                            .padding(.trailing, 14)
                            .padding(.leading, 6)
                            .frame(width: effectiveChatWidth)
                            .frame(maxHeight: .infinity)
                    }
                }
            } else {
                bossScrollBody
            }
        }
        .background(PixelTheme.bg)
        .onChange(of: monitor.bosses.map(\.id)) { _, ids in
            if ids.count == 1 { bossId = ids[0] }
            else if !ids.contains(bossId) { bossId = ids.first ?? "" }
        }
        .onAppear {
            if roomId.isEmpty { roomId = monitor.selectedRoomId ?? monitor.officeRooms.first?.id ?? "" }
            if bossId.isEmpty { bossId = monitor.bosses.first?.id ?? "" }
        }
        .sheet(isPresented: $showTeamSheet) {
            BossTeamSheet(
                monitor: monitor,
                goal: stagedGoal,
                bossId: bossId.isEmpty ? nil : bossId,
                roomId: roomId.isEmpty ? nil : roomId
            ) { team in
                monitor.startBossProject(
                    goal: stagedGoal,
                    bossId: bossId.isEmpty ? nil : bossId,
                    roomId: roomId.isEmpty ? nil : roomId,
                    team: team
                )
                Sfx.play(.coin)
                goal = ""
                stagedGoal = ""
            }
        }
    }

    private var bossScrollBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                IsoBossStage(bosses: monitor.bosses) { boss in
                    bossId = boss.id
                }
                BossRoomView(monitor: monitor) { boss in
                    bossId = boss.id
                }
                bossesCard
                goalCard
                if monitor.bossProjects.isEmpty {
                    Text("No projects yet. Hire a boss in any room (HIRE → Boss), then give a goal.")
                        .font(PixelTheme.mono(11, weight: .regular))
                        .foregroundStyle(PixelTheme.textMuted)
                }
                ForEach(monitor.bossProjects) { p in
                    BossProjectCard(monitor: monitor, project: p)
                }
            }
            .padding(14)
        }
    }

    private var hireAccounts: [String] {
        var list = ["main"]
        for a in monitor.accounts where a.cli.lowercased() == hireCli.lowercased() && !list.contains(a.account) {
            list.append(a.account)
        }
        return list
    }

    private func refreshHireName() {
        hireName = Parsers.suggestWorkerName(cli: hireCli, existing: monitor.officeWorkers.map(\.name), seed: hireSeed)
    }

    private func chip(_ text: String, selected: Bool, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(PixelTheme.mono(10, weight: .bold))
                .foregroundStyle(PixelTheme.textPrimary)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(selected ? color : PixelTheme.bg)
                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: selected ? 2 : 1.5))
        }
        .buttonStyle(.plain)
    }

    private var bossesCard: some View {
        IsoCard(borderColor: PixelTheme.border, padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("BOSSES")
                        .font(PixelTheme.mono(11, weight: .bold)).tracking(0.5)
                        .foregroundStyle(PixelTheme.textPrimary)
                    Spacer()
                    PixelButton(showHireBoss ? "CLOSE" : "HIRE BOSS", icon: showHireBoss ? nil : .plus, tone: .accent(PixelTheme.gold)) {
                        if !showHireBoss {
                            hireSeed = 0
                            refreshHireName()
                            hireRoom = roomId.isEmpty ? (monitor.officeRooms.first?.id ?? "") : roomId
                            if !hireAccounts.contains(hireAccount) { hireAccount = "main" }
                        }
                        showHireBoss.toggle()
                    }
                }
                if monitor.bosses.isEmpty {
                    Text("Empty desk. Hire a boss below, or make an existing worker the boss.")
                        .font(PixelTheme.mono(10, weight: .regular))
                        .foregroundStyle(PixelTheme.textMuted)
                }
                HStack(spacing: 10) {
                    ForEach(monitor.bosses) { b in
                        let bot = PixelBotKind(kindString: b.cli)
                        let sel = bossId == b.id
                        HStack(spacing: 4) {
                            Button { bossId = b.id } label: {
                                HStack(spacing: 6) {
                                    PixelSpriteView(kind: bot, state: PixelBotState(b.state), pixelSize: 2)
                                    Text(b.name)
                                        .font(PixelTheme.mono(11, weight: .bold))
                                        .foregroundStyle(PixelTheme.textPrimary)
                                    PixelBadge(b.cli, color: bot.accentColor)
                                }
                            }
                            .buttonStyle(.plain)
                            Button {
                                monitor.makeBoss(b.id, false)
                                if bossId == b.id { bossId = "" }
                            } label: {
                                Text("×")
                                    .font(PixelTheme.mono(12, weight: .bold))
                                    .foregroundStyle(PixelTheme.textPrimary)
                            }
                            .buttonStyle(.plain)
                            .help("Demote to worker")
                        }
                        .padding(6)
                        .background(sel ? PixelTheme.gold.opacity(0.45) : PixelTheme.bg)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: sel ? 2 : 1.5))
                    }
                    Spacer(minLength: 0)
                }

                if showHireBoss {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            TextField("Boss name", text: $hireName)
                                .textFieldStyle(.plain)
                                .font(PixelTheme.mono(11, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                                .padding(.horizontal, 8).padding(.vertical, 6)
                                .background(PixelTheme.bg)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                            Button {
                                hireSeed += 1
                                refreshHireName()
                            } label: {
                                Text("🎲").padding(.horizontal, 6).padding(.vertical, 4)
                                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                            }
                            .buttonStyle(.plain)
                        }
                        HStack(spacing: 6) {
                            Text("CLI").font(PixelTheme.mono(10, weight: .bold)).foregroundStyle(PixelTheme.textMuted)
                            ForEach(["agy", "codex", "claude"], id: \.self) { c in
                                chip(c.uppercased(), selected: hireCli == c, color: PixelBotKind(kindString: c).accentColor) {
                                    hireCli = c
                                    refreshHireName()
                                    if !hireAccounts.contains(hireAccount) { hireAccount = "main" }
                                }
                            }
                        }
                        HStack(spacing: 6) {
                            Text("ACCOUNT").font(PixelTheme.mono(10, weight: .bold)).foregroundStyle(PixelTheme.textMuted)
                            ForEach(hireAccounts, id: \.self) { acct in
                                chip(acct, selected: hireAccount == acct, color: PixelTheme.roomHR) { hireAccount = acct }
                            }
                        }
                        HStack(spacing: 6) {
                            Text("ROOM").font(PixelTheme.mono(10, weight: .bold)).foregroundStyle(PixelTheme.textMuted)
                            ForEach(monitor.officeRooms) { room in
                                chip(room.name, selected: hireRoom == room.id, color: PixelTheme.roomProject) { hireRoom = room.id }
                            }
                            Spacer(minLength: 0)
                            PixelButton("HIRE", icon: .plus, tone: .accent(PixelTheme.mint)) {
                                let n = hireName.trimmingCharacters(in: .whitespaces)
                                monitor.hireBoss(
                                    name: n.isEmpty ? Parsers.suggestWorkerName(cli: hireCli, existing: monitor.officeWorkers.map(\.name), seed: hireSeed) : n,
                                    cli: hireCli,
                                    account: hireAccount,
                                    roomId: hireRoom.isEmpty ? nil : hireRoom
                                )
                                Sfx.play(.coin)
                                showHireBoss = false
                            }
                        }
                    }
                    .padding(8)
                    .background(PixelTheme.bg)
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                }

                let candidates = monitor.officeWorkers.filter { !$0.isBoss }
                if !candidates.isEmpty {
                    Text("MAKE BOSS")
                        .font(PixelTheme.mono(10, weight: .bold))
                        .foregroundStyle(PixelTheme.textMuted)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(candidates) { w in
                                HStack(spacing: 4) {
                                    PixelSpriteView(kind: PixelBotKind(kindString: w.cli), state: PixelBotState(w.state), pixelSize: 1)
                                    Text(w.name)
                                        .font(PixelTheme.mono(10, weight: .bold))
                                        .foregroundStyle(PixelTheme.textPrimary)
                                    PixelButton("👔", tone: .accent(PixelTheme.gold)) {
                                        monitor.makeBoss(w.id, true)
                                    }
                                }
                                .padding(4)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                            }
                        }
                    }
                }
            }
        }
    }

    private var goalCard: some View {
        IsoCard(borderColor: PixelTheme.border, padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text("GIVE THE BOSS A GOAL")
                    .font(PixelTheme.mono(11, weight: .bold)).tracking(0.5)
                    .foregroundStyle(PixelTheme.textPrimary)
                TextField("e.g. Build a landing page with a signup form", text: $goal, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...4)
                    .font(PixelTheme.mono(12, weight: .regular))
                    .foregroundStyle(PixelTheme.textPrimary)
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .background(PixelTheme.bg)
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                HStack(spacing: 6) {
                    Text("ROOM")
                        .font(PixelTheme.mono(10, weight: .bold))
                        .foregroundStyle(PixelTheme.textMuted)
                    ForEach(monitor.officeRooms) { room in
                        let sel = roomId == room.id
                        Button { roomId = room.id } label: {
                            Text(room.name)
                                .font(PixelTheme.mono(10, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(sel ? PixelTheme.roomProject : PixelTheme.bg)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: sel ? 2 : 1.5))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 0)
                    if monitor.bosses.isEmpty {
                        Text("Hire a boss first")
                            .font(PixelTheme.mono(10, weight: .bold))
                            .foregroundStyle(PixelTheme.crimson)
                    }
                    PixelButton("GIVE GOAL", icon: .plus, tone: .accent(PixelTheme.gold)) {
                        let g = goal.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !g.isEmpty else { return }
                        stagedGoal = g
                        showTeamSheet = true
                    }
                    .disabled(monitor.bosses.isEmpty)
                    .opacity(monitor.bosses.isEmpty ? 0.45 : 1)
                }
            }
        }
    }
}

private struct BossProjectCard: View {
    @ObservedObject var monitor: LinkMonitor
    let project: BossProject
    @State private var showLog = false

    private var isRunning: Bool {
        [.planning, .working, .reviewing].contains(project.status)
    }

    private var statusColor: Color {
        switch project.status {
        case .planning: return PixelTheme.lavender
        case .working: return PixelTheme.gold
        case .reviewing: return PixelTheme.sky
        case .done: return PixelTheme.mint
        case .failed: return PixelTheme.crimson
        }
    }

    var body: some View {
        IsoCard(borderColor: PixelTheme.border, padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(project.goal)
                        .font(PixelTheme.mono(12, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    PixelBadge(project.status.rawValue.uppercased(), color: statusColor)
                    if isRunning {
                        PixelButton("CANCEL", tone: .danger) {
                            Sfx.play(.error)
                            monitor.cancelBossProject(project.id)
                        }
                    }
                }
                let usedCount = Set(project.tasks.compactMap(\.assigneeId)).count
                let pickedNames = project.team.workerIds.compactMap { wid in
                    monitor.officeWorkers.first(where: { $0.id == wid })?.name
                }
                let pickedText = pickedNames.isEmpty ? "auto" : pickedNames.joined(separator: ", ")
                Text("team \(usedCount)/\(project.team.maxWorkers) · picked: \(pickedText)")
                    .font(PixelTheme.mono(9, weight: .bold))
                    .foregroundStyle(PixelTheme.textMuted)
                if !project.brief.isEmpty {
                    Text(project.brief)
                        .font(PixelTheme.mono(10, weight: .regular))
                        .foregroundStyle(PixelTheme.textMuted)
                }
                if !project.tasks.isEmpty {
                    HStack(alignment: .top, spacing: 6) {
                        column("TO DO", [.todo])
                        column("DOING", [.doing])
                        column("REVIEW", [.review])
                        column("DONE", [.done, .failed])
                    }
                }
                if isRunning {
                    BossWatchView(monitor: monitor, project: project)
                }
                if !project.report.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("REPORT")
                            .font(PixelTheme.mono(10, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                        Text(project.report)
                            .font(PixelTheme.mono(11, weight: .regular))
                            .foregroundStyle(PixelTheme.textPrimary)
                            .textSelection(.enabled)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(PixelTheme.mint.opacity(0.25))
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                }
                if !project.log.isEmpty {
                    Button { showLog.toggle() } label: {
                        Text((showLog ? "▾ LOG" : "▸ LOG") + " (\(project.log.count))")
                            .font(PixelTheme.mono(10, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                    }
                    .buttonStyle(.plain)
                    if showLog || isRunning {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array((showLog ? project.log : Array(project.log.suffix(3))).enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(PixelTheme.mono(10, weight: .regular))
                                    .foregroundStyle(PixelTheme.textMuted)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
            }
        }
        .onChange(of: project.status) { _, next in
            if next == .done { Sfx.play(.done) }
            else if next == .failed { Sfx.play(.error) }
        }
    }

    private func column(_ title: String, _ statuses: [BossTaskStatus]) -> some View {
        let items = project.tasks.filter { statuses.contains($0.status) }
        return VStack(alignment: .leading, spacing: 4) {
            Text("\(title) \(items.count)")
                .font(PixelTheme.mono(9, weight: .bold)).tracking(0.5)
                .foregroundStyle(PixelTheme.textPrimary)
                .padding(.horizontal, 4).padding(.vertical, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(PixelTheme.roomHR)
                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
            ForEach(items) { t in taskCard(t) }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func taskCard(_ t: BossTask) -> some View {
        let worker = monitor.officeWorkers.first(where: { $0.id == t.assigneeId })
        let failed = t.status == .failed
        return VStack(alignment: .leading, spacing: 3) {
            Text(t.title)
                .font(PixelTheme.mono(10, weight: .bold))
                .foregroundStyle(PixelTheme.textPrimary)
                .lineLimit(3)
            HStack(spacing: 4) {
                if let w = worker {
                    PixelSpriteView(kind: PixelBotKind(kindString: w.cli), state: PixelBotState(w.state), pixelSize: 1)
                    Text(w.name)
                        .font(PixelTheme.mono(9, weight: .regular))
                        .foregroundStyle(PixelTheme.textMuted)
                        .lineLimit(1)
                }
                if !t.dept.isEmpty { PixelBadge(t.dept, color: PixelTheme.lavender) }
            }
            if failed && !t.reviewNote.isEmpty {
                Text(t.reviewNote)
                    .font(PixelTheme.mono(9, weight: .regular))
                    .foregroundStyle(PixelTheme.textPrimary)
                    .lineLimit(3)
            }
        }
        .padding(5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(failed ? PixelTheme.crimson.opacity(0.35) : PixelTheme.surface)
        .overlay(Rectangle().strokeBorder(failed ? PixelTheme.crimson : PixelTheme.border, lineWidth: 1.5))
    }
}
