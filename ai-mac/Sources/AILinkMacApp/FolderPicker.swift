import AppKit
import SwiftUI

public struct FolderPicker: View {
    private let title: String
    @Binding private var folder: String
    private let recent: [String]
    private let onPicked: (String) -> Void

    public init(
        title: String,
        folder: Binding<String>,
        recent: [String],
        onPicked: @escaping (String) -> Void = { _ in }
    ) {
        self.title = title
        self._folder = folder
        self.recent = recent
        self.onPicked = onPicked
    }

    private var trimmedFolder: String {
        folder.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var displayName: String {
        guard !trimmedFolder.isEmpty else { return "NO FOLDER" }
        let last = URL(fileURLWithPath: trimmedFolder).lastPathComponent
        return last.isEmpty ? trimmedFolder : last
    }

    private var visibleRecent: [String] {
        var seen = Set<String>()
        var items: [String] = []
        for raw in recent {
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, !seen.contains(clean) else { continue }
            seen.insert(clean)
            items.append(clean)
            if items.count >= 5 { break }
        }
        return items
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !title.isEmpty {
                Text(title.uppercased())
                    .font(PixelTheme.mono(11, weight: .bold))
                    .tracking(0.5)
                    .foregroundStyle(PixelTheme.textPrimary)
            }

            HStack(spacing: 8) {
                HStack(alignment: .center, spacing: 8) {
                    PixelIcon(
                        kind: .folder,
                        color: trimmedFolder.isEmpty ? PixelTheme.textMuted : PixelTheme.textPrimary,
                        pixelSize: 2
                    )

                    VStack(alignment: .leading, spacing: 1) {
                        if trimmedFolder.isEmpty {
                            Text("NO FOLDER")
                                .font(PixelTheme.mono(12, weight: .bold))
                                .foregroundStyle(PixelTheme.textMuted)
                                .lineLimit(1)
                        } else {
                            Text(displayName)
                                .font(PixelTheme.mono(12, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                                .lineLimit(1)

                            Text(trimmedFolder)
                                .font(PixelTheme.mono(10, weight: .regular))
                                .foregroundStyle(PixelTheme.textMuted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(PixelTheme.surface)
                .overlay(
                    Rectangle()
                        .strokeBorder(PixelTheme.border, lineWidth: 2)
                )

                PixelButton("CHOOSE…", icon: .folder, tone: .accent(PixelTheme.roomHR)) {
                    openPanel()
                }
            }

            if !visibleRecent.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(visibleRecent, id: \.self) { path in
                            RecentFolderChip(
                                path: path,
                                isSelected: path == trimmedFolder
                            ) {
                                folder = path
                                onPicked(path)
                            }
                        }
                    }
                }
            }
        }
    }

    private func openPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Select"

        if !trimmedFolder.isEmpty {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: trimmedFolder, isDirectory: &isDir), isDir.boolValue {
                panel.directoryURL = URL(fileURLWithPath: trimmedFolder)
            }
        }

        if panel.runModal() == .OK, let url = panel.url {
            let picked = url.path
            folder = picked
            onPicked(picked)
        }
    }
}

private struct RecentFolderChip: View {
    let path: String
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    private var label: String {
        let last = URL(fileURLWithPath: path).lastPathComponent
        return last.isEmpty ? path : last
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                PixelIcon(kind: .folder, color: PixelTheme.textPrimary, pixelSize: 1.25)
                Text(label)
                    .font(PixelTheme.mono(10, weight: .bold))
                    .foregroundStyle(PixelTheme.textPrimary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(isSelected ? PixelTheme.roomProject : (isHovered ? PixelTheme.surfaceHover : PixelTheme.surface))
            .overlay(
                Rectangle()
                    .strokeBorder(PixelTheme.border, lineWidth: isSelected ? 2 : 1.5)
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(path)
    }
}
