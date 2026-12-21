import SwiftUI
import AppKit
import UserNotifications
import AILinkMacCore

private final class AILinkNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AILinkNotificationDelegate()

    func userNotificationCenter(_ center: UNUserNotificationCenter, openSettingsFor notification: UNNotification?) {
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            _ = NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}

@main
public struct AILinkMacApp: App {
    @Environment(\.openWindow) private var openWindow
    @AppStorage(AppAppearance.storageKey) private var appearanceRaw: String = AppAppearance.system.rawValue
    @AppStorage("lastBuildingPlace") private var lastBuildingPlaceRaw: String = ""
    @StateObject private var monitor = LinkMonitor()
    @State private var place: BuildingPlace = .lobby
    @State private var showNewAccountSheet = false
    @State private var didInitialRoute = false

    private var selectedAppearance: AppAppearance {
        AppAppearance(rawValue: appearanceRaw) ?? .system
    }

    private static func encodePlace(_ place: BuildingPlace) -> String {
        switch place {
        case .lobby: return "lobby"
        case .hr: return "hr"
        case .meeting: return "meeting"
        case .server: return "server"
        case .tmux: return "tmux"
        case .boss: return "boss"
        case .project(let id): return "project:\(id)"
        }
    }

    private static func decodePlace(_ raw: String, rooms: [OfficeRoom]) -> BuildingPlace? {
        guard !raw.isEmpty else { return nil }
        if raw.hasPrefix("project:") {
            let id = String(raw.dropFirst("project:".count))
            return rooms.contains(where: { $0.id == id }) ? .project(id) : rooms.first.map { .project($0.id) }
        }
        switch raw {
        case "lobby": return .lobby
        case "hr": return .hr
        case "meeting": return .meeting
        case "server": return .server
        case "tmux": return .tmux
        case "boss": return .boss
        default: return nil
        }
    }

