import AppKit
import SwiftUI
import AILinkMacCore

// MARK: - Boss Office Pixel Room Scene

struct BossRoomView: View {
    @ObservedObject var monitor: LinkMonitor
    var onSelectBoss: (OfficeWorker) -> Void = { _ in }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct BossClickEffect: Equatable {
        let bossId: String
        let text: String
        let color: Color
        let startedAt: TimeInterval
    }

    @State private var clickEffect: BossClickEffect? = nil
    @State private var clickCounts: [String: Int] = [:]
    @State private var mascotHopCount: Int = 0
    @State private var mascotHopOffset: CGFloat = 0
    @State private var mascotTipIndex: Int = -1
    @State private var mascotBubbleUntil: TimeInterval = 0

    private static let mascotTips: [String] = [
        "Click a boss at the desk to chat!",
        "Give a goal below to kick off a project.",
        "Completed projects earn a trophy on the shelf!",
        "Promote any studio worker with 👔."
    ]

    private var bosses: [OfficeWorker] {
        monitor.bosses
    }

    private var currentProject: BossProject? {
        monitor.bossProjects.first(where: { [.planning, .working, .reviewing].contains($0.status) })
            ?? monitor.bossProjects.first
    }

    private var doneProjectsCount: Int {
        monitor.bossProjects.filter { $0.status == .done }.count
    }

    private var todoCount: Int {
        currentProject?.tasks.filter { $0.status == .todo }.count ?? 0
    }

    private var doingCount: Int {
        currentProject?.tasks.filter { $0.status == .doing || $0.status == .review }.count ?? 0
    }

    private var doneTaskCount: Int {
        currentProject?.tasks.filter { $0.status == .done }.count ?? 0
    }

    private var mascotStatusText: String {
        if bosses.isEmpty { return "Hire a boss below!" }
        guard let latest = currentProject else { return "Ready for a goal!" }
        switch latest.status {
        case .planning: return "Boss is planning…"
        case .working:
            let n = max(1, latest.tasks.filter { $0.status == .doing }.count)
            return "\(n) task\(n == 1 ? "" : "s") in progress"
        case .reviewing: return "Reviewing work…"
        case .done: return "Project complete!"
        case .failed: return "Check project log!"
        }
    }

    var body: some View {
        PixelCard(borderColor: PixelTheme.border, padding: 0) {
            if reduceMotion {
                roomContent(time: Date().timeIntervalSinceReferenceDate)
            } else {
                LiveTimeline(by: 0.14) { context in
                    roomContent(time: context.date.timeIntervalSinceReferenceDate)
                }
            }
        }
        .frame(height: 248)
    }

    // MARK: - Responsive Geometry & Scene

    private struct BossSeat {
        let boss: OfficeWorker
        let seatPoint: CGPoint
    }

    private struct RoomLayout {
        let wallHeight: CGFloat
        let wallBoardRect: CGRect
        let windowRect: CGRect
        let trophyShelfRect: CGRect
        let execRugRect: CGRect
        let execDeskRect: CGRect
        let bossSeats: [BossSeat]
        let mascotPoint: CGPoint
        let meetingRugRect: CGRect
        let meetingTableRect: CGRect
        let meetingChairs: [CGRect]
        let plantPoints: [CGPoint]
    }

