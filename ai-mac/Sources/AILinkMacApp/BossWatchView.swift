import SwiftUI
import AppKit
import AILinkMacCore

struct BossWatchView: View {
    @ObservedObject var monitor: LinkMonitor
    let project: BossProject

    @State private var expanded = false
    @State private var previews: [(name: String, text: String)] = []
    @State private var copied = false

    private var attachCommand: String {
        let session = project.tmux?.session.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return "tmux attach -t \(session.isEmpty ? "office" : session)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    expanded.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Text(expanded ? "▾ WATCH" : "▸ WATCH")
                            .font(PixelTheme.mono(10, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                        if !project.panes.isEmpty {
                            PixelBadge("\(project.panes.count) PANES", color: PixelTheme.sky)
                        }
                    }
                }
                .buttonStyle(.plain)

                Spacer(minLength: 4)

                HStack(spacing: 6) {
                    Text(attachCommand)
                        .font(PixelTheme.mono(9, weight: .medium))
                        .foregroundStyle(PixelTheme.textMuted)
                        .textSelection(.enabled)
                        .lineLimit(1)
                    PixelButton(copied ? "COPIED" : "COPY", tone: copied ? .accent(PixelTheme.mint) : .neutral) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(attachCommand, forType: .string)
                        copied = true
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(1.5))
                            copied = false
                        }
                    }
                }
            }

            if expanded {
                if previews.isEmpty {
                    darkScreen {
                        Text(project.panes.isEmpty ? "Waiting for tmux panes..." : "No pane output yet...")
                            .font(PixelTheme.mono(9, weight: .regular))
                            .foregroundStyle(PixelTheme.textMuted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(previews.enumerated()), id: \.offset) { _, item in
                            paneScreen(name: item.name, text: item.text)
                        }
                    }
                }
            }
        }
        .padding(8)
        .background(PixelTheme.bg)
        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
        .task(id: expanded) {
            guard expanded else {
                previews = []
                return
            }
            refreshPreviews()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, expanded else { break }
                refreshPreviews()
            }
        }
        .onChange(of: project.panes.count) { _, _ in
            if expanded { refreshPreviews() }
        }
    }

    private func refreshPreviews() {
        previews = monitor.bossPanePreview(project.id)
    }

    private func paneScreen(name: String, text: String) -> some View {
        let info = project.panes.first { $0.name == name }
        let trimmed = text.trimmingCharacters(in: .newlines)
        let screenText = trimmed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "(waiting for output...)"
            : trimmed

        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Text(name)
                    .font(PixelTheme.mono(9, weight: .bold))
                    .foregroundStyle(PixelTheme.gold)
                if info?.isBoss == true {
                    PixelBadge("BOSS", color: PixelTheme.gold, filled: true)
                } else if let dept = info?.dept, !dept.isEmpty {
                    PixelBadge(dept, color: PixelTheme.lavender, filled: true)
                }
                if let cli = info?.cli, !cli.isEmpty {
                    Text(cli)
                        .font(PixelTheme.mono(8, weight: .regular))
                        .foregroundStyle(PixelTheme.sky)
                }
                Spacer(minLength: 0)
            }

            Text(screenText)
                .font(PixelTheme.mono(9, weight: .regular))
                .foregroundStyle(Color(hex: 0xD8F8E8))
                .lineLimit(15)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .padding(8)
        .background(Color(hex: 0x201A2E))
        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
    }

    private func darkScreen<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(8)
            .background(Color(hex: 0x201A2E))
            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
    }
}
