import SwiftUI
import AILinkMacCore

// MARK: - 2.5D dioramas for the Mac room screens (CONTRACT §19). Hidden in "2d" mode (IsoStage draws nothing).

/// Boss office diorama. Boss sprites are real buttons, so selecting a boss still works.
struct IsoBossStage: View {
    let bosses: [OfficeWorker]
    let onSelect: (OfficeWorker) -> Void

    var body: some View {
        IsoStage(floor: CGSize(width: 200, height: 110), wallHeight: 50, wall: PixelTheme.roomRoof, floorColor: PixelTheme.wood, height: 190, animated: true,
                 draw: { ctx, iso, t in
            var bw = ctx
            bw.concatenate(iso.backWallAffine(y0: 0, height: 50))
            for dx in [40.0, 112.0] {
                let win = CGRect(x: dx, y: 9, width: 56, height: 30)
                bw.fill(Path(win), with: .color(PixelTheme.worldSky))
                bw.fill(Path(CGRect(x: win.midX - 1, y: win.minY, width: 2, height: win.height)), with: .color(PixelTheme.surface))
                bw.stroke(Path(win), with: .color(PixelTheme.border), lineWidth: 2.5)
            }
            iso.box(&ctx, x: 4, y: 16, w: 10, d: 44, h: 38, color: PixelTheme.woodDark)
            iso.slab(&ctx, CGRect(x: 56, y: 44, width: 96, height: 56), h: 2, color: PixelTheme.lavender.opacity(0.7))
            iso.box(&ctx, x: 68, y: 20, w: 74, d: 24, h: 11, color: PixelTheme.woodDark, topColor: PixelTheme.wood)
            for (i, mx) in [80.0, 114.0].enumerated() {
                iso.box(&ctx, x: mx, y: 24, w: 18, d: 3, h: 12, color: PixelTheme.surface, z: 11, lineWidth: 1.5)
                let sc = (i == 0) == (Int(t * 2) % 2 == 0) ? PixelTheme.gold : PixelTheme.mint
                ctx.fill(iso.polygon([iso.project(mx + 2, 27, 21), iso.project(mx + 16, 27, 21), iso.project(mx + 16, 27, 14), iso.project(mx + 2, 27, 14)]), with: .color(sc))
            }
            iso.box(&ctx, x: 176, y: 8, w: 10, d: 10, h: 8, color: PixelTheme.coral)
            iso.box(&ctx, x: 174, y: 6, w: 14, d: 14, h: 14, color: PixelTheme.plant, z: 8, topColor: PixelTheme.mint)
        }, overlay: { iso in
            ZStack {
                ForEach(Array(bosses.prefix(4).enumerated()), id: \.element.id) { i, b in
                    let p = iso.project(88 + CGFloat(i) * 22, 56 + CGFloat(i % 2) * 8)
                    Button { onSelect(b) } label: {
                        PixelSpriteView(kind: PixelBotKind(kindString: b.cli), state: b.state == .working ? .working : .idle, pixelSize: 2)
                    }
                    .buttonStyle(.plain)
                    .position(x: p.x, y: p.y - 15)
                }
            }
        })
    }
}

/// Meeting table diorama; the speaking member bounces.
struct IsoMeetingStage: View {
    let room: RoomInfo
    let monitor: LinkMonitor
    let isRunning: Bool

