import AppKit
import SwiftUI
import AILinkMacCore

public struct TmuxWorkspaceView: View {
    @ObservedObject public var monitor: LinkMonitor

    @AppStorage("tmuxUiMode") private var uiModeRaw: String = UiMode.grid.rawValue
    @AppStorage("tmuxFontSize") private var fontSize: Double = 11
    @AppStorage("tmuxDarkTheme") private var darkTheme: Bool = true

    @State private var selectedSession: String = ""
    @State private var activePane: String = ""
    @State private var zoomedPane: String? = nil

    @State private var showNewSessionPopover = false
    @State private var newSessionName = ""
    @State private var newSessionFolder = FileManager.default.homeDirectoryForCurrentUser.path

    @State private var renamingPane: String? = nil
    @State private var renameDraft = ""
    @State private var confirmKillPane: String? = nil

    @State private var commandDraft = ""
    @State private var statusMessage: String? = nil

    private enum UiMode: String, CaseIterable {
        case grid = "GRID"
        case focus = "FOCUS"
        case split = "SPLIT"
    }

    private static let fontSizes: [Double] = [10, 11, 12, 14]
    private static let tmuxLayouts: [(label: String, arg: String)] = [
        ("TILED", "tiled"),
        ("MAIN-V", "main-vertical"),
        ("EVEN-H", "even-horizontal"),
        ("EVEN-V", "even-vertical"),
    ]
    private static let quickKeys: [(label: String, key: String, isCommand: Bool)] = [
        ("Esc", "Escape", false),
        ("C-c", "C-c", false),
        ("Tab", "Tab", false),
        ("↑", "Up", false),
        ("↓", "Down", false),
        ("←", "Left", false),
        ("→", "Right", false),
        ("Enter", "Enter", false),
        ("/clear", "/clear", true),
        ("/compact", "/compact", true),
        ("/model", "/model", true),
    ]

    public init(monitor: LinkMonitor) {
        self.monitor = monitor
    }

    private var uiMode: UiMode {
        UiMode(rawValue: uiModeRaw) ?? .grid
    }

    private var sessions: [String] {
        monitor.tmuxSessions
    }

    private var currentSession: String {
        if sessions.contains(selectedSession) { return selectedSession }
        return sessions.first ?? ""
    }

    private var sessionMembers: [TmuxMember] {
        let s = currentSession
        guard !s.isEmpty else { return [] }
        return monitor.tmuxTeam.filter { $0.session == s }
    }

    private var activeMember: TmuxMember? {
        sessionMembers.first(where: { $0.pane == activePane }) ?? sessionMembers.first
    }

    private var termBg: Color {
        darkTheme ? Color(hex: 0x161224) : PixelTheme.surface
    }

    private var termFg: Color {
        darkTheme ? Color(hex: 0xECE7F8) : PixelTheme.textPrimary
    }

    private var pollSignature: String {
        sessionMembers.map(\.pane).joined(separator: ",")
    }

