import AppKit
import SwiftUI
import AILinkMacCore

public enum BuildingPlace: Hashable {
    case lobby
    case hr
    case meeting
    case server
    case tmux
    case boss
    case project(String)

    public func floorNumber(in rooms: [OfficeRoom]) -> Int {
        switch self {
        case .lobby, .hr:
            return 1
        case .project(let id):
            let idx = rooms.firstIndex(where: { $0.id == id }) ?? 0
            return 2 + idx
        case .meeting, .server, .tmux:
            return 2 + rooms.count
        case .boss:
            return 3 + rooms.count
        }
    }
}

private struct ElevatorFloorOption: Identifiable {
    var id: Int { floor }
    let floor: Int
    let title: String
    let place: BuildingPlace
    let waiting: Bool
    let current: Bool
}

extension Notification.Name {
    static let aiLinkOpenElevatorPicker = Notification.Name("aiLinkOpenElevatorPicker")
}

// MARK: - Building Cross-Section Map (Resizable Left Column)

public struct BuildingView: View {
    public static let minWidth: CGFloat = 180
    public static let maxWidth: CGFloat = 520
    public static let defaultWidth: CGFloat = 232

    @ObservedObject public var monitor: LinkMonitor
    @Binding public var place: BuildingPlace

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showElevatorPicker = false
    @AppStorage(ViewStyle.key) private var viewStyle: String = ViewStyle.iso
    private var isoOn: Bool { ViewStyle.isIso(viewStyle) }

    public init(monitor: LinkMonitor, place: Binding<BuildingPlace>) {
        self.monitor = monitor
        self._place = place
    }

    private var relayOnline: Bool {
        monitor.relay.agentRunning || monitor.relay.lanRunning
    }

    private var meetingDots: [(Color, Bool)] {
        guard let room = monitor.room, room.status.lowercased() != "done" else { return [] }
        return room.members.map { name in
            let cli = monitor.officeWorkers.first(where: { $0.name == name })?.cli ?? name
            return (PixelBotKind(kindString: cli).accentColor, false)
        }
    }

    private var serverAlert: Bool {
        monitor.vitals.cpuFrac > 0.85 || monitor.vitals.memFrac > 0.90
    }

    private var lobbyDots: [(Color, Bool)] {
        monitor.allWorkers
            .filter { $0.state == .waiting }
            .map { (PixelBotKind(kindString: $0.cli).accentColor, true) }
    }

    private var hrDots: [(Color, Bool)] {
        monitor.accounts.prefix(6).map { acct in
            (PixelBotKind(kindString: acct.cli).accentColor, false)
        }
    }

    private var waitingFloors: Set<Int> {
        var floors = Set(monitor.allWorkers.filter { $0.state == .waiting }.map { worker in
            if worker.isBoss { return BuildingPlace.boss.floorNumber(in: monitor.officeRooms) }
            if let roomId = worker.roomId, monitor.officeRooms.contains(where: { $0.id == roomId }) {
                return BuildingPlace.project(roomId).floorNumber(in: monitor.officeRooms)
            }
            return BuildingPlace.lobby.floorNumber(in: monitor.officeRooms)
        })
        for member in monitor.tmuxTeam where member.state.lowercased() == "waiting" {
            if let roomId = LinkMonitor.studioRoomId(forCwd: monitor.tmuxPaneCwds[member.pane] ?? "", rooms: monitor.officeRooms) {
                floors.insert(BuildingPlace.project(roomId).floorNumber(in: monitor.officeRooms))
            }
        }
        return floors
    }

    public var body: some View {
        let rooms = monitor.officeRooms
        let bossFloorNum = BuildingPlace.boss.floorNumber(in: rooms)
        let meetingFloorNum = BuildingPlace.meeting.floorNumber(in: rooms)
        let totalFloors = 3 + rooms.count
        let selectedFloor = place.floorNumber(in: rooms)

        GeometryReader { geo in
            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 0) {
                    skyAndRoofStrip

                    // Building body with 2px ink outer frame
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            VStack(spacing: 0) {
                                floorBoss(floorNumber: bossFloorNum)
                                    .frame(minHeight: 78, maxHeight: .infinity)

                                inkDivider

                                floorMeetingServer(floorNumber: meetingFloorNum)
                                    .frame(minHeight: 78, maxHeight: .infinity)

                                inkDivider

                                floorTmuxStrip
                                    .frame(height: 36)

                                inkDivider

                                if rooms.count < 3 {
                                    addNewFloorStrip
                                    inkDivider
                                }

                                ForEach(Array(rooms.enumerated().reversed()), id: \.element.id) { idx, room in
                                    studioFloor(room: room, floorNumber: 2 + idx)
                                        .frame(minHeight: 78, maxHeight: .infinity)

                                    inkDivider
                                }

                                floorOne
                                    .frame(minHeight: 78, maxHeight: .infinity)
                            }
                            .isoBlock(isoOn, depth: 12)

                            Rectangle()
                                .fill(PixelTheme.border)
                                .frame(width: isoOn ? 0 : 2)

                            ElevatorShaftColumn(
                                floorCount: totalFloors,
                                selectedFloor: selectedFloor,
                                waitingFloors: waitingFloors,
                                hasAddStrip: rooms.count < 3,
                                reduceMotion: reduceMotion,
                                onTapElevator: { showElevatorPicker = true }
                            )
                            .isoBlock(isoOn, depth: 8, base: PixelTheme.roomRoof)
                            .frame(width: isoOn ? 30 : 22)
                        }

                        inkDivider

                        groundEntrance
                    }
                    .overlay(
                        Rectangle()
                            .strokeBorder(PixelTheme.border, lineWidth: 2)
                    )
                    .padding(.horizontal, 8)

