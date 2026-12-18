import SwiftUI

struct LobbyTasksView: View {
    @ObservedObject var client: AILinkClient

    @State private var idea = ""
    @State private var target = "auto"
    @State private var sending = false
    @State private var openedTask: TaskInfo?
    @State private var selectedSitterText: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            RoomBannerStrip(
                doorSign: "1F · LOBBY",
                title: "Reception & Tasks",
                wallColor: PixelTheme.roomLobby
            ) {
                let running = (client.status?.tasks ?? []).filter { $0.status == "running" }.count
                if running > 0 {
                    PixelBadge("\(running) RUNNING", color: PixelTheme.gold, filled: true)
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    PhoneLobbyStage(client: client, onSelectSitter: { msg in
                        selectedSitterText = msg
                    })

                    if let sitterMsg = selectedSitterText {
                        IsoCard(borderColor: PixelTheme.border, backgroundColor: PixelTheme.roomLobby.opacity(0.45), padding: 9) {
                            HStack(spacing: 8) {
                                Text(sitterMsg)
                                    .font(PixelTheme.mono(10, weight: .bold))
                                    .foregroundStyle(PixelTheme.textPrimary)
                                Spacer()
                                Button("×") { selectedSitterText = nil }
                                    .buttonStyle(.plain)
                                    .font(PixelTheme.mono(12, weight: .bold))
                                    .foregroundStyle(PixelTheme.textMuted)
                            }
                        }
                    }

                    composer

                    let tasks = client.status?.tasks ?? []
                    if tasks.isEmpty {
                        PixelEmptyHint(
                            kind: .claude,
                            title: "No tasks yet",
                            text: "Write an idea above. A session builds it and sends back the summary, files, and a preview."
                        )
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("RECENT TASKS (\(tasks.count))")
                                .font(PixelTheme.mono(10, weight: .bold))
                                .tracking(0.5)
                                .foregroundStyle(PixelTheme.textMuted)

                            ForEach(tasks) { t in
                                Button {
                                    openedTask = t
                                } label: {
                                    PixelTaskRow(task: t)
                                }
                                .buttonStyle(PixelRowPressStyle(flashColor: PixelTheme.sky))
                            }
                        }
                    }
                }
                .padding(14)
            }
            .background(PixelTheme.bg)
            #if os(iOS)
            .scrollDismissesKeyboard(.interactively)
            #endif
            .refreshable {
                await client.fetchStatus()
            }
        }
        .navigationTitle("Lobby · Reception")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .sheet(item: $openedTask) { t in
            TaskDetailSheet(client: client, taskId: t.id)
        }
    }

    private var composer: some View {
        IsoCard(borderColor: PixelTheme.border, padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Text("WHAT SHOULD BE MADE?")
                    .font(PixelTheme.mono(11, weight: .bold))
                    .tracking(0.5)
                    .foregroundStyle(PixelTheme.textPrimary)

                ZStack(alignment: .topLeading) {
                    if idea.isEmpty {
                        Text("e.g. A landing page for my bakery with a menu and a map")
                            .font(PixelTheme.mono(11, weight: .regular))
                            .foregroundStyle(PixelTheme.textMuted)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 10)
                    }
                    TextEditor(text: $idea)
                        .scrollContentBackground(.hidden)
                        .font(PixelTheme.mono(12, weight: .regular))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .focused($focused)
                        .padding(6)
                        .frame(minHeight: 104)
                }
                .background(PixelTheme.bg)
                .overlay(Rectangle().strokeBorder(focused ? PixelTheme.sky : PixelTheme.border, lineWidth: 2))

                HStack(spacing: 8) {
                    Menu {
                        Picker("Who", selection: $target) {
                            Label("Auto (least busy)", systemImage: "wand.and.stars").tag("auto")
                            Label("New Claude session", systemImage: "plus.square").tag("new")
                            ForEach(client.status?.peers ?? []) { p in
                                Text("\(client.displayName(for: p)) · \(p.cli)").tag(p.id)
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            PixelIcon(kind: target == "new" ? .plus : .crew, color: PixelTheme.textPrimary, pixelSize: 1.5)
                            Text(targetName.uppercased())
                                .font(PixelTheme.mono(10, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                                .lineLimit(1)
                            Text("▾")
                                .font(PixelTheme.mono(9, weight: .bold))
                                .foregroundStyle(PixelTheme.textMuted)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(PixelTheme.bg)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                    }

                    Spacer()

                    PixelButton(
                        sending ? "SENDING" : "ASSIGN",
                        icon: .play,
                        tone: .accent(PixelTheme.mint),
                        isDisabled: idea.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sending || !client.isConnected
                    ) {
                        let text = idea
                        sending = true
                        focused = false
                        Task {
                            if await client.assignTask(text: text, to: effectiveTarget) != nil {
                                idea = ""
                            }
                            sending = false
                            await client.fetchStatus()
                        }
                    }
                }

                if let msg = client.lastDeliveryMessage {
                    Text(msg)
                        .font(PixelTheme.mono(10, weight: .medium))
                        .foregroundStyle(PixelTheme.textMuted)
                }
            }
        }
    }

    private var effectiveTarget: String {
        if target == "auto" || target == "new" { return target }
        if client.status?.peers.contains(where: { $0.id == target }) == true { return target }
        return "auto"
    }

    private var targetName: String {
        if effectiveTarget == "auto" { return "Auto" }
        if effectiveTarget == "new" { return "New Claude" }
        if let p = client.status?.peers.first(where: { $0.id == effectiveTarget }) { return client.displayName(for: p) }
        return "Auto"
    }
}

private struct PixelTaskRow: View {
    let task: TaskInfo

    private var statusBadge: (label: String, color: Color) {
        switch task.status {
        case "done": return ("DONE", PixelTheme.mint)
        case "running": return ("RUNNING", PixelTheme.gold)
        default: return ("LOST", PixelTheme.crimson)
        }
    }

    var body: some View {
        let badge = statusBadge
        IsoCard(borderColor: PixelTheme.border, padding: 11, enableHover: true) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        PixelBadge(badge.label, color: badge.color, filled: task.status != "done")
                        if let toName = task.toName, !toName.isEmpty {
                            PixelBadge(toName, color: PixelTheme.roomLobby)
                        }
                        Spacer()
                        Text(agoText(task.doneAt ?? task.at))
                            .font(PixelTheme.mono(9, weight: .medium))
                            .foregroundStyle(PixelTheme.textMuted)
                    }

                    Text(task.status == "done" && !(task.summary ?? "").isEmpty ? task.summary! : (task.text ?? task.id))
                        .font(PixelTheme.mono(11, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    if task.status == "done", let t = task.text, !t.isEmpty {
                        Text(t)
                            .font(PixelTheme.mono(9, weight: .regular))
                            .foregroundStyle(PixelTheme.textMuted)
                            .lineLimit(1)
                    }

                    HStack(spacing: 8) {
                        if task.hasPreview == true {
                            PixelBadge("PREVIEW", color: PixelTheme.sky)
                        }
                        if let n = task.files?.count, n > 0 {
                            PixelBadge("\(n) FILE\(n == 1 ? "" : "S")", color: PixelTheme.roomHR)
                        }
                    }
                }

                Text("→")
                    .font(PixelTheme.mono(11, weight: .bold))
                    .foregroundStyle(PixelTheme.textPrimary)
                    .padding(.top, 2)
            }
        }
    }
}

