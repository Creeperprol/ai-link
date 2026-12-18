import SwiftUI

struct PhoneFloorWorker: Identifiable, Equatable {
    let id: String
    let name: String
    let cli: String
    let dept: String
    let state: PixelBotState
    let isBoss: Bool
    let deskIndex: Int
}

struct PhoneStudioFloor: View {
    let studioSeed: String
    let workers: [PhoneFloorWorker]
    let selectedWorkerId: String?
    let carpetColor: Color
    let reduceMotion: Bool
    let onTapWorker: (PhoneFloorWorker) -> Void
    let onClearSelection: () -> Void

    @State private var clickEffect: ClickEffect?
    @State private var dustEffect: DustEffect?
    @State private var clickCounts: [String: Int] = [:]
    @State private var youTarget: CGPoint?
    @State private var showElevatorPicker = false
    @AppStorage(ViewStyle.key) private var viewStyle: String = ViewStyle.iso

    private var isoOn: Bool { ViewStyle.isIso(viewStyle) }

    private struct ClickEffect: Equatable {
        let workerId: String
        let text: String
        let color: Color
        let startedAt: TimeInterval
    }

    private struct DustEffect: Equatable {
        let point: CGPoint
        let startedAt: TimeInterval
    }

    var body: some View {
        let depts = PhoneFloorPlan.activeDepartments(for: workers)
        let maxWorkersInDept = Dictionary(grouping: workers, by: { PhoneFloorPlan.normalizedDept($0.dept) })
            .values.map(\.count).max() ?? 0
        let baseHeight: CGFloat = {
            if depts.count <= 1 {
                return maxWorkersInDept > 3 ? 240 : 210
            } else if depts.count == 2 {
                return maxWorkersInDept > 2 ? 235 : 205
            } else {
                return 295
            }
        }()

        let zoom: CGFloat = 1.28
        let isoHeight: CGFloat = depts.count <= 2 ? 232 : 286
        GeometryReader { outer in
            let logicalSize = CGSize(width: outer.size.width / zoom, height: outer.size.height / zoom)
            PixelCard(backgroundColor: PixelTheme.surface, padding: 0) {
                Group {
                    if reduceMotion {
                        floorBranch(time: 0)
                            .frame(width: logicalSize.width, height: logicalSize.height)
                    } else {
                        TimelineView(.periodic(from: .now, by: 0.14)) { ctx in
                            floorBranch(time: ctx.date.timeIntervalSinceReferenceDate)
                                .frame(width: logicalSize.width, height: logicalSize.height)
                        }
                    }
                }
                .frame(width: logicalSize.width, height: logicalSize.height)
                .scaleEffect(zoom)
                .frame(width: outer.size.width, height: outer.size.height)
                .clipped()
            }
            .frame(width: outer.size.width, height: outer.size.height)
        }
        .frame(height: (isoOn ? isoHeight : baseHeight) * zoom)
        .sheet(isPresented: $showElevatorPicker) {
            PhoneElevatorSheet(currentStudioSeed: studioSeed)
        }
    }

    @ViewBuilder
    private func floorBranch(time t: TimeInterval) -> some View {
        if isoOn {
            isoFloorContent(time: t)
        } else {
            floorContent(time: t)
        }
    }

    private func floorContent(time t: TimeInterval) -> some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let plan = PhoneFloorPlan.build(workers: workers, size: geo.size)
            let placements = PhoneFloorPlan.placeWorkers(workers, in: plan.zones)
            let fill = PhoneStudioFill.build(
                seedKey: studioSeed,
                plan: plan,
                placements: placements,
                size: geo.size
            )
            let positions = computePositions(
                placements: placements,
                spots: fill.strollSpots,
                plan: plan,
                time: t
            )
            let defaultYou = CGPoint(x: w * 0.5, y: max(90, h - 26))
            let youPos = youTarget ?? defaultYou

            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    drawRoomBackground(in: &ctx, size: size, time: t)
                    drawDepartmentZones(in: &ctx, plan: plan)
                    drawRugs(in: &ctx, rugs: fill.rugs)
                    drawElevatorDoor(in: &ctx, size: size, playerPos: youPos, time: t)
                    drawBackWallProps(in: &ctx, size: size)
                    drawFillProps(in: &ctx, props: fill.props, time: t)

                    for p in placements {
                        drawWorkerDesk(
                            in: &ctx,
                            at: p.deskCenter,
                            worker: p.worker,
                            selected: p.worker.id == selectedWorkerId,
                            time: t
                        )
                    }

                    if !reduceMotion, let dust = dustEffect {
                        drawDustPuff(in: &ctx, dust: dust, time: t)
                    }

                    for pos in positions where !reduceMotion {
                        if let eff = clickEffect, eff.workerId == pos.worker.id {
                            drawClickPulseRing(in: &ctx, at: pos, effect: eff, time: t)
                        }
                    }

                    for pos in positions where pos.y < youPos.y {
                        drawWorkerSprite(in: &ctx, pos: pos, selected: pos.worker.id == selectedWorkerId, time: t)
                    }
                    drawYouAvatar(in: &ctx, at: youPos, time: t)
                    for pos in positions where pos.y >= youPos.y {
                        drawWorkerSprite(in: &ctx, pos: pos, selected: pos.worker.id == selectedWorkerId, time: t)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { loc in
                    if let hit = positions.min(by: {
                        hypot($0.x - loc.x, $0.y - loc.y) < hypot($1.x - loc.x, $1.y - loc.y)
                    }), hypot(hit.x - loc.x, hit.y - loc.y) < 42 {
                        triggerWorkerTap(hit.worker)
                        return
                    }
                    for p in placements {
                        if hypot(p.deskCenter.x - loc.x, p.deskCenter.y - loc.y) < 38 {
                            triggerWorkerTap(p.worker)
                            return
                        }
                    }
                    if elevatorDoorTapRect(for: geo.size).contains(loc) {
                        showElevatorPicker = true
                        return
                    }
                    triggerEmptyFloorTap(at: loc, size: geo.size)
                }

                // Nameplates under each worker
                ForEach(positions, id: \.worker.id) { pos in
                    let isSel = pos.worker.id == selectedWorkerId
                    let color = PixelBotKind(kindString: pos.worker.cli).accentColor
                    Text((pos.worker.isBoss ? "👔 " : "") + pos.worker.name)
                        .font(PixelTheme.mono(8.5, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .lineLimit(1)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1.5)
                        .background(isSel ? color : PixelTheme.surface)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: isSel ? 2 : 1.5))
                        .position(
                            x: min(max(32, pos.x), max(32, w - 32)),
                            y: min(pos.y + 20, max(20, h - 12))
                        )
                        .allowsHitTesting(false)
                }

