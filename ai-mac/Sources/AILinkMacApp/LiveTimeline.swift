import AppKit
import SwiftUI

/// Saves CPU/GPU: animations run at full speed only while the app is frontmost,
/// 4x slower while it is visible in the background, and stop while every window
/// is hidden, minimized or fully covered.
@MainActor
final class AnimationGate: ObservableObject {
    static let shared = AnimationGate()

    /// 0 = paused, 1 = full speed, >1 = slow-down factor.
    @Published private(set) var factor: Double = 1

    private init() {
        let nc = NotificationCenter.default
        let names: [Notification.Name] = [
            NSApplication.didBecomeActiveNotification,
            NSApplication.didResignActiveNotification,
            NSApplication.didHideNotification,
            NSApplication.didUnhideNotification,
            NSApplication.didChangeOcclusionStateNotification,
            NSWindow.didChangeOcclusionStateNotification,
            NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification,
        ]
        for name in names {
            nc.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { AnimationGate.shared.update() }
            }
        }
        update()
    }

    func update() {
        let app = NSApplication.shared
        let visible = !app.isHidden && app.windows.contains {
            $0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible) && $0.frame.width > 200
        }
        let next: Double = !visible ? 0 : (app.isActive ? 1 : 4)
        if next != factor { factor = next }
    }
}

struct LiveTick {
    let date: Date
}

/// Drop-in for `TimelineView(.periodic(from: .now, by: interval))` that follows `AnimationGate`.
struct LiveTimeline<Content: View>: View {
    let interval: TimeInterval
    let content: (LiveTick) -> Content
    @ObservedObject private var gate = AnimationGate.shared

    init(by interval: TimeInterval, @ViewBuilder content: @escaping (LiveTick) -> Content) {
        self.interval = interval
        self.content = content
    }

    var body: some View {
        if gate.factor == 0 {
            content(LiveTick(date: Date()))
        } else {
            TimelineView(.periodic(from: .now, by: interval * gate.factor)) { ctx in
                content(LiveTick(date: ctx.date))
            }
        }
    }
}
