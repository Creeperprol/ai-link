import CryptoKit
import Foundation

public enum Parsers {
    // MARK: - Regexes

    private static let aiCmdRegex = try! NSRegularExpression(
        pattern: #"^(claude|codex|agy(?:-real)?|gemini|qwen|aider)$|^\d+\.\d+\.\d+$"#,
        options: [.caseInsensitive]
    )

    private static let waitingRegex = try! NSRegularExpression(
        pattern: #"Do you want to|Allow (command|this|once)|Approve\b|\(y/n\)|\[y/N\]|Press enter to confirm|❯ 1\. Yes|Waiting for (your )?approval"#,
        options: [.caseInsensitive]
    )

    private static let validAccountRegex = try! NSRegularExpression(
        pattern: #"^[A-Za-z0-9_-]{1,24}$"#,
        options: []
    )

    private static let batteryRegex = try! NSRegularExpression(
        pattern: #"(\d+)%;\s*([\w ]+?);"#,
        options: []
    )

    private static let pageSizeRegex = try! NSRegularExpression(
        pattern: #"page size of (\d+)"#,
        options: []
    )

    private static let envPairRegex = try! NSRegularExpression(
        pattern: #"\b([A-Z_][A-Z0-9_]*)=([^\s]*)"#,
        options: []
    )

    private static let keychainAcctRegex = try! NSRegularExpression(
        pattern: #""acct"<blob>="([^"]+)""#,
        options: []
    )

    private static let loadAvgRegex = try! NSRegularExpression(
        pattern: #"load averages?:\s*([\d.]+)"#,
        options: [.caseInsensitive]
    )

    private static let uptimeSegmentRegex = try! NSRegularExpression(
        pattern: #"\bup\s+([^,]+(?:,\s*\d+:\d+|\s+\d+\s+mins?)?)"#,
        options: [.caseInsensitive]
    )

    // MARK: - Crew / Pane Parsing

    public static func isAICommand(_ cmd: String) -> Bool {
        let range = NSRange(cmd.startIndex..<cmd.endIndex, in: cmd)
        return aiCmdRegex.firstMatch(in: cmd, options: [], range: range) != nil
    }

    public static func detectPaneState(text: String, prevHash: String?) -> (state: CrewState, hash: String) {
        let nonEmpty = text
            .components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }

        let tail = nonEmpty.suffix(15).joined(separator: "\n")
        let digest = SHA256.hash(data: Data(tail.utf8))
        let hash = digest.map { String(format: "%02x", $0) }.joined()

        let bottom = nonEmpty.suffix(7).joined(separator: "\n")
        let bottomRange = NSRange(bottom.startIndex..<bottom.endIndex, in: bottom)
        if waitingRegex.firstMatch(in: bottom, options: [], range: bottomRange) != nil {
            return (.waiting, hash)
        }