                    streetStrip
                }
                .frame(minHeight: geo.size.height)
            }
            .overlay {
                if showElevatorPicker {
                    ElevatorFloorPicker(
                        options: elevatorOptions,
                        onSelect: { target in
                            place = target
                            showElevatorPicker = false
                        },
                        onClose: { showElevatorPicker = false }
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PixelTheme.worldSky)
        .onReceive(NotificationCenter.default.publisher(for: .aiLinkOpenElevatorPicker)) { _ in
            showElevatorPicker = true
        }
    }

    private var elevatorOptions: [ElevatorFloorOption] {
        let rooms = monitor.officeRooms
        let currentFloor = place.floorNumber(in: rooms)
        let bossFloor = BuildingPlace.boss.floorNumber(in: rooms)
        let meetingFloor = BuildingPlace.meeting.floorNumber(in: rooms)
        var options = [
            ElevatorFloorOption(floor: bossFloor, title: "BOSS", place: .boss, waiting: waitingFloors.contains(bossFloor), current: currentFloor == bossFloor),
            ElevatorFloorOption(floor: meetingFloor, title: "MEETING · SERVER", place: place == .server ? .server : .meeting, waiting: waitingFloors.contains(meetingFloor), current: currentFloor == meetingFloor)
        ]
        options += Array(rooms.enumerated().reversed()).map { idx, room in
            let floor = idx + 2
            return ElevatorFloorOption(floor: floor, title: room.name, place: .project(room.id), waiting: waitingFloors.contains(floor), current: currentFloor == floor)
        }
        let lobbyFloor = BuildingPlace.lobby.floorNumber(in: rooms)
        options.append(ElevatorFloorOption(floor: lobbyFloor, title: "LOBBY · HR", place: place == .hr ? .hr : .lobby, waiting: waitingFloors.contains(lobbyFloor), current: currentFloor == lobbyFloor))
        return options
    }

    @ViewBuilder private var inkDivider: some View {
        if isoOn {
            // floor slab edge between stacked iso floors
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

    // MARK: - Sky + Roof

    private var skyAndRoofStrip: some View {
        VStack(spacing: 0) {
            SkyCloudStrip(reduceMotion: reduceMotion)
                .frame(height: 36)

            // Roof cornice + antenna + lit AI LINK billboard sign
            ZStack(alignment: .bottom) {
                // Roof pediment
                HStack(spacing: 0) {
                    Spacer()
                }
                .frame(height: 38)
                .background(PixelTheme.roomRoof)
                .overlay(
                    Rectangle()
                        .strokeBorder(PixelTheme.border, lineWidth: 2)
                )
                .padding(.horizontal, 8)

                // Stepped roof cap, billboard supports & blinking antenna
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        // Lit rooftop pixel billboard: logo + "AI LINK"
                        RoofBillboardSign(isOnline: relayOnline, reduceMotion: reduceMotion)
                            .padding(.leading, 16)

                        Spacer(minLength: 4)

                        // Antenna mast + blinking LED
                        VStack(spacing: 0) {
                            RoofAntennaLed(isOnline: relayOnline, reduceMotion: reduceMotion)
                            Rectangle()
                                .fill(PixelTheme.border)
                                .frame(width: 2, height: 14)
                        }
                        .padding(.trailing, 20)
                    }
                    Rectangle()
                        .fill(PixelTheme.border)
                        .frame(height: 4)
                        .padding(.horizontal, 4)
                }
                .offset(y: -36)

                HStack(spacing: 6) {
                    DoorSignBadge(text: "ROOF")
                    Spacer()
                    HStack(spacing: 4) {
                        Rectangle()
                            .fill(relayOnline ? PixelTheme.mint : PixelTheme.textMuted)
                            .frame(width: 6, height: 6)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                        Text(relayOnline ? "LINK ON" : "LOCAL")
                            .font(PixelTheme.mono(8, weight: .bold))
                            .tracking(0.5)
                            .foregroundStyle(PixelTheme.textPrimary)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 7)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                place = .server
            }
        }
    }

    // MARK: - Top floor: BOSS OFFICE

    private func floorBoss(floorNumber: Int) -> some View {
        BuildingRoomCell(
            title: "\(floorNumber)F · BOSS",
            floorLabel: "\(floorNumber)F",
            wallColor: PixelTheme.lavender.opacity(0.55),
            isSelected: place == .boss,
            dots: monitor.bosses.map { (PixelBotKind(kindString: $0.cli).accentColor, $0.state == .waiting) },
            propKind: .boss,
            reduceMotion: reduceMotion,
            action: { place = .boss }
        )
    }

    // MARK: - Shared Floor: MEETING | SERVER

    private func floorMeetingServer(floorNumber: Int) -> some View {
        HStack(spacing: 0) {
            BuildingRoomCell(
                title: "\(floorNumber)F · MEETING",
                floorLabel: "\(floorNumber)F",
                wallColor: PixelTheme.roomMeeting,
                isSelected: place == .meeting,
                dots: meetingDots,
                propKind: .meeting,
                compact: true,
                reduceMotion: reduceMotion,
                action: { place = .meeting }
            )

            Rectangle()
                .fill(PixelTheme.border)
                .frame(width: 2)

            BuildingRoomCell(
                title: "\(floorNumber)F · SERVER",
                floorLabel: "\(floorNumber)F",
                wallColor: PixelTheme.roomServer,
                isSelected: place == .server,
                dots: serverAlert ? [(PixelTheme.crimson, true)] : [(PixelTheme.mint, false)],
                propKind: .server,
                compact: true,
                reduceMotion: reduceMotion,
                action: { place = .server }
            )
        }
    }

    // MARK: - Live TMUX Workspace Strip

    private var floorTmuxStrip: some View {
        let count = monitor.tmuxSessions.count
        let isSelected = place == .tmux
        return Button {
            place = .tmux
        } label: {
            HStack(spacing: 6) {
                Rectangle()
                    .fill(count > 0 ? PixelTheme.mint : PixelTheme.textMuted)
                    .frame(width: 6, height: 6)
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                Text("TMUX WORKSPACE")
                    .font(PixelTheme.mono(9, weight: .heavy))
                    .foregroundStyle(PixelTheme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text("\(count)")
                    .font(PixelTheme.mono(9, weight: .heavy))
                    .foregroundStyle(PixelTheme.textPrimary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(count > 0 ? PixelTheme.sky : PixelTheme.surface)
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(isSelected ? PixelTheme.sky.opacity(0.45) : PixelTheme.roomServer.opacity(0.75))
            .overlay(
                Rectangle()
                    .strokeBorder(isSelected ? PixelTheme.gold : Color.clear, lineWidth: isSelected ? 2 : 0)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open live interactive TMUX workspace")
    }

    // MARK: - Studio Floors (1 full-width floor per studio + dashed + NEW FLOOR strip)

    private var addNewFloorStrip: some View {
        AddFloorStrip {
            let existing = Set(monitor.officeRooms.map(\.name))
            let letter = ["A", "B", "C", "D"].first { !existing.contains("Studio \($0)") } ?? "D"
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            let created = monitor.addOfficeRoom(name: "Studio \(letter)", folder: home)
            monitor.selectedRoomId = created.id
            place = .project(created.id)
        }
    }

    private func studioFloor(room: OfficeRoom, floorNumber: Int) -> some View {
        let colors = PixelTheme.projectRoomColors
        let wall = colors.isEmpty ? PixelTheme.roomProject : colors[room.colorIndex % colors.count]
        let workers = monitor.workers(inRoom: room.id)
        let tmuxMembers = monitor.tmuxMembers(inRoom: room.id)
        let dots: [(Color, Bool)] = workers.map { w in
            (PixelBotKind(kindString: w.cli).accentColor, w.state == .waiting)
        } + tmuxMembers.map { m in
            (PixelBotKind(kindString: m.cli).accentColor, m.state.lowercased() == "waiting")
        }

        return BuildingRoomCell(
            title: "\(floorNumber)F · \(String(room.name.prefix(14)))",
            floorLabel: "\(floorNumber)F",
            wallColor: wall,
            isSelected: place == .project(room.id),
            dots: dots,
            propKind: .project,
            reduceMotion: reduceMotion,
            action: {
                monitor.selectedRoomId = room.id
                place = .project(room.id)
            }
        )
    }

    // MARK: - Floor 1: LOBBY | HR

    private var floorOne: some View {
        HStack(spacing: 0) {
            BuildingRoomCell(
                title: "1F · LOBBY",
                floorLabel: "1F",
                wallColor: PixelTheme.roomLobby,
                isSelected: place == .lobby,
                dots: lobbyDots,
                propKind: .lobby,
                compact: true,
                reduceMotion: reduceMotion,
                action: { place = .lobby }
            )

            Rectangle()
                .fill(PixelTheme.border)
                .frame(width: 2)

            BuildingRoomCell(
                title: "1F · HR",
                floorLabel: "1F",
                wallColor: PixelTheme.roomHR,
                isSelected: place == .hr,
                dots: hrDots,
                propKind: .hr,
                compact: true,
                reduceMotion: reduceMotion,
                action: { place = .hr }
            )
        }
    }

    // MARK: - Ground Entrance + Street

    private var groundEntrance: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let spacing = round(max(4, min(14, w * 0.04)))
            let doorW = round(max(12, min(22, w * 0.075)))

            ZStack(alignment: .bottom) {
                PixelTheme.bg

                HStack(alignment: .bottom, spacing: spacing) {
                    PixelBuildingShrub()

                    // Striped awning + logo above glass entrance doors
                    VStack(spacing: 0) {
                        EntranceAwningSign(compact: w < 205)

                        HStack(spacing: 2) {
                            Rectangle()
                                .fill(PixelTheme.glass)
                                .frame(width: doorW, height: 22)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                                .overlay(alignment: .trailing) {
                                    Rectangle()
                                        .fill(PixelTheme.border)
                                        .frame(width: 2, height: 5)
                                        .padding(.trailing, 3)
                                }
                            Rectangle()
                                .fill(PixelTheme.glass)
                                .frame(width: doorW, height: 22)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                                .overlay(alignment: .leading) {
                                    Rectangle()
                                        .fill(PixelTheme.border)
                                        .frame(width: 2, height: 5)
                                        .padding(.leading, 3)
                                }
                        }
                    }

                    PixelBuildingShrub()
                }
                .padding(.horizontal, 6)
            }
        }
        .frame(height: 48)
        .contentShape(Rectangle())
        .onTapGesture {
            place = .lobby
        }
    }

    private var streetStrip: some View {
        VStack(spacing: 0) {
            // Sidewalk curb
            Rectangle()
                .fill(PixelTheme.bg)
                .frame(height: 6)
                .overlay(alignment: .top) {
                    Rectangle().fill(PixelTheme.border).frame(height: 2)
                }
                .overlay(alignment: .bottom) {
                    Rectangle().fill(PixelTheme.border).frame(height: 1)
                }

            // Road with proportional dashed center stripe
            Canvas { ctx, size in
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(PixelTheme.street))
                let dashW: CGFloat = 16
                let step: CGFloat = 28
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
            .frame(height: 16)
        }
    }
}

// MARK: - Sky Clouds & Antenna LED

private struct SkyCloudStrip: View {
    let reduceMotion: Bool

    var body: some View {
        if reduceMotion {
            Canvas { ctx, size in
                drawSky(in: &ctx, size: size, time: 0)
            }
        } else {
            LiveTimeline(by: 0.14) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                Canvas { ctx, size in
                    drawSky(in: &ctx, size: size, time: t)
                }
            }
        }
    }

    private func drawSky(in ctx: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        // Tiny pixel sun in upper right
        let sunX = round(size.width - 26)
        ctx.fill(Path(CGRect(x: sunX, y: 6, width: 14, height: 14)), with: .color(PixelTheme.gold))
        ctx.stroke(Path(CGRect(x: sunX, y: 6, width: 14, height: 14)), with: .color(PixelTheme.border), lineWidth: 1)

        // Two drifting pixel clouds
        let span = size.width + 60
        let c1x = round(((time * 7).truncatingRemainder(dividingBy: span)) - 30)
        let c2x = round(((time * 4.5 + size.width * 0.5).truncatingRemainder(dividingBy: span)) - 30)
        drawCloud(in: &ctx, x: c1x, y: 10)
        drawCloud(in: &ctx, x: c2x, y: 19)
    }

    private func drawCloud(in ctx: inout GraphicsContext, x: CGFloat, y: CGFloat) {
        let base = CGRect(x: x, y: y + 4, width: 28, height: 8)
        let top = CGRect(x: x + 6, y: y, width: 14, height: 6)
        ctx.fill(Path(base), with: .color(PixelTheme.cloud))
        ctx.fill(Path(top), with: .color(PixelTheme.cloud))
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
            .fill(isOnline ? (lit ? PixelTheme.mint : PixelTheme.plant) : PixelTheme.textMuted)
            .frame(width: 6, height: 6)
            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
    }
}

private struct PixelLinkLogoMark: View {
    var pixelSize: CGFloat = 1.5

    // 8x8 pixel robot-link emblem
    private static let rows: [String] = [
        "..OOOO..",
        ".OGGGGO.",
        "OOGBBGOO",
        "OGGGGGGO",
        ".OOOOOO.",
        ".OSSSSO.",
        "OOS..SOO",
        ".OOOOOO."
    ]

    var body: some View {
        Canvas { ctx, _ in
            for (r, row) in Self.rows.enumerated() {
                for (c, ch) in row.enumerated() {
                    let color: Color? = {
                        switch ch {
                        case "O": return PixelTheme.border
                        case "G": return PixelTheme.gold
                        case "B": return PixelTheme.surface
                        case "S": return PixelTheme.sky
                        default: return nil
                        }
                    }()
                    guard let color else { continue }
                    ctx.fill(
                        Path(CGRect(
                            x: CGFloat(c) * pixelSize,
                            y: CGFloat(r) * pixelSize,
                            width: pixelSize,
                            height: pixelSize
                        )),
                        with: .color(color)
                    )
                }
            }
        }
        .frame(width: 8 * pixelSize, height: 8 * pixelSize)
        .accessibilityHidden(true)
    }
}

private struct RoofBillboardSign: View {
    let isOnline: Bool
    let reduceMotion: Bool

    var body: some View {
        if reduceMotion || !isOnline {
            billboard(litPhase: isOnline ? 0 : -1)
        } else {
            LiveTimeline(by: 0.7) { ctx in
                let phase = Int(ctx.date.timeIntervalSinceReferenceDate / 0.7) % 2
                billboard(litPhase: phase)
            }
        }
    }

    private func billboard(litPhase: Int) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                PixelLinkLogoMark(pixelSize: 1.5)
                Text("LINKOFFICE")
                    .font(PixelTheme.mono(9, weight: .heavy))
                    .tracking(0.8)
                    .foregroundStyle(PixelTheme.gold)
                    .lineLimit(1)
                Rectangle()
                    .fill(litPhase == 0 ? PixelTheme.mint : (litPhase == 1 ? PixelTheme.gold : PixelTheme.textMuted))
                    .frame(width: 4, height: 4)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(PixelTheme.border)
            .overlay(
                Rectangle()
                    .strokeBorder(litPhase >= 0 ? PixelTheme.gold : PixelTheme.textMuted, lineWidth: 1.5)
            )

            HStack(spacing: 24) {
                Rectangle().fill(PixelTheme.border).frame(width: 2, height: 4)
                Rectangle().fill(PixelTheme.border).frame(width: 2, height: 4)
            }
        }
    }
}

private struct EntranceAwningSign: View {
    let compact: Bool

    var body: some View {
        VStack(spacing: 0) {
            // Striped awning canopy
            Canvas { ctx, size in
                let stripeW: CGFloat = 8
                var x: CGFloat = 0
                var idx = 0
                while x < size.width {
                    let w = min(stripeW, size.width - x)
                    let color = (idx % 2 == 0) ? PixelTheme.coral : PixelTheme.surface
                    ctx.fill(Path(CGRect(x: x, y: 0, width: w, height: size.height)), with: .color(color))
                    x += stripeW
                    idx += 1
                }
            }
            .frame(height: 6)
            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))

            // Signboard below awning with logo + AI LINK HQ
            HStack(spacing: 4) {
                PixelLinkLogoMark(pixelSize: 1.25)
                Text("LINKOFFICE")
                    .font(PixelTheme.mono(compact ? 8 : 9, weight: .heavy))
                    .tracking(0.5)
                    .foregroundStyle(PixelTheme.textPrimary)
                    .lineLimit(1)
            }
            .padding(.horizontal, compact ? 5 : 7)
            .padding(.vertical, 2)
            .background(PixelTheme.roomHR)
            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
        }
    }
}