    public var body: some View {
        VStack(spacing: 0) {
            topBar

            Rectangle().fill(PixelTheme.border).frame(height: 2)

            if let msg = statusMessage, !msg.isEmpty {
                HStack(spacing: 6) {
                    Text(msg)
                        .font(PixelTheme.mono(10, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .lineLimit(1)
                    Spacer()
                    Button("×") { statusMessage = nil }
                        .buttonStyle(.plain)
                        .font(PixelTheme.mono(11, weight: .bold))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(PixelTheme.roomHR)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(PixelTheme.border).frame(height: 1)
                }
            }

            paneArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(PixelTheme.bg)

            Rectangle().fill(PixelTheme.border).frame(height: 2)

            bottomBar
        }
        .background(PixelTheme.bg)
        .onAppear {
            syncSelection()
            restartPolling()
        }
        .onChange(of: pollSignature) { _, _ in
            syncSelection()
            restartPolling()
        }
        .onChange(of: sessions) { _, _ in
            syncSelection()
        }
        .onDisappear {
            monitor.stopTmuxWorkspacePolling()
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // Session pills
                HStack(spacing: 4) {
                    ForEach(sessions, id: \.self) { session in
                        let selected = session == currentSession
                        PixelButton(session, tone: selected ? .accent(PixelTheme.sky) : .neutral) {
                            selectedSession = session
                            zoomedPane = nil
                            activePane = monitor.tmuxTeam.first(where: { $0.session == session })?.pane ?? ""
                        }
                    }
                    PixelButton("+ SESSION", tone: .accent(PixelTheme.mint)) {
                        newSessionName = ""
                        if newSessionFolder.isEmpty {
                            newSessionFolder = FileManager.default.homeDirectoryForCurrentUser.path
                        }
                        showNewSessionPopover = true
                    }
                    .popover(isPresented: $showNewSessionPopover, arrowEdge: .bottom) {
                        newSessionPopover
                    }
                }

                dividerBar

                // UI mode picker
                HStack(spacing: 3) {
                    ForEach(UiMode.allCases, id: \.self) { mode in
                        PixelButton(mode.rawValue, tone: uiMode == mode ? .accent(PixelTheme.gold) : .neutral) {
                            uiModeRaw = mode.rawValue
                            if mode != .focus { zoomedPane = nil }
                        }
                    }
                }

                dividerBar

                // Font size picker
                HStack(spacing: 2) {
                    ForEach(Self.fontSizes, id: \.self) { sz in
                        let isSel = Int(fontSize) == Int(sz)
                        PixelButton("\(Int(sz))pt", tone: isSel ? .accent(PixelTheme.lavender) : .neutral) {
                            fontSize = sz
                        }
                    }
                }

                dividerBar

                // Terminal theme toggle
                PixelButton(darkTheme ? "DARK" : "OFFICE", tone: darkTheme ? .accent(Color(hex: 0x3E335E)) : .neutral) {
                    darkTheme.toggle()
                }
                .help("Toggle terminal background between dark (0x161224) and office surface")

                dividerBar

                // Tmux layout buttons
                HStack(spacing: 3) {
                    ForEach(Self.tmuxLayouts, id: \.arg) { item in
                        PixelButton(item.label, tone: .neutral) {
                            let s = currentSession
                            guard !s.isEmpty else { return }
                            Task {
                                let ok = await monitor.tmuxSelectLayout(session: s, layout: item.arg)
                                statusMessage = ok ? "Layout \(item.label) applied to \(s)" : "Failed to apply layout \(item.label)"
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .background(PixelTheme.roomServer.opacity(0.65))
    }

    private var dividerBar: some View {
        Rectangle()
            .fill(PixelTheme.border.opacity(0.4))
            .frame(width: 1, height: 20)
    }

    private var newSessionPopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("NEW TMUX SESSION")
                .font(PixelTheme.mono(11, weight: .heavy))
                .foregroundStyle(PixelTheme.textPrimary)

            TextField("Session name (e.g. work)", text: $newSessionName)
                .textFieldStyle(.plain)
                .font(PixelTheme.mono(11))
                .padding(6)
                .background(PixelTheme.surface)
                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))

            TextField("Folder path", text: $newSessionFolder)
                .textFieldStyle(.plain)
                .font(PixelTheme.mono(10))
                .padding(6)
                .background(PixelTheme.surface)
                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))

            HStack {
                Spacer()
                PixelButton("CANCEL", tone: .neutral) {
                    showNewSessionPopover = false
                }
                PixelButton("CREATE", tone: .accent(PixelTheme.mint)) {
                    let name = newSessionName.trimmingCharacters(in: .whitespacesAndNewlines)
                    let folder = newSessionFolder.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else { return }
                    showNewSessionPopover = false
                    Task {
                        let ok = await monitor.tmuxNewSession(name: name, folder: folder)
                        statusMessage = ok ? "Created session \(name)" : "Could not create session \(name)"
                        if ok { selectedSession = name }
                        monitor.refreshNow()
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 300)
        .background(PixelTheme.bg)
    }

    // MARK: - Pane Area

    @ViewBuilder
    private var paneArea: some View {
        let members = sessionMembers
        if members.isEmpty {
            VStack(spacing: 10) {
                Text("NO ACTIVE TMUX PANES")
                    .font(PixelTheme.mono(13, weight: .heavy))
                    .foregroundStyle(PixelTheme.textPrimary)
                Text("Start a tmux session or click + SESSION above.")
                    .font(PixelTheme.mono(11))
                    .foregroundStyle(PixelTheme.textMuted)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let z = zoomedPane, let zoomed = members.first(where: { $0.pane == z }) {
            paneCard(for: zoomed, in: members)
                .padding(10)
        } else {
            switch uiMode {
            case .focus:
                if let focused = activeMember {
                    paneCard(for: focused, in: members)
                        .padding(10)
                }
            case .split:
                HStack(spacing: 8) {
                    if let primary = activeMember {
                        paneCard(for: primary, in: members)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        let others = members.filter { $0.pane != primary.pane }
                        if !others.isEmpty {
                            VStack(spacing: 8) {
                                ForEach(others) { member in
                                    paneCard(for: member, in: members)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
                .padding(10)
            case .grid:
                let cols = members.count <= 1
                    ? [GridItem(.flexible(), spacing: 8)]
                    : [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
                ScrollView {
                    LazyVGrid(columns: cols, spacing: 8) {
                        ForEach(members) { member in
                            paneCard(for: member, in: members)
                                .frame(minHeight: 260, maxHeight: 420)
                        }
                    }
                    .padding(10)
                }
            }
        }
    }

    private func paneCard(for member: TmuxMember, in members: [TmuxMember]) -> some View {
        let isFocused = activeMember?.pane == member.pane
        let idx = members.firstIndex(where: { $0.pane == member.pane }) ?? 0
        let prevPane = members.count > 1 ? members[(idx - 1 + members.count) % members.count].pane : nil
        let nextPane = members.count > 1 ? members[(idx + 1) % members.count].pane : nil
        let capture = monitor.liveTmuxCaptures[member.pane] ?? ""
        let bot = PixelBotKind(kindString: member.cli)
        let isZoomed = zoomedPane == member.pane

        return VStack(spacing: 0) {
            // Card Header
            HStack(spacing: 5) {
                if renamingPane == member.pane {
                    TextField("Name", text: $renameDraft)
                        .textFieldStyle(.plain)
                        .font(PixelTheme.mono(10, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(PixelTheme.surface)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                        .frame(maxWidth: 120)
                        .onSubmit { commitRename(member.pane) }
                    PixelButton("OK", tone: .accent(PixelTheme.mint)) { commitRename(member.pane) }
                } else {
                    Text(member.name.isEmpty ? member.pane : member.name)
                        .font(PixelTheme.mono(11, weight: .heavy))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .lineLimit(1)
                    PixelBadge(member.role.uppercased(), color: bot.accentColor)
                    Text(member.pane)
                        .font(PixelTheme.mono(9, weight: .medium))
                        .foregroundStyle(PixelTheme.textMuted)
                    PixelBadge(
                        member.state.uppercased(),
                        color: stateColor(member.state),
                        filled: member.state.lowercased() == "waiting" || member.state.lowercased() == "working"
                    )
                }

                Spacer(minLength: 4)

                PixelButton(isZoomed ? "UNZOOM" : "ZOOM", tone: isZoomed ? .accent(PixelTheme.gold) : .neutral) {
                    activePane = member.pane
                    zoomedPane = isZoomed ? nil : member.pane
                }
                PixelButton("SPLIT V", tone: .neutral) {
                    Task {
                        let ok = await monitor.tmuxSplitPane(member.pane, horizontal: false)
                        statusMessage = ok ? "Split \(member.pane) vertically" : "Split V failed"
                        monitor.refreshNow()
                    }
                }
                PixelButton("SPLIT H", tone: .neutral) {
                    Task {
                        let ok = await monitor.tmuxSplitPane(member.pane, horizontal: true)
                        statusMessage = ok ? "Split \(member.pane) horizontally" : "Split H failed"
                        monitor.refreshNow()
                    }
                }
                if let prevPane {
                    PixelButton("◀", tone: .neutral) {
                        Task {
                            _ = await monitor.tmuxSwapPane(member.pane, with: prevPane)
                            monitor.refreshNow()
                        }
                    }
                    .help("Swap with previous pane")
                }
                if let nextPane {
                    PixelButton("▶", tone: .neutral) {
                        Task {
                            _ = await monitor.tmuxSwapPane(member.pane, with: nextPane)
                            monitor.refreshNow()
                        }
                    }
                    .help("Swap with next pane")
                }
                PixelButton("REN", tone: .neutral) {
                    renameDraft = member.name
                    renamingPane = member.pane
                }
                .help("Rename pane")

                if confirmKillPane == member.pane {
                    PixelButton("KILL?", tone: .danger) {
                        confirmKillPane = nil
                        Task {
                            let ok = await monitor.tmuxKillPane(member.pane)
                            statusMessage = ok ? "Killed pane \(member.pane)" : "Failed to kill \(member.pane)"
                            if zoomedPane == member.pane { zoomedPane = nil }
                            monitor.refreshNow()
                        }
                    }
                } else {
                    PixelButton("×", tone: .danger) {
                        confirmKillPane = member.pane
                    }
                    .help("Kill pane")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(isFocused ? PixelTheme.sky.opacity(0.28) : PixelTheme.bg)
            .overlay(alignment: .bottom) {
                Rectangle().fill(PixelTheme.border).frame(height: 1)
            }

            // Live ANSI Terminal Output
            ScrollViewReader { proxy in
                ScrollView([.vertical, .horizontal], showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(ANSIParser.attributed(capture))
                            .font(PixelTheme.mono(CGFloat(fontSize)))
                            .foregroundStyle(termFg)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                        Color.clear
                            .frame(height: 1)
                            .id("bottom-\(member.pane)")
                    }
                }
                .background(termBg)
                .onAppear {
                    proxy.scrollTo("bottom-\(member.pane)", anchor: .bottom)
                }
                .onChange(of: capture) { _, _ in
                    proxy.scrollTo("bottom-\(member.pane)", anchor: .bottom)
                }
            }
        }
        .overlay(
            Rectangle()
                .strokeBorder(isFocused ? PixelTheme.gold : PixelTheme.border, lineWidth: isFocused ? 2.5 : 1.5)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            activePane = member.pane
            if confirmKillPane != member.pane { confirmKillPane = nil }
        }
    }

    // MARK: - Bottom Bar

    private var bottomBar: some View {
        VStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    Text(activeMember.map { "ACTIVE: \($0.name.isEmpty ? $0.pane : $0.name) (\($0.pane))" } ?? "NO ACTIVE PANE")
                        .font(PixelTheme.mono(10, weight: .heavy))
                        .foregroundStyle(PixelTheme.textMuted)
                        .padding(.trailing, 4)

                    ForEach(Self.quickKeys, id: \.label) { qk in
                        PixelButton(qk.label, tone: qk.isCommand ? .accent(PixelTheme.lavender) : .neutral) {
                            guard let pane = activeMember?.pane else { return }
                            if qk.isCommand {
                                monitor.tmuxCommand(pane: pane, text: qk.key)
                            } else {
                                monitor.sendKey(pane, key: qk.key)
                            }
                        }
                        .disabled(activeMember == nil)
                    }
                }
                .padding(.horizontal, 10)
            }

            HStack(spacing: 6) {
                TextField("Send command or prompt to active pane…", text: $commandDraft)
                    .textFieldStyle(.plain)
                    .font(PixelTheme.mono(12))
                    .foregroundStyle(PixelTheme.textPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(PixelTheme.surface)
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                    .disabled(activeMember == nil)
                    .onSubmit { sendCommand() }

                PixelButton("SEND", tone: .accent(PixelTheme.mint)) {
                    sendCommand()
                }
                .disabled(activeMember == nil || commandDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 10)
        }
        .padding(.vertical, 8)
        .background(PixelTheme.roomServer.opacity(0.45))
    }

    // MARK: - Helpers

    private func sendCommand() {
        guard let pane = activeMember?.pane else { return }
        let text = commandDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        commandDraft = ""
        monitor.tmuxCommand(pane: pane, text: text)
    }

    private func commitRename(_ pane: String) {
        let name = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        renamingPane = nil
        guard !name.isEmpty else { return }
        Task {
            let ok = await monitor.tmuxRename(pane: pane, name: name)
            statusMessage = ok ? "Renamed \(pane) → \(name)" : "Rename failed for \(pane)"
            monitor.refreshNow()
        }
    }

    private func syncSelection() {
        if selectedSession.isEmpty || !sessions.contains(selectedSession) {
            selectedSession = sessions.first ?? ""
        }
        let members = sessionMembers
        if activePane.isEmpty || !members.contains(where: { $0.pane == activePane }) {
            activePane = members.first?.pane ?? ""
        }
        if let z = zoomedPane, !members.contains(where: { $0.pane == z }) {
            zoomedPane = nil
        }
    }

    private func restartPolling() {
        let panes = sessionMembers.map(\.pane)
        if panes.isEmpty {
            monitor.stopTmuxWorkspacePolling()
        } else {
            monitor.startTmuxWorkspacePolling(panes: panes)
        }
    }

    private func stateColor(_ state: String) -> Color {
        switch state.lowercased() {
        case "waiting": return PixelTheme.crimson
        case "working": return PixelTheme.gold
        default: return PixelTheme.mint
        }
    }
}
