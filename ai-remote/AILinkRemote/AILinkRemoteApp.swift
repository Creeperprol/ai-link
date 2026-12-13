import SwiftUI

@main
struct AILinkRemoteApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .task { CrewNotifier.shared.setUp() }
        }
    }
}
