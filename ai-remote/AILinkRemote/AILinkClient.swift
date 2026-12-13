import Foundation
import SwiftUI
import UserNotifications

@MainActor
final class AILinkClient: ObservableObject {
    @Published var serverURL: String {
        didSet { UserDefaults.standard.set(serverURL, forKey: "ailink_server_url") }
    }
    @Published var apiKey: String {
        didSet { UserDefaults.standard.set(apiKey, forKey: "ailink_api_key") }
    }

    @Published var status: StatusResponse?
    @Published var isConnected = false
    @Published var lastError: String?
    @Published var lastDeliveryMessage: String?
    @Published var customNames: [String: String] {
        didSet { UserDefaults.standard.set(customNames, forKey: "ailink_custom_names") }
    }

    private var pollTask: Task<Void, Never>?

    init() {
        // Built-in pairing from Local.xcconfig (via Info.plist). It replaces saved settings that are
        // empty, localhost or the retired Supabase relay, so an updated build pairs itself. It also replaces
        // the saved key when the saved server is the bundled one, so a rotated relay key reaches the app.
        let info = Bundle.main.infoDictionary
        let bundledURL = (info?["AILinkCloudURL"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        let bundledKey = (info?["AILinkCloudKey"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        let savedURL = UserDefaults.standard.string(forKey: "ailink_server_url") ?? ""
        let savedIsStale = savedURL.isEmpty || savedURL.contains("127.0.0.1") || savedURL.contains("supabase")
        if !bundledURL.isEmpty, !bundledKey.isEmpty, savedIsStale || savedURL == bundledURL {
            self.serverURL = bundledURL
            self.apiKey = bundledKey
            UserDefaults.standard.set(bundledURL, forKey: "ailink_server_url")
            UserDefaults.standard.set(bundledKey, forKey: "ailink_api_key")
        } else {
            self.serverURL = savedURL.isEmpty ? "http://127.0.0.1:47812" : savedURL
            self.apiKey = UserDefaults.standard.string(forKey: "ailink_api_key") ?? ""
        }
        self.customNames = UserDefaults.standard.dictionary(forKey: "ailink_custom_names") as? [String: String] ?? [:]
    }

    /// Handles ailink://pair?url=...&key=... so a phone can be set up by tapping one link.
    func pair(from link: URL) {
        guard link.scheme == "ailink", link.host == "pair",
              let items = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems,
              let url = items.first(where: { $0.name == "url" })?.value,
              let key = items.first(where: { $0.name == "key" })?.value else { return }
        serverURL = url
        apiKey = key
        Task { await fetchStatus() }
    }

    func displayName(for peer: PeerInfo) -> String {
        if let custom = customNames[peer.id]?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
        }
        return peer.name
    }

    func setCustomName(_ name: String, for peerId: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            customNames.removeValue(forKey: peerId)
        } else {
            customNames[peerId] = trimmed
        }
    }

    func startPolling() {
        stopPolling()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-mock") {
            func w(_ st: String, _ r: String, _ sn: String?) -> WatchdogStatus { WatchdogStatus(state: st, reason: r, since: nil, snippet: sn) }
            var p1 = PeerInfo(id: "1", name: "ai-link-9f2c", cli: "claude", cwd: "/Users/me/Projects/ai-link/ai-remote", remote: false, machine: "mac", pane: "%3", isHost: true, seen: 0, watchdog: w("ok", "", nil))
            p1.state = "working"; p1.tail = "⏺ Edit ContentView.swift\n  ⎿ Added 42 lines\n⏺ Bash xcodebuild -scheme AILinkRemote\n  ⎿ ** BUILD SUCCEEDED **\n✻ Compiling… (12s · esc to interrupt)"
            var p2 = PeerInfo(id: "2", name: "agy-worker", cli: "agy", cwd: "/Users/me/Projects/retro-pi-zero", remote: false, machine: "mac", pane: "%5", isHost: false, seen: 0, watchdog: w("ok", "", nil))
            p2.state = "waiting"; p2.tail = "Run: npm install three\nAllow this command? (y/n)"
            var p3 = PeerInfo(id: "3", name: "codex-2", cli: "codex", cwd: "/Users/me/site", remote: false, machine: "mac", pane: "%7", isHost: false, seen: 0, watchdog: w("ok", "", nil))
            p3.state = "idle"; p3.tail = "› Ready for the next task"
            let now = Date().timeIntervalSince1970 * 1000
            status = StatusResponse(machine: "Pauls-MacBook-Pro", mid: "m", httpPort: 47812, peers: [p1, p2, p3], tasks: [
                TaskInfo(id: "t1", text: "Make a landing page for the bakery", toName: "codex-2", status: "done", at: now - 900_000, doneAt: now - 120_000, summary: "Built a one-page bakery site with menu and map.", files: ["/Users/me/site/index.html"], urls: ["https://example.com"], notes: "", tail: "Done.", hasPreview: false),
                TaskInfo(id: "t2", text: "Write tests for the parser", toName: "ai-link-9f2c", status: "running", at: now - 60_000),
            ], updatedAt: 0, usage: UsageInfo(limits: [UsageLimit(kind: "five_hour", percentUsed: 34, resetsAt: now + 7_200_000), UsageLimit(kind: "seven_day", percentUsed: 58, resetsAt: now + 200_000_000)], sessions: [UsageSession(id: "1", name: "ai-link-9f2c", model: "Opus 5.5", effort: "high", ctxPct: 22, ctxUsed: 220_000, ctxLimit: 1_000_000, costUsd: 3.2, at: now)], updatedAt: now))
            isConnected = true
            return
        }
        #endif
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.fetchStatus()
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    private func makeRequest(path: String, method: String = "GET", body: Data? = nil) throws -> URLRequest {
        let base = serverURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)\(path)") else {
            throw URLError(.badURL)
        }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.httpMethod = method
        req.setValue("Bearer \(apiKey.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
        }
        return req
    }

