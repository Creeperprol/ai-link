import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// MARK: - Look

private enum Theme {
    static let bg = Color(red: 0.043, green: 0.051, blue: 0.063)
    static let card = Color(red: 0.086, green: 0.098, blue: 0.118)
    static let line = Color.white.opacity(0.07)
    static let screen = Color(red: 0.02, green: 0.024, blue: 0.03)

    static func cli(_ cli: String) -> Color {
        switch cli.lowercased() {
        case "claude": return Color(red: 0.95, green: 0.55, blue: 0.30)
        case "codex": return Color(red: 0.35, green: 0.85, blue: 0.55)
        case "agy": return Color(red: 0.35, green: 0.80, blue: 0.95)
        default: return .accentColor
        }
    }

    static func state(_ s: String?) -> (Color, String, String) {
        switch s {
        case "waiting": return (Color(red: 1.0, green: 0.36, blue: 0.36), "Needs you", "hand.raised.fill")
        case "working": return (Color(red: 1.0, green: 0.76, blue: 0.28), "Working", "bolt.fill")
        default: return (Color(red: 0.45, green: 0.85, blue: 0.55), "Idle", "moon.zzz.fill")
        }
    }

    static func level(_ pct: Double) -> Color {
        pct >= 85 ? Color(red: 1.0, green: 0.36, blue: 0.36) : pct >= 60 ? Color(red: 1.0, green: 0.76, blue: 0.28) : Color(red: 0.45, green: 0.85, blue: 0.55)
    }
}

private func ago(_ ms: Double?) -> String {
    guard let ms, ms > 0 else { return "" }
    let s = max(0, Date().timeIntervalSince1970 - ms / 1000)
    if s < 60 { return "now" }
    if s < 3600 { return "\(Int(s / 60))m ago" }
    if s < 86400 { return "\(Int(s / 3600))h ago" }
    return "\(Int(s / 86400))d ago"
}

private func resetText(_ ms: Double?) -> String {
    guard let ms else { return "" }
    let s = ms / 1000 - Date().timeIntervalSince1970
    if s <= 0 { return "resets now" }
    let h = Int(s / 3600), m = Int(s.truncatingRemainder(dividingBy: 3600) / 60)
    if h >= 24 {
        let f = DateFormatter()
        f.dateFormat = "EEE HH:mm"
        return "resets \(f.string(from: Date(timeIntervalSince1970: ms / 1000)))"
    }
    return h > 0 ? "resets in \(h)h \(m)m" : "resets in \(m)m"
}

private struct Meter: View {
    let pct: Double
    var height: CGFloat = 8
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                Capsule().fill(Theme.level(pct).gradient)
                    .frame(width: max(height, g.size.width * min(1, max(0, pct / 100))))
            }
        }
        .frame(height: height)
    }
}

// MARK: - Root

struct ContentView: View {
    @StateObject private var client = AILinkClient()
    // Debug builds: "-tab tasks" / "-tab usage" opens that tab (for screenshots).
    @State private var tab: String = {
        let a = ProcessInfo.processInfo.arguments
        if let i = a.firstIndex(of: "-tab"), i + 1 < a.count { return a[i + 1] }
        return "sessions"
    }()
    @State private var showSettings = false

    var body: some View {
        TabView(selection: $tab) {
            SessionsTab(client: client, showSettings: $showSettings)
                .tabItem { Label("Sessions", systemImage: "square.grid.2x2.fill") }
                .tag("sessions")
            TasksTab(client: client, showSettings: $showSettings)
                .tabItem { Label("Tasks", systemImage: "sparkles") }
                .badge(client.status?.tasks.filter { $0.status == "running" }.count ?? 0)
                .tag("tasks")
            UsageTab(client: client, showSettings: $showSettings)
                .tabItem { Label("Usage", systemImage: "gauge.with.dots.needle.67percent") }
                .tag("usage")
        }
        .tint(Color(red: 0.95, green: 0.55, blue: 0.30))
        .preferredColorScheme(.dark)
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 560)
        #endif
        .sheet(isPresented: $showSettings) { SettingsSheet(client: client) }
        .onOpenURL { client.pair(from: $0) }
        .onAppear { client.startPolling() }
        .onDisappear { client.stopPolling() }
    }
}

