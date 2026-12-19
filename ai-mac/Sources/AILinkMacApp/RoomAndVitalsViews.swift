import SwiftUI
import AILinkMacCore

// MARK: - RoomView

public struct RoomView: View {
    @ObservedObject public var monitor: LinkMonitor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showNewRoom = false
    @State private var showRoomSetup = false
    @State private var topicDraft = ""
    @State private var modeDraft = "meeting"
    @State private var presentStyleDraft = "slides"
    @State private var selectedIds: Set<String> = []
    @State private var sayDraft = ""

    private struct ModeMeta {
        let id: String
        let label: String
        let sign: String
    }

    private static let modes: [ModeMeta] = [
        ModeMeta(id: "meeting", label: "Meeting", sign: "MEETING"),
        ModeMeta(id: "discuss", label: "Discuss", sign: "DISCUSSION"),
        ModeMeta(id: "debate", label: "Debate", sign: "AI DEBATE"),
        ModeMeta(id: "work", label: "Work", sign: "AI WORK"),
        ModeMeta(id: "review", label: "Review", sign: "REVIEW"),
        ModeMeta(id: "present", label: "Presentation", sign: "PRESENTATION")
    ]

    public init(monitor: LinkMonitor) {
        self.monitor = monitor
    }

    private func signText(for mode: String) -> String {
        Self.modes.first(where: { $0.id == mode.lowercased() })?.sign ?? "MEETING"
    }

    private func openNewRoomForm() {
        modeDraft = monitor.meetingSetup.mode
        presentStyleDraft = monitor.meetingSetup.presentStyle
        let limit = max(2, min(8, monitor.meetingSetup.seats))
        selectedIds = Set(monitor.officeWorkers.prefix(limit).map(\.id))
        showNewRoom = true
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                PixelIcon(kind: .room, color: PixelTheme.textPrimary, pixelSize: 1.75)
                Text("DISCUSSIONS")
                    .font(PixelTheme.mono(11, weight: .bold))
                    .tracking(0.5)
                    .foregroundStyle(PixelTheme.textPrimary)
                Spacer()
                PixelButton(showNewRoom ? "CLOSE" : "NEW ROOM", icon: showNewRoom ? nil : .plus, tone: .accent(PixelTheme.lavender)) {
                    if showNewRoom {
                        showNewRoom = false
                    } else {
                        openNewRoomForm()
                    }
                }
            }

            if showNewRoom {
                newRoomForm
            }

