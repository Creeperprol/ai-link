import AppKit
import SwiftUI
import AILinkMacCore

private struct NotificationProvider: Identifiable {
    let id: String
    let name: String
    let logo: String
}

public struct AppSettingsView: View {
    public enum Tab: String, CaseIterable {
        case notifications = "NOTIFICATIONS"
        case team = "TEAM"
    }

    private let externalMonitor: LinkMonitor?
    @StateObject private var fallbackMonitor = LinkMonitor()

    private let providers = [
        NotificationProvider(id: "claude", name: "Claude", logo: "claude-code.png"),
        NotificationProvider(id: "codex", name: "Codex", logo: "codex.png"),
        NotificationProvider(id: "agy", name: "Antigravity · agy", logo: "antigravity.png")
    ]

    @AppStorage(AppAppearance.storageKey) private var appearanceRaw: String = AppAppearance.system.rawValue
    @State private var selectedTab: Tab
    @State private var sounds: [String: String] = AppSettingsView.loadSounds()
    @State private var statusMessage = ""

    private var activeMonitor: LinkMonitor {
        externalMonitor ?? fallbackMonitor
    }

    private var soundNames: [String] {
        let directory = URL(fileURLWithPath: "/System/Library/Sounds", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.pathExtension.lowercased() == "aiff" }
            .map { $0.deletingPathExtension().lastPathComponent }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    public init(monitor: LinkMonitor? = nil, initialTab: Tab = .notifications) {
        self.externalMonitor = monitor
        self._selectedTab = State(initialValue: initialTab)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("APP SETTINGS")
                    .font(PixelTheme.mono(13, weight: .heavy))
                    .tracking(1)
                    .foregroundStyle(PixelTheme.textPrimary)

                Spacer()

                ForEach(Tab.allCases, id: \.self) { tab in
                    PixelButton(
                        tab.rawValue,
                        tone: selectedTab == tab ? .accent(tab == .team ? PixelTheme.sky : PixelTheme.gold) : .neutral
                    ) {
                        selectedTab = tab
                    }
                }
            }

            if selectedTab == .notifications {
                PixelCard(borderColor: PixelTheme.border, backgroundColor: PixelTheme.bg, padding: 10) {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("APPEARANCE")
                            .font(PixelTheme.mono(11, weight: .heavy))
                            .tracking(0.7)
                            .foregroundStyle(PixelTheme.textPrimary)

                        Rectangle().fill(PixelTheme.border).frame(height: 2)

                        HStack(spacing: 8) {
                            Text("Theme")
                                .font(PixelTheme.mono(10, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                                .frame(width: 128, alignment: .leading)

                            Picker("Appearance", selection: $appearanceRaw) {
                                ForEach(AppAppearance.allCases) { option in
                                    Text(option.label).tag(option.rawValue)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .onChange(of: appearanceRaw) { _, newValue in
                                (AppAppearance(rawValue: newValue) ?? .system).applyToApp()
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 5)
                        .background(PixelTheme.surface)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border.opacity(0.6), lineWidth: 1))
                    }
                }

                PixelCard(borderColor: PixelTheme.border, backgroundColor: PixelTheme.bg, padding: 10) {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("NOTIFICATIONS")
                            .font(PixelTheme.mono(11, weight: .heavy))
                            .tracking(0.7)
                            .foregroundStyle(PixelTheme.textPrimary)

                        Rectangle().fill(PixelTheme.border).frame(height: 2)

                        ForEach(providers) { provider in
                            providerRow(provider)
                        }
                    }
                }

                HStack {
                    Text(statusMessage)
                        .font(PixelTheme.mono(9, weight: .medium))
                        .foregroundStyle(PixelTheme.textMuted)
                    Spacer()
                }
                Spacer(minLength: 0)
            } else {
                TeamSetupView(monitor: activeMonitor, embedded: true)
            }
        }
        .padding(14)
        .frame(
            minWidth: 540,
            idealWidth: 580,
            minHeight: selectedTab == .team ? 520 : 410,
            idealHeight: selectedTab == .team ? 600 : 450
        )
        .background(PixelTheme.bg)
    }

