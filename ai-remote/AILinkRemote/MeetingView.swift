import SwiftUI

struct MeetingView: View {
    @ObservedObject var client: AILinkClient

    @State private var selectedRoomId: String?
    @State private var showNewMeeting = false
    @State private var sayDraft = ""
    @State private var isSending = false
    @FocusState private var sayFocused: Bool
    @AppStorage(ViewStyle.key) private var viewStyle: String = ViewStyle.iso

    private var rooms: [RoomSummary] {
        client.status?.rooms ?? []
    }

    private var activeRoom: RoomSummary? {
        if let id = selectedRoomId, let found = rooms.first(where: { $0.id == id }) {
            return found
        }
        return rooms.first
    }

    var body: some View {
        VStack(spacing: 0) {
            RoomBannerStrip(
                doorSign: "3F · MEETING",
                title: "Meeting Room",
                wallColor: PixelTheme.roomMeeting
            ) {
                PixelButton("NEW MEETING", icon: .plus, tone: .accent(PixelTheme.lavender)) {
                    showNewMeeting = true
                }
            }

            if rooms.isEmpty {
                ScrollView {
                    PixelEmptyHint(
                        kind: .agy,
                        title: "No meetings yet",
                        text: "Start a meeting with your tmux sessions to discuss, debate, review, or make a decision.",
                        buttonTitle: "NEW MEETING",
                        buttonTone: .accent(PixelTheme.lavender)
                    ) {
                        showNewMeeting = true
                    }
                    .padding(14)
                }
                .background(PixelTheme.bg)
                .refreshable { await client.fetchStatus() }
            } else {
                VStack(spacing: 0) {
                    roomsListStrip

                    Rectangle().fill(PixelTheme.border).frame(height: 2)

                    if let room = activeRoom {
                        ScrollViewReader { proxy in
                            ScrollView {
                                VStack(alignment: .leading, spacing: 12) {
                                    roomHeaderCard(room)
                                    meetingTableCard(room)

                                    if let decision = room.decision, !decision.isEmpty {
                                        decisionCard(decision)
                                    }

                                    transcriptCard(room)

                                    Color.clear
                                        .frame(height: 1)
                                        .id("transcript-bottom")
                                }
                                .padding(14)
                            }
                            .background(PixelTheme.bg)
                            #if os(iOS)
                            .scrollDismissesKeyboard(.interactively)
                            #endif
                            .refreshable { await client.fetchStatus() }
                            .onChange(of: room.messages.count) { _, _ in
                                withAnimation(.easeOut(duration: 0.15)) {
                                    proxy.scrollTo("transcript-bottom", anchor: .bottom)
                                }
                            }
                        }

                        if room.status != "done" {
                            sayBar(for: room)
                        }
                    }
                }
            }
        }
        .navigationTitle("Meetings")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .sheet(isPresented: $showNewMeeting) {
            NewMeetingSheet(client: client) {
                selectedRoomId = client.status?.rooms?.first?.id
            }
        }
    }

    // MARK: - Rooms List Strip

