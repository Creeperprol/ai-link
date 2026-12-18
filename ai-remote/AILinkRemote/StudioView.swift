import SwiftUI

struct StudioView: View {
    @ObservedObject var client: AILinkClient
    let studioId: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @State private var selectedPeerId: String?
    @State private var selectedOfficeWorkerId: String?
    @State private var inspectedPeer: PeerInfo?
    @State private var assigningPeer: PeerInfo?
    @State private var renamingPeer: PeerInfo?
    @State private var renameText = ""
    @State private var sendFileTarget: FileTarget?
    @State private var showStudioSettings = false

    private var studio: StudioGroup? {
        client.tmuxStudios.first(where: { $0.id == studioId })
    }

    private var officeStudio: OfficeStudio? {
        let id = studioId.hasPrefix("office:") ? String(studioId.dropFirst("office:".count)) : studioId
        return client.studios.first(where: { $0.id == id })
    }

    private var peers: [PeerInfo] {
        studio?.peers ?? []
    }

    private var wallColor: Color {
        let idx = studio?.colorIndex ?? 0
        let colors = PixelTheme.projectRoomColors
        return colors[idx % colors.count]
    }

    var body: some View {
        Group {
            if studioId == "__server__" {
                serverBody
            } else if let officeStudio {
                officeBody(officeStudio)
            } else {
                tmuxBody
            }
        }
        .navigationTitle(studioId == "__server__" ? "SERVER" : officeStudio?.name ?? studio?.title ?? "Studio")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .sheet(item: $inspectedPeer) { peer in
            SessionSheet(client: client, peerId: peer.id, initialPeer: peer, onAssign: {
                inspectedPeer = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { assigningPeer = peer }
            })
        }
        .sheet(item: $assigningPeer) { peer in AssignSheet(client: client, peer: peer) }
        .sheet(item: Binding(
            get: { sendFileTarget.map { IdentifiableFileTarget(target: $0) } },
            set: { if $0 == nil { sendFileTarget = nil } }
        )) { wrapper in
            SendFileView(client: client, initialTarget: wrapper.target)
        }
        .sheet(isPresented: $showStudioSettings) {
            if let officeStudio {
                PhoneStudioSettingsSheet(client: client, studioId: officeStudio.id) {
                    dismiss()
                }
            }
        }
        .alert("Rename Session", isPresented: Binding(get: { renamingPeer != nil }, set: { if !$0 { renamingPeer = nil } })) {
            TextField("Name", text: $renameText)
            Button("Save") {
                if let p = renamingPeer { client.setCustomName(renameText, for: p.id) }
                renamingPeer = nil
            }
            Button("Cancel", role: .cancel) { renamingPeer = nil }
        }
    }