    private func providerRow(_ provider: NotificationProvider) -> some View {
        HStack(spacing: 9) {
            providerLogo(provider.logo)
                .frame(width: 28, height: 28)
                .background(PixelTheme.surface)
                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))

            Text(provider.name)
                .font(PixelTheme.mono(10, weight: .bold))
                .foregroundStyle(PixelTheme.textPrimary)
                .lineLimit(1)
                .frame(width: 128, alignment: .leading)

            Picker("Sound", selection: Binding(
                get: { sounds[provider.id] ?? "none" },
                set: { saveSound($0, for: provider.id) }
            )) {
                Text("None").tag("none")
                ForEach(soundNames, id: \.self) { sound in
                    Text(sound).tag(sound)
                }
            }
            .labelsHidden()
            .frame(maxWidth: .infinity)

            Button {
                preview(provider.id)
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(PixelTheme.ink)
                    .frame(width: 26, height: 24)
                    .background(PixelTheme.gold)
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
            }
            .buttonStyle(.plain)
            .help("Preview sound")

            Button("Send test") {
                sendTest(provider.id)
            }
            .font(PixelTheme.mono(9, weight: .bold))
            .foregroundStyle(PixelTheme.ink)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(PixelTheme.mint)
            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(PixelTheme.surface)
        .overlay(Rectangle().strokeBorder(PixelTheme.border.opacity(0.6), lineWidth: 1))
    }

    @ViewBuilder
    private func providerLogo(_ filename: String) -> some View {
        let path = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/mods/ai-link/assets/\(filename)").path
        if let image = NSImage(contentsOfFile: path) {
            Image(nsImage: image).resizable().scaledToFit().padding(3)
        } else {
            Image(systemName: "cpu").font(.system(size: 15, weight: .bold)).foregroundStyle(PixelTheme.textMuted)
        }
    }

    private func preview(_ provider: String) {
        let sound = sounds[provider] ?? "none"
        guard sound.lowercased() != "none" else {
            statusMessage = "Sound is set to None."
            return
        }
        guard NSSound(named: NSSound.Name(sound))?.play() == true else {
            statusMessage = "Could not play \(sound)."
            return
        }
        statusMessage = "Playing \(sound)."
    }

    private func sendTest(_ provider: String) {
        let process = Process()
        let executable = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/bin/ai-notify")
        process.executableURL = executable
        process.arguments = [provider, "Test notification"]
        do {
            try process.run()
            statusMessage = "Sent test notification to \(provider)."
        } catch {
            statusMessage = "Could not run ai-notify: \(error.localizedDescription)"
        }
    }

    private func saveSound(_ sound: String, for provider: String) {
        sounds[provider] = sound
        let home = FileManager.default.homeDirectoryForCurrentUser
        let directory = home.appendingPathComponent(".ai-link", isDirectory: true)
        let file = directory.appendingPathComponent("notify-sounds.json")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var config = (try? JSONSerialization.jsonObject(with: Data(contentsOf: file))) as? [String: Any] ?? [:]
            config[provider] = sound
            let data = try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: file, options: .atomic)
            statusMessage = "Saved notification sounds."
        } catch {
            statusMessage = "Could not save sound settings: \(error.localizedDescription)"
        }
    }

    private static func loadSounds() -> [String: String] {
        let file = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".ai-link/notify-sounds.json")
        guard let data = try? Data(contentsOf: file),
              let config = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ["claude": "Glass", "codex": "Pop", "agy": "Submarine"]
        }
        var sounds = ["claude": "Glass", "codex": "Pop", "agy": "Submarine"]
        for key in sounds.keys {
            if let value = config[key] as? String { sounds[key] = value }
        }
        return sounds
    }
}
