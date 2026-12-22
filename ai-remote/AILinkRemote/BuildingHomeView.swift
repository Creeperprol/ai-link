import SwiftUI

enum BuildingPlace: Hashable {
    case boss
    case meeting
    case studio(String)
    case lobby
    case hr
}

struct BuildingHomeView: View {
    @ObservedObject var client: AILinkClient
    @Binding var path: [BuildingPlace]
    @Binding var showSettings: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedPlace: BuildingPlace = .lobby
    @State private var doorClosed = false
    @State private var riding = false
    @State private var rideFromFloor = 1
    @State private var rideToFloor = 1
    @State private var showElevatorSheet = false
    @State private var showTeamSheet = false
    @State private var renameSessionTarget: String? = nil
    @State private var renameSessionDraft = ""
    @AppStorage(ViewStyle.key) private var viewStyle: String = ViewStyle.iso
    private var isoOn: Bool { ViewStyle.isIso(viewStyle) }

    private var studios: [OfficeStudio] { client.studios }
    private var tmuxStudios: [StudioGroup] { client.tmuxStudios }
    private var rooms: [RoomSummary] { client.status?.rooms ?? [] }
    private var peers: [PeerInfo] { client.status?.peers ?? [] }
    private var tasks: [TaskInfo] { client.status?.tasks ?? [] }
    private var accounts: [UsageAccount] { client.status?.usage?.accounts ?? [] }

    private var waitingPeers: [PeerInfo] {
        peers.filter { $0.state == "waiting" }
    }

    private var waitingFloorNumbers: Set<Int> {
        var result = Set<Int>()
        for (index, studio) in studios.enumerated() where studio.workers.contains(where: { $0.state == "waiting" }) {
            result.insert(index + 2)
        }
        if !waitingPeers.isEmpty { result.insert(1) }
        return result
    }

    private func floorNumber(for place: BuildingPlace) -> Int {
        switch place {
        case .boss: return studios.count + 3
        case .meeting, .studio("__server__"): return studios.count + 2
        case .studio(let id):
            guard id.hasPrefix("office:") else { return 1 }
            let target = String(id.dropFirst("office:".count))
            return (studios.firstIndex(where: { $0.id == target }) ?? 0) + 2
        case .lobby, .hr: return 1
        }
    }