/// Connection dot + machine name, and the settings button, shared by every tab.
private struct ConnectionToolbar: ToolbarContent {
    @ObservedObject var client: AILinkClient
    @Binding var showSettings: Bool
    var body: some ToolbarContent {
        ToolbarItem(placement: .automatic) {
            HStack(spacing: 6) {
                Circle().fill(client.isConnected ? Color.green : Color.red).frame(width: 8, height: 8)
                    .shadow(color: (client.isConnected ? Color.green : Color.red).opacity(0.7), radius: 4)
                Text(client.status?.machine ?? (client.lastError ?? "Offline"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        ToolbarItem(placement: .automatic) {
            Button { showSettings = true } label: { Image(systemName: "gearshape") }
                .accessibilityLabel("Settings")
        }
    }
}

// MARK: - Sessions: one square per session

private struct SessionsTab: View {
    @ObservedObject var client: AILinkClient
    @Binding var showSettings: Bool
    @State private var inspected: PeerInfo?
    @State private var assigning: PeerInfo?
    @State private var renaming: PeerInfo?
    @State private var renameText = ""

    private let columns = [GridItem(.adaptive(minimum: 158), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                let peers = client.status?.peers ?? []
                if peers.isEmpty {
                    VStack(spacing: 16) {
                        EmptyHint(
                            icon: client.isConnected ? "rectangle.dashed" : "wifi.exclamationmark",
                            title: client.isConnected ? "No sessions yet" : "Not connected",
                            text: client.isConnected ? "Open Claude, Codex or agy in tmux on your Mac, or start one here." : "Check Settings, and that cloud-agent.mjs runs on your Mac (Radar restarts it by itself).",
                            action: client.isConnected ? nil : ("Open Settings", { showSettings = true })
                        )
                        if client.isConnected {
                            Menu {
                                Button("New Claude") { Task { await client.spawn(cli: "claude") } }
                                Button("New Codex") { Task { await client.spawn(cli: "codex") } }
                                Button("New agy") { Task { await client.spawn(cli: "agy") } }
                            } label: {
                                Label("New session", systemImage: "plus")
                                    .font(.callout.weight(.semibold))
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                } else {
                    summaryStrip(peers)
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(peers) { peer in
                            SessionSquare(
                                peer: peer,
                                name: client.displayName(for: peer),
                                onOpen: { inspected = peer },
                                onAssign: { assigning = peer },
                                onApprove: { Task { await client.nudge(id: peer.id, action: "enter") } }
                            )
                            .contextMenu {
                                Button { assigning = peer } label: { Label("Assign task", systemImage: "sparkles") }
                                Button { inspected = peer } label: { Label("Open chat", systemImage: "text.bubble") }
                                Button {
                                    renameText = client.displayName(for: peer)
                                    renaming = peer
                                } label: { Label("Rename", systemImage: "pencil") }
                                Divider()
                                Button("Send Enter") { Task { await client.nudge(id: peer.id, action: "enter") } }
                                Button("Send Esc") { Task { await client.nudge(id: peer.id, action: "esc") } }
                                Button("Send Ctrl-C", role: .destructive) { Task { await client.nudge(id: peer.id, action: "ctrl-c") } }
                            }
                        }
                        NewSessionSquare(client: client)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
            }
            .background(Theme.bg)
            .refreshable { await client.fetchStatus() }
            .navigationTitle("Sessions")
            .toolbar { ConnectionToolbar(client: client, showSettings: $showSettings) }
            .sheet(item: $inspected) { PaneViewerSheet(client: client, peer: $0) }
            .sheet(item: $assigning) { AssignSheet(client: client, peer: $0) }
            .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $renameText)
                Button("Save") {
                    if let p = renaming { client.setCustomName(renameText, for: p.id) }
                    renaming = nil
                }
                Button("Cancel", role: .cancel) { renaming = nil }
            }
        }
    }

    private func summaryStrip(_ peers: [PeerInfo]) -> some View {
        let waiting = peers.filter { $0.state == "waiting" }.count
        let working = peers.filter { $0.state == "working" }.count
        return HStack(spacing: 8) {
            Chip(text: "\(peers.count) sessions", color: .white.opacity(0.7))
            if working > 0 { Chip(text: "\(working) working", color: Theme.state("working").0) }
            if waiting > 0 { Chip(text: "\(waiting) need you", color: Theme.state("waiting").0) }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }
}

private struct Chip: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(color.opacity(0.12), in: Capsule())
    }
}

private struct SessionSquare: View {
    let peer: PeerInfo
    let name: String
    let onOpen: () -> Void
    let onAssign: () -> Void
    let onApprove: () -> Void
    @State private var pulse = false

    var body: some View {
        let (stateColor, stateLabel, stateIcon) = Theme.state(peer.state)
        let tint = Theme.cli(peer.cli)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(tint).frame(width: 8, height: 8)
                Text(name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 0)
            }
            HStack(spacing: 4) {
                Image(systemName: stateIcon).font(.caption2)
                Text(stateLabel).font(.caption2.weight(.semibold))
                if let n = peer.openTasks, n > 0 { Text("· \(n) task\(n == 1 ? "" : "s")").font(.caption2) }
                Spacer(minLength: 0)
                Text(peer.cli).font(.caption2.monospaced()).foregroundStyle(tint.opacity(0.9))
            }
            .foregroundStyle(stateColor)
            .opacity(peer.state == "working" && pulse ? 0.55 : 1)

            // Live preview of the session's screen.
            Text(peer.tail?.isEmpty == false ? peer.tail! : (peer.watchdog?.snippet ?? "No preview"))
                .font(.system(size: 8.5, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.72))
                .lineLimit(9)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(8)
                .background(Theme.screen, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))

            if peer.state == "waiting" {
                Button(action: onApprove) {
                    Label("Approve", systemImage: "checkmark").font(.caption.weight(.bold)).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(stateColor)
                .controlSize(.small)
            } else {
                Button(action: onAssign) {
                    Label("Assign task", systemImage: "sparkles").font(.caption.weight(.bold)).frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(tint)
                .controlSize(.small)
            }
        }
        .padding(12)
        .aspectRatio(0.82, contentMode: .fit)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(peer.state == "waiting" ? stateColor.opacity(0.8) : Theme.line, lineWidth: peer.state == "waiting" ? 1.5 : 1)
        )
        .shadow(color: (peer.state == "waiting" ? stateColor : tint).opacity(0.12), radius: 12, y: 4)
        .contentShape(RoundedRectangle(cornerRadius: 18))
        .onTapGesture(perform: onOpen)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true }
        }
    }
}