    private var roomsListStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(rooms) { room in
                    let isSelected = activeRoom?.id == room.id
                    Button {
                        selectedRoomId = room.id
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 5) {
                                PixelBadge(room.mode, color: PixelTheme.lavender, filled: true)
                                PixelBadge(room.status, color: statusColor(room.status), filled: room.status == "running")
                                if room.turns > 0 {
                                    Text("\(room.turn)/\(room.turns)")
                                        .font(PixelTheme.mono(9, weight: .bold))
                                        .foregroundStyle(PixelTheme.textMuted)
                                }
                            }
                            Text(room.topic.isEmpty ? room.id : room.topic)
                                .font(PixelTheme.mono(11, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                                .lineLimit(1)
                            HStack(spacing: 4) {
                                ForEach(room.members.prefix(4)) { m in
                                    Rectangle()
                                        .fill(PixelTheme.cliColor(m.cli))
                                        .frame(width: 7, height: 7)
                                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                                }
                                Spacer(minLength: 4)
                                Text(agoText(room.updatedAt))
                                    .font(PixelTheme.mono(8, weight: .medium))
                                    .foregroundStyle(PixelTheme.textMuted)
                            }
                        }
                        .padding(9)
                        .frame(width: 210, alignment: .leading)
                        .background(isSelected ? PixelTheme.roomMeeting.opacity(0.45) : PixelTheme.surface)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: isSelected ? 2.5 : 1.5))
                        .background(Rectangle().fill(PixelTheme.shadow).offset(x: isSelected ? 3 : 2, y: isSelected ? 3 : 2))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .background(PixelTheme.bg)
    }

    // MARK: - Room Details

    private func roomHeaderCard(_ room: RoomSummary) -> some View {
        let isRunning = room.status == "running"
        let speaking = room.speaking ?? ""

        return IsoCard(borderColor: PixelTheme.border, padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text(room.topic.isEmpty ? room.id : room.topic)
                    .font(PixelTheme.mono(14, weight: .heavy))
                    .foregroundStyle(PixelTheme.textPrimary)

                HStack(spacing: 6) {
                    PixelBadge(room.mode, color: PixelTheme.lavender, filled: true)
                    PixelBadge(room.status, color: statusColor(room.status), filled: isRunning)
                    if room.turns > 0 {
                        PixelBadge("TURN \(room.turn)/\(room.turns)", color: PixelTheme.sky)
                    }
                    Spacer()
                    if room.status != "done" {
                        PixelButton("STOP", icon: .stop, tone: .danger, isDisabled: isSending) {
                            isSending = true
                            Task {
                                _ = await client.roomAction(action: "stop", room: room.id)
                                isSending = false
                            }
                        }
                    }
                }

                if isRunning && !speaking.isEmpty {
                    let spCli = room.members.first(where: { $0.name == speaking })?.cli ?? speaking
                    HStack(spacing: 6) {
                        Text("SPEAKING:")
                            .font(PixelTheme.mono(9, weight: .bold))
                            .foregroundStyle(PixelTheme.textMuted)
                        Rectangle()
                            .fill(PixelTheme.cliColor(spCli))
                            .frame(width: 8, height: 8)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                        Text(speaking)
                            .font(PixelTheme.mono(10, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                    }
                }

                if let plan = room.plan, !plan.isEmpty {
                    HStack(spacing: 5) {
                        PixelIcon(kind: .folder, color: PixelTheme.textMuted, pixelSize: 1.4)
                        Text(plan)
                            .font(PixelTheme.mono(9, weight: .regular))
                            .foregroundStyle(PixelTheme.textMuted)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }
            }
        }
    }

    private func meetingTableCard(_ room: RoomSummary) -> some View {
        let isRunning = room.status == "running"
        let speaking = room.speaking ?? ""

        return IsoCard(borderColor: PixelTheme.border, padding: 12) {
            VStack(spacing: 10) {
                Text("CONFERENCE TABLE")
                    .font(PixelTheme.mono(9, weight: .bold))
                    .tracking(0.5)
                    .foregroundStyle(PixelTheme.textMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if room.members.isEmpty {
                    Text("No members listed")
                        .font(PixelTheme.mono(10, weight: .regular))
                        .foregroundStyle(PixelTheme.textMuted)
                } else if ViewStyle.isIso(viewStyle) {
                    meetingStage(room, isRunning: isRunning, speaking: speaking)
                    FlowNames(members: room.members, speaking: isRunning ? speaking : "")
                } else {
                    // Members seated around the pixel conference table; speaking sprite bounces (.working)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(room.members) { member in
                                let kind = PixelBotKind(kindString: member.cli)
                                let isSpeaking = isRunning && speaking == member.name
                                VStack(spacing: 4) {
                                    PixelSpriteView(kind: kind, state: isSpeaking ? .working : .idle, pixelSize: 2.5)
                                        .offset(y: isSpeaking ? -3 : 0)
                                    Text(member.name)
                                        .font(PixelTheme.mono(9, weight: .bold))
                                        .foregroundStyle(PixelTheme.textPrimary)
                                        .lineLimit(1)
                                    if !member.pane.isEmpty {
                                        Text(member.pane)
                                            .font(PixelTheme.mono(8, weight: .medium))
                                            .foregroundStyle(PixelTheme.textMuted)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(isSpeaking ? kind.accentColor.opacity(0.32) : PixelTheme.bg)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: isSpeaking ? 2 : 1.5))
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }

                    // Pixel wooden conference table below the members
                    ZStack {
                        Rectangle()
                            .fill(PixelTheme.wood)
                            .frame(height: 18)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                        HStack(spacing: 18) {
                            Rectangle().fill(PixelTheme.surface).frame(width: 14, height: 6).overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                            Rectangle().fill(PixelTheme.roomHR).frame(width: 10, height: 6).overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                            Rectangle().fill(PixelTheme.surface).frame(width: 14, height: 6).overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                        }
                    }
                }
            }
        }
    }

    /// Angled 2D conference room: members stand around the table, the speaking one bounces.
    private func meetingStage(_ room: RoomSummary, isRunning: Bool, speaking: String) -> some View {
        let slots: [CGPoint] = [CGPoint(x: 52, y: 84), CGPoint(x: 78, y: 86), CGPoint(x: 104, y: 84), CGPoint(x: 52, y: 22),
                                CGPoint(x: 78, y: 20), CGPoint(x: 104, y: 22), CGPoint(x: 26, y: 56), CGPoint(x: 132, y: 56)]
        let members = Array(room.members.prefix(slots.count))
        return IsoStage(floor: CGSize(width: 160, height: 106), wallHeight: 40, wall: PixelTheme.roomMeeting, floorColor: PixelTheme.wood, height: 190, animated: true,
                        draw: { ctx, iso, t in
            var bw = ctx
            bw.concatenate(iso.backWallAffine(y0: 0, height: 40))
            let board = CGRect(x: 50, y: 7, width: 60, height: 26)
            bw.fill(Path(board), with: .color(PixelTheme.surface))
            bw.fill(Path(CGRect(x: board.minX + 6, y: board.minY + 7, width: 26, height: 2)), with: .color(PixelTheme.sky))
            bw.fill(Path(CGRect(x: board.minX + 6, y: board.minY + 13, width: 38, height: 2)), with: .color(PixelTheme.coral))
            bw.stroke(Path(board), with: .color(PixelTheme.border), lineWidth: 2.5)
            iso.box(&ctx, x: 40, y: 38, w: 80, d: 30, h: 9, color: PixelTheme.woodDark, topColor: PixelTheme.wood)
            iso.box(&ctx, x: 72, y: 48, w: 14, d: 10, h: 2, color: PixelTheme.surface, z: 9, lineWidth: 1)
            for s in slots.prefix(members.count) {
                // chair behind each member
                iso.box(&ctx, x: s.x - 5, y: s.y - 4, w: 10, d: 8, h: 6, color: PixelTheme.sky, lineWidth: 1.5)
            }
        }, overlay: { iso in
            ZStack {
                ForEach(Array(members.enumerated()), id: \.element.id) { i, m in
                    let p = iso.project(slots[i].x, slots[i].y)
                    let on = isRunning && speaking == m.name
                    PixelSpriteView(kind: PixelBotKind(kindString: m.cli), state: on ? .working : .idle, pixelSize: 1.7)
                        .offset(y: on ? -3 : 0)
                        .position(x: p.x, y: p.y - 12)
                }
            }
        })
    }

    private func decisionCard(_ decision: String) -> some View {
        let upper = decision.uppercased()
        let isGo = upper.contains("GO") && !upper.contains("NO-GO") && !upper.contains("NOGO")
        let color = isGo ? PixelTheme.mint : PixelTheme.crimson

        return IsoCard(borderColor: color, padding: 10) {
            HStack(spacing: 8) {
                PixelBadge("DECISION", color: color, filled: true)
                Text(decision)
                    .font(PixelTheme.mono(12, weight: .heavy))
                    .foregroundStyle(PixelTheme.textPrimary)
                Spacer()
            }
        }
    }

    private func transcriptCard(_ room: RoomSummary) -> some View {
        IsoCard(borderColor: PixelTheme.border, padding: 10) {
            VStack(alignment: .leading, spacing: 10) {
                Text("TRANSCRIPT (\(room.messages.count))")
                    .font(PixelTheme.mono(10, weight: .bold))
                    .foregroundStyle(PixelTheme.textMuted)

                if room.messages.isEmpty {
                    Text("Waiting for the first turn…")
                        .font(PixelTheme.mono(10, weight: .regular))
                        .foregroundStyle(PixelTheme.textMuted)
                        .padding(.vertical, 8)
                } else {
                    ForEach(Array(room.messages.enumerated()), id: \.offset) { _, msg in
                        RoomTranscriptBubble(line: msg, members: room.members)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func sayBar(for room: RoomSummary) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(PixelTheme.border).frame(height: 2)
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Say something in the meeting…", text: $sayDraft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(PixelTheme.mono(11, weight: .regular))
                    .foregroundStyle(PixelTheme.textPrimary)
                    .lineLimit(1...3)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(PixelTheme.surface)
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                    .focused($sayFocused)

                PixelButton("SAY", icon: .play, tone: .accent(PixelTheme.lavender), isDisabled: sayDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSending) {
                    let clean = sayDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !clean.isEmpty else { return }
                    sayDraft = ""
                    sayFocused = false
                    isSending = true
                    Task {
                        _ = await client.roomAction(action: "say", room: room.id, text: clean)
                        isSending = false
                    }
                }
            }
            .padding(10)
            .background(PixelTheme.bg)
        }
    }

    private func statusColor(_ status: String) -> Color {
        switch status.lowercased() {
        case "running": return PixelTheme.gold
        case "paused": return PixelTheme.lavender
        default: return PixelTheme.mint
        }
    }
}

private struct RoomTranscriptBubble: View {
    let line: RoomLine
    let members: [RoomMember]

    private var isHuman: Bool {
        let lower = line.who.lowercased()
        return lower == "you" || lower == "human" || lower == "user"
    }

    private var speakerColor: Color {
        if isHuman { return PixelTheme.roomLobby }
        if let m = members.first(where: { $0.name == line.who }) {
            return PixelTheme.cliColor(m.cli)
        }
        return PixelTheme.cliColor(line.who)
    }

    var body: some View {
        HStack {
            if isHuman { Spacer(minLength: 24) }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Rectangle()
                        .fill(speakerColor)
                        .frame(width: 7, height: 7)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                    Text(line.who.uppercased())
                        .font(PixelTheme.mono(9, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                }

                // AI lines are Markdown: render **bold** etc. instead of raw stars, in a readable font.
                Text((try? AttributedString(markdown: line.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible))) ?? AttributedString(line.text))
                    .font(.system(size: 13, weight: .regular, design: .rounded))
                    .foregroundStyle(PixelTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(isHuman ? PixelTheme.roomLobby : PixelTheme.bg)
            .overlay(Rectangle().strokeBorder(isHuman ? PixelTheme.border : speakerColor, lineWidth: 2))

            if !isHuman { Spacer(minLength: 24) }
        }
    }
}

// MARK: - + NEW MEETING Sheet

struct NewMeetingSheet: View {
    @ObservedObject var client: AILinkClient
    var onCreated: () -> Void = {}

    @State private var topic = ""
    @State private var mode = "discuss"
    @State private var rounds = 2
    @State private var selectedPanes: Set<String> = []
    @State private var starting = false
    @Environment(\.dismiss) private var dismiss

    private let modes = ["discuss", "meeting", "debate", "work", "review"]
    private let roundOptions = [1, 2, 3, 4, 6]

    private var panePeers: [PeerInfo] {
        (client.status?.peers ?? []).filter { !$0.pane.isEmpty }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Topic
                    VStack(alignment: .leading, spacing: 6) {
                        Text("TOPIC")
                            .font(PixelTheme.mono(10, weight: .bold))
                            .foregroundStyle(PixelTheme.textMuted)
                        TextField("e.g. Should we refactor the auth flow?", text: $topic)
                            .textFieldStyle(.plain)
                            .font(PixelTheme.mono(12, weight: .medium))
                            .foregroundStyle(PixelTheme.textPrimary)
                            .padding(10)
                            .background(PixelTheme.surface)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                    }

                    // Mode picker
                    VStack(alignment: .leading, spacing: 6) {
                        Text("MODE")
                            .font(PixelTheme.mono(10, weight: .bold))
                            .foregroundStyle(PixelTheme.textMuted)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 8) {
                            ForEach(modes, id: \.self) { m in
                                let sel = mode == m
                                Button {
                                    mode = m
                                } label: {
                                    Text(m.uppercased())
                                        .font(PixelTheme.mono(10, weight: .bold))
                                        .foregroundStyle(PixelTheme.textPrimary)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                        .background(sel ? PixelTheme.roomMeeting : PixelTheme.surface)
                                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: sel ? 2.5 : 1.5))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // Rounds picker
                    VStack(alignment: .leading, spacing: 6) {
                        Text("ROUNDS")
                            .font(PixelTheme.mono(10, weight: .bold))
                            .foregroundStyle(PixelTheme.textMuted)
                        HStack(spacing: 8) {
                            ForEach(roundOptions, id: \.self) { r in
                                let sel = rounds == r
                                Button {
                                    rounds = r
                                } label: {
                                    Text("\(r)")
                                        .font(PixelTheme.mono(11, weight: .bold))
                                        .foregroundStyle(PixelTheme.textPrimary)
                                        .frame(width: 40, height: 34)
                                        .background(sel ? PixelTheme.roomHR : PixelTheme.surface)
                                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: sel ? 2.5 : 1.5))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // Multi-select tmux sessions
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("SESSIONS (\(selectedPanes.count) SELECTED)")
                                .font(PixelTheme.mono(10, weight: .bold))
                                .foregroundStyle(PixelTheme.textMuted)
                            Spacer()
                            if !panePeers.isEmpty {
                                Button(selectedPanes.count == panePeers.count ? "CLEAR" : "ALL") {
                                    if selectedPanes.count == panePeers.count {
                                        selectedPanes.removeAll()
                                    } else {
                                        selectedPanes = Set(panePeers.map(\.pane))
                                    }
                                }
                                .font(PixelTheme.mono(9, weight: .bold))
                                .foregroundStyle(PixelTheme.sky)
                                .buttonStyle(.plain)
                            }
                        }

                        if panePeers.isEmpty {
                            IsoCard(borderColor: PixelTheme.border, padding: 12) {
                                Text("No tmux sessions with panes are online right now.")
                                    .font(PixelTheme.mono(10, weight: .regular))
                                    .foregroundStyle(PixelTheme.textMuted)
                            }
                        } else {
                            ForEach(panePeers) { peer in
                                let on = selectedPanes.contains(peer.pane)
                                let bot = PixelBotKind(kindString: peer.cli)
                                Button {
                                    if on { selectedPanes.remove(peer.pane) } else { selectedPanes.insert(peer.pane) }
                                } label: {
                                    HStack(spacing: 10) {
                                        Rectangle()
                                            .fill(on ? PixelTheme.mint : PixelTheme.surface)
                                            .frame(width: 18, height: 18)
                                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                                            .overlay {
                                                if on {
                                                    PixelIcon(kind: .check, color: PixelTheme.textPrimary, pixelSize: 1.5)
                                                }
                                            }
                                        PixelSpriteView(kind: bot, state: PixelBotState(peerState: peer.state), pixelSize: 1.8)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(client.displayName(for: peer))
                                                .font(PixelTheme.mono(11, weight: .bold))
                                                .foregroundStyle(PixelTheme.textPrimary)
                                            Text("\(peer.cli) · \(peer.pane) · \(URL(fileURLWithPath: peer.cwd).lastPathComponent)")
                                                .font(PixelTheme.mono(9, weight: .regular))
                                                .foregroundStyle(PixelTheme.textMuted)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                    }
                                    .padding(10)
                                    .background(on ? bot.accentColor.opacity(0.18) : PixelTheme.surface)
                                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: on ? 2 : 1.5))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    HStack {
                        PixelButton("CANCEL", tone: .neutral) { dismiss() }
                        Spacer()
                        PixelButton(
                            starting ? "STARTING…" : "START MEETING",
                            icon: .play,
                            tone: .accent(PixelTheme.mint),
                            isDisabled: topic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedPanes.isEmpty || starting
                        ) {
                            starting = true
                            let picked = panePeers.filter { selectedPanes.contains($0.pane) }.map(\.pane)
                            Task {
                                let ok = await client.roomAction(
                                    action: "start",
                                    topic: topic.trimmingCharacters(in: .whitespacesAndNewlines),
                                    mode: mode,
                                    panes: picked,
                                    rounds: rounds
                                )
                                starting = false
                                if ok {
                                    onCreated()
                                    dismiss()
                                }
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(PixelTheme.bg)
            .navigationTitle("New Meeting")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .onAppear {
                if selectedPanes.isEmpty {
                    selectedPanes = Set(panePeers.map(\.pane))
                }
            }
        }
    }
}


/// Name chips under the 2.5D meeting stage.
private struct FlowNames: View {
    let members: [RoomMember]
    let speaking: String
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(members) { m in
                    HStack(spacing: 4) {
                        Rectangle().fill(PixelTheme.cliColor(m.cli)).frame(width: 8, height: 8)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                        Text(m.name).font(PixelTheme.mono(9, weight: .bold)).foregroundStyle(PixelTheme.textPrimary).lineLimit(1)
                    }
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(m.name == speaking ? PixelTheme.gold.opacity(0.5) : PixelTheme.bg)
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: m.name == speaking ? 2 : 1))
                }
            }
        }
    }
}