private struct ElevatorShaftColumn: View {
    let floorCount: Int
    let selectedFloor: Int
    let waitingFloors: Set<Int>
    let hasAddStrip: Bool
    let reduceMotion: Bool
    let onTapElevator: () -> Void

    @State private var rideFromFloor: Double = 1
    @State private var rideToFloor: Double = 1
    @State private var rideStartTime: TimeInterval = 0
    @State private var rideDuration: TimeInterval = 0
    @State private var isRiding: Bool = false
    @State private var didInitFloor: Bool = false
    @State private var rideTask: Task<Void, Never>? = nil

    var body: some View {
        Group {
            if isRiding && !reduceMotion {
                TimelineView(.animation) { ctx in
                    let now = ctx.date.timeIntervalSinceReferenceDate
                    let carFloor = interpolatedFloor(at: now)
                    shaftCanvas(carFloor: carFloor, time: now)
                }
            } else if !reduceMotion && !waitingFloors.isEmpty {
                LiveTimeline(by: 0.45) { ctx in
                    shaftCanvas(carFloor: Double(clampedFloor(selectedFloor)), time: ctx.date.timeIntervalSinceReferenceDate)
                }
            } else {
                shaftCanvas(carFloor: Double(clampedFloor(selectedFloor)), time: 0)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onTapElevator)
        .onAppear {
            if !didInitFloor {
                didInitFloor = true
                let f = Double(clampedFloor(selectedFloor))
                rideFromFloor = f
                rideToFloor = f
                rideDuration = 0
                isRiding = false
            }
        }
        .onChange(of: selectedFloor) { _, nextFloor in
            startRide(to: nextFloor)
        }
        .onChange(of: floorCount) { _, _ in
            let f = Double(clampedFloor(selectedFloor))
            if !isRiding {
                rideFromFloor = f
                rideToFloor = f
            }
        }
        .onDisappear {
            rideTask?.cancel()
            rideTask = nil
        }
    }

    private func clampedFloor(_ floor: Int) -> Int {
        min(max(1, floor), max(2, floorCount))
    }

    private func interpolatedFloor(at now: TimeInterval) -> Double {
        guard rideDuration > 0 else { return rideToFloor }
        let raw = min(1.0, max(0.0, (now - rideStartTime) / rideDuration))
        let eased = raw < 0.5
            ? 4.0 * raw * raw * raw
            : 1.0 - pow(-2.0 * raw + 2.0, 3.0) / 2.0
        return rideFromFloor + (rideToFloor - rideFromFloor) * eased
    }

    private func startRide(to nextFloor: Int) {
        let target = Double(clampedFloor(nextFloor))
        let now = Date().timeIntervalSinceReferenceDate
        let current = isRiding ? interpolatedFloor(at: now) : rideToFloor

        rideTask?.cancel()
        rideTask = nil

        if reduceMotion || abs(target - current) < 0.01 {
            rideFromFloor = target
            rideToFloor = target
            rideDuration = 0
            isRiding = false
            return
        }

        let distance = abs(target - current)
        let duration = max(0.25, distance * 0.25)
        rideFromFloor = current
        rideToFloor = target
        rideStartTime = now
        rideDuration = duration
        isRiding = true

        rideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(duration + 0.04))
            guard !Task.isCancelled else { return }
            rideFromFloor = target
            rideToFloor = target
            rideDuration = 0
            isRiding = false
        }
    }

    private func shaftCanvas(carFloor: Double, time t: TimeInterval) -> some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            let count = max(2, floorCount)

            // Shaft backdrop + vertical guide rails
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(PixelTheme.adaptive(light: 0xE6DCC7, dark: 0x1E1830)))
            ctx.fill(Path(CGRect(x: 4, y: 0, width: 1.5, height: h)), with: .color(PixelTheme.border.opacity(0.3)))
            ctx.fill(Path(CGRect(x: w - 5.5, y: 0, width: 1.5, height: h)), with: .color(PixelTheme.border.opacity(0.3)))

            // Floor slot center Y (index 0 = top floor, count - 1 = 1F)
            let stripH: CGFloat = hasAddStrip ? 30 : 0
            let floorH = max(36, (h - stripH) / CGFloat(count))
            func centerY(forTopIndex idx: Int) -> CGFloat {
                let extra: CGFloat = (hasAddStrip && idx >= 2) ? stripH : 0
                return CGFloat(idx) * floorH + extra + floorH * 0.5
            }

            // Map continuous floor number (1..count) to exact Y along the shaft
            let clamped = min(Double(count), max(1.0, carFloor))
            let topIndexFloat = Double(count) - clamped
            let lowIdx = min(count - 1, max(0, Int(floor(topIndexFloat))))
            let highIdx = min(count - 1, max(0, Int(ceil(topIndexFloat))))
            let frac = CGFloat(topIndexFloat - Double(lowIdx))
            let carCenterY = centerY(forTopIndex: lowIdx) * (1 - frac) + centerY(forTopIndex: highIdx) * frac

            for idx in 0..<count {
                let floorNum = count - idx
                let extra: CGFloat = (hasAddStrip && idx >= 2) ? stripH : 0
                let slotTop = CGFloat(idx) * floorH + extra
                let slotMid = slotTop + floorH * 0.5
                let isPassing = abs(clamped - Double(floorNum)) < 0.45

                if idx > 0 {
                    ctx.fill(Path(CGRect(x: 0, y: slotTop, width: w, height: 1)), with: .color(PixelTheme.border.opacity(0.25)))
                }

                // Small landing door & floor indicator lamp (blinks as elevator passes)
                let doorRect = CGRect(x: 3, y: slotMid - 4, width: w - 6, height: 10)
                ctx.fill(Path(doorRect), with: .color(PixelTheme.street.opacity(0.25)))
                ctx.stroke(Path(doorRect), with: .color(PixelTheme.border.opacity(0.4)), lineWidth: 1)

                let blinkOn = !isRiding || (Int(t * 14) % 2 == 0)
                let alertBlinkOn = Int(t * 2) % 2 == 0
                let lampColor: Color
                if waitingFloors.contains(floorNum) {
                    lampColor = reduceMotion || alertBlinkOn ? PixelTheme.crimson : PixelTheme.crimson.opacity(0.18)
                } else if isPassing {
                    lampColor = isRiding ? (blinkOn ? PixelTheme.mint : PixelTheme.gold) : PixelTheme.gold
                } else {
                    lampColor = PixelTheme.textMuted.opacity(0.45)
                }
                let lampRect = CGRect(x: round(w * 0.5 - 2.5), y: slotMid - 9, width: 5, height: 3)
                ctx.fill(Path(lampRect), with: .color(lampColor))
                ctx.stroke(Path(lampRect), with: .color(PixelTheme.border), lineWidth: 0.75)
            }

            // Hoist cable above the elevator car
            let carH: CGFloat = 18
            let carW: CGFloat = max(12, w - 6)
            let carX = round((w - carW) * 0.5)
            let carY = round(min(max(2, carCenterY - carH * 0.5), max(2, h - carH - 2)))
            ctx.fill(Path(CGRect(x: round(w * 0.5 - 0.75), y: 0, width: 1.5, height: carY)), with: .color(PixelTheme.border))

            // Pixel elevator car
            let carRect = CGRect(x: carX, y: carY, width: carW, height: carH)
            ctx.fill(Path(carRect), with: .color(PixelTheme.gold))
            ctx.fill(Path(CGRect(x: carX + 2, y: carY + 3, width: carW - 4, height: 7)), with: .color(PixelTheme.glass))
            ctx.fill(Path(CGRect(x: round(carRect.midX - 2), y: carY + 6, width: 4, height: 4)), with: .color(PixelTheme.coral))
            ctx.stroke(Path(carRect), with: .color(PixelTheme.border), lineWidth: 1.5)
        }
    }
}

