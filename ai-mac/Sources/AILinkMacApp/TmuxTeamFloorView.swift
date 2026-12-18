import AppKit
import SwiftUI
import AILinkMacCore

/// Pixel office floor showing all active tmux team panes (host at an executive desk + worker desks)
/// with a right-side chat drawer for reading cleaned pane replies and sending messages.
public struct TmuxTeamFloorView: View {
    @ObservedObject public var monitor: LinkMonitor

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isChatFocused: Bool
    @AppStorage("tmuxTeamChatWidth") private var chatWidth: Double = 320

    @State private var selectedPane: String? = nil
    @State private var draftMessage: String = ""
    @State private var sentPromptsByPane: [String: [String]] = [:]
    @State private var showScreenAfterSlash: Bool = false
    @State private var isSendingCommand: Bool = false

    public init(monitor: LinkMonitor) {
        self.monitor = monitor
    }

    private var selectedMember: TmuxMember? {
        guard let pane = selectedPane else { return nil }
        return monitor.tmuxTeam.first(where: { $0.pane == pane })
    }

    private var hostMembers: [TmuxMember] {
        monitor.tmuxTeam.filter { $0.role.lowercased() == "host" }
    }

    private var nonHostMembers: [TmuxMember] {
        monitor.tmuxTeam.filter { $0.role.lowercased() != "host" }
    }

    private var workingCount: Int {
        monitor.tmuxTeam.filter { $0.state.lowercased() == "working" }.count
    }

    private var waitingCount: Int {
        monitor.tmuxTeam.filter { $0.state.lowercased() == "waiting" }.count
    }

    public var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                VStack(spacing: 10) {
                    actionBar
                    floorCard
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(14)
                .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)