    private func computeLayout(size: CGSize) -> RoomLayout {
        let w = max(280, size.width)
        let h = max(180, size.height)
        let wallH: CGFloat = 58
        let compact = w < 440

        // Back wall: [Wall Board] [Window View] [Trophy Shelf]
        let wallPad: CGFloat = compact ? 10 : 14
        let boardW: CGFloat = compact ? 112 : min(176, max(130, round(w * 0.27)))
        let shelfW: CGFloat = compact ? 96 : min(168, max(120, round(w * 0.25)))
        let winW: CGFloat = compact
            ? max(54, w - wallPad * 2 - boardW - shelfW - 12)
            : min(144, max(84, round(w * 0.23)))
        let wallBoardRect = CGRect(x: wallPad, y: 8, width: boardW, height: 40)
        let windowRect = CGRect(x: round((w - winW) * 0.5), y: 8, width: winW, height: 40)
        let trophyShelfRect = CGRect(x: round(w - wallPad - shelfW), y: 12, width: shelfW, height: 36)

        // Floor zones
        let floorMidY = wallH + (h - wallH) * 0.52

        // Executive desk + seated bosses (left-center)
        let count = max(1, bosses.count)
        let deskW = min(compact ? 118 : w * 0.40, max(compact ? 92 : 116, CGFloat(count) * 48 + 26))
        let deskH: CGFloat = 22
        let execCenterX = round(w * (compact ? 0.30 : 0.31))
        let deskY = round(floorMidY - 8)
        let execDeskRect = CGRect(
            x: max(22, round(execCenterX - deskW * 0.5)),
            y: deskY,
            width: deskW,
            height: deskH
        )
        let execRugRect = execDeskRect.insetBy(dx: -16, dy: -22).offsetBy(dx: 0, dy: 4)

        var seats: [BossSeat] = []
        if !bosses.isEmpty {
            let step = execDeskRect.width / CGFloat(bosses.count + 1)
            for (i, boss) in bosses.enumerated() {
                let bx = round(execDeskRect.minX + step * CGFloat(i + 1))
                let by = execDeskRect.minY - 6
                seats.append(BossSeat(boss: boss, seatPoint: CGPoint(x: bx, y: by)))
            }
        }

        // Mascot standing beside executive desk
        let mascotX = min(round(w * 0.58), execDeskRect.maxX + (compact ? 22 : 34))
        let mascotY = execDeskRect.midY + 6

        // Meeting table + chairs (right side)
        let tableW: CGFloat = compact ? 58 : min(98, max(70, round(w * 0.16)))
        let tableH: CGFloat = 34
        let tableCenterX = round(w * (compact ? 0.80 : 0.79))
        let tableY = round(floorMidY - 4)
        let meetingTableRect = CGRect(
            x: min(w - tableW - 22, round(tableCenterX - tableW * 0.5)),
            y: tableY,
            width: tableW,
            height: tableH
        )
        let meetingRugRect = meetingTableRect.insetBy(dx: -18, dy: -16)

        let chairW: CGFloat = 12
        let chairH: CGFloat = 10
        let chairs: [CGRect] = [
            CGRect(x: meetingTableRect.minX - chairW - 4, y: meetingTableRect.midY - chairH * 0.5, width: chairW, height: chairH),
            CGRect(x: meetingTableRect.maxX + 4, y: meetingTableRect.midY - chairH * 0.5, width: chairW, height: chairH),
            CGRect(x: meetingTableRect.midX - chairW * 0.5, y: meetingTableRect.minY - chairH - 3, width: chairW, height: chairH),
            CGRect(x: meetingTableRect.midX - chairW * 0.5, y: meetingTableRect.maxY + 3, width: chairW, height: chairH)
        ]

        // Plants (back corners + lower-left corner)
        let plants: [CGPoint] = [
            CGPoint(x: 10, y: wallH + 6),
            CGPoint(x: w - 28, y: wallH + 6),
            CGPoint(x: 10, y: h - 30)
        ]

        return RoomLayout(
            wallHeight: wallH,
            wallBoardRect: wallBoardRect,
            windowRect: windowRect,
            trophyShelfRect: trophyShelfRect,
            execRugRect: execRugRect,
            execDeskRect: execDeskRect,
            bossSeats: seats,
            mascotPoint: CGPoint(x: mascotX, y: mascotY),
            meetingRugRect: meetingRugRect,
            meetingTableRect: meetingTableRect,
            meetingChairs: chairs,
            plantPoints: plants
        )
    }