    public init() {
        let notificationCenter = UNUserNotificationCenter.current()
        notificationCenter.delegate = AILinkNotificationDelegate.shared
        notificationCenter.requestAuthorization(options: [.alert, .sound, .badge, .providesAppNotificationSettings]) { _, _ in
            guard !UserDefaults.standard.bool(forKey: "didPostAILinkNotificationSettingsTest") else { return }
            let content = UNMutableNotificationContent()
            content.title = "LinkOffice"
            content.body = "Notification settings are ready."
            content.sound = .default
            let request = UNNotificationRequest(
                identifier: "ai-link-notification-settings-test",
                content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: 2, repeats: false)
            )
            notificationCenter.add(request) { error in
                if error == nil {
                    UserDefaults.standard.set(true, forKey: "didPostAILinkNotificationSettingsTest")
                }
            }
        }
        DispatchQueue.main.async {
            let saved = UserDefaults.standard.string(forKey: AppAppearance.storageKey) ?? AppAppearance.system.rawValue
            (AppAppearance(rawValue: saved) ?? .system).applyToApp()
            NSApp?.setActivationPolicy(.regular)
            NSApp?.activate(ignoringOtherApps: true)
        }
    }

    private var waitingCount: Int {
        monitor.allWorkers.filter { $0.state == .waiting }.count
    }

    public var body: some Scene {
        WindowGroup("LinkOffice", id: "main") {
            MainContentView(
                monitor: monitor,
                place: $place,
                showNewAccountSheet: $showNewAccountSheet
            )
            .frame(minWidth: BuildingView.minWidth + 640, minHeight: 560)
            .preferredColorScheme(selectedAppearance.colorScheme)
            .onAppear {
                selectedAppearance.applyToApp()
                NSApp.setActivationPolicy(.regular)
                NSApp.activate(ignoringOtherApps: true)
                monitor.start()
                if !didInitialRoute {
                    didInitialRoute = true
                    if !showNewAccountSheet {
                        if let restored = Self.decodePlace(lastBuildingPlaceRaw, rooms: monitor.officeRooms) {
                            place = restored
                            if case .project(let id) = restored {
                                monitor.selectedRoomId = id
                            }
                        } else if let first = monitor.officeRooms.first {
                            place = .project(first.id)
                            monitor.selectedRoomId = first.id
                        }
                    }
                }
            }
            .onChange(of: place) { _, newPlace in
                lastBuildingPlaceRaw = Self.encodePlace(newPlace)
            }
            .onChange(of: monitor.officeRooms) { _, rooms in
                if case .lobby = place, lastBuildingPlaceRaw.isEmpty, !showNewAccountSheet, let first = rooms.first {
                    place = .project(first.id)
                    monitor.selectedRoomId = first.id
                }
            }
        }
        .defaultSize(width: 980, height: 680)
        .windowStyle(.hiddenTitleBar)

        Settings {
            AppSettingsView()
                .preferredColorScheme(selectedAppearance.colorScheme)
        }

        MenuBarExtra {
            MenuBarView(
                monitor: monitor,
                onSelectWorker: { worker in
                    let targetRoomId = worker.roomId ?? monitor.officeRooms.first?.id ?? ""
                    if !targetRoomId.isEmpty {
                        monitor.selectedRoomId = targetRoomId
                        place = .project(targetRoomId)
                    }
                    monitor.selectOfficeWorker(worker)
                },
                onOpenAccounts: {
                    place = .hr
                    showNewAccountSheet = true
                }
            )
            .onAppear {
                NSApp.setActivationPolicy(.regular)
                NSApp.activate(ignoringOtherApps: true)
                monitor.start()
            }
        } label: {
            HStack(spacing: 4) {
                PixelIcon(
                    kind: .room,
                    color: waitingCount > 0 ? PixelTheme.crimson : PixelTheme.mint,
                    pixelSize: 1.75
                )
                Text(waitingCount > 0 ? "!\(waitingCount)" : "\(monitor.allWorkers.count)")
                    .font(PixelTheme.mono(11, weight: .bold))
            }
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MainContentView: View {
    @ObservedObject var monitor: LinkMonitor
    @Binding var place: BuildingPlace
    @Binding var showNewAccountSheet: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("buildingWidth") private var buildingWidth: Double = Double(BuildingView.defaultWidth)
    @State private var displayedPlace: BuildingPlace = .lobby
    @State private var showElevatorDoors = false
    @State private var doorClosure: CGFloat = 0
    @State private var elevatorDirection = "▲"
    @State private var elevatorTargetFloor = "1F"
    @State private var doorRideTask: Task<Void, Never>? = nil
    @State private var appearedAt: TimeInterval = 0

    var body: some View {
        GeometryReader { geo in
            let maxBuilding = min(BuildingView.maxWidth, max(BuildingView.minWidth, round(geo.size.width - 640 - 8)))
            let effectiveBuildingWidth = round(min(maxBuilding, max(BuildingView.minWidth, CGFloat(buildingWidth))))

            HStack(spacing: 0) {
                BuildingView(monitor: monitor, place: $place)
                    .frame(width: effectiveBuildingWidth)

                PixelVerticalDividerHandle(
                    width: $buildingWidth,
                    range: BuildingView.minWidth...maxBuilding,
                    defaultWidth: BuildingView.defaultWidth,
                    dragSign: 1
                )

                VStack(spacing: 0) {
                    RoomHeaderStrip(monitor: monitor, place: Binding(get: { displayedPlace }, set: { place = $0 }))

                    if let flash = monitor.flashMessage, !flash.isEmpty {
                        flashBanner(flash)
                    }

                    ZStack {
                        roomBody(for: displayedPlace)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)

                        if showElevatorDoors {
                            ElevatorDoorTransitionOverlay(
                                closure: doorClosure,
                                direction: elevatorDirection,
                                floorLabel: elevatorTargetFloor
                            )
                            .allowsHitTesting(false)
                        }
                    }
                    .clipped()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(PixelTheme.bg)
            }
        }
        .background(PixelTheme.bg)
        .onAppear {
            appearedAt = Date().timeIntervalSinceReferenceDate
            displayedPlace = place
        }
        .onChange(of: place) { _, nextPlace in
            handlePlaceChange(nextPlace)
        }
        // Studio arrows only change selectedRoomId: route that through place so the elevator runs.
        .onChange(of: monitor.selectedRoomId) { _, sid in
            if case .project(let current) = place, let sid, sid != current,
               monitor.officeRooms.contains(where: { $0.id == sid }) {
                place = .project(sid)
            }
        }
        .onChange(of: monitor.officeRooms) { _, rooms in
            if case .project(let id) = place, !rooms.contains(where: { $0.id == id }) {
                if let first = rooms.first {
                    place = .project(first.id)
                    monitor.selectedRoomId = first.id
                } else {
                    place = .lobby
                }
            }
        }
        .onDisappear {
            doorRideTask?.cancel()
            doorRideTask = nil
        }
        .background(ElevatorKeyCapture { event in
            handleElevatorKey(event)
        })
    }

    private func handlePlaceChange(_ nextPlace: BuildingPlace) {
        let now = Date().timeIntervalSinceReferenceDate
        let oldFloor = displayedPlace.floorNumber(in: monitor.officeRooms)
        let newFloor = nextPlace.floorNumber(in: monitor.officeRooms)

        if reduceMotion || oldFloor == newFloor || (now - appearedAt) < 0.25 {
            doorRideTask?.cancel()
            doorRideTask = nil
            showElevatorDoors = false
            doorClosure = 0
            displayedPlace = nextPlace
            return
        }

        doorRideTask?.cancel()
        elevatorDirection = newFloor > oldFloor ? "▲" : "▼"
        elevatorTargetFloor = "\(newFloor)F"
        let floorSpan = abs(newFloor - oldFloor)
        let rideWait = max(0.08, Double(floorSpan) * 0.25 - 0.16)

        showElevatorDoors = true
        withAnimation(.easeInOut(duration: 0.20)) {
            doorClosure = 1.0
        }

        doorRideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.20))
            guard !Task.isCancelled else { return }
            displayedPlace = nextPlace

            try? await Task.sleep(for: .seconds(rideWait))
            guard !Task.isCancelled else { return }

            Sfx.play(.coin)
            withAnimation(.easeInOut(duration: 0.20)) {
                doorClosure = 0.0
            }

            try? await Task.sleep(for: .seconds(0.20))
            guard !Task.isCancelled else { return }
            showElevatorDoors = false
        }
    }

    private func flashBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Rectangle()
                .fill(PixelTheme.gold)
                .frame(width: 8, height: 8)
                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
            Text(message)
                .font(PixelTheme.mono(11, weight: .bold))
                .foregroundStyle(PixelTheme.textPrimary)
                .lineLimit(2)
            Spacer()
            Button("×") {
                monitor.flashMessage = nil
            }
            .buttonStyle(.plain)
            .font(PixelTheme.mono(12, weight: .bold))
            .foregroundStyle(PixelTheme.textPrimary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(PixelTheme.roomHR)
        .overlay(alignment: .bottom) {
            Rectangle().fill(PixelTheme.border).frame(height: 2)
        }
    }

    @ViewBuilder
    private func roomBody(for activePlace: BuildingPlace) -> some View {
        switch activePlace {
        case .lobby:
            CrewView(
                monitor: monitor,
                onSelectWorker: { worker in
                    let targetRoomId = worker.roomId ?? monitor.officeRooms.first?.id ?? ""
                    if !targetRoomId.isEmpty {
                        monitor.selectedRoomId = targetRoomId
                        place = .project(targetRoomId)
                    }
                    monitor.selectOfficeWorker(worker)
                },
                onOpenStudio: {
                    if let first = monitor.officeRooms.first {
                        monitor.selectedRoomId = first.id
                        place = .project(first.id)
                    }
                },
                onRideTo: { destination in
                    place = destination
                }
            )
        case .hr:
            AccountsView(
                monitor: monitor,
                showNewSheet: $showNewAccountSheet,
                onHiredInRoom: { roomId in
                    monitor.selectedRoomId = roomId
                    place = .project(roomId)
                }
            )
        case .meeting:
            RoomView(monitor: monitor)
        case .server:
            VitalsView(monitor: monitor)
        case .tmux:
            TmuxWorkspaceView(monitor: monitor)
        case .boss:
            BossOfficeView(monitor: monitor)
        case .project(let roomId):
            let resolvedId = monitor.officeRooms.contains(where: { $0.id == roomId })
                ? roomId
                : (monitor.officeRooms.first?.id ?? roomId)
            OfficeView(
                monitor: monitor,
                roomId: resolvedId,
                onNewAccount: {
                    place = .hr
                    showNewAccountSheet = true
                },
                onOpenRoom: {
                    place = .meeting
                }
            )
        }
    }

    private func handleElevatorKey(_ event: NSEvent) -> NSEvent? {
        guard event.window === NSApp.keyWindow else { return event }
        if event.window?.firstResponder is NSText { return event }
        if !event.modifierFlags.intersection([.command, .control, .option]).isEmpty { return event }

        let rooms = monitor.officeRooms
        let floor = place.floorNumber(in: rooms)
        let maxFloor = 3 + rooms.count
        let destinationFloor: Int?
        switch event.keyCode {
        case 126: destinationFloor = min(maxFloor, floor + 1) // up arrow
        case 125: destinationFloor = max(1, floor - 1) // down arrow
        default:
            if let digit = event.charactersIgnoringModifiers.flatMap(Int.init), (1...9).contains(digit) {
                destinationFloor = digit <= maxFloor ? digit : nil
            } else {
                destinationFloor = nil
            }
        }
        guard let destinationFloor, destinationFloor != floor,
              let destination = place(onFloor: destinationFloor, rooms: rooms) else { return event }
        place = destination
        return nil
    }

    private func place(onFloor floor: Int, rooms: [OfficeRoom]) -> BuildingPlace? {
        if floor == 1 { return .lobby }
        if floor == BuildingPlace.meeting.floorNumber(in: rooms) { return .meeting }
        if floor == BuildingPlace.boss.floorNumber(in: rooms) { return .boss }
        return rooms.first(where: { BuildingPlace.project($0.id).floorNumber(in: rooms) == floor }).map { .project($0.id) }
    }
}