            if let room = monitor.room {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            interactiveRoomSection(room: room)
                            roomHeaderCard(room)
                            meetingTableCard(room)
                            if !room.decision.isEmpty {
                                decisionCard(room)
                            }
                            if !room.summary.isEmpty {
                                summaryCard(room)
                            }
                            messagesCard(room)
                        }
                        .padding(.bottom, 8)
                    }
                    .onChange(of: room.messages.count) { _, _ in
                        if let last = room.messages.last {
                            withAnimation(.easeOut(duration: 0.15)) {
                                proxy.scrollTo(last.id, anchor: .bottom)
                            }
                        }
                    }
                }

                if room.status != "done" {
                    sayBar
                }
            } else if !showNewRoom {
                VStack(alignment: .leading, spacing: 10) {
                    interactiveRoomSection(room: nil)
                    emptyState
                }
            }
        }
        .padding(14)
        .onAppear {
            modeDraft = monitor.meetingSetup.mode
            presentStyleDraft = monitor.meetingSetup.presentStyle
        }
    }

    @ViewBuilder
    private func interactiveRoomSection(room: RoomInfo?) -> some View {
        let activeMode: String = {
            if showRoomSetup || room == nil { return monitor.meetingSetup.mode }
            let m = room?.mode.lowercased() ?? ""
            return m.isEmpty ? monitor.meetingSetup.mode : m
        }()
        let activeSeats: Int = {
            if showRoomSetup || room == nil { return min(8, max(2, monitor.meetingSetup.seats)) }
            let count = room?.members.count ?? 0
            return min(8, max(2, max(count, monitor.meetingSetup.seats)))
        }()
        let activeStyle: String = monitor.meetingSetup.presentStyle

        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                if activeMode.lowercased() == "present" {
                    presentationScene(room: room, seats: activeSeats, style: activeStyle)
                } else {
                    meetingScene(room: room, mode: activeMode, seats: activeSeats)
                }

                Text(showRoomSetup ? "▾ SETUP OPEN" : "⚙ CLICK ROOM TO SETUP")
                    .font(PixelTheme.mono(8, weight: .bold))
                    .foregroundStyle(PixelTheme.textPrimary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(showRoomSetup ? PixelTheme.gold : PixelTheme.surface.opacity(0.92))
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                    .padding(6)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if reduceMotion {
                    showRoomSetup.toggle()
                } else {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showRoomSetup.toggle()
                    }
                }
            }

            if showRoomSetup {
                roomSetupPanel
            }
        }
    }

    private var roomSetupPanel: some View {
        let seats = min(8, max(2, monitor.meetingSetup.seats))
        let mode = monitor.meetingSetup.mode.lowercased()
        let style = monitor.meetingSetup.presentStyle.lowercased()

        return IsoCard(borderColor: PixelTheme.border, padding: 10) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("ROOM SETUP")
                        .font(PixelTheme.mono(10, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(PixelTheme.textPrimary)
                    Spacer()
                    Text("SEATS")
                        .font(PixelTheme.mono(9, weight: .bold))
                        .foregroundStyle(PixelTheme.textMuted)
                    PixelButton("-", tone: .neutral, isDisabled: seats <= 2) {
                        monitor.setMeetingSeats(max(2, seats - 1))
                    }
                    Text("\(seats)")
                        .font(PixelTheme.mono(11, weight: .heavy))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .frame(minWidth: 20)
                    PixelButton("+", tone: .neutral, isDisabled: seats >= 8) {
                        monitor.setMeetingSeats(min(8, seats + 1))
                    }
                }

                HStack(spacing: 6) {
                    Text("TYPE")
                        .font(PixelTheme.mono(9, weight: .bold))
                        .foregroundStyle(PixelTheme.textMuted)
                    ForEach(Self.modes, id: \.id) { item in
                        let sel = mode == item.id
                        Button {
                            monitor.setMeetingMode(item.id)
                            modeDraft = item.id
                        } label: {
                            Text(item.label.uppercased())
                                .font(PixelTheme.mono(9, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 4)
                                .background(sel ? PixelTheme.gold : PixelTheme.bg)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: sel ? 2 : 1.5))
                        }
                        .buttonStyle(.plain)
                    }
                }

                if mode == "present" {
                    HStack(spacing: 6) {
                        Text("STYLE")
                            .font(PixelTheme.mono(9, weight: .bold))
                            .foregroundStyle(PixelTheme.textMuted)
                        ForEach(["slides", "talk"], id: \.self) { opt in
                            let sel = style == opt
                            Button {
                                monitor.setPresentStyle(opt)
                                presentStyleDraft = opt
                            } label: {
                                Text(opt.uppercased())
                                    .font(PixelTheme.mono(9, weight: .bold))
                                    .foregroundStyle(PixelTheme.textPrimary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(sel ? PixelTheme.sky.opacity(0.6) : PixelTheme.bg)
                                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: sel ? 2 : 1.5))
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                        Text(style == "slides" ? "Script + slides" : "Words only")
                            .font(PixelTheme.mono(9, weight: .regular))
                            .foregroundStyle(PixelTheme.textMuted)
                    }
                }
            }
        }
    }

    private var newRoomForm: some View {
        let seats = min(8, max(2, monitor.meetingSetup.seats))
        return IsoCard(borderColor: PixelTheme.border, padding: 10) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("START A MEETING ROOM")
                        .font(PixelTheme.mono(11, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(PixelTheme.textPrimary)
                    Spacer()
                    PixelBadge("\(selectedIds.count)/\(seats) SEATS", color: PixelTheme.sky)
                }

                TextField("Topic (e.g. What should we build next?)", text: $topicDraft)
                    .textFieldStyle(.plain)
                    .font(PixelTheme.mono(11, weight: .bold))
                    .foregroundStyle(PixelTheme.textPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(PixelTheme.bg)
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))

                HStack(spacing: 6) {
                    ForEach(Self.modes, id: \.id) { item in
                        let sel = modeDraft == item.id
                        Button {
                            modeDraft = item.id
                            monitor.setMeetingMode(item.id)
                        } label: {
                            Text(item.label.uppercased())
                                .font(PixelTheme.mono(9, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 5)
                                .background(sel ? PixelTheme.roomMeeting : PixelTheme.bg)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                        }
                        .buttonStyle(.plain)
                    }
                }

                if modeDraft == "present" {
                    HStack(spacing: 6) {
                        Text("PRESENT")
                            .font(PixelTheme.mono(9, weight: .bold))
                            .foregroundStyle(PixelTheme.textMuted)
                        ForEach(["slides", "talk"], id: \.self) { opt in
                            let sel = presentStyleDraft == opt
                            Button {
                                presentStyleDraft = opt
                                monitor.setPresentStyle(opt)
                            } label: {
                                Text(opt.uppercased())
                                    .font(PixelTheme.mono(9, weight: .bold))
                                    .foregroundStyle(PixelTheme.textPrimary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(sel ? PixelTheme.sky.opacity(0.6) : PixelTheme.bg)
                                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if monitor.officeWorkers.isEmpty {
                    Text("No office workers yet. Hire workers in a Studio or HR first.")
                        .font(PixelTheme.mono(10, weight: .regular))
                        .foregroundStyle(PixelTheme.textMuted)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(monitor.officeWorkers) { w in
                                let on = selectedIds.contains(w.id)
                                let c = PixelBotKind(kindString: w.cli).accentColor
                                Button {
                                    if on {
                                        selectedIds.remove(w.id)
                                    } else if selectedIds.count < seats {
                                        selectedIds.insert(w.id)
                                    }
                                } label: {
                                    Text("\(on ? "✓ " : "")\(w.name)")
                                        .font(PixelTheme.mono(10, weight: .bold))
                                        .foregroundStyle(PixelTheme.textPrimary)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 4)
                                        .background(on ? c.opacity(0.35) : PixelTheme.bg)
                                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                HStack {
                    Spacer()
                    PixelButton("START ROOM", icon: .play, tone: .accent(PixelTheme.mint)) {
                        let picked = monitor.officeWorkers.filter { selectedIds.contains($0.id) }
                        monitor.startAppRoom(
                            topic: topicDraft,
                            mode: modeDraft,
                            workers: picked,
                            presentStyle: presentStyleDraft
                        )
                        topicDraft = ""
                        showNewRoom = false
                    }
                    .disabled(topicDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func meetingTableCard(_ room: RoomInfo) -> some View {
        let isRunning = room.status.lowercased() == "talking" || room.status.lowercased() == "active"
        return IsoCard(borderColor: PixelTheme.border, padding: 10) {
            VStack(spacing: 8) {
                IsoMeetingStage(room: room, monitor: monitor, isRunning: isRunning)
                HStack(spacing: 14) {
                    ForEach(room.members, id: \.self) { name in
                        let worker = monitor.officeWorkers.first(where: { $0.name == name })
                        let kind = PixelBotKind(kindString: worker?.cli ?? name)
                        let isSpeaking = isRunning && room.speaking == name
                        VStack(spacing: 4) {
                            PixelSpriteView(kind: kind, state: isSpeaking ? .working : .idle, pixelSize: 2.5)
                            Text(name)
                                .font(PixelTheme.mono(9, weight: .bold))
                                .foregroundStyle(isSpeaking ? PixelTheme.textPrimary : PixelTheme.textMuted)
                        }
                        .padding(6)
                        .background(isSpeaking ? kind.accentColor.opacity(0.32) : PixelTheme.bg)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: isSpeaking ? 2 : 1.5))
                    }
                }
                .frame(maxWidth: .infinity)

                if room.status != "done" {
                    HStack(spacing: 8) {
                        if room.status == "paused" {
                            PixelButton("RESUME", icon: .play, tone: .accent(PixelTheme.mint)) {
                                monitor.resumeAppRoom()
                            }
                        } else if isRunning {
                            PixelButton("PAUSE", tone: .neutral) {
                                monitor.pauseAppRoom()
                            }
                        }
                        PixelButton("END & MINUTES", icon: .check, tone: .accent(PixelTheme.gold)) {
                            monitor.endAppRoomAndWriteMinutes()
                        }
                    }
                }
            }
        }
    }

    private func meetingScene(room: RoomInfo?, mode: String, seats: Int) -> some View {
        let clampedSeats = min(8, max(2, seats))
        let members = room?.members ?? []
        let statusLower = room?.status.lowercased() ?? ""
        let isRunning = ["talking", "active", "running"].contains(statusLower)
        let wallSign = signText(for: mode)

        return GeometryReader { geometry in
            let w = geometry.size.width
            let h = geometry.size.height
            let seatFrac = CGFloat(clampedSeats - 2) / 6.0
            let tableW = min(w * 0.78, max(120, w * (0.34 + seatFrac * 0.42)))
            let tableH: CGFloat = 34
            let tableCenterY = h * 0.62
            let tableMinX = (w - tableW) * 0.5
            let tableMinY = tableCenterY - tableH * 0.5

            let topCount = (clampedSeats + 1) / 2
            let botCount = clampedSeats - topCount

            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    drawMeetingBackdrop(in: &context, size: size, topic: room?.topic ?? "", wallSign: wallSign)
                }

                // Animated Conference Table
                VStack(spacing: 0) {
                    Rectangle()
                        .fill(PixelTheme.woodDark)
                        .frame(width: tableW, height: tableH)
                        .overlay(
                            Rectangle()
                                .fill(PixelTheme.wood.opacity(0.85))
                                .frame(height: 3)
                                .padding(.horizontal, 5)
                                .padding(.top, 5),
                            alignment: .top
                        )
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                    HStack {
                        Rectangle().fill(PixelTheme.border).frame(width: 8, height: 20)
                        Spacer()
                        Rectangle().fill(PixelTheme.border).frame(width: 8, height: 20)
                    }
                    .frame(width: max(28, tableW - 24))
                }
                .position(x: w * 0.5, y: tableCenterY + 10)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: clampedSeats)

                // Animated Chairs + Seated Workers
                ForEach(0..<clampedSeats, id: \.self) { index in
                    let isTop = index < topCount
                    let rowCount = isTop ? topCount : botCount
                    let col = isTop ? index : (index - topCount)
                    let span = max(24, tableW - 34)
                    let cx: CGFloat = rowCount <= 1
                        ? w * 0.5
                        : (tableMinX + 17 + CGFloat(col) * (span / CGFloat(rowCount - 1)))
                    let cy: CGFloat = isTop ? (tableMinY - 14) : (tableMinY + tableH + 34)

                    pixelChairView
                        .position(x: cx, y: cy)
                        .transition(.scale.combined(with: .opacity))

                    if index < members.count {
                        let name = members[index]
                        let worker = monitor.officeWorkers.first(where: { $0.name == name })
                        let speaking = isRunning && room?.speaking == name
                        VStack(spacing: 1) {
                            PixelSpriteView(
                                kind: PixelBotKind(kindString: worker?.cli ?? name),
                                state: speaking ? .working : .idle,
                                pixelSize: 1.7
                            )
                            Text(name)
                                .font(PixelTheme.mono(8, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1.5)
                                .background(speaking ? PixelTheme.gold : PixelTheme.surface)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                        }
                        .position(x: cx, y: isTop ? cy - 6 : min(h - 14, cy + 2))
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: clampedSeats)
            }
            .clipShape(Rectangle())
            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
            .background(Rectangle().fill(PixelTheme.shadow).offset(x: 3, y: 3))
        }
        .frame(height: 232)
        .accessibilityLabel("Interactive pixel art meeting room")
    }

    private var pixelChairView: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(PixelTheme.lavender.opacity(0.75))
                .frame(width: 18, height: 14)
                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
            HStack(spacing: 8) {
                Rectangle().fill(PixelTheme.border).frame(width: 3, height: 5)
                Rectangle().fill(PixelTheme.border).frame(width: 3, height: 5)
            }
        }
    }

    private func presentationScene(room: RoomInfo?, seats: Int, style: String) -> some View {
        let clampedSeats = min(8, max(2, seats))
        let members = room?.members ?? []
        let statusLower = room?.status.lowercased() ?? ""
        let isRunning = ["talking", "active", "running"].contains(statusLower)
        let presenterName = members.first ?? ""
        let presenterWorker = monitor.officeWorkers.first(where: { $0.name == presenterName })
        let presenterSpeaking = isRunning && (room?.speaking == presenterName || room?.speaking.isEmpty == true)

        let slides = monitor.presentationSlides()
        let slideIdx = slides.isEmpty ? 0 : min(max(0, monitor.presentationSlideIndex), slides.count - 1)
        let parsedSlide: (title: String, bullets: [String])? = slides.isEmpty ? nil : parseSlide(slides[slideIdx])
        let talkBubbleText: String = {
            if let lastSpoken = room?.messages.last(where: { $0.who == presenterName })?.text, !lastSpoken.isEmpty {
                return String(lastSpoken.prefix(76))
            }
            if let topic = room?.topic, !topic.isEmpty {
                return "Presenting: \(String(topic.prefix(54)))"
            }
            return "Ready to speak without slides!"
        }()

        let watcherCount = max(1, clampedSeats - 1)
        let watchers = Array(members.dropFirst())

        return GeometryReader { geometry in
            let w = geometry.size.width
            let h = geometry.size.height

            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    drawPresentationBackdrop(in: &context, size: size, wallSign: signText(for: "present"))
                }

                // Projector Screen (top-right / center stage)
                let screenW = min(w * 0.62, 340)
                let screenH: CGFloat = 104
                let screenX = max(w * 0.31, w - screenW - 22)
                let screenY: CGFloat = 16

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        if style.lowercased() == "talk" {
                            PixelBadge("TALK", color: PixelTheme.gold, filled: true)
                            Text(room?.topic.isEmpty == false ? room!.topic : "LIVE PRESENTATION")
                                .font(PixelTheme.mono(9.5, weight: .bold))
                                .foregroundStyle(Color(hex: 0xFFF4E0))
                                .lineLimit(1)
                        } else if let slide = parsedSlide {
                            Text(slide.title)
                                .font(PixelTheme.mono(9.5, weight: .bold))
                                .foregroundStyle(PixelTheme.gold)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            PixelBadge("\(slideIdx + 1)/\(slides.count)", color: PixelTheme.mint, filled: true)
                        } else {
                            Text(room?.topic.isEmpty == false ? room!.topic : "PROJECTOR SCREEN")
                                .font(PixelTheme.mono(9.5, weight: .bold))
                                .foregroundStyle(PixelTheme.gold)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            PixelBadge("SLIDES", color: PixelTheme.sky)
                        }
                    }

                    if style.lowercased() == "talk" {
                        Text("Spoken presentation mode — presenter delivers live remarks and answers Q&A.")
                            .font(PixelTheme.mono(8.5, weight: .regular))
                            .foregroundStyle(Color(hex: 0xD8F8E8))
                            .lineLimit(3)
                    } else if let slide = parsedSlide {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(slide.bullets.prefix(4).enumerated()), id: \.offset) { _, b in
                                Text("• \(b)")
                                    .font(PixelTheme.mono(8.5, weight: .regular))
                                    .foregroundStyle(Color(hex: 0xD8F8E8))
                                    .lineLimit(1)
                            }
                        }
                    } else {
                        Text("Slides appear here as the presenter builds slides.md.")
                            .font(PixelTheme.mono(8.5, weight: .regular))
                            .foregroundStyle(PixelTheme.textMuted)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                .padding(8)
                .frame(width: screenW, height: screenH, alignment: .topLeading)
                .background(Color(hex: 0x201A2E))
                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                .overlay(alignment: .top) {
                    Rectangle().fill(PixelTheme.surface).frame(height: 3)
                }
                .offset(x: screenX, y: screenY)

                // Podium + Presenter on left stage
                let podiumX = max(44, w * 0.14)
                let podiumY = h * 0.62

                if !presenterName.isEmpty {
                    VStack(spacing: 1) {
                        PixelSpriteView(
                            kind: PixelBotKind(kindString: presenterWorker?.cli ?? presenterName),
                            state: presenterSpeaking ? .working : .idle,
                            pixelSize: 1.9
                        )
                    }
                    .position(x: podiumX, y: podiumY - 14)
                } else {
                    PixelSpriteView(kind: .agy, state: .idle, pixelSize: 1.9)
                        .opacity(0.65)
                        .position(x: podiumX, y: podiumY - 14)
                }

                // Podium + mic
                VStack(spacing: 0) {
                    Rectangle().fill(PixelTheme.border).frame(width: 2, height: 6)
                    Rectangle()
                        .fill(PixelTheme.woodDark)
                        .frame(width: 28, height: 22)
                        .overlay(
                            Rectangle().fill(PixelTheme.wood).frame(width: 24, height: 4).padding(.top, 2),
                            alignment: .top
                        )
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                }
                .position(x: podiumX, y: podiumY + 4)

                if !presenterName.isEmpty {
                    Text(presenterName)
                        .font(PixelTheme.mono(8, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1.5)
                        .background(PixelTheme.gold)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                        .position(x: podiumX, y: podiumY + 23)
                }

                // Speech bubble for TALK mode
                if style.lowercased() == "talk" {
                    Text(talkBubbleText)
                        .font(PixelTheme.mono(8, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .lineLimit(2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .frame(maxWidth: 160, alignment: .leading)
                        .background(PixelTheme.surface)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                        .position(x: min(w - 92, podiumX + 74), y: podiumY - 40)
                }

                // Watchers seated in rows facing the screen
                let frontRowCount = min(4, watcherCount)
                let backRowCount = max(0, watcherCount - frontRowCount)
                let audienceLeft = max(podiumX + 46, screenX)
                let audienceSpan = max(80, screenW - 24)

                ForEach(0..<watcherCount, id: \.self) { idx in
                    let isFront = idx < frontRowCount
                    let rowTotal = isFront ? frontRowCount : backRowCount
                    let col = isFront ? idx : (idx - frontRowCount)
                    let wx = rowTotal <= 1
                        ? (audienceLeft + audienceSpan * 0.5)
                        : (audienceLeft + 12 + CGFloat(col) * ((audienceSpan - 24) / CGFloat(rowTotal - 1)))
                    let wy = isFront ? (h * 0.65) : (h * 0.85)

                    pixelChairView
                        .position(x: wx, y: wy + 3)
                        .transition(.scale.combined(with: .opacity))

                    if idx < watchers.count {
                        let wName = watchers[idx]
                        let wModel = monitor.officeWorkers.first(where: { $0.name == wName })
                        let wSpeaking = isRunning && room?.speaking == wName
                        VStack(spacing: 1) {
                            PixelSpriteView(
                                kind: PixelBotKind(kindString: wModel?.cli ?? wName),
                                state: wSpeaking ? .working : .idle,
                                pixelSize: 1.6
                            )
                            Text(wName)
                                .font(PixelTheme.mono(7.5, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                                .padding(.horizontal, 3)
                                .padding(.vertical, 1)
                                .background(wSpeaking ? PixelTheme.sky : PixelTheme.surface)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                        }
                        .position(x: wx, y: wy - 4)
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: watcherCount)
            }
            .clipShape(Rectangle())
            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
            .background(Rectangle().fill(PixelTheme.shadow).offset(x: 3, y: 3))
        }
        .frame(height: 232)
        .accessibilityLabel("Interactive pixel art presentation room")
    }

    private func parseSlide(_ raw: String) -> (title: String, bullets: [String]) {
        let lines = raw
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard let first = lines.first else {
            return ("SLIDE", [])
        }
        let title = first.replacingOccurrences(of: "^#+\\s*", with: "", options: .regularExpression)
        let bullets = lines.dropFirst().map { line in
            line.replacingOccurrences(of: "^[-*•]\\s*", with: "", options: .regularExpression)
        }
        return (title.isEmpty ? "SLIDE" : title, Array(bullets))
    }

    private func drawMeetingBackdrop(in context: inout GraphicsContext, size: CGSize, topic: String, wallSign: String) {
        let w = size.width
        let h = size.height
        let floorTop = h * 0.73
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(PixelTheme.roomMeeting.opacity(0.68)))
        context.fill(Path(CGRect(x: 0, y: floorTop, width: w, height: h - floorTop)), with: .color(PixelTheme.wood))

        for x in stride(from: CGFloat(0), through: w, by: 28) {
            context.fill(Path(CGRect(x: x, y: floorTop + 5, width: 1, height: h - floorTop - 5)), with: .color(PixelTheme.woodDark.opacity(0.45)))
        }
        context.fill(Path(CGRect(x: 0, y: floorTop, width: w, height: 4)), with: .color(PixelTheme.border))

        // Window with panes and sill.
        let window = CGRect(x: 14, y: 20, width: min(66, w * 0.19), height: 48)
        context.fill(Path(window), with: .color(PixelTheme.glass))
        context.stroke(Path(window), with: .color(PixelTheme.border), lineWidth: 2)
        context.fill(Path(CGRect(x: window.midX - 1, y: window.minY, width: 2, height: window.height)), with: .color(PixelTheme.border))
        context.fill(Path(CGRect(x: window.minX, y: window.midY - 1, width: window.width, height: 2)), with: .color(PixelTheme.border))
        context.fill(Path(CGRect(x: window.minX - 4, y: window.maxY + 2, width: window.width + 8, height: 4)), with: .color(PixelTheme.woodDark))

        // Topic board / display + live mode wall sign.
        let board = CGRect(x: w * 0.28, y: 24, width: w * 0.48, height: 46)
        context.fill(Path(board), with: .color(PixelTheme.surface))
        context.stroke(Path(board), with: .color(PixelTheme.border), lineWidth: 2)
        context.fill(Path(CGRect(x: board.minX + 8, y: board.maxY - 7, width: board.width - 16, height: 3)), with: .color(PixelTheme.mint))
        context.fill(Path(CGRect(x: board.minX + 8, y: board.maxY - 14, width: board.width * 0.58, height: 2)), with: .color(PixelTheme.sky.opacity(0.8)))
        context.fill(Path(CGRect(x: board.minX + 8, y: board.maxY - 20, width: board.width * 0.72, height: 2)), with: .color(PixelTheme.gold.opacity(0.9)))

        let signW = max(76, CGFloat(wallSign.count) * 7.2 + 16)
        let signRect = CGRect(x: board.midX - signW * 0.5, y: 6, width: signW, height: 15)
        context.fill(Path(signRect.offsetBy(dx: 1.5, dy: 1.5)), with: .color(PixelTheme.shadow))
        context.fill(Path(signRect), with: .color(PixelTheme.gold))
        context.stroke(Path(signRect), with: .color(PixelTheme.border), lineWidth: 1.5)
        context.draw(
            Text(wallSign)
                .font(PixelTheme.mono(8.5, weight: .heavy))
                .foregroundColor(PixelTheme.textPrimary),
            at: CGPoint(x: signRect.midX, y: signRect.midY)
        )

        // Wall clock.
        let clock = CGRect(x: w * 0.84, y: 20, width: 27, height: 27)
        context.fill(Path(clock), with: .color(PixelTheme.surface))
        context.stroke(Path(clock), with: .color(PixelTheme.border), lineWidth: 2)
        context.fill(Path(CGRect(x: clock.midX - 1, y: clock.minY + 5, width: 2, height: 9)), with: .color(PixelTheme.border))
        context.fill(Path(CGRect(x: clock.midX, y: clock.midY - 1, width: 8, height: 2)), with: .color(PixelTheme.border))

        // Corner plant.
        context.fill(Path(CGRect(x: 9, y: floorTop - 31, width: 26, height: 18)), with: .color(PixelTheme.plant))
        context.fill(Path(CGRect(x: 4, y: floorTop - 24, width: 32, height: 13)), with: .color(PixelTheme.plant))
        context.fill(Path(CGRect(x: 17, y: floorTop - 12, width: 10, height: 13)), with: .color(PixelTheme.woodDark))
        context.fill(Path(CGRect(x: 11, y: floorTop, width: 22, height: 9)), with: .color(PixelTheme.wood))
        context.stroke(Path(CGRect(x: 11, y: floorTop, width: 22, height: 9)), with: .color(PixelTheme.border), lineWidth: 1.5)

        let label = Text(topic.isEmpty ? "MEETING AGENDA" : String(topic.prefix(34)))
            .font(PixelTheme.mono(8, weight: .heavy))
            .foregroundColor(PixelTheme.textPrimary)
        context.draw(label, at: CGPoint(x: board.midX, y: board.minY + 12))
    }

    private func drawPresentationBackdrop(in context: inout GraphicsContext, size: CGSize, wallSign: String) {
        let w = size.width
        let h = size.height
        let floorTop = h * 0.56
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(PixelTheme.roomLobby.opacity(0.62)))
        context.fill(Path(CGRect(x: 0, y: floorTop, width: w, height: h - floorTop)), with: .color(PixelTheme.wood))
        for x in stride(from: CGFloat(0), through: w, by: 28) {
            context.fill(Path(CGRect(x: x, y: floorTop + 4, width: 1, height: h - floorTop - 4)), with: .color(PixelTheme.woodDark.opacity(0.45)))
        }
        context.fill(Path(CGRect(x: 0, y: floorTop, width: w, height: 4)), with: .color(PixelTheme.border))

        // Stage rug on left
        let stageRug = CGRect(x: 12, y: floorTop + 10, width: max(54, w * 0.20), height: h - floorTop - 22)
        context.fill(Path(stageRug), with: .color(PixelTheme.coral.opacity(0.35)))
        context.stroke(Path(stageRug), with: .color(PixelTheme.border), lineWidth: 1.5)

        // Wall sign "PRESENTATION"
        let signW = max(92, CGFloat(wallSign.count) * 7.2 + 16)
        let signRect = CGRect(x: 14, y: 12, width: signW, height: 16)
        context.fill(Path(signRect.offsetBy(dx: 1.5, dy: 1.5)), with: .color(PixelTheme.shadow))
        context.fill(Path(signRect), with: .color(PixelTheme.gold))
        context.stroke(Path(signRect), with: .color(PixelTheme.border), lineWidth: 1.5)
        context.draw(
            Text(wallSign)
                .font(PixelTheme.mono(8.5, weight: .heavy))
                .foregroundColor(PixelTheme.textPrimary),
            at: CGPoint(x: signRect.midX, y: signRect.midY)
        )

        // Corner plant on stage left
        context.fill(Path(CGRect(x: 14, y: floorTop - 26, width: 18, height: 14)), with: .color(PixelTheme.plant))
        context.stroke(Path(CGRect(x: 14, y: floorTop - 26, width: 18, height: 14)), with: .color(PixelTheme.border), lineWidth: 1.2)
        context.fill(Path(CGRect(x: 18, y: floorTop - 12, width: 10, height: 12)), with: .color(PixelTheme.woodDark))
        context.stroke(Path(CGRect(x: 18, y: floorTop - 12, width: 10, height: 12)), with: .color(PixelTheme.border), lineWidth: 1.2)
    }

    private var sayBar: some View {
        HStack(spacing: 8) {
            TextField("Speak in meeting…", text: $sayDraft)
                .textFieldStyle(.plain)
                .font(PixelTheme.mono(11, weight: .regular))
                .foregroundStyle(PixelTheme.textPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(PixelTheme.surface)
                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                .onSubmit {
                    submitSay()
                }
            PixelButton("SAY", icon: .play, tone: .accent(PixelTheme.lavender)) {
                submitSay()
            }
            .disabled(sayDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func submitSay() {
        let clean = sayDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        sayDraft = ""
        monitor.sayInAppRoom(clean)
    }

    private func roomHeaderCard(_ room: RoomInfo) -> some View {
        let speakerKind = PixelBotKind(kindString: room.speaking)
        let statusLower = room.status.lowercased()
        let isRunning = statusLower == "talking" || statusLower == "active" || statusLower == "running"

        return IsoCard(borderColor: PixelTheme.border, padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    PixelSpriteView(
                        kind: speakerKind,
                        state: isRunning ? .working : .idle,
                        pixelSize: 3
                    )

                    VStack(alignment: .leading, spacing: 6) {
                        Text(room.topic.isEmpty ? room.id : room.topic)
                            .font(PixelTheme.mono(13, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)

                        HStack(spacing: 6) {
                            if !room.mode.isEmpty {
                                PixelBadge(room.mode, color: PixelTheme.lavender, filled: true)
                            }
                            if !room.status.isEmpty {
                                PixelBadge(
                                    room.status,
                                    color: isRunning ? PixelTheme.gold : PixelTheme.mint
                                )
                            }
                            if room.turns > 0 {
                                PixelBadge("TURN \(room.turn)/\(room.turns)", color: PixelTheme.sky)
                            }
                        }

                        if !room.speaking.isEmpty {
                            HStack(spacing: 5) {
                                Text("SPEAKING:")
                                    .font(PixelTheme.mono(10, weight: .bold))
                                    .foregroundStyle(PixelTheme.textMuted)
                                Rectangle()
                                    .fill(speakerKind.accentColor)
                                    .frame(width: 7, height: 7)
                                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                                Text(room.speaking)
                                    .font(PixelTheme.mono(10, weight: .bold))
                                    .foregroundStyle(PixelTheme.textPrimary)
                            }
                        }
                    }
                    Spacer()
                }

                if !room.members.isEmpty {
                    HStack(spacing: 6) {
                        Text("PARTY:")
                            .font(PixelTheme.mono(10, weight: .bold))
                            .foregroundStyle(PixelTheme.textMuted)
                        ForEach(room.members, id: \.self) { member in
                            PixelBadge(member, color: PixelBotKind(kindString: member).accentColor)
                        }
                    }
                }

                if !room.planPath.isEmpty {
                    HStack {
                        PixelButton("OPEN PLAN", icon: .check, tone: .accent(PixelTheme.mint)) {
                            monitor.openPlanFile(room.planPath)
                        }
                        Spacer()
                    }
                }
            }
        }
    }

    private func decisionCard(_ room: RoomInfo) -> some View {
        let upper = room.decision.uppercased()
        let isGo = upper.contains("GO") && !upper.contains("NO-GO") && !upper.contains("NOGO")
        let color = isGo ? PixelTheme.mint : PixelTheme.crimson

        return IsoCard(borderColor: color, padding: 10) {
            HStack(spacing: 8) {
                PixelBadge("DECISION", color: color, filled: true)
                Text(room.decision)
                    .font(PixelTheme.mono(12, weight: .bold))
                    .foregroundStyle(PixelTheme.textPrimary)
                Spacer()
            }
        }
    }

    private func summaryCard(_ room: RoomInfo) -> some View {
        IsoCard(borderColor: PixelTheme.border, padding: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text("SUMMARY")
                    .font(PixelTheme.mono(10, weight: .bold))
                    .foregroundStyle(PixelTheme.textMuted)
                Text(room.summary)
                    .font(PixelTheme.mono(11, weight: .regular))
                    .foregroundStyle(PixelTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func messagesCard(_ room: RoomInfo) -> some View {
        IsoCard(borderColor: PixelTheme.border, padding: 10) {
            VStack(alignment: .leading, spacing: 8) {
                Text("RECENT DIALOGUE")
                    .font(PixelTheme.mono(10, weight: .bold))
                    .foregroundStyle(PixelTheme.textMuted)

                ForEach(room.messages.suffix(8)) { msg in
                    let kind = PixelBotKind(kindString: msg.who)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Rectangle()
                                .fill(kind.accentColor)
                                .frame(width: 7, height: 7)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                            Text(msg.who.uppercased())
                                .font(PixelTheme.mono(10, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                        }
                        ChatText(text: msg.text, size: 13)
                            .foregroundStyle(PixelTheme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 3)
                    if msg.id != room.messages.suffix(8).last?.id {
                        Rectangle()
                            .fill(PixelTheme.border.opacity(0.25))
                            .frame(height: 1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var emptyState: some View {
        IsoCard(borderColor: PixelTheme.border, padding: 24) {
            VStack(spacing: 12) {
                PixelSpriteView(kind: .agy, state: .idle, pixelSize: 4)
                Text("NO ACTIVE ROOM")
                    .font(PixelTheme.mono(12, weight: .bold))
                    .foregroundStyle(PixelTheme.textPrimary)
                Text("Start a meeting with your office workers to discuss, debate, and write minutes.")
                    .font(PixelTheme.mono(11))
                    .foregroundStyle(PixelTheme.textMuted)
                    .multilineTextAlignment(.center)
                PixelButton("START A MEETING", icon: .plus, tone: .accent(PixelTheme.lavender)) {
                    openNewRoomForm()
                }
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - VitalsView

public struct VitalsView: View {
    @ObservedObject public var monitor: LinkMonitor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(monitor: LinkMonitor) {
        self.monitor = monitor
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    PixelIcon(kind: .vitals, color: PixelTheme.textPrimary, pixelSize: 1.75)
                    Text("SYSTEM HEALTH")
                        .font(PixelTheme.mono(11, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(PixelTheme.textPrimary)
                    Spacer()
                    PixelBadge("LOAD \(String(format: "%.2f", monitor.vitals.loadAvg))", color: PixelTheme.gold)
                }

                serverRoomScene
                vitalsCard
                relayCard
            }
            .padding(14)
        }
    }

    private var serverRoomScene: some View {
        let v = monitor.vitals
        let relay = monitor.relay
        let loadStress = min(1, max(0, v.loadAvg / 8))
        let stress: [Double] = [
            v.cpuFrac,
            v.memFrac,
            v.diskUsedFrac,
            loadStress,
            relay.agentRunning ? 0.12 : 0.92,
            Double(v.battPct ?? 100) < 20 ? 0.88 : 0.15
        ]
        let labels = ["CPU", "MEM", "DISK", "LOAD", "RELAY", "BATT"]
        let rackCount = v.battPct == nil ? 5 : 6

        return IsoCard(borderColor: PixelTheme.border, backgroundColor: PixelTheme.roomServer.opacity(0.72), padding: 10) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    PixelIcon(kind: .vitals, color: PixelTheme.textPrimary, pixelSize: 1.3)
                    Text("SERVER ROOM")
                        .font(PixelTheme.mono(10, weight: .heavy))
                        .tracking(0.5)
                        .foregroundStyle(PixelTheme.textPrimary)
                    Spacer()
                    PixelBadge(relay.agentRunning ? "RELAY ONLINE" : "RELAY OFFLINE", color: relay.agentRunning ? PixelTheme.mint : PixelTheme.crimson, filled: true)
                }

                Group {
                    if reduceMotion {
                        Canvas { context, size in
                            drawServerInterior(in: &context, size: size, stress: stress, tick: 0, rackCount: rackCount)
                        }
                    } else {
                        LiveTimeline(by: 0.45) { timeline in
                            let tick = Int(timeline.date.timeIntervalSinceReferenceDate / 0.45)
                            Canvas { context, size in
                                drawServerInterior(in: &context, size: size, stress: stress, tick: tick, rackCount: rackCount)
                            }
                        }
                    }
                }
                .frame(height: 166)
                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))

                HStack(spacing: 0) {
                    ForEach(0..<rackCount, id: \.self) { index in
                        Text(labels[index])
                            .font(PixelTheme.mono(8, weight: .heavy))
                            .foregroundStyle(serverColor(for: stress[index]))
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .accessibilityLabel("Pixel server room with blinking racks showing CPU, memory, disk, load, relay and battery status")
    }

    private func serverColor(for stress: Double) -> Color {
        if stress >= 0.85 { return PixelTheme.crimson }
        if stress >= 0.65 { return PixelTheme.gold }
        return PixelTheme.mint
    }

    private func drawServerInterior(in context: inout GraphicsContext, size: CGSize, stress: [Double], tick: Int, rackCount: Int) {
        let w = size.width
        let h = size.height
        let floorY = h * 0.82
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(PixelTheme.adaptive(light: 0xDAD5E8, dark: 0x221C36)))

        // Cool ceiling duct and repeating vents.
        context.fill(Path(CGRect(x: 0, y: 0, width: w, height: 18)), with: .color(PixelTheme.border))
        context.fill(Path(CGRect(x: 0, y: 18, width: w, height: 3)), with: .color(PixelTheme.sky))
        for x in stride(from: CGFloat(8), to: w, by: 14) {
            context.fill(Path(CGRect(x: x, y: 5, width: 7, height: 2)), with: .color(PixelTheme.textMuted))
            context.fill(Path(CGRect(x: x, y: 10, width: 7, height: 2)), with: .color(PixelTheme.textMuted))
        }

        // Overhead cable trunks.
        var cable = Path()
        cable.move(to: CGPoint(x: 0, y: 30))
        cable.addLine(to: CGPoint(x: w * 0.18, y: 30))
        cable.addLine(to: CGPoint(x: w * 0.18, y: 40))
        cable.addLine(to: CGPoint(x: w * 0.85, y: 40))
        cable.addLine(to: CGPoint(x: w * 0.85, y: 30))
        cable.addLine(to: CGPoint(x: w, y: 30))
        context.stroke(cable, with: .color(PixelTheme.gold), lineWidth: 3)
        var blueCable = Path()
        blueCable.move(to: CGPoint(x: 0, y: 35))
        blueCable.addLine(to: CGPoint(x: w * 0.12, y: 35))
        blueCable.addLine(to: CGPoint(x: w * 0.12, y: 47))
        blueCable.addLine(to: CGPoint(x: w * 0.92, y: 47))
        context.stroke(blueCable, with: .color(PixelTheme.sky), lineWidth: 2)

        // Five or six rack cabinets, with status LEDs keyed to live vitals.
        let left: CGFloat = 12
        let gap: CGFloat = 7
        let rackWidth = max(31, (w - left * 2 - gap * CGFloat(rackCount - 1)) / CGFloat(rackCount))
        let rackHeight = floorY - 53
        for index in 0..<rackCount {
            let x = left + CGFloat(index) * (rackWidth + gap)
            let rack = CGRect(x: x, y: 50, width: rackWidth, height: rackHeight)
            context.fill(Path(CGRect(x: rack.minX + 3, y: rack.minY + 4, width: rack.width, height: rack.height)), with: .color(PixelTheme.border.opacity(0.22)))
            context.fill(Path(rack), with: .color(Color(hex: 0x342D46)))
            context.stroke(Path(rack), with: .color(PixelTheme.border), lineWidth: 2)
            context.fill(Path(CGRect(x: rack.minX + 4, y: rack.minY + 5, width: rack.width - 8, height: 8)), with: .color(PixelTheme.lavender))
            context.fill(Path(CGRect(x: rack.minX + rack.width - 9, y: rack.minY + 7, width: 3, height: 3)), with: .color(PixelTheme.cloud))

            let stressValue = stress[min(index, stress.count - 1)]
            let status = serverColor(for: stressValue)
            for row in 0..<5 {
                let y = rack.minY + 20 + CGFloat(row) * 13
                context.fill(Path(CGRect(x: rack.minX + 5, y: y, width: rack.width - 10, height: 7)), with: .color(Color(hex: 0x4D465C)))
                context.fill(Path(CGRect(x: rack.minX + 8, y: y + 2, width: max(5, rack.width * 0.32), height: 2)), with: .color(PixelTheme.sky.opacity(0.8)))
                let blinkOn = tick == 0 || ((tick + row + index) % 3 != 0)
                let led = CGRect(x: rack.maxX - 13, y: y + 2, width: 4, height: 4)
                context.fill(Path(led), with: .color(row == 0 ? status.opacity(blinkOn ? 1 : 0.22) : (row % 2 == 0 ? PixelTheme.mint : PixelTheme.gold).opacity(blinkOn ? 0.95 : 0.25)))
            }
            context.fill(Path(CGRect(x: rack.minX + 6, y: rack.maxY - 7, width: rack.width - 12, height: 2)), with: .color(PixelTheme.textMuted))
        }

        // Raised access floor, alternating panels and dark seams.
        context.fill(Path(CGRect(x: 0, y: floorY, width: w, height: h - floorY)), with: .color(PixelTheme.roomServer))
        context.fill(Path(CGRect(x: 0, y: floorY, width: w, height: 3)), with: .color(PixelTheme.border))
        let tileWidth = max(25, w / 8)
        for col in 0..<Int(ceil(w / tileWidth)) {
            let x = CGFloat(col) * tileWidth
            context.stroke(Path(CGRect(x: x, y: floorY + 3, width: tileWidth, height: h - floorY - 3)), with: .color(PixelTheme.border.opacity(0.42)), lineWidth: 1)
            if col % 2 == 0 {
                context.fill(Path(CGRect(x: x + 2, y: floorY + 5, width: tileWidth - 4, height: 4)), with: .color(PixelTheme.cloud.opacity(0.45)))
            }
        }
    }

    private var vitalsCard: some View {
        let v = monitor.vitals
        return IsoCard(borderColor: PixelTheme.border, padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                IsoServerStage(vitals: v, relayOnline: monitor.relay.agentRunning)
                vitalRow(
                    label: "CPU",
                    value: v.cpuFrac,
                    detail: "\(Int((v.cpuFrac * 100).rounded()))%",
                    invertColorScale: true
                )
                vitalRow(
                    label: "MEM",
                    value: v.memFrac,
                    detail: "\(Int((v.memFrac * 100).rounded()))%",
                    invertColorScale: true
                )
                vitalRow(
                    label: "DISK",
                    value: v.diskUsedFrac,
                    detail: String(format: "%.0f GB FREE", v.diskFreeGB),
                    invertColorScale: true
                )
                if let battPct = v.battPct {
                    vitalRow(
                        label: "BATT",
                        value: Double(battPct) / 100.0,
                        detail: "\(battPct)% \(v.battState.uppercased())",
                        invertColorScale: false
                    )
                }

                Rectangle()
                    .fill(PixelTheme.border.opacity(0.25))
                    .frame(height: 1)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("UPTIME")
                            .font(PixelTheme.mono(9, weight: .bold))
                            .foregroundStyle(PixelTheme.textMuted)
                        Text(v.uptime.isEmpty ? "—" : v.uptime)
                            .font(PixelTheme.mono(11, weight: .medium))
                            .foregroundStyle(PixelTheme.textPrimary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("TOP PROC")
                            .font(PixelTheme.mono(9, weight: .bold))
                            .foregroundStyle(PixelTheme.textMuted)
                        Text(v.topProc.isEmpty ? "—" : v.topProc)
                            .font(PixelTheme.mono(11, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                            .lineLimit(1)
                    }
                }
            }
        }
    }

    private func vitalRow(label: String, value: Double, detail: String, invertColorScale: Bool) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(PixelTheme.mono(11, weight: .bold))
                .foregroundStyle(PixelTheme.textPrimary)
                .frame(width: 44, alignment: .leading)

            PixelBar(
                value: value,
                segments: 10,
                blockWidth: 11,
                blockHeight: 11,
                invertColorScale: invertColorScale
            )

            Spacer(minLength: 4)

            Text(detail)
                .font(PixelTheme.mono(10, weight: .bold))
                .foregroundStyle(PixelTheme.textMuted)
        }
    }

    private var relayCard: some View {
        let r = monitor.relay
        return IsoCard(borderColor: PixelTheme.border, padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Rectangle()
                        .fill(PixelTheme.sky)
                        .frame(width: 8, height: 8)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                    Text("LINK STATUS")
                        .font(PixelTheme.mono(11, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(PixelTheme.textPrimary)
                }

                HStack(spacing: 8) {
                    Text("PHONE RELAY")
                        .font(PixelTheme.mono(11, weight: .medium))
                        .foregroundStyle(PixelTheme.textPrimary)
                    Spacer()
                    if r.agentRunning {
                        PixelBadge("ONLINE", color: PixelTheme.mint, filled: true)
                    } else if r.configured {
                        PixelBadge("STOPPED", color: PixelTheme.gold)
                    } else {
                        PixelBadge("UNCONFIGURED", color: PixelTheme.textMuted)
                    }
                }

                HStack(spacing: 8) {
                    Text("LAN MESH")
                        .font(PixelTheme.mono(11, weight: .medium))
                        .foregroundStyle(PixelTheme.textPrimary)
                    Spacer()
                    if r.lanRunning {
                        PixelBadge("RUNNING", color: PixelTheme.mint, filled: true)
                    } else {
                        PixelBadge("OFFLINE", color: PixelTheme.textMuted)
                    }
                }

                if !r.lanMachines.isEmpty {
                    HStack(spacing: 6) {
                        Text("NODES:")
                            .font(PixelTheme.mono(10, weight: .bold))
                            .foregroundStyle(PixelTheme.textMuted)
                        ForEach(r.lanMachines, id: \.self) { machine in
                            PixelBadge(machine, color: PixelTheme.sky)
                        }
                    }
                }
            }
        }
    }
}