private struct ElevatorFloorPicker: View {
    let options: [ElevatorFloorOption]
    let onSelect: (BuildingPlace) -> Void
    let onClose: () -> Void
    @FocusState private var hasFocus: Bool

    var body: some View {
        ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: onClose)

            VStack(spacing: 0) {
                HStack {
                    Text("ELEVATOR")
                        .font(PixelTheme.mono(12, weight: .heavy))
                        .tracking(1)
                        .foregroundStyle(PixelTheme.textPrimary)
                    Spacer()
                    Button(action: onClose) {
                        Text("×")
                            .font(PixelTheme.mono(16, weight: .heavy))
                            .foregroundStyle(PixelTheme.textPrimary)
                            .frame(width: 24, height: 22)
                            .background(PixelTheme.roomHR)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.bottom, 7)

                Rectangle().fill(PixelTheme.border).frame(height: 2)

                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(options) { option in
                            Button {
                                onSelect(option.place)
                            } label: {
                                HStack(spacing: 8) {
                                    Text("\(option.floor)F")
                                        .font(PixelTheme.mono(10, weight: .heavy))
                                        .foregroundStyle(PixelTheme.textPrimary)
                                        .frame(width: 30, alignment: .leading)
                                    Text(option.title.uppercased())
                                        .font(PixelTheme.mono(10, weight: .bold))
                                        .foregroundStyle(PixelTheme.textPrimary)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.65)
                                    Spacer(minLength: 2)
                                    Circle()
                                        .fill(option.waiting ? PixelTheme.crimson : PixelTheme.textMuted.opacity(0.25))
                                        .frame(width: 7, height: 7)
                                    if option.current {
                                        Text("HERE")
                                            .font(PixelTheme.mono(7, weight: .heavy))
                                            .foregroundStyle(PixelTheme.textPrimary)
                                    }
                                }
                                .padding(.horizontal, 7)
                                .frame(maxWidth: .infinity, minHeight: 30)
                                .background(option.current ? PixelTheme.gold : PixelTheme.surface)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: option.current ? 2 : 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .frame(maxHeight: 360)
            }
            .padding(9)
            .frame(width: 260)
            .background(PixelTheme.bg)
            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
            .background(Rectangle().fill(PixelTheme.shadow).offset(x: 4, y: 4))
            .focusable()
            .focused($hasFocus)
            .onKeyPress(.escape) {
                onClose()
                return .handled
            }
            .onAppear { hasFocus = true }
        }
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

// MARK: - Room Cells

private enum RoomPropKind {
    case meeting, server, project, lobby, hr, boss
}

private struct DoorSignBadge: View {
    let text: String
    var compact: Bool = false

    var body: some View {
        Text(text.uppercased())
            .font(PixelTheme.mono(compact ? 8 : 9, weight: .bold))
            .tracking(0.5)
            .foregroundStyle(PixelTheme.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(compact ? 0.5 : 0.75)
            .padding(.horizontal, compact ? 3 : 5)
            .padding(.vertical, 2)
            .background(PixelTheme.surface)
            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
    }
}

private struct BuildingRoomCell: View {
    let title: String
    let floorLabel: String
    let wallColor: Color
    let isSelected: Bool
    let dots: [(Color, Bool)]
    let propKind: RoomPropKind
    var compact: Bool = false
    var reduceMotion: Bool = false
    let action: () -> Void

    @State private var isHovered = false
    @AppStorage(ViewStyle.key) private var viewStyle: String = ViewStyle.iso

    private var hasWaiting: Bool {
        dots.contains(where: { $0.1 })
    }

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topLeading) {
                // Wall background with subtle vertical stripe texture + ceiling light strip
                IsoOrFlatFill(color: wallColor)
                Canvas { ctx, size in
                    var sx: CGFloat = 0
                    while sx < size.width {
                        ctx.fill(Path(CGRect(x: sx, y: 0, width: 4, height: size.height)), with: .color(PixelTheme.surface.opacity(0.14)))
                        sx += 12
                    }
                    // Ceiling strip + glowing lights
                    ctx.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: 3)), with: .color(PixelTheme.border.opacity(0.2)))
                    let lightCount = size.width > 140 ? 2 : 1
                    for i in 0..<lightCount {
                        let lx = size.width * (lightCount == 2 ? (i == 0 ? 0.30 : 0.72) : 0.55)
                        let lamp = CGRect(x: round(lx - 8), y: 2, width: 16, height: 3)
                        ctx.fill(Path(lamp), with: .color(PixelTheme.roomHR))
                        ctx.stroke(Path(lamp), with: .color(PixelTheme.border), lineWidth: 1)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 3) {
                        DoorSignBadge(text: title, compact: compact)
                            .layoutPriority(1)

                        Spacer(minLength: 0)
                        if hasWaiting {
                            Text("!")
                                .font(PixelTheme.mono(9, weight: .heavy))
                                .foregroundStyle(PixelTheme.surface)
                                .frame(width: 12, height: 13)
                                .background(PixelTheme.crimson)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                        }
                    }

                    Spacer(minLength: 2)

                    // Mini room scene on floor line (animated for studios/server when motion enabled)
                    HStack(spacing: 4) {
                        if !reduceMotion && (propKind == .project || propKind == .server) {
                            LiveTimeline(by: 0.14) { ctx in
                                let t = ctx.date.timeIntervalSinceReferenceDate
                                Canvas { canvasCtx, size in
                                    drawProps(in: &canvasCtx, size: size, time: t)
                                }
                            }
                        } else {
                            Canvas { canvasCtx, size in
                                drawProps(in: &canvasCtx, size: size, time: 0)
                            }
                        }
                        if propKind == .boss {
                            MascotSpriteView(pixelSize: 1.25, animate: false)
                        }
                    }
                    .frame(height: 26)

                    // Occupant dots
                    if !dots.isEmpty {
                        HStack(spacing: 3) {
                            ForEach(0..<min(dots.count, compact ? 4 : 7), id: \.self) { i in
                                Rectangle()
                                    .fill(dots[i].0)
                                    .frame(width: 6, height: 6)
                                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                            }
                            if dots.count > (compact ? 4 : 7) {
                                Text("+\(dots.count - (compact ? 4 : 7))")
                                    .font(PixelTheme.mono(8, weight: .bold))
                                    .foregroundStyle(PixelTheme.textPrimary)
                            }
                        }
                    } else {
                        Spacer().frame(height: 6)
                    }
                }
                .padding(6)