    var body: some View {
        let slots: [CGPoint] = [CGPoint(x: 52, y: 84), CGPoint(x: 78, y: 86), CGPoint(x: 104, y: 84), CGPoint(x: 52, y: 22),
                                CGPoint(x: 78, y: 20), CGPoint(x: 104, y: 22), CGPoint(x: 26, y: 56), CGPoint(x: 132, y: 56)]
        let members = Array(room.members.prefix(slots.count))
        IsoStage(floor: CGSize(width: 160, height: 106), wallHeight: 40, wall: PixelTheme.roomMeeting, floorColor: PixelTheme.wood, height: 200, animated: true,
                 draw: { ctx, iso, _ in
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
                iso.box(&ctx, x: s.x - 5, y: s.y - 4, w: 10, d: 8, h: 6, color: PixelTheme.sky, lineWidth: 1.5)
            }
        }, overlay: { iso in
            ZStack {
                ForEach(Array(members.enumerated()), id: \.offset) { i, name in
                    let p = iso.project(slots[i].x, slots[i].y)
                    let cli = monitor.officeWorkers.first(where: { $0.name == name })?.cli ?? name
                    let on = isRunning && room.speaking == name
                    PixelSpriteView(kind: PixelBotKind(kindString: cli), state: on ? .working : .idle, pixelSize: 1.7)
                        .offset(y: on ? -3 : 0)
                        .position(x: p.x, y: p.y - 12)
                }
            }
        })
    }
}

/// Server room: one rack per vital, lit height follows the reading.
struct IsoServerStage: View {
    let vitals: MacVitals
    let relayOnline: Bool

    var body: some View {
        let readings: [Double] = [vitals.cpuFrac, vitals.memFrac, vitals.diskUsedFrac, min(1, vitals.loadAvg / 8), relayOnline ? 0.2 : 0.95]
        IsoStage(floor: CGSize(width: 180, height: 80), wallHeight: 44, wall: PixelTheme.roomServer, floorColor: PixelTheme.woodDark, height: 170, animated: true,
                 draw: { ctx, iso, t in
            for (i, v) in readings.enumerated() {
                let x = 14 + CGFloat(i) * 32
                let hot = v > 0.85
                iso.box(&ctx, x: x, y: 16, w: 24, d: 22, h: 40, color: PixelTheme.surface)
                let lit = max(2, 28 * CGFloat(min(1, max(0.05, v))))
                iso.box(&ctx, x: x + 4, y: 17, w: 16, d: 3, h: lit, color: hot ? PixelTheme.crimson : PixelTheme.mint, z: 4, lineWidth: 1)
                let on = Int(t * 2 + Double(i)) % 2 == 0
                let p = iso.project(x + 20, 38, 36)
                ctx.fill(Path(CGRect(x: p.x - 1.5, y: p.y - 1.5, width: 3, height: 3)), with: .color(on ? PixelTheme.gold : PixelTheme.mint))
            }
        }, overlay: { _ in EmptyView() })
    }
}

// MARK: - Lobby (CONTRACT §20): receptionist AI assistant, sofas with waiting workers, visitors walking in and out

struct LobbyStage: View {
    @ObservedObject var monitor: LinkMonitor
    let onOpenWorker: (OfficeWorker) -> Void
    @AppStorage(ViewStyle.key) private var viewStyle: String = ViewStyle.iso
    @State private var asking = false
    @State private var question = ""
    @State private var sentToName: String?
    @State private var sentToId: String?
    @State private var askError: String?
    @FocusState private var askFocused: Bool

    private var working: Int { monitor.allWorkers.filter { $0.state == .working }.count }
    private var waiting: Int { monitor.allWorkers.filter { $0.state == .waiting }.count }

    private var greetings: [String] {
        var g = ["Hi! I'm your assistant.", "Need something done?", "Tap me to ask!"]
        if waiting > 0 { g.insert("\(waiting) worker\(waiting == 1 ? "" : "s") need\(waiting == 1 ? "s" : "") you!", at: 1) }
        else if working > 0 { g.insert("\(working) working upstairs.", at: 1) }
        return g
    }

    /// Who gets the question: an idle boss, else an idle worker, else any boss, else anybody.
    private func pickTarget() -> OfficeWorker? {
        let all = monitor.allWorkers
        return all.first(where: { $0.isBoss && $0.state == .idle })
            ?? all.first(where: { !$0.isBoss && $0.state == .idle })
            ?? all.first(where: { $0.isBoss })
            ?? all.first
    }

    private func send() {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard let target = pickTarget() else {
            askError = "Nobody is hired yet. Visit HR to hire a worker."
            return
        }
        monitor.sendOfficeMessage(text, to: target)
        sentToName = target.name
        sentToId = target.id
        askError = nil
        question = ""
        Sfx.play(.click)
    }

