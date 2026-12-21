import SwiftUI

/// Remote tmux team manager for switching worker models, adding/removing workers,
/// and launching a host + worker team on the connected Mac.
struct TeamSheet: View {
    @ObservedObject var client: AILinkClient
    @Environment(\.dismiss) private var dismiss

    @State private var addCli = "claude"
    @State private var addModel = ""
    @State private var addName = ""
    @State private var addDir = ""

    @State private var startWorkers = 3
    @State private var startMix = "mix"
    @State private var startModel = ""
    @State private var startDir = ""

    @State private var busy = false
    @State private var feedback: (ok: Bool, text: String)? = nil
    @State private var confirmRemove: TeamPane? = nil
    @State private var renameSessionTarget: String? = nil
    @State private var renameSessionDraft = ""

    private let cliChoices = ["agy", "codex", "claude"]
    private let mixChoices = ["mix", "agy", "codex", "claude"]

    private var panes: [TeamPane] { client.teamPanes }
    private var machineName: String { client.status?.machine ?? "MAC" }

    private var suggestedFolders: [String] {
        var seen: Set<String> = []
        var out: [String] = []
        let candidates = client.studios.map(\.folder) + (client.status?.peers.map(\.cwd) ?? [])
        for raw in candidates {
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty, seen.insert(clean).inserted {
                out.append(clean)
            }
        }
        return Array(out.prefix(4))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    headerBanner
                    if let feedback {
                        feedbackBanner(ok: feedback.ok, text: feedback.text)
                    }
                    panesCard
                    addWorkerCard
                    startTeamCard
                }
                .padding(14)
            }
            .background(PixelTheme.bg)
            .navigationTitle("Team")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .onAppear { syncDefaults() }
            .onChange(of: addCli) { _, newCli in
                addModel = models(for: newCli).first ?? ""
            }
            .onChange(of: startMix) { _, newMix in
                startModel = newMix == "mix" ? "" : (models(for: newMix).first ?? "")
            }
            .confirmationDialog(
                "Remove worker \(confirmRemove?.name ?? "")?",
                isPresented: Binding(
                    get: { confirmRemove != nil },
                    set: { if !$0 { confirmRemove = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Remove \(confirmRemove?.pane ?? "")", role: .destructive) {
                    if let target = confirmRemove {
                        confirmRemove = nil
                        Task { await runAction("remove", args: TeamActionArgs(pane: target.pane)) }
                    }
                }
                Button("Cancel", role: .cancel) { confirmRemove = nil }
            }
            .alert(
                "Rename tmux session",
                isPresented: Binding(
                    get: { renameSessionTarget != nil },
                    set: { if !$0 { renameSessionTarget = nil } }
                )
            ) {
                TextField("New session name", text: $renameSessionDraft)
                Button("Rename") {
                    let old = renameSessionTarget ?? ""
                    let next = renameSessionDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    renameSessionTarget = nil
                    guard !old.isEmpty, !next.isEmpty, next != old else { return }
                    Task { await runAction("rename-session", args: TeamActionArgs(name: next, session: old)) }
                }
                Button("Cancel", role: .cancel) { renameSessionTarget = nil }
            } message: {
                Text("Use letters, numbers, dots, underscores, or hyphens.")
            }
        }
    }

    // MARK: - Sections

    private var headerBanner: some View {
        HStack(spacing: 8) {
            DoorSignBadge(text: "TEAM")
            Text(machineName)
                .font(PixelTheme.mono(13, weight: .heavy))
                .foregroundStyle(PixelTheme.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 4)
            PixelBadge("\(panes.count) PANES", color: PixelTheme.sky, filled: true)
        }
        .padding(10)
        .background(PixelTheme.roomProject)
        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
    }

    private func feedbackBanner(ok: Bool, text: String) -> some View {
        Text(text)
            .font(PixelTheme.mono(10, weight: .bold))
            .foregroundStyle(ok ? PixelTheme.mint : PixelTheme.crimson)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PixelTheme.surface)
            .overlay(Rectangle().strokeBorder(ok ? PixelTheme.mint : PixelTheme.crimson, lineWidth: 1.5))
    }

    private var panesCard: some View {
        PixelCard(borderColor: PixelTheme.border, padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    DoorSignBadge(text: "LIVE PANES")
                    Spacer()
                    if busy {
                        Text("SENDING…")
                            .font(PixelTheme.mono(9, weight: .bold))
                            .foregroundStyle(PixelTheme.gold)
                    }
                }

                if panes.isEmpty {
                    Text("No active tmux team panes reported yet. Start a team below or wait for the Mac heartbeat.")
                        .font(PixelTheme.mono(10, weight: .regular))
                        .foregroundStyle(PixelTheme.textMuted)
                } else {
                    let grouped = Dictionary(grouping: panes) { pane in
                        let s = (pane.session ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        return s.isEmpty ? "tmux" : s
                    }
                    let sessionKeys = grouped.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
                    ForEach(sessionKeys, id: \.self) { sessionKey in
                        let sessionPanes = grouped[sessionKey] ?? []
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text("TMUX · \(sessionKey)")
                                    .font(PixelTheme.mono(10, weight: .heavy))
                                    .foregroundStyle(PixelTheme.sky)
                                PixelBadge("\(sessionPanes.count)", color: PixelTheme.sky)
                                Spacer()
                                Button {
                                    renameSessionTarget = sessionKey
                                    renameSessionDraft = sessionKey
                                } label: {
                                    Text("RENAME")
                                        .font(PixelTheme.mono(8, weight: .bold))
                                        .foregroundStyle(PixelTheme.sky)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 3)
                                        .background(PixelTheme.surface)
                                        .overlay(Rectangle().strokeBorder(PixelTheme.sky, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.top, 2)
                            ForEach(sessionPanes) { pane in
                                paneRow(pane)
                            }
                        }
                    }
                }
            }
        }
    }

    private func paneRow(_ pane: TeamPane) -> some View {
        let isWorker = pane.role == "worker"
        let roleColor: Color = pane.role == "host"
            ? PixelTheme.gold
            : (isWorker ? PixelTheme.cliColor(pane.cli) : PixelTheme.textMuted)
        let choices = models(for: pane.cli, including: pane.model)

        return HStack(spacing: 8) {
            PixelSpriteView(kind: PixelBotKind(kindString: pane.cli), state: .idle, pixelSize: 2)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(pane.name.isEmpty ? pane.pane : pane.name)
                        .font(PixelTheme.mono(11, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .lineLimit(1)
                    PixelBadge(pane.role.isEmpty ? "worker" : pane.role, color: roleColor, filled: pane.role == "host")
                    Text(pane.pane)
                        .font(PixelTheme.mono(8, weight: .medium))
                        .foregroundStyle(PixelTheme.textMuted)
                }

                if isWorker {
                    Picker("Model", selection: Binding(
                        get: { pane.model.isEmpty ? (choices.first ?? "") : pane.model },
                        set: { next in
                            guard next != pane.model, !next.isEmpty else { return }
                            Task { await runAction("model", args: TeamActionArgs(pane: pane.pane, model: next)) }
                        }
                    )) {
                        ForEach(choices, id: \.self) { m in
                            Text(m).tag(m)
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(PixelTheme.textPrimary)
                    .labelsHidden()
                } else if !pane.model.isEmpty {
                    Text(pane.model)
                        .font(PixelTheme.mono(9, weight: .medium))
                        .foregroundStyle(PixelTheme.textMuted)
                }
            }

            Spacer(minLength: 4)

            if isWorker {
                Button {
                    confirmRemove = pane
                } label: {
                    Text("✕")
                        .font(PixelTheme.mono(11, weight: .heavy))
                        .foregroundStyle(PixelTheme.crimson)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(PixelTheme.surface)
                        .overlay(Rectangle().strokeBorder(PixelTheme.crimson, lineWidth: 1.5))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(pane.name)")
            }
        }
        .padding(8)
        .background(PixelTheme.bg)
        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
    }

    private var addWorkerCard: some View {
        let modelList = models(for: addCli, including: addModel)

        return PixelCard(borderColor: PixelTheme.border, padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                DoorSignBadge(text: "+ ADD WORKER")

                Picker("CLI", selection: $addCli) {
                    ForEach(cliChoices, id: \.self) { cli in
                        Text(cli.uppercased()).tag(cli)
                    }
                }
                .pickerStyle(.segmented)

                HStack(spacing: 8) {
                    Text("MODEL")
                        .font(PixelTheme.mono(9, weight: .bold))
                        .foregroundStyle(PixelTheme.textMuted)
                    Spacer()
                    Picker("Model", selection: $addModel) {
                        ForEach(modelList, id: \.self) { m in
                            Text(m).tag(m)
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(PixelTheme.textPrimary)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(PixelTheme.bg)
                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))

                styledField("Name (optional, e.g. worker-1)", text: $addName)
                styledField("Folder (optional, default $HOME)", text: $addDir)

                HStack {
                    Spacer()
                    PixelButton("ADD WORKER", icon: .plus, tone: .accent(PixelTheme.mint), isDisabled: busy) {
                        let cleanName = addName.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cleanDir = addDir.trimmingCharacters(in: .whitespacesAndNewlines)
                        let chosenModel = addModel.trimmingCharacters(in: .whitespacesAndNewlines)
                        Task {
                            let ok = await runAction("add", args: TeamActionArgs(
                                model: chosenModel.isEmpty ? nil : chosenModel,
                                cli: addCli,
                                name: cleanName.isEmpty ? nil : cleanName,
                                dir: cleanDir.isEmpty ? nil : cleanDir
                            ))
                            if ok { addName = "" }
                        }
                    }
                }
            }
        }
    }

    private var startTeamCard: some View {
        let modelChoices = startMix == "mix" ? [] : models(for: startMix, including: startModel)

        return PixelCard(borderColor: PixelTheme.border, padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                DoorSignBadge(text: "START HOST + WORKERS")

                Stepper(value: $startWorkers, in: 1...8) {
                    Text("WORKERS: \(startWorkers)")
                        .font(PixelTheme.mono(11, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                }

                Picker("Mix", selection: $startMix) {
                    ForEach(mixChoices, id: \.self) { mix in
                        Text(mix.uppercased()).tag(mix)
                    }
                }
                .pickerStyle(.segmented)

                if !modelChoices.isEmpty {
                    HStack(spacing: 8) {
                        Text("MODEL")
                            .font(PixelTheme.mono(9, weight: .bold))
                            .foregroundStyle(PixelTheme.textMuted)
                        Spacer()
                        Picker("Model", selection: $startModel) {
                            Text("Default").tag("")
                            ForEach(modelChoices, id: \.self) { m in
                                Text(m).tag(m)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(PixelTheme.textPrimary)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(PixelTheme.bg)
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                } else {
                    styledField("Model override (optional)", text: $startModel)
                }

                styledField("Folder (optional, default $HOME)", text: $startDir)

                if !suggestedFolders.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(suggestedFolders, id: \.self) { folder in
                                Button {
                                    startDir = folder
                                } label: {
                                    Text((folder as NSString).lastPathComponent)
                                        .font(PixelTheme.mono(9, weight: .bold))
                                        .foregroundStyle(PixelTheme.textPrimary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 3)
                                        .background(PixelTheme.roomProject)
                                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                HStack {
                    Spacer()
                    PixelButton("START TEAM", icon: .play, tone: .accent(PixelTheme.gold), isDisabled: busy) {
                        let cleanModel = startModel.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cleanDir = startDir.trimmingCharacters(in: .whitespacesAndNewlines)
                        Task {
                            await runAction("start", args: TeamActionArgs(
                                model: cleanModel.isEmpty ? nil : cleanModel,
                                workers: startWorkers,
                                mix: startMix,
                                dir: cleanDir.isEmpty ? nil : cleanDir
                            ))
                        }
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func styledField(_ placeholder: String, text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(PixelTheme.mono(10, weight: .regular))
            .foregroundStyle(PixelTheme.textPrimary)
            .padding(8)
            .background(PixelTheme.bg)
            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
            .autocorrectionDisabled()
    }

    private func models(for cli: String, including current: String = "") -> [String] {
        let key = cli.lowercased()
        let fallback: [String]
        switch key {
        case "agy": fallback = ["gemini-4-hydrogen-low", "gemini-4-hydrogen-high"]
        case "codex": fallback = ["gpt-6-luna"]
        default: fallback = ["haiku", "sonnet", "opus"]
        }
        let remote = client.teamModels[key] ?? []
        var combined = remote.isEmpty ? fallback : remote
        let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, !combined.contains(trimmed) {
            combined.insert(trimmed, at: 0)
        }
        return combined
    }

    private func syncDefaults() {
        if addModel.isEmpty {
            addModel = models(for: addCli).first ?? ""
        }
        if startDir.isEmpty, let firstFolder = suggestedFolders.first {
            startDir = firstFolder
        }
    }

    @discardableResult
    private func runAction(_ action: String, args: TeamActionArgs) async -> Bool {
        busy = true
        defer { busy = false }
        let ok = await client.teamAction(machine: client.status?.machine, action: action, args: args)
        let msg = client.lastDeliveryMessage ?? (ok ? "Team \(action) sent" : "Team \(action) failed")
        feedback = (ok, msg)
        return ok
    }
}