                // Striped wood floor baseboard strip
                VStack {
                    Spacer()
                    Canvas { ctx, size in
                        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(PixelTheme.wood))
                        var px: CGFloat = 0
                        while px < size.width {
                            ctx.fill(Path(CGRect(x: px, y: 1, width: 1.5, height: size.height - 1)), with: .color(PixelTheme.woodDark.opacity(0.65)))
                            px += 18
                        }
                        ctx.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: 1)), with: .color(PixelTheme.border))
                    }
                    .frame(height: 6)
                }

                // Selected 3pt ink outline + "you are here" pixel arrow
                if isSelected {
                    Rectangle()
                        .strokeBorder(PixelTheme.border, lineWidth: 3)
                    YouAreHereArrow()
                        .padding(.trailing, 5)
                        .padding(.bottom, 8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .offset(y: (isHovered && !isSelected) ? -1 : 0)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }

    private func drawProps(in ctx: inout GraphicsContext, size: CGSize, time t: TimeInterval) {
        let floorY = round(size.height)
        let w = round(size.width)
        switch propKind {
        case .meeting:
            // Whiteboard + wall window
            let wbW = round(max(16, w * 0.24))
            let wb = CGRect(x: 4, y: 2, width: wbW, height: 10)
            ctx.fill(Path(wb), with: .color(PixelTheme.surface))
            ctx.fill(Path(CGRect(x: 6, y: 5, width: max(4, wbW - 6), height: 1.5)), with: .color(PixelTheme.sky))
            ctx.fill(Path(CGRect(x: 6, y: 8, width: max(4, wbW - 8), height: 1.5)), with: .color(PixelTheme.coral))
            ctx.stroke(Path(wb), with: .color(PixelTheme.border), lineWidth: 1)

            // Chairs around meeting table
            let tblW = round(max(22, w * 0.36))
            let tblX = round(w * 0.58 - tblW * 0.5)
            let tbl = CGRect(x: tblX, y: floorY - 8, width: tblW, height: 8)
            ctx.fill(Path(CGRect(x: tblX - 5, y: floorY - 6, width: 4, height: 6)), with: .color(PixelTheme.sky))
            ctx.stroke(Path(CGRect(x: tblX - 5, y: floorY - 6, width: 4, height: 6)), with: .color(PixelTheme.border), lineWidth: 1)
            ctx.fill(Path(CGRect(x: tblX + tblW + 1, y: floorY - 6, width: 4, height: 6)), with: .color(PixelTheme.sky))
            ctx.stroke(Path(CGRect(x: tblX + tblW + 1, y: floorY - 6, width: 4, height: 6)), with: .color(PixelTheme.border), lineWidth: 1)
            ctx.fill(Path(CGRect(x: round(tbl.midX - 6), y: floorY - 12, width: 4, height: 4)), with: .color(PixelTheme.roomHR))
            ctx.fill(Path(CGRect(x: round(tbl.midX + 2), y: floorY - 12, width: 4, height: 4)), with: .color(PixelTheme.roomHR))
            ctx.fill(Path(tbl), with: .color(PixelTheme.woodDark))
            ctx.stroke(Path(tbl), with: .color(PixelTheme.border), lineWidth: 1)

        case .server:
            let rackCount = w > 110 ? 4 : 3
            let rackW = round(max(10, min(15, (w - 16) / CGFloat(rackCount) - 3)))
            let gap = round(max(3, (w - CGFloat(rackCount) * rackW - 10) / CGFloat(max(1, rackCount - 1))))
            for idx in 0..<rackCount {
                let rx = 5 + CGFloat(idx) * (rackW + gap)
                // Connecting cables between racks
                if idx + 1 < rackCount {
                    let nextX = 5 + CGFloat(idx + 1) * (rackW + gap)
                    var cable = Path()
                    cable.move(to: CGPoint(x: rx + rackW, y: floorY - 5))
                    cable.addLine(to: CGPoint(x: round((rx + rackW + nextX) * 0.5), y: floorY - 2))
                    cable.addLine(to: CGPoint(x: nextX, y: floorY - 5))
                    ctx.stroke(cable, with: .color(idx % 2 == 0 ? PixelTheme.sky : PixelTheme.coral), lineWidth: 1.5)
                }
                let rack = CGRect(x: rx, y: 3, width: rackW, height: floorY - 3)
                ctx.fill(Path(rack), with: .color(Color(hex: 0x3D3554)))
                ctx.stroke(Path(rack), with: .color(PixelTheme.border), lineWidth: 1)
                let blink = !reduceMotion && (Int(t * 4) + idx) % 2 == 0
                ctx.fill(Path(CGRect(x: rx + 2, y: 6, width: 3, height: 2)), with: .color(blink ? PixelTheme.mint : PixelTheme.gold))
                ctx.fill(Path(CGRect(x: rx + 6, y: 6, width: 3, height: 2)), with: .color(blink ? PixelTheme.sky : PixelTheme.crimson))
                ctx.fill(Path(CGRect(x: rx + 2, y: 11, width: max(3, rackW - 4), height: 2)), with: .color(PixelTheme.mint.opacity(0.85)))
                ctx.fill(Path(CGRect(x: rx + 2, y: 15, width: max(3, rackW - 4), height: 2)), with: .color(PixelTheme.gold.opacity(0.75)))
            }

        case .project:
            // Wall windows along back wall
            let winCount = w > 165 ? 2 : 1
            for wi in 0..<winCount {
                let wx = winCount == 2 ? (wi == 0 ? round(w * 0.25) : round(w * 0.65)) : round(w * 0.55)
                let win = CGRect(x: wx, y: 1, width: 18, height: 10)
                ctx.fill(Path(win), with: .color(PixelTheme.worldSky))
                ctx.fill(Path(CGRect(x: win.midX - 0.5, y: win.minY, width: 1, height: win.height)), with: .color(PixelTheme.surface))
                ctx.stroke(Path(win), with: .color(PixelTheme.border), lineWidth: 1)
            }

            let plantReserve: CGFloat = w > 110 ? 22 : 4
            let usableW = max(24, w - plantReserve - 6)
            let deskCount = w > 175 ? 3 : (w > 105 ? 2 : 1)
            let deskW = round(max(18, min(32, (usableW - CGFloat(deskCount - 1) * 10) / CGFloat(deskCount))))
            let gap = deskCount > 1 ? round(max(8, (usableW - CGFloat(deskCount) * deskW) / CGFloat(deskCount))) : 0

            for idx in 0..<deskCount {
                let dx = 6 + CGFloat(idx) * (deskW + gap)
                // Chair behind desk
                let chair = CGRect(x: round(dx + deskW * 0.5 - 4), y: floorY - 11, width: 8, height: 5)
                ctx.fill(Path(chair), with: .color(PixelTheme.woodDark))
                ctx.stroke(Path(chair), with: .color(PixelTheme.border), lineWidth: 1)

                // Desk + monitor
                let desk = CGRect(x: dx, y: floorY - 8, width: deskW, height: 8)
                ctx.fill(Path(desk), with: .color(PixelTheme.wood))
                ctx.stroke(Path(desk), with: .color(PixelTheme.border), lineWidth: 1)
                let monW = round(max(8, min(14, deskW * 0.45)))
                let mon = CGRect(x: round(dx + (deskW - monW) * 0.5), y: floorY - 16, width: monW, height: 8)
                let screenColor: Color = idx < dots.count ? dots[idx].0 : PixelTheme.glass
                ctx.fill(Path(mon), with: .color(screenColor))
                ctx.stroke(Path(mon), with: .color(PixelTheme.border), lineWidth: 1)

                // Tiny worker sprite that idle-bobs and occasionally shifts x
                if idx < dots.count {
                    let phase = Int(t * 2.2) + idx * 3
                    let bobY: CGFloat = (!reduceMotion && phase % 2 == 0) ? -1 : 0
                    let shiftX: CGFloat = (!reduceMotion && (phase / 5) % 3 == 1) ? 3 : 0
                    let wx = round(dx + deskW + 2 + shiftX)
                    let wy = floorY - 10 + bobY
                    let body = CGRect(x: wx, y: wy, width: 6, height: 9)
                    ctx.fill(Path(body), with: .color(dots[idx].0))
                    ctx.stroke(Path(body), with: .color(PixelTheme.border), lineWidth: 1)
                    ctx.fill(Path(CGRect(x: wx + 1, y: wy + 2, width: 1.5, height: 1.5)), with: .color(PixelTheme.border))
                    ctx.fill(Path(CGRect(x: wx + 3.5, y: wy + 2, width: 1.5, height: 1.5)), with: .color(PixelTheme.border))
                }
            }
            if w > 80 {
                let px = round(w - 14)
                ctx.fill(Path(CGRect(x: px, y: floorY - 13, width: 8, height: 7)), with: .color(PixelTheme.plant))
                ctx.stroke(Path(CGRect(x: px, y: floorY - 13, width: 8, height: 7)), with: .color(PixelTheme.border), lineWidth: 1)
                ctx.fill(Path(CGRect(x: px + 1, y: floorY - 6, width: 6, height: 6)), with: .color(PixelTheme.coral))
                ctx.stroke(Path(CGRect(x: px + 1, y: floorY - 6, width: 6, height: 6)), with: .color(PixelTheme.border), lineWidth: 1)
            }

        case .boss:
            // Sunny window on back wall + framed picture
            let win = CGRect(x: round(w * 0.5 - 12), y: 1, width: 24, height: 11)
            ctx.fill(Path(win), with: .color(PixelTheme.worldSky))
            ctx.fill(Path(CGRect(x: win.minX + 2, y: win.minY + 2, width: 4, height: 4)), with: .color(PixelTheme.gold))
            ctx.stroke(Path(win), with: .color(PixelTheme.border), lineWidth: 1)

            // Executive rug + desk
            let rug = CGRect(x: 4, y: floorY - 3, width: max(0, w - 8), height: 3)
            ctx.fill(Path(rug), with: .color(PixelTheme.roomServer))
            ctx.stroke(Path(rug), with: .color(PixelTheme.border), lineWidth: 0.75)

            let deskW = round(max(30, min(68, w * 0.45)))
            let desk = CGRect(x: round((w - deskW) * 0.5), y: floorY - 10, width: deskW, height: 9)
            ctx.fill(Path(desk), with: .color(PixelTheme.gold))
            ctx.stroke(Path(desk), with: .color(PixelTheme.border), lineWidth: 1)
            ctx.fill(Path(CGRect(x: 6, y: 3, width: 10, height: 8)), with: .color(PixelTheme.gold))
            ctx.stroke(Path(CGRect(x: 6, y: 3, width: 10, height: 8)), with: .color(PixelTheme.border), lineWidth: 1)

        case .lobby:
            // Receptionist AI assistant behind the desk + reception desk + sofa + plant
            let deskW = round(max(20, min(36, w * 0.34)))
            let botX = round(4 + deskW * 0.5 - 3)
            let bot = CGRect(x: botX, y: floorY - 17, width: 6, height: 8)
            ctx.fill(Path(bot), with: .color(PixelTheme.gold))
            ctx.stroke(Path(bot), with: .color(PixelTheme.border), lineWidth: 1)
            ctx.fill(Path(CGRect(x: botX + 1, y: floorY - 15, width: 1.5, height: 1.5)), with: .color(PixelTheme.border))
            ctx.fill(Path(CGRect(x: botX + 3.5, y: floorY - 15, width: 1.5, height: 1.5)), with: .color(PixelTheme.border))

            let desk = CGRect(x: 4, y: floorY - 9, width: deskW, height: 9)
            ctx.fill(Path(desk), with: .color(PixelTheme.wood))
            ctx.stroke(Path(desk), with: .color(PixelTheme.border), lineWidth: 1)
            ctx.fill(Path(CGRect(x: 8, y: floorY - 14, width: 8, height: 5)), with: .color(PixelTheme.glass))
            ctx.stroke(Path(CGRect(x: 8, y: floorY - 14, width: 8, height: 5)), with: .color(PixelTheme.border), lineWidth: 1)

            // Lobby sofa + waiting worker
            let sofaX = round(desk.maxX + 6)
            if sofaX + 18 < w - 14 {
                if !dots.isEmpty {
                    let wx = round(sofaX + 6)
                    let wy = floorY - 14
                    ctx.fill(Path(CGRect(x: wx, y: wy, width: 6, height: 7)), with: .color(dots[0].0))
                    ctx.stroke(Path(CGRect(x: wx, y: wy, width: 6, height: 7)), with: .color(PixelTheme.border), lineWidth: 1)
                }
                let sofa = CGRect(x: sofaX, y: floorY - 7, width: 18, height: 7)
                ctx.fill(Path(sofa), with: .color(PixelTheme.coral))
                ctx.stroke(Path(sofa), with: .color(PixelTheme.border), lineWidth: 1)
            }

            let px = round(w - 14)
            ctx.fill(Path(CGRect(x: px, y: floorY - 14, width: 9, height: 8)), with: .color(PixelTheme.plant))
            ctx.stroke(Path(CGRect(x: px, y: floorY - 14, width: 9, height: 8)), with: .color(PixelTheme.border), lineWidth: 1)
            ctx.fill(Path(CGRect(x: px + 1, y: floorY - 6, width: 7, height: 6)), with: .color(PixelTheme.woodDark))

        case .hr:
            // Filing cabinet + desk + pinboard
            let cab = CGRect(x: 5, y: floorY - 15, width: 12, height: 15)
            ctx.fill(Path(cab), with: .color(PixelTheme.surface))
            ctx.stroke(Path(cab), with: .color(PixelTheme.border), lineWidth: 1)
            ctx.fill(Path(CGRect(x: 7, y: floorY - 11, width: 8, height: 1)), with: .color(PixelTheme.border))
            ctx.fill(Path(CGRect(x: 7, y: floorY - 6, width: 8, height: 1)), with: .color(PixelTheme.border))

            // HR desk
            let deskX = round(max(21, w * 0.30))
            let deskW = round(max(18, min(30, w * 0.34)))
            let desk = CGRect(x: deskX, y: floorY - 8, width: deskW, height: 8)
            ctx.fill(Path(desk), with: .color(PixelTheme.wood))
            ctx.stroke(Path(desk), with: .color(PixelTheme.border), lineWidth: 1)

            // Corkboard
            let board = CGRect(x: deskX + 2, y: 2, width: min(22, deskW), height: 9)
            ctx.fill(Path(board), with: .color(PixelTheme.surface))
            ctx.stroke(Path(board), with: .color(PixelTheme.border), lineWidth: 1)
            ctx.fill(Path(CGRect(x: board.minX + 3, y: 4, width: 4, height: 4)), with: .color(PixelTheme.coral))
            ctx.fill(Path(CGRect(x: board.minX + 9, y: 4, width: 4, height: 4)), with: .color(PixelTheme.mint))
        }
    }
}

