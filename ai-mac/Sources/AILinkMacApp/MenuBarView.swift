import SwiftUI
import AppKit
import AILinkMacCore

public struct MenuBarView: View {
    @ObservedObject public var monitor: LinkMonitor
    public let onSelectWorker: (OfficeWorker) -> Void
    public let onOpenAccounts: () -> Void

    @Environment(\.openWindow) private var openWindow
    @AppStorage(AppAppearance.storageKey) private var appearanceRaw: String = AppAppearance.system.rawValue

    private var selectedAppearance: AppAppearance {
        AppAppearance(rawValue: appearanceRaw) ?? .system
    }

    public init(
        monitor: LinkMonitor,
        onSelectWorker: @escaping (OfficeWorker) -> Void = { _ in },
        onOpenAccounts: @escaping () -> Void
    ) {
        self.monitor = monitor
        self.onSelectWorker = onSelectWorker
        self.onOpenAccounts = onOpenAccounts
    }

    private var waitingCount: Int {
        monitor.allWorkers.filter { $0.state == .waiting }.count
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            workersSection
            Rectangle()
                .fill(PixelTheme.border)
                .frame(height: 1)
            quickActions
        }
        .padding(12)
        .frame(width: 300)
        .background(PixelTheme.bg)
        .preferredColorScheme(selectedAppearance.colorScheme)
    }

    private var header: some View {
        HStack(spacing: 8) {
            PixelIcon(kind: .room, color: PixelTheme.textPrimary, pixelSize: 2)
            Text("LINKOFFICE")
                .font(PixelTheme.mono(12, weight: .bold))
                .foregroundStyle(PixelTheme.textPrimary)

            if waitingCount > 0 {
                PixelBadge("!\(waitingCount) WAIT", color: PixelTheme.crimson, filled: true)
            } else {
                PixelBadge("\(monitor.allWorkers.count) WORKERS", color: PixelTheme.mint)
            }

            Spacer()

            PixelButton(icon: .refresh, tone: .neutral) {
                monitor.refreshNow()
            }
        }
    }

    @ViewBuilder
    private var workersSection: some View {
        if monitor.allWorkers.isEmpty {
            PixelCard(borderColor: PixelTheme.border, padding: 10) {
                HStack(spacing: 10) {
                    PixelSpriteView(kind: .claude, state: .idle, pixelSize: 2)
                    Text("NO OFFICE WORKERS")
                        .font(PixelTheme.mono(11, weight: .medium))
                        .foregroundStyle(PixelTheme.textMuted)
                    Spacer()
                }
            }
        } else {
            VStack(spacing: 6) {
                ForEach(monitor.allWorkers.prefix(6)) { worker in
                    menuBarWorkerRow(worker)
                }
            }
        }
    }

    private func roomName(for worker: OfficeWorker) -> String {
        if let rid = worker.roomId,
           let room = monitor.officeRooms.first(where: { $0.id == rid }) {
            return room.name
        }
        return monitor.officeRooms.first?.name ?? "Studio"
    }

    private func menuBarWorkerRow(_ worker: OfficeWorker) -> some View {
        let kind = PixelBotKind(kindString: worker.cli)
        let stateColor: Color = {
            switch worker.state {
            case .waiting: return PixelTheme.crimson
            case .working: return PixelTheme.gold
            case .idle: return PixelTheme.textMuted
            }
        }()
        let stateLabel: String = {
            switch worker.state {
            case .waiting: return "WAIT"
            case .working: return "WORK"
            case .idle: return "IDLE"
            }
        }()

        return Button {
            openMainWindow()
            onSelectWorker(worker)
        } label: {
            PixelCard(
                borderColor: worker.state == .waiting ? PixelTheme.crimson : PixelTheme.border,
                padding: 6,
                enableHover: true
            ) {
                HStack(spacing: 8) {
                    PixelSpriteView(
                        kind: kind,
                        state: PixelBotState(worker.state),
                        pixelSize: 2
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(worker.name)
                            .font(PixelTheme.mono(11, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                            .lineLimit(1)
                        Text("\(worker.cli) · \(worker.account) · \(roomName(for: worker))")
                            .font(PixelTheme.mono(9, weight: .regular))
                            .foregroundStyle(PixelTheme.textMuted)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    PixelBadge(
                        stateLabel,
                        color: stateColor,
                        filled: worker.state == .waiting
                    )
                }
            }
        }
        .buttonStyle(PixelRowPressStyle(flashColor: kind.accentColor))
    }

    private var quickActions: some View {
        VStack(spacing: 8) {
            PixelButton("+ NEW ACCOUNT", icon: .plus, tone: .accent(PixelTheme.mint)) {
                openMainWindow()
                onOpenAccounts()
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                PixelButton("OPEN WINDOW", icon: .play, tone: .accent(PixelTheme.sky)) {
                    openMainWindow()
                }
                Spacer()
                PixelButton("QUIT", tone: .neutral) {
                    NSApplication.shared.terminate(nil)
                }
            }
        }
    }

    private func openMainWindow() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}