                // YOU tag
                Text("YOU")
                    .font(PixelTheme.mono(7.5, weight: .heavy))
                    .foregroundStyle(PixelTheme.surface)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Color(hex: 0x3558E6))
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                    .position(
                        x: min(max(24, youPos.x), max(24, w - 24)),
                        y: min(youPos.y + 18, max(20, h - 10))
                    )
                    .allowsHitTesting(false)

                // Speech bubble above clicked worker
                if let eff = clickEffect,
                   (t - eff.startedAt) < 1.65,
                   let pos = positions.first(where: { $0.worker.id == eff.workerId }) {
                    let bx = min(max(56, pos.x), max(56, w - 56))
                    let by = max(22, pos.y - 34)
                    VStack(spacing: 0) {
                        Text(eff.text)
                            .font(PixelTheme.mono(9, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(PixelTheme.surface)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                            .background(Rectangle().fill(PixelTheme.shadow).offset(x: 2, y: 2))
                        Rectangle()
                            .fill(PixelTheme.border)
                            .frame(width: 4, height: 3)
                    }
                    .position(x: bx, y: by)
                    .allowsHitTesting(false)
                }
            }
        }
    }

    // MARK: - Interactions

    private func triggerWorkerTap(_ worker: PhoneFloorWorker) {
        let now = Date().timeIntervalSinceReferenceDate
        let line = nextSpeechLine(for: worker)
        let color = PixelBotKind(kindString: worker.cli).accentColor
        clickEffect = ClickEffect(workerId: worker.id, text: line, color: color, startedAt: now)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.65) {
            if clickEffect?.startedAt == now { clickEffect = nil }
        }
        onTapWorker(worker)
    }

    private func elevatorDoorTapRect(for size: CGSize) -> CGRect {
        CGRect(
            x: max(0, size.width - 42),
            y: max(0, size.height - 40),
            width: 42,
            height: 40
        )
    }

    private func triggerEmptyFloorTap(at point: CGPoint, size: CGSize) {
        let clamped = CGPoint(
            x: min(max(24, point.x), max(24, size.width - 24)),
            y: min(max(72, point.y), max(72, size.height - 20))
        )
        youTarget = clamped
        if !reduceMotion {
            let now = Date().timeIntervalSinceReferenceDate
            dustEffect = DustEffect(point: clamped, startedAt: now)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                if dustEffect?.startedAt == now { dustEffect = nil }
            }
        }
        onClearSelection()
    }

    private func nextSpeechLine(for worker: PhoneFloorWorker) -> String {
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
            lines = ["Hi boss!", "What's up?", "Ready!"]
        }
        return lines[count % lines.count]
    }

    // MARK: - Strolling Worker Positions

    private struct WorkerPos {
        let worker: PhoneFloorWorker
        let x: CGFloat
        let y: CGFloat
        let moving: Bool
        let facingLeft: Bool
    }

    private func computePositions(
        placements: [PhoneWorkerPlacement],
        spots: [CGPoint],
        plan: PhoneFloorPlan,
        time: TimeInterval
    ) -> [WorkerPos] {
        let fallbackSpots = spots.isEmpty
            ? [CGPoint(x: plan.corridorRect.midX, y: plan.corridorRect.midY)]
            : spots

        return placements.enumerated().map { idx, p in
            let seatX = p.deskCenter.x
            let seatY = p.deskCenter.y + 10
            if reduceMotion || p.worker.state != .idle {
                return WorkerPos(worker: p.worker, x: seatX, y: seatY, moving: false, facingLeft: false)
            }

            let cycle: TimeInterval = 7.5 + Double(idx % 4) * 1.7
            let legs = fallbackSpots.count + 1
            let phase = (time + Double(idx) * 2.9).truncatingRemainder(dividingBy: cycle * Double(legs))
            let leg = Int(phase / cycle)
            let frac = phase.truncatingRemainder(dividingBy: cycle) / cycle

            let fromPt = leg == 0 ? CGPoint(x: seatX, y: seatY) : fallbackSpots[(leg - 1 + idx) % fallbackSpots.count]
            let toPt = (leg + 1) == legs ? CGPoint(x: seatX, y: seatY) : fallbackSpots[(leg + idx) % fallbackSpots.count]

            let moveFrac = min(1.0, frac / 0.60)
            let smooth = moveFrac * moveFrac * (3 - 2 * moveFrac)
            let x = fromPt.x + (toPt.x - fromPt.x) * smooth
            let y = fromPt.y + (toPt.y - fromPt.y) * smooth
            let moving = frac < 0.60 && hypot(toPt.x - fromPt.x, toPt.y - fromPt.y) > 4
            return WorkerPos(worker: p.worker, x: x, y: y, moving: moving, facingLeft: toPt.x < fromPt.x)
        }
    }

    // MARK: - Canvas Drawing (Matches Mac Studio Look)

    private func drawRoomBackground(in ctx: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        // Cream wall + ink wainscoting line
        ctx.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: 50)), with: .color(PixelTheme.bg))
        ctx.fill(Path(CGRect(x: 0, y: 47, width: size.width, height: 3)), with: .color(PixelTheme.border))

        // Two sunny windows
        let winOffsets: [CGFloat] = [-60, 12]
        for (wIdx, dx) in winOffsets.enumerated() {
            let winX = size.width * 0.5 + dx
            let frameRect = CGRect(x: winX, y: 8, width: 48, height: 28)
            let paneRect = frameRect.insetBy(dx: 3, dy: 3)
            ctx.fill(Path(frameRect), with: .color(PixelTheme.surface))
            ctx.fill(Path(paneRect), with: .color(PixelTheme.worldSky))

            if wIdx == 0 {
                ctx.fill(Path(CGRect(x: paneRect.minX + 4, y: paneRect.minY + 3, width: 6, height: 6)), with: .color(PixelTheme.gold))
            }
            let cloudShift = reduceMotion ? 14 : CGFloat((time * 5 + Double(wIdx) * 14).truncatingRemainder(dividingBy: 28))
            let cx = paneRect.minX + 5 + cloudShift * 0.65
            ctx.fill(Path(CGRect(x: cx, y: paneRect.minY + 11, width: 12, height: 4)), with: .color(PixelTheme.cloud))
            ctx.fill(Path(CGRect(x: cx + 2, y: paneRect.minY + 8, width: 7, height: 3)), with: .color(PixelTheme.cloud))

            ctx.fill(Path(CGRect(x: paneRect.midX - 1, y: paneRect.minY, width: 2, height: paneRect.height)), with: .color(PixelTheme.surface))
            ctx.fill(Path(CGRect(x: paneRect.minX, y: paneRect.midY - 1, width: paneRect.width, height: 2)), with: .color(PixelTheme.surface))
            ctx.stroke(Path(frameRect), with: .color(PixelTheme.border), lineWidth: 2)
        }

        // Wood plank floor
        let plankH: CGFloat = 16
        let plankW: CGFloat = 40
        var y: CGFloat = 50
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

    private func drawBackWallProps(in ctx: inout GraphicsContext, size: CGSize) {
        // Bookshelf on left wall
        let bx: CGFloat = 12, by: CGFloat = 10
        let shelf = CGRect(x: bx, y: by, width: 30, height: 34)
        ctx.fill(Path(shelf), with: .color(PixelTheme.woodDark))
        ctx.stroke(Path(shelf), with: .color(PixelTheme.border), lineWidth: 2)
        ctx.fill(Path(CGRect(x: bx + 2, y: by + 15, width: 26, height: 3)), with: .color(PixelTheme.wood))
        let bookColors = [PixelTheme.coral, PixelTheme.mint, PixelTheme.sky, PixelTheme.gold, PixelTheme.lavender]
        for i in 0..<5 {
            ctx.fill(Path(CGRect(x: bx + 3 + CGFloat(i) * 4.8, y: by + 3, width: 3.5, height: 10)), with: .color(bookColors[i]))
            ctx.fill(Path(CGRect(x: bx + 3 + CGFloat(i) * 4.8, y: by + 19, width: 3.5, height: 10)), with: .color(bookColors[(i + 2) % 5]))
        }

        // Framed picture & clock
        let pic = CGRect(x: 48, y: 13, width: 18, height: 14)
        if pic.maxX < size.width * 0.5 - 64 {
            ctx.fill(Path(pic), with: .color(PixelTheme.surface))
            ctx.stroke(Path(pic), with: .color(PixelTheme.border), lineWidth: 1.5)
            ctx.fill(Path(pic.insetBy(dx: 3, dy: 3)), with: .color(PixelTheme.sky.opacity(0.6)))
        }
        let clock = CGRect(x: size.width * 0.5 - 7, y: 24, width: 14, height: 14)
        ctx.fill(Path(clock), with: .color(PixelTheme.surface))
        ctx.stroke(Path(clock), with: .color(PixelTheme.border), lineWidth: 1.5)
        ctx.fill(Path(CGRect(x: clock.midX - 0.5, y: clock.minY + 3, width: 1.5, height: 4)), with: .color(PixelTheme.border))
        ctx.fill(Path(CGRect(x: clock.midX, y: clock.midY - 0.5, width: 3, height: 1.5)), with: .color(PixelTheme.coral))

        // Potted plant on right wall
        drawPottedPlant(in: &ctx, x: max(56, size.width - 32), y: 22)
    }

    private func drawDepartmentZones(in ctx: inout GraphicsContext, plan: PhoneFloorPlan) {
        let corr = plan.corridorRect
        if corr.height > 10, corr.width > 24 {
            ctx.fill(Path(corr), with: .color(PixelTheme.woodDark.opacity(0.18)))
        }

        for zone in plan.zones {
            let interior = zone.interiorRect
            ctx.fill(Path(interior), with: .color(zone.color.opacity(0.82)))
            drawDepartmentFloorTexture(in: &ctx, interior: interior, department: zone.department)

            // Door mat
            let thresholdRect: CGRect = zone.doorAtBottom
                ? CGRect(x: zone.doorMinX, y: zone.rect.maxY - 5, width: zone.doorWidth, height: 7)
                : CGRect(x: zone.doorMinX, y: zone.rect.minY, width: zone.doorWidth, height: 10)
            ctx.fill(Path(thresholdRect), with: .color(PixelTheme.roomHR.opacity(0.75)))
            ctx.stroke(Path(thresholdRect), with: .color(PixelTheme.border.opacity(0.45)), lineWidth: 1)

            // Top wall trim
            let wallTop = Color(hex: 0x453B62)
            let wallHi = Color(hex: 0x625587)
            if zone.doorAtBottom {
                ctx.fill(Path(CGRect(x: zone.rect.minX, y: zone.rect.minY, width: zone.rect.width, height: 9)), with: .color(wallTop))
                ctx.fill(Path(CGRect(x: zone.rect.minX + 2, y: zone.rect.minY + 2, width: max(0, zone.rect.width - 4), height: 2)), with: .color(wallHi))
            } else {
                let lw = max(0, zone.doorMinX - zone.rect.minX)
                let rw = max(0, zone.rect.maxX - zone.doorMaxX)
                if lw > 0 { ctx.fill(Path(CGRect(x: zone.rect.minX, y: zone.rect.minY, width: lw, height: 9)), with: .color(wallTop)) }
                if rw > 0 { ctx.fill(Path(CGRect(x: zone.doorMaxX, y: zone.rect.minY, width: rw, height: 9)), with: .color(wallTop)) }
            }

            for wall in zone.wallRects {
                ctx.fill(Path(wall), with: .color(PixelTheme.border))
            }

            // Department sign above door
            let signW = max(28, CGFloat(zone.department.count) * 5.8 + 10)
            let signY: CGFloat = zone.doorAtBottom ? (zone.rect.maxY - 17) : (zone.rect.minY - 2)
            let signRect = CGRect(x: zone.doorMidX - signW * 0.5, y: signY, width: signW, height: 13)
            ctx.fill(Path(signRect.offsetBy(dx: 1.5, dy: 1.5)), with: .color(PixelTheme.shadow))
            ctx.fill(Path(signRect), with: .color(PixelTheme.surface))
            ctx.stroke(Path(signRect), with: .color(PixelTheme.border), lineWidth: 1.5)
            ctx.draw(
                Text(zone.department)
                    .font(PixelTheme.mono(8, weight: .bold))
                    .foregroundColor(PixelTheme.textPrimary),
                at: CGPoint(x: signRect.midX, y: signRect.midY),
                anchor: .center
            )
        }
    }

    private func drawDepartmentFloorTexture(in ctx: inout GraphicsContext, interior: CGRect, department: String) {
        let ink = PixelTheme.border
        switch department {
        case "DESIGN":
            let step: CGFloat = 14
            var row = 0
            var y = interior.minY
            while y < interior.maxY {
                var col = 0
                var x = interior.minX
                while x < interior.maxX {
                    if (row + col) % 2 == 0 {
                        let cell = CGRect(x: x, y: y, width: min(step, interior.maxX - x), height: min(step, interior.maxY - y))
                        ctx.fill(Path(cell), with: .color(PixelTheme.surface.opacity(0.22)))
                    }
                    x += step
                    col += 1
                }
                y += step
                row += 1
            }
        case "QA":
            let step: CGFloat = 12
            var y = interior.minY + 6
            while y < interior.maxY - 4 {
                var x = interior.minX + 6
                while x < interior.maxX - 4 {
                    ctx.fill(Path(CGRect(x: x, y: y, width: 2, height: 2)), with: .color(ink.opacity(0.11)))
                    x += step
                }
                y += step
            }
        case "OPS":
            let stripH: CGFloat = 11
            var y = interior.minY
            var row = 0
            while y < interior.maxY {
                let h = min(stripH, interior.maxY - y)
                if row % 2 == 1 {
                    ctx.fill(Path(CGRect(x: interior.minX, y: y, width: interior.width, height: h)), with: .color(ink.opacity(0.05)))
                }
                ctx.fill(Path(CGRect(x: interior.minX, y: y + h - 1, width: interior.width, height: 1)), with: .color(ink.opacity(0.08)))
                y += stripH
                row += 1
            }
        default:
            let step: CGFloat = 15
            var gx = interior.minX + step
            while gx < interior.maxX {
                ctx.fill(Path(CGRect(x: gx, y: interior.minY, width: 1, height: interior.height)), with: .color(ink.opacity(0.08)))
                gx += step
            }
            var gy = interior.minY + step
            while gy < interior.maxY {
                ctx.fill(Path(CGRect(x: interior.minX, y: gy, width: interior.width, height: 1)), with: .color(ink.opacity(0.08)))
                gy += step
            }
        }
    }

    private func drawRugs(in ctx: inout GraphicsContext, rugs: [PhoneStudioRug]) {
        for rug in rugs {
            let r = rug.rect
            switch rug.kind {
            case .elevatorPath:
                ctx.fill(Path(r), with: .color(PixelTheme.roomMeeting.opacity(0.65)))
                ctx.stroke(Path(r), with: .color(PixelTheme.border), lineWidth: 1.5)
                ctx.stroke(Path(r.insetBy(dx: 2.5, dy: 2.5)), with: .color(PixelTheme.surface.opacity(0.75)), lineWidth: 1)
            case .deskCluster:
                ctx.fill(Path(r), with: .color(PixelTheme.surface.opacity(0.32)))
                ctx.stroke(Path(r), with: .color(PixelTheme.border.opacity(0.5)), lineWidth: 1.5)
            case .kitchen:
                ctx.fill(Path(r), with: .color(PixelTheme.surface.opacity(0.82)))
                let step: CGFloat = 10
                var row = 0
                var y = r.minY
                while y < r.maxY {
                    var col = 0
                    var x = r.minX
                    while x < r.maxX {
                        if (row + col) % 2 == 0 {
                            ctx.fill(Path(CGRect(x: x, y: y, width: min(step, r.maxX - x), height: min(step, r.maxY - y))), with: .color(PixelTheme.sky.opacity(0.22)))
                        }
                        x += step
                        col += 1
                    }
                    y += step
                    row += 1
                }
                ctx.stroke(Path(r), with: .color(PixelTheme.border), lineWidth: 1.5)
            case .lounge:
                ctx.fill(Path(r), with: .color(PixelTheme.roomHR.opacity(0.55)))
                ctx.stroke(Path(r), with: .color(PixelTheme.border), lineWidth: 1.5)
                ctx.stroke(Path(r.insetBy(dx: 3, dy: 3)), with: .color(PixelTheme.coral.opacity(0.65)), lineWidth: 1)
            case .meeting:
                ctx.fill(Path(r), with: .color(PixelTheme.roomMeeting.opacity(0.50)))
                ctx.stroke(Path(r), with: .color(PixelTheme.border), lineWidth: 1.5)
            case .game:
                ctx.fill(Path(r), with: .color(PixelTheme.lavender.opacity(0.32)))
                ctx.stroke(Path(r), with: .color(PixelTheme.border), lineWidth: 1.5)
                ctx.stroke(Path(r.insetBy(dx: 3, dy: 3)), with: .color(PixelTheme.gold.opacity(0.75)), lineWidth: 1)
            }
        }
    }

    private func drawElevatorDoor(in ctx: inout GraphicsContext, size: CGSize, playerPos: CGPoint, time: TimeInterval) {
        let frame = CGRect(x: size.width - 34, y: size.height - 24, width: 24, height: 19)
        let near = hypot(frame.midX - playerPos.x, frame.midY - playerPos.y) < 48

        ctx.fill(Path(frame.offsetBy(dx: 1.5, dy: 1.5)), with: .color(PixelTheme.shadow))
        ctx.fill(Path(frame), with: .color(Color(hex: 0xD4DCE8)))
        ctx.stroke(Path(frame), with: .color(PixelTheme.border), lineWidth: 1.5)

        let inner = frame.insetBy(dx: 2.5, dy: 2.5)
        ctx.fill(Path(CGRect(x: inner.midX - 0.75, y: inner.minY, width: 1.5, height: inner.height)), with: .color(PixelTheme.border))

        let ind = CGRect(x: frame.midX - 10, y: frame.minY - 9, width: 20, height: 7)
        ctx.fill(Path(ind), with: .color(PixelTheme.border))
        let lampOn = near || (!reduceMotion && Int(time * 2) % 4 == 0)
        ctx.fill(Path(CGRect(x: ind.minX + 2, y: ind.minY + 2, width: 3, height: 3)), with: .color(lampOn ? PixelTheme.gold : PixelTheme.mint))
        ctx.draw(
            Text("ELEV")
                .font(PixelTheme.mono(5.5, weight: .bold))
                .foregroundColor(PixelTheme.surface),
            at: CGPoint(x: ind.midX + 2, y: ind.midY),
            anchor: .center
        )
    }

    private func drawFillProps(in ctx: inout GraphicsContext, props: [PhoneStudioProp], time: TimeInterval) {
        let ink = PixelTheme.border
        for prop in props {
            let r = prop.rect
            switch prop.kind {
            case .kitchenIsland:
                let stoolCount = 2
                let step = r.width / CGFloat(stoolCount + 1)
                for i in 1...stoolCount {
                    let stool = CGRect(x: round(r.minX + step * CGFloat(i) - 4), y: r.maxY + 2, width: 8, height: 6)
                    ctx.fill(Path(stool), with: .color(i % 2 == 0 ? PixelTheme.gold : PixelTheme.coral))
                    ctx.stroke(Path(stool), with: .color(ink), lineWidth: 1.2)
                }
                ctx.fill(Path(r), with: .color(PixelTheme.woodDark))
                ctx.fill(Path(CGRect(x: r.minX + 2, y: r.minY + 2, width: r.width - 4, height: r.height - 8)), with: .color(PixelTheme.surfaceHover))
                ctx.stroke(Path(r), with: .color(ink), lineWidth: 1.5)
                let machine = CGRect(x: r.minX + 5, y: r.minY + 3, width: 13, height: 11)
                ctx.fill(Path(machine), with: .color(PixelTheme.coral))
                ctx.stroke(Path(machine), with: .color(ink), lineWidth: 1)
                let sink = CGRect(x: r.midX - 6, y: r.minY + 4, width: 12, height: 8)
                ctx.fill(Path(sink), with: .color(PixelTheme.glass))
                ctx.stroke(Path(sink), with: .color(ink), lineWidth: 1)
                let tray = CGRect(x: r.maxX - 18, y: r.minY + 4, width: 12, height: 9)
                ctx.fill(Path(tray), with: .color(PixelTheme.roomHR))
                ctx.stroke(Path(tray), with: .color(ink), lineWidth: 1)

            case .meetingNook:
                let cW: CGFloat = 9, cH: CGFloat = 7
                let chairs = [
                    CGRect(x: r.minX - cW - 2, y: r.midY - cH * 0.5, width: cW, height: cH),
                    CGRect(x: r.maxX + 2, y: r.midY - cH * 0.5, width: cW, height: cH),
                    CGRect(x: r.midX - cW * 0.5, y: r.minY - cH - 2, width: cW, height: cH),
                    CGRect(x: r.midX - cW * 0.5, y: r.maxY + 2, width: cW, height: cH)
                ]
                for c in chairs {
                    ctx.fill(Path(c), with: .color(PixelTheme.sky.opacity(0.85)))
                    ctx.stroke(Path(c), with: .color(ink), lineWidth: 1.2)
                }
                ctx.fill(Path(r), with: .color(PixelTheme.woodDark))
                ctx.fill(Path(CGRect(x: r.minX + 2, y: r.minY + 2, width: r.width - 4, height: r.height - 5)), with: .color(PixelTheme.wood))
                ctx.stroke(Path(r), with: .color(ink), lineWidth: 1.5)
                let paper = CGRect(x: r.midX - 6, y: r.midY - 3, width: 10, height: 6)
                ctx.fill(Path(paper), with: .color(PixelTheme.surface))
                ctx.stroke(Path(paper), with: .color(ink), lineWidth: 1)

            case .sofaLounge:
                ctx.fill(Path(r), with: .color(PixelTheme.coral))
                ctx.fill(Path(CGRect(x: r.minX + 3, y: r.minY + 2, width: r.width - 6, height: 5)), with: .color(Color(hex: 0xD94836)))
                ctx.stroke(Path(r), with: .color(ink), lineWidth: 1.5)
                let tbl = CGRect(x: r.minX + 8, y: r.maxY + 6, width: max(22, r.width - 16), height: 11)
                ctx.fill(Path(tbl), with: .color(PixelTheme.wood))
                ctx.stroke(Path(tbl), with: .color(ink), lineWidth: 1.2)

            case .bookshelf:
                ctx.fill(Path(r), with: .color(PixelTheme.woodDark))
                ctx.stroke(Path(r), with: .color(ink), lineWidth: 1.5)
                ctx.fill(Path(CGRect(x: r.minX + 2, y: r.midY, width: r.width - 4, height: 2)), with: .color(PixelTheme.wood))
                let colors = [PixelTheme.coral, PixelTheme.mint, PixelTheme.sky, PixelTheme.gold]
                let cnt = max(3, Int((r.width - 6) / 5))
                for i in 0..<cnt {
                    let bx = r.minX + 3 + CGFloat(i) * 5
                    ctx.fill(Path(CGRect(x: bx, y: r.minY + 3, width: 3.5, height: r.height * 0.34)), with: .color(colors[i % 4]))
                    ctx.fill(Path(CGRect(x: bx, y: r.midY + 3, width: 3.5, height: r.height * 0.32)), with: .color(colors[(i + 2) % 4]))
                }

            case .pingPongTable:
                ctx.fill(Path(r), with: .color(PixelTheme.plant))
                ctx.stroke(Path(r), with: .color(PixelTheme.surface), lineWidth: 1.2)
                ctx.stroke(Path(r), with: .color(ink), lineWidth: 1.5)
                ctx.fill(Path(CGRect(x: r.midX - 1, y: r.minY - 1, width: 2, height: r.height + 2)), with: .color(PixelTheme.surface))
                ctx.stroke(Path(CGRect(x: r.midX - 1, y: r.minY - 1, width: 2, height: r.height + 2)), with: .color(ink), lineWidth: 0.8)
                let shift: CGFloat = (!reduceMotion && Int(time * 3) % 2 == 0) ? 7 : -7
                ctx.fill(Path(CGRect(x: r.midX + shift - 1.5, y: r.midY - 2, width: 3, height: 3)), with: .color(PixelTheme.gold))

            case .arcadeCabinet(let variant):
                ctx.fill(Path(r), with: .color(variant == 0 ? PixelTheme.coral : PixelTheme.sky))
                ctx.stroke(Path(r), with: .color(ink), lineWidth: 1.5)
                let screen = CGRect(x: r.minX + 2.5, y: r.minY + 6, width: r.width - 5, height: 9)
                ctx.fill(Path(screen), with: .color(ink))
                let glow = (!reduceMotion && (Int(time * 4) + variant) % 2 == 0) ? PixelTheme.mint : PixelTheme.gold
                ctx.fill(Path(CGRect(x: screen.minX + 2, y: screen.minY + 2, width: 3, height: 3)), with: .color(glow))

            case .waterCooler:
                let jug = CGRect(x: r.minX + 2, y: r.minY, width: r.width - 4, height: 9)
                let body = CGRect(x: r.minX, y: r.minY + 8, width: r.width, height: r.height - 8)
                ctx.fill(Path(jug), with: .color(PixelTheme.worldSky))
                ctx.stroke(Path(jug), with: .color(ink), lineWidth: 1.2)
                ctx.fill(Path(body), with: .color(PixelTheme.surface))
                ctx.stroke(Path(body), with: .color(ink), lineWidth: 1.2)

            case .whiteboard:
                ctx.fill(Path(r), with: .color(PixelTheme.surface))
                ctx.stroke(Path(r), with: .color(ink), lineWidth: 1.5)
                ctx.fill(Path(CGRect(x: r.minX + 3, y: r.minY + 4, width: r.width * 0.45, height: 1.5)), with: .color(PixelTheme.sky))
                ctx.fill(Path(CGRect(x: r.minX + 3, y: r.minY + 8, width: r.width * 0.65, height: 1.5)), with: .color(PixelTheme.coral))

            case .printer:
                ctx.fill(Path(CGRect(x: r.minX + 2, y: r.maxY - 9, width: r.width - 4, height: 9)), with: .color(PixelTheme.woodDark))
                let body = CGRect(x: r.minX, y: r.minY + 3, width: r.width, height: r.height - 11)
                ctx.fill(Path(body), with: .color(PixelTheme.surface))
                ctx.stroke(Path(body), with: .color(ink), lineWidth: 1.5)
                ctx.fill(Path(CGRect(x: body.maxX - 5, y: body.minY + 3, width: 2.5, height: 2.5)), with: .color(PixelTheme.mint))

            case .wallPlant(let variant):
                let potColor = variant == 0 ? PixelTheme.coral : (variant == 1 ? PixelTheme.gold : PixelTheme.woodDark)
                let pot = CGRect(x: r.minX + 3, y: r.maxY - 8, width: r.width - 6, height: 8)
                ctx.fill(Path(pot), with: .color(potColor))
                ctx.stroke(Path(pot), with: .color(ink), lineWidth: 1.2)
                let leaf = CGRect(x: r.minX, y: r.minY + 4, width: r.width, height: 9)
                let top = CGRect(x: r.minX + 3, y: r.minY, width: r.width - 6, height: 7)
                ctx.fill(Path(leaf), with: .color(PixelTheme.plant))
                ctx.stroke(Path(leaf), with: .color(ink), lineWidth: 1.2)
                ctx.fill(Path(top), with: .color(PixelTheme.mint))
                ctx.stroke(Path(top), with: .color(ink), lineWidth: 1.2)
            }
        }
    }

    private func drawPottedPlant(in ctx: inout GraphicsContext, x: CGFloat, y: CGFloat) {
        let pot = CGRect(x: x + 2, y: y + 10, width: 10, height: 9)
        ctx.fill(Path(pot), with: .color(PixelTheme.coral))
        ctx.stroke(Path(pot), with: .color(PixelTheme.border), lineWidth: 1.5)
        let leaf = CGRect(x: x, y: y + 3, width: 14, height: 7)
        ctx.fill(Path(leaf), with: .color(PixelTheme.plant))
        ctx.stroke(Path(leaf), with: .color(PixelTheme.border), lineWidth: 1.5)
    }

    private func drawWorkerDesk(in ctx: inout GraphicsContext, at pt: CGPoint, worker: PhoneFloorWorker, selected: Bool, time: TimeInterval) {
        let accent = PixelBotKind(kindString: worker.cli).accentColor
        let deskRect = CGRect(x: pt.x - 21, y: pt.y - 9, width: 42, height: 16)
        ctx.fill(Path(deskRect), with: .color(PixelTheme.woodDark))
        ctx.fill(Path(CGRect(x: pt.x - 19, y: pt.y - 7, width: 38, height: 4)), with: .color(PixelTheme.wood))
        ctx.stroke(Path(deskRect), with: .color(selected ? accent : PixelTheme.border), lineWidth: 1.75)

        let monRect = CGRect(x: pt.x - 9, y: pt.y - 20, width: 18, height: 12)
        let screenColor: Color = {
            if worker.state == .working {
                return (!reduceMotion && Int(time * 4) % 2 == 0) ? accent : PixelTheme.gold
            } else if worker.state == .waiting {
                return PixelTheme.crimson
            }
            return PixelTheme.glass
        }()
        ctx.fill(Path(monRect), with: .color(PixelTheme.surface))
        ctx.stroke(Path(monRect), with: .color(PixelTheme.border), lineWidth: 1.5)
        ctx.fill(Path(monRect.insetBy(dx: 2, dy: 2)), with: .color(screenColor))
    }

    private func drawWorkerSprite(in ctx: inout GraphicsContext, pos: WorkerPos, selected: Bool, time: TimeInterval, seated: Bool = false) {
        let bot = PixelBotKind(kindString: pos.worker.cli)
        let walkStep = (!reduceMotion && pos.moving) ? (Int(time * 6) % 2) : 0
        let bob: CGFloat = (!reduceMotion && pos.moving)
            ? (walkStep == 0 ? 0 : -2)
            : ((!reduceMotion && pos.worker.state == .working && Int(time * 3) % 2 == 0) ? -1 : 0)
        let x = pos.x
        let y = pos.y + bob

        if selected {
            ctx.stroke(Path(CGRect(x: x - 13, y: pos.y + 4, width: 26, height: 9)), with: .color(PixelTheme.border), lineWidth: 2)
        }
        if !seated {
            ctx.fill(Path(CGRect(x: x - 8, y: pos.y + 7, width: 16, height: 4)), with: .color(PixelTheme.border.opacity(0.25)))
        }

        let headRect = CGRect(x: x - 8, y: y - 13, width: 16, height: 13)
        ctx.fill(Path(headRect), with: .color(bot.accentColor))
        ctx.fill(Path(CGRect(x: x - 6, y: y - 11, width: 12, height: 3.5)), with: .color(bot.highlightColor))
        ctx.stroke(Path(headRect), with: .color(PixelTheme.border), lineWidth: 1.5)

        if seated {
            // seen from behind, facing the monitor: no eyes, a hair band on top of the head
            ctx.fill(Path(CGRect(x: x - 7, y: y - 12, width: 14, height: 5.5)), with: .color(bot.shadowColor.opacity(0.85)))
            ctx.fill(Path(CGRect(x: x - 2, y: y - 5, width: 4, height: 2)), with: .color(bot.shadowColor.opacity(0.6)))
        } else {
            let eyeShift: CGFloat = pos.facingLeft ? -2 : 0
            ctx.fill(Path(CGRect(x: x - 4.5 + eyeShift, y: y - 6.5, width: 2.5, height: 2.5)), with: .color(PixelTheme.border))
            ctx.fill(Path(CGRect(x: x + 2 + eyeShift, y: y - 6.5, width: 2.5, height: 2.5)), with: .color(PixelTheme.border))
        }

        let bodyRect = CGRect(x: x - 6, y: y, width: 12, height: 6)
        ctx.fill(Path(bodyRect), with: .color(bot.shadowColor))
        ctx.stroke(Path(bodyRect), with: .color(PixelTheme.border), lineWidth: 1.5)

        let legL: CGFloat = walkStep == 1 ? -1.5 : 0
        let legR: CGFloat = walkStep == 1 ? 1.5 : 0
        ctx.fill(Path(CGRect(x: x - 5, y: y + 6 + legL, width: 3.5, height: 3.5)), with: .color(PixelTheme.border))
        ctx.fill(Path(CGRect(x: x + 1.5, y: y + 6 + legR, width: 3.5, height: 3.5)), with: .color(PixelTheme.border))

        if pos.worker.state == .working {
            let sx = (!reduceMotion && Int(time * 4) % 2 == 0) ? x - 10 : x + 8
            ctx.fill(Path(CGRect(x: sx, y: y - 18, width: 3.5, height: 3.5)), with: .color(PixelTheme.gold))
        } else if pos.worker.state == .waiting {
            ctx.fill(Path(CGRect(x: x - 1.5, y: y - 22, width: 3, height: 5)), with: .color(PixelTheme.crimson))
            ctx.fill(Path(CGRect(x: x - 1.5, y: y - 16, width: 3, height: 2.5)), with: .color(PixelTheme.crimson))
        }
    }

    private func drawYouAvatar(in ctx: inout GraphicsContext, at pt: CGPoint, time: TimeInterval) {
        let coat = Color(hex: 0x3558E6)
        let bob: CGFloat = (!reduceMotion && Int(time * 2.5) % 2 == 1) ? -1 : 0
        let x = pt.x
        let y = pt.y + bob

        ctx.fill(Path(CGRect(x: x - 7, y: pt.y + 6, width: 14, height: 4)), with: .color(PixelTheme.border.opacity(0.28)))
        let crown = CGRect(x: x - 5, y: y - 15, width: 10, height: 4)
        ctx.fill(Path(crown), with: .color(PixelTheme.gold))
        ctx.stroke(Path(crown), with: .color(PixelTheme.border), lineWidth: 1)

        let head = CGRect(x: x - 7, y: y - 11, width: 14, height: 10)
        ctx.fill(Path(head), with: .color(PixelTheme.bg))
        ctx.stroke(Path(head), with: .color(PixelTheme.border), lineWidth: 1.5)
        ctx.fill(Path(CGRect(x: x - 4, y: y - 7, width: 2, height: 2)), with: .color(PixelTheme.border))
        ctx.fill(Path(CGRect(x: x + 2, y: y - 7, width: 2, height: 2)), with: .color(PixelTheme.border))

        let body = CGRect(x: x - 6, y: y - 1, width: 12, height: 7)
        ctx.fill(Path(body), with: .color(coat))
        ctx.stroke(Path(body), with: .color(PixelTheme.border), lineWidth: 1.5)
    }

    private func drawClickPulseRing(in ctx: inout GraphicsContext, at pos: WorkerPos, effect: ClickEffect, time: TimeInterval) {
        let elapsed = time - effect.startedAt
        guard elapsed >= 0, elapsed < 0.45 else { return }
        let p = CGFloat(elapsed / 0.45)
        let rw = 18 + 22 * p
        let rh = 9 + 14 * p
        ctx.stroke(Path(CGRect(x: pos.x - rw * 0.5, y: pos.y + 4 - rh * 0.5, width: rw, height: rh)), with: .color(effect.color.opacity(1.0 - Double(p) * 0.8)), lineWidth: 2)
    }

    private func drawDustPuff(in ctx: inout GraphicsContext, dust: DustEffect, time: TimeInterval) {
        let elapsed = time - dust.startedAt
        guard elapsed >= 0, elapsed < 0.42 else { return }
        let p = CGFloat(elapsed / 0.42)
        let alpha = 1.0 - Double(p) * 0.85
        let spread = 4 + 8 * p
        for (dx, dy) in [(-spread, -spread * 0.4), (spread, -spread * 0.4), (0, spread * 0.6)] {
            let r = CGRect(x: dust.point.x + dx - 2, y: dust.point.y + dy - 2, width: 4, height: 4)
            ctx.fill(Path(r), with: .color(PixelTheme.surface.opacity(alpha)))
            ctx.stroke(Path(r), with: .color(PixelTheme.border.opacity(alpha * 0.7)), lineWidth: 1)
        }
    }
}

