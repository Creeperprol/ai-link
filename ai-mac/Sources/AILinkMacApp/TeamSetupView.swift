import AppKit
import SwiftUI
import AILinkMacCore

public struct TeamSetupView: View {
    @ObservedObject public var monitor: LinkMonitor
    public let embedded: Bool
    public let onClose: (() -> Void)?

    @State private var isBusy = false
    @State private var actionOk: Bool? = nil
    @State private var actionMessage = ""

    @State private var addCli = "agy"
    @State private var addModel = ""
    @State private var addName = ""

    @State private var startWorkers = 3
    @State private var startMix = "mix"
    @State private var startModel = ""
    @State private var startDir = FileManager.default.homeDirectoryForCurrentUser.path

    private let clis = ["agy", "codex", "claude"]
    private let mixOptions = ["mix", "agy", "codex", "claude"]
    private let protectedRoles: Set<String> = ["host", "radar", "room"]

    public init(
        monitor: LinkMonitor,
        embedded: Bool = false,
        onClose: (() -> Void)? = nil
    ) {
        self.monitor = monitor
        self.embedded = embedded
        self.onClose = onClose
    }

    public var body: some View {
        VStack(spacing: 0) {
            if !embedded {
                headerBar
                Rectangle().fill(PixelTheme.border).frame(height: 2)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    statusStrip
                    panesCard
                    addWorkerCard
                    startTeamCard
                }
                .padding(embedded ? 0 : 14)
            }
            .background(PixelTheme.bg)
        }
        .frame(
            minWidth: embedded ? nil : 540,
            idealWidth: embedded ? nil : 600,
            minHeight: embedded ? nil : 540,
            idealHeight: embedded ? nil : 640
        )
        .background(PixelTheme.bg)
        .onAppear {
            monitor.refreshTeam(forceModels: monitor.teamModels.isEmpty)
            syncDefaultModels()
        }
        .onChange(of: monitor.teamModels) { _, _ in
            syncDefaultModels()
        }
        .onChange(of: addCli) { _, nextCli in
            let options = modelsForCli(nextCli)
            if !options.contains(addModel) {
                addModel = options.first ?? ""
            }
        }
        .onChange(of: startMix) { _, nextMix in
            let options = startModelOptions(for: nextMix)
            if !startModel.isEmpty && !options.contains(startModel) {
                startModel = ""
            }
        }
    }

    // MARK: - Header & Status

    private var headerBar: some View {
        HStack(spacing: 10) {
            Text("TEAM SETUP")
                .font(PixelTheme.mono(14, weight: .heavy))
                .tracking(1)
                .foregroundStyle(PixelTheme.textPrimary)

            PixelBadge("\(monitor.teamPanes.count) PANES", color: PixelTheme.textMuted)

            Spacer()

            PixelButton(icon: .refresh, tone: .neutral, isDisabled: isBusy) {
                monitor.refreshTeam(forceModels: true)
            }
            .help("Refresh tmux team panes and models")

            if let onClose {
                PixelButton("DONE", tone: .neutral) {
                    onClose()
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(PixelTheme.roomProject)
    }

    private var statusStrip: some View {
        HStack(spacing: 8) {
            if isBusy {
                ProgressView()
                    .controlSize(.small)
                Text("RUNNING TEAM COMMAND...")
                    .font(PixelTheme.mono(10, weight: .bold))
                    .foregroundStyle(PixelTheme.textPrimary)
            } else if !actionMessage.isEmpty {
                let ok = actionOk ?? true
                PixelBadge(ok ? "OK" : "ERR", color: ok ? PixelTheme.mint : PixelTheme.crimson, filled: true)
                Text(actionMessage)
                    .font(PixelTheme.mono(10, weight: .medium))
                    .foregroundStyle(ok ? PixelTheme.textPrimary : PixelTheme.crimson)
                    .lineLimit(2)
            } else {
                Text("Live tmux team panes, worker models, and starter presets.")
                    .font(PixelTheme.mono(10, weight: .medium))
                    .foregroundStyle(PixelTheme.textMuted)
            }

            Spacer()

            if embedded {
                PixelButton(icon: .refresh, tone: .neutral, isDisabled: isBusy) {
                    monitor.refreshTeam(forceModels: true)
                }
                .help("Refresh panes and models")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(PixelTheme.surface)
        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
    }

    // MARK: - Active Panes

    private var panesCard: some View {
        PixelCard(borderColor: PixelTheme.border, backgroundColor: PixelTheme.bg, padding: 10) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("ACTIVE TMUX TEAM")
                        .font(PixelTheme.mono(11, weight: .heavy))
                        .tracking(0.7)
                        .foregroundStyle(PixelTheme.textPrimary)
                    Spacer()
                    PixelBadge("\(monitor.teamPanes.count)", color: PixelTheme.sky)
                }

                Rectangle().fill(PixelTheme.border).frame(height: 2)

                if monitor.teamPanes.isEmpty {
                    Text("No active tmux team panes found. Start a team below or open a tmux session.")
                        .font(PixelTheme.mono(10, weight: .regular))
                        .foregroundStyle(PixelTheme.textMuted)
                        .padding(.vertical, 6)
                } else {
                    VStack(spacing: 6) {
                        ForEach(monitor.teamPanes) { pane in
                            paneRow(pane)
                        }
                    }
                }
            }
        }
    }

    private func paneRow(_ pane: TeamPane) -> some View {
        let roleLower = pane.role.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let isProtected = protectedRoles.contains(roleLower) || roleLower != "worker"
        let modelOptions = rowModelOptions(for: pane)
        let selection = Binding<String>(
            get: { pane.model },
            set: { nextModel in
                guard !isProtected, !nextModel.isEmpty, nextModel != pane.model else { return }
                runAction(["model", "--pane", pane.pane, "--model", nextModel])
            }
        )

        return HStack(spacing: 8) {
            cliLogo(pane.cli)
                .frame(width: 26, height: 26)
                .background(PixelTheme.surface)
                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))

            VStack(alignment: .leading, spacing: 1) {
                Text(pane.name.isEmpty ? pane.pane : pane.name)
                    .font(PixelTheme.mono(10, weight: .bold))
                    .foregroundStyle(PixelTheme.textPrimary)
                    .lineLimit(1)

                Text(pane.session.isEmpty ? "\(pane.cli.uppercased()) · \(pane.pane)" : "\(pane.session) · \(pane.cli.uppercased()) · \(pane.pane)")
                    .font(PixelTheme.mono(8, weight: .medium))
                    .foregroundStyle(PixelTheme.textMuted)
                    .lineLimit(1)
            }
            .frame(width: 112, alignment: .leading)

            PixelBadge(
                roleLower.isEmpty ? "WORKER" : roleLower.uppercased(),
                color: roleBadgeColor(roleLower),
                filled: roleLower == "host"
            )

            Picker("Model", selection: selection) {
                if pane.model.isEmpty {
                    Text(modelOptions.isEmpty ? "default" : "Select model").tag("")
                }
                ForEach(modelOptions, id: \.self) { model in
                    Text(model).tag(model)
                }
            }
            .labelsHidden()
            .frame(maxWidth: .infinity)
            .disabled(isProtected || isBusy || modelOptions.isEmpty)

            Button {
                runAction(["remove", "--pane", pane.pane])
            } label: {
                Text("✕")
                    .font(PixelTheme.mono(10, weight: .heavy))
                    .foregroundStyle(isProtected ? PixelTheme.textMuted : PixelTheme.surface)
                    .frame(width: 24, height: 24)
                    .background(isProtected ? PixelTheme.surface : PixelTheme.crimson)
                    .overlay(Rectangle().strokeBorder(PixelTheme.border.opacity(isProtected ? 0.4 : 1), lineWidth: 1.5))
            }
            .buttonStyle(.plain)
            .disabled(isProtected || isBusy)
            .opacity(isProtected ? 0.45 : 1)
            .help(isProtected ? "Protected role (\(roleLower)) cannot be removed" : "Remove worker pane \(pane.pane)")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(PixelTheme.surface)
        .overlay(Rectangle().strokeBorder(PixelTheme.border.opacity(0.6), lineWidth: 1))
    }

    // MARK: - Add Worker

    private var addWorkerCard: some View {
        let options = modelsForCli(addCli)

        return PixelCard(borderColor: PixelTheme.border, backgroundColor: PixelTheme.bg, padding: 10) {
            VStack(alignment: .leading, spacing: 9) {
                Text("+ ADD WORKER")
                    .font(PixelTheme.mono(11, weight: .heavy))
                    .tracking(0.7)
                    .foregroundStyle(PixelTheme.textPrimary)

                Rectangle().fill(PixelTheme.border).frame(height: 2)

                HStack(spacing: 8) {
                    Text("CLI")
                        .font(PixelTheme.mono(10, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .frame(width: 48, alignment: .leading)

                    Picker("CLI", selection: $addCli) {
                        ForEach(clis, id: \.self) { cli in
                            Text(cli.uppercased()).tag(cli)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .disabled(isBusy)
                }

                HStack(spacing: 8) {
                    Text("MODEL")
                        .font(PixelTheme.mono(10, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .frame(width: 48, alignment: .leading)

                    Picker("Model", selection: $addModel) {
                        if options.isEmpty {
                            Text("default").tag("")
                        } else {
                            if !options.contains(addModel) {
                                Text("default").tag("")
                            }
                            ForEach(options, id: \.self) { model in
                                Text(model).tag(model)
                            }
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                    .disabled(isBusy)
                }

                HStack(spacing: 8) {
                    Text("NAME")
                        .font(PixelTheme.mono(10, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .frame(width: 48, alignment: .leading)

                    TextField("Optional name (auto if blank)", text: $addName)
                        .textFieldStyle(.plain)
                        .font(PixelTheme.mono(10, weight: .medium))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(PixelTheme.surface)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                        .disabled(isBusy)

                    PixelButton("ADD", icon: .plus, tone: .accent(PixelTheme.mint), isDisabled: isBusy) {
                        var args = ["add", "--cli", addCli]
                        let m = addModel.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !m.isEmpty {
                            args.append(contentsOf: ["--model", m])
                        }
                        let n = addName.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !n.isEmpty {
                            args.append(contentsOf: ["--name", n])
                        }
                        runAction(args) { ok in
                            if ok { addName = "" }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Start Host + Workers

    private var startTeamCard: some View {
        let modelChoices = startModelOptions(for: startMix)

        return PixelCard(borderColor: PixelTheme.border, backgroundColor: PixelTheme.bg, padding: 10) {
            VStack(alignment: .leading, spacing: 9) {
                Text("START HOST + WORKERS")
                    .font(PixelTheme.mono(11, weight: .heavy))
                    .tracking(0.7)
                    .foregroundStyle(PixelTheme.textPrimary)

                Rectangle().fill(PixelTheme.border).frame(height: 2)

                HStack(spacing: 12) {
                    Stepper(value: $startWorkers, in: 1...8) {
                        Text("WORKERS: \(startWorkers)")
                            .font(PixelTheme.mono(10, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                    }
                    .disabled(isBusy)

                    Spacer()

                    Picker("Mix", selection: $startMix) {
                        ForEach(mixOptions, id: \.self) { mix in
                            Text(mix.uppercased()).tag(mix)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 260)
                    .disabled(isBusy)
                }

                HStack(spacing: 8) {
                    Text("MODEL")
                        .font(PixelTheme.mono(10, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .frame(width: 48, alignment: .leading)

                    Picker("Model", selection: $startModel) {
                        Text("Default").tag("")
                        ForEach(modelChoices, id: \.self) { model in
                            Text(model).tag(model)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                    .disabled(isBusy)
                }

                FolderPicker(title: "Folder", folder: $startDir, recent: monitor.recentFolders)

                HStack {
                    Spacer()
                    PixelButton("START HOST + WORKERS", icon: .play, tone: .accent(PixelTheme.sky), isDisabled: isBusy) {
                        var args = ["start", "--workers", "\(startWorkers)", "--mix", startMix]
                        let m = startModel.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !m.isEmpty {
                            args.append(contentsOf: ["--model", m])
                        }
                        let d = startDir.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !d.isEmpty {
                            args.append(contentsOf: ["--dir", d])
                        }
                        runAction(args)
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func runAction(_ args: [String], onFinish: ((Bool) -> Void)? = nil) {
        guard !isBusy else { return }
        isBusy = true
        actionOk = nil
        actionMessage = ""
        Task {
            let result = await monitor.teamAction(args)
            isBusy = false
            actionOk = result.ok
            if result.reason.isEmpty {
                actionMessage = result.ok ? "Completed \(args.first ?? "action")." : "Command failed."
            } else {
                actionMessage = result.reason
            }
            monitor.refreshTeam()
            onFinish?(result.ok)
        }
    }

    private func modelsForCli(_ cli: String) -> [String] {
        let fetched = monitor.teamModels[cli] ?? []
        if !fetched.isEmpty { return fetched }
        switch cli {
        case "codex": return ["gpt-6-luna"]
        case "claude": return ["haiku", "sonnet", "opus"]
        default: return []
        }
    }

    private func rowModelOptions(for pane: TeamPane) -> [String] {
        var items = modelsForCli(pane.cli)
        if !pane.model.isEmpty && !items.contains(pane.model) {
            items.insert(pane.model, at: 0)
        }
        return items
    }

    private func startModelOptions(for mix: String) -> [String] {
        if mix == "mix" {
            var merged: [String] = []
            for cli in clis {
                for m in modelsForCli(cli) where !merged.contains(m) {
                    merged.append(m)
                }
            }
            return merged
        }
        return modelsForCli(mix)
    }

    private func syncDefaultModels() {
        let options = modelsForCli(addCli)
        if addModel.isEmpty || (!options.isEmpty && !options.contains(addModel)) {
            addModel = options.first ?? ""
        }
    }

    private func roleBadgeColor(_ role: String) -> Color {
        switch role {
        case "host": return PixelTheme.gold
        case "radar", "room": return PixelTheme.lavender
        default: return PixelTheme.sky
        }
    }

    @ViewBuilder
    private func cliLogo(_ cli: String) -> some View {
        let filename: String? = switch cli.lowercased() {
        case "claude": "claude-code.png"
        case "codex": "codex.png"
        case "agy": "antigravity.png"
        default: nil
        }
        if let filename {
            let path = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".claude/mods/ai-link/assets/\(filename)").path
            if let image = NSImage(contentsOfFile: path) {
                Image(nsImage: image).resizable().scaledToFit().padding(3)
            } else {
                Image(systemName: "cpu").font(.system(size: 13, weight: .bold)).foregroundStyle(PixelTheme.textMuted)
            }
        } else {
            Image(systemName: "terminal").font(.system(size: 13, weight: .bold)).foregroundStyle(PixelTheme.textMuted)
        }
    }
}
