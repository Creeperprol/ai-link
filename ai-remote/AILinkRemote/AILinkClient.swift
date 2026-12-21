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
    @Published var machines: [Machine] = []
    @Published var selectedMid: String? {
        didSet {
            if let mid = selectedMid, !mid.isEmpty {
                UserDefaults.standard.set(mid, forKey: "ailink_selected_mid")
            } else {
                UserDefaults.standard.removeObject(forKey: "ailink_selected_mid")
            }
            if oldValue != selectedMid {
                lastStatusSig = 0
                status = nil
            }
        }
    }
    @Published var isConnected = false
    @Published var lastError: String?
    @Published var lastDeliveryMessage: String?
    @Published var customNames: [String: String] {
        didSet { UserDefaults.standard.set(customNames, forKey: "ailink_custom_names") }
    }

    private var pollTask: Task<Void, Never>?

    var isMockMode: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-mock")
        #else
        return false
        #endif
    }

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
        let savedMid = UserDefaults.standard.string(forKey: "ailink_selected_mid")?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.selectedMid = (savedMid?.isEmpty == false) ? savedMid : nil
    }

    var selectedMachineName: String {
        if let mid = selectedMid, let match = machines.first(where: { $0.mid == mid }) {
            return match.machine
        }
        return status?.machine ?? "Mac"
    }

    func selectMachine(_ mid: String) {
        guard selectedMid != mid else { return }
        selectedMid = mid
        Task { await fetchStatus() }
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

    /// Mac office rooms are the primary Studios floor on phone.
    var studios: [OfficeStudio] { status?.studios ?? [] }

    /// Legacy tmux windows remain available from SERVER.
    var tmuxStudios: [StudioGroup] {
        let peers = status?.peers ?? []
        var grouped: [String: (machine: String, title: String, subtitle: String, peers: [PeerInfo])] = [:]
        var orderedKeys: [String] = []

        for peer in peers {
            let winRaw = (peer.window?.isEmpty == false ? peer.window : peer.windowName) ?? ""
            let sessionRaw: String
            if let s = peer.session, !s.isEmpty {
                sessionRaw = s
            } else if winRaw.contains(":") {
                sessionRaw = String(winRaw.split(separator: ":").first ?? "")
            } else if let wn = peer.windowName, !wn.isEmpty {
                sessionRaw = wn
            } else {
                sessionRaw = ""
            }
            let windowKey: String
            let title: String
            let subtitle: String
            if !sessionRaw.isEmpty {
                windowKey = "\(peer.machine)::tmux::\(sessionRaw)"
                title = "TMUX · \(sessionRaw)"
                subtitle = peer.cwd.isEmpty ? peer.machine : URL(fileURLWithPath: peer.cwd).lastPathComponent
            } else if !peer.cwd.isEmpty {
                windowKey = "\(peer.machine)::cwd::\(peer.cwd)"
                let folder = URL(fileURLWithPath: peer.cwd).lastPathComponent
                title = folder.isEmpty ? peer.cwd : folder
                subtitle = peer.machine
            } else {
                let fallback = peer.pane.isEmpty ? peer.id : peer.pane
                windowKey = "\(peer.machine)::pane::\(fallback)"
                title = peer.pane.isEmpty ? displayName(for: peer) : "Window \(peer.pane)"
                subtitle = peer.machine
            }

            if grouped[windowKey] == nil {
                orderedKeys.append(windowKey)
                grouped[windowKey] = (peer.machine, title, subtitle, [peer])
            } else {
                grouped[windowKey]?.peers.append(peer)
            }
        }

        let sortedKeys = orderedKeys.sorted { lhs, rhs in
            let lp = grouped[lhs]?.peers ?? []
            let rp = grouped[rhs]?.peers ?? []
            let lHost = lp.contains(where: \.isHost)
            let rHost = rp.contains(where: \.isHost)
            if lHost != rHost { return lHost }
            let lt = grouped[lhs]?.title ?? lhs
            let rt = grouped[rhs]?.title ?? rhs
            return lt.localizedCaseInsensitiveCompare(rt) == .orderedAscending
        }

        return sortedKeys.enumerated().compactMap { idx, key in
            guard let entry = grouped[key] else { return nil }
            return StudioGroup(
                id: key,
                machine: entry.machine,
                title: entry.title,
                subtitle: entry.subtitle,
                colorIndex: idx,
                peers: entry.peers
            )
        }
    }

    func accountsFor(_ cli: String) -> [String] {
        let names = (status?.usage?.accounts ?? []).filter { $0.cli == cli }.map(\.account)
        return ["main"] + names.filter { $0 != "main" }.sorted()
    }

    private var lastStatusSig: Int = 0
    private static func statusSignature(_ data: Data, selectedMid: String?) -> Int {
        var text = String(decoding: data, as: UTF8.self)
        if let r = text.range(of: #""updatedAt":[0-9.eE+-]+"#, options: .regularExpression) { text.removeSubrange(r) }
        return "\(selectedMid ?? "")|\(text)".hashValue
    }

    func startPolling() {
        stopPolling()
        #if DEBUG
        if isMockMode {
            loadMockData()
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

    private func makeRequest(path: String, method: String = "GET", body: Data? = nil, includeMachine: Bool = true) throws -> URLRequest {
        let base = serverURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard var components = URLComponents(string: "\(base)\(path)") else {
            throw URLError(.badURL)
        }
        if includeMachine, let mid = selectedMid?.trimmingCharacters(in: .whitespacesAndNewlines), !mid.isEmpty {
            var items = components.queryItems ?? []
            if !items.contains(where: { $0.name == "machine" }) {
                items.append(URLQueryItem(name: "machine", value: mid))
            }
            components.queryItems = items
        }
        guard let url = components.url else {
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

    func fetchMachines() async {
        do {
            let req = try makeRequest(path: "/api/machines", includeMachine: false)
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else { return }
            if http.statusCode == 404 {
                if !machines.isEmpty { machines = [] }
                return
            }
            guard http.statusCode == 200 else { return }
            let list = try JSONDecoder().decode([Machine].self, from: data)
            if list != machines { machines = list }
            if let mid = selectedMid, !list.isEmpty, !list.contains(where: { $0.mid == mid }) {
                selectedMid = list.first(where: \.online)?.mid ?? list.first?.mid
            }
        } catch {
            // Keep existing machines list on transient poll failure.
        }
    }

    func fetchStatus() async {
        #if DEBUG
        if isMockMode {
            if status == nil { loadMockData() }
            return
        }
        #endif
        guard !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            isConnected = false
            lastError = "Set the server URL and key in Settings"
            return
        }
        do {
            await fetchMachines()
            let req = try makeRequest(path: "/api/status")
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                isConnected = false
                lastError = "HTTP \(code)"
                return
            }
            // Speed: skip decoding and re-drawing the whole app when nothing changed
            // (the relay bumps updatedAt on every heartbeat, so ignore that field).
            let sig = Self.statusSignature(data, selectedMid: selectedMid)
            if sig == lastStatusSig, status != nil {
                if !isConnected { isConnected = true }
                if lastError != nil { lastError = nil }
                return
            }
            let next = try JSONDecoder().decode(StatusResponse.self, from: data)
            CrewNotifier.shared.compare(old: status?.peers, new: next.peers, name: { [weak self] in self?.displayName(for: $0) ?? $0.name })
            lastStatusSig = sig
            status = next
            if !isConnected { isConnected = true }
            if lastError != nil { lastError = nil }
        } catch {
            isConnected = false
            lastError = error.localizedDescription
        }
    }

    func sendPrompt(to target: String, text: String, kind: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        #if DEBUG
        if isMockMode {
            lastDeliveryMessage = "Sent (mock)"
            return
        }
        #endif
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

    func sendBossGoal(_ goal: String) async -> Bool {
        let trimmed = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        #if DEBUG
        if isMockMode {
            lastDeliveryMessage = "Boss goal queued (mock)"
            return true
        }
        #endif
        do {
            let payload = BossGoalPayload(action: "goal", goal: trimmed)
            let req = try makeRequest(path: "/api/boss", method: "POST", body: try JSONEncoder().encode(payload))
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else {
                lastDeliveryMessage = (try? JSONDecoder().decode(RoomActionResponse.self, from: data))?.error ?? "Boss goal failed (HTTP \(code))"
                return false
            }
            lastDeliveryMessage = "Boss goal queued"
            await fetchStatus()
            return true
        } catch {
            lastDeliveryMessage = "Boss error: \(error.localizedDescription)"
            return false
        }
    }

    func addStudio(name: String, folder: String? = nil) async -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { lastDeliveryMessage = "Studio name required"; return false }
        #if DEBUG
        if isMockMode {
            lastDeliveryMessage = "Studio queued (mock)"
            return true
        }
        #endif
        do {
            let cleanFolder = folder?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let payload = StudioAddPayload(action: "add", name: trimmed, folder: cleanFolder.isEmpty ? nil : cleanFolder)
            let req = try makeRequest(path: "/api/studio", method: "POST", body: try JSONEncoder().encode(payload))
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else {
                lastDeliveryMessage = (try? JSONDecoder().decode(RoomActionResponse.self, from: data))?.error ?? "Studio add failed (HTTP \(code))"
                return false
            }
            lastDeliveryMessage = "Studio added"
            await fetchStatus()
            return true
        } catch {
            lastDeliveryMessage = "Studio error: \(error.localizedDescription)"
            return false
        }
    }

    @discardableResult
    func studioAction(
        _ action: String,
        id: String,
        name: String? = nil,
        folder: String? = nil,
        dept: String? = nil,
        delta: Int? = nil
    ) async -> Bool {
        let previousStudios = status?.studios
        let applied = applyOptimisticStudioAction(action, id: id, name: name, folder: folder, dept: dept, delta: delta)
        if !applied && action != "add" {
            return false
        }

        #if DEBUG
        if isMockMode {
            lastDeliveryMessage = "Studio \(action) applied (mock)"
            return true
        }
        #endif

        do {
            let payload = StudioActionPayload(
                action: action,
                id: id,
                name: name,
                folder: folder,
                dept: dept,
                delta: delta
            )
            let req = try makeRequest(path: "/api/studio", method: "POST", body: try JSONEncoder().encode(payload))
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let decoded = try? JSONDecoder().decode(RoomActionResponse.self, from: data)
            guard code == 200, decoded?.ok != false else {
                status?.studios = previousStudios
                lastDeliveryMessage = decoded?.error ?? "Studio \(action) failed (HTTP \(code))"
                return false
            }
            lastDeliveryMessage = "Studio updated"
            return true
        } catch {
            status?.studios = previousStudios
            lastDeliveryMessage = "Studio error: \(error.localizedDescription)"
            return false
        }
    }

    @discardableResult
    private func applyOptimisticStudioAction(
        _ action: String,
        id: String,
        name: String?,
        folder: String?,
        dept: String?,
        delta: Int?
    ) -> Bool {
        guard var list = status?.studios, let idx = list.firstIndex(where: { $0.id == id }) else {
            return false
        }

        switch action {
        case "rename":
            let clean = String((name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(14))
            guard !clean.isEmpty else { return false }
            list[idx].name = clean
        case "folder":
            let clean = (folder ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return false }
            list[idx].folder = clean
        case "delete":
            guard list.count > 1 else {
                lastDeliveryMessage = "Cannot delete the last floor"
                return false
            }
            list.remove(at: idx)
        case "deptAdd":
            let clean = (dept ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard !clean.isEmpty, clean.count <= 12 else { return false }
            var current = list[idx].resolvedDepartments
            guard current.count < 5, !current.contains(clean) else { return false }
            current.append(clean)
            list[idx].departments = current
        case "deptRemove":
            let target = (dept ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            var current = list[idx].resolvedDepartments
            guard let removeIdx = current.firstIndex(of: target), current.count > 1 else { return false }
            current.remove(at: removeIdx)
            let fallback = current[0]
            list[idx].departments = current
            for wi in list[idx].workers.indices {
                let d = list[idx].workers[wi].dept.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                if (d.isEmpty ? "ENG" : d) == target {
                    list[idx].workers[wi].dept = fallback
                }
            }
        case "deptMove":
            guard let delta, delta != 0 else { return false }
            let target = (dept ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            var current = list[idx].resolvedDepartments
            guard let fromIdx = current.firstIndex(of: target) else { return false }
            let toIdx = min(current.count - 1, max(0, fromIdx + delta))
            guard toIdx != fromIdx else { return false }
            let moved = current.remove(at: fromIdx)
            current.insert(moved, at: toIdx)
            list[idx].departments = current
        default:
            return false
        }

        status?.studios = list
        return true
    }

    var teamPanes: [TeamPane] {
        status?.team ?? []
    }

    var teamModels: [String: [String]] {
        status?.teamModels ?? [:]
    }

    @discardableResult
    func teamAction(
        machine: String? = nil,
        action: String,
        args: TeamActionArgs = TeamActionArgs()
    ) async -> Bool {
        let previousTeam = status?.team
        applyOptimisticTeamAction(action, args: args)

        #if DEBUG
        if isMockMode {
            if action == "add" || action == "start" {
                applyMockTeamCreation(action: action, args: args)
            }
            lastDeliveryMessage = "Team \(action) applied (mock)"
            return true
        }
        #endif

        do {
            let cleanMachine = machine?.trimmingCharacters(in: .whitespacesAndNewlines)
            let payload = TeamActionPayload(
                kind: "team",
                action: action,
                machine: (cleanMachine?.isEmpty == false) ? cleanMachine : nil,
                pane: args.pane,
                model: args.model,
                cli: args.cli,
                name: args.name,
                workers: args.workers,
                mix: args.mix,
                dir: args.dir,
                session: args.session
            )
            let req = try makeRequest(path: "/api/team", method: "POST", body: try JSONEncoder().encode(payload))
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let decoded = try? JSONDecoder().decode(RoomActionResponse.self, from: data)
            guard (200...299).contains(code), decoded?.ok != false else {
                status?.team = previousTeam
                lastDeliveryMessage = decoded?.error ?? "Team \(action) failed (HTTP \(code))"
                return false
            }
            lastDeliveryMessage = "Team \(action) queued"
            return true
        } catch {
            status?.team = previousTeam
            lastDeliveryMessage = "Team error: \(error.localizedDescription)"
            return false
        }
    }

    private func applyOptimisticTeamAction(_ action: String, args: TeamActionArgs) {
        guard var list = status?.team else { return }
        switch action {
        case "model":
            guard let pane = args.pane, let model = args.model,
                  let idx = list.firstIndex(where: { $0.pane == pane }) else { return }
            list[idx].model = model
        case "remove":
            guard let pane = args.pane else { return }
            list.removeAll { $0.pane == pane }
        default:
            return
        }
        status?.team = list
    }

    #if DEBUG
    private func applyMockTeamCreation(action: String, args: TeamActionArgs) {
        var list = status?.team ?? []
        if action == "start" {
            let count = max(1, min(8, args.workers ?? 3))
            let mix = (args.mix ?? "mix").lowercased()
            let clis = ["claude", "agy", "codex"]
            var next: [TeamPane] = [
                TeamPane(pane: "%100", name: "host", cli: "claude", model: "opus", role: "host")
            ]
            for i in 0..<count {
                let cli = mix == "mix" ? clis[i % clis.count] : mix
                let fallbackModel = status?.teamModels?[cli]?.first ?? (cli == "codex" ? "gpt-6-luna" : cli == "agy" ? "gemini-4-hydrogen-low" : "sonnet")
                let m = (mix == cli && !(args.model ?? "").isEmpty) ? (args.model ?? fallbackModel) : fallbackModel
                next.append(TeamPane(pane: "%\(101 + i)", name: "\(cli)-\(i + 1)", cli: cli, model: m, role: "worker"))
            }
            status?.team = next
            return
        }
        let cli = args.cli ?? "claude"
        let nextNum = (list.compactMap { Int($0.pane.dropFirst()) }.max() ?? 100) + 1
        let fallbackModel = status?.teamModels?[cli]?.first ?? ""
        let name = (args.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        list.append(TeamPane(
            pane: "%\(nextNum)",
            name: name.isEmpty ? "\(cli)-\(list.count + 1)" : name,
            cli: cli,
            model: args.model ?? fallbackModel,
            role: "worker"
        ))
        status?.team = list
    }
    #endif

    /// Uploads a file (<= 20 MB) in 1 MB chunks to the relay for delivery to a studio, session, or Mac inbox.
    func sendFile(
        name: String,
        data: Data,
        target: FileTarget,
        note: String? = nil,
        onProgress: (Int, Int) -> Void
    ) async -> (ok: Bool, message: String) {
        let maxBytes = 20 * 1024 * 1024
        guard data.count <= maxBytes else {
            let msg = "File exceeds 20 MB limit"
            lastDeliveryMessage = msg
            return (false, msg)
        }
        let chunkSize = 1024 * 1024
        let totalChunks = max(1, (data.count + chunkSize - 1) / chunkSize)
        let cleanNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalNote = (cleanNote?.isEmpty == false) ? cleanNote : nil

        #if DEBUG
        if isMockMode {
            for idx in 0..<totalChunks {
                try? await Task.sleep(nanoseconds: 120_000_000)
                onProgress(idx + 1, totalChunks)
            }
            lastDeliveryMessage = "Sent \(name) (mock)"
            return (true, "Sent \(name) (mock)")
        }
        #endif

        do {
            let startPayload = FileStartPayload(name: name, size: data.count, target: target, note: finalNote)
            let startReq = try makeRequest(path: "/api/file/start", method: "POST", body: try JSONEncoder().encode(startPayload))
            let (startData, startResp) = try await URLSession.shared.data(for: startReq)
            let startCode = (startResp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(startCode) else {
                let err = (try? JSONDecoder().decode(RoomActionResponse.self, from: startData))?.error
                let msg = err ?? "File start failed (HTTP \(startCode))"
                lastDeliveryMessage = msg
                return (false, msg)
            }
            let fid = try JSONDecoder().decode(FileStartResponse.self, from: startData).fid

            let base = serverURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let token = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)

            for idx in 0..<totalChunks {
                let start = idx * chunkSize
                let end = min(start + chunkSize, data.count)
                let chunk = data.subdata(in: start..<end)

                guard let chunkURL = URL(string: "\(base)/api/file/\(fid)/\(idx)") else {
                    throw URLError(.badURL)
                }
                var putReq = URLRequest(url: chunkURL, timeoutInterval: 30)
                putReq.httpMethod = "PUT"
                putReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                putReq.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
                putReq.httpBody = chunk

                let (_, putResp) = try await URLSession.shared.data(for: putReq)
                let putCode = (putResp as? HTTPURLResponse)?.statusCode ?? 0
                guard (200...299).contains(putCode) else {
                    let msg = "Chunk \(idx + 1)/\(totalChunks) failed (HTTP \(putCode))"
                    lastDeliveryMessage = msg
                    return (false, msg)
                }
                onProgress(idx + 1, totalChunks)
            }

            let doneReq = try makeRequest(path: "/api/file/\(fid)/done", method: "POST", body: try JSONEncoder().encode(FileDonePayload(chunks: totalChunks)))
            let (doneData, doneResp) = try await URLSession.shared.data(for: doneReq)
            let doneCode = (doneResp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(doneCode) else {
                let err = (try? JSONDecoder().decode(RoomActionResponse.self, from: doneData))?.error
                let msg = err ?? "File finish failed (HTTP \(doneCode))"
                lastDeliveryMessage = msg
                return (false, msg)
            }

            lastDeliveryMessage = "Sent \(name)"
            await fetchStatus()
            return (true, "Sent \(name)")
        } catch {
            let msg = "File error: \(error.localizedDescription)"
            lastDeliveryMessage = msg
            return (false, msg)
        }
    }

    /// Tasks tab: hands an idea to a session ("auto" = least busy, "new" = a fresh session). Returns the task id.
    @discardableResult
    func assignTask(text: String, to target: String, cli: String = "claude") async -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        #if DEBUG
        if isMockMode {
            let id = "mock-\(Int(Date().timeIntervalSince1970))"
            let now = Date().timeIntervalSince1970 * 1000
            let peerName = status?.peers.first(where: { $0.id == target })?.name ?? "auto"
            let task = TaskInfo(id: id, text: trimmed, to: target, toName: peerName, status: "running", at: now)
            if let current = status {
                var tasks = current.tasks
                tasks.insert(task, at: 0)
                status = StatusResponse(machine: current.machine, mid: current.mid, httpPort: current.httpPort, peers: current.peers, tasks: tasks, updatedAt: now, usage: current.usage, rooms: current.rooms)
            }
            lastDeliveryMessage = "Task assigned (mock)"
            return id
        }
        #endif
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
        #if DEBUG
        if isMockMode {
            let baseId = id.components(separatedBy: "-chat-").first ?? id
            let tail = status?.peers.first(where: { $0.id == baseId })?.tail ?? ""
            if id.contains("-chat-") {
                return "#chat 0/1\n❯ Check the Pixel HQ build\n⏺ \(tail.isEmpty ? "Ready." : tail)"
            }
            return tail.isEmpty ? "(empty pane)" : tail
        }
        #endif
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
        #if DEBUG
        if isMockMode {
            if (action == "enter" || action == "yes"), let current = status,
               let idx = current.peers.firstIndex(where: { $0.id == id }) {
                var peers = current.peers
                peers[idx].state = "working"
                status = StatusResponse(machine: current.machine, mid: current.mid, httpPort: current.httpPort, peers: peers, tasks: current.tasks, updatedAt: current.updatedAt, usage: current.usage, rooms: current.rooms)
            }
            lastDeliveryMessage = "Nudged (\(action))"
            return
        }
        #endif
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
        #if DEBUG
        if isMockMode {
            lastDeliveryMessage = "Spawned \(cli) (mock)"
            return
        }
        #endif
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

    /// Room actions posted to POST /api/room: start, say, stop.
    @discardableResult
    func roomAction(
        action: String,
        room: String? = nil,
        text: String? = nil,
        topic: String? = nil,
        mode: String? = nil,
        panes: [String]? = nil,
        rounds: Int? = nil
    ) async -> Bool {
        #if DEBUG
        if isMockMode {
            return handleMockRoomAction(action: action, room: room, text: text, topic: topic, mode: mode, panes: panes, rounds: rounds)
        }
        #endif
        do {
            let payload = RoomActionPayload(
                action: action,
                room: room,
                text: text,
                topic: topic,
                mode: mode,
                panes: panes,
                rounds: rounds
            )
            let req = try makeRequest(path: "/api/room", method: "POST", body: try JSONEncoder().encode(payload))
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else {
                let errText = (try? JSONDecoder().decode(RoomActionResponse.self, from: data))?.error
                lastDeliveryMessage = errText ?? "Room \(action) failed (HTTP \(code))"
                return false
            }
            let decoded = try? JSONDecoder().decode(RoomActionResponse.self, from: data)
            if decoded?.ok == false {
                lastDeliveryMessage = decoded?.error ?? "Room \(action) rejected"
                return false
            }
            lastDeliveryMessage = action == "start" ? "Meeting started" : action == "say" ? "Sent to meeting" : "Stop sent"
            await fetchStatus()
            return true
        } catch {
            lastDeliveryMessage = "Room error: \(error.localizedDescription)"
            return false
        }
    }

    // MARK: - Mock Data (-mock)

    #if DEBUG
    private func loadMockData() {
        func w(_ st: String, _ r: String, _ sn: String?) -> WatchdogStatus {
            WatchdogStatus(state: st, reason: r, since: nil, snippet: sn)
        }
        var p1 = PeerInfo(id: "1", name: "ai-link-9f2c", cli: "claude", cwd: "/Users/me/Projects/ai-link/ai-remote", remote: false, machine: "mac", pane: "%3", isHost: true, seen: 0, watchdog: w("ok", "", nil))
        p1.state = "working"
        p1.tail = "⏺ Edit ContentView.swift\n  ⎿ Added Pixel HQ views\n⏺ Bash xcodebuild -scheme AILinkRemote\n  ⎿ ** BUILD SUCCEEDED **\n✻ Compiling… (12s · esc to interrupt)"
        p1.window = "ai-remote"

        var p2 = PeerInfo(id: "2", name: "agy-worker", cli: "agy", cwd: "/Users/me/Projects/ai-link/ai-remote", remote: false, machine: "mac", pane: "%5", isHost: false, seen: 0, watchdog: w("ok", "", nil))
        p2.state = "waiting"
        p2.tail = "Run: npm install three\nAllow this command? (y/n)"
        p2.window = "ai-remote"

        var p3 = PeerInfo(id: "3", name: "codex-2", cli: "codex", cwd: "/Users/me/site", remote: false, machine: "mac", pane: "%7", isHost: false, seen: 0, watchdog: w("ok", "", nil))
        p3.state = "idle"
        p3.tail = "› Ready for the next task"
        p3.window = "bakery-site"

        let now = Date().timeIntervalSince1970 * 1000

        let room1 = RoomSummary(
            id: "r4rzol",
            mode: "meeting",
            topic: "Ship Pixel HQ iPhone layout",
            status: "running",
            speaking: "agy-worker",
            turn: 2,
            turns: 4,
            members: [
                RoomMember(name: "ai-link-9f2c", cli: "claude", pane: "%3"),
                RoomMember(name: "agy-worker", cli: "agy", pane: "%5"),
                RoomMember(name: "codex-2", cli: "codex", pane: "%7")
            ],
            messages: [
                RoomLine(who: "ai-link-9f2c", text: "Building home should keep the roof antenna, 3F MEETING, 2F STUDIOS per tmux window, and 1F LOBBY | HR."),
                RoomLine(who: "agy-worker", text: "Agreed. Tapping a sprite in a studio hops with a speech bubble, then opens the session sheet with Chat, Terminal, and Approve."),
                RoomLine(who: "codex-2", text: "Also added mock rooms and POST /api/room wiring for SAY, STOP, and + NEW MEETING.")
            ],
            decision: "",
            plan: "",
            updatedAt: now - 15_000
        )

        let room2 = RoomSummary(
            id: "r2k81m",
            mode: "review",
            topic: "Relay /api/room contract check",
            status: "done",
            speaking: "",
            turn: 3,
            turns: 3,
            members: [
                RoomMember(name: "ai-link-9f2c", cli: "claude", pane: "%3"),
                RoomMember(name: "codex-2", cli: "codex", pane: "%7")
            ],
            messages: [
                RoomLine(who: "ai-link-9f2c", text: "Checked worker.mjs and cloud-agent.mjs: roomsSummary returns up to 5 rooms newest first."),
                RoomLine(who: "codex-2", text: "Confirmed start validates live AI panes and say appends via humanSay."),
                RoomLine(who: "ai-link-9f2c", text: "DECISION: GO — contract is solid.")
            ],
            decision: "GO",
            plan: "/Users/me/Projects/ai-link/ai-remote/CONTRACT.md",
            updatedAt: now - 420_000
        )

        let accounts = [
            UsageAccount(cli: "claude", account: "main", inTmux: true, at: now - 30_000, limits: [
                AccountLimit(name: "5h", pct: 34, resetsAt: now + 7_200_000),
                AccountLimit(name: "wk", pct: 58, resetsAt: now + 200_000_000)
            ]),
            UsageAccount(cli: "agy", account: "main", inTmux: true, at: now - 45_000, limits: [
                AccountLimit(name: "gem 5h", pct: 22, resetsAt: now + 10_000_000),
                AccountLimit(name: "c+g wk", pct: 71, resetsAt: now + 180_000_000)
            ]),
            UsageAccount(cli: "codex", account: "work", inTmux: false, at: now - 3_600_000, limits: [
                AccountLimit(name: "5h", pct: 12, resetsAt: now + 14_000_000)
            ])
        ]

        status = StatusResponse(
            machine: "Pauls-MacBook-Pro",
            mid: "m",
            httpPort: 47812,
            peers: [p1, p2, p3],
            tasks: [
                TaskInfo(id: "t1", text: "Make a landing page for the bakery", toName: "codex-2", status: "done", at: now - 900_000, doneAt: now - 120_000, summary: "Built a one-page bakery site with menu and map.", files: ["/Users/me/site/index.html"], urls: ["https://example.com"], notes: "", tail: "Done.", hasPreview: false),
                TaskInfo(id: "t2", text: "Write tests for the parser", toName: "ai-link-9f2c", status: "running", at: now - 60_000),
            ],
            updatedAt: now,
            usage: UsageInfo(
                limits: [
                    UsageLimit(kind: "five_hour", percentUsed: 34, resetsAt: now + 7_200_000),
                    UsageLimit(kind: "seven_day", percentUsed: 58, resetsAt: now + 200_000_000)
                ],
                sessions: [
                    UsageSession(id: "1", name: "ai-link-9f2c", model: "Opus 5.5", effort: "high", ctxPct: 22, ctxUsed: 220_000, ctxLimit: 1_000_000, costUsd: 3.2, at: now)
                ],
                updatedAt: now,
                accounts: accounts
            ),
            rooms: [room1, room2],
            team: [
                TeamPane(pane: "%3", name: "host", cli: "claude", model: "opus", role: "host"),
                TeamPane(pane: "%5", name: "agy-worker", cli: "agy", model: "gemini-4-hydrogen-high", role: "worker"),
                TeamPane(pane: "%7", name: "codex-2", cli: "codex", model: "gpt-6-luna", role: "worker"),
                TeamPane(pane: "%9", name: "claude-2", cli: "claude", model: "sonnet", role: "worker"),
                TeamPane(pane: "%11", name: "radar", cli: "claude", model: "", role: "radar")
            ],
            teamModels: [
                "agy": ["gemini-4-hydrogen-low", "gemini-4-hydrogen-high"],
                "codex": ["gpt-6-luna"],
                "claude": ["haiku", "sonnet", "opus"]
            ]
        )
        isConnected = true
    }

    private func handleMockRoomAction(
        action: String,
        room: String?,
        text: String?,
        topic: String?,
        mode: String?,
        panes: [String]?,
        rounds: Int?
    ) -> Bool {
        guard let current = status else { return false }
        var rooms = current.rooms ?? []
        let now = Date().timeIntervalSince1970 * 1000

        switch action {
        case "start":
            let cleanTopic = (topic ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanTopic.isEmpty else { return false }
            let paneSet = Set(panes ?? [])
            let members = current.peers
                .filter { paneSet.isEmpty ? !$0.pane.isEmpty : paneSet.contains($0.pane) }
                .map { RoomMember(name: displayName(for: $0), cli: $0.cli, pane: $0.pane) }
            let created = RoomSummary(
                id: "rmock\(Int(now) % 10000)",
                mode: mode ?? "discuss",
                topic: cleanTopic,
                status: "running",
                speaking: members.first?.name,
                turn: 1,
                turns: rounds ?? 2,
                members: members,
                messages: [
                    RoomLine(who: "system", text: "Room started (\(mode ?? "discuss"), \(rounds ?? 2) rounds).")
                ],
                decision: "",
                plan: "",
                updatedAt: now
            )
            rooms.insert(created, at: 0)
            lastDeliveryMessage = "Meeting started (mock)"
        case "say":
            guard let roomId = room,
                  let idx = rooms.firstIndex(where: { $0.id == roomId }),
                  let cleanText = text?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !cleanText.isEmpty else { return false }
            var updated = rooms[idx]
            var msgs = updated.messages
            msgs.append(RoomLine(who: "you", text: cleanText))
            updated = RoomSummary(
                id: updated.id, mode: updated.mode, topic: updated.topic, status: updated.status,
                speaking: updated.speaking, turn: updated.turn, turns: updated.turns,
                members: updated.members, messages: msgs, decision: updated.decision,
                plan: updated.plan, updatedAt: now
            )
            rooms[idx] = updated
            lastDeliveryMessage = "Sent to meeting (mock)"
        case "stop":
            guard let roomId = room,
                  let idx = rooms.firstIndex(where: { $0.id == roomId }) else { return false }
            let old = rooms[idx]
            rooms[idx] = RoomSummary(
                id: old.id, mode: old.mode, topic: old.topic, status: "done",
                speaking: "", turn: old.turn, turns: old.turns,
                members: old.members, messages: old.messages, decision: old.decision,
                plan: old.plan, updatedAt: now
            )
            lastDeliveryMessage = "Stopped meeting (mock)"
        default:
            return false
        }

        status = StatusResponse(
            machine: current.machine,
            mid: current.mid,
            httpPort: current.httpPort,
            peers: current.peers,
            tasks: current.tasks,
            updatedAt: now,
            usage: current.usage,
            rooms: rooms
        )
        return true
    }
    #endif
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

    /// When each peer started working, and when we last notified about it.
    private var workingSince: [String: Date] = [:]
    private var lastPosted: [String: Date] = [:]
    /// A turn must run this long before "finished" is worth a banner (filters state flicker).
    private let minWorkSeconds: TimeInterval = 30
    /// At most one banner per session in this window.
    private let cooldownSeconds: TimeInterval = 180

    func compare(old: [PeerInfo]?, new: [PeerInfo], name: (PeerInfo) -> String) {
        guard let old else { return } // first load: nothing changed yet
        guard UserDefaults.standard.object(forKey: "notifyOn") as? Bool ?? true else { return }
        let before = Dictionary(old.map { ($0.id, $0.state ?? "idle") }, uniquingKeysWith: { a, _ in a })
        let nowDate = Date()
        for p in new {
            let now = p.state ?? "idle"
            if now == "working" {
                if workingSince[p.id] == nil { workingSince[p.id] = nowDate }
            }
            guard let was = before[p.id] else { continue }
            if was == "working" && now == "idle" {
                let started = workingSince.removeValue(forKey: p.id) ?? nowDate
                if nowDate.timeIntervalSince(started) >= minWorkSeconds, canPost(p.id, at: nowDate) {
                    post(p, name: name(p), finished: true)
                }
            } else if was != "waiting" && now == "waiting" {
                workingSince.removeValue(forKey: p.id)
                if canPost(p.id, at: nowDate) { post(p, name: name(p), finished: false) }
            } else if now != "working" {
                workingSince.removeValue(forKey: p.id)
            }
        }
    }

    private func canPost(_ id: String, at date: Date) -> Bool {
        if let last = lastPosted[id], date.timeIntervalSince(last) < cooldownSeconds { return false }
        lastPosted[id] = date
        return true
    }

    private func post(_ p: PeerInfo, name: String, finished: Bool) {
        SoundFX.play(finished ? .done : .mascot)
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