private struct ElevatorKeyCapture: NSViewRepresentable {
    let onKeyDown: (NSEvent) -> NSEvent?

    func makeCoordinator() -> Coordinator { Coordinator(onKeyDown: onKeyDown) }
    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.install()
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onKeyDown = onKeyDown
    }
    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.remove()
    }

    final class Coordinator {
        var onKeyDown: (NSEvent) -> NSEvent?
        private var monitor: Any?

        init(onKeyDown: @escaping (NSEvent) -> NSEvent?) { self.onKeyDown = onKeyDown }
        func install() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                self?.onKeyDown(event) ?? event
            }
        }
        func remove() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
        deinit { remove() }
    }
}

private struct ElevatorDoorTransitionOverlay: View {
    let closure: CGFloat
    let direction: String
    let floorLabel: String

    var body: some View {
        GeometryReader { geo in
            let halfW = ceil(geo.size.width * 0.5)
            let slideOffset = (1.0 - min(1.0, max(0.0, closure))) * halfW

            ZStack {
                HStack(spacing: 0) {
                    doorPanel(isLeft: true)
                        .frame(width: halfW, height: geo.size.height)
                        .offset(x: -slideOffset)

                    doorPanel(isLeft: false)
                        .frame(width: halfW, height: geo.size.height)
                        .offset(x: slideOffset)
                }

                if closure > 0.35 {
                    VStack(spacing: 4) {
                        Text("\(direction) \(floorLabel)")
                            .font(PixelTheme.mono(20, weight: .heavy))
                            .tracking(1)
                            .foregroundStyle(PixelTheme.gold)
                        Text("ELEVATOR")
                            .font(PixelTheme.mono(9, weight: .bold))
                            .tracking(0.8)
                            .foregroundStyle(PixelTheme.surface)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(PixelTheme.border)
                    .overlay(Rectangle().strokeBorder(PixelTheme.gold, lineWidth: 2))
                    .background(
                        Rectangle()
                            .fill(PixelTheme.shadow)
                            .offset(x: 3, y: 3)
                    )
                    .opacity(Double(min(1.0, (closure - 0.35) / 0.4)))
                }
            }
        }
    }

    private func doorPanel(isLeft: Bool) -> some View {
        ZStack(alignment: isLeft ? .trailing : .leading) {
            PixelTheme.adaptive(light: 0xE2D7C0, dark: 0x261E38)

            Rectangle()
                .strokeBorder(PixelTheme.border, lineWidth: 2)
                .background(PixelTheme.adaptive(light: 0xEDE3D0, dark: 0x32284A))
                .padding(16)

            Rectangle()
                .fill(PixelTheme.surface.opacity(0.45))
                .frame(width: 6)
                .padding(.vertical, 24)
                .padding(isLeft ? .trailing : .leading, 18)

            Rectangle()
                .fill(PixelTheme.border)
                .frame(width: 2)
        }
    }
}