private struct NewSessionSquare: View {
    @ObservedObject var client: AILinkClient

    /// The accounts the Mac knows for a CLI (main first), from the Usage data.
    private func accountsFor(_ cli: String) -> [String] {
        let names = (client.status?.usage?.accounts ?? []).filter { $0.cli == cli }.map(\.account)
        return ["main"] + names.filter { $0 != "main" }.sorted()
    }
    var body: some View {
        Menu {
            // One entry per CLI; a CLI with several sign-ins on the Mac gets a submenu to pick the account.
            ForEach(["claude", "codex", "agy"], id: \.self) { cli in
                let title = "New \(cli == "agy" ? "agy" : cli.capitalized)"
                let accounts = accountsFor(cli)
                if accounts.count > 1 {
                    Menu(title) {
                        ForEach(accounts, id: \.self) { acc in
                            Button(acc == "main" ? "Main account" : "Account \(acc)") {
                                Task { await client.spawn(cli: acc == "main" ? cli : "\(cli):\(acc)") }
                            }
                        }
                    }
                } else {
                    Button(title) { Task { await client.spawn(cli: cli) } }
                }
            }
        } label: {
            VStack(spacing: 8) {
                Image(systemName: "plus").font(.title2.weight(.semibold))
                Text("New session").font(.caption.weight(.semibold))
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .aspectRatio(0.82, contentMode: .fit)
            .background(RoundedRectangle(cornerRadius: 18).strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])).foregroundStyle(Color.white.opacity(0.18)))
        }
    }
}

private struct EmptyHint: View {
    let icon: String
    let title: String
    let text: String
    var action: (String, () -> Void)? = nil
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 36, weight: .light)).foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(text).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 300)
            if let action { Button(action.0, action: action.1).buttonStyle(.bordered) }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 80)
        .padding(.horizontal, 24)
    }
}

/// Assign a task (or just send a message) to one session.
private struct AssignSheet: View {
    @ObservedObject var client: AILinkClient
    let peer: PeerInfo
    @State private var text = ""
    @State private var asTask = true
    @State private var sending = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Picker("", selection: $asTask) {
                    Text("Task with result").tag(true)
                    Text("Just type it").tag(false)
                }
                .pickerStyle(.segmented)
                Text(asTask ? "It comes back in Tasks with a summary, files and a preview." : "Typed straight into the session, like at the keyboard.")
                    .font(.caption).foregroundStyle(.secondary)
                TextEditor(text: $text)
                    .scrollContentBackground(.hidden)
                    .padding(12)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
                    .frame(minHeight: 160)
                Spacer()
            }
            .padding(16)
            .background(Theme.bg)
            .navigationTitle(client.displayName(for: peer))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(asTask ? "Assign" : "Send") {
                        sending = true
                        Task {
                            if asTask { await client.assignTask(text: text, to: peer.id) } else { await client.sendPrompt(to: peer.id, text: text, kind: "raw") }
                            sending = false
                            dismiss()
                        }
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sending)
                }
            }
        }
    }
}

// MARK: - Tasks: think of an idea, assign it, get the finished product back