private struct YouAreHereArrow: View {
    var body: some View {
        Canvas { ctx, _ in
            let p: CGFloat = 2
            let rows = [
                "..#..",
                ".###.",
                "#####",
                "..#..",
                "..#.."
            ]
            for (y, row) in rows.enumerated() {
                for (x, ch) in row.enumerated() where ch == "#" {
                    ctx.fill(
                        Path(CGRect(x: CGFloat(x) * p, y: CGFloat(y) * p, width: p, height: p)),
                        with: .color(PixelTheme.border)
                    )
                }
            }
        }
        .frame(width: 10, height: 10)
        .padding(2)
        .background(PixelTheme.gold)
        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
        .accessibilityHidden(true)
    }
}

private struct AddFloorStrip: View {
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            ZStack {
                isHovered ? PixelTheme.surfaceHover : PixelTheme.bg
                HStack(spacing: 6) {
                    PixelIcon(kind: .plus, color: PixelTheme.textPrimary, pixelSize: 1.5)
                    Text("NEW FLOOR")
                        .font(PixelTheme.mono(9, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(PixelTheme.textPrimary)
                }
            }
            .overlay(
                Rectangle()
                    .stroke(style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                    .foregroundStyle(PixelTheme.border)
                    .padding(3)
            )
            .frame(height: 28)
            .frame(maxWidth: .infinity)
            .offset(y: isHovered ? -1 : 0)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

// MARK: - Shared Room Header Strip

public struct RoomHeaderStrip: View {
    @ObservedObject public var monitor: LinkMonitor
    @Binding public var place: BuildingPlace

    @State private var isRenaming = false
    @State private var renameDraft = ""
    @State private var showFolderPopover = false
    @State private var confirmDeleteRoomId: String? = nil

    public init(monitor: LinkMonitor, place: Binding<BuildingPlace>) {
        self.monitor = monitor
        self._place = place
    }

    private var activeProjectRoom: OfficeRoom? {
        guard case .project(let id) = place else { return nil }
        return monitor.officeRooms.first(where: { $0.id == id })
    }

    private var wallColor: Color {
        switch place {
        case .lobby: return PixelTheme.roomLobby
        case .hr: return PixelTheme.roomHR
        case .meeting: return PixelTheme.roomMeeting
        case .server: return PixelTheme.roomServer
        case .tmux: return PixelTheme.roomServer
        case .boss: return PixelTheme.lavender.opacity(0.55)
        case .project(let id):
            let idx = monitor.officeRooms.first(where: { $0.id == id })?.colorIndex ?? 0
            let colors = PixelTheme.projectRoomColors
            return colors.isEmpty ? PixelTheme.roomProject : colors[idx % colors.count]
        }
    }

    private var doorSign: String {
        let floor = place.floorNumber(in: monitor.officeRooms)
        switch place {
        case .lobby: return "\(floor)F · LOBBY"
        case .hr: return "\(floor)F · HR"
        case .meeting: return "\(floor)F · MEETING"
        case .server: return "\(floor)F · SERVER"
        case .tmux: return "\(floor)F · TMUX"
        case .boss: return "\(floor)F · BOSS"
        case .project: return "\(floor)F · STUDIO"
        }
    }

    private var roomTitle: String {
        switch place {
        case .lobby: return "Reception"
        case .hr: return "Accounts & Limits"
        case .meeting: return "Meeting Room"
        case .server: return "Mac Vitals & Link"
        case .tmux: return "TMUX Workspace (\(monitor.tmuxSessions.count))"
        case .boss: return "Boss Office"
        case .project: return activeProjectRoom?.name ?? "Studio"
        }
    }

    public var body: some View {
        HStack(spacing: 10) {
            DoorSignBadge(text: doorSign)

            if let room = activeProjectRoom {
                if isRenaming {
                    HStack(spacing: 6) {
                        TextField("Room name", text: $renameDraft)
                            .textFieldStyle(.plain)
                            .font(PixelTheme.mono(16, weight: .heavy))
                            .foregroundStyle(PixelTheme.textPrimary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(PixelTheme.surface)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                            .frame(maxWidth: 200)
                            .onSubmit {
                                commitRename(room)
                            }
                        PixelButton("OK", tone: .accent(PixelTheme.mint)) {
                            commitRename(room)
                        }
                    }
                } else {
                    Text(room.name)
                        .font(PixelTheme.mono(18, weight: .heavy))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .lineLimit(1)
                        .help("Double-click to rename room")
                        .onTapGesture(count: 2) {
                            renameDraft = room.name
                            isRenaming = true
                        }
                }
            } else {
                Text(roomTitle)
                    .font(PixelTheme.mono(18, weight: .heavy))
                    .foregroundStyle(PixelTheme.textPrimary)
                    .lineLimit(1)
            }

            Spacer()

            if let room = activeProjectRoom {
                folderChip(for: room)

                if monitor.officeRooms.count > 1 {
                    if confirmDeleteRoomId == room.id {
                        PixelButton("DEL?", tone: .danger) {
                            confirmDeleteRoomId = nil
                            monitor.removeOfficeRoom(room.id)
                            if let first = monitor.officeRooms.first {
                                monitor.selectedRoomId = first.id
                                place = .project(first.id)
                            }
                        }
                    } else {
                        PixelButton("×", tone: .neutral) {
                            confirmDeleteRoomId = room.id
                        }
                        .help("Remove room")
                    }
                }
            }

            ViewStyleToggle()
            BgmToggleButton()
            SfxToggleButton()

            PixelButton(icon: .refresh, tone: .neutral) {
                Sfx.play(.click)
                monitor.refreshNow()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(wallColor)
        .overlay(alignment: .bottom) {
            Rectangle().fill(PixelTheme.border).frame(height: 2)
        }
        .onAppear {
            Sfx.preload()
            Bgm.sync()
        }
        .onChange(of: place) { _, _ in
            Sfx.play(.whoosh)
            isRenaming = false
            confirmDeleteRoomId = nil
            showFolderPopover = false
        }
    }

    private func commitRename(_ room: OfficeRoom) {
        let trimmed = String(renameDraft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(14))
        if !trimmed.isEmpty {
            monitor.renameOfficeRoom(room.id, to: trimmed)
        }
        isRenaming = false
    }

    private func folderChip(for room: OfficeRoom) -> some View {
        let label = room.folder.isEmpty
            ? "NO FOLDER"
            : URL(fileURLWithPath: room.folder).lastPathComponent

        return Button {
            showFolderPopover.toggle()
        } label: {
            HStack(spacing: 6) {
                PixelIcon(kind: .folder, color: PixelTheme.textPrimary, pixelSize: 1.5)
                Text(label)
                    .font(PixelTheme.mono(11, weight: .bold))
                    .foregroundStyle(room.folder.isEmpty ? PixelTheme.textMuted : PixelTheme.textPrimary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(PixelTheme.surface)
            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
            .background(
                Rectangle()
                    .fill(PixelTheme.shadow)
                    .offset(x: 2, y: 2)
            )
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showFolderPopover, arrowEdge: .bottom) {
            FolderPicker(
                title: "ROOM FOLDER",
                folder: Binding(
                    get: { room.folder },
                    set: { monitor.setRoomFolder(room.id, folder: $0) }
                ),
                recent: monitor.recentFolders
            ) { _ in
                showFolderPopover = false
            }
            .padding(12)
            .frame(width: 340)
            .background(PixelTheme.bg)
        }
    }
}

// MARK: - Resizable Pixel Splitter Handle

public struct PixelVerticalDividerHandle: View {
    @Binding public var width: Double
    public let range: ClosedRange<CGFloat>
    public let defaultWidth: CGFloat
    public let dragSign: CGFloat

    @State private var dragStartWidth: CGFloat? = nil
    @State private var isHovering = false
    @State private var cursorPushed = false

    public init(
        width: Binding<Double>,
        range: ClosedRange<CGFloat>,
        defaultWidth: CGFloat,
        dragSign: CGFloat = 1
    ) {
        self._width = width
        self.range = range
        self.defaultWidth = defaultWidth
        self.dragSign = dragSign
    }

    public var body: some View {
        ZStack {
            isHovering || dragStartWidth != nil ? PixelTheme.roomHR.opacity(0.6) : PixelTheme.bg

            // Crisp ink edges
            HStack(spacing: 0) {
                Rectangle().fill(PixelTheme.border).frame(width: 1.5)
                Spacer()
                Rectangle().fill(PixelTheme.border).frame(width: 1.5)
            }

            // Centered 3-dot pixel grip
            VStack(spacing: 3) {
                ForEach(0..<4, id: \.self) { _ in
                    Rectangle()
                        .fill(PixelTheme.border)
                        .frame(width: 2, height: 2)
                }
            }
        }
        .frame(width: 8)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    if dragStartWidth == nil {
                        let clamped = min(range.upperBound, max(range.lowerBound, CGFloat(width)))
                        dragStartWidth = clamped
                    }
                    let base = dragStartWidth ?? CGFloat(width)
                    let next = round(min(range.upperBound, max(range.lowerBound, base + dragSign * value.translation.width)))
                    width = Double(next)
                }
                .onEnded { _ in
                    dragStartWidth = nil
                }
        )
        .onTapGesture(count: 2) {
            width = Double(round(min(range.upperBound, max(range.lowerBound, defaultWidth))))
        }
        .onHover { hovering in
            isHovering = hovering
            if hovering && !cursorPushed {
                NSCursor.resizeLeftRight.push()
                cursorPushed = true
            } else if !hovering && cursorPushed {
                NSCursor.pop()
                cursorPushed = false
            }
        }
        .onDisappear {
            if cursorPushed {
                NSCursor.pop()
                cursorPushed = false
            }
        }
        .help("Drag to resize · Double-click to reset")
    }
}