    private func ride(to place: BuildingPlace) {
        let destinationFloor = floorNumber(for: place)
        guard !reduceMotion, destinationFloor != floorNumber(for: selectedPlace) else {
            selectedPlace = place
            path.append(place)
            return
        }
        rideFromFloor = floorNumber(for: selectedPlace)
        rideToFloor = destinationFloor
        SoundFX.play(.whoosh)
        withAnimation(.easeIn(duration: 0.18)) { doorClosed = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            selectedPlace = place
            riding = true
            DispatchQueue.main.asyncAfter(deadline: .now() + min(0.8, 0.16 + Double(abs(destinationFloor - rideFromFloor)) * 0.08)) {
                riding = false
                SoundFX.play(.door)
                path.append(place)
                withAnimation(.easeOut(duration: 0.2)) { doorClosed = false }
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                skyAndRoofStrip

                HStack(alignment: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        floorBoss
                        inkDivider
                        floorMeetingServer
                        if studios.count < 3 {
                            inkDivider
                            AddStudioBuildingCell(client: client, fullWidth: true)
                                .frame(height: 42)
                        }
                        ForEach(Array(studios.enumerated().reversed()), id: \.element.id) { index, studio in
                            inkDivider
                            StudioBuildingCell(studio: studio, floor: index + 2, reduceMotion: reduceMotion) {
                                ride(to: .studio("office:\(studio.id)"))
                            }
                            .frame(height: 88)
                        }
                        tmuxSessionRows
                        inkDivider
                        floorOneLobbyAndHR
                        inkDivider
                        groundEntrance
                    }
                    .background(isoOn ? Color.clear : PixelTheme.bg)
                    .overlay(Rectangle().strokeBorder(isoOn ? Color.clear : PixelTheme.border, lineWidth: 2))
                    .isoBlock(isoOn, depth: 14)
                    .frame(maxWidth: .infinity)
                    Button {
                        showElevatorSheet = true
                    } label: {
                        ElevatorShaftColumn(
                            floors: (0...studios.count + 2).reversed().map { $0 + 1 },
                            waitingFloors: waitingFloorNumbers,
                            selectedFloor: floorNumber(for: selectedPlace),
                            fromFloor: rideFromFloor,
                            toFloor: rideToFloor,
                            riding: riding,
                            reduceMotion: reduceMotion
                        )
                    }
                    .buttonStyle(.plain)
                    .isoBlock(isoOn, depth: 10, base: PixelTheme.roomRoof)
                    .frame(width: isoOn ? 34 : 24)
                    .accessibilityLabel("Elevator floor picker")
                }
                .padding(.horizontal, 10)
                .overlay {
                    if doorClosed {
                        ElevatorDoorOverlay(reduceMotion: reduceMotion)
                            .transition(.opacity)
                    }
                }

                streetStrip

                statusFooter
            }
            .padding(.bottom, 24)
        }
        .background(
            VStack(spacing: 0) {
                PixelTheme.worldSky.frame(height: 220)
                PixelTheme.bg
            }
            .ignoresSafeArea()
        )
        .refreshable {
            await client.fetchStatus()
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            syncElevatorRouter()
            Bgm.sync()
        }
        .onChange(of: path) { _, newPath in
            if let place = newPath.last { selectedPlace = place }
            syncElevatorRouter()
        }
        .sheet(isPresented: $showElevatorSheet) {
            PhoneElevatorSheet(
                client: client,
                currentPlace: path.last ?? selectedPlace
            ) { target in
                showElevatorSheet = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    ride(to: target)
                }
            }
        }
        .sheet(isPresented: $showTeamSheet) { TeamSheet(client: client) }
    }

    private func syncElevatorRouter() {
        let router = PhoneElevatorRouter.shared
        router.client = client
        router.currentPlace = path.last ?? selectedPlace
        router.onJump = { target in
            selectedPlace = target
            path = [target]
        }
    }

    @ViewBuilder private var inkDivider: some View {
        if isoOn {
            // floor slab edge between two stacked iso floors
            Rectangle()
                .fill(PixelTheme.woodDark)
                .frame(height: 6)
                .overlay(alignment: .top) { Rectangle().fill(PixelTheme.border).frame(height: 2) }
                .overlay(alignment: .bottom) { Rectangle().fill(PixelTheme.border).frame(height: 2) }
        } else {
            Rectangle()
                .fill(PixelTheme.border)
                .frame(height: 2)
        }
    }

    private var floorBoss: some View {
        Button { ride(to: .boss) } label: {
            HStack(spacing: 10) {
                PixelSpriteView(kind: .other, state: .working, pixelSize: 2)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        DoorSignBadge(text: "BOSS")
                        PixelBadge("TOP FLOOR", color: PixelTheme.gold, filled: true)
                        Spacer(minLength: 2)
                        Text("OPEN →").font(PixelTheme.mono(9, weight: .bold)).foregroundStyle(PixelTheme.textPrimary)
                    }
                    Text(client.status?.boss?.first?.goal ?? "Send a goal to the Boss Office")
                        .font(PixelTheme.mono(10, weight: .bold)).foregroundStyle(PixelTheme.textPrimary).lineLimit(1)
                    Text("\(client.status?.boss?.count ?? 0) PROJECTS · FULL AUTO")
                        .font(PixelTheme.mono(8, weight: .medium)).foregroundStyle(PixelTheme.textMuted)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 78, alignment: .leading)
            .background(IsoOrFlatFill(color: PixelTheme.roomRoof.opacity(0.8)))
            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Sky & Roof

    private var skyAndRoofStrip: some View {
        VStack(spacing: 0) {
            SkyCloudStrip(reduceMotion: reduceMotion)
                .frame(height: 44)

            ZStack(alignment: .bottom) {
                // Roof pediment
                HStack(spacing: 8) {
                    DoorSignBadge(text: "ROOF")

                    HStack(spacing: 5) {
                        Rectangle()
                            .fill(client.isConnected ? PixelTheme.mint : PixelTheme.crimson)
                            .frame(width: 7, height: 7)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                        Text(roofStatusLabel)
                            .font(PixelTheme.mono(9, weight: .bold))
                            .tracking(0.4)
                            .foregroundStyle(PixelTheme.textPrimary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    if client.machines.count > 1 {
                        Menu {
                            Section("OFFICE LOCATION") {
                                ForEach(client.machines) { m in
                                    Button {
                                        client.selectMachine(m.mid)
                                    } label: {
                                        Label(
                                            "\(m.machine) (\(m.peerCount))",
                                            systemImage: m.online ? "circle.fill" : "circle"
                                        )
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Rectangle()
                                    .fill(client.machines.first(where: { $0.mid == client.selectedMid })?.online == false ? PixelTheme.textMuted : PixelTheme.mint)
                                    .frame(width: 6, height: 6)
                                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                                Text("MAC · \(client.selectedMachineName)")
                                    .font(PixelTheme.mono(8, weight: .bold))
                                    .foregroundStyle(PixelTheme.textPrimary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .background(PixelTheme.surface)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                        }
                    }

                    ViewStyleToggle()

                    Button { showTeamSheet = true } label: {
                        Text("TEAM").font(PixelTheme.mono(8, weight: .bold)).foregroundStyle(PixelTheme.textPrimary)
                            .padding(.horizontal, 6).padding(.vertical, 4).background(PixelTheme.surface).overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                    }.buttonStyle(.plain)

                    Button {
                        showSettings = true
                    } label: {
                        HStack(spacing: 4) {
                            PixelIcon(kind: .gear, color: PixelTheme.textPrimary, pixelSize: 1.5)
                            Text("SET")
                                .font(PixelTheme.mono(8, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(PixelTheme.surface)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Settings")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(minHeight: 40)
                .background(PixelTheme.roomRoof)
                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                .padding(.horizontal, 10)

                // Stepped roof cap & blinking antenna
                VStack(spacing: 0) {
                    HStack {
                        Spacer()
                        VStack(spacing: 0) {
                            RoofAntennaLed(isOnline: client.isConnected, reduceMotion: reduceMotion)
                            Rectangle()
                                .fill(PixelTheme.border)
                                .frame(width: 2, height: 12)
                        }
                        .padding(.trailing, 32)
                    }
                    Rectangle()
                        .fill(PixelTheme.border)
                        .frame(height: 4)
                        .padding(.horizontal, 6)
                }
                .offset(y: -38)
            }
            .padding(.top, 10)
        }
    }

    private var roofStatusLabel: String {
        if client.isMockMode { return "MOCK · \(client.status?.machine ?? "MAC")" }
        if client.isConnected { return client.status?.machine ?? "LINK ON" }
        return "OFFLINE"
    }

    // MARK: - Floor 3: MEETING | SERVER

    private var floorMeetingServer: some View {
        let activeRooms = rooms.filter { $0.status != "done" }
        let latest = activeRooms.first ?? rooms.first
        let memberColors: [(Color, Bool)] = (latest?.members ?? []).map { m in
            (PixelTheme.cliColor(m.cli), latest?.status == "running" && latest?.speaking == m.name)
        }

        return HStack(spacing: 0) {
          Button { ride(to: .meeting) } label: {
            ZStack(alignment: .topLeading) {
                IsoOrFlatFill(color: PixelTheme.roomMeeting)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        DoorSignBadge(text: "\(studios.count + 2)F · MEETING", compact: true)
                        if !activeRooms.isEmpty {
                            PixelBadge("\(activeRooms.count) LIVE", color: PixelTheme.gold, filled: true)
                        } else if !rooms.isEmpty {
                            PixelBadge("\(rooms.count) ROOM\(rooms.count == 1 ? "" : "S")", color: PixelTheme.surface)
                        }
                        Spacer(minLength: 4)
                        Text("OPEN →")
                            .font(PixelTheme.mono(9, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                    }

                    if let latest {
                        Text(latest.topic.isEmpty ? latest.id : latest.topic)
                            .font(PixelTheme.mono(11, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                            .lineLimit(1)
                    } else {
                        Text("Tap to start a multi-agent meeting room")
                            .font(PixelTheme.mono(10, weight: .regular))
                            .foregroundStyle(PixelTheme.textPrimary.opacity(0.8))
                            .lineLimit(1)
                    }

                    HStack(alignment: .bottom, spacing: 10) {
                        Canvas { ctx, size in
                            drawMeetingProps(in: &ctx, size: size)
                        }
                        .frame(width: 96, height: 22)

                        if let latest, !latest.members.isEmpty {
                            HStack(spacing: 6) {
                                ForEach(latest.members.prefix(5)) { m in
                                    let isSpeaking = latest.status == "running" && latest.speaking == m.name
                                    PixelSpriteView(
                                        kind: PixelBotKind(kindString: m.cli),
                                        state: isSpeaking ? .working : .idle,
                                        pixelSize: 1.5
                                    )
                                }
                                if memberColors.count > 5 {
                                    Text("+\(memberColors.count - 5)")
                                        .font(PixelTheme.mono(8, weight: .bold))
                                        .foregroundStyle(PixelTheme.textPrimary)
                                }
                            }
                        }
                        Spacer()
                    }
                }
                .padding(10)
                .padding(.bottom, 4)

                floorBaseboard
            }
            .frame(minHeight: 96)
        }
        .buttonStyle(PixelRowPressStyle(flashColor: PixelTheme.coral))
          Rectangle().fill(PixelTheme.border).frame(width: 2)
          Button { ride(to: .studio("__server__")) } label: {
            ZStack(alignment: .topLeading) {
                IsoOrFlatFill(color: PixelTheme.roomHR.opacity(0.8))
                VStack(alignment: .leading, spacing: 8) {
                    DoorSignBadge(text: "SERVER", compact: true)
                    HStack(spacing: 3) {
                        ForEach(0..<3, id: \.self) { i in
                            Rectangle().fill([PixelTheme.mint, PixelTheme.gold, PixelTheme.sky][i]).frame(width: 7, height: 7)
                        }
                    }
                    Text("SYSTEMS").font(PixelTheme.mono(8, weight: .bold)).foregroundStyle(PixelTheme.textMuted)
                }.padding(7)
                floorBaseboard
            }
            .frame(maxWidth: .infinity, minHeight: 96)
          }.buttonStyle(PixelRowPressStyle(flashColor: PixelTheme.roomHR))
        }
        .frame(minHeight: 96)
    }

    // MARK: - Floor 2: Mac office rooms

    private var floorTwoStudios: some View {
        VStack(spacing: 0) {
            // Subtle floor strip label
            HStack(spacing: 6) {
                Text("2F · STUDIOS")
                    .font(PixelTheme.mono(9, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(PixelTheme.textPrimary)
                PixelBadge("\(studios.reduce(0) { $0 + $1.workers.count }) WORKERS", color: PixelTheme.roomProject)
                if !waitingPeers.isEmpty {
                    PixelBadge("!\(waitingPeers.count) NEED YOU", color: PixelTheme.crimson, filled: true)
                }
                Spacer()
                Text("\(studios.count) ROOM\(studios.count == 1 ? "" : "S")")
                    .font(PixelTheme.mono(8, weight: .bold))
                    .foregroundStyle(PixelTheme.textMuted)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(PixelTheme.bg)
            .overlay(alignment: .bottom) {
                Rectangle().fill(PixelTheme.border).frame(height: 1.5)
            }

            let items: [StudioCellItem] = studios.map { .studio($0) } + [.addNew]
            let rows = items.chunked(into: 2)
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { rIdx, row in
                    if rIdx > 0 { Rectangle().fill(PixelTheme.border).frame(height: 2) }
                    HStack(spacing: 0) {
                        ForEach(Array(row.enumerated()), id: \.element.id) { cIdx, item in
                            if cIdx > 0 { Rectangle().fill(PixelTheme.border).frame(width: 2) }
                            switch item {
                            case .studio(let studio):
                                StudioBuildingCell(studio: studio, floor: (studios.firstIndex(where: { $0.id == studio.id }) ?? 0) + 2, reduceMotion: reduceMotion, action: { path.append(.studio("office:\(studio.id)")) })
                            case .addNew:
                                AddStudioBuildingCell(client: client)
                            }
                        }
                        if row.count == 1 {
                            Rectangle().fill(PixelTheme.border).frame(width: 2)
                            Color.clear.frame(maxWidth: .infinity)
                        }
                    }
                    .frame(minHeight: 118)
                }
            }
        }
    }

    private var emptyStudiosFloor: some View {
        ZStack(alignment: .bottom) {
            PixelTheme.roomProject.opacity(0.45)

            VStack(spacing: 8) {
                PixelSpriteView(kind: .claude, state: .idle, pixelSize: 2.5)
                Text(client.isConnected ? "NO TMUX SESSIONS YET" : "CONNECT TO SEE SESSIONS")
                    .font(PixelTheme.mono(10, weight: .bold))
                    .foregroundStyle(PixelTheme.textPrimary)
                if client.isConnected {
                    NewSessionMenu(client: client) {
                        HStack(spacing: 5) {
                            PixelIcon(kind: .plus, color: PixelTheme.textPrimary, pixelSize: 1.5)
                            Text("NEW SESSION")
                                .font(PixelTheme.mono(10, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(PixelTheme.mint)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                    }
                } else {
                    PixelButton("SETTINGS", icon: .gear, tone: .accent(PixelTheme.roomHR)) {
                        showSettings = true
                    }
                }
            }
            .padding(16)
            .padding(.bottom, 6)

            floorBaseboard
        }
        .frame(minHeight: 120)
    }

    // MARK: - Floor 1: LOBBY | HR

    @ViewBuilder
    private var tmuxSessionRows: some View {
        ForEach(tmuxStudios) { group in
            inkDivider
            tmuxSessionCell(group)
        }
    }

    private func tmuxSessionCell(_ group: StudioGroup) -> some View {
        let label = group.title.replacingOccurrences(of: "TMUX · ", with: "")
        let sub = "\(group.peers.count) pane\(group.peers.count == 1 ? "" : "s") · \(group.subtitle)"
        let badge = group.hasWaiting ? "NEED YOU" : (group.workingCount > 0 ? "\(group.workingCount) RUN" : "TMUX")
        let color: Color = group.hasWaiting ? PixelTheme.crimson : (group.workingCount > 0 ? PixelTheme.gold : PixelTheme.sky)
        let dots = group.peers.prefix(6).map { PixelTheme.cliColor($0.cli) }
        return Button {
            ride(to: .studio(group.id))
        } label: {
            BuildingFloorCell(
                doorSign: label,
                subtitle: sub,
                badgeText: badge,
                badgeColor: color,
                wallColor: PixelTheme.roomServer.opacity(0.6),
                dots: dots,
                propKind: .lobby
            )
        }
        .buttonStyle(PixelRowPressStyle(flashColor: PixelTheme.sky))
        .frame(height: 82)
        .contextMenu {
            Button("Rename Session") {
                renameSessionTarget = label
                renameSessionDraft = label
            }
        }
        .alert(
            "Rename tmux session",
            isPresented: Binding(
                get: { renameSessionTarget != nil },
                set: { if !$0 { renameSessionTarget = nil } }
            )
        ) {
            TextField("New session name", text: $renameSessionDraft)
            Button("Rename") {
                let old = renameSessionTarget ?? ""
                let next = renameSessionDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                renameSessionTarget = nil
                guard !old.isEmpty, !next.isEmpty, next != old else { return }
                Task { await client.teamAction(action: "rename-session", args: TeamActionArgs(name: next, session: old)) }
            }
            Button("Cancel", role: .cancel) { renameSessionTarget = nil }
        } message: {
            Text("Use letters, numbers, dots, underscores, or hyphens.")
        }
    }

    private var floorOneLobbyAndHR: some View {
        let runningTasks = tasks.filter { $0.status == "running" }.count
        let taskDots = tasks.prefix(6).map { t -> Color in
            switch t.status {
            case "done": return PixelTheme.mint
            case "running": return PixelTheme.gold
            default: return PixelTheme.crimson
            }
        }
        let accountDots = accounts.prefix(6).map { PixelTheme.cliColor($0.cli) }

        return HStack(spacing: 0) {
            // LOBBY (Tasks)
            Button {
                ride(to: .lobby)
            } label: {
                BuildingFloorCell(
                    doorSign: "LOBBY",
                    subtitle: tasks.isEmpty ? "TASKS" : "\(tasks.count) TASK\(tasks.count == 1 ? "" : "S")",
                    badgeText: runningTasks > 0 ? "\(runningTasks) RUN" : nil,
                    badgeColor: PixelTheme.gold,
                    wallColor: PixelTheme.roomLobby,
                    dots: taskDots,
                    propKind: .lobby
                )
            }
            .buttonStyle(PixelRowPressStyle(flashColor: PixelTheme.sky))

            Rectangle().fill(PixelTheme.border).frame(width: 2)

            // HR (Usage & Accounts)
            Button {
                ride(to: .hr)
            } label: {
                BuildingFloorCell(
                    doorSign: "HR",
                    subtitle: accounts.isEmpty ? "USAGE" : "\(accounts.count) ACCT\(accounts.count == 1 ? "" : "S")",
                    badgeText: nil,
                    badgeColor: PixelTheme.mint,
                    wallColor: PixelTheme.roomHR,
                    dots: accountDots,
                    propKind: .hr
                )
            }
            .buttonStyle(PixelRowPressStyle(flashColor: PixelTheme.gold))
        }
        .frame(minHeight: 102)
    }

    // MARK: - Ground Entrance & Street

    private var groundEntrance: some View {
        Group {
          ZStack {
            PixelTheme.bg

            VStack(spacing: 2) {
              Text("LINKOFFICE · HQ")
                .font(PixelTheme.mono(8, weight: .heavy)).foregroundStyle(PixelTheme.textPrimary)
                .frame(maxWidth: .infinity).padding(.vertical, 3).background(PixelTheme.coral)
                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
              HStack(spacing: 12) {
                PixelBuildingShrub()

                HStack(spacing: 2) {
                    Rectangle()
                        .fill(PixelTheme.glass)
                        .frame(width: 20, height: 28)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                        .overlay(alignment: .trailing) {
                            Rectangle().fill(PixelTheme.border).frame(width: 2, height: 6).padding(.trailing, 3)
                        }
                    Rectangle()
                        .fill(PixelTheme.glass)
                        .frame(width: 20, height: 28)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                        .overlay(alignment: .leading) {
                            Rectangle().fill(PixelTheme.border).frame(width: 2, height: 6).padding(.leading, 3)
                        }
                }
                .padding(.top, 8)

                PixelBuildingShrub()
              }
            }
          }
        }
        .frame(height: 46)
    }

    private var streetStrip: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(PixelTheme.bg)
                .frame(height: 6)
                .overlay(alignment: .top) { Rectangle().fill(PixelTheme.border).frame(height: 2) }
                .overlay(alignment: .bottom) { Rectangle().fill(PixelTheme.border).frame(height: 1) }

            Canvas { ctx, size in
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(PixelTheme.street))
                let dashW: CGFloat = 18
                let step: CGFloat = 32
                let y = round((size.height - 3) * 0.5)
                var x: CGFloat = 8
                while x < size.width {
                    let w = min(dashW, size.width - x)
                    if w > 2 {
                        ctx.fill(Path(CGRect(x: round(x), y: y, width: round(w), height: 3)), with: .color(PixelTheme.cloud))
                    }
                    x += step
                }
            }
            .frame(height: 18)
        }
    }

    // MARK: - Quick Footer below street

    private var statusFooter: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let firstWaiting = waitingPeers.first,
               let targetStudio = tmuxStudios.first(where: { $0.peers.contains(where: { $0.id == firstWaiting.id }) }) {
                Button {
                    path.append(.studio(targetStudio.id))
                } label: {
                    PixelCard(borderColor: PixelTheme.crimson, backgroundColor: PixelTheme.surface, padding: 10) {
                        HStack(spacing: 8) {
                            PixelSpriteView(kind: PixelBotKind(kindString: firstWaiting.cli), state: .waiting, pixelSize: 2)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(waitingPeers.count) SESSION\(waitingPeers.count == 1 ? "" : "S") NEED YOU")
                                    .font(PixelTheme.mono(10, weight: .heavy))
                                    .foregroundStyle(PixelTheme.crimson)
                                Text("Tap to open \(targetStudio.title) and approve")
                                    .font(PixelTheme.mono(9, weight: .regular))
                                    .foregroundStyle(PixelTheme.textMuted)
                            }
                            Spacer()
                            Text("GO →")
                                .font(PixelTheme.mono(10, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                        }
                    }
                }
                .buttonStyle(PixelRowPressStyle(flashColor: PixelTheme.crimson))
            }

            if let err = client.lastError, !client.isConnected {
                PixelCard(borderColor: PixelTheme.crimson, padding: 10) {
                    HStack(spacing: 8) {
                        Text(err)
                            .font(PixelTheme.mono(10, weight: .medium))
                            .foregroundStyle(PixelTheme.textPrimary)
                        Spacer()
                        PixelButton("SETTINGS", tone: .accent(PixelTheme.roomHR)) {
                            showSettings = true
                        }
                    }
                }
            } else if let msg = client.lastDeliveryMessage {
                Text(msg)
                    .font(PixelTheme.mono(10, weight: .medium))
                    .foregroundStyle(PixelTheme.textMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
    }

    private var floorBaseboard: some View {
        VStack {
            Spacer()
            Rectangle()
                .fill(PixelTheme.wood)
                .frame(height: 5)
                .overlay(alignment: .top) {
                    Rectangle().fill(PixelTheme.border).frame(height: 1)
                }
        }
    }

    private func drawMeetingProps(in ctx: inout GraphicsContext, size: CGSize) {
        let floorY = round(size.height)
        let wb = CGRect(x: 2, y: 2, width: 24, height: 11)
        ctx.fill(Path(wb), with: .color(PixelTheme.surface))
        ctx.stroke(Path(wb), with: .color(PixelTheme.border), lineWidth: 1.5)
        ctx.fill(Path(CGRect(x: 6, y: 5, width: 10, height: 2)), with: .color(PixelTheme.coral))
        ctx.fill(Path(CGRect(x: 6, y: 9, width: 14, height: 2)), with: .color(PixelTheme.sky))

        let tbl = CGRect(x: 34, y: floorY - 9, width: 54, height: 9)
        ctx.fill(Path(tbl), with: .color(PixelTheme.woodDark))
        ctx.stroke(Path(tbl), with: .color(PixelTheme.border), lineWidth: 1.5)
    }
}

// MARK: - Floor 2 Studio Cell

private enum StudioCellItem: Identifiable {
    case studio(OfficeStudio)
    case addNew

    var id: String {
        switch self {
        case .studio(let s): return s.id
        case .addNew: return "__add_new__"
        }
    }
}

private struct StudioBuildingCell: View {
    let studio: OfficeStudio
    let floor: Int
    let reduceMotion: Bool
    let action: () -> Void

    private var wallColor: Color { PixelTheme.projectRoomColors[studio.colorIndex % PixelTheme.projectRoomColors.count] }

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topLeading) {
                IsoOrFlatFill(color: wallColor)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 4) {
                        DoorSignBadge(text: "\(floor)F · \(String(studio.name.prefix(14)))", compact: true)
                        Spacer(minLength: 2)
                        if studio.workers.contains(where: { $0.state == "waiting" }) {
                            Text("!")
                                .font(PixelTheme.mono(9, weight: .heavy))
                                .foregroundStyle(Color.white)
                                .frame(width: 13, height: 14)
                                .background(PixelTheme.crimson)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                        } else if studio.workers.contains(where: { $0.state == "working" }) {
                            PixelBadge("\(studio.workers.filter { $0.state == "working" }.count)W", color: PixelTheme.gold, filled: true)
                        }
                    }

                    Text(studio.folder.isEmpty ? "OFFICE ROOM" : URL(fileURLWithPath: studio.folder).lastPathComponent)
                        .font(PixelTheme.mono(8, weight: .medium))
                        .foregroundStyle(PixelTheme.textMuted)
                        .lineLimit(1)

                    Spacer(minLength: 2)

                    // Office workers shown in their assigned room.
                    HStack(alignment: .bottom, spacing: 6) {
                        ForEach(Array(studio.workers.prefix(4).enumerated()), id: \.element.id) { idx, worker in
                            StudioMiniSprite(kind: PixelBotKind(kindString: worker.cli), state: PixelBotState(peerState: worker.state), index: idx, reduceMotion: reduceMotion)
                        }
                        if studio.workers.count > 4 {
                            Text("+\(studio.workers.count - 4)")
                                .font(PixelTheme.mono(8, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                        }
                        Spacer(minLength: 2)
                        // Tiny pixel monitor prop on the right
                        Canvas { ctx, size in
                            let desk = CGRect(x: 0, y: size.height - 7, width: 20, height: 7)
                            ctx.fill(Path(desk), with: .color(PixelTheme.wood))
                            ctx.stroke(Path(desk), with: .color(PixelTheme.border), lineWidth: 1)
                            let mon = CGRect(x: 4, y: size.height - 14, width: 12, height: 7)
                            ctx.fill(Path(mon), with: .color(PixelTheme.glass))
                            ctx.stroke(Path(mon), with: .color(PixelTheme.border), lineWidth: 1)
                        }
                        .frame(width: 22, height: 16)
                    }
                }
                .padding(8)
                .padding(.bottom, 4)

                VStack {
                    Spacer()
                    Rectangle()
                        .fill(PixelTheme.wood)
                        .frame(height: 5)
                        .overlay(alignment: .top) { Rectangle().fill(PixelTheme.border).frame(height: 1) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(PixelRowPressStyle(flashColor: wallColor))
    }
}

private struct StudioMiniSprite: View {
    let kind: PixelBotKind
    let state: PixelBotState
    let index: Int
    let reduceMotion: Bool

    var body: some View {
        Group {
            if reduceMotion || state != .idle {
                PixelSpriteView(kind: kind, state: state, pixelSize: 1.8)
            } else {
                LiveTimeline(by: 0.25) { ctx in
                    let t = ctx.date.timeIntervalSinceReferenceDate + Double(index) * 1.4
                    let step = sin(t * 1.4) * 3.5
                    PixelSpriteView(kind: kind, state: state, pixelSize: 1.8)
                        .offset(x: step)
                }
            }
        }
    }
}

private struct ElevatorShaftColumn: View {
    let floors: [Int]
    let waitingFloors: Set<Int>
    let selectedFloor: Int
    let fromFloor: Int
    let toFloor: Int
    let riding: Bool
    let reduceMotion: Bool

    var body: some View {
        VStack(spacing: 0) {
            ForEach(floors, id: \.self) { floor in
                ZStack {
                    PixelTheme.surface
                    Rectangle().fill(PixelTheme.border.opacity(0.55)).frame(width: 2)
                    VStack(spacing: 3) {
                        Text("\(floor)").font(PixelTheme.mono(7, weight: .bold)).foregroundStyle(PixelTheme.textMuted)
                        lamp(floor)
                        if carFloor == floor {
                            Rectangle().fill(PixelTheme.gold).frame(width: 12, height: 16)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                                .overlay(Rectangle().fill(PixelTheme.glass).frame(width: 6, height: 3).offset(y: -4))
                        }
                    }
                }
                .frame(height: floor == floors.first ? 78 : floor == 1 ? 102 : 58)
                .overlay(alignment: .bottom) { Rectangle().fill(PixelTheme.border).frame(height: 1.5) }
            }
            Color.clear.frame(height: 46)
        }
        .background(PixelTheme.roomRoof.opacity(0.7))
        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
    }

    private var carFloor: Int {
        riding ? toFloor : selectedFloor
    }

    @ViewBuilder private func lamp(_ floor: Int) -> some View {
        if waitingFloors.contains(floor) {
            if reduceMotion {
                Rectangle().fill(PixelTheme.crimson).frame(width: 8, height: 8)
            } else {
                LiveTimeline(by: 0.35) { context in
                    Rectangle().fill(Int(context.date.timeIntervalSinceReferenceDate / 0.35) % 2 == 0 ? PixelTheme.crimson : PixelTheme.surface)
                        .frame(width: 8, height: 8)
                }
            }
        } else {
            Rectangle().fill(carFloor == floor ? PixelTheme.mint : PixelTheme.border.opacity(0.5)).frame(width: 6, height: 6)
        }
    }
}

private struct ElevatorDoorOverlay: View {
    let reduceMotion: Bool
    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 1) {
                Rectangle().fill(PixelTheme.roomRoof).overlay(alignment: .trailing) { Rectangle().fill(PixelTheme.border).frame(width: 3) }
                Rectangle().fill(PixelTheme.roomRoof).overlay(alignment: .leading) { Rectangle().fill(PixelTheme.border).frame(width: 3) }
            }
            .overlay(alignment: .center) {
                Text("\(reduceMotion ? "LIFT" : "ELEVATOR") · \(reduceMotion ? "" : "MOVING")")
                    .font(PixelTheme.mono(10, weight: .heavy)).foregroundStyle(PixelTheme.textPrimary)
                    .padding(8).background(PixelTheme.surface).overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .background(PixelTheme.border.opacity(0.95))
        .accessibilityLabel("Elevator doors")
    }
}

private struct AddSessionBuildingCell: View {
    @ObservedObject var client: AILinkClient

    var body: some View {
        NewSessionMenu(client: client) {
            ZStack {
                PixelTheme.bg
                VStack(spacing: 5) {
                    PixelIcon(kind: .plus, color: PixelTheme.textPrimary, pixelSize: 2)
                    Text("NEW SESSION")
                        .font(PixelTheme.mono(9, weight: .bold))
                        .tracking(0.4)
                        .foregroundStyle(PixelTheme.textPrimary)
                }
                .padding(8)
            }
            .overlay(
                Rectangle()
                    .stroke(style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                    .foregroundStyle(PixelTheme.border)
                    .padding(6)
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct AddStudioBuildingCell: View {
    @ObservedObject var client: AILinkClient
    var fullWidth = false
    @State private var showingForm = false
    @State private var name = ""
    @State private var folder = ""

    var body: some View {
        Button { showingForm = true } label: {
            ZStack {
                PixelTheme.bg
                VStack(spacing: 5) {
                    PixelIcon(kind: .plus, color: PixelTheme.textPrimary, pixelSize: 2)
                    Text(fullWidth ? "+ NEW FLOOR" : "+ STUDIO").font(PixelTheme.mono(9, weight: .bold)).tracking(0.4).foregroundStyle(PixelTheme.textPrimary)
                }
                .padding(8)
            }
            .overlay(Rectangle().stroke(style: StrokeStyle(lineWidth: 2, dash: [4, 3])).foregroundStyle(PixelTheme.border).padding(6))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(.plain)
        .alert("Add Studio", isPresented: $showingForm) {
            TextField("Studio name", text: $name)
            TextField("Folder (optional)", text: $folder)
            Button("Add") {
                let n = name
                let f = folder
                name = ""
                folder = ""
                Task { await client.addStudio(name: n, folder: f) }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Create a Mac office room for your AI team.")
        }
    }
}

// MARK: - Floor 1 Room Cell (LOBBY / HR)

private enum FloorPropKind { case lobby, hr }

private struct BuildingFloorCell: View {
    let doorSign: String
    let subtitle: String
    let badgeText: String?
    let badgeColor: Color
    let wallColor: Color
    let dots: [Color]
    let propKind: FloorPropKind

    var body: some View {
        ZStack(alignment: .topLeading) {
            IsoOrFlatFill(color: wallColor)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    DoorSignBadge(text: doorSign, compact: true)
                    Spacer(minLength: 2)
                    if let badgeText {
                        PixelBadge(badgeText, color: badgeColor, filled: true)
                    }
                }

                Text(subtitle)
                    .font(PixelTheme.mono(9, weight: .bold))
                    .foregroundStyle(PixelTheme.textPrimary)

                Spacer(minLength: 2)

                Canvas { ctx, size in
                    drawProps(in: &ctx, size: size)
                }
                .frame(height: 20)

                if !dots.isEmpty {
                    HStack(spacing: 3) {
                        ForEach(Array(dots.enumerated()), id: \.offset) { _, c in
                            Rectangle()
                                .fill(c)
                                .frame(width: 7, height: 7)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                        }
                    }
                } else {
                    Spacer().frame(height: 7)
                }
            }
            .padding(8)
            .padding(.bottom, 4)

            VStack {
                Spacer()
                Rectangle()
                    .fill(PixelTheme.wood)
                    .frame(height: 5)
                    .overlay(alignment: .top) { Rectangle().fill(PixelTheme.border).frame(height: 1) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func drawProps(in ctx: inout GraphicsContext, size: CGSize) {
        let floorY = round(size.height)
        let w = round(size.width)
        switch propKind {
        case .lobby:
            let botX = round(18)
            ctx.fill(Path(CGRect(x: botX, y: floorY - 17, width: 6, height: 8)), with: .color(PixelTheme.gold))
            ctx.stroke(Path(CGRect(x: botX, y: floorY - 17, width: 6, height: 8)), with: .color(PixelTheme.border), lineWidth: 1)
            let desk = CGRect(x: 2, y: floorY - 9, width: 38, height: 9)
            ctx.fill(Path(desk), with: .color(PixelTheme.wood))
            ctx.stroke(Path(desk), with: .color(PixelTheme.border), lineWidth: 1)
            let sofaX = round(desk.maxX + 5)
            if sofaX + 16 < w - 16 {
                let wx = round(sofaX + 5)
                ctx.fill(Path(CGRect(x: wx, y: floorY - 14, width: 6, height: 7)), with: .color(dots.first ?? PixelTheme.sky))
                ctx.stroke(Path(CGRect(x: wx, y: floorY - 14, width: 6, height: 7)), with: .color(PixelTheme.border), lineWidth: 1)
                let sofa = CGRect(x: sofaX, y: floorY - 7, width: 16, height: 7)
                ctx.fill(Path(sofa), with: .color(PixelTheme.coral))
                ctx.stroke(Path(sofa), with: .color(PixelTheme.border), lineWidth: 1)
            }
            let px = max(48, w - 16)
            ctx.fill(Path(CGRect(x: px, y: floorY - 14, width: 10, height: 8)), with: .color(PixelTheme.plant))
            ctx.fill(Path(CGRect(x: px + 2, y: floorY - 6, width: 6, height: 6)), with: .color(PixelTheme.woodDark))
        case .hr:
            let cab = CGRect(x: 4, y: floorY - 15, width: 12, height: 15)
            ctx.fill(Path(cab), with: .color(PixelTheme.surface))
            ctx.stroke(Path(cab), with: .color(PixelTheme.border), lineWidth: 1)
            ctx.fill(Path(CGRect(x: 6, y: floorY - 11, width: 8, height: 1)), with: .color(PixelTheme.border))
            ctx.fill(Path(CGRect(x: 6, y: floorY - 6, width: 8, height: 1)), with: .color(PixelTheme.border))
            let board = CGRect(x: 24, y: 2, width: 24, height: 10)
            ctx.fill(Path(board), with: .color(PixelTheme.surface))
            ctx.stroke(Path(board), with: .color(PixelTheme.border), lineWidth: 1)
            ctx.fill(Path(CGRect(x: 27, y: 5, width: 4, height: 4)), with: .color(PixelTheme.coral))
            ctx.fill(Path(CGRect(x: 33, y: 5, width: 4, height: 4)), with: .color(PixelTheme.mint))
            ctx.fill(Path(CGRect(x: 39, y: 5, width: 4, height: 4)), with: .color(PixelTheme.sky))
        }
    }
}

// MARK: - Sky Clouds, Antenna LED, Shrubs & New Session Menu

private struct SkyCloudStrip: View {
    let reduceMotion: Bool

    var body: some View {
        Group {
            if reduceMotion {
                Canvas { ctx, size in drawSky(in: &ctx, size: size, time: 0) }
            } else {
                LiveTimeline(by: 0.14) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    Canvas { ctx, size in drawSky(in: &ctx, size: size, time: t) }
                }
            }
        }
    }

    private func drawSky(in ctx: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        let sunX = round(size.width - 30)
        ctx.fill(Path(CGRect(x: sunX, y: 8, width: 16, height: 16)), with: .color(PixelTheme.gold))
        ctx.stroke(Path(CGRect(x: sunX, y: 8, width: 16, height: 16)), with: .color(PixelTheme.border), lineWidth: 1.5)

        let span = max(120, size.width + 60)
        let c1x = round(((time * 8).truncatingRemainder(dividingBy: span)) - 30)
        let c2x = round(((time * 5 + size.width * 0.5).truncatingRemainder(dividingBy: span)) - 30)
        drawCloud(in: &ctx, x: c1x, y: 10)
        drawCloud(in: &ctx, x: c2x, y: 22)
    }

    private func drawCloud(in ctx: inout GraphicsContext, x: CGFloat, y: CGFloat) {
        ctx.fill(Path(CGRect(x: x, y: y + 4, width: 30, height: 8)), with: .color(PixelTheme.cloud))
        ctx.fill(Path(CGRect(x: x + 6, y: y, width: 16, height: 6)), with: .color(PixelTheme.cloud))
    }
}

private struct RoofAntennaLed: View {
    let isOnline: Bool
    let reduceMotion: Bool

    var body: some View {
        if !isOnline || reduceMotion {
            ledSquare(lit: isOnline)
        } else {
            LiveTimeline(by: 0.7) { ctx in
                let on = Int(ctx.date.timeIntervalSinceReferenceDate / 0.7) % 2 == 0
                ledSquare(lit: on)
            }
        }
    }

    private func ledSquare(lit: Bool) -> some View {
        Rectangle()
            .fill(isOnline ? (lit ? PixelTheme.mint : PixelTheme.plant) : PixelTheme.crimson)
            .frame(width: 7, height: 7)
            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
    }
}

private struct PixelBuildingShrub: View {
    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(PixelTheme.plant)
                .frame(width: 14, height: 10)
                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
            Rectangle()
                .fill(PixelTheme.woodDark)
                .frame(width: 10, height: 6)
                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
        }
        .padding(.top, 12)
    }
}

struct NewSessionMenu<Label: View>: View {
    @ObservedObject var client: AILinkClient
    @ViewBuilder let label: () -> Label

    var body: some View {
        Menu {
            ForEach(["claude", "codex", "agy"], id: \.self) { cli in
                let title = "New \(cli == "agy" ? "agy" : cli.capitalized)"
                let accounts = client.accountsFor(cli)
                if accounts.count > 1 {
                    Menu(title) {
                        ForEach(accounts, id: \.self) { acc in
                            Button(acc == "main" ? "Main account" : "Account \(acc)") {
                                Task { await client.spawn(cli: acc == "main" ? cli : "\(cli):\(acc)") }
                            }
                        }
                    }
                } else {
                    Button(title) { Task { await client.spawn(cli: cli) } }
                }
            }
        } label: {
            label()
        }
    }
}

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0 else { return [] }
        return stride(from: 0, to: count, by: size).map {
            Array(self[$0..<Swift.min($0 + size, count)])
        }
    }
}

// MARK: - Elevator Floor Picker Panel & Router

@MainActor
final class PhoneElevatorRouter {
    static let shared = PhoneElevatorRouter()
    weak var client: AILinkClient?
    var currentPlace: BuildingPlace = .lobby
    var onJump: ((BuildingPlace) -> Void)?
}

struct PhoneElevatorSheet: View {
    var client: AILinkClient? = PhoneElevatorRouter.shared.client
    var currentPlace: BuildingPlace? = nil
    var currentStudioSeed: String? = nil
    var onSelect: ((BuildingPlace) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss

    private struct FloorOption: Identifiable {
        let id: String
        let floorLabel: String
        let title: String
        let subtitle: String?
        let wallColor: Color
        let place: BuildingPlace
        let hasWaiting: Bool
    }

    private var resolvedCurrentPlace: BuildingPlace {
        if let currentPlace { return currentPlace }
        if let seed = currentStudioSeed, !seed.isEmpty {
            if seed == "__server__" { return .studio("__server__") }
            return .studio("office:\(seed)")
        }
        return PhoneElevatorRouter.shared.currentPlace
    }

    private var floorOptions: [FloorOption] {
        let studios = client?.studios ?? []
        let peers = client?.status?.peers ?? []
        let tasks = client?.status?.tasks ?? []
        let rooms = client?.status?.rooms ?? []
        let accounts = client?.status?.usage?.accounts ?? []
        let serverWaiting = peers.contains { $0.state == "waiting" }

        let topFloor = studios.count + 3
        let midTopFloor = studios.count + 2

        var items: [FloorOption] = [
            FloorOption(
                id: "boss",
                floorLabel: "\(topFloor)F",
                title: "BOSS",
                subtitle: "Executive Desk & Projects",
                wallColor: PixelTheme.lavender.opacity(0.45),
                place: .boss,
                hasWaiting: false
            ),
            FloorOption(
                id: "meeting",
                floorLabel: "\(midTopFloor)F",
                title: "MEETING",
                subtitle: rooms.isEmpty ? "Conference Room" : "\(rooms.count) room\(rooms.count == 1 ? "" : "s")",
                wallColor: PixelTheme.roomMeeting,
                place: .meeting,
                hasWaiting: false
            ),
            FloorOption(
                id: "server",
                floorLabel: "\(midTopFloor)F",
                title: "SERVER",
                subtitle: peers.isEmpty ? "tmux Sessions" : "\(peers.count) session\(peers.count == 1 ? "" : "s")",
                wallColor: PixelTheme.roomServer,
                place: .studio("__server__"),
                hasWaiting: serverWaiting
            ),
        ]

        let palette = PixelTheme.projectRoomColors
        for (index, studio) in studios.enumerated().reversed() {
            let color = palette.isEmpty ? PixelTheme.roomProject : palette[studio.colorIndex % palette.count]
            let waiting = studio.workers.contains { $0.state == "waiting" }
            items.append(
                FloorOption(
                    id: "studio-\(studio.id)",
                    floorLabel: "\(index + 2)F",
                    title: studio.name,
                    subtitle: "\(studio.workers.count) worker\(studio.workers.count == 1 ? "" : "s")",
                    wallColor: color,
                    place: .studio("office:\(studio.id)"),
                    hasWaiting: waiting
                )
            )
        }

        items.append(
            FloorOption(
                id: "lobby",
                floorLabel: "1F",
                title: "LOBBY",
                subtitle: tasks.isEmpty ? "Tasks" : "\(tasks.count) task\(tasks.count == 1 ? "" : "s")",
                wallColor: PixelTheme.roomLobby,
                place: .lobby,
                hasWaiting: false
            )
        )
        items.append(
            FloorOption(
                id: "hr",
                floorLabel: "1F",
                title: "HR",
                subtitle: accounts.isEmpty ? "Usage & Accounts" : "\(accounts.count) account\(accounts.count == 1 ? "" : "s")",
                wallColor: PixelTheme.roomHR,
                place: .hr,
                hasWaiting: false
            )
        )

        return items
    }

    var body: some View {
        let activePlace = resolvedCurrentPlace
        VStack(spacing: 0) {
            RoomBannerStrip(doorSign: "ELEVATOR", title: "FLOOR PANEL", wallColor: PixelTheme.roomRoof) {
                PixelButton("CLOSE", tone: .neutral) {
                    dismiss()
                }
            }

            HStack(spacing: 8) {
                Rectangle()
                    .fill(PixelTheme.gold)
                    .frame(width: 8, height: 8)
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                Text("SELECT A FLOOR TO RIDE")
                    .font(PixelTheme.mono(9, weight: .bold))
                    .foregroundStyle(PixelTheme.textMuted)
                Spacer()
                if let current = floorOptions.first(where: { $0.place == activePlace }) {
                    PixelBadge("AT \(current.floorLabel) · \(current.title)", color: PixelTheme.mint, filled: true)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(PixelTheme.surface)
            .overlay(alignment: .bottom) { Rectangle().fill(PixelTheme.border).frame(height: 1.5) }

            ScrollView {
                VStack(spacing: 8) {
                    ForEach(floorOptions) { floor in
                        let isCurrent = floor.place == activePlace
                        Button {
                            if let onSelect {
                                onSelect(floor.place)
                            } else {
                                dismiss()
                                guard !isCurrent else { return }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                                    PhoneElevatorRouter.shared.onJump?(floor.place)
                                }
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Rectangle()
                                    .fill(floor.wallColor)
                                    .frame(width: 8, height: 34)
                                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))

                                DoorSignBadge(text: floor.floorLabel, compact: true)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(floor.title)
                                        .font(PixelTheme.mono(12, weight: .heavy))
                                        .foregroundStyle(PixelTheme.textPrimary)
                                        .lineLimit(1)
                                    if let sub = floor.subtitle {
                                        Text(sub)
                                            .font(PixelTheme.mono(9, weight: .medium))
                                            .foregroundStyle(PixelTheme.textMuted)
                                            .lineLimit(1)
                                    }
                                }

                                Spacer(minLength: 4)

                                if floor.hasWaiting {
                                    Rectangle()
                                        .fill(PixelTheme.crimson)
                                        .frame(width: 9, height: 9)
                                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                                }

                                if isCurrent {
                                    PixelBadge("HERE", color: PixelTheme.mint, filled: true)
                                } else {
                                    Text("GO →")
                                        .font(PixelTheme.mono(10, weight: .bold))
                                        .foregroundStyle(PixelTheme.textPrimary)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(isCurrent ? PixelTheme.mint.opacity(0.28) : PixelTheme.surface)
                            .overlay(
                                Rectangle().strokeBorder(
                                    PixelTheme.border,
                                    lineWidth: isCurrent ? 2.5 : 2
                                )
                            )
                            .background(
                                Rectangle()
                                    .fill(PixelTheme.shadow)
                                    .offset(x: 2, y: 2)
                            )
                        }
                        .buttonStyle(PixelRowPressStyle(flashColor: floor.wallColor))
                    }
                }
                .padding(14)
            }
            .background(PixelTheme.bg)
        }
        .background(PixelTheme.bg)
    }
}
