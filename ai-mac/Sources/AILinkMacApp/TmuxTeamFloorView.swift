import AppKit
import SwiftUI
import AILinkMacCore

/// Reusable right-side drawer for a tmux pane inside a Studio floor:
/// CHAT / SCREEN toggle (1.5 s live capture when visible + app focused),
/// 9-key phone-parity nudge row, slash chips, and member menu (Rename / Model / Send home).
public struct TmuxPaneDrawerView: View {
    @ObservedObject public var monitor: LinkMonitor
    public let member: TmuxMember
    public var roomId: String = ""
    public let onClose: () -> Void
    public var onStatus: (String) -> Void = { _ in }

    @FocusState private var isChatFocused: Bool

    private enum DrawerMode: String, CaseIterable {
        case chat = "CHAT"
        case screen = "SCREEN"
    }

    @State private var draftMessage: String = ""
    @State private var sentPromptsByPane: [String: [String]] = [:]
    @State private var drawerMode: DrawerMode = .chat
    @State private var screenText: String = ""
    @State private var isDrawerVisible: Bool = false
    @State private var appIsActive: Bool = NSApp.isActive
    @State private var isSendingCommand: Bool = false
    @State private var renaming: Bool = false
    @State private var renameDraft: String = ""
    @State private var confirmingRemove: Bool = false
    @State private var addingDepartment: Bool = false
    @State private var newDepartmentDraft: String = ""

    public init(
        monitor: LinkMonitor,
        member: TmuxMember,
        roomId: String = "",
        onClose: @escaping () -> Void,
        onStatus: @escaping (String) -> Void = { _ in }
    ) {
        self.monitor = monitor
        self.member = member
        self.roomId = roomId
        self.onClose = onClose
        self.onStatus = onStatus
    }

    private var effectiveRoomId: String {
        if !roomId.isEmpty { return roomId }
        return monitor.selectedRoomId ?? monitor.officeRooms.first?.id ?? ""
    }

    private var screenPollKey: String {
        "\(member.pane)|\(drawerMode.rawValue)|\(isDrawerVisible)|\(appIsActive)"
    }