// MARK: - Phone Floor Plan & Studio Fill Layout

private struct PhoneDeptZone: Identifiable {
    var id: String { department }
    let department: String
    let rect: CGRect
    let color: Color
    let doorAtBottom: Bool
    let doorWidth: CGFloat

    var doorMinX: CGFloat { rect.midX - doorWidth * 0.5 }
    var doorMaxX: CGFloat { rect.midX + doorWidth * 0.5 }
    var doorMidX: CGFloat { rect.midX }

    var interiorRect: CGRect {
        CGRect(x: rect.minX + 3, y: rect.minY + 9, width: max(1, rect.width - 6), height: max(1, rect.height - 12))
    }

    var wallRects: [CGRect] {
        let t: CGFloat = 3
        var rects: [CGRect] = [
            CGRect(x: rect.minX, y: rect.minY, width: t, height: rect.height),
            CGRect(x: rect.maxX - t, y: rect.minY, width: t, height: rect.height)
        ]
        if doorAtBottom {
            let lw = max(0, doorMinX - rect.minX)
            let rw = max(0, rect.maxX - doorMaxX)
            if lw > 0 { rects.append(CGRect(x: rect.minX, y: rect.maxY - t, width: lw, height: t)) }
            if rw > 0 { rects.append(CGRect(x: doorMaxX, y: rect.maxY - t, width: rw, height: t)) }
        } else {
            rects.append(CGRect(x: rect.minX, y: rect.maxY - t, width: rect.width, height: t))
        }
        return rects
    }
}