        if let prevHash, !prevHash.isEmpty, prevHash != hash {
            return (.working, hash)
        }
        return (.idle, hash)
    }

    public static func paneState(text: String, prevHash: String?) -> (state: CrewState, hash: String) {
        detectPaneState(text: text, prevHash: prevHash)
    }

    // MARK: - System Vitals Parsing

    public static func parseBattery(_ out: String) -> (pct: Int, state: String)? {
        let range = NSRange(out.startIndex..<out.endIndex, in: out)
        guard let match = batteryRegex.firstMatch(in: out, options: [], range: range),
              let pctRange = Range(match.range(at: 1), in: out),
              let stateRange = Range(match.range(at: 2), in: out),
              let pct = Int(out[pctRange]) else {
            return nil
        }
        return (pct, String(out[stateRange]).trimmingCharacters(in: .whitespaces))
    }

    public static func parseDf(_ out: String) -> (freeGB: Double, usedFrac: Double)? {
        let lines = out.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: .newlines)
        guard lines.count >= 2 else { return nil }
        let cols = lines[1].split(whereSeparator: { $0.isWhitespace })
        guard cols.count >= 4,
              let size = Double(cols[1]),
              let avail = Double(cols[3]),
              size > 0 else {
            return nil
        }
        let freeGB = avail / 1_048_576.0
        let usedFrac = max(0.0, min(1.0, 1.0 - (avail / size)))
        return (freeGB, usedFrac)
    }

    public static func parseVmStat(_ out: String, totalBytes: UInt64) -> Double {
        guard totalBytes > 0 else { return 0 }
        let range = NSRange(out.startIndex..<out.endIndex, in: out)
        var pageSize: Double = 16384
        if let m = pageSizeRegex.firstMatch(in: out, options: [], range: range),
           let r = Range(m.range(at: 1), in: out),
           let parsed = Double(out[r]) {
            pageSize = parsed
        }

        func pages(for key: String) -> Double {
            let escaped = NSRegularExpression.escapedPattern(for: key)
            guard let re = try? NSRegularExpression(pattern: "\(escaped):\\s+(\\d+)", options: []),
                  let m = re.firstMatch(in: out, options: [], range: range),
                  let r = Range(m.range(at: 1), in: out),
                  let val = Double(out[r]) else {
                return 0
            }
            return val
        }

        let usedPages = pages(for: "Pages active")
            + pages(for: "Pages wired down")
            + pages(for: "Pages occupied by compressor")
        let usedBytes = usedPages * pageSize
        return max(0.0, min(1.0, usedBytes / Double(totalBytes)))
    }

    public static func parseUptimeLoad(_ out: String) -> (uptime: String, loadAvg: Double) {
        let range = NSRange(out.startIndex..<out.endIndex, in: out)
        var loadAvg = 0.0
        if let m = loadAvgRegex.firstMatch(in: out, options: [], range: range),
           let r = Range(m.range(at: 1), in: out),
           let val = Double(out[r]) {
            loadAvg = val
        }

        var uptime = ""
        if let m = uptimeSegmentRegex.firstMatch(in: out, options: [], range: range),
           let r = Range(m.range(at: 1), in: out) {
            uptime = String(out[r]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return (uptime, loadAvg)
    }

    // MARK: - Accounts & Usage Parsing

    public static func isValidAccountName(_ name: String) -> Bool {
        let range = NSRange(name.startIndex..<name.endIndex, in: name)
        return validAccountRegex.firstMatch(in: name, options: [], range: range) != nil
    }

    public static func shortLimit(_ name: String) -> String {
        switch name {
        case "five_hour", "5h": return "5h"
        case "seven_day", "week": return "wk"
        case "spend_limit": return "$"
        case "month": return "mo"
        case "day": return "dy"
        default: return String(name.prefix(3))
        }
    }

    public static func windowName(_ minutes: Int) -> String {
        if minutes <= 0 { return "" }
        if minutes <= 300 { return "5h" }
        if minutes <= 1440 { return "day" }
        if minutes <= 10080 { return "week" }
        return "month"
    }

    public static func parseCodexLimits(_ text: String) -> (plan: String, limits: [AccountLimit])? {
        let lines = text.components(separatedBy: .newlines)
        for line in lines.reversed() {
            guard line.contains("\"rate_limits\""),
                  let data = line.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) else {
                continue
            }
            guard let rl = findRateLimits(in: json) else { continue }
            var limits: [AccountLimit] = []
            for key in ["primary", "secondary"] {
                if let win = rl[key] as? [String: Any],
                   let usedPct = numberValue(win["used_percent"]) {
                    let minutes = intValue(win["window_minutes"]) ?? 0
                    let name = shortLimit(windowName(minutes))
                    let resetsAt = stringOrEpoch(win["resets_at"])
                    limits.append(AccountLimit(group: nil, name: name, pct: usedPct, resetsAt: resetsAt))
                }
            }
            let plan = (rl["plan_type"] as? String) ?? ""
            return (plan, limits)
        }
        return nil
    }

    private static func findRateLimits(in obj: Any) -> [String: Any]? {
        guard let dict = obj as? [String: Any] else { return nil }
        if let rl = dict["rate_limits"] as? [String: Any] {
            return rl
        }
        for value in dict.values {
            if let found = findRateLimits(in: value) {
                return found
            }
        }
        return nil
    }

    public static func parseAgyUsage(_ text: String) -> [AccountLimit]? {
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let command = root["command"] as? [String: Any],
              let cmdData = command["data"] as? [String: Any],
              let groups = cmdData["groups"] as? [[String: Any]] else {
            return nil
        }

        struct RawBucket {
            let rawGroup: String
            let rawWindow: String
            let limit: AccountLimit
        }

        var collected: [RawBucket] = []
        for g in groups {
            let rawGroupName = (g["name"] as? String) ?? ""
            let lowerGroup = rawGroupName.lowercased()
            let shortGroup: String
            if lowerGroup.contains("gemini") {
                shortGroup = "gem"
            } else if lowerGroup.contains("claude") || lowerGroup.contains("gpt") {
                shortGroup = "c+g"
            } else {
                shortGroup = String(lowerGroup.prefix(8))
            }

            let buckets = (g["buckets"] as? [[String: Any]]) ?? []
            for b in buckets {
                let disabled = (b["disabled"] as? Bool) ?? false
                let remFrac = numberValue(b["remaining_fraction"])
                if remFrac == nil && !disabled { continue }

                let winStr = (b["window"] as? String) ?? ""
                let idStr = (b["id"] as? String) ?? ""
                let combined = "\(idStr) \(winStr)".lowercased()
                let rawWindow: String
                if winStr == "weekly" {
                    rawWindow = "week"
                } else if combined.contains("5h") || combined.contains("five") {
                    rawWindow = "5h"
                } else {
                    rawWindow = winStr
                }

                let pct = disabled ? 0.0 : ((1.0 - (remFrac ?? 1.0)) * 100.0).rounded()
                let resetsAt = disabled ? nil : stringOrEpoch(b["reset_time"])
                let limit = AccountLimit(
                    group: shortGroup,
                    name: shortLimit(rawWindow),
                    pct: pct,
                    resetsAt: resetsAt,
                    off: disabled ? true : nil
                )
                collected.append(RawBucket(rawGroup: lowerGroup, rawWindow: rawWindow, limit: limit))
            }
        }

        collected.sort { lhs, rhs in
            if lhs.rawGroup != rhs.rawGroup {
                return lhs.rawGroup > rhs.rawGroup
            }
            let lRank = lhs.rawWindow == "week" ? 0 : 1
            let rRank = rhs.rawWindow == "week" ? 0 : 1
            return lRank < rRank
        }

        return collected.map(\.limit)
    }

    public static func parseAgyKeychain(_ dumpText: String) -> [String] {
        let records = dumpText.components(separatedBy: "\nkeychain:")
        var names = Set<String>()
        for rec in records {
            guard rec.contains("\"svce\"<blob>=\"ai-account.agy\"") || rec.contains("\"svce\"<blob>=\"ai-account.agy-unified\"") || rec.contains("\"svce\"<blob>=\"ai-account.agy-file\"") else { continue }
            let range = NSRange(rec.startIndex..<rec.endIndex, in: rec)
            if let match = keychainAcctRegex.firstMatch(in: rec, options: [], range: range),
               let acctRange = Range(match.range(at: 1), in: rec) {
                let acct = String(rec[acctRange])
                if isValidAccountName(acct) {
                    names.insert(acct)
                }
            }
        }
        return names.sorted()
    }

    public static func accountFromEnv(cli: String, envText: String, root: String) -> String {
        let targetKey: String
        switch cli {
        case "claude": targetKey = "CLAUDE_CONFIG_DIR"
        case "codex": targetKey = "CODEX_HOME"
        default: return "main"
        }

        let range = NSRange(envText.startIndex..<envText.endIndex, in: envText)
        let matches = envPairRegex.matches(in: envText, options: [], range: range)
        var envValue: String?
        for m in matches {
            guard let kRange = Range(m.range(at: 1), in: envText),
                  let vRange = Range(m.range(at: 2), in: envText) else { continue }
            if String(envText[kRange]) == targetKey {
                envValue = String(envText[vRange])
                break
            }
        }

        guard let value = envValue, !value.isEmpty else { return "main" }
        let cliRoot = URL(fileURLWithPath: root).appendingPathComponent(cli).standardizedFileURL.path
        let valPath = URL(fileURLWithPath: value).standardizedFileURL.path
        let prefix = cliRoot.hasSuffix("/") ? cliRoot : cliRoot + "/"
        guard valPath.hasPrefix(prefix) else { return "main" }
        let rel = String(valPath.dropFirst(prefix.count))
        guard !rel.isEmpty, !rel.contains("/"), rel != ".." else { return "main" }
        return rel
    }

    public static func nextAccountName(existing: [String]) -> String {
        let used = Set(existing)
        var n = 2
        while used.contains(String(n)) {
            n += 1
        }
        return String(n)
    }

    public static func accountCliArg(_ account: String) -> String {
        if account.isEmpty || account == "main" { return "" }
        if account != "1",
           account.count <= 2,
           account.allSatisfy({ $0.isNumber }) {
            return account
        }
        return "@\(account)"
    }

    public static func accountLaunchCommand(cli: String, account: String = "main") -> String {
        guard ["claude", "codex", "agy"].contains(cli) else { return "" }
        if account != "main" && !isValidAccountName(account) { return "" }
        let arg = accountCliArg(account)
        let unset = cli == "claude"
            ? "unset CLAUDECODE CLAUDE_CODE_CHILD_SESSION CLAUDE_CODE_SESSION_ID CLAUDE_CODE_SESSION_ATTENDED CLAUDE_CODE_ENTRYPOINT; "
            : ""
        let extra = cli == "codex" ? " -c \"mcp_servers.link.env.LINK_PANE=\\\"$TMUX_PANE\\\"\"" : ""
        let argPart = arg.isEmpty ? "" : " \(arg)"
        return "zsh -ic '\(unset)LINK_CLI=\(cli) \(cli)\(argPart)\(extra)'"
    }

    // MARK: - Room Parsing

    public static func parseRoomJSON(_ data: Data, transcriptText: String? = nil) -> RoomInfo? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = json["id"] as? String else {
            return nil
        }

        let topic = (json["topic"] as? String) ?? ""
        let mode = (json["mode"] as? String) ?? ""
        let status = (json["status"] as? String) ?? ""
        let turn = intValue(json["turn"]) ?? 0
        let turns = intValue(json["turns"]) ?? 0
        let speaking = (json["speaking"] as? String) ?? ""
        let decision = (json["decision"] as? String) ?? ""
        let summary = (json["summary"] as? String) ?? ""
        let planPath = (json["planPath"] as? String) ?? (json["plan"] as? String) ?? ""

        var members: [String] = []
        if let rawMembers = json["members"] as? [Any] {
            for item in rawMembers {
                if let s = item as? String {
                    members.append(s)
                } else if let dict = item as? [String: Any],
                          let name = dict["name"] as? String {
                    members.append(name)
                }
            }
        }

        var messages: [RoomMessage] = []
        if let rawMsgs = json["messages"] as? [[String: Any]] {
            for (idx, m) in rawMsgs.enumerated() {
                let who = (m["who"] as? String) ?? "?"
                let text = (m["text"] as? String) ?? ""
                let msgId = (m["id"] as? String) ?? "\(idx)-\(who)"
                if !text.isEmpty {
                    messages.append(RoomMessage(id: msgId, who: who, text: text))
                }
            }
        } else if let transcriptText, !transcriptText.isEmpty {
            messages = parseRoomTranscript(transcriptText)
        }

        return RoomInfo(
            id: id,
            topic: topic,
            mode: mode,
            status: status,
            turn: turn,
            turns: turns,
            speaking: speaking,
            members: members,
            decision: decision,
            summary: summary,
            planPath: planPath,
            messages: messages
        )
    }

    private static func parseRoomTranscript(_ text: String) -> [RoomMessage] {
        var messages: [RoomMessage] = []
        for (idx, rawLine) in text.components(separatedBy: .newlines).enumerated() {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            if let colonRange = line.range(of: ":") {
                let rawWho = String(line[..<colonRange.lowerBound])
                    .replacingOccurrences(of: "**", with: "")
                    .trimmingCharacters(in: .whitespaces)
                let body = String(line[colonRange.upperBound...])
                    .trimmingCharacters(in: .whitespaces)
                if !rawWho.isEmpty, !body.isEmpty, rawWho.count <= 32 {
                    messages.append(RoomMessage(id: "tr-\(idx)", who: rawWho, text: body))
                }
            }
        }
        return messages
    }

    // MARK: - Formatting

    public static func formatAgo(_ date: Date, now: Date = Date()) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 60 { return "\(seconds)s" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        return "\(seconds / 3600)h"
    }

    /// Time left until a limit resets, two units: "2d 5h", "3h 20m", "20m". "" when unknown.
    public static func formatResetIn(_ resetsAt: String?, now: Date = Date()) -> String {
        guard let resetsAt, !resetsAt.isEmpty, let target = parseDate(resetsAt) else { return "" }
        let mins = Int(target.timeIntervalSince(now) / 60)
        if mins <= 0 { return "now" }
        let d = mins / 1440, h = (mins % 1440) / 60, m = mins % 60
        if d > 0 { return h > 0 ? "\(d)d \(h)h" : "\(d)d" }
        if h > 0 { return m > 0 ? "\(h)h \(m)m" : "\(h)h" }
        return "\(m)m"
    }

    public static func formatShortReset(_ resetsAt: String?, now: Date = Date()) -> String {
        guard let resetsAt, !resetsAt.isEmpty,
              let target = parseDate(resetsAt) else {
            return ""
        }
        let diff = target.timeIntervalSince(now)
        if diff <= 0 { return "now" }
        let totalMinutes = Int(diff / 60)
        let hours = Int(diff / 3600)
        if hours >= 24 {
            let days = max(1, Int((diff / 86400).rounded()))
            return "\(days)d"
        }
        if hours > 0 {
            return "\(hours)h"
        }
        return "\(totalMinutes)m"
    }

    // MARK: - Worker Pane Chat

    public static func stripANSI(_ text: String) -> String {
        let osc = text.replacingOccurrences(of: #"\x1B\][^\x07\x1B]*(?:\x07|\x1B\\)"#, with: "", options: .regularExpression)
        return osc.replacingOccurrences(of: #"\x1B\[[0-9;?]*[ -/]*[@-~]"#, with: "", options: .regularExpression)
    }

    public static func parsePaneChat(_ rawPaneText: String) -> [WorkerChatMessage] {
        let clean = stripANSI(rawPaneText)
        let lines = clean.components(separatedBy: .newlines)

        var messages: [WorkerChatMessage] = []
        var assistantBuf: [String] = []

        func flushAssistant() {
            let trimmed = assistantBuf
                .drop(while: { $0.trimmingCharacters(in: .whitespaces).isEmpty })
                .reversed()
                .drop(while: { $0.trimmingCharacters(in: .whitespaces).isEmpty })
                .reversed()
            let joined = trimmed.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                messages.append(WorkerChatMessage(id: "a-\(messages.count)", isUser: false, text: joined))
            }
            assistantBuf.removeAll()
        }

        let boxChars = CharacterSet(charactersIn: "─━═│┃┌┐└┘├┤┬┴┼╭╮╰╯ ")
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .newlines)
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Skip pure box-drawing divider lines and CLI status footers
            if !trimmed.isEmpty && trimmed.unicodeScalars.allSatisfy({ boxChars.contains($0) }) {
                continue
            }
            if trimmed.contains("? for shortcuts")
                || trimmed.contains("Press up to edit")
                || trimmed.contains("bypass permissions")
                || trimmed.hasPrefix("← for agents")
                || trimmed.hasPrefix("└ Tip:") {
                continue
            }

            if trimmed == "❯" || trimmed == "›" || trimmed == ">" {
                continue
            }
            var promptText: String? = nil
            for prefix in ["❯ ", "› ", "> "] {
                if trimmed.hasPrefix(prefix) {
                    let rest = String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                    if !rest.isEmpty { promptText = rest }
                    break
                }
            }
            if let prompt = promptText {
                flushAssistant()
                messages.append(WorkerChatMessage(id: "u-\(messages.count)", isUser: true, text: prompt))
            } else {
                assistantBuf.append(line)
            }
        }
        flushAssistant()
        if messages.count > 30 {
            return Array(messages.suffix(30))
        }
        return messages
    }

    // MARK: - Standalone Office Worker CLI Output Parsers

    public static func parseAgyJson(_ raw: String) -> (sessionId: String?, reply: String)? {
        for line in raw.components(separatedBy: .newlines).reversed() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let sid = json["conversation_id"] as? String
            let reply = (json["response"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if sid != nil || !reply.isEmpty {
                return (sid, reply)
            }
        }
        return nil
    }

    public static func parseCodexJsonl(_ raw: String) -> (sessionId: String?, reply: String)? {
        var sid: String? = nil
        var parts: [String] = []
        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let type = json["type"] as? String
            if type == "thread.started", let tid = json["thread_id"] as? String {
                sid = tid
            } else if type == "item.completed",
                      let item = json["item"] as? [String: Any],
                      (item["type"] as? String) == "agent_message",
                      let text = item["text"] as? String {
                let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { parts.append(t) }
            }
        }
        let reply = parts.joined(separator: "\n\n")
        if sid == nil && reply.isEmpty { return nil }
        return (sid, reply)
    }

    public static func parseClaudeJson(_ raw: String) -> (sessionId: String?, reply: String)? {
        for line in raw.components(separatedBy: .newlines).reversed() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let sid = json["session_id"] as? String
            let reply = (json["result"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if sid != nil || !reply.isEmpty {
                return (sid, reply)
            }
        }
        return nil
    }

    // MARK: - Account Email Helpers

    public static func decodeJwtEmail(_ jwt: String) -> String? {
        let parts = jwt.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var b64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem > 0 { b64 += String(repeating: "=", count: 4 - rem) }
        guard let data = Data(base64Encoded: b64),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        if let email = json["email"] as? String, !email.isEmpty { return email }
        if let profile = json["https://api.openai.com/profile"] as? [String: Any],
           let email = profile["email"] as? String, !email.isEmpty {
            return email
        }
        return nil
    }

    /// Email from a saved agy login ("go-keyring-base64:<base64 JSON>" or plain JSON). Returns only
    /// `id_token_email`; nothing else of the blob is kept.
    public static func agyEmailFromKeychainBlob(_ blob: String) -> String? {
        var s = blob.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        var data = Data(s.utf8)
        if s.hasPrefix("go-keyring-base64:") {
            s = String(s.dropFirst("go-keyring-base64:".count))
            while s.count % 4 != 0 { s += "=" }
            guard let d = Data(base64Encoded: s) else { return nil }
            data = d
        }
        struct Blob: Decodable { let id_token_email: String? }
        guard let email = (try? JSONDecoder().decode(Blob.self, from: data))?.id_token_email?
            .trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty else { return nil }
        return email
    }

    public static func readAccountEmail(cli: String, account: String, accountsRoot: URL, homeDir: URL) -> String? {
        if cli == "claude" {
            let fileURL = account == "main"
                ? homeDir.appendingPathComponent(".claude.json")
                : accountsRoot.appendingPathComponent("claude").appendingPathComponent(account).appendingPathComponent(".claude.json")
            guard let data = try? Data(contentsOf: fileURL),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let oauth = json["oauthAccount"] as? [String: Any],
                  let email = oauth["emailAddress"] as? String, !email.isEmpty else {
                return nil
            }
            return email
        }
        if cli == "codex" {
            let fileURL = account == "main"
                ? homeDir.appendingPathComponent(".codex/auth.json")
                : accountsRoot.appendingPathComponent("codex").appendingPathComponent(account).appendingPathComponent("auth.json")
            guard let data = try? Data(contentsOf: fileURL),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tokens = json["tokens"] as? [String: Any] else {
                return nil
            }
            if let idTok = tokens["id_token"] as? String, let email = decodeJwtEmail(idTok) { return email }
            if let accTok = tokens["access_token"] as? String, let email = decodeJwtEmail(accTok) { return email }
        }
        if cli == "agy" {
            let activeRaw = (try? String(contentsOf: accountsRoot.appendingPathComponent("agy/current"), encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let active = (activeRaw?.isEmpty == false) ? activeRaw! : "main"
            guard account == active else { return nil }

            struct OAuthEmail: Decodable { let id_token_email: String? }
            let tokenURL = homeDir.appendingPathComponent(".gemini/antigravity-cli/antigravity-oauth-token")
            if let data = try? Data(contentsOf: tokenURL),
               let decoded = try? JSONDecoder().decode(OAuthEmail.self, from: data),
               let email = decoded.id_token_email?.trimmingCharacters(in: .whitespacesAndNewlines),
               !email.isEmpty {
                return email
            }

            let logURL = homeDir.appendingPathComponent(".gemini/antigravity-cli/cli.log")
            if let logText = try? String(contentsOf: logURL, encoding: .utf8) {
                let marker = "authenticated successfully as "
                for line in logText.components(separatedBy: .newlines).reversed() {
                    guard let range = line.range(of: marker, options: .caseInsensitive) else { continue }
                    let tail = line[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
                    let email = tail.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == ";" }).first.map(String.init) ?? ""
                    if email.contains("@") {
                        return email
                    }
                }
            }
        }
        return nil
    }

    // MARK: - Private Helpers

    private static func numberValue(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let s = any as? String { return Double(s) }
        return nil
    }

    private static func intValue(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let d = any as? Double { return Int(d) }
        if let s = any as? String { return Int(s) }
        return nil
    }

    private static func stringOrEpoch(_ any: Any?) -> String? {
        if let s = any as? String { return s }
        if let d = any as? Double { return String(d) }
        if let i = any as? Int { return String(i) }
        return nil
    }

    private static func parseDate(_ raw: String) -> Date? {
        if let num = Double(raw) {
            let seconds = num > 1e12 ? num / 1000.0 : num
            return Date(timeIntervalSince1970: seconds)
        }
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = isoFrac.date(from: raw) { return d }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: raw)
    }

    // MARK: - Worker names

    private static let claudeNames = ["Ember","Sage","Poppy","Juno","Willow","Maple","Clover","Olive","Hazel","Indigo","Saffron","Wren","Luna","Fern","Marlo","Pearl","Ivy","Coral","Daisy","Rosie","Amber","Basil","Tansy","Briar"]
    private static let codexNames = ["Byte","Bolt","Pixel","Rivet","Cache","Qubit","Vector","Kernel","Socket","Daemon","Cipher","Logic","Patch","Query","Stack","Token","Shell","Binary","Syntax","Macro","Node","Proxy","Gizmo","Widget"]
    private static let agyNames = ["Nova","Orbit","Comet","Vega","Astra","Lyra","Orion","Sirius","Atlas","Cosmo","Luna","Pulsar","Quasar","Zenith","Nebula","Rigel","Altair","Gemini","Titan","Callisto","Draco","Eclipse","Aurora","Stella"]
    private static let mixedNames = ["Ember","Byte","Nova","Sage","Bolt","Orbit","Poppy","Pixel","Comet","Juno","Rivet","Vega","Willow","Cache","Astra","Maple","Qubit","Lyra","Clover","Vector","Orion","Hazel","Kernel","Atlas"]

    public static func suggestWorkerName(cli: String, existing: [String], seed: Int = 0) -> String {
        let pool: [String]
        switch cli.lowercased() {
        case "claude": pool = claudeNames
        case "codex": pool = codexNames
        case "agy": pool = agyNames
        default: pool = mixedNames
        }
        let used = Set(existing.map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
        let n = pool.count
        let start = ((seed % n) + n) % n
        for k in 0..<n {
            let name = pool[(start + k) % n]
            if !used.contains(name.lowercased()) { return name }
        }
        let base = pool[start]
        var num = 2
        while used.contains("\(base) \(num)".lowercased()) { num += 1 }
        return "\(base) \(num)"
    }

    // MARK: - Boss office

    public static func bossPlanPrompt(
        goal: String,
        folder: String,
        team: [OfficeWorker],
        maxWorkers: Int? = nil,
        usage: [UsageAccount] = []
    ) -> String {
        let roster = team.isEmpty
            ? "(no team yet - new workers will be hired)"
            : team.map { "- \($0.name) (\($0.role), \($0.department), \($0.cli))" }.joined(separator: "\n")
        let limitLine = maxWorkers.map { "Team limit: at most \($0) workers.\n" } ?? ""
        let usageLines: String
        if usage.isEmpty {
            usageLines = "- (unavailable)"
        } else {
            usageLines = usage.map { acc in
                let parts = acc.limits.map { "\($0.name) \(Int($0.pct.rounded()))%" }
                let summary = parts.isEmpty ? "ok" : parts.joined(separator: ", ")
                return "\(acc.cli)/\(acc.account): \(summary)"
            }.joined(separator: "\n")
        }
        return """
        You are the boss of a small AI office. Break the goal below into 1 to 6 concrete tasks for your team.
        Goal: \(goal)
        Project folder: \(folder)
        \(limitLine)Current team:
        \(roster)
        Usage now:
        \(usageLines)
        Do not give tasks to a cli whose limits are above 90% (or full); prefer the cli with most headroom; codex only for small tasks.

        Reply with ONLY JSON, no other text, exactly in this shape:
        {"brief":"<one-paragraph plan>","tasks":[{"title":"<short title>","detail":"<what to do>","dept":"ENG|DESIGN|QA|OPS|RESEARCH","cli":"claude|codex|agy"}]}
        """
    }

    /// Extracts the first balanced {...} object from text (fenced or raw).
    private static func firstJSONObject(_ text: String) -> Data? {
        let chars = Array(text)
        guard let start = chars.firstIndex(of: "{") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var i = start
        while i < chars.count {
            let ch = chars[i]
            if inString {
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inString = false }
            } else if ch == "\"" {
                inString = true
            } else if ch == "{" {
                depth += 1
            } else if ch == "}" {
                depth -= 1
                if depth == 0 {
                    return String(chars[start...i]).data(using: .utf8)
                }
            }
            i += 1
        }
        return nil
    }

    public static func parseBossPlan(_ reply: String) -> (brief: String, tasks: [BossTask])? {
        guard let data = firstJSONObject(reply),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawTasks = obj["tasks"] as? [[String: Any]] else { return nil }
        let brief = (obj["brief"] as? String) ?? ""
        var tasks: [BossTask] = []
        for raw in rawTasks {
            let title = ((raw["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if title.isEmpty { continue }
            let cliRaw = ((raw["cli"] as? String) ?? "").trimmingCharacters(in: .whitespaces).lowercased()
            let cli = ["claude", "codex", "agy"].contains(cliRaw) ? cliRaw : ""
            let deptRaw = ((raw["dept"] as? String) ?? "").trimmingCharacters(in: .whitespaces).uppercased()
            tasks.append(BossTask(
                id: "t\(tasks.count + 1)",
                title: title,
                detail: (raw["detail"] as? String) ?? "",
                dept: deptRaw.isEmpty ? "ENG" : deptRaw,
                cli: cli
            ))
            if tasks.count == 6 { break }
        }
        guard !tasks.isEmpty else { return nil }
        return (brief, tasks)
    }

    public static func bossReviewPrompt(project: BossProject) -> String {
        let items = project.tasks.map { t in
            "[id: \(t.id)] \(t.title)\nTask: \(t.detail)\nResult: \(t.result)"
        }.joined(separator: "\n\n")
        return """
        You are the boss reviewing your team's work.
        Goal: \(project.goal)
        Plan: \(project.brief)

        \(items)

        Judge each task. Reply with ONLY JSON, no other text, exactly in this shape:
        {"reviews":[{"id":"<task id>","ok":true,"note":"<short feedback>"}],"report":"<final report for the goal>"}
        """
    }

    public static func parseBossReview(_ reply: String) -> (reviews: [(id: String, ok: Bool, note: String)], report: String)? {
        guard let data = firstJSONObject(reply),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = obj["reviews"] as? [[String: Any]] else { return nil }
        var reviews: [(id: String, ok: Bool, note: String)] = []
        for r in raw {
            guard let id = r["id"] as? String else { continue }
            let ok = (r["ok"] as? Bool) ?? ((r["ok"] as? String)?.lowercased() == "true")
            reviews.append((id, ok, (r["note"] as? String) ?? ""))
        }
        return (reviews, (obj["report"] as? String) ?? "")
    }

    // MARK: - Worker system prompt

    public static func workerSystemPrompt(
        worker: OfficeWorker,
        roomName: String,
        folder: String,
        teammates: [OfficeWorker],
        bossName: String?,
        hireLimit: Int = 0,
        hiredByBossCount: Int = 0
    ) -> String {
        let deptRaw = worker.department.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let deptCode = (worker.isBoss && deptRaw.isEmpty) ? "BOSS" : (deptRaw.isEmpty ? "ENG" : deptRaw)
        let isBoss = worker.isBoss || deptCode == "BOSS"
        let deptLabel = isBoss ? "Management" : OfficeDepartments.label(deptCode)
        let cleanRoom = roomName.trimmingCharacters(in: .whitespacesAndNewlines)
        let room = cleanRoom.isEmpty ? "Studio" : cleanRoom
        let cleanFolder = folder.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedFolder = cleanFolder.isEmpty ? worker.workingDir : cleanFolder

        let duties: String
        if isBoss {
            duties = "plan, delegate, and review"
        } else {
            switch deptCode {
            case "ENG": duties = "write and fix code"
            case "DESIGN": duties = "UI, visuals, and copy"
            case "QA": duties = "test and review, and report bugs with repro"
            case "OPS": duties = "build, run commands, and deploy only when told"
            case "RESEARCH": duties = "read, compare, and summarise with sources"
            default: duties = "support \(deptLabel) tasks"
            }
        }

        let cleanBoss = bossName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let reportTo: String
        if isBoss {
            reportTo = "the user"
        } else if !cleanBoss.isEmpty {
            reportTo = "\(cleanBoss) and the user"
        } else {
            reportTo = "the user"
        }
        let helpTarget = (isBoss || cleanBoss.isEmpty) ? "the user" : "\(cleanBoss) or the user"
        let insideAppRule = "You run inside the LinkOffice app. Your team is only the people listed here. Never use link_peers, link_tell, link_assign or other sessions outside the app; if you need help, say so to \(helpTarget)."

        let peers = Array(teammates.filter { $0.id != worker.id }.prefix(8))
        let clampedLimit = max(0, min(8, hireLimit))
        let leftToHire = max(0, clampedLimit - max(0, hiredByBossCount))
        let hireSentence: String
        if clampedLimit == 0 {
            hireSentence = "Need more hands? You cannot hire; ask the user."
        } else {
            hireSentence = "Need more hands? Call link_hire (you may hire \(leftToHire) more; limit \(clampedLimit), set by the user)."
        }

        func buildBase(withPeers kept: [OfficeWorker], folderPath: String) -> String {
            let entries = kept.map { "\($0.name) – \($0.role) – \($0.department)" }
            let teamText = entries.isEmpty ? "none" : entries.joined(separator: "; ")
            var lines = [
                "You are \(worker.name), \(worker.role) in the \(deptLabel) department of the LinkOffice office, studio \(room).",
                "Your job: \(duties).",
                "Working folder: \(folderPath)",
                "Teammates: \(teamText)",
                "Report to: \(reportTo).",
                insideAppRule,
                "Rules: stay in the folder, keep answers short, say what you verified."
            ]
            if isBoss {
                let names = kept.map(\.name)
                let namesText = names.isEmpty ? "none" : names.joined(separator: ", ")
                lines.append("Load the ai-link-boss skill. Call link_usage before assigning.")
                lines.append("Only work with your floor's team (studio \(room)): \(namesText). Never assign to or message other link sessions (host, codex-*, agy-*, claude-* windows not in your team).")
                lines.append(hireSentence)
            }
            return lines.joined(separator: "\n")
        }

        let officeLine = "First call the link tool link_office to see your studio, team, tasks and files."
        let baseLimit = 899 - officeLine.count - 1

        var currentPeers = peers
        var currentFolder = resolvedFolder
        var base = buildBase(withPeers: currentPeers, folderPath: currentFolder)
        while base.count > baseLimit && !currentPeers.isEmpty {
            currentPeers.removeLast()
            base = buildBase(withPeers: currentPeers, folderPath: currentFolder)
        }
        if base.count > baseLimit {
            let overflow = base.count - (baseLimit - 4)
            if currentFolder.count > overflow + 8 {
                currentFolder = "..." + String(currentFolder.suffix(currentFolder.count - overflow - 3))
                base = buildBase(withPeers: currentPeers, folderPath: currentFolder)
            }
            if base.count > baseLimit {
                base = String(base.prefix(baseLimit))
            }
        }

        let extra = worker.jobPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if extra.isEmpty {
            return base + "\n" + officeLine
        }
        return base + "\nExtra instructions: \(extra)\n" + officeLine
    }
}