private struct TasksTab: View {
    @ObservedObject var client: AILinkClient
    @Binding var showSettings: Bool
    @State private var idea = ""
    @State private var target = "auto"
    @State private var sending = false
    @State private var opened: TaskInfo?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    composer
                    let tasks = client.status?.tasks ?? []
                    if tasks.isEmpty {
                        EmptyHint(icon: "lightbulb", title: "No tasks yet", text: "Write an idea above. A session builds it and it comes back here, finished, with a preview.")
                    } else {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Recent").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                            ForEach(tasks) { t in
                                TaskRow(task: t).onTapGesture { opened = t }
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(Theme.bg)
            #if os(iOS)
            .scrollDismissesKeyboard(.interactively)
            #endif
            .refreshable { await client.fetchStatus() }
            .navigationTitle("Tasks")
            .toolbar { ConnectionToolbar(client: client, showSettings: $showSettings) }
            .sheet(item: $opened) { t in TaskDetailSheet(client: client, taskId: t.id) }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What should be made?").font(.title3.weight(.semibold))
            ZStack(alignment: .topLeading) {
                if idea.isEmpty {
                    Text("e.g. A landing page for my bakery with a menu and a map")
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 16).padding(.vertical, 20)
                }
                TextEditor(text: $idea)
                    .scrollContentBackground(.hidden)
                    .focused($focused)
                    .padding(12)
                    .frame(minHeight: 120)
            }
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(focused ? Color.white.opacity(0.25) : Theme.line))

            HStack(spacing: 8) {
                Menu {
                    Picker("Who", selection: $target) {
                        Label("Auto (least busy)", systemImage: "wand.and.stars").tag("auto")
                        Label("New Claude session", systemImage: "plus.square").tag("new")
                        ForEach(client.status?.peers ?? []) { p in
                            Text("\(client.displayName(for: p)) · \(p.cli)").tag(p.id)
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: target == "auto" ? "wand.and.stars" : target == "new" ? "plus.square" : "person.crop.square")
                        Text(targetName).lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.caption2)
                    }
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(Color.white.opacity(0.06), in: Capsule())
                }
                Spacer()
                Button {
                    let text = idea
                    sending = true
                    focused = false
                    Task {
                        if await client.assignTask(text: text, to: effectiveTarget) != nil { idea = "" }
                        sending = false
                        await client.fetchStatus()
                    }
                } label: {
                    Label(sending ? "Sending" : "Assign", systemImage: "paperplane.fill")
                        .font(.callout.weight(.bold))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                .clipShape(Capsule())
                .disabled(idea.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sending || !client.isConnected)
            }
            if let msg = client.lastDeliveryMessage {
                Text(msg).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var effectiveTarget: String {
        if target == "auto" || target == "new" { return target }
        if client.status?.peers.contains(where: { $0.id == target }) == true { return target }
        return "auto"
    }

    private var targetName: String {
        if effectiveTarget == "auto" { return "Auto" }
        if effectiveTarget == "new" { return "New Claude" }
        if let p = client.status?.peers.first(where: { $0.id == effectiveTarget }) { return client.displayName(for: p) }
        return "Auto"
    }
}

private struct TaskRow: View {
    let task: TaskInfo
    var body: some View {
        let (color, icon) = statusLook(task.status)
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: 32, height: 32)
                .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                Text(task.status == "done" && !(task.summary ?? "").isEmpty ? task.summary! : (task.text ?? task.id))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                if task.status == "done", let t = task.text { Text(t).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                HStack(spacing: 6) {
                    Text(task.toName ?? "").foregroundStyle(.secondary)
                    Text("·").foregroundStyle(.tertiary)
                    Text(ago(task.doneAt ?? task.at)).foregroundStyle(.secondary)
                    if task.hasPreview == true { Image(systemName: "photo").foregroundStyle(.secondary) }
                    if let n = task.files?.count, n > 0 { Text("\(n) file\(n == 1 ? "" : "s")").foregroundStyle(.secondary) }
                }
                .font(.caption2)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary).padding(.top, 8)
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.line))
        .contentShape(RoundedRectangle(cornerRadius: 16))
    }
}

private func statusLook(_ s: String?) -> (Color, String) {
    switch s {
    case "done": return (Color(red: 0.45, green: 0.85, blue: 0.55), "checkmark.seal.fill")
    case "running": return (Color(red: 1.0, green: 0.76, blue: 0.28), "hourglass")
    default: return (Color(red: 1.0, green: 0.36, blue: 0.36), "exclamationmark.triangle.fill")
    }
}

private struct TaskDetailSheet: View {
    @ObservedObject var client: AILinkClient
    let taskId: String
    @State private var preview: Data?
    @State private var celebrate = false
    @Environment(\.dismiss) private var dismiss

    private var task: TaskInfo? { client.status?.tasks.first { $0.id == taskId } }