private struct PhoneFloorPlan {
    let zones: [PhoneDeptZone]
    let corridorRect: CGRect

    static func normalizedDept(_ raw: String) -> String {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return clean.isEmpty ? "ENG" : clean
    }

    static func zoneColor(for dept: String) -> Color {
        let all = ["ENG", "DESIGN", "QA", "OPS", "RESEARCH"]
        let idx = all.firstIndex(of: normalizedDept(dept)) ?? 0
        let colors = PixelTheme.projectRoomColors
        return colors[idx % colors.count]
    }

    static func activeDepartments(for workers: [PhoneFloorWorker]) -> [String] {
        let standard = ["ENG", "DESIGN", "QA", "OPS", "RESEARCH"]
        let present = Set(workers.map { normalizedDept($0.dept) })
        var ordered: [String] = []
        for d in standard where d == "ENG" || present.contains(d) {
            ordered.append(d)
        }
        for w in workers {
            let d = normalizedDept(w.dept)
            if !ordered.contains(d), ordered.count < 5 { ordered.append(d) }
        }
        return ordered.isEmpty ? ["ENG"] : Array(ordered.prefix(5))
    }

    static func build(workers: [PhoneFloorWorker], size: CGSize) -> PhoneFloorPlan {
        let depts = activeDepartments(for: workers)
        let side: CGFloat = 10
        let topY: CGFloat = 52
        let availW = max(80, size.width - side * 2)
        let availH = max(120, size.height - topY - 6)
        let hGap: CGFloat = 4
        let hallH: CGFloat = 24

        var zones: [PhoneDeptZone] = []
        let corridor: CGRect

        if depts.count <= 2 {
            let roomH = max(80, availH - hallH)
            corridor = CGRect(x: side, y: topY + roomH, width: availW, height: hallH)
            let cols = CGFloat(depts.count)
            let colW = (availW - hGap * (cols - 1)) / cols
            for (i, d) in depts.enumerated() {
                let r = CGRect(x: side + CGFloat(i) * (colW + hGap), y: topY, width: colW, height: roomH)
                zones.append(PhoneDeptZone(department: d, rect: r, color: zoneColor(for: d), doorAtBottom: true, doorWidth: min(26, max(20, colW * 0.3))))
            }
        } else {
            let rowH = max(70, (availH - hallH) * 0.5)
            corridor = CGRect(x: side, y: topY + rowH, width: availW, height: hallH)
            let topDepts = Array(depts.prefix(2))
            let botDepts = Array(depts.dropFirst(2))
            let topW = (availW - hGap) * 0.5
            for (i, d) in topDepts.enumerated() {
                let r = CGRect(x: side + CGFloat(i) * (topW + hGap), y: topY, width: topW, height: rowH)
                zones.append(PhoneDeptZone(department: d, rect: r, color: zoneColor(for: d), doorAtBottom: true, doorWidth: 24))
            }
            let botCols = CGFloat(botDepts.count)
            let botW = (availW - hGap * (botCols - 1)) / botCols
            let botY = corridor.maxY
            for (i, d) in botDepts.enumerated() {
                let r = CGRect(x: side + CGFloat(i) * (botW + hGap), y: botY, width: botW, height: rowH)
                zones.append(PhoneDeptZone(department: d, rect: r, color: zoneColor(for: d), doorAtBottom: false, doorWidth: 24))
            }
        }

        return PhoneFloorPlan(zones: zones, corridorRect: corridor)
    }

