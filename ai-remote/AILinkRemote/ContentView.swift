import SwiftUI

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("appearance") private var appearance = "system"
    @StateObject private var client = AILinkClient()
    @State private var path: [BuildingPlace] = []
    @State private var showSettings = false
    @State private var didApplyLaunchRoute = false

    private var colorScheme: ColorScheme? {
        switch appearance {
        case "day": return .light
        case "night": return .dark
        default: return nil
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            BuildingHomeView(client: client, path: $path, showSettings: $showSettings)
                .navigationDestination(for: BuildingPlace.self) { place in
                    switch place {
                    case .boss:
                        BossView(client: client)
                    case .meeting:
                        MeetingView(client: client)
                    case .studio(let studioId):
                        StudioView(client: client, studioId: studioId)
                    case .lobby:
                        LobbyTasksView(client: client)
                    case .hr:
                        HRUsageView(client: client)
                    }
                }
        }
        .tint(PixelTheme.textPrimary)
        .preferredColorScheme(colorScheme)
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 560)
        #endif
        .sheet(isPresented: $showSettings) {
            SettingsSheet(client: client)
        }
        .onOpenURL { client.pair(from: $0) }
        .onAppear {
            client.startPolling()
            applyLaunchRouteIfNeeded()
        }
        .onDisappear { client.stopPolling() }
        // Save battery/CPU: stop polling while the app is in the background.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { client.startPolling() } else if phase == .background { client.stopPolling() }
        }
    }

    private func applyLaunchRouteIfNeeded() {
        guard !didApplyLaunchRoute else { return }
        didApplyLaunchRoute = true
        let args = ProcessInfo.processInfo.arguments
        guard let idx = args.firstIndex(of: "-tab"), idx + 1 < args.count else { return }
        switch args[idx + 1] {
        case "tasks", "lobby":
            path = [.lobby]
        case "usage", "hr":
            path = [.hr]
        case "meeting", "rooms":
            path = [.meeting]
        case "studio":
            if let first = client.studios.first {
                path = [.studio(first.id)]
            }
        default:
            break
        }
    }
}