    var body: some View {
        NavigationStack {
            ScrollView {
                if let t = task {
                    VStack(alignment: .leading, spacing: 24) {
                        header(t)
                        if t.status == "done" {
                            if let preview, let img = platformImage(preview) {
                                img.resizable().scaledToFit()
                                    .clipShape(RoundedRectangle(cornerRadius: 16))
                                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.line))
                                    .scaleEffect(celebrate ? 1 : 0.96)
                                    .opacity(celebrate ? 1 : 0)
                                    .onAppear { withAnimation(.spring(response: 0.5, dampingFraction: 0.7)) { celebrate = true } }
                            } else if t.hasPreview == true {
                                ProgressView("Loading preview…").frame(maxWidth: .infinity).padding(32)
                            }
                            if let urls = t.urls, !urls.isEmpty {
                                section("Links") {
                                    ForEach(urls, id: \.self) { u in
                                        if let url = URL(string: u) {
                                            Link(destination: url) { Label(u, systemImage: "link").lineLimit(1).font(.callout) }
                                        }
                                    }
                                }
                            }
                            if let files = t.files, !files.isEmpty {
                                section("Files on your Mac") {
                                    ForEach(files, id: \.self) { f in
                                        Label((f as NSString).lastPathComponent, systemImage: "doc")
                                            .font(.callout)
                                        Text(f).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                                    }
                                }
                            }
                            if let notes = t.notes, !notes.isEmpty {
                                section("Notes") { Text(notes).font(.callout).foregroundStyle(.secondary) }
                            }
                        }
                        section("The idea") { Text(t.text ?? "").font(.callout) }
                        if let tail = t.tail, !tail.isEmpty {
                            section("Last screen") {
                                Text(tail).font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(Color.white.opacity(0.75))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(12)
                                    .background(Theme.screen, in: RoundedRectangle(cornerRadius: 12))
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    .padding(16)
                } else {
                    EmptyHint(icon: "questionmark.square.dashed", title: "Task not found", text: "It may have scrolled off the list.")
                }
            }
            .background(Theme.bg)
            .navigationTitle("Task")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Close") { dismiss() } } }
            .task {
                // The Mac sends the picture a few seconds after the task finishes: keep asking until it is here.
                while !Task.isCancelled, preview == nil {
                    if task?.hasPreview == true { preview = await client.fetchPreview(taskId: taskId) }
                    if preview != nil { break }
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                }
            }
        }
    }

    private func header(_ t: TaskInfo) -> some View {
        let (color, icon) = statusLook(t.status)
        return VStack(alignment: .leading, spacing: 8) {
            Label(t.status == "done" ? "Finished" : t.status == "running" ? "In progress" : "Did not finish", systemImage: icon)
                .font(.caption.weight(.bold))
                .foregroundStyle(color)
            Text(t.status == "done" && !(t.summary ?? "").isEmpty ? t.summary! : (t.text ?? ""))
                .font(.title3.weight(.semibold))
            Text("\(t.toName ?? "") · \(ago(t.doneAt ?? t.at))").font(.caption).foregroundStyle(.secondary)
            if t.status == "running" { ProgressView().progressViewStyle(.linear).tint(color) }
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
            content()
        }
    }
}

private func platformImage(_ data: Data) -> Image? {
    #if os(iOS)
    guard let ui = UIImage(data: data) else { return nil }
    return Image(uiImage: ui)
    #else
    guard let ns = NSImage(data: data) else { return nil }
    return Image(nsImage: ns)
    #endif
}

// MARK: - Usage

private struct UsageTab: View {
    @ObservedObject var client: AILinkClient
    @Binding var showSettings: Bool
    @State private var showOtherAccounts = false