    static func placeWorkers(_ workers: [PhoneFloorWorker], in zones: [PhoneDeptZone]) -> [PhoneWorkerPlacement] {
        guard let fallback = zones.first else { return [] }
        let byDept = Dictionary(uniqueKeysWithValues: zones.map { ($0.department, $0) })
        var grouped: [String: [PhoneFloorWorker]] = [:]
        for w in workers {
            let d = normalizedDept(w.dept)
            grouped[byDept[d]?.department ?? fallback.department, default: []].append(w)
        }

        var result: [PhoneWorkerPlacement] = []
        for z in zones {
            let members = (grouped[z.department] ?? []).sorted {
                if $0.deskIndex != $1.deskIndex { return $0.deskIndex < $1.deskIndex }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
            guard !members.isEmpty else { continue }
            let pad: CGFloat = 8
            let usableW = max(44, z.rect.width - pad * 2)
            let maxCols = max(1, min(members.count, Int(floor(usableW / 48))))
            let rows = Int(ceil(Double(members.count) / Double(maxCols)))
            let startY = z.doorAtBottom ? z.rect.minY + 36 : z.rect.minY + 40
            let rowStep: CGFloat = rows > 1 ? 42 : 0

            for (i, w) in members.enumerated() {
                let r = i / maxCols
                let c = i % maxCols
                let inRow = (r == rows - 1) ? (members.count - r * maxCols) : maxCols
                let step = usableW / CGFloat(max(1, inRow))
                let cx = z.rect.minX + pad + step * (CGFloat(c) + 0.5)
                let cy = min(z.rect.maxY - 28, startY + CGFloat(r) * rowStep)
                result.append(PhoneWorkerPlacement(worker: w, deskCenter: CGPoint(x: cx, y: cy), zone: z))
            }
        }
        return result
    }
}

private struct PhoneWorkerPlacement {
    let worker: PhoneFloorWorker
    let deskCenter: CGPoint
    let zone: PhoneDeptZone
}

private enum PhoneRugKind { case elevatorPath, deskCluster, kitchen, lounge, meeting, game }
private struct PhoneStudioRug { let rect: CGRect; let kind: PhoneRugKind }
private enum PhoneStudioPropKind {
    case kitchenIsland, meetingNook, sofaLounge, bookshelf, pingPongTable, arcadeCabinet(Int), waterCooler, whiteboard, printer, wallPlant(Int)
}
private struct PhoneStudioProp { let kind: PhoneStudioPropKind; let rect: CGRect }

private struct PhoneStudioFill {
    let rugs: [PhoneStudioRug]
    let props: [PhoneStudioProp]
    let strollSpots: [CGPoint]

    static func build(seedKey: String, plan: PhoneFloorPlan, placements: [PhoneWorkerPlacement], size: CGSize) -> PhoneStudioFill {
        var rugs: [PhoneStudioRug] = []
        var props: [PhoneStudioProp] = []
        var solids: [CGRect] = []
        var spots: [CGPoint] = []

        var hash = seedKey.unicodeScalars.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1.value)) &* 1099511628211 }
        func nextSeed() -> Int {
            hash = hash &* 6364136223846793005 &+ 1442695040888963407
            return Int((hash >> 16) & 0x7FFF)
        }
        let flip = (nextSeed() % 2) == 1

        // Corridor + elevator carpet path
        let corr = plan.corridorRect
        if corr.width > 60 {
            rugs.append(PhoneStudioRug(rect: CGRect(x: corr.minX + 12, y: corr.midY - 5, width: max(20, corr.width - 54), height: 10), kind: .elevatorPath))
        }

        var keepClear: [CGRect] = placements.map {
            CGRect(x: $0.deskCenter.x - 28, y: $0.deskCenter.y - 22, width: 56, height: 50)
        }
        for z in plan.zones {
            let dy = z.doorAtBottom ? z.rect.maxY - 40 : z.rect.minY
            keepClear.append(CGRect(x: z.doorMidX - 28, y: dy, width: 56, height: 44))
        }
        keepClear.append(CGRect(x: size.width - 62, y: size.height - 42, width: 62, height: 42))

        func canPlace(_ r: CGRect, inside: CGRect, margin: CGFloat = 8) -> Bool {
            guard inside.insetBy(dx: 5, dy: 6).contains(r) else { return false }
            let exp = r.insetBy(dx: -margin, dy: -margin)
            return !keepClear.contains(where: { $0.intersects(exp) }) && !solids.contains(where: { $0.intersects(exp) })
        }

        @discardableResult
        func place(_ kind: PhoneStudioPropKind, _ r: CGRect, inside: CGRect, margin: CGFloat = 8) -> Bool {
            guard canPlace(r, inside: inside, margin: margin) else { return false }
            props.append(PhoneStudioProp(kind: kind, rect: r))
            solids.append(r)
            return true
        }

        let byZone = Dictionary(grouping: placements, by: { $0.zone.id })
        for z in plan.zones {
            let inside = z.interiorRect
            let zw = byZone[z.id] ?? []

            if !zw.isEmpty {
                let minX = (zw.map { $0.deskCenter.x }.min() ?? inside.midX) - 26
                let maxX = (zw.map { $0.deskCenter.x }.max() ?? inside.midX) + 26
                let minY = (zw.map { $0.deskCenter.y }.min() ?? inside.midY) - 20
                let maxY = (zw.map { $0.deskCenter.y }.max() ?? inside.midY) + 20
                let rug = CGRect(x: max(inside.minX + 5, minX), y: max(inside.minY + 10, minY), width: min(inside.width - 10, maxX - minX), height: min(inside.height - 14, maxY - minY))
                if rug.width > 36 && rug.height > 26 { rugs.append(PhoneStudioRug(rect: rug, kind: .deskCluster)) }
            }

            let topClearY = max(inside.minY + 62, (zw.map { $0.deskCenter.y }.max() ?? inside.minY + 28) + 28)

            // Coffee island
            if inside.width >= 150 && inside.height >= 105 {
                let kx = flip ? (inside.maxX - 78) : (inside.minX + 10)
                let ky = round(max(topClearY, inside.maxY - 40))
                let island = CGRect(x: kx, y: ky, width: 62, height: 26)
                if place(.kitchenIsland, island, inside: inside, margin: 8) {
                    rugs.append(PhoneStudioRug(rect: island.insetBy(dx: -6, dy: -6).intersection(inside), kind: .kitchen))
                    spots.append(CGPoint(x: island.midX, y: max(inside.minY + 14, island.minY - 10)))
                }
            }

            // Library corner (bookshelves only)
            if inside.width >= 150 && inside.height >= 105 {
                let lx = flip ? (inside.minX + 10) : max(inside.minX + 10, inside.maxX - 68)
                let shelf1X = lx
                let shelf2X = lx + 30
                for ly in stride(from: inside.maxY - 28, through: inside.minY + 8, by: -8) {
                    let shelf1 = CGRect(x: shelf1X, y: ly, width: 26, height: 22)
                    let shelf2 = CGRect(x: shelf2X, y: ly, width: 26, height: 22)
                    guard canPlace(shelf1, inside: inside, margin: 6),
                          canPlace(shelf2, inside: inside, margin: 0) else { continue }
                    guard place(.bookshelf, shelf1, inside: inside, margin: 6),
                          place(.bookshelf, shelf2, inside: inside, margin: 0) else { break }
                    rugs.append(PhoneStudioRug(rect: CGRect(x: lx - 4, y: ly - 4, width: 64, height: 30).intersection(inside), kind: .lounge))
                    spots.append(CGPoint(x: shelf1.midX, y: max(inside.minY + 14, shelf1.minY - 10)))
                    break
                }
            }

            // Coworker desk stroll spots (coffee + bookshelf + desks only)
            for (i, p) in zw.enumerated() {
                spots.append(CGPoint(x: p.deskCenter.x + (i % 2 == 0 ? 20 : -20), y: p.deskCenter.y + 14))
            }
        }

        return PhoneStudioFill(rugs: rugs, props: props, strollSpots: spots)
    }
}