    private func roomContent(time t: TimeInterval) -> some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let layout = computeLayout(size: geo.size)
            let selectedId = monitor.selectedOfficeWorkerId

            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    drawWallAndFloor(in: &ctx, size: size, layout: layout, time: t)
                    drawWindowView(in: &ctx, rect: layout.windowRect, time: t)
                    drawTrophyShelf(in: &ctx, rect: layout.trophyShelfRect, count: doneProjectsCount)
                    drawRugs(in: &ctx, layout: layout)
                    drawMeetingArea(in: &ctx, layout: layout)
                    for pt in layout.plantPoints {
                        drawPottedPlant(in: &ctx, x: pt.x, y: pt.y)
                    }
                    drawExecutiveArea(
                        in: &ctx,
                        layout: layout,
                        selectedId: selectedId,
                        time: t
                    )
                    if !reduceMotion, let eff = clickEffect {
                        if let seat = layout.bossSeats.first(where: { $0.boss.id == eff.bossId }) {
                            drawClickPulseRing(in: &ctx, at: seat.seatPoint, effect: eff, time: t)
                        }
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { loc in
                    if let hit = layout.bossSeats.min(by: {
                        hypot($0.seatPoint.x - loc.x, $0.seatPoint.y - loc.y) <
                            hypot($1.seatPoint.x - loc.x, $1.seatPoint.y - loc.y)
                    }), hypot(hit.seatPoint.x - loc.x, hit.seatPoint.y - loc.y) < 36 {
                        triggerBossClick(hit.boss)
                        return
                    }
                    if layout.execDeskRect.insetBy(dx: -4, dy: -18).contains(loc), bosses.count == 1, let only = bosses.first {
                        triggerBossClick(only)
                        return
                    }
                    if hypot(layout.mascotPoint.x - loc.x, layout.mascotPoint.y - loc.y) < 26 {
                        triggerMascotClick()
                        return
                    }
                    monitor.closeOfficeChat()
                }

                // Wall Board overlay (TODO / DOING / DONE counts for current project)
                wallBoardOverlay(rect: layout.wallBoardRect, compact: w < 440)
                    .allowsHitTesting(false)

                // Trophy overflow / empty label if needed
                if doneProjectsCount == 0 {
                    Text("TROPHIES")
                        .font(PixelTheme.mono(7.5, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(PixelTheme.textMuted)
                        .position(x: layout.trophyShelfRect.midX, y: layout.trophyShelfRect.maxY - 14)
                        .allowsHitTesting(false)
                }

                // Executive desk nameplate when empty, or per-boss nameplates
                if bosses.isEmpty {
                    Text("EMPTY DESK · HIRE A BOSS ↓")
                        .font(PixelTheme.mono(8.5, weight: .bold))
                        .foregroundStyle(PixelTheme.textMuted)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(PixelTheme.surface)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                        .position(x: layout.execDeskRect.midX, y: min(h - 14, layout.execDeskRect.maxY + 14))
                        .allowsHitTesting(false)
                } else {
                    ForEach(layout.bossSeats, id: \.boss.id) { seat in
                        let isSel = seat.boss.id == selectedId
                        let accent = PixelBotKind(kindString: seat.boss.cli).accentColor
                        Button {
                            triggerBossClick(seat.boss)
                        } label: {
                            Text("👔 \(seat.boss.name)")
                                .font(PixelTheme.mono(9, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                                .lineLimit(1)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(isSel ? accent : PixelTheme.surface)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: isSel ? 2 : 1.5))
                        }
                        .buttonStyle(.plain)
                        .position(
                            x: min(max(36, seat.seatPoint.x), max(36, w - 36)),
                            y: min(h - 14, layout.execDeskRect.maxY + 13)
                        )
                        .help("Click to chat with \(seat.boss.name)")
                    }
                }

                // Mascot sprite beside executive desk
                Button {
                    triggerMascotClick()
                } label: {
                    VStack(spacing: 1) {
                        MascotSpriteView(pixelSize: 2.25, animate: true, hopTrigger: mascotHopCount)
                            .offset(y: mascotHopOffset)
                        Text("MASCOT")
                            .font(PixelTheme.mono(7.5, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(PixelTheme.roomHR)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                    }
                }
                .buttonStyle(.plain)
                .position(x: layout.mascotPoint.x, y: layout.mascotPoint.y)
                .help("Click mascot for a tip!")

                // Speech bubble above clicked boss
                if let eff = clickEffect,
                   (t - eff.startedAt) < 1.8,
                   let seat = layout.bossSeats.first(where: { $0.boss.id == eff.bossId }) {
                    speechBubble(eff.text)
                        .position(
                            x: min(max(58, seat.seatPoint.x), max(58, w - 58)),
                            y: max(22, seat.seatPoint.y - 32)
                        )
                        .allowsHitTesting(false)
                }

                // Speech bubble above mascot when clicked (or showing brief tip)
                if mascotTipIndex >= 0 && t < mascotBubbleUntil {
                    let tip = Self.mascotTips[mascotTipIndex % Self.mascotTips.count]
                    speechBubble(tip)
                        .position(
                            x: min(max(80, layout.mascotPoint.x), max(80, w - 80)),
                            y: max(24, layout.mascotPoint.y - 38)
                        )
                        .allowsHitTesting(false)
                } else {
                    // Subtle live status tag in bottom-right corner
                    Text(mascotStatusText)
                        .font(PixelTheme.mono(8.5, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(PixelTheme.surface)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                        .position(x: max(80, w - 90), y: h - 14)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private func speechBubble(_ text: String) -> some View {
        VStack(spacing: 0) {
            Text(text)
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
    }

    private func wallBoardOverlay(rect: CGRect, compact: Bool) -> some View {
        VStack(spacing: 3) {
            HStack(spacing: 4) {
                Text(compact ? "BOARD" : "PROJECT BOARD")
                    .font(PixelTheme.mono(compact ? 7.5 : 8, weight: .heavy))
                    .tracking(0.5)
                    .foregroundStyle(PixelTheme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let p = currentProject {
                    Text(p.status.rawValue.uppercased())
                        .font(PixelTheme.mono(7, weight: .bold))
                        .foregroundStyle(PixelTheme.textMuted)
                        .lineLimit(1)
                }
            }
            HStack(spacing: compact ? 3 : 5) {
                boardChip(label: compact ? "T" : "TODO", count: todoCount, color: PixelTheme.roomHR, compact: compact)
                boardChip(label: compact ? "D" : "DOING", count: doingCount, color: PixelTheme.gold, compact: compact)
                boardChip(label: compact ? "✓" : "DONE", count: doneTaskCount, color: PixelTheme.mint, compact: compact)
            }
        }
        .padding(.horizontal, compact ? 5 : 7)
        .padding(.vertical, 4)
        .frame(width: rect.width, height: rect.height)
        .background(PixelTheme.surface)
        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
        .position(x: rect.midX, y: rect.midY)
    }

    private func boardChip(label: String, count: Int, color: Color, compact: Bool) -> some View {
        HStack(spacing: 2) {
            Text(label)
                .font(PixelTheme.mono(compact ? 7 : 7.5, weight: .bold))
                .foregroundStyle(PixelTheme.textPrimary)
            Text("\(count)")
                .font(PixelTheme.mono(compact ? 8 : 9, weight: .heavy))
                .foregroundStyle(PixelTheme.textPrimary)
        }
        .padding(.horizontal, compact ? 3 : 4)
        .padding(.vertical, 1.5)
        .frame(maxWidth: .infinity)
        .background(color.opacity(0.6))
        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
    }

    // MARK: - Actions

    private func triggerBossClick(_ boss: OfficeWorker) {
        Sfx.play(.click)
        Sfx.play(.hop)
        let count = clickCounts[boss.id, default: 0]
        clickCounts[boss.id] = count + 1
        let lines: [String]
        switch boss.state {
        case .waiting: lines = ["Need your input!", "Decision time!", "Check in!"]
        case .working: lines = ["Coordinating…", "On it!", "Reviewing…"]
        case .idle: lines = ["What's the goal?", "Ready to lead!", "Let's ship!"]
        }
        let now = Date().timeIntervalSinceReferenceDate
        let color = PixelBotKind(kindString: boss.cli).accentColor
        clickEffect = BossClickEffect(bossId: boss.id, text: lines[count % lines.count], color: color, startedAt: now)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            if clickEffect?.startedAt == now {
                clickEffect = nil
            }
        }
        monitor.selectOfficeWorker(boss)
        onSelectBoss(boss)
    }

    private func triggerMascotClick() {
        Sfx.play(.mascot)
        mascotHopCount += 1
        mascotTipIndex = (mascotTipIndex + 1) % Self.mascotTips.count
        mascotBubbleUntil = Date().timeIntervalSinceReferenceDate + 3.0
        guard !reduceMotion else { return }
        withAnimation(.easeOut(duration: 0.12)) {
            mascotHopOffset = -7
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.13) {
            withAnimation(.easeIn(duration: 0.12)) {
                mascotHopOffset = 0
            }
        }
    }

    // MARK: - Canvas Drawing (Matches Studio Floor Style)

    private func drawWallAndFloor(in ctx: inout GraphicsContext, size: CGSize, layout: RoomLayout, time: TimeInterval) {
        // Cream wall + ink wainscoting line
        ctx.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: layout.wallHeight)), with: .color(PixelTheme.bg))
        ctx.fill(Path(CGRect(x: 0, y: layout.wallHeight - 3, width: size.width, height: 3)), with: .color(PixelTheme.border))

        // Wood tile/plank floor (matches LivingOfficeFloor)
        let tileH: CGFloat = 16
        let tileW: CGFloat = 44
        var y: CGFloat = layout.wallHeight
        var row = 0
        while y < size.height {
            let offset: CGFloat = (row % 2 == 0) ? 0 : tileW * 0.5
            ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: tileH)), with: .color(PixelTheme.wood))
            ctx.fill(Path(CGRect(x: 0, y: y + tileH - 1.5, width: size.width, height: 1.5)), with: .color(PixelTheme.woodDark.opacity(0.65)))
            var x: CGFloat = -offset
            while x < size.width {
                if x > 0 {
                    ctx.fill(Path(CGRect(x: x, y: y, width: 1.5, height: tileH)), with: .color(PixelTheme.woodDark.opacity(0.55)))
                }
                x += tileW
            }
            y += tileH
            row += 1
        }
    }

    private func drawWindowView(in ctx: inout GraphicsContext, rect: CGRect, time: TimeInterval) {
        let pane = rect.insetBy(dx: 3, dy: 3)
        ctx.fill(Path(rect), with: .color(PixelTheme.surface))
        ctx.fill(Path(pane), with: .color(PixelTheme.worldSky))

        // Distant pixel skyline along window sill
        let sillY = pane.maxY
        let buildings: [(CGFloat, CGFloat, CGFloat)] = [
            (0.05, 0.16, 10), (0.22, 0.18, 14), (0.43, 0.14, 9), (0.60, 0.20, 13), (0.82, 0.14, 8)
        ]
        for (fx, fw, bh) in buildings {
            let bx = pane.minX + pane.width * fx
            let bw = pane.width * fw
            ctx.fill(Path(CGRect(x: bx, y: sillY - bh, width: bw, height: bh)), with: .color(PixelTheme.street.opacity(0.55)))
        }

        // Sun & drifting cloud
        ctx.fill(Path(CGRect(x: pane.minX + 5, y: pane.minY + 3, width: 8, height: 8)), with: .color(PixelTheme.gold))
        let cloudSpan = max(16, pane.width - 18)
        let shift = reduceMotion ? cloudSpan * 0.45 : CGFloat((time * 5).truncatingRemainder(dividingBy: Double(cloudSpan)))
        let cx = pane.minX + 4 + shift
        ctx.fill(Path(CGRect(x: cx, y: pane.minY + 12, width: 14, height: 5)), with: .color(PixelTheme.cloud))
        ctx.fill(Path(CGRect(x: cx + 3, y: pane.minY + 9, width: 8, height: 4)), with: .color(PixelTheme.cloud))

        // Muntins + ink outline
        ctx.fill(Path(CGRect(x: pane.midX - 1.5, y: pane.minY, width: 3, height: pane.height)), with: .color(PixelTheme.surface))
        ctx.fill(Path(CGRect(x: pane.minX, y: pane.midY - 1, width: pane.width, height: 2)), with: .color(PixelTheme.surface))
        ctx.stroke(Path(rect), with: .color(PixelTheme.border), lineWidth: 2)
    }

    private func drawTrophyShelf(in ctx: inout GraphicsContext, rect: CGRect, count: Int) {
        // Wall plaque backdrop
        let shelfY = rect.maxY - 6
        let plank = CGRect(x: rect.minX, y: shelfY, width: rect.width, height: 6)
        ctx.fill(Path(plank), with: .color(PixelTheme.woodDark))
        ctx.fill(Path(CGRect(x: rect.minX + 2, y: shelfY + 1, width: rect.width - 4, height: 2)), with: .color(PixelTheme.wood))
        ctx.stroke(Path(plank), with: .color(PixelTheme.border), lineWidth: 1.5)

        // Shelf brackets
        ctx.fill(Path(CGRect(x: rect.minX + 8, y: shelfY + 6, width: 4, height: 5)), with: .color(PixelTheme.border))
        ctx.fill(Path(CGRect(x: rect.maxX - 12, y: shelfY + 6, width: 4, height: 5)), with: .color(PixelTheme.border))

        // One pixel trophy per done project
        guard count > 0 else { return }
        let slotW: CGFloat = 15
        let maxSlots = max(1, Int((rect.width - 10) / slotW))
        let visible = min(count, maxSlots)
        let startX = rect.minX + 6

        for i in 0..<visible {
            let tx = startX + CGFloat(i) * slotW
            drawPixelTrophy(in: &ctx, x: tx, baseY: shelfY)
        }
    }

    private func drawPixelTrophy(in ctx: inout GraphicsContext, x: CGFloat, baseY: CGFloat) {
        // Base
        let base = CGRect(x: x + 2, y: baseY - 4, width: 8, height: 4)
        ctx.fill(Path(base), with: .color(PixelTheme.border))
        // Stem
        ctx.fill(Path(CGRect(x: x + 5, y: baseY - 7, width: 2, height: 3)), with: .color(PixelTheme.gold))
        // Handles
        ctx.fill(Path(CGRect(x: x, y: baseY - 14, width: 2, height: 5)), with: .color(PixelTheme.gold))
        ctx.fill(Path(CGRect(x: x + 10, y: baseY - 14, width: 2, height: 5)), with: .color(PixelTheme.gold))
        // Cup
        let cup = CGRect(x: x + 2, y: baseY - 16, width: 8, height: 9)
        ctx.fill(Path(cup), with: .color(PixelTheme.gold))
        ctx.fill(Path(CGRect(x: x + 3, y: baseY - 15, width: 2, height: 5)), with: .color(PixelTheme.roomHR))
        ctx.stroke(Path(cup), with: .color(PixelTheme.border), lineWidth: 1.2)
    }

    private func drawRugs(in ctx: inout GraphicsContext, layout: RoomLayout) {
        // Executive lavender rug
        ctx.fill(Path(layout.execRugRect), with: .color(PixelTheme.lavender.opacity(0.35)))
        ctx.stroke(Path(layout.execRugRect), with: .color(PixelTheme.border), lineWidth: 1.5)
        ctx.stroke(Path(layout.execRugRect.insetBy(dx: 3, dy: 3)), with: .color(PixelTheme.surface.opacity(0.7)), lineWidth: 1)

        // Meeting coral rug
        ctx.fill(Path(layout.meetingRugRect), with: .color(PixelTheme.roomMeeting.opacity(0.55)))
        ctx.stroke(Path(layout.meetingRugRect), with: .color(PixelTheme.border), lineWidth: 1.5)
        ctx.stroke(Path(layout.meetingRugRect.insetBy(dx: 3, dy: 3)), with: .color(PixelTheme.surface.opacity(0.7)), lineWidth: 1)
    }

    private func drawMeetingArea(in ctx: inout GraphicsContext, layout: RoomLayout) {
        for chair in layout.meetingChairs {
            ctx.fill(Path(chair), with: .color(PixelTheme.sky.opacity(0.85)))
            ctx.stroke(Path(chair), with: .color(PixelTheme.border), lineWidth: 1.5)
        }

        let t = layout.meetingTableRect
        ctx.fill(Path(t), with: .color(PixelTheme.woodDark))
        ctx.fill(Path(CGRect(x: t.minX + 2, y: t.minY + 2, width: t.width - 4, height: t.height - 6)), with: .color(PixelTheme.wood))
        ctx.stroke(Path(t), with: .color(PixelTheme.border), lineWidth: 2)

        // Blueprint paper & coffee mugs on meeting table
        let paper = CGRect(x: t.midX - 10, y: t.midY - 6, width: 16, height: 10)
        ctx.fill(Path(paper), with: .color(PixelTheme.surface))
        ctx.stroke(Path(paper), with: .color(PixelTheme.border), lineWidth: 1)
        ctx.fill(Path(CGRect(x: paper.minX + 3, y: paper.minY + 3, width: 9, height: 1.5)), with: .color(PixelTheme.sky))
        ctx.fill(Path(CGRect(x: paper.minX + 3, y: paper.minY + 6, width: 6, height: 1.5)), with: .color(PixelTheme.coral))

        let mug = CGRect(x: t.minX + 8, y: t.midY - 3, width: 5, height: 5)
        ctx.fill(Path(mug), with: .color(PixelTheme.coral))
        ctx.stroke(Path(mug), with: .color(PixelTheme.border), lineWidth: 1)
    }

    private func drawExecutiveArea(in ctx: inout GraphicsContext, layout: RoomLayout, selectedId: String?, time: TimeInterval) {
        let desk = layout.execDeskRect

        // High-back executive chair(s) behind the desk
        if layout.bossSeats.isEmpty {
            let chair = CGRect(x: desk.midX - 11, y: desk.minY - 18, width: 22, height: 18)
            drawExecutiveChair(in: &ctx, rect: chair, selected: false)
        } else {
            for seat in layout.bossSeats {
                let chair = CGRect(x: seat.seatPoint.x - 11, y: seat.seatPoint.y - 16, width: 22, height: 18)
                drawExecutiveChair(in: &ctx, rect: chair, selected: seat.boss.id == selectedId)
            }
            // Seated boss sprites behind the desk
            for seat in layout.bossSeats {
                drawSeatedBoss(in: &ctx, seat: seat, selected: seat.boss.id == selectedId, time: time)
            }
        }

        // Big executive desk in front of seated bosses
        ctx.fill(Path(desk), with: .color(PixelTheme.woodDark))
        ctx.fill(Path(CGRect(x: desk.minX + 2, y: desk.minY + 2, width: desk.width - 4, height: 7)), with: .color(PixelTheme.wood))
        ctx.stroke(Path(desk), with: .color(PixelTheme.border), lineWidth: 2)

        // Gold executive nameplate trim on front of desk
        let plaque = CGRect(x: desk.midX - 16, y: desk.maxY - 9, width: 32, height: 5)
        ctx.fill(Path(plaque), with: .color(PixelTheme.gold))
        ctx.stroke(Path(plaque), with: .color(PixelTheme.border), lineWidth: 1)

        // Desk monitor(s) & lamp
        let monCenters: [CGFloat] = layout.bossSeats.isEmpty
            ? [desk.midX]
            : layout.bossSeats.map { $0.seatPoint.x }
        for (idx, mx) in monCenters.enumerated() {
            let bossState = layout.bossSeats.indices.contains(idx) ? layout.bossSeats[idx].boss.state : .idle
            let bossKind = layout.bossSeats.indices.contains(idx) ? PixelBotKind(kindString: layout.bossSeats[idx].boss.cli) : .agy
            let mon = CGRect(x: mx - 9, y: desk.minY - 7, width: 18, height: 11)
            let screenColor: Color = {
                if bossState == .working {
                    return (!reduceMotion && Int(time * 4) % 2 == 0) ? bossKind.accentColor : PixelTheme.gold
                } else if bossState == .waiting {
                    return PixelTheme.crimson
                }
                return PixelTheme.glass
            }()
            ctx.fill(Path(mon), with: .color(PixelTheme.surface))
            ctx.stroke(Path(mon), with: .color(PixelTheme.border), lineWidth: 1.5)
            ctx.fill(Path(mon.insetBy(dx: 2, dy: 2)), with: .color(screenColor))
        }

        // Tiny gold desk lamp on left edge of executive desk
        let lampBase = CGRect(x: desk.minX + 5, y: desk.minY - 1, width: 6, height: 3)
        let lampShade = CGRect(x: desk.minX + 4, y: desk.minY - 7, width: 9, height: 5)
        ctx.fill(Path(lampBase), with: .color(PixelTheme.border))
        ctx.fill(Path(lampShade), with: .color(PixelTheme.gold))
        ctx.stroke(Path(lampShade), with: .color(PixelTheme.border), lineWidth: 1)
    }

    private func drawExecutiveChair(in ctx: inout GraphicsContext, rect: CGRect, selected: Bool) {
        ctx.fill(Path(rect), with: .color(PixelTheme.lavender))
        ctx.fill(Path(rect.insetBy(dx: 2, dy: 2)), with: .color(PixelTheme.border.opacity(0.25)))
        ctx.stroke(Path(rect), with: .color(selected ? PixelTheme.gold : PixelTheme.border), lineWidth: selected ? 2 : 1.5)
    }

    private func drawSeatedBoss(in ctx: inout GraphicsContext, seat: BossSeat, selected: Bool, time: TimeInterval) {
        let boss = seat.boss
        let bot = PixelBotKind(kindString: boss.cli)
        let hopOffset: CGFloat = {
            guard !reduceMotion, let eff = clickEffect, eff.bossId == boss.id else { return 0 }
            let elapsed = time - eff.startedAt
            if elapsed >= 0 && elapsed < 0.18 { return -4 }
            if elapsed >= 0.18 && elapsed < 0.35 { return -2 }
            return 0
        }()
        let bob: CGFloat = (!reduceMotion && boss.state == .working && Int(time * 3) % 2 == 0) ? -1 : 0
        let x = seat.seatPoint.x
        let y = seat.seatPoint.y + bob + hopOffset

        // Head
        let headRect = CGRect(x: x - 9, y: y - 14, width: 18, height: 14)
        ctx.fill(Path(headRect), with: .color(bot.accentColor))
        ctx.fill(Path(CGRect(x: x - 7, y: y - 12, width: 14, height: 4)), with: .color(bot.highlightColor))
        ctx.stroke(Path(headRect), with: .color(PixelTheme.border), lineWidth: 1.5)

        // Eyes (blink occasionally when idle)
        let isBlinking = !reduceMotion && boss.state == .idle && (Int(time * 2.2) % 7 == 0)
        if !isBlinking {
            ctx.fill(Path(CGRect(x: x - 5, y: y - 7, width: 3, height: 3)), with: .color(PixelTheme.border))
            ctx.fill(Path(CGRect(x: x + 2, y: y - 7, width: 3, height: 3)), with: .color(PixelTheme.border))
        } else {
            ctx.fill(Path(CGRect(x: x - 5, y: y - 6, width: 3, height: 1.5)), with: .color(PixelTheme.border))
            ctx.fill(Path(CGRect(x: x + 2, y: y - 6, width: 3, height: 1.5)), with: .color(PixelTheme.border))
        }

        // Torso + crisp executive tie
        let bodyRect = CGRect(x: x - 7, y: y, width: 14, height: 7)
        ctx.fill(Path(bodyRect), with: .color(bot.shadowColor))
        ctx.stroke(Path(bodyRect), with: .color(PixelTheme.border), lineWidth: 1.5)
        ctx.fill(Path(CGRect(x: x - 2, y: y + 1, width: 4, height: 2)), with: .color(PixelTheme.surface))
        ctx.fill(Path(CGRect(x: x - 1, y: y + 2, width: 2, height: 4)), with: .color(PixelTheme.coral))

        if boss.state == .working {
            let sx = (!reduceMotion && Int(time * 4) % 2 == 0) ? x - 11 : x + 9
            ctx.fill(Path(CGRect(x: sx, y: y - 20, width: 4, height: 4)), with: .color(PixelTheme.gold))
        } else if boss.state == .waiting {
            ctx.fill(Path(CGRect(x: x - 2, y: y - 25, width: 4, height: 6)), with: .color(PixelTheme.crimson))
            ctx.fill(Path(CGRect(x: x - 2, y: y - 18, width: 4, height: 3)), with: .color(PixelTheme.crimson))
        }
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

    private func drawClickPulseRing(in ctx: inout GraphicsContext, at pt: CGPoint, effect: BossClickEffect, time: TimeInterval) {
        let elapsed = time - effect.startedAt
        guard elapsed >= 0, elapsed < 0.45 else { return }
        let p = CGFloat(elapsed / 0.45)
        let rw = 20 + 26 * p
        let rh = 10 + 16 * p
        let rect = CGRect(x: pt.x - rw * 0.5, y: pt.y - 4 - rh * 0.5, width: rw, height: rh)
        ctx.stroke(Path(rect), with: .color(effect.color.opacity(1.0 - Double(p) * 0.8)), lineWidth: 2)
    }
}

// MARK: - Boss Chat Drawer (Same Worker Chat Experience)

struct BossChatDrawer: View {
    @ObservedObject var monitor: LinkMonitor
    let boss: OfficeWorker

    @FocusState private var isChatFocused: Bool
    @State private var draftMessage = ""

    private var isWorking: Bool { boss.state == .working }

    var body: some View {
        let bot = PixelBotKind(kindString: boss.cli)
        let acctName = monitor.accounts.first(where: {
            $0.cli.lowercased() == boss.cli.lowercased() &&
            $0.account.lowercased() == boss.account.lowercased()
        })?.displayName ?? boss.account

        PixelCard(borderColor: PixelTheme.border, padding: 0) {
            VStack(spacing: 0) {
                // Header
                HStack(spacing: 6) {
                    PixelSpriteView(kind: bot, state: PixelBotState(boss.state), pixelSize: 2)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text("👔 \(boss.name)")
                                .font(PixelTheme.mono(12, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                                .lineLimit(1)
                            PixelBadge(boss.cli, color: bot.accentColor)
                            PixelBadge(acctName, color: PixelTheme.roomHR)
                        }
                        Text("BOSS OFFICE")
                            .font(PixelTheme.mono(9, weight: .regular))
                            .foregroundStyle(PixelTheme.textMuted)
                            .lineLimit(1)
                    }

                    Spacer()

                    Button {
                        Sfx.play(.click)
                        monitor.clearOfficeChat(boss)
                    } label: {
                        Text("NEW")
                            .font(PixelTheme.mono(9, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 3)
                            .background(PixelTheme.surface)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                    .help("Clear chat & start fresh session")

                    PixelButton("×", tone: .neutral) {
                        monitor.closeOfficeChat()
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(PixelTheme.lavender.opacity(0.35))

                Rectangle().fill(PixelTheme.border).frame(height: 2)

                // Messages
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            if boss.messages.isEmpty && !isWorking {
                                Text("Chat with boss \(boss.name) (\(boss.cli)).\nType /clear or /close for commands.")
                                    .font(PixelTheme.mono(10, weight: .regular))
                                    .foregroundStyle(PixelTheme.textMuted)
                                    .padding(.vertical, 16)
                                    .frame(maxWidth: .infinity, alignment: .center)
                            } else {
                                ForEach(boss.messages) { msg in
                                    BossChatBubble(message: msg, accent: bot.accentColor)
                                        .id(msg.id)
                                }
                            }

                            if isWorking {
                                HStack(spacing: 6) {
                                    PixelSpriteView(kind: bot, state: .working, pixelSize: 1.5)
                                    Text("\(boss.name) is working…")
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
                    .onChange(of: boss.messages.count) { _, _ in
                        if let last = boss.messages.last {
                            withAnimation(.easeOut(duration: 0.15)) {
                                proxy.scrollTo(last.id, anchor: .bottom)
                            }
                        }
                    }
                    .onChange(of: boss.state) { _, next in
                        if next == .working {
                            proxy.scrollTo("working-indicator", anchor: .bottom)
                        }
                    }
                }

                Rectangle().fill(PixelTheme.border).frame(height: 2)

                // Input bar
                HStack(spacing: 6) {
                    TextField("Message boss or /cmd…", text: $draftMessage)
                        .textFieldStyle(.plain)
                        .font(PixelTheme.mono(11, weight: .regular))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .focused($isChatFocused)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .background(PixelTheme.bg)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                        .onSubmit { submitDraft() }
                        .onAppear {
                            DispatchQueue.main.async {
                                isChatFocused = true
                            }
                        }

                    PixelButton("SEND", icon: .play, tone: .accent(PixelTheme.mint)) {
                        submitDraft()
                    }
                    .disabled(isWorking || draftMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(8)
                .background(PixelTheme.surface)
            }
        }
    }

    private func submitDraft() {
        let clean = draftMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        if clean.hasPrefix("/") {
            let cmd = clean.split(separator: " ").first.map { String($0).lowercased() } ?? clean.lowercased()
            draftMessage = ""
            switch cmd {
            case "/clear", "/new":
                monitor.clearOfficeChat(boss)
            case "/close":
                monitor.closeOfficeChat()
            case "/help":
                monitor.appendLocalOfficeNote("/clear, /new — fresh session\n/close — close chat", to: boss)
            default:
                monitor.appendLocalOfficeNote("Unknown command \(cmd). Try /clear, /close, /help.", to: boss)
            }
            return
        }
        guard !isWorking else { return }
        draftMessage = ""
        Sfx.play(.typing)
        monitor.sendOfficeMessage(clean, to: boss)
        isChatFocused = true
    }
}

private struct BossChatBubble: View {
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