    func fetchStatus() async {
        guard !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            isConnected = false
            lastError = "Set the server URL and key in Settings"
            return
        }
        do {
            let req = try makeRequest(path: "/api/status")
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                isConnected = false
                lastError = "HTTP \(code)"
                return
            }
            let next = try JSONDecoder().decode(StatusResponse.self, from: data)
            CrewNotifier.shared.compare(old: status?.peers, new: next.peers, name: { [weak self] in self?.displayName(for: $0) ?? $0.name })
            status = next
            isConnected = true
            lastError = nil
        } catch {
            isConnected = false
            lastError = error.localizedDescription
        }
    }

    func sendPrompt(to target: String, text: String, kind: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            let payload = PromptPayload(to: target, text: trimmed, kind: kind, fromName: "remote-app")
            let req = try makeRequest(path: "/api/prompt", method: "POST", body: try JSONEncoder().encode(payload))
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                lastDeliveryMessage = "Send failed (HTTP \(code))"
                return
            }
            let decoded = try JSONDecoder().decode(PromptResponse.self, from: data)
            let summary = decoded.delivered.map { "\($0.name) (\($0.via))" }.joined(separator: ", ")
            lastDeliveryMessage = summary.isEmpty ? "No peers delivered" : "Sent to: \(summary)"
            await fetchStatus()
        } catch {
            lastDeliveryMessage = "Error: \(error.localizedDescription)"
        }
    }

    /// Tasks tab: hands an idea to a session ("auto" = least busy, "new" = a fresh session). Returns the task id.
    @discardableResult
    func assignTask(text: String, to target: String, cli: String = "claude") async -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        do {
            let payload = TaskPayload(to: target, text: trimmed, cli: cli)
            let req = try makeRequest(path: "/api/task", method: "POST", body: try JSONEncoder().encode(payload))
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                lastDeliveryMessage = "Assign failed (HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0))"
                return nil
            }
            let created = try JSONDecoder().decode(TaskCreated.self, from: data)
            lastDeliveryMessage = "Task assigned"
            return created.id
        } catch {
            lastDeliveryMessage = "Assign error: \(error.localizedDescription)"
            return nil
        }
    }

    /// The finished task's picture (JPEG bytes), or nil while the Mac has not sent it yet.
    func fetchPreview(taskId: String) async -> Data? {
        do {
            let req = try makeRequest(path: "/api/preview/\(taskId)")
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            let decoded = try JSONDecoder().decode(PreviewResponse.self, from: data)
            guard let comma = decoded.data.firstIndex(of: ",") else { return nil }
            return Data(base64Encoded: String(decoded.data[decoded.data.index(after: comma)...]))
        } catch {
            return nil
        }
    }

    func fetchPane(id: String) async -> String {
        do {
            let req = try makeRequest(path: "/api/pane/\(id)")
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
                return "Unable to load pane (HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0))"
            }
            let decoded = try JSONDecoder().decode(PaneResponse.self, from: data)
            return decoded.output.isEmpty ? "(empty pane)" : decoded.output
        } catch {
            return "Error: \(error.localizedDescription)"
        }
    }

    func nudge(id: String, action: String) async {
        do {
            let payload = NudgePayload(action: action)
            let req = try makeRequest(path: "/api/nudge/\(id)", method: "POST", body: try JSONEncoder().encode(payload))
            let (_, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            lastDeliveryMessage = code == 200 ? "Nudged (\(action))" : "Nudge failed (HTTP \(code))"
            await fetchStatus()
        } catch {
            lastDeliveryMessage = "Nudge error: \(error.localizedDescription)"
        }
    }

    func spawn(cli: String) async {
        do {
            let body = try JSONEncoder().encode(["cli": cli])
            let req = try makeRequest(path: "/api/spawn", method: "POST", body: body)
            let (_, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            lastDeliveryMessage = code == 200 ? "Spawned \(cli)" : "Spawn failed (HTTP \(code))"
            await fetchStatus()
        } catch {
            lastDeliveryMessage = "Spawn error: \(error.localizedDescription)"
        }
    }
}


/// The asset name of a CLI's mascot picture (claude, codex, agy; anything else gets the generic one).
func mascotAsset(_ cli: String) -> String {
    ["claude", "codex", "agy"].contains(cli.lowercased()) ? "mascot-\(cli.lowercased())" : "mascot-other"
}

/// The mascot face from Radar's meeting room, for notification titles.
func mascotFace(_ cli: String) -> String {
    switch cli.lowercased() {
    case "claude": return "(•ᴗ•)"
    case "codex": return "[◉_◉]"
    case "agy": return "{°ᴗ°}"
    default: return "(o_o)"
    }
}

/// Local notifications when a session on the Mac finishes a turn (working -> idle) or needs you (-> waiting).
/// The title carries the mascot face and the notification shows the mascot picture.
@MainActor
final class CrewNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = CrewNotifier()
    private var asked = false

    func setUp() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        guard !asked else { return }
        asked = true
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    /// Show banners while the app is open too.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    func compare(old: [PeerInfo]?, new: [PeerInfo], name: (PeerInfo) -> String) {
        guard let old else { return } // first load: nothing changed yet
        let before = Dictionary(old.map { ($0.id, $0.state ?? "idle") }, uniquingKeysWith: { a, _ in a })
        for p in new {
            guard let was = before[p.id] else { continue }
            let now = p.state ?? "idle"
            if was == "working" && now == "idle" { post(p, name: name(p), finished: true) }
            else if was != "waiting" && now == "waiting" { post(p, name: name(p), finished: false) }
        }
    }

    private func post(_ p: PeerInfo, name: String, finished: Bool) {
        let content = UNMutableNotificationContent()
        content.title = "\(mascotFace(p.cli)) \(name) \(finished ? "finished" : "needs you")"
        content.subtitle = [p.cli, p.machine].filter { !$0.isEmpty }.joined(separator: " · ")
        let lines: [String] = (p.tail ?? "").components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let last: String? = lines.last { !$0.isEmpty }
        content.body = finished ? (last ?? "Done, ready for the next task") : "Waiting for your answer"
        content.sound = .default
        content.threadIdentifier = "ai-link-\(p.id)"
        if let url = mascotFile(p.cli), let att = try? UNNotificationAttachment(identifier: "mascot", url: url) {
            content.attachments = [att]
        }
        let req = UNNotificationRequest(identifier: "ai-link-\(p.id)-\(Date().timeIntervalSince1970)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    /// The attachment API needs a file it can move: write the mascot asset to a fresh temporary PNG.
    private func mascotFile(_ cli: String) -> URL? {
        #if os(iOS)
        guard let data = UIImage(named: mascotAsset(cli))?.pngData() else { return nil }
        #else
        guard let tiff = NSImage(named: mascotAsset(cli))?.tiffRepresentation,
              let data = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return nil }
        #endif
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mascot-\(UUID().uuidString).png")
        return (try? data.write(to: url)) != nil ? url : nil
    }
}