// MARK: - "2D at an angle" (CONTRACT §20) studio floor

private struct IsoDrawable {
    let key: CGFloat
    let draw: (inout GraphicsContext) -> Void
}

/// A tall prop that can hide somebody standing behind it (painter key + its screen box).
private struct IsoOccluder {
    let key: CGFloat
    let screen: CGRect
}

private struct PhoneLabelLayout {
    var name: [String: CGPoint] = [:]
    var you: CGPoint = .zero
}

extension PhoneStudioFloor {
    fileprivate func isoFloorContent(time t: TimeInterval) -> some View {
        GeometryReader { geo in
            isoFloorBody(geoSize: geo.size, time: t)
        }
    }

    @ViewBuilder
    private func isoFloorBody(geoSize: CGSize, time t: TimeInterval) -> some View {
        let wallH: CGFloat = 46
        // the old 2D layout runs in a taller logical space; the angled view squashes it back to fit the screen
        let lsize = Iso.logicalSize(for: geoSize, topInset: 50, wallHeight: wallH, margin: 4)
        let w = lsize.width
        let logicH = lsize.height
        let planSize = CGSize(width: w, height: logicH)
        let floorRect = CGRect(x: 0, y: 50, width: w, height: max(40, logicH - 50))
        let iso = Iso.fit(floor: floorRect, in: geoSize, wallHeight: wallH, margin: 4)
        let plan = PhoneFloorPlan.build(workers: workers, size: planSize)
        let placements = PhoneFloorPlan.placeWorkers(workers, in: plan.zones)
        let fill = PhoneStudioFill.build(seedKey: studioSeed, plan: plan, placements: placements, size: planSize)
        let positions = computePositions(placements: placements, spots: fill.strollSpots, plan: plan, time: t)
        let defaultYou = CGPoint(x: w * 0.5, y: max(90, logicH - 26))
        let youPos = youTarget ?? defaultYou
        let elevRect = CGRect(x: w - 34, y: logicH - 26, width: 24, height: 12)
        let elevScreen = isoElevatorScreenRect(iso, elevRect)
        let shelfRect = CGRect(x: max(16, w - 74), y: floorRect.minY + 0.5, width: 28, height: 10)
        let occluders = buildIsoOccluders(iso: iso, elevRect: elevRect, elevScreen: elevScreen, shelfRect: shelfRect, props: fill.props)
        let labels = layoutIsoLabels(positions: positions, youPos: youPos, iso: iso, screen: geoSize)

        ZStack(alignment: .topLeading) {
            isoFloorCanvas(
                lsize: lsize,
                floorRect: floorRect,
                wallH: wallH,
                iso: iso,
                plan: plan,
                placements: placements,
                fill: fill,
                positions: positions,
                youPos: youPos,
                elevRect: elevRect,
                shelfRect: shelfRect,
                occluders: occluders,
                time: t
            )
            .contentShape(Rectangle())
            .onTapGesture { loc in
                handleIsoTap(
                    loc,
                    iso: iso,
                    planSize: planSize,
                    floorRect: floorRect,
                    elevScreen: elevScreen,
                    positions: positions,
                    placements: placements
                )
            }

            isoLabelsOverlay(labels: labels, positions: positions, iso: iso, geoSize: geoSize, time: t)
        }
    }

    private func buildIsoOccluders(
        iso: Iso,
        elevRect: CGRect,
        elevScreen: CGRect,
        shelfRect: CGRect,
        props: [PhoneStudioProp]
    ) -> [IsoOccluder] {
        var out: [IsoOccluder] = [
            IsoOccluder(key: Iso.depth(elevRect.midX, elevRect.maxY), screen: elevScreen),
            IsoOccluder(key: Iso.depth(shelfRect.midX, shelfRect.maxY), screen: isoScreenRect(iso, shelfRect, h: 34))
        ]
        for p in props {
            switch p.kind {
            case .bookshelf:
                out.append(IsoOccluder(key: Iso.depth(p.rect.midX, p.rect.maxY - 1), screen: isoScreenRect(iso, p.rect, h: 28)))
            case .arcadeCabinet:
                out.append(IsoOccluder(key: Iso.depth(p.rect.midX, p.rect.maxY - 1), screen: isoScreenRect(iso, p.rect, h: 28)))
            default:
                break
            }
        }
        return out
    }

    private func isoFloorCanvas(
        lsize: CGSize,
        floorRect: CGRect,
        wallH: CGFloat,
        iso: Iso,
        plan: PhoneFloorPlan,
        placements: [PhoneWorkerPlacement],
        fill: PhoneStudioFill,
        positions: [WorkerPos],
        youPos: CGPoint,
        elevRect: CGRect,
        shelfRect: CGRect,
        occluders: [IsoOccluder],
        time t: TimeInterval
    ) -> some View {
        let w = lsize.width
        let seats: [String: CGPoint] = Dictionary(uniqueKeysWithValues: placements.map {
            ($0.worker.id, CGPoint(x: $0.deskCenter.x, y: $0.deskCenter.y + 10))
        })
        func isSeated(_ pos: WorkerPos) -> Bool {
            guard let seat = seats[pos.worker.id] else { return false }
            return !pos.moving && hypot(pos.x - seat.x, pos.y - seat.y) < 3
        }

        return Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(PixelTheme.bg))
            var plank = ctx
            plank.concatenate(iso.floorAffine)
            drawIsoFloorPlanks(in: &plank, rect: floorRect)
            iso.drawWalls(&ctx, floor: floorRect, wallHeight: wallH, wall: PixelTheme.bg)
            let f0 = iso.project(floorRect.minX, floorRect.maxY), f1 = iso.project(floorRect.maxX, floorRect.maxY)
            let lip = iso.polygon([f0, f1, CGPoint(x: f1.x, y: f1.y + 6), CGPoint(x: f0.x, y: f0.y + 6)])
            ctx.fill(lip, with: .color(PixelTheme.woodDark))
            ctx.stroke(lip, with: .color(PixelTheme.border), lineWidth: 2)
            drawIsoWallArt(in: &ctx, iso: iso, floor: floorRect, wallH: wallH, time: t)

            var flat = ctx
            flat.concatenate(iso.floorAffine)
            drawIsoZonesFlat(in: &flat, plan: plan)
            drawRugs(in: &flat, rugs: fill.rugs)
            for rug in fill.rugs {
                ctx.stroke(iso.floorPath(rug.rect), with: .color(PixelTheme.border.opacity(0.55)), lineWidth: 1.5)
            }
            for z in plan.zones {
                ctx.stroke(iso.floorPath(z.interiorRect), with: .color(PixelTheme.border.opacity(0.35)), lineWidth: 1)
            }
            ctx.stroke(iso.floorPath(floorRect), with: .color(PixelTheme.border), lineWidth: 2)

            var items: [IsoDrawable] = []
            for z in plan.zones { items.append(contentsOf: isoZoneWalls(iso, z)) }
            for p in placements {
                let seat = CGPoint(x: p.deskCenter.x, y: p.deskCenter.y + 10)
                items.append(IsoDrawable(key: Iso.depth(p.deskCenter.x, p.deskCenter.y + 8)) { c in
                    drawIsoDesk(in: &c, iso: iso, at: p.deskCenter, worker: p.worker, selected: p.worker.id == selectedWorkerId, time: t)
                })
                items.append(IsoDrawable(key: Iso.depth(seat.x, seat.y - 4)) { c in
                    iso.box(&c, x: seat.x - 8, y: seat.y - 4, w: 16, d: 9, h: 5, color: PixelTheme.street, lineWidth: 1.5)
                })
                items.append(IsoDrawable(key: Iso.depth(seat.x, seat.y + 6)) { c in
                    guard let pos = positions.first(where: { $0.worker.id == p.worker.id }), isSeated(pos) else { return }
                    iso.box(&c, x: seat.x - 8, y: seat.y + 3, w: 16, d: 2.5, h: 9, color: PixelTheme.street, z: 3, lineWidth: 1.5)
                })
            }
            for prop in fill.props {
                items.append(IsoDrawable(key: Iso.depth(prop.rect.midX, prop.rect.maxY - 1)) { c in
                    drawIsoProp(in: &c, iso: iso, prop: prop, time: t)
                })
            }
            items.append(IsoDrawable(key: Iso.depth(shelfRect.midX, shelfRect.maxY)) { c in
                drawIsoWallBookshelf(in: &c, iso: iso, rect: shelfRect)
            })
            items.append(IsoDrawable(key: Iso.depth(w - 26, floorRect.minY + 14)) { c in
                iso.box(&c, x: w - 32, y: floorRect.minY + 3, w: 10, d: 10, h: 7, color: PixelTheme.coral, lineWidth: 1.5)
                iso.box(&c, x: w - 33, y: floorRect.minY + 2, w: 12, d: 12, h: 11, color: PixelTheme.plant, z: 7, lineWidth: 1.5)
            })
            items.append(IsoDrawable(key: Iso.depth(elevRect.midX, elevRect.maxY)) { c in
                drawIsoElevator(in: &c, iso: iso, rect: elevRect, playerPos: youPos, time: t)
            })
            for pos in positions {
                let seated = isSeated(pos)
                items.append(IsoDrawable(key: Iso.depth(pos.x, pos.y, 1)) { c in
                    if !reduceMotion, let eff = clickEffect, eff.workerId == pos.worker.id {
                        var f = c
                        f.concatenate(iso.floorAffine)
                        drawClickPulseRing(in: &f, at: pos, effect: eff, time: t)
                    }
                    var u = iso.upright(c, foot: CGPoint(x: pos.x, y: pos.y), z: seated ? -3 : 0)
                    drawWorkerSprite(in: &u, pos: pos, selected: pos.worker.id == selectedWorkerId, time: t, seated: seated)
                })
            }
            items.append(IsoDrawable(key: Iso.depth(youPos.x, youPos.y, 2)) { c in
                var u = iso.upright(c, foot: youPos)
                drawYouAvatar(in: &u, at: youPos, time: t)
            })
            for it in items.sorted(by: { $0.key < $1.key }) { it.draw(&ctx) }