    var body: some View {
        NavigationStack {
            ScrollView {
                if let u = client.status?.usage, !(u.limits.isEmpty && u.sessions.isEmpty && (u.accounts ?? []).isEmpty) {
                    VStack(alignment: .leading, spacing: 24) {
                        if let accts = u.accounts, !accts.isEmpty { accountsSection(accts) }
                        if !u.limits.isEmpty && (u.accounts ?? []).isEmpty {
                            VStack(spacing: 12) {
                                ForEach(u.limits) { l in limitCard(l) }
                            }
                        }
                        if !u.sessions.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack {
                                    Text("Sessions").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                                    Spacer()
                                    let cost = u.sessions.compactMap { $0.costUsd }.reduce(0, +)
                                    if cost > 0 { Text(String(format: "$%.2f", cost)).font(.subheadline.monospacedDigit().weight(.semibold)).foregroundStyle(Theme.level(0)) }
                                }
                                ForEach(u.sessions) { s in sessionRow(s) }
                            }
                        }
                        if let at = u.updatedAt, at > 0 {
                            Text("Updated \(ago(at))").font(.caption2).foregroundStyle(.tertiary).frame(maxWidth: .infinity)
                        }
                    }
                    .padding(16)
                } else {
                    EmptyHint(icon: "gauge.with.dots.needle.0percent", title: "No usage yet", text: "Usage appears once a Claude session on your Mac has refreshed (it updates after each reply).")
                }
            }
            .background(Theme.bg)
            .refreshable { await client.fetchStatus() }
            .navigationTitle("Usage")
            .toolbar { ConnectionToolbar(client: client, showSettings: $showSettings) }
        }
    }

    /// Accounts with an AI running in tmux always show; the others fold behind a button (like Radar on the Mac).
    @ViewBuilder
    private func accountsSection(_ accts: [UsageAccount]) -> some View {
        let live = accts.filter { $0.inTmux }
        let others = accts.filter { !$0.inTmux }
        let shown = live.isEmpty ? accts : (showOtherAccounts ? live + others : live)
        VStack(alignment: .leading, spacing: 12) {
            Text("Accounts").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(shown) { a in accountCard(a) }
            if !live.isEmpty && !others.isEmpty {
                Button {
                    withAnimation(.snappy) { showOtherAccounts.toggle() }
                } label: {
                    Label(showOtherAccounts ? "Hide other accounts" : "Show \(others.count) other account\(others.count == 1 ? "" : "s")",
                          systemImage: showOtherAccounts ? "chevron.up" : "chevron.down")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
            }
        }
    }

    private func accountCard(_ a: UsageAccount) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(mascotAsset(a.cli)).resizable().frame(width: 32, height: 32).clipShape(RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    Text(a.label).font(.subheadline.weight(.semibold))
                    let seenText = ago(a.at)
                    Text(a.inTmux ? "Running in tmux" : (seenText.isEmpty ? "Not running" : "Not running · \(seenText)")).font(.caption2).foregroundStyle(a.inTmux ? Theme.cli(a.cli) : .secondary)
                }
                Spacer()
            }
            if a.limits.isEmpty {
                Text("No usage seen yet").font(.caption).foregroundStyle(.tertiary)
            }
            ForEach(a.limits) { l in
                HStack(spacing: 8) {
                    Text(limitName(l)).font(.caption).foregroundStyle(.secondary).frame(width: 112, alignment: .leading)
                    Meter(pct: l.off == true ? 0 : l.pct, height: 6)
                    Text(l.off == true ? "off" : l.pct >= 100 ? "full" : "\(Int(l.pct.rounded()))%")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(Theme.level(l.pct))
                        .frame(width: 40, alignment: .trailing)
                }
                if l.pct >= 60, l.resetsAt != nil {
                    Text(resetText(l.resetsAt)).font(.caption2).foregroundStyle(.tertiary).padding(.leading, 80)
                }
            }
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(a.inTmux ? Theme.cli(a.cli).opacity(0.35) : Theme.line))
    }

    private func limitName(_ l: AccountLimit) -> String {
        let window = ["5h": "5-hour", "wk": "Weekly", "mo": "Monthly", "dy": "Daily", "$": "Spend", "gem": "Gemini", "c+g": "Claude+GPT"][l.name] ?? l.name
        guard let g = l.group else { return window }
        return "\(["gem": "Gemini", "c+g": "Claude+GPT"][g] ?? g) \(window.lowercased())"
    }

    private func limitCard(_ l: UsageLimit) -> some View {
        let title = ["five_hour": "5-hour limit", "seven_day": "Weekly limit", "spend_limit": "Spend limit"][l.kind] ?? l.kind
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Text("\(Int(l.percentUsed.rounded()))%")
                    .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Theme.level(l.percentUsed))
            }
            Meter(pct: l.percentUsed, height: 10)
            Text(resetText(l.resetsAt)).font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.line))
    }

    private func sessionRow(_ s: UsageSession) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(s.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer()
                if let c = s.costUsd { Text(String(format: "$%.2f", c)).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
            }
            HStack(spacing: 8) {
                Meter(pct: s.ctxPct, height: 6)
                Text("\(Int(s.ctxPct))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
            }
            Text("\(s.model)\(s.effort.isEmpty ? "" : " · \(s.effort)") · context \(human(s.ctxUsed)) of \(human(s.ctxLimit))")
                .font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
    }

    private func human(_ n: Double) -> String {
        n >= 1_000_000 ? String(format: "%.1fM", n / 1_000_000) : n >= 1000 ? String(format: "%.0fk", n / 1000) : "\(Int(n))"
    }
}