    private var sitters: [OfficeWorker] {
        let all = monitor.allWorkers
        let ordered = all.filter { $0.state == .waiting } + all.filter { $0.state == .idle }
        return Array(ordered.prefix(4))
    }

    var body: some View {
        VStack(spacing: 8) {
            if ViewStyle.isIso(viewStyle) { stage } else { flatReceptionist }
            if asking { askBox }
        }
    }

    // MARK: ask box

    private var askBox: some View {
        IsoCard(borderColor: PixelTheme.border, backgroundColor: PixelTheme.surfaceHover, padding: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("🛎").font(.system(size: 12))
                    Text("ASK RECEPTION")
                        .font(PixelTheme.mono(10, weight: .heavy)).tracking(0.5)
                        .foregroundStyle(PixelTheme.textPrimary)
                    Spacer()
                    Button { asking = false } label: {
                        Text("×").font(PixelTheme.mono(14, weight: .bold)).foregroundStyle(PixelTheme.textPrimary)
                    }.buttonStyle(.plain)
                }
                HStack(spacing: 8) {
                    TextField("Ask the office anything…", text: $question)
                        .textFieldStyle(.plain)
                        .font(PixelTheme.mono(11, weight: .medium))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .padding(.horizontal, 8).padding(.vertical, 6)
                        .background(PixelTheme.bg)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                        .focused($askFocused)
                        .onSubmit { send() }
                    PixelButton("SEND", icon: .play, tone: .accent(PixelTheme.mint)) { send() }
                }
                if let askError {
                    Text(askError).font(PixelTheme.mono(10, weight: .bold)).foregroundStyle(PixelTheme.crimson)
                } else if let sentToName, let sentToId {
                    HStack(spacing: 6) {
                        Text("✓ Sent to \(sentToName). The answer shows in their chat.")
                            .font(PixelTheme.mono(10, weight: .medium)).foregroundStyle(PixelTheme.textMuted)
                        Button("OPEN CHAT →") {
                            if let w = monitor.officeWorkers.first(where: { $0.id == sentToId }) { onOpenWorker(w) }
                        }
                        .buttonStyle(.plain)
                        .font(PixelTheme.mono(10, weight: .heavy))
                        .foregroundStyle(PixelTheme.textPrimary)
                    }
                } else {
                    Text("Goes to the boss, or an idle worker.")
                        .font(PixelTheme.mono(9, weight: .regular)).foregroundStyle(PixelTheme.textMuted)
                }
            }
        }
        .onAppear { askFocused = true }
    }

    private func toggleAsk() {
        asking.toggle()
        Sfx.play(.hop)
        if asking { DispatchQueue.main.async { askFocused = true } }
    }


    private func speech(_ text: String) -> some View {
        VStack(spacing: 0) {
            Text(text)
                .font(PixelTheme.mono(9, weight: .bold))
                .foregroundStyle(PixelTheme.textPrimary)
                .lineLimit(1)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(PixelTheme.surface)
                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                .background(Rectangle().fill(PixelTheme.shadow).offset(x: 2, y: 2))
            Rectangle().fill(PixelTheme.border).frame(width: 4, height: 3)
        }
    }

    private var flatReceptionist: some View {
        IsoCard(borderColor: PixelTheme.border, backgroundColor: PixelTheme.roomLobby.opacity(0.6), padding: 10) {
            HStack(spacing: 12) {
                Button(action: toggleAsk) { MascotSpriteView(pixelSize: 3) }.buttonStyle(.plain)
                speech(greetings[0])
                Spacer()
                PixelButton("ASK", icon: .play, tone: .accent(PixelTheme.gold), action: toggleAsk)
            }
        }
    }

    // MARK: stage

    private var stage: some View {
        let sit = sitters
        return IsoStage(floor: CGSize(width: 260, height: 120), wallHeight: 58, wall: PixelTheme.roomLobby, floorColor: PixelTheme.wood,
                        height: 236, animated: true,
                        draw: { ctx, iso, t in
            // back wall: windows + sign
            var bw = ctx
            bw.concatenate(iso.backWallAffine(y0: 0, height: 58))
            for ux in [22.0, 188.0] {
                let win = CGRect(x: ux, y: 12, width: 46, height: 30)
                bw.fill(Path(win), with: .color(PixelTheme.worldSky))
                bw.fill(Path(CGRect(x: win.midX - 1, y: win.minY, width: 2, height: win.height)), with: .color(PixelTheme.surface))
                bw.fill(Path(CGRect(x: win.minX, y: win.midY - 1, width: win.width, height: 2)), with: .color(PixelTheme.surface))
                bw.stroke(Path(win), with: .color(PixelTheme.border), lineWidth: 2.5)
            }
            let sign = CGRect(x: 92, y: 10, width: 76, height: 16)
            bw.fill(Path(sign), with: .color(PixelTheme.surface))
            bw.stroke(Path(sign), with: .color(PixelTheme.border), lineWidth: 2.5)
            let sp = iso.project(130, 0, 58 - 18)
            ctx.draw(Text("RECEPTION").font(PixelTheme.mono(10, weight: .heavy)).foregroundColor(PixelTheme.textPrimary), at: sp, anchor: .center)
            // rug
            iso.slab(&ctx, CGRect(x: 66, y: 58, width: 128, height: 54), h: 1.5, color: PixelTheme.lavender.opacity(0.55), lineWidth: 1.25)
            // sofas (backrest behind, seat in front) + coffee table
            for sx in [12.0, 192.0] {
                iso.box(&ctx, x: sx, y: 72, w: 56, d: 7, h: 24, color: PixelTheme.coral)
                iso.box(&ctx, x: sx, y: 79, w: 56, d: 20, h: 9, color: PixelTheme.coral, topColor: Color(hex: 0xFF8A78))
                iso.box(&ctx, x: sx - 4, y: 76, w: 6, d: 23, h: 15, color: Color(hex: 0xD94836), lineWidth: 1.5)
                iso.box(&ctx, x: sx + 54, y: 76, w: 6, d: 23, h: 15, color: Color(hex: 0xD94836), lineWidth: 1.5)
            }
            iso.box(&ctx, x: 106, y: 82, w: 48, d: 14, h: 7, color: PixelTheme.woodDark, topColor: PixelTheme.wood)
            iso.box(&ctx, x: 116, y: 85, w: 9, d: 7, h: 4, color: PixelTheme.surface, z: 7, lineWidth: 1)
            // plants + directory board
            for px in [4.0, 246.0] {
                iso.box(&ctx, x: px, y: 8, w: 12, d: 12, h: 9, color: PixelTheme.coral, lineWidth: 1.5)
                iso.box(&ctx, x: px - 2, y: 6, w: 16, d: 16, h: 14, color: PixelTheme.plant, z: 9, lineWidth: 1.5, topColor: PixelTheme.mint)
            }
            // doors on both side strips (visitors walk in through them)
            for (dx, label) in [(8.0, "EXIT"), (252.0, "IN")] {
                let foot = iso.project(dx, 96)
                let frame = CGRect(x: foot.x - 11, y: foot.y - 44, width: 22, height: 44)
                ctx.fill(Path(frame), with: .color(PixelTheme.woodDark))
                ctx.stroke(Path(frame), with: .color(PixelTheme.border), lineWidth: 2)
                let door = frame.insetBy(dx: 3.5, dy: 4).offsetBy(dx: 0, dy: 2)
                ctx.fill(Path(door), with: .color(PixelTheme.roomHR.opacity(0.9)))
                ctx.stroke(Path(door), with: .color(PixelTheme.border), lineWidth: 1.5)
                ctx.draw(Text(label).font(PixelTheme.mono(7, weight: .heavy)).foregroundColor(PixelTheme.textPrimary), at: CGPoint(x: foot.x, y: frame.minY - 6), anchor: .center)
            }
        }, overlay: { iso in
            ZStack {
                // workers waiting on the sofas
                ForEach(Array(sit.enumerated()), id: \.element.id) { i, w in
                    let sofaX: CGFloat = i < 2 ? 12 : 192
                    let slot = CGFloat(i % 2)
                    let p = iso.project(sofaX + 14 + slot * 26, 90)
                    Button { onOpenWorker(w) } label: {
                        PixelSpriteView(kind: PixelBotKind(kindString: w.cli), state: PixelBotState(w.state), pixelSize: 2.1)
                    }
                    .buttonStyle(.plain)
                    .help("\(w.name) is \(w.state == .waiting ? "waiting for you" : "idle")")
                    .position(x: p.x, y: p.y - 12)
                }
                // visitors walking in / out
                LiveTimeline(by: 0.12) { tl in
                    let t = tl.date.timeIntervalSinceReferenceDate
                    ZStack {
                        ForEach(0..<2, id: \.self) { v in
                            let phase = ((t / 18) + Double(v) * 0.5).truncatingRemainder(dividingBy: 1)
                            let (fx, fy, op) = visitorPath(phase, mirrored: v == 1)
                            let p = iso.project(fx, fy)
                            let bob: CGFloat = (phase > 0.4 && phase < 0.58) ? 0 : (Int(t * 5) % 2 == 0 ? -1.5 : 0)
                            PixelSpriteView(kind: v == 0 ? .other : .agy, state: .idle, pixelSize: 2.1)
                                .opacity(op)
                                .position(x: p.x, y: p.y - 12 + bob)
                        }
                    }
                    .allowsHitTesting(false)
                }
                // receptionist behind the front desk
                let rp = iso.project(130, 36)
                LiveTimeline(by: 3) { tl in
                    let g = greetings
                    let idx = Int(tl.date.timeIntervalSinceReferenceDate / 3) % max(1, g.count)
                    speech(g[idx])
                        .position(x: rp.x, y: rp.y - 64)
                        .allowsHitTesting(false)
                }
                Button(action: toggleAsk) {
                    MascotSpriteView(pixelSize: 2.5)
                }
                .buttonStyle(.plain)
                .help("Tap to ask the receptionist")
                .position(x: rp.x, y: rp.y - 16)
                // desk front drawn above the receptionist so he stands behind it
                Canvas { ctx, _ in
                    iso.box(&ctx, x: 90, y: 40, w: 80, d: 14, h: 16, color: PixelTheme.woodDark, topColor: PixelTheme.wood)
                    iso.box(&ctx, x: 108, y: 42, w: 16, d: 3, h: 11, color: PixelTheme.surface, z: 16, lineWidth: 1.5)
                    iso.box(&ctx, x: 142, y: 44, w: 14, d: 6, h: 2, color: PixelTheme.gold, z: 16, lineWidth: 1.25)
                    let bell = iso.project(160, 47, 20)
                    ctx.fill(Path(ellipseIn: CGRect(x: bell.x - 3, y: bell.y - 3, width: 6, height: 5)), with: .color(PixelTheme.gold))
                    ctx.stroke(Path(ellipseIn: CGRect(x: bell.x - 3, y: bell.y - 3, width: 6, height: 5)), with: .color(PixelTheme.border), lineWidth: 1)
                    let plate = iso.project(130, 54, 8)
                    ctx.draw(Text("ASK ME").font(PixelTheme.mono(7, weight: .heavy)).foregroundColor(PixelTheme.surface), at: plate, anchor: .center)
                }
                .allowsHitTesting(false)
            }
        })
    }

    /// Floor path of a visitor: in through one door, to the desk, a short pause, then out through the other.
    private func visitorPath(_ p: Double, mirrored: Bool) -> (CGFloat, CGFloat, Double) {
        let start = CGPoint(x: 14, y: 106), desk = CGPoint(x: 130, y: 66), end = CGPoint(x: 248, y: 106)
        func lerp(_ a: CGPoint, _ b: CGPoint, _ f: Double) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f) }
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
        if mirrored { pt.x = 260 - pt.x; pt.y += 0 }
        return (pt.x, pt.y, op)
    }
}