            for pos in positions where !isSeated(pos) {
                let k = Iso.depth(pos.x, pos.y, 1)
                let f = iso.project(pos.x, pos.y)
                let body = CGRect(x: f.x - 10, y: f.y - 28, width: 20, height: 40)
                if occluders.contains(where: { $0.key > k && $0.screen.intersects(body) }) {
                    var g = iso.upright(ctx, foot: CGPoint(x: pos.x, y: pos.y))
                    g.opacity = 0.55
                    drawWorkerSprite(in: &g, pos: pos, selected: pos.worker.id == selectedWorkerId, time: t)
                }
            }
            let yk = Iso.depth(youPos.x, youPos.y, 2)
            let yf = iso.project(youPos.x, youPos.y)
            if occluders.contains(where: { $0.key > yk && $0.screen.intersects(CGRect(x: yf.x - 10, y: yf.y - 28, width: 20, height: 40)) }) {
                var g = iso.upright(ctx, foot: youPos)
                g.opacity = 0.55
                drawYouAvatar(in: &g, at: youPos, time: t)
            }

            if !reduceMotion, let dust = dustEffect {
                var u = iso.upright(ctx, foot: dust.point)
                drawDustPuff(in: &u, dust: dust, time: t)
            }
            for z in plan.zones {
                let signW = max(28, CGFloat(z.department.count) * 5.8 + 10)
                let p = iso.project(z.rect.minX + signW * 0.5 + 6, z.rect.minY, 10)
                let signRect = CGRect(x: p.x - signW * 0.5, y: p.y - 7, width: signW, height: 13)
                ctx.fill(Path(signRect.offsetBy(dx: 1.5, dy: 1.5)), with: .color(PixelTheme.shadow))
                ctx.fill(Path(signRect), with: .color(PixelTheme.surface))
                ctx.stroke(Path(signRect), with: .color(PixelTheme.border), lineWidth: 1.5)
                ctx.draw(Text(z.department).font(PixelTheme.mono(8, weight: .bold)).foregroundColor(PixelTheme.textPrimary),
                         at: CGPoint(x: signRect.midX, y: signRect.midY), anchor: .center)
            }
        }
    }

    private func handleIsoTap(
        _ loc: CGPoint,
        iso: Iso,
        planSize: CGSize,
        floorRect: CGRect,
        elevScreen: CGRect,
        positions: [WorkerPos],
        placements: [PhoneWorkerPlacement]
    ) {
        if let hit = positions.min(by: {
            hypot(iso.project($0.x, $0.y).x - loc.x, iso.project($0.x, $0.y).y - 6 - loc.y)
                < hypot(iso.project($1.x, $1.y).x - loc.x, iso.project($1.x, $1.y).y - 6 - loc.y)
        }) {
            let sp = iso.project(hit.x, hit.y)
            if hypot(sp.x - loc.x, sp.y - 6 - loc.y) < 30 {
                triggerWorkerTap(hit.worker)
                return
            }
        }
        let atDesk = iso.unproject(loc, z: 10)
        for p in placements where abs(p.deskCenter.x - atDesk.x) < 26 && abs(p.deskCenter.y - atDesk.y) < 16 {
            triggerWorkerTap(p.worker)
            return
        }
        if elevScreen.contains(loc) {
            showElevatorPicker = true
            return
        }
        let f = iso.unproject(loc)
        guard floorRect.insetBy(dx: -4, dy: -4).contains(f) else { return }
        triggerEmptyFloorTap(at: f, size: planSize)
    }

    @ViewBuilder
    private func isoLabelsOverlay(
        labels: PhoneLabelLayout,
        positions: [WorkerPos],
        iso: Iso,
        geoSize: CGSize,
        time t: TimeInterval
    ) -> some View {
        ForEach(positions, id: \.worker.id) { pos in
            if let np = labels.name[pos.worker.id] {
                let isSel = pos.worker.id == selectedWorkerId
                let color = PixelBotKind(kindString: pos.worker.cli).accentColor
                Text((pos.worker.isBoss ? "👔 " : "") + pos.worker.name)
                    .font(PixelTheme.mono(8.5, weight: .bold))
                    .foregroundStyle(PixelTheme.textPrimary)
                    .lineLimit(1)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1.5)
                    .background(isSel ? color : PixelTheme.surface)
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: isSel ? 2 : 1.5))
                    .position(np)
                    .allowsHitTesting(false)
            }
        }

        Text("YOU")
            .font(PixelTheme.mono(7.5, weight: .heavy))
            .foregroundStyle(PixelTheme.surface)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(Color(hex: 0x3558E6))
            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
            .position(labels.you)
            .allowsHitTesting(false)

        if let eff = clickEffect,
           (t - eff.startedAt) < 1.65,
           let pos = positions.first(where: { $0.worker.id == eff.workerId }) {
            let sp = iso.project(pos.x, pos.y)
            VStack(spacing: 0) {
                Text(eff.text)
                    .font(PixelTheme.mono(9, weight: .bold))
                    .foregroundStyle(PixelTheme.textPrimary)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(PixelTheme.surface)
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                    .background(Rectangle().fill(PixelTheme.shadow).offset(x: 2, y: 2))
                Rectangle().fill(PixelTheme.border).frame(width: 4, height: 3)
            }
            .position(x: min(max(56, sp.x), max(56, geoSize.width - 56)), y: max(22, sp.y - 36))
            .allowsHitTesting(false)
        }
    }

    /// Greedy label placement: every label tries a few offsets and takes the first one that touches no label placed before it.
    private func layoutIsoLabels(positions: [WorkerPos], youPos: CGPoint, iso: Iso, screen: CGSize) -> PhoneLabelLayout {
        var out = PhoneLabelLayout()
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
        let pp = iso.project(youPos.x, youPos.y)
        out.you = put(CGSize(width: 26, height: 12), pp, [CGPoint(x: 0, y: 17), CGPoint(x: 0, y: -34), CGPoint(x: 30, y: 6), CGPoint(x: -30, y: 6)])
        for pos in positions.sorted(by: { $0.y > $1.y }) {
            let f = iso.project(pos.x, pos.y)
            let nw = CGFloat(min(pos.worker.name.count, 14)) * 5.2 + (pos.worker.isBoss ? 12 : 0) + 10
            let wide = nw / 2 + 12
            out.name[pos.worker.id] = put(CGSize(width: nw, height: 13), f,
                                          [CGPoint(x: 0, y: 19), CGPoint(x: 0, y: 33), CGPoint(x: wide, y: 10), CGPoint(x: -wide, y: 10), CGPoint(x: 0, y: 47)])
        }
        return out
    }

    fileprivate func isoScreenRect(_ iso: Iso, _ r: CGRect, h: CGFloat) -> CGRect {
        let a = iso.project(r.minX, r.maxY, 0)
        let b = iso.project(r.maxX, r.minY, h)
        return CGRect(x: min(a.x, b.x) - 2, y: min(a.y, b.y) - 2, width: abs(b.x - a.x) + 4, height: abs(b.y - a.y) + 6)
    }

    fileprivate func isoElevatorScreenRect(_ iso: Iso, _ r: CGRect) -> CGRect {
        isoScreenRect(iso, r, h: 30).insetBy(dx: -2, dy: -2)
    }

    /// Windows + clock on the back wall plane (the side walls are thin strips with no art).
    fileprivate func drawIsoWallArt(in ctx: inout GraphicsContext, iso: Iso, floor r: CGRect, wallH: CGFloat, time: TimeInterval) {
        let ink = PixelTheme.border
        var bw = ctx
        bw.concatenate(iso.backWallAffine(y0: r.minY, height: wallH))
        let winOffsets: [CGFloat] = [-60, 12]
        for (wIdx, dx) in winOffsets.enumerated() {
            let winX = r.width * 0.5 + dx
            let frameRect = CGRect(x: winX, y: 5, width: 48, height: 22)
            let paneRect = frameRect.insetBy(dx: 3, dy: 3)
            bw.fill(Path(frameRect), with: .color(PixelTheme.surface))
            bw.fill(Path(paneRect), with: .color(PixelTheme.worldSky))
            if wIdx == 0 { bw.fill(Path(CGRect(x: paneRect.minX + 4, y: paneRect.minY + 2, width: 5, height: 5)), with: .color(PixelTheme.gold)) }
            let cloudShift = reduceMotion ? 14 : CGFloat((time * 5 + Double(wIdx) * 14).truncatingRemainder(dividingBy: 28))
            let cx = paneRect.minX + 5 + cloudShift * 0.65
            bw.fill(Path(CGRect(x: cx, y: paneRect.minY + 8, width: 11, height: 3.5)), with: .color(PixelTheme.cloud))
            bw.fill(Path(CGRect(x: paneRect.midX - 1, y: paneRect.minY, width: 2, height: paneRect.height)), with: .color(PixelTheme.surface))
            bw.stroke(Path(frameRect), with: .color(ink), lineWidth: 2.5)
        }
        let clock = CGRect(x: r.width * 0.5 - 7 - 90, y: 10, width: 13, height: 13)
        if clock.minX > 70 {
            bw.fill(Path(clock), with: .color(PixelTheme.surface))
            bw.stroke(Path(clock), with: .color(ink), lineWidth: 2)
            bw.fill(Path(CGRect(x: clock.midX - 0.5, y: clock.minY + 3, width: 1.5, height: 4)), with: .color(ink))
            bw.fill(Path(CGRect(x: clock.midX, y: clock.midY - 0.5, width: 3, height: 1.5)), with: .color(PixelTheme.coral))
        }
    }

    fileprivate func drawIsoFloorPlanks(in ctx: inout GraphicsContext, rect r: CGRect) {
        ctx.fill(Path(r), with: .color(PixelTheme.wood))
        let plankH: CGFloat = 16, plankW: CGFloat = 40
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

    fileprivate func drawIsoZonesFlat(in ctx: inout GraphicsContext, plan: PhoneFloorPlan) {
        let corr = plan.corridorRect
        if corr.height > 10, corr.width > 24 { ctx.fill(Path(corr), with: .color(PixelTheme.woodDark.opacity(0.18))) }
        for zone in plan.zones {
            ctx.fill(Path(zone.interiorRect), with: .color(zone.color.opacity(0.82)))
            drawDepartmentFloorTexture(in: &ctx, interior: zone.interiorRect, department: zone.department)
            let mat: CGRect = zone.doorAtBottom
                ? CGRect(x: zone.doorMinX, y: zone.rect.maxY - 5, width: zone.doorWidth, height: 7)
                : CGRect(x: zone.doorMinX, y: zone.rect.minY, width: zone.doorWidth, height: 10)
            ctx.fill(Path(mat), with: .color(PixelTheme.roomHR.opacity(0.75)))
        }
    }

    /// No heavy partitions: a LOW light divider along each department's back edge only (door gap kept).
    fileprivate func isoZoneWalls(_ iso: Iso, _ z: PhoneDeptZone) -> [IsoDrawable] {
        var out: [IsoDrawable] = []
        let seg: CGFloat = 14
        let r = z.rect
        var x = r.minX
        while x < r.maxX {
            let wd = min(seg, r.maxX - x)
            let xx = x
            let inDoor = !z.doorAtBottom && xx + wd > z.doorMinX && xx < z.doorMaxX
            if !inDoor {
                out.append(IsoDrawable(key: Iso.depth(xx + wd * 0.5, r.minY + 3)) { c in
                    iso.box(&c, x: xx, y: r.minY, w: wd, d: 3, h: 7, color: PixelTheme.surface, lineWidth: 1.25, topColor: PixelTheme.surfaceHover)
                })
            }
            x += seg
        }
        return out
    }

    fileprivate func drawIsoDesk(in ctx: inout GraphicsContext, iso: Iso, at pt: CGPoint, worker: PhoneFloorWorker, selected: Bool, time: TimeInterval) {
        let accent = PixelBotKind(kindString: worker.cli).accentColor
        iso.box(&ctx, x: pt.x - 21, y: pt.y - 9, w: 42, d: 16, h: 9, color: PixelTheme.woodDark,
                ink: selected ? accent : PixelTheme.border, lineWidth: selected ? 2.5 : 2, topColor: PixelTheme.wood)
        // monitor standing on the desk (back half), keyboard in front
        iso.box(&ctx, x: pt.x - 6, y: pt.y - 1, w: 12, d: 3.5, h: 1.5, color: PixelTheme.surfaceHover, z: 9, lineWidth: 1)
        iso.box(&ctx, x: pt.x - 9, y: pt.y - 8, w: 18, d: 3, h: 12, color: PixelTheme.surface, z: 9, lineWidth: 1.5)
        let screenColor: Color = {
            if worker.state == .working { return (!reduceMotion && Int(time * 4) % 2 == 0) ? accent : PixelTheme.gold }
            if worker.state == .waiting { return PixelTheme.crimson }
            return PixelTheme.glass
        }()
        let face = iso.polygon([iso.project(pt.x - 7, pt.y - 5, 12 + 9 - 2), iso.project(pt.x + 7, pt.y - 5, 12 + 9 - 2),
                                iso.project(pt.x + 7, pt.y - 5, 9 + 3), iso.project(pt.x - 7, pt.y - 5, 9 + 3)])
        ctx.fill(face, with: .color(screenColor))
    }

    fileprivate func drawIsoElevator(in ctx: inout GraphicsContext, iso: Iso, rect r: CGRect, playerPos: CGPoint, time: TimeInterval) {
        let near = hypot(r.midX - playerPos.x, r.midY - playerPos.y) < 48
        iso.box(&ctx, rect: r, h: 30, color: Color(hex: 0xD4DCE8), lineWidth: 2)
        let door = iso.polygon([iso.project(r.minX + 3, r.maxY, 22), iso.project(r.maxX - 3, r.maxY, 22),
                                iso.project(r.maxX - 3, r.maxY, 1), iso.project(r.minX + 3, r.maxY, 1)])
        ctx.fill(door, with: .color(Color(hex: 0xA9B6C9)))
        ctx.stroke(door, with: .color(PixelTheme.border), lineWidth: 1.5)
        var seam = Path()
        seam.move(to: iso.project(r.midX, r.maxY, 22))
        seam.addLine(to: iso.project(r.midX, r.maxY, 1))
        ctx.stroke(seam, with: .color(PixelTheme.border), lineWidth: 1.5)
        let lampOn = near || (!reduceMotion && Int(time * 2) % 4 == 0)
        let lp = iso.project(r.midX, r.maxY, 26)
        ctx.fill(Path(CGRect(x: lp.x - 2, y: lp.y - 2, width: 4, height: 4)), with: .color(lampOn ? PixelTheme.gold : PixelTheme.mint))
        ctx.draw(Text("ELEV").font(PixelTheme.mono(5.5, weight: .bold)).foregroundColor(PixelTheme.border),
                 at: CGPoint(x: lp.x, y: lp.y - 7), anchor: .center)
    }

    fileprivate func drawIsoWallBookshelf(in ctx: inout GraphicsContext, iso: Iso, rect r: CGRect) {
        iso.box(&ctx, rect: r, h: 34, color: PixelTheme.woodDark)
        let colors = [PixelTheme.coral, PixelTheme.mint, PixelTheme.sky, PixelTheme.gold, PixelTheme.lavender]
        for i in 0..<4 {
            iso.box(&ctx, x: r.minX + 3 + CGFloat(i) * 6, y: r.minY + 1, w: 4, d: r.height - 2, h: 5, color: colors[i], z: 34, lineWidth: 1)
        }
    }

    fileprivate func drawIsoProp(in ctx: inout GraphicsContext, iso: Iso, prop: PhoneStudioProp, time: TimeInterval) {
        let r = prop.rect
        switch prop.kind {
        case .kitchenIsland:
            for i in 1...2 {
                let sx = r.minX + r.width / 3 * CGFloat(i) - 4
                iso.box(&ctx, x: sx, y: r.maxY + 2, w: 8, d: 6, h: 6, color: i % 2 == 0 ? PixelTheme.gold : PixelTheme.coral, lineWidth: 1.5)
            }
            iso.box(&ctx, rect: r, h: 11, color: PixelTheme.woodDark, topColor: PixelTheme.surfaceHover)
            iso.box(&ctx, x: r.minX + 5, y: r.minY + 3, w: 10, d: 8, h: 8, color: PixelTheme.coral, z: 11, lineWidth: 1.2)
        case .meetingNook:
            for c in [CGRect(x: r.minX - 11, y: r.midY - 3.5, width: 9, height: 7), CGRect(x: r.maxX + 2, y: r.midY - 3.5, width: 9, height: 7),
                      CGRect(x: r.midX - 4.5, y: r.minY - 9, width: 9, height: 7), CGRect(x: r.midX - 4.5, y: r.maxY + 2, width: 9, height: 7)] {
                iso.box(&ctx, rect: c, h: 6, color: PixelTheme.sky, lineWidth: 1.5)
            }
            iso.box(&ctx, rect: r, h: 8, color: PixelTheme.woodDark, topColor: PixelTheme.wood)
            iso.box(&ctx, x: r.midX - 5, y: r.midY - 3, w: 10, d: 6, h: 1, color: PixelTheme.surface, z: 8, lineWidth: 1)
        case .sofaLounge:
            iso.box(&ctx, x: r.minX, y: r.minY, w: r.width, d: r.height, h: 9, color: PixelTheme.coral)
            iso.box(&ctx, x: r.minX, y: r.minY, w: r.width, d: max(3, r.height * 0.3), h: 9, color: Color(hex: 0xD94836), z: 9, lineWidth: 1.5)
            iso.box(&ctx, x: r.minX + 8, y: r.maxY + 6, w: max(22, r.width - 16), d: 11, h: 5, color: PixelTheme.wood, lineWidth: 1.5)
        case .bookshelf:
            iso.box(&ctx, rect: r, h: 28, color: PixelTheme.woodDark)
            let colors = [PixelTheme.coral, PixelTheme.mint, PixelTheme.sky, PixelTheme.gold]
            let cnt = max(3, Int((r.width - 6) / 6))
            for i in 0..<cnt {
                iso.box(&ctx, x: r.minX + 3 + CGFloat(i) * 5.5, y: r.minY + 1, w: 3.5, d: max(2, r.height - 2), h: 5, color: colors[i % 4], z: 28, lineWidth: 1)
            }
        case .pingPongTable:
            iso.box(&ctx, rect: r, h: 8, color: PixelTheme.plant, topColor: PixelTheme.plant)
            iso.box(&ctx, x: r.midX - 1, y: r.minY - 1, w: 2, d: r.height + 2, h: 5, color: PixelTheme.surface, z: 8, lineWidth: 1)
            let shift: CGFloat = (!reduceMotion && Int(time * 3) % 2 == 0) ? 7 : -7
            iso.box(&ctx, x: r.midX + shift - 1.5, y: r.midY - 1.5, w: 3, d: 3, h: 2, color: PixelTheme.gold, z: 8, lineWidth: 1)
        case .arcadeCabinet(let variant):
            iso.box(&ctx, rect: r, h: 28, color: variant == 0 ? PixelTheme.coral : PixelTheme.sky)
            let glow = (!reduceMotion && (Int(time * 4) + variant) % 2 == 0) ? PixelTheme.mint : PixelTheme.gold
            let scr = iso.polygon([iso.project(r.minX + 2, r.maxY, 24), iso.project(r.maxX - 2, r.maxY, 24),
                                   iso.project(r.maxX - 2, r.maxY, 14), iso.project(r.minX + 2, r.maxY, 14)])
            ctx.fill(scr, with: .color(PixelTheme.border))
            let g = iso.project(r.minX + 5, r.maxY, 20)
            ctx.fill(Path(CGRect(x: g.x, y: g.y - 2, width: 3, height: 3)), with: .color(glow))
        case .waterCooler:
            iso.box(&ctx, x: r.minX, y: r.minY, w: r.width, d: r.height, h: 14, color: PixelTheme.surface, lineWidth: 1.5)
            iso.box(&ctx, x: r.minX + 2, y: r.minY + 1, w: max(3, r.width - 4), d: max(3, r.height - 2), h: 9, color: PixelTheme.worldSky, z: 14, lineWidth: 1.5)
        case .whiteboard:
            iso.box(&ctx, x: r.minX, y: r.minY, w: r.width, d: 3, h: 18, color: PixelTheme.surface, z: 4, lineWidth: 1.5)
            let l1 = iso.project(r.minX + 3, r.minY + 3, 17)
            ctx.fill(Path(CGRect(x: l1.x, y: l1.y, width: r.width * 0.25, height: 1.5)), with: .color(PixelTheme.sky))
            ctx.fill(Path(CGRect(x: l1.x, y: l1.y + 4, width: r.width * 0.35, height: 1.5)), with: .color(PixelTheme.coral))
        case .printer:
            iso.box(&ctx, x: r.minX + 2, y: r.minY + 2, w: r.width - 4, d: r.height - 4, h: 7, color: PixelTheme.woodDark, lineWidth: 1.5)
            iso.box(&ctx, x: r.minX, y: r.minY + 2, w: r.width, d: r.height - 4, h: 7, color: PixelTheme.surface, z: 7, lineWidth: 1.5)
        case .wallPlant(let variant):
            let potColor = variant == 0 ? PixelTheme.coral : (variant == 1 ? PixelTheme.gold : PixelTheme.woodDark)
            iso.box(&ctx, x: r.minX + 3, y: r.minY + 3, w: max(4, r.width - 6), d: max(4, r.height - 6), h: 7, color: potColor, lineWidth: 1.5)
            iso.box(&ctx, x: r.minX + 1, y: r.minY + 1, w: max(6, r.width - 2), d: max(6, r.height - 2), h: 9, color: PixelTheme.plant, z: 7, lineWidth: 1.5, topColor: PixelTheme.mint)
        }
    }
}