private struct TaskDetailSheet: View {
    @ObservedObject var client: AILinkClient
    let taskId: String
    @State private var preview: Data?
    @State private var celebrate = false
    @Environment(\.dismiss) private var dismiss

    private var task: TaskInfo? {
        client.status?.tasks.first { $0.id == taskId }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if let t = task {
                    VStack(alignment: .leading, spacing: 16) {
                        header(t)

                        if t.status == "done" {
                            if let preview, let img = platformImage(preview) {
                                img.resizable()
                                    .scaledToFit()
                                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                                    .background(Rectangle().fill(PixelTheme.shadow).offset(x: 3, y: 3))
                                    .scaleEffect(celebrate ? 1 : 0.96)
                                    .opacity(celebrate ? 1 : 0)
                                    .onAppear { withAnimation(.spring(response: 0.45, dampingFraction: 0.72)) { celebrate = true } }
                            } else if t.hasPreview == true {
                                IsoCard(borderColor: PixelTheme.border, padding: 20) {
                                    HStack(spacing: 10) {
                                        ProgressView()
                                        Text("LOADING PREVIEW…")
                                            .font(PixelTheme.mono(10, weight: .bold))
                                            .foregroundStyle(PixelTheme.textMuted)
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                            }

                            if let urls = t.urls, !urls.isEmpty {
                                section("LINKS") {
                                    VStack(alignment: .leading, spacing: 6) {
                                        ForEach(urls, id: \.self) { u in
                                            if let url = URL(string: u) {
                                                Link(destination: url) {
                                                    Text(u)
                                                        .font(PixelTheme.mono(11, weight: .bold))
                                                        .foregroundStyle(PixelTheme.sky)
                                                        .lineLimit(1)
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            if let files = t.files, !files.isEmpty {
                                section("FILES ON MAC") {
                                    VStack(alignment: .leading, spacing: 6) {
                                        ForEach(files, id: \.self) { f in
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text((f as NSString).lastPathComponent)
                                                    .font(PixelTheme.mono(11, weight: .bold))
                                                    .foregroundStyle(PixelTheme.textPrimary)
                                                Text(f)
                                                    .font(PixelTheme.mono(9, weight: .regular))
                                                    .foregroundStyle(PixelTheme.textMuted)
                                                    .lineLimit(1)
                                                    .truncationMode(.head)
                                            }
                                        }
                                    }
                                }
                            }

                            if let notes = t.notes, !notes.isEmpty {
                                section("NOTES") {
                                    Text(notes)
                                        .font(PixelTheme.mono(11, weight: .regular))
                                        .foregroundStyle(PixelTheme.textPrimary)
                                }
                            }
                        }

                        section("THE IDEA") {
                            Text(t.text ?? "")
                                .font(PixelTheme.mono(11, weight: .regular))
                                .foregroundStyle(PixelTheme.textPrimary)
                        }

                        if let tail = t.tail, !tail.isEmpty {
                            section("LAST SCREEN") {
                                Text(tail)
                                    .font(PixelTheme.mono(10, weight: .regular))
                                    .foregroundStyle(Color.white.opacity(0.9))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(10)
                                    .background(PixelTheme.terminalScreen)
                                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    .padding(16)
                } else {
                    PixelEmptyHint(
                        kind: .other,
                        title: "Task not found",
                        text: "It may have scrolled off the recent list."
                    )
                    .padding(16)
                }
            }
            .background(PixelTheme.bg)
            .navigationTitle("Task")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .task {
                while !Task.isCancelled, preview == nil {
                    if task?.hasPreview == true { preview = await client.fetchPreview(taskId: taskId) }
                    if preview != nil { break }
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                }
            }
        }
    }

    private func header(_ t: TaskInfo) -> some View {
        let color = t.status == "done" ? PixelTheme.mint : t.status == "running" ? PixelTheme.gold : PixelTheme.crimson
        let label = t.status == "done" ? "FINISHED" : t.status == "running" ? "IN PROGRESS" : "DID NOT FINISH"

        return IsoCard(borderColor: color, padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    PixelBadge(label, color: color, filled: true)
                    if let name = t.toName, !name.isEmpty {
                        PixelBadge(name, color: PixelTheme.roomLobby)
                    }
                    Spacer()
                    Text(agoText(t.doneAt ?? t.at))
                        .font(PixelTheme.mono(9, weight: .medium))
                        .foregroundStyle(PixelTheme.textMuted)
                }
                Text(t.status == "done" && !(t.summary ?? "").isEmpty ? t.summary! : (t.text ?? ""))
                    .font(PixelTheme.mono(13, weight: .bold))
                    .foregroundStyle(PixelTheme.textPrimary)
                if t.status == "running" {
                    ProgressView().progressViewStyle(.linear).tint(color)
                }
            }
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder content: @escaping () -> C) -> some View {
        IsoCard(borderColor: PixelTheme.border, padding: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(PixelTheme.mono(9, weight: .bold))
                    .foregroundStyle(PixelTheme.textMuted)
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Lobby Receptionist AI Assistant + Waiting Staff + Walking Visitors (CONTRACT §20)

private struct LobbySitter: Identifiable {
    let id: String
    let name: String
    let cli: String
    let state: PixelBotState
    let detail: String
}

private struct PhoneLobbyStage: View {
    @ObservedObject var client: AILinkClient
    var onSelectSitter: (String) -> Void = { _ in }

    @AppStorage(ViewStyle.key) private var viewStyle: String = ViewStyle.iso
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var asking = false
    @State private var question = ""
    @State private var sending = false
    @State private var sentNote: String?
    @State private var askError: String?
    @FocusState private var askFocused: Bool

    private var allStudioWorkers: [(studio: String, worker: OfficeStudioWorker)] {
        client.studios.flatMap { s in s.workers.map { (s.name, $0) } }
    }

    private var workingCount: Int {
        let studioWorking = allStudioWorkers.filter { $0.worker.state == "working" }.count
        let peerWorking = (client.status?.peers ?? []).filter { $0.state == "working" }.count
        return max(studioWorking, peerWorking)
    }

    private var waitingCount: Int {
        let studioWaiting = allStudioWorkers.filter { $0.worker.state == "waiting" }.count
        let peerWaiting = (client.status?.peers ?? []).filter { $0.state == "waiting" }.count
        return max(studioWaiting, peerWaiting)
    }

    private var greetings: [String] {
        var g = ["Hi! I'm your assistant.", "Tap me to ask!", "Need something done?"]
        if waitingCount > 0 {
            g.insert("\(waitingCount) worker\(waitingCount == 1 ? "" : "s") waiting!", at: 1)
        } else if workingCount > 0 {
            g.insert("\(workingCount) working upstairs.", at: 1)
        }
        return g
    }

    private var sitters: [LobbySitter] {
        var out: [LobbySitter] = []
        let orderedWorkers = allStudioWorkers.filter { $0.worker.state == "waiting" }
            + allStudioWorkers.filter { $0.worker.state != "working" && $0.worker.state != "waiting" }
        for item in orderedWorkers {
            let st = PixelBotState(peerState: item.worker.state)
            let label = item.worker.state == "waiting" ? "waiting for you" : "idle in \(item.studio)"
            out.append(LobbySitter(
                id: "w-\(item.studio)-\(item.worker.name)",
                name: item.worker.name,
                cli: item.worker.cli,
                state: st,
                detail: "\(item.worker.name) (\(item.worker.cli)) · \(label)"
            ))
        }
        if out.count < 4, let peers = client.status?.peers {
            let orderedPeers = peers.filter { $0.state == "waiting" }
                + peers.filter { $0.state != "working" && $0.state != "waiting" }
            for p in orderedPeers where !out.contains(where: { $0.name == p.name }) {
                let st = PixelBotState(peerState: p.state)
                out.append(LobbySitter(
                    id: "p-\(p.id)",
                    name: client.displayName(for: p),
                    cli: p.cli,
                    state: st,
                    detail: "\(client.displayName(for: p)) (\(p.cli)) · \(p.state ?? "idle")"
                ))
            }
        }
        return Array(out.prefix(4))
    }

    var body: some View {
        VStack(spacing: 8) {
            if ViewStyle.isIso(viewStyle) {
                stage
            } else {
                flatReceptionist
            }
            if asking {
                askBox
            }
        }
    }

    private func toggleAsk() {
        asking.toggle()
        if asking {
            DispatchQueue.main.async { askFocused = true }
        }
    }

    private func sendQuestion() {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !sending else { return }
        guard client.isConnected else {
            askError = "Connect to your Mac in Settings first."
            return
        }
        sending = true
        askError = nil
        askFocused = false
        let hasBoss = allStudioWorkers.contains(where: { $0.worker.isBoss }) || !(client.status?.boss ?? []).isEmpty
        let idlePeer = client.status?.peers.first(where: { $0.state != "working" })
        let fallbackPeer = client.status?.peers.first

        Task {
            if hasBoss {
                if await client.sendBossGoal(trimmed) {
                    sentNote = "✓ Sent to Boss Office. Check Boss for progress."
                    question = ""
                } else {
                    askError = client.lastDeliveryMessage ?? "Could not reach Boss."
                }
            } else if let peer = idlePeer ?? fallbackPeer {
                await client.sendPrompt(to: peer.id, text: trimmed, kind: "say")
                sentNote = "✓ Sent to \(client.displayName(for: peer))."
                question = ""
            } else if await client.assignTask(text: trimmed, to: "auto") != nil {
                sentNote = "✓ Sent to an auto worker."
                question = ""
                await client.fetchStatus()
            } else {
                askError = "No boss or active worker available yet."
            }
            sending = false
        }
    }

    private var askBox: some View {
        IsoCard(borderColor: PixelTheme.border, backgroundColor: PixelTheme.surfaceHover, padding: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("🛎").font(.system(size: 12))
                    Text("ASK RECEPTION")
                        .font(PixelTheme.mono(10, weight: .heavy))
                        .tracking(0.5)
                        .foregroundStyle(PixelTheme.textPrimary)
                    Spacer()
                    Button("×") { asking = false }
                        .buttonStyle(.plain)
                        .font(PixelTheme.mono(14, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                }

                HStack(spacing: 8) {
                    TextField("Ask the Boss or an idle worker…", text: $question)
                        .textFieldStyle(.plain)
                        .font(PixelTheme.mono(11, weight: .medium))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(PixelTheme.bg)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                        .focused($askFocused)
                        .onSubmit { sendQuestion() }

                    PixelButton(sending ? "…" : "SEND", icon: .play, tone: .accent(PixelTheme.mint), isDisabled: sending || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                        sendQuestion()
                    }
                }

                if let askError {
                    Text(askError)
                        .font(PixelTheme.mono(10, weight: .bold))
                        .foregroundStyle(PixelTheme.crimson)
                } else if let sentNote {
                    Text(sentNote)
                        .font(PixelTheme.mono(10, weight: .medium))
                        .foregroundStyle(PixelTheme.textMuted)
                } else {
                    Text("Routes to the Boss, or an idle worker if no Boss is hired.")
                        .font(PixelTheme.mono(9, weight: .regular))
                        .foregroundStyle(PixelTheme.textMuted)
                }
            }
        }
    }

    private func speechBubble(_ text: String) -> some View {
        VStack(spacing: 0) {
            Text(text)
                .font(PixelTheme.mono(8.5, weight: .bold))
                .foregroundStyle(PixelTheme.textPrimary)
                .lineLimit(1)
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background(PixelTheme.surface)
                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                .background(Rectangle().fill(PixelTheme.shadow).offset(x: 2, y: 2))
            Rectangle().fill(PixelTheme.border).frame(width: 4, height: 3)
        }
    }

    private var flatReceptionist: some View {
        IsoCard(borderColor: PixelTheme.border, backgroundColor: PixelTheme.roomLobby.opacity(0.6), padding: 10) {
            HStack(spacing: 10) {
                Button(action: toggleAsk) {
                    PhoneMascotSpriteView(pixelSize: 2.5)
                }
                .buttonStyle(.plain)
                speechBubble(greetings[0])
                Spacer()
                PixelButton("ASK", icon: .play, tone: .accent(PixelTheme.gold), action: toggleAsk)
            }
        }
    }

    private var stage: some View {
        let currentSitters = sitters
        return IsoStage(
            floor: CGSize(width: 260, height: 120),
            wallHeight: 54,
            wall: PixelTheme.roomLobby,
            floorColor: PixelTheme.wood,
            height: 214,
            animated: true,
            draw: { ctx, iso, _ in
                drawLobbyBackdrop(in: &ctx, iso: iso)
            },
            overlay: { iso in
                lobbyOverlay(iso: iso, sitters: currentSitters)
            }
        )
    }

    private func drawLobbyBackdrop(in ctx: inout GraphicsContext, iso: Iso) {
        var bw = ctx
        bw.concatenate(iso.backWallAffine(y0: 0, height: 54))
        for ux in [22.0, 190.0] {
            let win = CGRect(x: ux, y: 10, width: 44, height: 28)
            bw.fill(Path(win), with: .color(PixelTheme.worldSky))
            bw.fill(Path(CGRect(x: win.midX - 1, y: win.minY, width: 2, height: win.height)), with: .color(PixelTheme.surface))
            bw.fill(Path(CGRect(x: win.minX, y: win.midY - 1, width: win.width, height: 2)), with: .color(PixelTheme.surface))
            bw.stroke(Path(win), with: .color(PixelTheme.border), lineWidth: 2.5)
        }
        let sign = CGRect(x: 92, y: 9, width: 76, height: 15)
        bw.fill(Path(sign), with: .color(PixelTheme.surface))
        bw.stroke(Path(sign), with: .color(PixelTheme.border), lineWidth: 2.5)
        ctx.draw(Text("RECEPTION").font(PixelTheme.mono(9, weight: .heavy)).foregroundColor(PixelTheme.textPrimary),
                 at: iso.project(130, 0, 54 - 16.5), anchor: .center)

        // Rug + sofas + coffee table
        iso.slab(&ctx, CGRect(x: 66, y: 58, width: 128, height: 52), h: 1.5, color: PixelTheme.lavender.opacity(0.55), lineWidth: 1.25)
        for sx in [12.0, 192.0] {
            iso.box(&ctx, x: sx, y: 72, w: 56, d: 7, h: 22, color: PixelTheme.coral)
            iso.box(&ctx, x: sx, y: 79, w: 56, d: 20, h: 8, color: PixelTheme.coral, topColor: Color(hex: 0xFF8A78))
            iso.box(&ctx, x: sx - 4, y: 76, w: 6, d: 23, h: 14, color: Color(hex: 0xD94836), lineWidth: 1.5)
            iso.box(&ctx, x: sx + 54, y: 76, w: 6, d: 23, h: 14, color: Color(hex: 0xD94836), lineWidth: 1.5)
        }
        iso.box(&ctx, x: 106, y: 82, w: 48, d: 14, h: 7, color: PixelTheme.woodDark, topColor: PixelTheme.wood)
        iso.box(&ctx, x: 116, y: 85, w: 9, d: 7, h: 4, color: PixelTheme.surface, z: 7, lineWidth: 1)

        // Corner plants + EXIT / IN doors
        for px in [4.0, 246.0] {
            iso.box(&ctx, x: px, y: 8, w: 12, d: 12, h: 8, color: PixelTheme.coral, lineWidth: 1.5)
            iso.box(&ctx, x: px - 2, y: 6, w: 16, d: 16, h: 12, color: PixelTheme.plant, z: 8, lineWidth: 1.5, topColor: PixelTheme.mint)
        }
        for (dx, label) in [(8.0, "EXIT"), (252.0, "IN")] {
            let foot = iso.project(dx, 96)
            let frame = CGRect(x: foot.x - 10, y: foot.y - 40, width: 20, height: 40)
            ctx.fill(Path(frame), with: .color(PixelTheme.woodDark))
            ctx.stroke(Path(frame), with: .color(PixelTheme.border), lineWidth: 2)
            let door = frame.insetBy(dx: 3, dy: 4).offsetBy(dx: 0, dy: 2)
            ctx.fill(Path(door), with: .color(PixelTheme.roomHR.opacity(0.9)))
            ctx.stroke(Path(door), with: .color(PixelTheme.border), lineWidth: 1.5)
            ctx.draw(Text(label).font(PixelTheme.mono(6.5, weight: .heavy)).foregroundColor(PixelTheme.textPrimary),
                     at: CGPoint(x: foot.x, y: frame.minY - 6), anchor: .center)
        }
    }

    private func lobbyOverlay(iso: Iso, sitters: [LobbySitter]) -> some View {
        let rp = iso.project(130, 36)
        return ZStack {
            // Waiting/idle workers seated on the two sofas
            ForEach(Array(sitters.enumerated()), id: \.element.id) { i, w in
                let sofaX: CGFloat = i < 2 ? 12 : 192
                let slot = CGFloat(i % 2)
                let p = iso.project(sofaX + 14 + slot * 26, 90)
                Button {
                    onSelectSitter(w.detail)
                } label: {
                    PixelSpriteView(kind: PixelBotKind(kindString: w.cli), state: w.state, pixelSize: 1.8)
                }
                .buttonStyle(.plain)
                .position(x: p.x, y: p.y - 11)
            }

            // Visitors walking in/out through the doors
            if !reduceMotion {
                TimelineView(.periodic(from: .now, by: 0.1)) { tl in
                    let t = tl.date.timeIntervalSinceReferenceDate
                    ZStack {
                        ForEach(0..<2, id: \.self) { v in
                            let phase = ((t / 18) + Double(v) * 0.5).truncatingRemainder(dividingBy: 1)
                            let (fx, fy, op) = visitorPath(phase, mirrored: v == 1)
                            let p = iso.project(fx, fy)
                            let bob: CGFloat = (phase > 0.4 && phase < 0.58) ? 0 : (Int(t * 5) % 2 == 0 ? -1.5 : 0)
                            PixelSpriteView(kind: v == 0 ? .other : .agy, state: .idle, pixelSize: 1.8)
                                .opacity(op)
                                .position(x: p.x, y: p.y - 11 + bob)
                        }
                    }
                    .allowsHitTesting(false)
                }
            }

            // Receptionist AI assistant + speech bubble behind the desk
            TimelineView(.periodic(from: .now, by: 3)) { tl in
                let g = greetings
                let idx = Int(tl.date.timeIntervalSinceReferenceDate / 3) % max(1, g.count)
                speechBubble(g[idx])
                    .position(x: rp.x, y: rp.y - 52)
                    .allowsHitTesting(false)
            }
            Button(action: toggleAsk) {
                PhoneMascotSpriteView(pixelSize: 2.1, animate: !reduceMotion)
            }
            .buttonStyle(.plain)
            .position(x: rp.x, y: rp.y - 14)

            // Front desk drawn over the receptionist so the bot stands behind it
            Canvas { ctx, _ in
                iso.box(&ctx, x: 90, y: 40, w: 80, d: 14, h: 15, color: PixelTheme.woodDark, topColor: PixelTheme.wood)
                iso.box(&ctx, x: 108, y: 42, w: 16, d: 3, h: 10, color: PixelTheme.surface, z: 15, lineWidth: 1.5)
                iso.box(&ctx, x: 142, y: 44, w: 14, d: 6, h: 2, color: PixelTheme.gold, z: 15, lineWidth: 1.25)
                let bell = iso.project(160, 47, 19)
                ctx.fill(Path(ellipseIn: CGRect(x: bell.x - 3, y: bell.y - 3, width: 6, height: 5)), with: .color(PixelTheme.gold))
                ctx.stroke(Path(ellipseIn: CGRect(x: bell.x - 3, y: bell.y - 3, width: 6, height: 5)), with: .color(PixelTheme.border), lineWidth: 1)
                let plate = iso.project(130, 54, 7.5)
                ctx.draw(Text("ASK ME").font(PixelTheme.mono(6.5, weight: .heavy)).foregroundColor(PixelTheme.surface), at: plate, anchor: .center)
            }
            .allowsHitTesting(false)
        }
    }

    private func visitorPath(_ p: Double, mirrored: Bool) -> (CGFloat, CGFloat, Double) {
        let start = CGPoint(x: 14, y: 106), desk = CGPoint(x: 130, y: 66), end = CGPoint(x: 248, y: 106)
        func lerp(_ a: CGPoint, _ b: CGPoint, _ f: Double) -> CGPoint {
            CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
        }
        var pt: CGPoint
        var op = 1.0
        if p < 0.4 {
            let f = p / 0.4
            pt = lerp(start, desk, f); op = min(1, f * 8)
        } else if p < 0.58 {
            pt = desk
        } else {
            let f = (p - 0.58) / 0.42
            pt = lerp(desk, end, f); op = min(1, (1 - f) * 8)
        }
        if mirrored { pt.x = 260 - pt.x }
        return (pt.x, pt.y, op)
    }
}

/// 16x16 pixel-art receptionist robot-cat mascot wearing a tie.
private struct PhoneMascotSpriteView: View {
    let pixelSize: CGFloat
    var animate: Bool = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let grid: [String] = [
        ".......OO.......",
        ".......AO.......",
        "..OO...OO...OO..",
        ".OGGOOOOOOOGGO..",
        ".OGGGGGGGGGGGGO.",
        ".OGGGGGGGGGGGGO.",
        "OOGGEGGGGGGGEGOO",
        ".OGGPCCCCCCPGGO.",
        "OOGGCCCCCCCCGGOO",
        ".OOGCCCCCCCCGOO.",
        "..OOWWWTWWWWWOO.",
        "..OGGGTTTGGGGGO.",
        "..OGGGTTTGGGGGO.",
        "..OGGGGTGGGGGO..",
        "...OOOGGGOOOO...",
        "...OO.....OO...."
    ]

    var body: some View {
        if animate && !reduceMotion {
            TimelineView(.periodic(from: .now, by: 0.45)) { context in
                let tick = Int(context.date.timeIntervalSinceReferenceDate / 0.45)
                Canvas { canvas, _ in
                    draw(in: &canvas, tick: tick)
                }
                .frame(width: 16 * pixelSize, height: 18 * pixelSize)
            }
            .accessibilityHidden(true)
        } else {
            Canvas { canvas, _ in
                draw(in: &canvas, tick: 0)
            }
            .frame(width: 16 * pixelSize, height: 18 * pixelSize)
            .accessibilityHidden(true)
        }
    }

    private func draw(in context: inout GraphicsContext, tick: Int) {
        let isBlinking = animate && !reduceMotion && (tick % 7 == 0)
        let bobY = (animate && !reduceMotion && (tick % 2 == 1)) ? 1 : 0
        let baseY = 1 + bobY
        for row in 0..<16 {
            let chars = Array(Self.grid[row])
            for col in 0..<16 {
                guard let color = colorFor(chars[col], isBlinking: isBlinking) else { continue }
                context.fill(Path(CGRect(x: CGFloat(col) * pixelSize, y: CGFloat(baseY + row) * pixelSize, width: pixelSize, height: pixelSize)), with: .color(color))
            }
        }
    }

    private func colorFor(_ ch: Character, isBlinking: Bool) -> Color? {
        switch ch {
        case ".": return nil
        case "O": return PixelTheme.border
        case "G": return PixelTheme.gold
        case "C": return PixelTheme.bg
        case "W": return PixelTheme.surface
        case "T": return PixelTheme.coral
        case "P": return Color(hex: 0xFF9E91)
        case "A": return PixelTheme.sky
        case "E": return isBlinking ? PixelTheme.gold : PixelTheme.border
        default: return nil
        }
    }
}