private struct SettingsSheet: View {
    @ObservedObject var client: AILinkClient
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Server") {
                    TextField("Server URL (https://… or http://192.168.1.10:47812)", text: $client.serverURL)
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                    SecureField("Access key", text: $client.apiKey)
                        .autocorrectionDisabled()
                }
                Section {
                    Text("Away from home: use your Cloudflare relay URL and the key in ~/.ai-link/cloud.json on your Mac. On the same Wi-Fi: http://<mac-ip>:47812 and ~/.ai-link/lan.key.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Connection")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        Task { await client.fetchStatus() }
                        dismiss()
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 300)
        #endif
    }
}

private struct PaneViewerSheet: View {
    @ObservedObject var client: AILinkClient
    let peer: PeerInfo
    @State private var output = "Loading..."
    @State private var lines: [AttributedString] = []
    /// Keep the view pinned to the newest output; turned off when the person scrolls up to read.
    @State private var follow = true
    /// "chat" = the whole conversation (sent by the Mac in pieces), "terminal" = the live screen.
    @State private var mode = "chat"
    @State private var chatPieces: [Int: String] = [:]
    @State private var chatTotal = 0
    @State private var loadingEarlier = false
    @State private var inputText = ""
    @FocusState private var inputFocused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("View", selection: $mode) {
                    Text("Chat").tag("chat")
                    Text("Terminal").tag("terminal")
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .onChange(of: mode) { _, _ in
                    follow = true
                    output = mode == "chat" && !chatPieces.isEmpty ? joinedChat() : "Loading..."
                    Task { await refreshCurrent() }
                }

                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            if mode == "chat", let first = chatPieces.keys.min(), first > 0 {
                                Button {
                                    Task { await loadEarlier() }
                                } label: {
                                    Label(loadingEarlier ? "Loading…" : "Earlier messages (\(first) more)", systemImage: "arrow.up.circle")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.bordered)
                                .disabled(loadingEarlier)
                                .frame(maxWidth: .infinity)
                                .padding(.bottom, 8)
                            }
                            ForEach(lines.indices, id: \.self) { i in
                                Text(lines[i])
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            Color.clear
                                .frame(height: 1)
                                .id("bottom")
                        }
                        .padding(10)
                        .textSelection(.enabled)
                    }
                    .background(Color.black)
                    #if os(iOS)
                    .scrollDismissesKeyboard(.interactively)
                    #endif
                    // Any drag means the person is reading back: stop jumping to the bottom.
                    .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { _ in follow = false })
                    .overlay(alignment: .bottomTrailing) {
                        if !follow {
                            Button {
                                follow = true
                                proxy.scrollTo("bottom", anchor: .bottom)
                            } label: {
                                Label("Latest", systemImage: "arrow.down.to.line")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.borderedProminent)
                            .padding(10)
                        }
                    }
                    .onAppear { lines = renderLines(output) }
                    .onChange(of: output) { _, newValue in
                        lines = renderLines(newValue)
                        if follow {
                            DispatchQueue.main.async { proxy.scrollTo("bottom", anchor: .bottom) }
                        }
                    }
                }

                Divider()

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Button("Enter") {
                            Task {
                                await client.nudge(id: peer.id, action: "enter")
                                await refreshCurrent()
                            }
                        }
                        .buttonStyle(.bordered)
                        .font(.caption)

                        Button("Yes (y)") {
                            Task {
                                await client.nudge(id: peer.id, action: "yes")
                                await refreshCurrent()
                            }
                        }
                        .buttonStyle(.bordered)
                        .font(.caption)

                        Button("↑") {
                            Task {
                                await client.nudge(id: peer.id, action: "up")
                                await refreshCurrent()
                            }
                        }
                        .buttonStyle(.bordered)
                        .font(.caption)

                        Button("↓") {
                            Task {
                                await client.nudge(id: peer.id, action: "down")
                                await refreshCurrent()
                            }
                        }
                        .buttonStyle(.bordered)
                        .font(.caption)

                        Button("Esc") {
                            Task {
                                await client.nudge(id: peer.id, action: "esc")
                                await refreshCurrent()
                            }
                        }
                        .buttonStyle(.bordered)
                        .font(.caption)

                        Button("Ctrl-C", role: .destructive) {
                            Task {
                                await client.nudge(id: peer.id, action: "ctrl-c")
                                await refreshCurrent()
                            }
                        }
                        .buttonStyle(.bordered)
                        .font(.caption)

                        Button("Refresh") {
                            Task { await refreshCurrent() }
                        }
                        .buttonStyle(.bordered)
                        .font(.caption)

                        Menu("Model") {
                            Button("Open /model Picker") {
                                sendModelCommand("/model")
                            }
                            Section("Claude") {
                                Button("Sonnet") { sendModelCommand("/model sonnet") }
                                Button("Opus") { sendModelCommand("/model opus") }
                                Button("Haiku") { sendModelCommand("/model haiku") }
                            }
                            Section("Codex") {
                                Button("GPT-5") { sendModelCommand("/model gpt-5") }
                                Button("o3") { sendModelCommand("/model o3") }
                                Button("o4-mini") { sendModelCommand("/model o4-mini") }
                            }
                            Section("agy") {
                                Button("Auto") { sendModelCommand("/model auto") }
                                Button("Gemini Pro") { sendModelCommand("/model pro") }
                                Button("Gemini Flash") { sendModelCommand("/model flash") }
                            }
                        }
                        .buttonStyle(.bordered)
                        .font(.caption)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }

                HStack(alignment: .bottom, spacing: 8) {
                    TextField("Type command or message...", text: $inputText, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...4)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                        .focused($inputFocused)

                    #if os(iOS)
                    if inputFocused {
                        Button {
                            inputFocused = false
                        } label: {
                            Image(systemName: "keyboard.chevron.compact.down")
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Hide keyboard")
                    }
                    #endif

                    Button("Send") {
                        let text = inputText
                        inputText = ""
                        Task {
                            await client.sendPrompt(to: peer.id, text: text, kind: "raw")
                            try? await Task.sleep(nanoseconds: 300_000_000)
                            await refreshCurrent()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(10)
            }
            .navigationTitle("\(client.displayName(for: peer)) (\(peer.pane))")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .task {
                while !Task.isCancelled {
                    await refreshCurrent()
                    try? await Task.sleep(nanoseconds: mode == "chat" ? 3_000_000_000 : 1_500_000_000)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 540, minHeight: 420)
        #endif
    }

    /// Fetches what the current view shows: the live screen, or the newest piece of the chat.
    private func refreshCurrent() async {
        if mode == "terminal" {
            let text = await client.fetchPane(id: peer.id)
            if mode == "terminal" { output = text }
            return
        }
        let raw = await client.fetchPane(id: "\(peer.id)-chat-last")
        guard let piece = parseChat(raw) else {
            if chatPieces.isEmpty { output = raw } // "Waiting for the Mac…" on the first request
            return
        }
        let previousLast = chatTotal - 1
        chatTotal = piece.total
        chatPieces[piece.index] = piece.text
        // The old last piece was still growing when it was fetched: get its final text.
        if piece.index > previousLast, previousLast >= 0, chatPieces[previousLast] != nil {
            Task { _ = await loadPiece(previousLast) }
        }
        if mode == "chat" { output = joinedChat() }
    }

    /// "#chat <index>/<total>\n<text>" from the Mac's cloud agent.
    private func parseChat(_ raw: String) -> (index: Int, total: Int, text: String)? {
        guard raw.hasPrefix("#chat "), let nl = raw.firstIndex(of: "\n") else { return nil }
        let head = raw[raw.index(raw.startIndex, offsetBy: 6)..<nl].split(separator: "/")
        guard head.count == 2, let index = Int(head[0]), let total = Int(head[1]) else { return nil }
        return (index, total, String(raw[raw.index(after: nl)...]))
    }

    private func joinedChat() -> String {
        chatPieces.keys.sorted().compactMap { chatPieces[$0] }.joined(separator: "\n")
    }

    /// Asks for one piece; the first request only tells the Mac to send it, so retry until it arrives.
    private func loadPiece(_ index: Int) async -> Bool {
        for _ in 0..<8 {
            let raw = await client.fetchPane(id: "\(peer.id)-chat-\(index)")
            if let piece = parseChat(raw), piece.index == index {
                chatPieces[index] = piece.text
                if mode == "chat" { output = joinedChat() }
                return true
            }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
        }
        return false
    }

    private func loadEarlier() async {
        guard let first = chatPieces.keys.min(), first > 0 else { return }
        follow = false
        loadingEarlier = true
        _ = await loadPiece(first - 1)
        loadingEarlier = false
    }

    /// Terminal: ANSI colours. Chat: the person's own messages ("❯ ...") tinted so the turns are easy to tell apart.
    private func renderLines(_ text: String) -> [AttributedString] {
        var result = ANSIText.lines(text)
        guard mode == "chat" else { return result }
        var inUser = false
        for i in result.indices {
            let line = String(result[i].characters)
            if line.hasPrefix("❯ ") { inUser = true } else if line.hasPrefix("⏺ ") { inUser = false }
            if inUser { result[i].foregroundColor = Color(red: 0.45, green: 0.80, blue: 1.0) }
        }
        return result
    }

    private func sendModelCommand(_ cmd: String) {
        Task {
            await client.sendPrompt(to: peer.id, text: cmd, kind: "raw")
            try? await Task.sleep(nanoseconds: 300_000_000)
            await refreshCurrent()
        }
    }
}