    private var tmuxBody: some View {
        VStack(spacing: 0) {
            RoomBannerStrip(
                doorSign: "2F · STUDIO",
                title: studio?.title ?? "Studio",
                wallColor: wallColor
            ) {
                HStack(spacing: 6) {
                    if let working = studio?.workingCount, working > 0 {
                        PixelBadge("\(working) WORK", color: PixelTheme.gold, filled: true)
                    }
                    Button {
                        sendFileTarget = peers.first.map { FileTarget(kind: .session, id: $0.id) } ?? FileTarget(kind: .inbox)
                    } label: {
                        HStack(spacing: 4) {
                            PixelIcon(kind: .folder, color: PixelTheme.textPrimary, pixelSize: 1.4)
                            Text("FILE")
                                .font(PixelTheme.mono(9, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(PixelTheme.surface)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                    NewSessionMenu(client: client) {
                        HStack(spacing: 4) {
                            PixelIcon(kind: .plus, color: PixelTheme.textPrimary, pixelSize: 1.4)
                            Text("NEW")
                                .font(PixelTheme.mono(9, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(PixelTheme.surface)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                    }
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if peers.isEmpty {
                        PixelEmptyHint(
                            kind: .claude,
                            title: "Studio is empty",
                            text: "All sessions in this tmux window have exited, or none are running yet."
                        )
                    } else {
                        let floorWorkers = peers.enumerated().map { idx, peer in
                            PhoneFloorWorker(
                                id: peer.id,
                                name: client.displayName(for: peer),
                                cli: peer.cli,
                                dept: "ENG",
                                state: PixelBotState(peerState: peer.state),
                                isBoss: false,
                                deskIndex: idx
                            )
                        }
                        PhoneStudioFloor(
                            studioSeed: studioId,
                            workers: floorWorkers,
                            selectedWorkerId: selectedPeerId,
                            carpetColor: wallColor,
                            reduceMotion: reduceMotion,
                            onTapWorker: { tapped in
                                selectedPeerId = tapped.id
                                if let peer = peers.first(where: { $0.id == tapped.id }) {
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                        inspectedPeer = peer
                                    }
                                }
                            },
                            onClearSelection: {
                                selectedPeerId = nil
                            }
                        )
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                        .background(Rectangle().fill(PixelTheme.shadow).offset(x: 3, y: 3))

                        HStack(spacing: 8) {
                            Text("SESSIONS IN WINDOW")
                                .font(PixelTheme.mono(10, weight: .bold))
                                .tracking(0.5)
                                .foregroundStyle(PixelTheme.textMuted)
                            PixelBadge("\(peers.count)", color: wallColor)
                            Spacer()
                            Text("TAP SPRITE TO CHAT")
                                .font(PixelTheme.mono(9, weight: .medium))
                                .foregroundStyle(PixelTheme.textMuted)
                        }

                        ForEach(peers) { peer in
                            StudioSessionCard(
                                peer: peer,
                                name: client.displayName(for: peer),
                                onOpen: {
                                    selectedPeerId = peer.id
                                    inspectedPeer = peer
                                },
                                onApprove: {
                                    Task { await client.nudge(id: peer.id, action: "enter") }
                                },
                                onAssign: {
                                    assigningPeer = peer
                                }
                            )
                            .contextMenu {
                                Button { inspectedPeer = peer } label: { Label("Open Chat / Terminal", systemImage: "text.bubble") }
                                Button { assigningPeer = peer } label: { Label("Assign Task", systemImage: "sparkles") }
                                Button {
                                    renameText = client.displayName(for: peer)
                                    renamingPeer = peer
                                } label: { Label("Rename", systemImage: "pencil") }
                                Divider()
                                Button("Send Enter") { Task { await client.nudge(id: peer.id, action: "enter") } }
                                Button("Send Esc") { Task { await client.nudge(id: peer.id, action: "esc") } }
                                Button("Send Ctrl-C", role: .destructive) { Task { await client.nudge(id: peer.id, action: "ctrl-c") } }
                            }
                        }
                    }
                }
                .padding(14)
            }
            .background(PixelTheme.bg)
            .refreshable {
                await client.fetchStatus()
            }
        }
    }

    private var serverBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                RoomBannerStrip(doorSign: "HQ · SERVER", title: "TMUX WINDOWS", wallColor: PixelTheme.roomServer) {
                    PixelBadge("\(client.tmuxStudios.count)", color: PixelTheme.lavender, filled: true)
                }
                if client.tmuxStudios.isEmpty {
                    PixelEmptyHint(kind: .other, title: "No tmux windows", text: "Live terminal sessions appear here.")
                }
                ForEach(client.tmuxStudios) { room in
                    NavigationLink(value: BuildingPlace.studio(room.id)) {
                        PixelCard(backgroundColor: PixelTheme.roomServer.opacity(0.45)) {
                            HStack(spacing: 10) {
                                PixelSpriteView(kind: PixelBotKind(kindString: room.peers.first?.cli ?? "other"), state: .idle, pixelSize: 1.8)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(room.title).font(PixelTheme.mono(11, weight: .bold)).foregroundStyle(PixelTheme.textPrimary)
                                    Text("\(room.peers.count) sessions · \(room.subtitle)").font(PixelTheme.mono(8)).foregroundStyle(PixelTheme.textMuted)
                                }
                                Spacer()
                                Text("OPEN →").font(PixelTheme.mono(8, weight: .bold)).foregroundStyle(PixelTheme.textPrimary)
                            }
                        }
                    }.buttonStyle(.plain)
                }
            }.padding(14)
        }.background(PixelTheme.bg).refreshable { await client.fetchStatus() }
    }

    private func officeBody(_ room: OfficeStudio) -> some View {
        let color = PixelTheme.projectRoomColors[room.colorIndex % PixelTheme.projectRoomColors.count]
        let floorNum = (client.studios.firstIndex(where: { $0.id == room.id }) ?? 0) + 2
        let depts = room.resolvedDepartments
        return VStack(spacing: 0) {
            RoomBannerStrip(doorSign: "\(floorNum)F · OFFICE", title: room.name, wallColor: color) {
                HStack(spacing: 6) {
                    Button {
                        sendFileTarget = FileTarget(kind: .studio, id: room.id)
                    } label: {
                        HStack(spacing: 4) {
                            PixelIcon(kind: .folder, color: PixelTheme.textPrimary, pixelSize: 1.4)
                            Text("FILE")
                                .font(PixelTheme.mono(9, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(PixelTheme.surface)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)

                    Button {
                        showStudioSettings = true
                    } label: {
                        HStack(spacing: 4) {
                            PixelIcon(kind: .gear, color: PixelTheme.textPrimary, pixelSize: 1.4)
                            Text("SETTINGS")
                                .font(PixelTheme.mono(9, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(PixelTheme.surface)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            PixelBadge("\(room.workers.count) \(room.workers.count == 1 ? "WORKER" : "WORKERS")", color: PixelTheme.gold, filled: true)
                            PixelBadge("\(depts.count) \(depts.count == 1 ? "DEPT" : "DEPTS")", color: PixelTheme.sky)
                            ForEach(depts, id: \.self) { d in
                                let colors = PixelTheme.projectRoomColors
                                let dColor = colors[OfficeDepartments.colorIndex(d) % colors.count]
                                PixelBadge(d, color: dColor, filled: true)
                            }
                        }
                    }

                    let floorWorkers = room.workers.enumerated().map { idx, worker in
                        PhoneFloorWorker(
                            id: worker.id,
                            name: worker.name,
                            cli: worker.cli,
                            dept: worker.dept,
                            state: PixelBotState(peerState: worker.state),
                            isBoss: worker.isBoss,
                            deskIndex: idx
                        )
                    }
                    PhoneStudioFloor(
                        studioSeed: room.id,
                        workers: floorWorkers,
                        selectedWorkerId: selectedOfficeWorkerId,
                        carpetColor: color,
                        reduceMotion: reduceMotion,
                        onTapWorker: { tapped in
                            selectedOfficeWorkerId = tapped.id
                            if let peer = matchingPeer(for: tapped.name) {
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                    inspectedPeer = peer
                                }
                            }
                        },
                        onClearSelection: {
                            selectedOfficeWorkerId = nil
                        }
                    )
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                    .background(Rectangle().fill(PixelTheme.shadow).offset(x: 3, y: 3))

                    if room.workers.isEmpty {
                        PixelEmptyHint(kind: .other, title: "Room is empty", text: "Assign a worker to this office room on your Mac.")
                    }
                    ForEach(room.workers) { worker in
                        let isSelected = selectedOfficeWorkerId == worker.id
                        Button {
                            selectedOfficeWorkerId = worker.id
                            if let peer = matchingPeer(for: worker.name) {
                                inspectedPeer = peer
                            }
                        } label: {
                            PixelCard(backgroundColor: isSelected ? PixelTheme.surfaceHover : PixelTheme.surface) {
                                HStack(spacing: 10) {
                                    PixelSpriteView(kind: PixelBotKind(kindString: worker.cli), state: PixelBotState(peerState: worker.state), pixelSize: 2)
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 5) {
                                            Text(worker.name).font(PixelTheme.mono(11, weight: .bold)).foregroundStyle(PixelTheme.textPrimary)
                                            if worker.isBoss { PixelBadge("BOSS", color: PixelTheme.lavender, filled: true) }
                                        }
                                        Text("\(worker.dept) · \(worker.cli.uppercased())").font(PixelTheme.mono(8, weight: .bold)).foregroundStyle(PixelTheme.cliColor(worker.cli))
                                    }
                                    Spacer()
                                    PixelBadge(worker.state, color: worker.state == "working" ? PixelTheme.gold : PixelTheme.mint)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }.padding(14)
            }.background(PixelTheme.bg).refreshable { await client.fetchStatus() }
        }
    }

    private func matchingPeer(for workerName: String) -> PeerInfo? {
        client.status?.peers.first(where: {
            $0.name.caseInsensitiveCompare(workerName) == .orderedSame
                || client.displayName(for: $0).caseInsensitiveCompare(workerName) == .orderedSame
        })
    }
}

// MARK: - Living Pixel Studio Floor Canvas

private struct SpriteClickEffect {
    let peerId: String
    let text: String
    let color: Color
    let startedAt: TimeInterval
}

private struct FloorDustEffect {
    let point: CGPoint
    let startedAt: TimeInterval
}

private struct StudioFloorCanvas: View {
    let peers: [PeerInfo]
    let nameForPeer: (PeerInfo) -> String
    let selectedPeerId: String?
    let carpetColor: Color
    let reduceMotion: Bool
    let onSelectPeer: (PeerInfo) -> Void
    let onOpenPeer: (PeerInfo) -> Void

    @State private var clickEffect: SpriteClickEffect?
    @State private var dustEffect: FloorDustEffect?
    @State private var clickCounts: [String: Int] = [:]
    @State private var openToken: UUID?

    var body: some View {
        Group {
            if reduceMotion {
                floorContent(time: 0)
            } else {
                LiveTimeline(by: 0.14) { ctx in
                    floorContent(time: ctx.date.timeIntervalSinceReferenceDate)
                }
            }
        }
    }

    private func floorContent(time t: TimeInterval) -> some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let positions = computePositions(time: t, size: geo.size)

            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    drawRoomBackground(in: &ctx, size: size, time: t)
                    drawProps(in: &ctx, size: size, time: t)
                    for (idx, peer) in peers.prefix(6).enumerated() {
                        let desk = deskPoint(index: idx, total: min(peers.count, 6), size: size)
                        drawDesk(in: &ctx, at: desk, peer: peer, selected: peer.id == selectedPeerId, time: t)
                    }
                    if !reduceMotion, let dust = dustEffect {
                        drawDustPuff(in: &ctx, dust: dust, time: t)
                    }
                    drawBossAvatar(in: &ctx, target: positions.bossTarget, time: t)
                    for pos in positions.workers {
                        if !reduceMotion, let eff = clickEffect, eff.peerId == pos.peer.id {
                            drawClickPulseRing(in: &ctx, at: pos, effect: eff, time: t)
                        }
                        drawWalkingWorker(in: &ctx, pos: pos, selected: pos.peer.id == selectedPeerId, time: t)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { loc in
                    if let hit = positions.workers.min(by: { hypot($0.x - loc.x, $0.y - loc.y) < hypot($1.x - loc.x, $1.y - loc.y) }),
                       hypot(hit.x - loc.x, hit.y - loc.y) < 46 {
                        triggerPeerClick(hit.peer)
                        return
                    }
                    for (idx, peer) in peers.prefix(6).enumerated() {
                        let d = deskPoint(index: idx, total: min(peers.count, 6), size: geo.size)
                        if hypot(d.x - loc.x, d.y - loc.y) < 44 {
                            triggerPeerClick(peer)
                            return
                        }
                    }
                    triggerEmptyFloorClick(at: loc)
                }

                // Crisp nameplates below each worker
                ForEach(positions.workers, id: \.peer.id) { pos in
                    let isSel = pos.peer.id == selectedPeerId
                    let color = PixelBotKind(kindString: pos.peer.cli).accentColor
                    Text(nameForPeer(pos.peer))
                        .font(PixelTheme.mono(9, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .lineLimit(1)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(isSel ? color : PixelTheme.surface)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: isSel ? 2 : 1.5))
                        .position(x: min(max(40, pos.x), max(40, w - 40)), y: min(pos.y + 22, max(20, h - 12)))
                        .allowsHitTesting(false)
                }

                // Pixel speech bubble above clicked worker (~1.6s)
                if let eff = clickEffect,
                   (t - eff.startedAt) < 1.65,
                   let pos = positions.workers.first(where: { $0.peer.id == eff.peerId }) {
                    let bubbleX = min(max(62, pos.x), max(62, w - 62))
                    let bubbleY = max(24, pos.y - 38)
                    VStack(spacing: 0) {
                        Text(eff.text)
                            .font(PixelTheme.mono(9, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                            .lineLimit(1)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(PixelTheme.surface)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                            .background(Rectangle().fill(PixelTheme.shadow).offset(x: 2, y: 2))
                        Rectangle()
                            .fill(PixelTheme.border)
                            .frame(width: 4, height: 3)
                    }
                    .position(x: bubbleX, y: bubbleY)
                    .allowsHitTesting(false)
                }
            }
        }
    }

    private func triggerPeerClick(_ peer: PeerInfo) {
        let now = Date().timeIntervalSinceReferenceDate
        let alreadyShowingForSame = (clickEffect?.peerId == peer.id) && ((now - (clickEffect?.startedAt ?? 0)) < 1.65)
        let line = nextSpeechLine(for: peer)
        let color = PixelBotKind(kindString: peer.cli).accentColor
        clickEffect = SpriteClickEffect(peerId: peer.id, text: line, color: color, startedAt: now)
        onSelectPeer(peer)

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.65) {
            if clickEffect?.startedAt == now {
                clickEffect = nil
            }
        }

        if alreadyShowingForSame {
            openToken = nil
            onOpenPeer(peer)
            return
        }

        let token = UUID()
        openToken = token
        let delay: TimeInterval = reduceMotion ? 0.1 : 0.45
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            if openToken == token {
                openToken = nil
                onOpenPeer(peer)
            }
        }
    }

    private func triggerEmptyFloorClick(at point: CGPoint) {
        if !reduceMotion {
            let now = Date().timeIntervalSinceReferenceDate
            dustEffect = FloorDustEffect(point: point, startedAt: now)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                if dustEffect?.startedAt == now {
                    dustEffect = nil
                }
            }
        }
    }

    private func nextSpeechLine(for peer: PeerInfo) -> String {
        let count = clickCounts[peer.id, default: 0]
        clickCounts[peer.id] = count + 1
        let state = PixelBotState(peerState: peer.state)
        let kind = PixelBotKind(kindString: peer.cli)
        let lines: [String]
        switch state {
        case .waiting:
            lines = ["Need you!", "Check this!", "Your turn!"]
        case .working:
            switch kind {
            case .claude: lines = ["Busy coding…", "Thinking…", "On it!"]
            case .codex: lines = ["Busy coding…", "Running tasks…", "On it!"]
            case .agy: lines = ["On it!", "Busy coding…", "Working…"]
            case .other: lines = ["Busy coding…", "On it!"]
            }
        case .idle:
            switch kind {
            case .claude: lines = ["Hi boss!", "Ready!", "What's up?"]
            case .codex: lines = ["Ready!", "Standing by!", "What's up?"]
            case .agy: lines = ["Hi boss!", "What's up?", "Ready!"]
            case .other: lines = ["Hi boss!", "What's up?", "Ready!"]
            }
        }
        return lines[count % lines.count]
    }

    private struct WorkerPos {
        let peer: PeerInfo
        let x: CGFloat
        let y: CGFloat
        let moving: Bool
        let facingLeft: Bool
    }

    private func deskPoint(index: Int, total: Int, size: CGSize) -> CGPoint {
        let cols = total <= 3 ? max(1, total) : 3
        let row = index / cols
        let col = index % cols
        let rowCount = total <= 3 ? total : (row == 0 ? 3 : total - 3)
        let usableW = max(120, size.width - 76)
        let spacing = usableW / CGFloat(max(1, rowCount))
        let x = 38 + spacing * (CGFloat(col) + 0.5)
        let y: CGFloat = row == 0 ? 96 : 162
        return CGPoint(x: x, y: y)
    }

    private func computePositions(time: TimeInterval, size: CGSize) -> (workers: [WorkerPos], bossTarget: CGPoint) {
        let total = min(peers.count, 6)
        let midY = max(170, size.height * 0.62)
        let lowY = max(210, size.height * 0.78)
        let waypoints: [CGPoint] = [
            CGPoint(x: 64, y: lowY),
            CGPoint(x: size.width * 0.5, y: midY),
            CGPoint(x: max(90, size.width - 64), y: lowY),
            CGPoint(x: size.width * 0.30, y: midY - 10),
            CGPoint(x: size.width * 0.70, y: midY + 10)
        ]

        var result: [WorkerPos] = []
        var bossTarget = CGPoint(x: size.width * 0.5, y: lowY)

        for (idx, peer) in peers.prefix(6).enumerated() {
            let desk = deskPoint(index: idx, total: total, size: size)
            let state = PixelBotState(peerState: peer.state)
            if reduceMotion || state == .working || state == .waiting {
                let wx = desk.x
                let wy = desk.y + 12
                result.append(WorkerPos(peer: peer, x: wx, y: wy, moving: false, facingLeft: false))
                if peer.id == selectedPeerId {
                    bossTarget = CGPoint(x: min(size.width - 28, wx + 28), y: wy + 6)
                }
            } else {
                let cycle = 7.0 + Double(idx) * 1.9
                let phase = (time + Double(idx) * 3.1).truncatingRemainder(dividingBy: cycle * Double(waypoints.count + 1))
                let leg = Int(phase / cycle)
                let frac = (phase.truncatingRemainder(dividingBy: cycle)) / cycle

                let fromPt = leg == 0 ? CGPoint(x: desk.x, y: desk.y + 12) : waypoints[(leg - 1 + idx) % waypoints.count]
                let toPt = (leg + 1) == (waypoints.count + 1) ? CGPoint(x: desk.x, y: desk.y + 12) : waypoints[(leg + idx) % waypoints.count]

                let moveFrac = min(1.0, frac / 0.65)
                let smooth = moveFrac * moveFrac * (3 - 2 * moveFrac)
                let x = fromPt.x + (toPt.x - fromPt.x) * smooth
                let y = fromPt.y + (toPt.y - fromPt.y) * smooth
                let moving = frac < 0.65 && hypot(toPt.x - fromPt.x, toPt.y - fromPt.y) > 4
                let facingLeft = toPt.x < fromPt.x

                result.append(WorkerPos(peer: peer, x: x, y: y, moving: moving, facingLeft: facingLeft))
                if peer.id == selectedPeerId {
                    bossTarget = CGPoint(x: max(28, min(size.width - 28, x - 28)), y: y + 4)
                }
            }
        }
        return (result, bossTarget)
    }

    private func drawClickPulseRing(in ctx: inout GraphicsContext, at pos: WorkerPos, effect: SpriteClickEffect, time: TimeInterval) {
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
            (-spread, -spread * 0.4), (spread, -spread * 0.4),
            (-spread * 0.6, spread * 0.6), (spread * 0.6, spread * 0.6),
            (0, -spread * 0.8)
        ]
        for (dx, dy) in offsets {
            let rect = CGRect(x: dust.point.x + dx - 2, y: dust.point.y + dy - 2, width: 4, height: 4)
            ctx.fill(Path(rect), with: .color(PixelTheme.surface.opacity(alpha)))
            ctx.stroke(Path(rect), with: .color(PixelTheme.border.opacity(alpha * 0.7)), lineWidth: 1)
        }
    }

    private func drawRoomBackground(in ctx: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        ctx.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: 52)), with: .color(PixelTheme.bg))
        ctx.fill(Path(CGRect(x: 0, y: 49, width: size.width, height: 3)), with: .color(PixelTheme.border))

        let winOffsets: [CGFloat] = [-70, 14]
        for (wIdx, dx) in winOffsets.enumerated() {
            let winX = size.width * 0.5 + dx
            let frameRect = CGRect(x: winX, y: 8, width: 54, height: 30)
            let paneRect = frameRect.insetBy(dx: 3, dy: 3)
            ctx.fill(Path(frameRect), with: .color(PixelTheme.surface))
            ctx.fill(Path(paneRect), with: .color(PixelTheme.worldSky))

            if wIdx == 0 {
                ctx.fill(Path(CGRect(x: paneRect.minX + 4, y: paneRect.minY + 3, width: 7, height: 7)), with: .color(PixelTheme.gold))
            }
            let cloudShift = reduceMotion ? 16 : CGFloat((time * 5 + Double(wIdx) * 14).truncatingRemainder(dividingBy: 32))
            let cx = paneRect.minX + 6 + cloudShift * 0.7
            ctx.fill(Path(CGRect(x: cx, y: paneRect.minY + 12, width: 14, height: 5)), with: .color(PixelTheme.cloud))
            ctx.fill(Path(CGRect(x: cx + 3, y: paneRect.minY + 9, width: 8, height: 4)), with: .color(PixelTheme.cloud))

            ctx.fill(Path(CGRect(x: paneRect.midX - 1.5, y: paneRect.minY, width: 3, height: paneRect.height)), with: .color(PixelTheme.surface))
            ctx.fill(Path(CGRect(x: paneRect.minX, y: paneRect.midY - 1, width: paneRect.width, height: 2)), with: .color(PixelTheme.surface))
            ctx.stroke(Path(frameRect), with: .color(PixelTheme.border), lineWidth: 2)
        }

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

        let rugY = max(145, size.height * 0.54)
        let rugRect = CGRect(x: size.width * 0.5 - 74, y: rugY, width: 148, height: 52)
        ctx.fill(Path(rugRect), with: .color(carpetColor))
        ctx.stroke(Path(rugRect), with: .color(PixelTheme.border), lineWidth: 2)
        ctx.stroke(Path(rugRect.insetBy(dx: 5, dy: 5)), with: .color(PixelTheme.surface.opacity(0.75)), lineWidth: 1.5)
    }

    private func drawProps(in ctx: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        let bx: CGFloat = 12, by: CGFloat = 12
        let shelfRect = CGRect(x: bx, y: by, width: 32, height: 36)
        ctx.fill(Path(shelfRect), with: .color(PixelTheme.woodDark))
        ctx.stroke(Path(shelfRect), with: .color(PixelTheme.border), lineWidth: 2)
        ctx.fill(Path(CGRect(x: bx + 2, y: by + 16, width: 28, height: 3)), with: .color(PixelTheme.wood))
        let bookColors = [PixelTheme.coral, PixelTheme.mint, PixelTheme.sky, PixelTheme.gold, PixelTheme.lavender]
        for i in 0..<5 {
            ctx.fill(Path(CGRect(x: bx + 4 + CGFloat(i) * 5, y: by + 4, width: 4, height: 11)), with: .color(bookColors[i]))
            ctx.fill(Path(CGRect(x: bx + 4 + CGFloat(i) * 5, y: by + 21, width: 4, height: 11)), with: .color(bookColors[(i + 2) % 5]))
        }

        drawPottedPlant(in: &ctx, x: max(56, size.width - 32), y: 24)

        let lowY = max(195, size.height * 0.72)
        let cx: CGFloat = 14, cy: CGFloat = lowY
        let jugRect = CGRect(x: cx + 3, y: cy - 12, width: 12, height: 12)
        ctx.fill(Path(jugRect), with: .color(PixelTheme.worldSky))
        ctx.stroke(Path(jugRect), with: .color(PixelTheme.border), lineWidth: 2)
        ctx.fill(Path(CGRect(x: cx + 5, y: cy - 9, width: 3, height: 6)), with: .color(PixelTheme.cloud))
        let bodyRect = CGRect(x: cx, y: cy, width: 18, height: 22)
        ctx.fill(Path(bodyRect), with: .color(PixelTheme.surface))
        ctx.stroke(Path(bodyRect), with: .color(PixelTheme.border), lineWidth: 2)
        ctx.fill(Path(CGRect(x: cx + 4, y: cy + 5, width: 4, height: 4)), with: .color(PixelTheme.sky))
        ctx.fill(Path(CGRect(x: cx + 10, y: cy + 5, width: 4, height: 4)), with: .color(PixelTheme.coral))
        let drip = (!reduceMotion && Int(time * 3) % 2 == 0) ? 0 : 2
        ctx.fill(Path(CGRect(x: cx + 5, y: cy + 12 + CGFloat(drip), width: 3, height: 3)), with: .color(PixelTheme.glass))

        drawPottedPlant(in: &ctx, x: max(44, size.width - 32), y: lowY)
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

    private func drawDesk(in ctx: inout GraphicsContext, at pt: CGPoint, peer: PeerInfo, selected: Bool, time: TimeInterval) {
        let accent = PixelBotKind(kindString: peer.cli).accentColor
        let deskRect = CGRect(x: pt.x - 24, y: pt.y - 10, width: 48, height: 18)
        ctx.fill(Path(deskRect), with: .color(PixelTheme.woodDark))
        ctx.fill(Path(CGRect(x: pt.x - 22, y: pt.y - 8, width: 44, height: 5)), with: .color(PixelTheme.wood))
        ctx.stroke(Path(deskRect), with: .color(selected ? accent : PixelTheme.border), lineWidth: 2)

        let monRect = CGRect(x: pt.x - 10, y: pt.y - 22, width: 20, height: 14)
        let state = PixelBotState(peerState: peer.state)
        let screenColor: Color = {
            if state == .working {
                return (!reduceMotion && Int(time * 4) % 2 == 0) ? accent : PixelTheme.gold
            } else if state == .waiting {
                return PixelTheme.crimson
            }
            return PixelTheme.glass
        }()
        ctx.fill(Path(monRect), with: .color(PixelTheme.surface))
        ctx.stroke(Path(monRect), with: .color(PixelTheme.border), lineWidth: 1.5)
        ctx.fill(Path(monRect.insetBy(dx: 2.5, dy: 2.5)), with: .color(screenColor))
    }

    private func drawBossAvatar(in ctx: inout GraphicsContext, target: CGPoint, time: TimeInterval) {
        let bob: CGFloat = (!reduceMotion && Int(time * 2) % 2 == 0) ? 0 : -1
        let x = target.x, y = target.y + bob
        ctx.fill(Path(CGRect(x: x - 6, y: y - 18, width: 12, height: 3)), with: .color(PixelTheme.gold))
        ctx.fill(Path(CGRect(x: x - 6, y: y - 21, width: 3, height: 3)), with: .color(PixelTheme.gold))
        ctx.fill(Path(CGRect(x: x - 1, y: y - 21, width: 3, height: 3)), with: .color(PixelTheme.gold))
        ctx.fill(Path(CGRect(x: x + 4, y: y - 21, width: 3, height: 3)), with: .color(PixelTheme.gold))

        let head = CGRect(x: x - 6, y: y - 15, width: 12, height: 11)
        ctx.fill(Path(head), with: .color(PixelTheme.surface))
        ctx.stroke(Path(head), with: .color(PixelTheme.border), lineWidth: 1.5)
        ctx.fill(Path(CGRect(x: x - 4, y: y - 11, width: 2.5, height: 3)), with: .color(PixelTheme.border))
        ctx.fill(Path(CGRect(x: x + 2, y: y - 11, width: 2.5, height: 3)), with: .color(PixelTheme.border))

        let shirt = CGRect(x: x - 7, y: y - 4, width: 14, height: 10)
        ctx.fill(Path(shirt), with: .color(PixelTheme.sky))
        ctx.stroke(Path(shirt), with: .color(PixelTheme.border), lineWidth: 1.5)
    }

    private func drawWalkingWorker(in ctx: inout GraphicsContext, pos: WorkerPos, selected: Bool, time: TimeInterval) {
        let bot = PixelBotKind(kindString: pos.peer.cli)
        let state = PixelBotState(peerState: pos.peer.state)
        let walkStep = (!reduceMotion && pos.moving) ? (Int(time * 6) % 2) : 0
        let hopOffset: CGFloat = {
            guard !reduceMotion, let eff = clickEffect, eff.peerId == pos.peer.id else { return 0 }
            let elapsed = time - eff.startedAt
            if elapsed >= 0 && elapsed < 0.18 { return -5 }
            if elapsed >= 0.18 && elapsed < 0.35 { return -2 }
            return 0
        }()
        let bob: CGFloat = (!reduceMotion && pos.moving)
            ? (walkStep == 0 ? 0 : -2)
            : ((!reduceMotion && state == .working && Int(time * 3) % 2 == 0) ? -1 : 0)
        let x = pos.x
        let y = pos.y + bob + hopOffset

        if selected {
            ctx.stroke(Path(CGRect(x: x - 14, y: pos.y + 4, width: 28, height: 10)), with: .color(PixelTheme.border), lineWidth: 2)
        }

        ctx.fill(Path(CGRect(x: x - 9, y: pos.y + 8, width: 18, height: 4)), with: .color(PixelTheme.border.opacity(0.25)))

        let headRect = CGRect(x: x - 9, y: y - 14, width: 18, height: 14)
        ctx.fill(Path(headRect), with: .color(bot.accentColor))
        ctx.fill(Path(CGRect(x: x - 7, y: y - 12, width: 14, height: 4)), with: .color(bot.highlightColor))
        ctx.stroke(Path(headRect), with: .color(PixelTheme.border), lineWidth: 1.5)

        let eyeShift: CGFloat = pos.facingLeft ? -2 : 0
        ctx.fill(Path(CGRect(x: x - 5 + eyeShift, y: y - 7, width: 3, height: 3)), with: .color(PixelTheme.border))
        ctx.fill(Path(CGRect(x: x + 2 + eyeShift, y: y - 7, width: 3, height: 3)), with: .color(PixelTheme.border))

        let bodyRect = CGRect(x: x - 7, y: y, width: 14, height: 7)
        ctx.fill(Path(bodyRect), with: .color(bot.shadowColor))
        ctx.stroke(Path(bodyRect), with: .color(PixelTheme.border), lineWidth: 1.5)

        let legL: CGFloat = walkStep == 1 ? -2 : 0
        let legR: CGFloat = walkStep == 1 ? 2 : 0
        ctx.fill(Path(CGRect(x: x - 6, y: y + 7 + legL, width: 4, height: 4)), with: .color(PixelTheme.border))
        ctx.fill(Path(CGRect(x: x + 2, y: y + 7 + legR, width: 4, height: 4)), with: .color(PixelTheme.border))

        if state == .working {
            let sx = (!reduceMotion && Int(time * 4) % 2 == 0) ? x - 11 : x + 9
            ctx.fill(Path(CGRect(x: sx, y: y - 20, width: 4, height: 4)), with: .color(PixelTheme.gold))
        } else if state == .waiting {
            ctx.fill(Path(CGRect(x: x - 2, y: y - 25, width: 4, height: 6)), with: .color(PixelTheme.crimson))
            ctx.fill(Path(CGRect(x: x - 2, y: y - 18, width: 4, height: 3)), with: .color(PixelTheme.crimson))
        }
    }
}

// MARK: - Session Roster Card below Studio Floor

private struct StudioSessionCard: View {
    let peer: PeerInfo
    let name: String
    let onOpen: () -> Void
    let onApprove: () -> Void
    let onAssign: () -> Void

    var body: some View {
        let bot = PixelBotKind(kindString: peer.cli)
        let st = PixelTheme.stateLook(peer.state)

        PixelCard(
            borderColor: peer.state == "waiting" ? PixelTheme.crimson : PixelTheme.border,
            padding: 10,
            enableHover: true
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    PixelSpriteView(kind: bot, state: PixelBotState(peerState: peer.state), pixelSize: 2.5)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(name)
                                .font(PixelTheme.mono(13, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                                .lineLimit(1)
                            PixelBadge(peer.cli, color: bot.accentColor)
                            if !peer.pane.isEmpty {
                                PixelBadge(peer.pane, color: PixelTheme.textMuted)
                            }
                        }

                        HStack(spacing: 6) {
                            PixelBadge(st.label, color: st.color, filled: peer.state == "waiting")
                            if let n = peer.openTasks, n > 0 {
                                PixelBadge("\(n) TASK\(n == 1 ? "" : "S")", color: PixelTheme.roomLobby)
                            }
                        }
                    }

                    Spacer(minLength: 4)

                    if peer.state == "waiting" {
                        PixelButton("APPROVE", icon: .check, tone: .accent(PixelTheme.mint), action: onApprove)
                    } else {
                        PixelButton("OPEN", icon: .play, tone: .accent(bot.accentColor), action: onOpen)
                    }
                }

                let preview = (peer.tail?.isEmpty == false ? peer.tail! : (peer.watchdog?.snippet ?? ""))
                if !preview.isEmpty {
                    Text(preview)
                        .font(PixelTheme.mono(9, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.88))
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(PixelTheme.terminalScreen)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
    }
}

// MARK: - Session Sheet (Chat / Terminal, Approve, Nudge, Message Box)

struct SessionSheet: View {
    @ObservedObject var client: AILinkClient
    let peerId: String
    let initialPeer: PeerInfo
    var onAssign: (() -> Void)? = nil

    @State private var output = "Loading..."
    @State private var lines: [AttributedString] = []
    @State private var follow = true
    /// "chat" = the whole conversation (sent by the Mac in pieces), "terminal" = the live screen.
    @State private var mode = "chat"
    @State private var chatPieces: [Int: String] = [:]
    @State private var chatTotal = 0
    @State private var loadingEarlier = false
    @State private var inputText = ""
    @State private var sending = false
    @State private var renaming = false
    @State private var renameText = ""
    @State private var showSendFile = false
    @FocusState private var inputFocused: Bool
    @Environment(\.dismiss) private var dismiss

    private var peer: PeerInfo {
        client.status?.peers.first(where: { $0.id == peerId }) ?? initialPeer
    }

    var body: some View {
        let bot = PixelBotKind(kindString: peer.cli)
        let st = PixelTheme.stateLook(peer.state)

        NavigationStack {
            VStack(spacing: 0) {
                // Header strip
                HStack(spacing: 10) {
                    PixelSpriteView(kind: bot, state: PixelBotState(peerState: peer.state), pixelSize: 2.2)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text(client.displayName(for: peer))
                                .font(PixelTheme.mono(13, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                                .lineLimit(1)
                            PixelBadge(peer.cli, color: bot.accentColor)
                            if !peer.pane.isEmpty {
                                PixelBadge(peer.pane, color: PixelTheme.surface)
                            }
                        }
                        HStack(spacing: 6) {
                            PixelBadge(st.label, color: st.color, filled: peer.state == "waiting")
                            Text(URL(fileURLWithPath: peer.cwd).lastPathComponent)
                                .font(PixelTheme.mono(9, weight: .regular))
                                .foregroundStyle(PixelTheme.textMuted)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)

                    PixelButton("RENAME", tone: .neutral) {
                        renameText = client.displayName(for: peer)
                        renaming = true
                    }

                    PixelButton("×", tone: .neutral) {
                        dismiss()
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(PixelTheme.roomProject)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(PixelTheme.border).frame(height: 2)
                }

                // Prominent Approve bar when waiting
                if peer.state == "waiting" {
                    HStack(spacing: 8) {
                        Text("NEEDS APPROVAL")
                            .font(PixelTheme.mono(10, weight: .heavy))
                            .foregroundStyle(Color.white)
                        Spacer()
                        PixelButton("APPROVE", icon: .check, tone: .accent(PixelTheme.mint)) {
                            Task {
                                await client.nudge(id: peer.id, action: "enter")
                                await refreshCurrent()
                            }
                        }
                        PixelButton("YES (Y)", tone: .accent(PixelTheme.gold)) {
                            Task {
                                await client.nudge(id: peer.id, action: "yes")
                                await refreshCurrent()
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(PixelTheme.crimson)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(PixelTheme.border).frame(height: 2)
                    }
                }

                // Pixel segmented switcher: Chat | Terminal
                HStack(spacing: 8) {
                    modeButton(title: "CHAT", value: "chat")
                    modeButton(title: "TERMINAL", value: "terminal")
                    Spacer()
                    PixelButton("FILE", icon: .folder, tone: .accent(PixelTheme.sky)) {
                        showSendFile = true
                    }
                    if let onAssign {
                        PixelButton("TASK", icon: .plus, tone: .accent(PixelTheme.roomHR)) {
                            onAssign()
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(PixelTheme.bg)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(PixelTheme.border).frame(height: 2)
                }

                // Output screen (dark CRT inside light Pixel HQ so ANSI colors stay vivid)
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            if mode == "chat", let first = chatPieces.keys.min(), first > 0 {
                                Button {
                                    Task { await loadEarlier() }
                                } label: {
                                    Label(loadingEarlier ? "Loading…" : "Earlier messages (\(first) more)", systemImage: "arrow.up.circle")
                                        .font(PixelTheme.mono(10, weight: .bold))
                                        .foregroundStyle(PixelTheme.sky)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(PixelTheme.border)
                                        .overlay(Rectangle().strokeBorder(PixelTheme.sky, lineWidth: 1))
                                }
                                .disabled(loadingEarlier)
                                .frame(maxWidth: .infinity)
                                .padding(.bottom, 8)
                            }
                            ForEach(lines.indices, id: \.self) { i in
                                Text(lines[i])
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            // Bottom marker: while it is on screen we follow new output;
                            // once you scroll up it leaves the screen and following stops.
                            Color.clear
                                .frame(height: 1)
                                .id("bottom")
                                .onAppear { follow = true }
                                .onDisappear { follow = false }
                        }
                        .padding(10)
                        .textSelection(.enabled)
                    }
                    .background(PixelTheme.terminalScreen)
                    #if os(iOS)
                    .scrollDismissesKeyboard(.interactively)
                    #endif
                    .overlay(alignment: .bottomTrailing) {
                        if !follow {
                            PixelButton("LATEST", tone: .accent(PixelTheme.sky)) {
                                follow = true
                                proxy.scrollTo("bottom", anchor: .bottom)
                            }
                            .padding(10)
                        }
                    }
                    .onAppear { lines = renderLines(output) }
                    .onChange(of: output) { _, newValue in
                        lines = renderLines(newValue)
                        if follow {
                            DispatchQueue.main.async { proxy.scrollTo("bottom", anchor: .bottom) }
                        }
                    }
                }

                Rectangle().fill(PixelTheme.border).frame(height: 2)

                // Quick nudge & command controls
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        commandChip("/compact")
                        commandChip("/clear")
                        commandChip("/model")
                        commandChip("/cost")
                        nudgeChip("ENTER") { await client.nudge(id: peer.id, action: "enter"); await refreshCurrent() }
                        nudgeChip("YES (Y)") { await client.nudge(id: peer.id, action: "yes"); await refreshCurrent() }
                        nudgeChip("↑") { await client.nudge(id: peer.id, action: "up"); await refreshCurrent() }
                        nudgeChip("↓") { await client.nudge(id: peer.id, action: "down"); await refreshCurrent() }
                        nudgeChip("ESC") { await client.nudge(id: peer.id, action: "esc"); await refreshCurrent() }

                        PixelButton("CTRL-C", tone: .danger) {
                            Task {
                                await client.nudge(id: peer.id, action: "ctrl-c")
                                await refreshCurrent()
                            }
                        }

                        PixelButton("REFRESH", icon: .refresh, tone: .neutral) {
                            Task { await refreshCurrent() }
                        }

                        Menu {
                            Button("Open /model Picker") { sendModelCommand("/model") }
                            Section("Claude") {
                                Button("Sonnet") { sendModelCommand("/model sonnet") }
                                Button("Opus") { sendModelCommand("/model opus") }
                                Button("Haiku") { sendModelCommand("/model haiku") }
                            }
                            Section("Codex") {
                                Button("GPT-5") { sendModelCommand("/model gpt-5") }
                                Button("o3") { sendModelCommand("/model o3") }
                                Button("o4-mini") { sendModelCommand("/model o4-mini") }
                            }
                            Section("agy") {
                                Button("Auto") { sendModelCommand("/model auto") }
                                Button("Gemini Pro") { sendModelCommand("/model pro") }
                                Button("Gemini Flash") { sendModelCommand("/model flash") }
                            }
                        } label: {
                            Text("MODEL ▾")
                                .font(PixelTheme.mono(10, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(PixelTheme.surface)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                }
                .background(PixelTheme.bg)

                Rectangle().fill(PixelTheme.border).frame(height: 1.5)

                // Message box
                HStack(alignment: .bottom, spacing: 8) {
                    TextField("Type command or message...", text: $inputText, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(PixelTheme.mono(12, weight: .regular))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .lineLimit(1...4)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(PixelTheme.surface)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                        .focused($inputFocused)

                    #if os(iOS)
                    if inputFocused {
                        PixelButton("HIDE", tone: .neutral) {
                            inputFocused = false
                        }
                    }
                    #endif

                    if sending {
                        ProgressView()
                            .controlSize(.small)
                            .tint(PixelTheme.mint)
                    }

                    PixelButton("SEND", icon: .play, tone: .accent(PixelTheme.mint), isDisabled: inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sending) {
                        let text = inputText
                        inputText = ""
                        sendSessionText(text)
                    }
                }
                .padding(10)
                .background(PixelTheme.bg)
            }
            .toolbar(.hidden, for: .navigationBar)
            .task {
                while !Task.isCancelled {
                    await refreshCurrent()
                    try? await Task.sleep(nanoseconds: mode == "chat" ? 3_000_000_000 : 1_500_000_000)
                }
            }
            .alert("Rename Session", isPresented: $renaming) {
                TextField("Name", text: $renameText)
                Button("Save") { client.setCustomName(renameText, for: peer.id) }
                Button("Cancel", role: .cancel) {}
            }
            .sheet(isPresented: $showSendFile) {
                SendFileView(client: client, initialTarget: FileTarget(kind: .session, id: peer.id))
            }
        }
        #if os(macOS)
        .frame(minWidth: 540, minHeight: 460)
        #endif
    }

    private func modeButton(title: String, value: String) -> some View {
        let active = mode == value
        return Button {
            mode = value
            follow = true
            output = mode == "chat" && !chatPieces.isEmpty ? joinedChat() : "Loading..."
            Task { await refreshCurrent() }
        } label: {
            Text(title)
                .font(PixelTheme.mono(10, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(PixelTheme.textPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(active ? PixelTheme.roomHR : PixelTheme.surface)
                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                .background(Rectangle().fill(PixelTheme.shadow).offset(x: active ? 0 : 2, y: active ? 0 : 2))
        }
        .buttonStyle(.plain)
    }

    private func nudgeChip(_ title: String, action: @escaping () async -> Void) -> some View {
        PixelButton(title, tone: .neutral) {
            Task { await action() }
        }
    }

    private func commandChip(_ command: String) -> some View {
        PixelButton(command, tone: .neutral, isDisabled: sending) {
            sendSessionText(command)
        }
    }

    private func sendSessionText(_ rawText: String) {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !sending else { return }
        let isPaneCommand = text.hasPrefix("/") || text.hasPrefix("!")
        if isPaneCommand {
            mode = "terminal"
            follow = true
        }
        sending = true
        SoundFX.play(.hop)
        Task {
            await client.sendPrompt(to: peer.id, text: text, kind: "raw")
            try? await Task.sleep(nanoseconds: isPaneCommand ? 550_000_000 : 300_000_000)
            await refreshCurrent()
            sending = false
        }
    }

    private func refreshCurrent() async {
        if mode == "terminal" {
            let text = await client.fetchPane(id: peer.id)
            if mode == "terminal" { output = text }
            return
        }
        let raw = await client.fetchPane(id: "\(peer.id)-chat-last")
        guard let piece = parseChat(raw) else {
            if chatPieces.isEmpty { output = raw }
            return
        }
        let previousLast = chatTotal - 1
        chatTotal = piece.total
        chatPieces[piece.index] = piece.text
        if piece.index > previousLast, previousLast >= 0, chatPieces[previousLast] != nil {
            Task { _ = await loadPiece(previousLast) }
        }
        if mode == "chat" { output = joinedChat() }
    }

    private func parseChat(_ raw: String) -> (index: Int, total: Int, text: String)? {
        guard raw.hasPrefix("#chat "), let nl = raw.firstIndex(of: "\n") else { return nil }
        let head = raw[raw.index(raw.startIndex, offsetBy: 6)..<nl].split(separator: "/")
        guard head.count == 2, let index = Int(head[0]), let total = Int(head[1]) else { return nil }
        return (index, total, String(raw[raw.index(after: nl)...]))
    }

    private func joinedChat() -> String {
        chatPieces.keys.sorted().compactMap { chatPieces[$0] }.joined(separator: "\n")
    }

    private func loadPiece(_ index: Int) async -> Bool {
        for _ in 0..<8 {
            let raw = await client.fetchPane(id: "\(peer.id)-chat-\(index)")
            if let piece = parseChat(raw), piece.index == index {
                chatPieces[index] = piece.text
                if mode == "chat" { output = joinedChat() }
                return true
            }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
        }
        return false
    }

    private func loadEarlier() async {
        guard let first = chatPieces.keys.min(), first > 0 else { return }
        follow = false
        loadingEarlier = true
        _ = await loadPiece(first - 1)
        loadingEarlier = false
    }

    private func renderLines(_ text: String) -> [AttributedString] {
        var result = ANSIText.lines(text)
        guard mode == "chat" else { return result }
        var inUser = false
        for i in result.indices {
            let line = String(result[i].characters)
            if line.hasPrefix("❯ ") { inUser = true } else if line.hasPrefix("⏺ ") { inUser = false }
            if inUser { result[i].foregroundColor = Color(red: 0.45, green: 0.80, blue: 1.0) }
        }
        return result
    }

    private func sendModelCommand(_ cmd: String) {
        sendSessionText(cmd)
    }
}

// MARK: - Assign Task / Raw Message Sheet

struct IdentifiableFileTarget: Identifiable {
    let id = UUID()
    let target: FileTarget
}

struct AssignSheet: View {
    @ObservedObject var client: AILinkClient
    let peer: PeerInfo
    @State private var text = ""
    @State private var asTask = true
    @State private var sending = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Button {
                        asTask = true
                    } label: {
                        Text("TASK WITH RESULT")
                            .font(PixelTheme.mono(10, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(asTask ? PixelTheme.roomHR : PixelTheme.surface)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                    }
                    .buttonStyle(.plain)

                    Button {
                        asTask = false
                    } label: {
                        Text("JUST TYPE IT")
                            .font(PixelTheme.mono(10, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(!asTask ? PixelTheme.roomLobby : PixelTheme.surface)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                }

                Text(asTask ? "Comes back in Lobby (Tasks) with a summary, files and preview." : "Typed straight into the session, like at the keyboard.")
                    .font(PixelTheme.mono(10, weight: .regular))
                    .foregroundStyle(PixelTheme.textMuted)

                TextEditor(text: $text)
                    .scrollContentBackground(.hidden)
                    .font(PixelTheme.mono(12, weight: .regular))
                    .foregroundStyle(PixelTheme.textPrimary)
                    .padding(10)
                    .background(PixelTheme.surface)
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                    .frame(minHeight: 160)

                HStack {
                    PixelButton("CANCEL", tone: .neutral) { dismiss() }
                    Spacer()
                    PixelButton(asTask ? "ASSIGN" : "SEND", icon: .play, tone: .accent(PixelTheme.mint), isDisabled: text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sending) {
                        sending = true
                        Task {
                            if asTask {
                                await client.assignTask(text: text, to: peer.id)
                            } else {
                                await client.sendPrompt(to: peer.id, text: text, kind: "raw")
                            }
                            sending = false
                            dismiss()
                        }
                    }
                }

                Spacer()
            }
            .padding(16)
            .background(PixelTheme.bg)
            .navigationTitle(client.displayName(for: peer))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
        }
    }
}