                if let member = selectedMember {
                    let maxChat = max(260, round(geo.size.width - 320 - 8))
                    let effectiveWidth = round(min(maxChat, max(260, CGFloat(chatWidth))))

                    PixelVerticalDividerHandle(
                        width: $chatWidth,
                        range: 260...maxChat,
                        defaultWidth: 320,
                        dragSign: -1
                    )

                    chatDrawer(for: member)
                        .padding(.vertical, 14)
                        .padding(.trailing, 14)
                        .padding(.leading, 6)
                        .frame(width: effectiveWidth)
                        .frame(maxHeight: .infinity)
                }
            }
        }
        .background(PixelTheme.bg)
        .onChange(of: monitor.tmuxTeam) { _, members in
            if let pane = selectedPane, !members.contains(where: { $0.pane == pane }) {
                selectedPane = nil
                monitor.tmuxWatch(pane: nil)
            }
        }
        .onDisappear {
            monitor.tmuxWatch(pane: nil)
        }
    }

    // MARK: - Sub-Header Bar

    private var actionBar: some View {
        HStack(spacing: 8) {
            PixelIcon(kind: .room, color: PixelTheme.textPrimary, pixelSize: 1.75)
            Text("TMUX TEAM")
                .font(PixelTheme.mono(11, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(PixelTheme.textPrimary)

            PixelBadge("\(monitor.tmuxTeam.count) PANES", color: PixelTheme.textMuted)

            if workingCount > 0 {
                PixelBadge("\(workingCount) WORKING", color: PixelTheme.gold, filled: true)
            }
            if waitingCount > 0 {
                PixelBadge("\(waitingCount) WAITING", color: PixelTheme.crimson, filled: true)
            }

            if selectedMember == nil && !monitor.tmuxTeam.isEmpty {
                Text("CLICK A MEMBER TO CHAT")
                    .font(PixelTheme.mono(10, weight: .medium))
                    .foregroundStyle(PixelTheme.textMuted)
            }

            Spacer()

            PixelButton("REFRESH", icon: .refresh, tone: .neutral) {
                Sfx.play(.click)
                monitor.refreshTmuxTeam()
            }
        }
    }

    // MARK: - Pixel Office Floor

    private var floorCard: some View {
        PixelCard(borderColor: PixelTheme.border, padding: 0) {
            ZStack(alignment: .top) {
                // Wood-planked studio floor background + back wall
                VStack(spacing: 0) {
                    backWallStrip
                    Rectangle().fill(PixelTheme.border).frame(height: 2)
                    ZStack {
                        floorPlanksCanvas
                        if monitor.tmuxTeam.isEmpty {
                            emptyFloorView
                        } else {
                            ScrollView {
                                VStack(spacing: 18) {
                                    if !hostMembers.isEmpty {
                                        HStack(spacing: 16) {
                                            ForEach(hostMembers) { host in
                                                TmuxMemberDeskView(
                                                    member: host,
                                                    isHost: true,
                                                    isSelected: selectedPane == host.pane,
                                                    reduceMotion: reduceMotion
                                                ) {
                                                    selectMember(host)
                                                }
                                            }
                                        }
                                        .frame(maxWidth: .infinity)
                                    }

                                    if !nonHostMembers.isEmpty {
                                        LazyVGrid(
                                            columns: [GridItem(.adaptive(minimum: 156, maximum: 198), spacing: 14)],
                                            spacing: 16
                                        ) {
                                            ForEach(nonHostMembers) { member in
                                                TmuxMemberDeskView(
                                                    member: member,
                                                    isHost: false,
                                                    isSelected: selectedPane == member.pane,
                                                    reduceMotion: reduceMotion
                                                ) {
                                                    selectMember(member)
                                                }
                                            }
                                        }
                                    }
                                }
                                .padding(16)
                            }
                        }
                    }
                }
            }
        }
    }

    private var backWallStrip: some View {
        ZStack {
            PixelTheme.roomProject
            HStack(spacing: 28) {
                wallWindow
                Spacer()
                Text("TMUX STUDIO")
                    .font(PixelTheme.mono(9, weight: .bold))
                    .tracking(1)
                    .foregroundStyle(PixelTheme.textPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(PixelTheme.surface)
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                Spacer()
                wallWindow
            }
            .padding(.horizontal, 24)
        }
        .frame(height: 36)
    }

    private var wallWindow: some View {
        ZStack {
            Rectangle()
                .fill(PixelTheme.worldSky)
                .frame(width: 42, height: 20)
            Rectangle()
                .fill(PixelTheme.surface)
                .frame(width: 1.5, height: 20)
            Rectangle()
                .fill(PixelTheme.surface)
                .frame(width: 42, height: 1.5)
        }
        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
    }

    private var floorPlanksCanvas: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(PixelTheme.bg))
            let rowH: CGFloat = 24
            var y: CGFloat = rowH
            var row = 0
            while y < size.height {
                ctx.fill(
                    Path(CGRect(x: 0, y: y, width: size.width, height: 1)),
                    with: .color(PixelTheme.woodDark.opacity(0.22))
                )
                var x: CGFloat = (row % 2 == 0) ? 28 : 56
                while x < size.width {
                    ctx.fill(
                        Path(CGRect(x: x, y: y - rowH, width: 1, height: rowH)),
                        with: .color(PixelTheme.woodDark.opacity(0.16))
                    )
                    x += 68
                }
                y += rowH
                row += 1
            }
        }
    }

    private var emptyFloorView: some View {
        VStack(spacing: 8) {
            PixelSpriteView(kind: .agy, state: .idle, pixelSize: 3)
            Text("NO ACTIVE TMUX TEAM PANES")
                .font(PixelTheme.mono(11, weight: .bold))
                .foregroundStyle(PixelTheme.textPrimary)
            Text("Start a team from TEAM setup to populate this floor.")
                .font(PixelTheme.mono(10, weight: .regular))
                .foregroundStyle(PixelTheme.textMuted)
        }
        .padding(24)
    }

    private func selectMember(_ member: TmuxMember) {
        Sfx.play(.click)
        showScreenAfterSlash = false
        if selectedPane == member.pane {
            selectedPane = nil
            monitor.tmuxWatch(pane: nil)
        } else {
            selectedPane = member.pane
            monitor.tmuxWatch(pane: member.pane)
            DispatchQueue.main.async {
                isChatFocused = true
            }
        }
    }

    // MARK: - Right-Side Chat Drawer

    private func chatDrawer(for member: TmuxMember) -> some View {
        let bot = PixelBotKind(kindString: member.cli)
        let stateLower = member.state.lowercased()
        let isWorking = stateLower == "working"
        let prompts = sentPromptsByPane[member.pane] ?? []
        let latestReply = Self.cleanLatestReply(from: monitor.terminalText)
        let latestScreen = Self.cleanScreenText(from: monitor.terminalText)
        let modelDisplay = member.model.isEmpty ? "default" : member.model

        return PixelCard(borderColor: PixelTheme.border, padding: 0) {
            VStack(spacing: 0) {
                // Header
                VStack(alignment: .leading, spacing: 5) {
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
                                PixelBadge(member.cli, color: bot.accentColor)
                                if !member.role.isEmpty {
                                    PixelBadge(
                                        member.role.uppercased(),
                                        color: member.role.lowercased() == "host" ? PixelTheme.gold : PixelTheme.lavender
                                    )
                                }
                            }
                            Text("model: \(modelDisplay) · \(member.pane)")
                                .font(PixelTheme.mono(9, weight: .medium))
                                .foregroundStyle(PixelTheme.textMuted)
                                .lineLimit(1)
                        }

                        Spacer()

                        PixelBadge(stateLower.uppercased(), color: Self.stateColor(member.state), filled: isWorking || stateLower == "waiting")

                        PixelButton("×", tone: .neutral) {
                            selectedPane = nil
                            monitor.tmuxWatch(pane: nil)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(PixelTheme.roomProject.opacity(0.65))

                Rectangle().fill(PixelTheme.border).frame(height: 2)

                // Reply body
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if !prompts.isEmpty {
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

                        if showScreenAfterSlash, !latestScreen.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("\(member.name.uppercased()) · SCREEN")
                                        .font(PixelTheme.mono(8.5, weight: .bold))
                                        .foregroundStyle(PixelTheme.textMuted)
                                    Spacer()
                                    Button("REPLY VIEW") {
                                        showScreenAfterSlash = false
                                    }
                                    .buttonStyle(.plain)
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
                        } else if latestReply.isEmpty {
                            Text(isWorking ? "\(member.name) is working…" : "Waiting for output from \(member.pane)…")
                                .font(PixelTheme.mono(10, weight: .regular))
                                .foregroundStyle(PixelTheme.textMuted)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.vertical, 16)
                        } else {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("\(member.name.uppercased()) · LATEST")
                                        .font(PixelTheme.mono(8.5, weight: .bold))
                                        .foregroundStyle(PixelTheme.textMuted)
                                    Spacer()
                                    if !latestScreen.isEmpty {
                                        Button("SCREEN") {
                                            showScreenAfterSlash = true
                                        }
                                        .buttonStyle(.plain)
                                        .font(PixelTheme.mono(8.5, weight: .bold))
                                        .foregroundStyle(PixelTheme.textMuted)
                                    }
                                }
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
                                        .foregroundStyle(PixelTheme.textPrimary)
                                } else {
                                    PixelSpriteView(kind: bot, state: .working, pixelSize: 1.5)
                                    Text("\(member.name) is working…")
                                        .font(PixelTheme.mono(10, weight: .bold))
                                        .foregroundStyle(PixelTheme.textPrimary)
                                }
                            }
                            .padding(8)
                            .background(PixelTheme.roomHR)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                        }
                    }
                    .padding(10)
                }
                .background(PixelTheme.bg)

                Rectangle().fill(PixelTheme.border).frame(height: 2)

                // Quick command & key chips
                tmuxQuickChips(for: member)

                Rectangle().fill(PixelTheme.border).frame(height: 1)

                // Input bar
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
                            sendDraft(to: member)
                        }

                    PixelButton("SEND", icon: .play, tone: .accent(PixelTheme.mint)) {
                        sendDraft(to: member)
                    }
                    .disabled(draftMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(8)
                .background(PixelTheme.surface)
            }
        }
    }

    private func tmuxQuickChips(for member: TmuxMember) -> some View {
        let slashChips = ["/compact", "/clear", "/model", "/cost"]
        let keyChips: [(label: String, key: String)] = [
            ("Esc", "Escape"),
            ("Enter", "Enter"),
            ("↑", "Up"),
            ("↓", "Down"),
        ]
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(slashChips, id: \.self) { chip in
                    Button {
                        sendCommand(chip, to: member)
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

                Rectangle()
                    .fill(PixelTheme.border)
                    .frame(width: 1, height: 14)
                    .padding(.horizontal, 2)

                ForEach(keyChips, id: \.key) { item in
                    Button {
                        Sfx.play(.click)
                        showScreenAfterSlash = true
                        monitor.sendKey(member.pane, key: item.key)
                        isChatFocused = true
                    } label: {
                        Text(item.label)
                            .font(PixelTheme.mono(9.5, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(PixelTheme.surfaceHover)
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

    private func sendCommand(_ clean: String, to member: TmuxMember) {
        sentPromptsByPane[member.pane, default: []].append(clean)
        Sfx.play(.typing)
        showScreenAfterSlash = true
        isSendingCommand = true
        monitor.tmuxCommand(pane: member.pane, text: clean)
        isChatFocused = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 650_000_000)
            isSendingCommand = false
        }
    }

    private func sendDraft(to member: TmuxMember) {
        let clean = draftMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        draftMessage = ""
        if clean.hasPrefix("/") || clean.hasPrefix("!") {
            sendCommand(clean, to: member)
            return
        }
        showScreenAfterSlash = false
        sentPromptsByPane[member.pane, default: []].append(clean)
        Sfx.play(.typing)
        monitor.tmuxSend(pane: member.pane, text: clean)
        isChatFocused = true
    }

    static func cleanScreenText(from raw: String) -> String {
        let clean = ANSIParser.strip(raw)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "")
        let lines = clean
            .components(separatedBy: "\n")
            .reversed()
            .drop(while: { $0.trimmingCharacters(in: .whitespaces).isEmpty })
            .reversed()
        return Array(lines.suffix(40)).joined(separator: "\n").trimmingCharacters(in: .newlines)
    }

    // MARK: - Helpers

    fileprivate static func botState(for state: String) -> PixelBotState {
        switch state.lowercased() {
        case "working": return .working
        case "waiting": return .waiting
        default: return .idle
        }
    }

    fileprivate static func stateColor(_ state: String) -> Color {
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
            if trimmed.unicodeScalars.allSatisfy({ boxChars.contains($0) }) {
                continue
            }
            if trimmed == "❯" || trimmed == "›" || trimmed == ">" || trimmed == "│" {
                continue
            }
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

        // Prefer content after the last non-empty prompt line so we show the latest reply.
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

// MARK: - Member Pixel Desk

private struct TmuxMemberDeskView: View {
    let member: TmuxMember
    let isHost: Bool
    let isSelected: Bool
    let reduceMotion: Bool
    let onTap: () -> Void

    @State private var isHovered = false

    private var botKind: PixelBotKind { PixelBotKind(kindString: member.cli) }
    private var botState: PixelBotState { TmuxTeamFloorView.botState(for: member.state) }
    private var stateLower: String { member.state.lowercased() }
    private var isOffline: Bool { stateLower == "offline" }

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 6) {
                if !reduceMotion && stateLower == "working" {
                    LiveTimeline(by: 0.45) { context in
                        let tick = Int(context.date.timeIntervalSinceReferenceDate / 0.45)
                        deskArtwork(blinkOn: tick % 2 == 0)
                    }
                } else {
                    deskArtwork(blinkOn: true)
                }

                VStack(spacing: 3) {
                    HStack(spacing: 4) {
                        if isHost {
                            Text("HOST")
                                .font(PixelTheme.mono(8, weight: .heavy))
                                .foregroundStyle(PixelTheme.textPrimary)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(PixelTheme.gold)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                        }
                        Text(member.name)
                            .font(PixelTheme.mono(10.5, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                            .lineLimit(1)
                    }

                    HStack(spacing: 4) {
                        Text(stateLower.uppercased())
                            .font(PixelTheme.mono(8, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(TmuxTeamFloorView.stateColor(member.state).opacity(0.35))
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))

                        Text(member.model.isEmpty ? member.cli : member.model)
                            .font(PixelTheme.mono(8.5, weight: .medium))
                            .foregroundStyle(PixelTheme.textMuted)
                            .lineLimit(1)
                    }
                }
            }
            .padding(10)
            .frame(minWidth: isHost ? 236 : 150, maxWidth: isHost ? 272 : 196)
            .background(
                ZStack {
                    isSelected ? PixelTheme.roomHR.opacity(0.45) : (isHovered ? PixelTheme.surfaceHover : PixelTheme.surface.opacity(0.85))
                    Rectangle().strokeBorder(
                        isSelected ? PixelTheme.border : PixelTheme.border.opacity(0.55),
                        lineWidth: isSelected ? 2.5 : 1.5
                    )
                }
            )
            .background(
                Rectangle()
                    .fill(PixelTheme.shadow)
                    .opacity(isSelected ? 1 : 0.45)
                    .offset(x: 2, y: 2)
            )
            .opacity(isOffline ? 0.52 : 1.0)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }

    private func deskArtwork(blinkOn: Bool) -> some View {
        let deskW: CGFloat = isHost ? 148 : 104
        let monW: CGFloat = isHost ? 32 : 22

        return VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                // Bot behind the desk
                PixelSpriteView(kind: botKind, state: botState, pixelSize: isHost ? 2.75 : 2.25)
                    .offset(y: -14)

                // Desk + monitor(s)
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        monitorView(width: monW, blinkOn: blinkOn)
                        if isHost {
                            monitorView(width: monW, blinkOn: !blinkOn)
                        }
                    }

                    // Wood desktop + bevel front
                    VStack(spacing: 0) {
                        Rectangle()
                            .fill(isHost ? PixelTheme.gold : PixelTheme.wood)
                            .frame(width: deskW, height: 8)
                        Rectangle()
                            .fill(isHost ? PixelTheme.wood : PixelTheme.woodDark)
                            .frame(width: deskW, height: 8)
                    }
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                }
            }
        }
        .frame(height: isHost ? 72 : 62, alignment: .bottom)
    }

    private func monitorView(width: CGFloat, blinkOn: Bool) -> some View {
        let screenColor: Color
        if isOffline {
            screenColor = PixelTheme.textMuted.opacity(0.35)
        } else if stateLower == "working" {
            screenColor = blinkOn ? botKind.accentColor : PixelTheme.gold
        } else if stateLower == "waiting" {
            screenColor = PixelTheme.crimson
        } else {
            screenColor = botKind.accentColor.opacity(0.75)
        }

        return VStack(spacing: 0) {
            Rectangle()
                .fill(screenColor)
                .frame(width: width, height: 14)
                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
            Rectangle()
                .fill(PixelTheme.border)
                .frame(width: 4, height: 3)
        }
    }
}