    public var body: some View {
        let bot = PixelBotKind(kindString: member.cli)
        let stateLower = member.state.lowercased()
        let isWorking = stateLower == "working"
        let prompts = sentPromptsByPane[member.pane] ?? []
        let latestReply = Self.cleanLatestReply(from: monitor.terminalText)
        let latestScreen = screenText.isEmpty ? Self.cleanScreenText(from: monitor.terminalText) : screenText
        let modelDisplay = member.model.isEmpty ? "default" : member.model

        PixelCard(borderColor: PixelTheme.border, padding: 0) {
            VStack(spacing: 0) {
                // Header
                HStack(spacing: 8) {
                    PixelSpriteView(
                        kind: bot,
                        state: Self.botState(for: member.state),
                        pixelSize: 2
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(member.name)
                                .font(PixelTheme.mono(12, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                                .lineLimit(1)
                            PixelBadge(member.session.isEmpty ? "TMUX" : "TMUX · \(member.session)", color: PixelTheme.sky)
                            PixelBadge(member.cli, color: bot.accentColor)
                            if let dept = monitor.tmuxDepartment(for: member.name) {
                                PixelBadge(dept, color: WalkDepartmentLayout.zoneColor(for: dept))
                            }
                        }
                        Text("model: \(modelDisplay) · \(member.session.isEmpty ? member.pane : "\(member.session) \(member.pane)")")
                            .font(PixelTheme.mono(9, weight: .medium))
                            .foregroundStyle(PixelTheme.textMuted)
                            .lineLimit(1)
                    }

                    Spacer()

                    PixelBadge(stateLower.uppercased(), color: Self.stateColor(member.state), filled: isWorking || stateLower == "waiting")

                    Menu {
                        memberMenuItems
                    } label: {
                        Text("⋯")
                            .font(PixelTheme.mono(11, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(PixelTheme.surface)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("Member actions")

                    PixelButton("×", tone: .neutral) {
                        monitor.tmuxWatch(pane: nil)
                        onClose()
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(PixelTheme.roomProject.opacity(0.65))

                Rectangle().fill(PixelTheme.border).frame(height: 2)

                // CHAT / SCREEN segmented toggle
                HStack(spacing: 6) {
                    ForEach(DrawerMode.allCases, id: \.self) { mode in
                        let active = drawerMode == mode
                        Button {
                            Sfx.play(.click)
                            drawerMode = mode
                            if mode == .screen {
                                refreshScreenOnce()
                            }
                        } label: {
                            Text(mode.rawValue)
                                .font(PixelTheme.mono(9.5, weight: .bold))
                                .tracking(0.5)
                                .foregroundStyle(active ? PixelTheme.ink : PixelTheme.textPrimary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(active ? PixelTheme.gold : PixelTheme.surface)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()

                    if drawerMode == .screen {
                        Text(appIsActive ? "LIVE · 1.5S" : "PAUSED")
                            .font(PixelTheme.mono(8.5, weight: .bold))
                            .foregroundStyle(appIsActive ? PixelTheme.mint : PixelTheme.textMuted)
                        Button {
                            Sfx.play(.click)
                            refreshScreenOnce()
                        } label: {
                            PixelIcon(kind: .refresh, color: PixelTheme.textMuted, pixelSize: 1.4)
                        }
                        .buttonStyle(.plain)
                        .help("Refresh screen capture")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(PixelTheme.surface)

                Rectangle().fill(PixelTheme.border).frame(height: 1.5)

                // Reply / Screen body
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            if drawerMode == .chat, !prompts.isEmpty {
                                ForEach(Array(prompts.suffix(3).enumerated()), id: \.offset) { _, prompt in
                                    HStack {
                                        Spacer(minLength: 24)
                                        Text(prompt)
                                            .font(.system(size: 12, weight: .regular, design: .rounded))
                                            .foregroundStyle(PixelTheme.textPrimary)
                                            .textSelection(.enabled)
                                            .padding(8)
                                            .background(PixelTheme.surfaceHover)
                                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                                    }
                                }
                            }

                            if drawerMode == .screen {
                                if latestScreen.isEmpty {
                                    Text("Waiting for screen capture from \(member.pane)…")
                                        .font(PixelTheme.mono(10, weight: .regular))
                                        .foregroundStyle(PixelTheme.textMuted)
                                        .frame(maxWidth: .infinity, alignment: .center)
                                        .padding(.vertical, 16)
                                } else {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Text("\(member.name.uppercased()) · SCREEN (60 LINES)")
                                                .font(PixelTheme.mono(8.5, weight: .bold))
                                                .foregroundStyle(PixelTheme.textMuted)
                                            Spacer()
                                            Text(member.pane)
                                                .font(PixelTheme.mono(8.5, weight: .bold))
                                                .foregroundStyle(PixelTheme.sky)
                                        }
                                        Text(latestScreen)
                                            .font(PixelTheme.mono(10.5, weight: .regular))
                                            .foregroundStyle(PixelTheme.textPrimary)
                                            .textSelection(.enabled)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .padding(10)
                                    .background(PixelTheme.surface)
                                    .overlay(alignment: .leading) {
                                        Rectangle().fill(PixelTheme.sky).frame(width: 4)
                                    }
                                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                                }
                            } else if latestReply.isEmpty {
                                Text(isWorking ? "\(member.name) is working…" : "Waiting for output from \(member.pane)…")
                                    .font(PixelTheme.mono(10, weight: .regular))
                                    .foregroundStyle(PixelTheme.textMuted)
                                    .frame(maxWidth: .infinity, alignment: .center)
                                    .padding(.vertical, 16)
                            } else {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("\(member.name.uppercased()) · LATEST")
                                        .font(PixelTheme.mono(8.5, weight: .bold))
                                        .foregroundStyle(PixelTheme.textMuted)
                                    ChatText(text: latestReply, size: 12.5)
                                        .foregroundStyle(PixelTheme.textPrimary)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .padding(10)
                                .background(PixelTheme.surface)
                                .overlay(alignment: .leading) {
                                    Rectangle().fill(bot.accentColor).frame(width: 4)
                                }
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                            }

                            if isWorking || isSendingCommand {
                                HStack(spacing: 6) {
                                    if isSendingCommand {
                                        ProgressView()
                                            .controlSize(.small)
                                        Text("Sending command…")
                                            .font(PixelTheme.mono(10, weight: .bold))
                                            .foregroundStyle(PixelTheme.ink)
                                    } else {
                                        PixelSpriteView(kind: bot, state: .working, pixelSize: 1.5)
                                        Text("\(member.name) is working…")
                                            .font(PixelTheme.mono(10, weight: .bold))
                                            .foregroundStyle(PixelTheme.ink)
                                    }
                                }
                                .padding(8)
                                .background(PixelTheme.roomHR)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                            }

                            Color.clear
                                .frame(height: 1)
                                .id("drawer-bottom")
                        }
                        .padding(10)
                    }
                    .onChange(of: latestScreen) { _, _ in
                        if drawerMode == .screen {
                            proxy.scrollTo("drawer-bottom", anchor: .bottom)
                        }
                    }
                }
                .background(PixelTheme.bg)

                Rectangle().fill(PixelTheme.border).frame(height: 2)

                tmuxQuickChips

                Rectangle().fill(PixelTheme.border).frame(height: 1)

                HStack(spacing: 6) {
                    TextField("Message, /cmd, or !sh…", text: $draftMessage)
                        .textFieldStyle(.plain)
                        .font(PixelTheme.mono(11, weight: .regular))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .focused($isChatFocused)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .background(PixelTheme.bg)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                        .onSubmit {
                            sendDraft()
                        }

                    PixelButton("SEND", icon: .play, tone: .accent(PixelTheme.mint)) {
                        sendDraft()
                    }
                    .disabled(draftMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(8)
                .background(PixelTheme.surface)
            }
        }
        .onAppear {
            isDrawerVisible = true
            appIsActive = NSApp.isActive
            monitor.tmuxWatch(pane: member.pane)
            if drawerMode == .screen {
                refreshScreenOnce()
            }
            DispatchQueue.main.async {
                isChatFocused = true
            }
        }
        .onChange(of: member.pane) { _, nextPane in
            screenText = ""
            monitor.tmuxWatch(pane: nextPane)
            if drawerMode == .screen {
                refreshScreenOnce()
            }
        }
        .onDisappear {
            isDrawerVisible = false
            monitor.tmuxWatch(pane: nil)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            appIsActive = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            appIsActive = false
        }
        .task(id: screenPollKey) {
            guard drawerMode == .screen, isDrawerVisible, appIsActive else { return }
            let targetPane = member.pane
            while !Task.isCancelled {
                if let captured = await monitor.captureTmuxScreen(pane: targetPane, lines: 60) {
                    if !Task.isCancelled, member.pane == targetPane, drawerMode == .screen {
                        screenText = captured
                    }
                }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
        .alert("Rename Session", isPresented: $renaming) {
            TextField("Name", text: $renameDraft)
            Button("Save") {
                let next = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                if !next.isEmpty {
                    Task { @MainActor in
                        let ok = await monitor.tmuxRename(pane: member.pane, name: next)
                        onStatus(ok ? "Renamed to \(next)" : "Rename failed")
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(
            "Send \(member.name) home?",
            isPresented: $confirmingRemove,
            titleVisibility: .visible
        ) {
            Button("Send home", role: .destructive) {
                Task { @MainActor in
                    let res = await monitor.tmuxRemoveSession(pane: member.pane, role: member.role)
                    if res.ok {
                        onStatus("Sent \(member.name) home")
                        monitor.tmuxWatch(pane: nil)
                        onClose()
                    } else {
                        onStatus(res.reason)
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This closes tmux pane \(member.pane).")
        }
        .alert("New department", isPresented: $addingDepartment) {
            TextField("e.g. CORE, UI, TOOLS", text: $newDepartmentDraft)
            Button("Add") {
                assignDepartment(newDepartmentDraft, createIfMissing: true)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Adds the department to this studio (if missing) and assigns \(member.name).")
        }
    }

    private func assignDepartment(_ raw: String, createIfMissing: Bool = false) {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !clean.isEmpty else { return }
        let targetRoom = effectiveRoomId
        if createIfMissing, !targetRoom.isEmpty, !monitor.roomDepartments(targetRoom).contains(clean) {
            if !monitor.addDepartment(clean, toRoom: targetRoom) {
                onStatus(monitor.flashMessage ?? "Could not add \(clean)")
            }
        }
        monitor.setTmuxDepartment(name: member.name, department: clean)
        onStatus("\(member.name) → \(clean)")
    }

    @ViewBuilder
    private var memberMenuItems: some View {
        Button("Rename") {
            renameDraft = member.name
            renaming = true
        }

        let currentDept = monitor.tmuxDepartment(for: member.name) ?? FloorSeat.tmuxDepartment(for: member)
        let roomDepts = effectiveRoomId.isEmpty ? [] : monitor.roomDepartments(effectiveRoomId)
        let suggestedDept = monitor.tmuxDepartment(for: member.name) == nil ? LinkMonitor.suggestedTmuxDepartment(for: member.name) : nil
        Menu("Department") {
            ForEach(roomDepts, id: \.self) { dept in
                Button {
                    assignDepartment(dept, createIfMissing: false)
                } label: {
                    Text(currentDept == dept ? "✓ \(dept)" : dept)
                }
            }
            if let suggestedDept, !roomDepts.contains(suggestedDept) {
                Divider()
                Button("Suggested: \(suggestedDept)") {
                    assignDepartment(suggestedDept, createIfMissing: true)
                }
            }
            Divider()
            Button("New department…") {
                newDepartmentDraft = suggestedDept ?? ""
                addingDepartment = true
            }
        }

        let models = monitor.teamModels[member.cli.lowercased()] ?? []
        if !models.isEmpty {
            Menu("Model") {
                ForEach(models, id: \.self) { m in
                    Button(m) {
                        Task { @MainActor in
                            let res = await monitor.tmuxSetModel(pane: member.pane, model: m)
                            onStatus(res.ok ? "\(member.name) → \(m)" : res.reason)
                        }
                    }
                }
            }
        }

        if LinkMonitor.tmuxCanRemove(role: member.role) {
            Divider()
            Button("Send home", role: .destructive) {
                confirmingRemove = true
            }
        }
    }

    private var tmuxQuickChips: some View {
        let slashChips = ["/compact", "/clear", "/model", "/cost"]
        let isWaiting = member.state.lowercased() == "waiting"
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(LinkMonitor.TmuxNudgeAction.allCases) { action in
                    let isDanger = action == .ctrlC
                    let isApprove = action == .yes && isWaiting
                    let bg: Color = isDanger ? PixelTheme.crimson : (isApprove ? PixelTheme.gold : PixelTheme.surfaceHover)
                    let fg: Color = (isDanger || isApprove) ? PixelTheme.ink : PixelTheme.textPrimary
                    Button {
                        Sfx.play(.click)
                        monitor.tmuxNudge(pane: member.pane, action: action) {
                            refreshScreenOnce()
                        }
                        isChatFocused = true
                    } label: {
                        Text(action.label)
                            .font(PixelTheme.mono(9.5, weight: .bold))
                            .foregroundStyle(fg)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(bg)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                    .help("Send \(action.label) to \(member.pane)")
                }

                Rectangle()
                    .fill(PixelTheme.border)
                    .frame(width: 1, height: 14)
                    .padding(.horizontal, 2)

                ForEach(slashChips, id: \.self) { chip in
                    Button {
                        sendCommand(chip)
                    } label: {
                        Text(chip)
                            .font(PixelTheme.mono(9.5, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(PixelTheme.bg)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
        }
        .background(PixelTheme.surface)
    }

    private func refreshScreenOnce() {
        let targetPane = member.pane
        Task { @MainActor in
            if let captured = await monitor.captureTmuxScreen(pane: targetPane, lines: 60),
               member.pane == targetPane {
                screenText = captured
            }
        }
    }

    private func sendCommand(_ clean: String) {
        sentPromptsByPane[member.pane, default: []].append(clean)
        Sfx.play(.typing)
        drawerMode = .screen
        isSendingCommand = true
        monitor.tmuxCommand(pane: member.pane, text: clean)
        isChatFocused = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 650_000_000)
            isSendingCommand = false
            refreshScreenOnce()
        }
    }

    private func sendDraft() {
        let clean = draftMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        draftMessage = ""
        if clean.hasPrefix("/") || clean.hasPrefix("!") {
            sendCommand(clean)
            return
        }
        drawerMode = .chat
        sentPromptsByPane[member.pane, default: []].append(clean)
        Sfx.play(.typing)
        monitor.tmuxSend(pane: member.pane, text: clean)
        isChatFocused = true
    }

    static func cleanScreenText(from raw: String) -> String {
        LinkMonitor.cleanScreenCapture(raw, maxLines: 60)
    }

    static func botState(for state: String) -> PixelBotState {
        switch state.lowercased() {
        case "working": return .working
        case "waiting": return .waiting
        default: return .idle
        }
    }

    static func stateColor(_ state: String) -> Color {
        switch state.lowercased() {
        case "working": return PixelTheme.gold
        case "waiting": return PixelTheme.crimson
        case "idle": return PixelTheme.mint
        default: return PixelTheme.textMuted
        }
    }

    static func cleanLatestReply(from raw: String) -> String {
        let clean = ANSIParser.strip(raw)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "")
        let boxChars = CharacterSet(charactersIn: "─━═│┃┌┐└┘├┤┬┴┼╭╮╰╯▄▀█▌▐░▒▓ ")
        let spinnerLeading = CharacterSet(charactersIn: "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏✳✻✽✶✢⏳")

        var filtered: [String] = []
        for rawLine in clean.components(separatedBy: "\n") {
            var line = rawLine
            let t0 = line.trimmingCharacters(in: .whitespaces)
            if t0.hasPrefix("│") && t0.hasSuffix("│") && t0.count >= 2 {
                line = String(t0.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
            }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                filtered.append("")
                continue
            }
            if trimmed.unicodeScalars.allSatisfy({ boxChars.contains($0) }) { continue }
            if trimmed == "❯" || trimmed == "›" || trimmed == ">" || trimmed == "│" { continue }
            let lower = trimmed.lowercased()
            if lower.contains("? for shortcuts")
                || lower.contains("press up to edit")
                || lower.contains("bypass permissions")
                || lower.contains("esc to interrupt")
                || lower.contains("shift+tab")
                || lower.contains("context left")
                || lower.hasPrefix("← for agents")
                || lower.hasPrefix("└ tip:")
                || lower.hasPrefix("tip:")
                || lower.contains("ctrl+c")
                || lower.contains("ctrl+r") {
                continue
            }
            if let first = trimmed.unicodeScalars.first, spinnerLeading.contains(first) {
                let afterSpinner = String(trimmed.unicodeScalars.dropFirst()).trimmingCharacters(in: .whitespaces)
                if afterSpinner.isEmpty || afterSpinner.hasSuffix("…") || afterSpinner.hasSuffix("...") || lower.contains("thinking") || lower.contains("working") {
                    continue
                }
            }
            filtered.append(line)
        }

        if let lastPromptIdx = filtered.lastIndex(where: {
            let t = $0.trimmingCharacters(in: .whitespaces)
            return (t.hasPrefix("❯ ") || t.hasPrefix("› ") || t.hasPrefix("> ")) && t.count > 2
        }) {
            let after = Array(filtered.dropFirst(lastPromptIdx + 1))
                .drop(while: { $0.trimmingCharacters(in: .whitespaces).isEmpty })
                .reversed()
                .drop(while: { $0.trimmingCharacters(in: .whitespaces).isEmpty })
                .reversed()
            if !after.isEmpty {
                return Array(after.suffix(50)).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        let trimmed = filtered
            .drop(while: { $0.trimmingCharacters(in: .whitespaces).isEmpty })
            .reversed()
            .drop(while: { $0.trimmingCharacters(in: .whitespaces).isEmpty })
            .reversed()
        return Array(trimmed.suffix(50)).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - New Tmux Session Sheet

public struct NewTmuxSessionSheet: View {
    @ObservedObject public var monitor: LinkMonitor
    public var defaultFolder: String = ""
    public let onCreated: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    private let clis = ["claude", "codex", "agy"]
    @State private var selectedCLI: String = "claude"
    @State private var selectedAccount: String = "default"
    @State private var folder: String = ""
    @State private var model: String = ""
    @State private var name: String = ""
    @State private var isCreating: Bool = false
    @State private var errorMessage: String? = nil

    public init(
        monitor: LinkMonitor,
        defaultFolder: String = "",
        onCreated: @escaping (String) -> Void
    ) {
        self.monitor = monitor
        self.defaultFolder = defaultFolder
        self.onCreated = onCreated
    }

    private var accountOptions: [UsageAccount] {
        monitor.accounts.filter { $0.cli.lowercased() == selectedCLI }
    }

    private var modelSuggestions: [String] {
        monitor.teamModels[selectedCLI] ?? []
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("NEW TMUX SESSION")
                    .font(PixelTheme.mono(13, weight: .heavy))
                    .tracking(0.8)
                    .foregroundStyle(PixelTheme.textPrimary)
                Spacer()
                PixelButton("×", tone: .neutral) {
                    dismiss()
                }
            }

            Rectangle().fill(PixelTheme.border).frame(height: 2)

            VStack(alignment: .leading, spacing: 5) {
                Text("CLI")
                    .font(PixelTheme.mono(10, weight: .bold))
                    .foregroundStyle(PixelTheme.textPrimary)
                HStack(spacing: 8) {
                    ForEach(clis, id: \.self) { cli in
                        let active = selectedCLI == cli
                        let accent = PixelBotKind(kindString: cli).accentColor
                        Button {
                            selectedCLI = cli
                            selectedAccount = "default"
                            model = ""
                        } label: {
                            HStack(spacing: 6) {
                                PixelSpriteView(kind: PixelBotKind(kindString: cli), state: .idle, pixelSize: 1.5)
                                Text(cli.uppercased())
                                    .font(PixelTheme.mono(10, weight: .bold))
                                    .foregroundStyle(active ? PixelTheme.ink : PixelTheme.textPrimary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity)
                            .background(active ? accent : PixelTheme.surface)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: active ? 2 : 1.5))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("ACCOUNT")
                    .font(PixelTheme.mono(10, weight: .bold))
                    .foregroundStyle(PixelTheme.textPrimary)
                Picker("Account", selection: $selectedAccount) {
                    Text("Default").tag("default")
                    ForEach(accountOptions) { acc in
                        Text(acc.displayName.isEmpty ? acc.account : acc.displayName)
                            .tag(acc.account)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            FolderPicker(
                title: "Folder",
                folder: $folder,
                recent: monitor.recentFolders
            )

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("MODEL (OPTIONAL)")
                        .font(PixelTheme.mono(10, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                    TextField("default", text: $model)
                        .textFieldStyle(.plain)
                        .font(PixelTheme.mono(11, weight: .regular))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(PixelTheme.surface)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("NAME (OPTIONAL)")
                        .font(PixelTheme.mono(10, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                    TextField("auto", text: $name)
                        .textFieldStyle(.plain)
                        .font(PixelTheme.mono(11, weight: .regular))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(PixelTheme.surface)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                }
            }

            if !modelSuggestions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(modelSuggestions.prefix(6), id: \.self) { m in
                            Button {
                                model = m
                            } label: {
                                Text(m)
                                    .font(PixelTheme.mono(9, weight: .bold))
                                    .foregroundStyle(model == m ? PixelTheme.ink : PixelTheme.textPrimary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(model == m ? PixelTheme.gold : PixelTheme.surface)
                                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            if let errorMessage, !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(PixelTheme.mono(9.5, weight: .bold))
                    .foregroundStyle(PixelTheme.crimson)
            }

            Spacer(minLength: 4)

            HStack {
                PixelButton("CANCEL", tone: .neutral) {
                    dismiss()
                }
                Spacer()
                if isCreating {
                    ProgressView().controlSize(.small)
                }
                PixelButton(
                    isCreating ? "OPENING…" : "CREATE SESSION",
                    icon: .plus,
                    tone: .accent(PixelTheme.mint),
                    isDisabled: isCreating
                ) {
                    createSession()
                }
            }
        }
        .padding(16)
        .frame(width: 460)
        .background(PixelTheme.bg)
        .onAppear {
            if folder.isEmpty {
                if !defaultFolder.isEmpty {
                    folder = defaultFolder
                } else {
                    folder = monitor.recentFolders.first ?? FileManager.default.homeDirectoryForCurrentUser.path
                }
            }
        }
    }

    private func createSession() {
        isCreating = true
        errorMessage = nil
        let targetDir = folder.trimmingCharacters(in: .whitespacesAndNewlines)
        let dir = targetDir.isEmpty ? FileManager.default.homeDirectoryForCurrentUser.path : targetDir
        let cli = selectedCLI
        let acct = selectedAccount
        let m = model
        let n = name
        Task { @MainActor in
            let res = await monitor.tmuxAddSession(cli: cli, dir: dir, model: m, name: n, account: acct)
            isCreating = false
            if res.ok {
                onCreated("Opened \(cli.uppercased()) pane")
                dismiss()
            } else {
                errorMessage = res.reason.isEmpty ? "Failed to open tmux session." : res.reason
            }
        }
    }
}
