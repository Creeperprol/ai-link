import SwiftUI
import XCTest
@testable import AILinkMacCore

final class CoreTests: XCTestCase {
    override func setUp() {
        super.setUp()
        LinkMonitor.opensLoginWindows = false   // never open real Terminal windows from tests
    }

    func testModelsAndIdentifiable() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let member = CrewMember(
            id: "%1",
            pane: "%1",
            whereLoc: "main:0",
            name: "claude-1",
            cli: "claude",
            model: "Opus 5.5",
            state: .working,
            since: now
        )
        XCTAssertEqual(member.id, "%1")
        XCTAssertEqual(member.state, .working)

        let limit = AccountLimit(group: "gem", name: "wk", pct: 42, resetsAt: "2026-12-23T12:00:00Z", off: nil)
        XCTAssertEqual(limit.id, "gem:wk")

        let account = UsageAccount(cli: "agy", account: "main", inTmux: true, isActiveAgy: true, limits: [limit])
        XCTAssertEqual(account.id, "agy:main")
        XCTAssertTrue(account.isActiveAgy)
        XCTAssertEqual(MacVitals.empty.cpuFrac, 0)
        XCTAssertFalse(RelayStatus.empty.configured)
    }

    func testIsAICommand() {
        XCTAssertTrue(Parsers.isAICommand("claude"))
        XCTAssertTrue(Parsers.isAICommand("codex"))
        XCTAssertTrue(Parsers.isAICommand("agy-real"))
        XCTAssertTrue(Parsers.isAICommand("2.1.45"))
        XCTAssertFalse(Parsers.isAICommand("zsh"))
        XCTAssertFalse(Parsers.isAICommand("node"))
    }

    func testPaneStateTransitions() {
        let idle1 = Parsers.paneState(text: "line 1\nline 2\n", prevHash: nil)
        XCTAssertEqual(idle1.state, .idle)

        let idle2 = Parsers.paneState(text: "line 1\nline 2\n", prevHash: idle1.hash)
        XCTAssertEqual(idle2.state, .idle)

        let working = Parsers.paneState(text: "line 1\nline 2\nline 3\n", prevHash: idle1.hash)
        XCTAssertEqual(working.state, .working)

        let waiting = Parsers.paneState(text: "running\nDo you want to allow this command?\n[y/N]\n", prevHash: working.hash)
        XCTAssertEqual(waiting.state, .waiting)

        // Old approval text >7 lines above bottom should not trigger waiting
        let oldApproval = (["Allow command?"] + (1...8).map { "output \($0)" }).joined(separator: "\n")
        let notWaiting = Parsers.paneState(text: oldApproval, prevHash: nil)
        XCTAssertEqual(notWaiting.state, .idle)
    }

    func testVitalsParsers() {
        let batt = Parsers.parseBattery("Now drawing from 'AC Power'\n -InternalBattery-0 (id=1)\t87%; charging; 0:45 remaining")
        XCTAssertEqual(batt?.pct, 87)
        XCTAssertEqual(batt?.state, "charging")

        let df = Parsers.parseDf("Filesystem 1024-blocks Used Available Capacity\n/dev/disk3s5 104857600 52428800 52428800 50% /System/Volumes/Data")
        XCTAssertNotNil(df)
        XCTAssertEqual(df?.freeGB ?? 0, 50.0, accuracy: 0.01)
        XCTAssertEqual(df?.usedFrac ?? 0, 0.5, accuracy: 0.01)

        let vm = Parsers.parseVmStat(
            "Mach Virtual Memory Statistics: (page size of 16384 bytes)\nPages active: 1000.\nPages wired down: 500.\nPages occupied by compressor: 500.\n",
            totalBytes: 2000 * 16384 * 2
        )
        XCTAssertEqual(vm, 0.5, accuracy: 0.001)

        let up = Parsers.parseUptimeLoad("22:55  up 3 days, 4:12, 5 users, load averages: 2.34 1.98 1.76")
        XCTAssertEqual(up.loadAvg, 2.34, accuracy: 0.001)
        XCTAssertTrue(up.uptime.contains("3 days"))
    }

    func testCodexAndAgyUsageParsers() {
        let codexLine = #"{"type":"event","payload":{"rate_limits":{"plan_type":"pro","primary":{"used_percent":25,"window_minutes":300,"resets_at":1800000000},"secondary":{"used_percent":60,"window_minutes":10080,"resets_at":1800500000}}}}"#
        let codex = Parsers.parseCodexLimits(codexLine)
        XCTAssertEqual(codex?.plan, "pro")
        XCTAssertEqual(codex?.limits.count, 2)
        XCTAssertEqual(codex?.limits[0].name, "5h")
        XCTAssertEqual(codex?.limits[0].pct, 25)
        XCTAssertEqual(codex?.limits[1].name, "wk")
        XCTAssertEqual(codex?.limits[1].pct, 60)

        let agyJSON = #"{"command":{"data":{"groups":[{"name":"Gemini 4","buckets":[{"window":"weekly","remaining_fraction":0.7,"reset_time":"2026-12-23T00:00:00Z"},{"window":"5h","disabled":true}]},{"name":"Claude / GPT","buckets":[{"window":"weekly","remaining_fraction":0.2,"reset_time":"2026-12-23T00:00:00Z"}]}]}}}"#
        let agy = Parsers.parseAgyUsage(agyJSON)
        XCTAssertEqual(agy?.count, 3)
        XCTAssertEqual(agy?[0].group, "gem")
        XCTAssertEqual(agy?[0].name, "wk")
        XCTAssertEqual(agy?[0].pct, 30)
        XCTAssertEqual(agy?[1].off, true)
        XCTAssertEqual(agy?[2].group, "c+g")
        XCTAssertEqual(agy?[2].pct, 80)
    }

    func testAccountHelpers() {
        XCTAssertTrue(Parsers.isValidAccountName("work-2"))
        XCTAssertFalse(Parsers.isValidAccountName("bad name!"))
        XCTAssertEqual(Parsers.nextAccountName(existing: ["main", "2", "3"]), "4")

        let acct = Parsers.accountFromEnv(
            cli: "claude",
            envText: "PATH=/usr/bin CLAUDE_CONFIG_DIR=/Users/test/.ai-accounts/claude/work-2 /usr/local/bin/claude",
            root: "/Users/test/.ai-accounts"
        )
        XCTAssertEqual(acct, "work-2")

        let dump = """
        keychain: "/Users/test/Library/Keychains/login.keychain-db"
            "acct"<blob>="work"
            "svce"<blob>="ai-account.agy"
        keychain: "/Users/test/Library/Keychains/login.keychain-db"
            "acct"<blob>="other"
            "svce"<blob>="unrelated"
        keychain: "/Users/test/Library/Keychains/login.keychain-db"
            "acct"<blob>="3"
            "svce"<blob>="ai-account.agy-unified"
        """
        XCTAssertEqual(Parsers.parseAgyKeychain(dump), ["3", "work"])

        let cmd = Parsers.accountLaunchCommand(cli: "claude", account: "2")
        XCTAssertTrue(cmd.contains("LINK_CLI=claude claude 2"))
    }

    func testRoomAndFormatting() {
        let json = #"{"id":"r1","mode":"discuss","topic":"Test","members":[{"name":"agy-1"},{"name":"codex-2"}],"turn":2,"turns":4,"status":"active","speaking":"agy-1","plan":"/tmp/plan.md"}"#
        let room = Parsers.parseRoomJSON(Data(json.utf8), transcriptText: "**agy-1**: Hello world")
        XCTAssertEqual(room?.id, "r1")
        XCTAssertEqual(room?.members, ["agy-1", "codex-2"])
        XCTAssertEqual(room?.planPath, "/tmp/plan.md")
        XCTAssertEqual(room?.messages.first?.who, "agy-1")
        XCTAssertEqual(room?.messages.first?.text, "Hello world")

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(Parsers.formatAgo(now.addingTimeInterval(-45), now: now), "45s")
        XCTAssertEqual(Parsers.formatAgo(now.addingTimeInterval(-180), now: now), "3m")
        XCTAssertEqual(Parsers.formatAgo(now.addingTimeInterval(-7200), now: now), "2h")

        let reset2h = String(now.addingTimeInterval(7200).timeIntervalSince1970)
        XCTAssertEqual(Parsers.formatShortReset(reset2h, now: now), "2h")
        let reset20m = String(now.addingTimeInterval(1200).timeIntervalSince1970)
        XCTAssertEqual(Parsers.formatShortReset(reset20m, now: now), "20m")
        XCTAssertEqual(Parsers.formatResetIn(reset20m, now: now), "20m")
        XCTAssertEqual(Parsers.formatResetIn(ISO8601DateFormatter().string(from: now.addingTimeInterval(2*86400 + 5*3600 + 90)), now: now), "2d 5h")
        XCTAssertEqual(Parsers.formatResetIn(ISO8601DateFormatter().string(from: now.addingTimeInterval(3*3600 + 20*60 + 30)), now: now), "3h 20m")
    }

    func testPaneChatParsing() {
        let raw = """
        \u{001B}[32m❯ fix the button\u{001B}[0m
        ────────────────────────────────────
        ● Working on it...
        Updated PixelTheme.swift
        › also run tests
        All 7 tests passed.
        ? for shortcuts
        """
        let msgs = Parsers.parsePaneChat(raw)
        XCTAssertEqual(msgs.count, 4)
        XCTAssertEqual(msgs[0].isUser, true)
        XCTAssertEqual(msgs[0].text, "fix the button")
        XCTAssertEqual(msgs[1].isUser, false)
        XCTAssertTrue(msgs[1].text.contains("Updated PixelTheme.swift"))
        XCTAssertEqual(msgs[2].isUser, true)
        XCTAssertEqual(msgs[2].text, "also run tests")
        XCTAssertEqual(msgs[3].isUser, false)
        XCTAssertEqual(msgs[3].text, "All 7 tests passed.")
    }

    func testStandaloneWorkerOutputParsers() {
        let agyRaw = #"{"conversation_id":"conv-123","status":"SUCCESS","response":"Hello boss!"}"#
        let agy = Parsers.parseAgyJson(agyRaw)
        XCTAssertEqual(agy?.sessionId, "conv-123")
        XCTAssertEqual(agy?.reply, "Hello boss!")

        let codexRaw = """
        {"type":"thread.started","thread_id":"th-456"}
        {"type":"turn.started"}
        {"type":"item.completed","item":{"id":"item_0","type":"agent_message","text":"Codex done"}}
        """
        let codex = Parsers.parseCodexJsonl(codexRaw)
        XCTAssertEqual(codex?.sessionId, "th-456")
        XCTAssertEqual(codex?.reply, "Codex done")

        let claudeRaw = #"{"type":"result","session_id":"cl-789","result":"Claude ready"}"#
        let claude = Parsers.parseClaudeJson(claudeRaw)
        XCTAssertEqual(claude?.sessionId, "cl-789")
        XCTAssertEqual(claude?.reply, "Claude ready")
    }

    func testAccountEmailExtraction() throws {
        let payload = Data(#"{"email":"bot@example.com"}"#.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        XCTAssertEqual(Parsers.decodeJwtEmail("hdr.\(payload).sig"), "bot@example.com")

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ailink-email-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try Data(#"{"oauthAccount":{"emailAddress":"claude@example.com"}}"#.utf8)
            .write(to: tmp.appendingPathComponent(".claude.json"))
        let found = Parsers.readAccountEmail(cli: "claude", account: "main", accountsRoot: tmp.appendingPathComponent("accts"), homeDir: tmp)
        XCTAssertEqual(found, "claude@example.com")
    }

    func testOfficeRoomCodableRoundTrip() throws {
        let room = OfficeRoom(id: "room-1", name: "Studio A", folder: "/tmp/proj", colorIndex: 2)
        let data = try JSONEncoder().encode(room)
        let decoded = try JSONDecoder().decode(OfficeRoom.self, from: data)
        XCTAssertEqual(decoded, room)
        XCTAssertEqual(decoded.name, "Studio A")
        XCTAssertEqual(decoded.folder, "/tmp/proj")
        XCTAssertEqual(decoded.colorIndex, 2)
    }

    func testOfficeWorkerDecodesWithoutRoomId() throws {
        let legacyJSON = """
        {
          "id": "w-1",
          "name": "Nova",
          "role": "Staff Engineer",
          "department": "ENG",
          "cli": "agy",
          "workingDir": "/Users/test",
          "state": "idle",
          "messages": [],
          "deskIndex": 0
        }
        """
        let worker = try JSONDecoder().decode(OfficeWorker.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(worker.id, "w-1")
        XCTAssertEqual(worker.name, "Nova")
        XCTAssertNil(worker.roomId)
    }

    func testMergeRecentFolders() {
        let initial = ["/a", "/b", "/c"]
        let movedToFront = LinkMonitor.mergeRecent(initial, adding: "/b")
        XCTAssertEqual(movedToFront, ["/b", "/a", "/c"])

        let capped = LinkMonitor.mergeRecent(["/1", "/2", "/3", "/4", "/5", "/6", "/7", "/8"], adding: "/9", cap: 8)
        XCTAssertEqual(capped.count, 8)
        XCTAssertEqual(capped.first, "/9")
        XCTAssertEqual(capped.last, "/7")
        XCTAssertFalse(capped.contains("/8"))

        let ignoredEmpty = LinkMonitor.mergeRecent(["/a", "/a", "/b"], adding: "   ")
        XCTAssertEqual(ignoredEmpty, ["/a", "/b"])
    }

    @MainActor
    func testLinkMonitorRoomsAndWorkers() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ailink-rooms-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let monitor = LinkMonitor(linkHome: tmp, accountsRoot: tmp.appendingPathComponent("accts"))
        XCTAssertEqual(monitor.officeRooms.count, 1)
        XCTAssertEqual(monitor.officeRooms.first?.name, "Studio A")

        let firstRoomId = monitor.officeRooms[0].id
        // Legacy workers with nil roomId belong to the first room
        XCTAssertEqual(monitor.workers(inRoom: firstRoomId).count, monitor.officeWorkers.count)

        let r2 = monitor.addOfficeRoom(name: "Studio B", folder: tmp.path)
        let r3 = monitor.addOfficeRoom(name: "Studio C", folder: tmp.path)
        let r4 = monitor.addOfficeRoom(name: "Studio D", folder: tmp.path)
        XCTAssertEqual(monitor.officeRooms.count, 3)
        XCTAssertEqual(r4.id, r3.id)

        monitor.hireOfficeWorker(name: "Ada", cli: "claude", workingDir: tmp.path, roomId: r2.id)
        XCTAssertEqual(monitor.workers(inRoom: r2.id).map(\.name), ["Ada"])
        XCTAssertTrue(monitor.recentFolders.contains(tmp.path))

        monitor.removeOfficeRoom(r2.id)
        XCTAssertEqual(monitor.officeRooms.count, 2)
        XCTAssertTrue(monitor.workers(inRoom: firstRoomId).contains(where: { $0.name == "Ada" }))

        monitor.removeOfficeRoom(r3.id)
        XCTAssertEqual(monitor.officeRooms.count, 1)
        monitor.removeOfficeRoom(firstRoomId)
        XCTAssertEqual(monitor.officeRooms.count, 1)
        XCTAssertNotNil(monitor.flashMessage)
    }

    func testOfficeWorkerDecodesWithoutAccount() throws {
        let legacyJSON = """
        {
          "id": "w-2",
          "name": "Byte",
          "cli": "codex",
          "workingDir": "/Users/test"
        }
        """
        let worker = try JSONDecoder().decode(OfficeWorker.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(worker.id, "w-2")
        XCTAssertEqual(worker.account, "main")
    }

    func testAccountEnvironmentMapping() {
        let root = URL(fileURLWithPath: "/tmp/ai-accounts-test")

        let claudeMain = LinkMonitor.accountEnvironment(cli: "claude", account: "main", accountsRoot: root)
        XCTAssertTrue(claudeMain.env.isEmpty)
        XCTAssertNil(claudeMain.unsupportedError)

        let claudeWork = LinkMonitor.accountEnvironment(cli: "claude", account: "work-2", accountsRoot: root)
        XCTAssertEqual(claudeWork.env["CLAUDE_CONFIG_DIR"], "/tmp/ai-accounts-test/claude/work-2")
        XCTAssertNil(claudeWork.unsupportedError)

        let codexWork = LinkMonitor.accountEnvironment(cli: "codex", account: "2", accountsRoot: root)
        XCTAssertEqual(codexWork.env["CODEX_HOME"], "/tmp/ai-accounts-test/codex/2")
        XCTAssertNil(codexWork.unsupportedError)

        // No agy-home.sh under this fake root: refused with a reason, never run on the wrong login.
        let agyAlt = LinkMonitor.accountEnvironment(cli: "agy", account: "2", accountsRoot: root)
        XCTAssertTrue(agyAlt.env.isEmpty)
        XCTAssertNotNil(agyAlt.unsupportedError)
    }

    @MainActor
    func testCreateAccountAndAllWorkersSorting() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ailink-acct-\(UUID().uuidString)")
        let accts = tmp.appendingPathComponent("accts")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let monitor = LinkMonitor(linkHome: tmp, accountsRoot: accts)
        XCTAssertNil(monitor.createAccount(cli: "claude", name: "work-2"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: accts.appendingPathComponent("claude/work-2").path))
        XCTAssertNotNil(monitor.createAccount(cli: "claude", name: "work-2"))
        XCTAssertNotNil(monitor.createAccount(cli: "claude", name: "bad name!"))
        XCTAssertNil(monitor.createAccount(cli: "agy", name: "agy-test-99"))
        XCTAssertTrue(monitor.accounts.contains(where: { $0.cli == "agy" && $0.account == "agy-test-99" }))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("agy-accounts.json").path))

        monitor.officeWorkers = [
            OfficeWorker(name: "Zed", cli: "claude", workingDir: tmp.path, state: .idle),
            OfficeWorker(name: "Ava", cli: "codex", workingDir: tmp.path, state: .waiting, account: "2"),
            OfficeWorker(name: "Ben", cli: "agy", workingDir: tmp.path, state: .working),
        ]
        XCTAssertEqual(monitor.allWorkers.map(\.name), ["Ava", "Ben", "Zed"])
        XCTAssertEqual(monitor.allWorkers.first?.account, "2")
    }

    @MainActor
    func testAccountDisplayNamesAndRenameValidation() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ailink-rename-\(UUID().uuidString)")
        let accts = tmp.appendingPathComponent("accts")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let monitor = LinkMonitor(linkHome: tmp, accountsRoot: accts)
        XCTAssertNil(monitor.createAccount(cli: "claude", name: "work"))
        XCTAssertNil(monitor.createAccount(cli: "claude", name: "side"))
        XCTAssertEqual(monitor.accounts.first(where: { $0.id == "claude:work" })?.displayName, "work")

        // Rename with Thai + emoji persists to account-names.json
        XCTAssertNil(monitor.renameAccount(cli: "claude", account: "work", to: " งานหลัก 🚀 "))
        XCTAssertEqual(monitor.accounts.first(where: { $0.id == "claude:work" })?.displayName, "งานหลัก 🚀")

        let reloaded = LinkMonitor(linkHome: tmp, accountsRoot: accts)
        _ = reloaded.renameAccount(cli: "claude", account: "side", to: "Side Pro")
        XCTAssertEqual(reloaded.accounts.first(where: { $0.id == "claude:work" })?.displayName, "งานหลัก 🚀")
        XCTAssertEqual(reloaded.accounts.first(where: { $0.id == "claude:side" })?.displayName, "Side Pro")

        // 25 chars rejected
        let tooLong = String(repeating: "a", count: 25)
        XCTAssertNotNil(reloaded.renameAccount(cli: "claude", account: "work", to: tooLong))

        // Duplicate per CLI rejected (case-insensitive)
        XCTAssertNotNil(reloaded.renameAccount(cli: "claude", account: "work", to: "side pro"))

        // Empty resets to real account name
        XCTAssertNil(reloaded.renameAccount(cli: "claude", account: "work", to: "   "))
        XCTAssertEqual(reloaded.accounts.first(where: { $0.id == "claude:work" })?.displayName, "work")
    }

    func testAgyAccountEmailParsing() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ailink-agy-email-\(UUID().uuidString)")
        let accts = tmp.appendingPathComponent("accts")
        let agyDir = accts.appendingPathComponent("agy")
        let geminiDir = tmp.appendingPathComponent(".gemini/antigravity-cli")
        try FileManager.default.createDirectory(at: agyDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: geminiDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        // Without agy/current, active is "main"; token JSON wins
        let tokFile = geminiDir.appendingPathComponent("antigravity-oauth-token")
        try Data(#"{"id_token_email":"main-agy@example.com","access_token":"secret-ignore"}"#.utf8).write(to: tokFile)
        XCTAssertEqual(Parsers.readAccountEmail(cli: "agy", account: "main", accountsRoot: accts, homeDir: tmp), "main-agy@example.com")
        XCTAssertNil(Parsers.readAccountEmail(cli: "agy", account: "2", accountsRoot: accts, homeDir: tmp))

        // Switch active to "2" and fall back to cli.log (last match wins)
        try Data("2\n".utf8).write(to: agyDir.appendingPathComponent("current"))
        try? FileManager.default.removeItem(at: tokFile)
        let logFile = geminiDir.appendingPathComponent("cli.log")
        let logText = """
        2026-12-16 authenticated successfully as first@example.com
        2026-12-17 other log line
        2026-12-17 authenticated successfully as second-agy@example.com
        """
        try Data(logText.utf8).write(to: logFile)
        XCTAssertEqual(Parsers.readAccountEmail(cli: "agy", account: "2", accountsRoot: accts, homeDir: tmp), "second-agy@example.com")
        XCTAssertNil(Parsers.readAccountEmail(cli: "agy", account: "main", accountsRoot: accts, homeDir: tmp))
    }

    func testAccountLimitAcceptsNumericResetsAt() throws {
        let json = #"[{"name":"mo","pct":43,"resetsAt":1799506143},{"name":"5h","pct":20,"resetsAt":"2026-12-17T04:10:00.000Z"},{"name":"wk","pct":5,"resetsAt":1799506143000}]"#
        let limits = try JSONDecoder().decode([AccountLimit].self, from: Data(json.utf8))
        XCTAssertEqual(limits.count, 3)
        XCTAssertEqual(limits[1].resetsAt, "2026-12-17T04:10:00.000Z")
        XCTAssertEqual(limits[0].resetsAt, limits[2].resetsAt) // seconds and ms give the same date
        XCTAssertNotNil(limits[0].resetsAt)
    }

    func testAgyEmailFromKeychainBlob() {
        let json = #"{"token":{"access_token":"x"},"auth_method":"consumer","id_token_email":"a@b.com","writer_id":"w"}"#
        let b64 = Data(json.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")
        XCTAssertEqual(Parsers.agyEmailFromKeychainBlob("go-keyring-base64:" + b64), "a@b.com")
        XCTAssertEqual(Parsers.agyEmailFromKeychainBlob(json), "a@b.com")
        XCTAssertNil(Parsers.agyEmailFromKeychainBlob(""))
        XCTAssertNil(Parsers.agyEmailFromKeychainBlob("go-keyring-base64:!!!"))
    }

    func testRemovedAccountsAndUsageCacheDrop() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rm-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertTrue(LinkMonitor.loadRemovedAccounts(linkHome: dir).isEmpty)
        LinkMonitor.saveRemovedAccounts(["claude:2"], linkHome: dir)
        XCTAssertEqual(LinkMonitor.loadRemovedAccounts(linkHome: dir), ["claude:2"])
        let cache = #"[{"cli":"claude","account":"main","limits":[]},{"cli":"claude","account":"2","limits":[]},{"cli":"codex","account":"main","limits":[{"name":"mo","pct":43,"resetsAt":1799506143}]}]"#
        try Data(cache.utf8).write(to: dir.appendingPathComponent("usage-accounts.json"))
        LinkMonitor.dropFromUsageCache(key: "claude:2", linkHome: dir)
        let left = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("usage-accounts.json"))) as! [[String: Any]]
        XCTAssertEqual(left.map { "\($0["cli"]!):\($0["account"]!)" }, ["claude:main", "codex:main"])
        XCTAssertEqual((left[1]["limits"] as? [[String: Any]])?.first?["resetsAt"] as? Int, 1799506143)
    }

    func testLoginShellCommand() {
        XCTAssertEqual(LinkMonitor.loginShellCommand(cli: "claude", account: "main"), "claude")
        XCTAssertEqual(LinkMonitor.loginShellCommand(cli: "claude", account: "2"), "claude 2")
        XCTAssertEqual(LinkMonitor.loginShellCommand(cli: "codex", account: "work"), "codex @work login")
        XCTAssertEqual(LinkMonitor.loginShellCommand(cli: "agy", account: "3"), "agy 3")
        XCTAssertNil(LinkMonitor.loginShellCommand(cli: "agy", account: "bad name; rm"))
        XCTAssertNil(LinkMonitor.loginShellCommand(cli: "bash", account: "2"))
    }

    func testAutoDisplayName() {
        XCTAssertEqual(
            LinkMonitor.autoDisplayName(account: "main", email: "peemaipro26@gmail.com", nickname: "Work"),
            "Work"
        )
        XCTAssertEqual(
            LinkMonitor.autoDisplayName(account: "main", email: "peemaipro26@gmail.com", nickname: nil),
            "main"
        )
        XCTAssertEqual(
            LinkMonitor.autoDisplayName(account: "main", email: "peemaipro26@gmail.com", nickname: "   "),
            "main"
        )
        XCTAssertEqual(
            LinkMonitor.autoDisplayName(account: "2", email: nil, nickname: nil),
            "2"
        )
    }

    func testSuggestWorkerName() {
        let first = Parsers.suggestWorkerName(cli: "agy", existing: [])
        XCTAssertEqual(first, "Nova")
        XCTAssertEqual(Parsers.suggestWorkerName(cli: "agy", existing: ["nova"]), "Orbit")
        XCTAssertNotEqual(Parsers.suggestWorkerName(cli: "codex", existing: [], seed: 0),
                          Parsers.suggestWorkerName(cli: "codex", existing: [], seed: 3))
        XCTAssertEqual(Parsers.suggestWorkerName(cli: "codex", existing: [], seed: 0),
                       Parsers.suggestWorkerName(cli: "codex", existing: [], seed: 0))
        var used: [String] = []
        for _ in 0..<24 {
            let n = Parsers.suggestWorkerName(cli: "claude", existing: used)
            XCTAssertFalse(used.map { $0.lowercased() }.contains(n.lowercased()))
            used.append(n)
        }
        XCTAssertEqual(Parsers.suggestWorkerName(cli: "claude", existing: used), "Ember 2")
        XCTAssertEqual(Parsers.suggestWorkerName(cli: "claude", existing: used + ["Ember 2"]), "Ember 3")
        XCTAssertEqual(Parsers.suggestWorkerName(cli: "other", existing: []), "Ember")
    }

    // MARK: - Boss office

    func testParseBossPlanFencedAndRaw() {
        let raw = #"{"brief":"B","tasks":[{"title":"A","detail":"d","dept":"qa","cli":"codex"},{"title":"B","detail":"","dept":"ENG","cli":"weird"}]}"#
        let p1 = Parsers.parseBossPlan(raw)
        XCTAssertEqual(p1?.brief, "B")
        XCTAssertEqual(p1?.tasks.count, 2)
        XCTAssertEqual(p1?.tasks[0].cli, "codex")
        XCTAssertEqual(p1?.tasks[0].dept, "QA")
        XCTAssertEqual(p1?.tasks[1].cli, "")
        let fenced = "Sure!\n```json\n" + raw + "\n```\nbye"
        XCTAssertEqual(Parsers.parseBossPlan(fenced)?.tasks.count, 2)
        let many = "{\"brief\":\"x\",\"tasks\":[" + (1...9).map { "{\"title\":\"T\($0)\"}" }.joined(separator: ",") + "]}"
        XCTAssertEqual(Parsers.parseBossPlan(many)?.tasks.count, 6)
        XCTAssertNil(Parsers.parseBossPlan("no json here"))
    }

    func testParseBossReview() {
        let r = Parsers.parseBossReview("```json\n{\"reviews\":[{\"id\":\"t1\",\"ok\":true,\"note\":\"good\"},{\"id\":\"t2\",\"ok\":false,\"note\":\"bad\"}],\"report\":\"all\"}\n```")
        XCTAssertEqual(r?.reviews.count, 2)
        XCTAssertEqual(r?.reviews[0].ok, true)
        XCTAssertEqual(r?.reviews[1].ok, false)
        XCTAssertEqual(r?.reviews[1].note, "bad")
        XCTAssertEqual(r?.report, "all")
        XCTAssertNil(Parsers.parseBossReview("nope"))
    }

    func testOldWorkersJsonDecodesWithoutIsBoss() throws {
        let json = #"[{"id":"a","name":"Nova","cli":"agy","workingDir":"/tmp"}]"#
        let ws = try JSONDecoder().decode([OfficeWorker].self, from: Data(json.utf8))
        XCTAssertEqual(ws.count, 1)
        XCTAssertFalse(ws[0].isBoss)
    }

    @MainActor
    private func bossFixture() -> (LinkMonitor, URL) {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("boss-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let m = LinkMonitor(linkHome: tmp, accountsRoot: tmp.appendingPathComponent("accts"))
        m.hireBoss(name: "Chief", cli: "claude", account: "main", roomId: nil)
        return (m, tmp)
    }

    @MainActor
    private func waitBoss(_ m: LinkMonitor, _ pid: String) async {
        for _ in 0..<400 {
            if let p = m.bossProjects.first(where: { $0.id == pid }), p.status == .done || p.status == .failed { return }
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
    }

    @MainActor
    func testStartBossProjectWritesRequestAndRunsOfficeStart() throws {
        let (m, tmp) = bossFixture()
        let picked = m.officeWorkers.first { !$0.isBoss }!
        var ran: [[String]] = []
        m.officeProcessRunner = { _, args, _ in ran.append(args) }
        m.startBossProject(
            goal: "ship it",
            team: BossTeamOptions(maxWorkers: 2, workerIds: [picked.id], allowHire: false, maxParallel: 1)
        )
        XCTAssertEqual(m.bossProjects.count, 1)
        let pid = m.bossProjects[0].id
        XCTAssertEqual(ran, [["start", pid]])
        let reqURL = tmp.appendingPathComponent("office/requests/\(pid).json")
        let data = try Data(contentsOf: reqURL)
        let obj = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(obj["pid"] as? String, pid)
        XCTAssertEqual(obj["goal"] as? String, "ship it")
        let boss = try XCTUnwrap(obj["boss"] as? [String: Any])
        XCTAssertEqual(boss["name"] as? String, "Chief")
        let workers = try XCTUnwrap(obj["workers"] as? [[String: Any]])
        XCTAssertEqual(workers.count, 1)
        XCTAssertEqual(workers[0]["name"] as? String, picked.name)
    }

    @MainActor
    func testCancelBossProjectRunsOfficeStop() {
        let (m, _) = bossFixture()
        var ran: [[String]] = []
        m.officeProcessRunner = { _, args, _ in ran.append(args) }
        m.startBossProject(goal: "ship it")
        let pid = m.bossProjects[0].id
        m.cancelBossProject(pid)
        XCTAssertEqual(ran, [["start", pid], ["stop", pid]])
        XCTAssertEqual(m.bossProjects[0].status, .failed)
        XCTAssertTrue(m.bossProjects[0].log.contains("cancelled"))
    }

    @MainActor
    func testRefreshReadsOfficeProjectsNewestFirstCap20() throws {
        let (m, tmp) = bossFixture()
        let dir = tmp.appendingPathComponent("office/projects")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for i in 1...22 {
            let ts = String(format: "2026-12-17T00:%02d:00Z", i)
            let json = """
            {"id":"p\(i)","goal":"g\(i)","bossId":"b1","status":"working","brief":"b","tasks":[],"log":[],"report":"","tmux":{"session":"office","window":"boss-p\(i)"},"panes":[{"pane":"%\(i)","name":"boss-Chief","cli":"claude","role":"Boss","dept":"BOSS","isBoss":true}],"createdAt":"\(ts)","updatedAt":1765929600000}
            """
            try Data(json.utf8).write(to: dir.appendingPathComponent("p\(i).json"))
        }
        m.refreshNow()
        XCTAssertEqual(m.bossProjects.count, 20)
        XCTAssertEqual(m.bossProjects.first?.id, "p22")
        XCTAssertEqual(m.bossProjects.first?.tmux?.window, "boss-p22")
        XCTAssertEqual(m.bossProjects.first?.panes.first?.pane, "%22")
    }

    @MainActor
    func testBossPanePreviewReturnsTail15Lines() throws {
        let (m, tmp) = bossFixture()
        let dir = tmp.appendingPathComponent("office/projects")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let json = #"{"id":"p1","goal":"g1","bossId":"b1","status":"working","panes":[{"pane":"%9","name":"boss-Chief","cli":"claude","role":"Boss","dept":"BOSS","isBoss":true}]}"#
        try Data(json.utf8).write(to: dir.appendingPathComponent("p1.json"))
        m.refreshNow()
        m.paneCaptureRunner = { _ in (1...20).map { "line \($0)" }.joined(separator: "\n") }
        let previews = m.bossPanePreview("p1")
        XCTAssertEqual(previews.count, 1)
        XCTAssertEqual(previews[0].name, "boss-Chief")
        let lines = previews[0].text.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 15)
        XCTAssertEqual(lines.first, "line 6")
        XCTAssertEqual(lines.last, "line 20")
    }

    @MainActor
    func testBossInboxConsumed() throws {
        let (m, tmp) = bossFixture()
        var ran: [[String]] = []
        m.officeProcessRunner = { _, args, _ in ran.append(args) }
        let inbox = tmp.appendingPathComponent("boss-inbox")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let f = inbox.appendingPathComponent("1.json")
        try Data(#"{"goal":"from phone"}"#.utf8).write(to: f)
        m.refreshNow()
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.path))
        XCTAssertEqual(m.bossProjects.first?.goal, "from phone")
        let pid = try XCTUnwrap(m.bossProjects.first?.id)
        XCTAssertEqual(ran, [["start", pid]])
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("office/requests/\(pid).json").path))
    }

    @MainActor
    func testBossInboxWithoutBossCreatesNoProject() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("boss-\(UUID().uuidString)")
        let m = LinkMonitor(linkHome: tmp, accountsRoot: tmp.appendingPathComponent("accts"))
        m.startBossProject(goal: "x")
        XCTAssertTrue(m.bossProjects.isEmpty)
        XCTAssertEqual(m.flashMessage, "Hire a boss first (Boss Office → HIRE BOSS)")
    }

    @MainActor
    func testSetWorkerDepartmentAndMakeBoss() {
        let (m, _) = bossFixture()
        let w = m.officeWorkers.first { !$0.isBoss }!
        m.setWorkerDepartment(w.id, department: "design")
        var after = m.officeWorkers.first { $0.id == w.id }!
        XCTAssertEqual(after.department, "DESIGN")
        XCTAssertEqual(after.deskIndex, 0)
        let w2 = m.officeWorkers.first { !$0.isBoss && $0.id != w.id }!
        m.setWorkerDepartment(w2.id, department: "DESIGN")
        XCTAssertEqual(m.officeWorkers.first { $0.id == w2.id }!.deskIndex, 1)
        XCTAssertEqual(OfficeDepartments.label("QA"), "QA / Testing")
        XCTAssertEqual(OfficeDepartments.colorIndex("OPS"), 3)
        m.makeBoss(w.id, true)
        after = m.officeWorkers.first { $0.id == w.id }!
        XCTAssertTrue(after.isBoss)
        XCTAssertEqual(after.department, "BOSS")
        XCTAssertEqual(after.role, "Boss")
        m.makeBoss(w.id, false)
        after = m.officeWorkers.first { $0.id == w.id }!
        XCTAssertFalse(after.isBoss)
        XCTAssertEqual(after.department, "ENG")
        XCTAssertEqual(after.role, "Engineer")
    }

    @MainActor
    func testStudioInboxAddsRoom() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("studio-\(UUID().uuidString)")
        let m = LinkMonitor(linkHome: tmp, accountsRoot: tmp.appendingPathComponent("accts"))
        let before = m.officeRooms.count
        let inbox = tmp.appendingPathComponent("studio-inbox")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let f1 = inbox.appendingPathComponent("1.json")
        let f2 = inbox.appendingPathComponent("2.json")
        try Data(#"{"action":"add","name":"Phone Lab","folder":"/tmp/x"}"#.utf8).write(to: f1)
        try Data(#"{"action":"nope","name":"Skip"}"#.utf8).write(to: f2)
        m.refreshNow()
        XCTAssertFalse(FileManager.default.fileExists(atPath: f1.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: f2.path))
        XCTAssertEqual(m.officeRooms.count, before + 1)
        XCTAssertEqual(m.officeRooms.last?.name, "Phone Lab")
        XCTAssertEqual(m.officeRooms.last?.folder, "/tmp/x")
    }

    func testOldWorkersJsonDecodesWithoutJobPrompt() throws {
        let json = #"[{"id":"w1","name":"Nova","role":"Staff Engineer","cli":"agy","workingDir":"/tmp/app"}]"#
        let decoded = try JSONDecoder().decode([OfficeWorker].self, from: Data(json.utf8))
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded[0].jobPrompt, "")
    }

    @MainActor
    func testWorkerSystemPromptContentsLengthAndSetJobPrompt() {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("jobp-\(UUID().uuidString)")
        let m = LinkMonitor(linkHome: tmp, accountsRoot: tmp.appendingPathComponent("accts"))

        let worker = OfficeWorker(
            id: "w-qa",
            name: "Quinn",
            role: "QA Lead",
            department: "QA",
            cli: "claude",
            workingDir: "/Users/dev/project-alpha",
            jobPrompt: "Always check edge cases."
        )
        let teammates = (1...10).map { i in
            OfficeWorker(id: "t\(i)", name: "Mate\(i)", role: "Engineer", department: "ENG", cli: "codex", workingDir: "/Users/dev/project-alpha")
        }
        let withExtra = Parsers.workerSystemPrompt(
            worker: worker,
            roomName: "Studio A",
            folder: "/Users/dev/project-alpha",
            teammates: teammates,
            bossName: "Chief"
        )
        XCTAssertTrue(withExtra.contains("Quinn"))
        XCTAssertTrue(withExtra.contains("QA Lead"))
        XCTAssertTrue(withExtra.contains("test and review"))
        XCTAssertTrue(withExtra.contains("/Users/dev/project-alpha"))
        XCTAssertTrue(withExtra.contains("Mate1"))
        XCTAssertTrue(withExtra.contains("Mate8"))
        XCTAssertFalse(withExtra.contains("Mate9"))
        XCTAssertTrue(withExtra.contains("Chief"))
        XCTAssertTrue(withExtra.contains("Always check edge cases."))
        XCTAssertTrue(withExtra.hasSuffix("First call the link tool link_office to see your studio, team, tasks and files."))

        var withoutExtraWorker = worker
        withoutExtraWorker.jobPrompt = ""
        let longFolder = "/Users/developer/workspaces/" + String(repeating: "very-long-segment/", count: 25)
        let withoutExtra = Parsers.workerSystemPrompt(
            worker: withoutExtraWorker,
            roomName: "Studio A",
            folder: longFolder,
            teammates: teammates,
            bossName: "Chief"
        )
        XCTAssertLessThan(withoutExtra.count, 900)
        XCTAssertTrue(withoutExtra.hasSuffix("First call the link tool link_office to see your studio, team, tasks and files."))

        let builtEnv = LinkMonitor.standaloneWorkerEnvironment(
            cli: "claude",
            account: "main",
            accountsRoot: tmp.appendingPathComponent("accts"),
            workerId: "w-qa",
            workerName: "Quinn"
        )
        XCTAssertEqual(builtEnv.env["AI_LINK_WORKER_ID"], "w-qa")
        XCTAssertEqual(builtEnv.env["LINK_NAME"], "Quinn")

        let target = m.officeWorkers[0]
        m.setJobPrompt(target.id, "  Focus on unit tests.  ")
        XCTAssertEqual(m.officeWorkers.first(where: { $0.id == target.id })?.jobPrompt, "Focus on unit tests.")
    }

    func testStandaloneWorkerArgumentsSystemPrompt() {
        let sys = "You are Nova."
        let claudeFirst = LinkMonitor.standaloneWorkerArguments(
            cli: "claude", prompt: "hi", workingDir: "/tmp", sessionId: nil, systemPrompt: sys
        )
        XCTAssertTrue(claudeFirst.contains("--append-system-prompt"))
        XCTAssertTrue(claudeFirst.contains(sys))

        let claudeResume = LinkMonitor.standaloneWorkerArguments(
            cli: "claude", prompt: "next", workingDir: "/tmp", sessionId: "sess-1", systemPrompt: sys
        )
        XCTAssertTrue(claudeResume.contains("--append-system-prompt"))
        XCTAssertTrue(claudeResume.contains("--resume"))

        let codexFirst = LinkMonitor.standaloneWorkerArguments(
            cli: "codex", prompt: "hi", workingDir: "/tmp", sessionId: nil, systemPrompt: sys
        )
        XCTAssertTrue(codexFirst.last?.hasPrefix("[YOUR JOB]\nYou are Nova.\n[/YOUR JOB]\n\nhi") == true)

        let codexResume = LinkMonitor.standaloneWorkerArguments(
            cli: "codex", prompt: "next", workingDir: "/tmp", sessionId: "sess-2", systemPrompt: sys
        )
        XCTAssertEqual(codexResume.last, "next")
        XCTAssertFalse(codexResume.joined(separator: " ").contains("[YOUR JOB]"))

        let agyFirst = LinkMonitor.standaloneWorkerArguments(
            cli: "agy", prompt: "hi", workingDir: "/tmp", sessionId: nil, systemPrompt: sys
        )
        XCTAssertTrue(agyFirst.contains("[YOUR JOB]\nYou are Nova.\n[/YOUR JOB]\n\nhi"))

        let agyResume = LinkMonitor.standaloneWorkerArguments(
            cli: "agy", prompt: "next", workingDir: "/tmp", sessionId: "sess-3", systemPrompt: sys
        )
        XCTAssertTrue(agyResume.contains("next"))
        XCTAssertFalse(agyResume.joined(separator: " ").contains("[YOUR JOB]"))
    }

    // MARK: - Boss team limits

    func testOldBossProjectsJsonDecodesWithoutTeam() throws {
        let json = #"[{"id":"p1","goal":"g","bossId":"b1","status":"done","brief":"b","tasks":[],"log":[],"report":"r","createdAt":"2026-12-17T00:00:00Z","updatedAt":"2026-12-17T00:00:00Z"}]"#
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let list = try dec.decode([BossProject].self, from: Data(json.utf8))
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list[0].team, BossTeamOptions())
    }

    // MARK: - Meeting Setup & Presentation Mode

    @MainActor
    func testMeetingSetupSeatsClampAndRoundTrip() {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ai-link-setup-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let m1 = LinkMonitor(linkHome: tmp, accountsRoot: tmp.appendingPathComponent("accts"))
        XCTAssertEqual(m1.meetingSetup, MeetingSetup(mode: "meeting", seats: 4, presentStyle: "slides"))

        m1.setMeetingSeats(0)
        XCTAssertEqual(m1.meetingSetup.seats, 2)
        m1.setMeetingSeats(15)
        XCTAssertEqual(m1.meetingSetup.seats, 8)
        m1.setMeetingSeats(6)
        m1.setMeetingMode("present")
        m1.setPresentStyle("talk")

        let m2 = LinkMonitor(linkHome: tmp, accountsRoot: tmp.appendingPathComponent("accts"))
        XCTAssertEqual(m2.meetingSetup, MeetingSetup(mode: "present", seats: 6, presentStyle: "talk"))

        let clampedLow = MeetingSetup(seats: 1)
        let clampedHigh = MeetingSetup(seats: 99)
        XCTAssertEqual(clampedLow.seats, 2)
        XCTAssertEqual(clampedHigh.seats, 8)
    }

    @MainActor
    func testPresentationSlidesParsing() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ai-link-slides-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let raw = """
        # Intro
        - Goal A
        - Goal B
        ---
        # Architecture
        - Fast core
          ---  
        # Wrap Up
        - Ship it
        """
        let parsed = LinkMonitor.parseSlides(raw)
        XCTAssertEqual(parsed.count, 3)
        XCTAssertTrue(parsed[0].hasPrefix("# Intro"))
        XCTAssertTrue(parsed[1].hasPrefix("# Architecture"))
        XCTAssertTrue(parsed[2].hasPrefix("# Wrap Up"))

        let m = LinkMonitor(linkHome: tmp, accountsRoot: tmp.appendingPathComponent("accts"))
        XCTAssertEqual(m.presentationSlides(), [])

        let roomDir = tmp.appendingPathComponent("rooms/app-123")
        try FileManager.default.createDirectory(at: roomDir, withIntermediateDirectories: true)
        try raw.write(to: roomDir.appendingPathComponent("slides.md"), atomically: true, encoding: .utf8)
        m.room = RoomInfo(id: "app-123", topic: "Demo", mode: "present", status: "talking")
        XCTAssertEqual(m.presentationSlides().count, 3)
        XCTAssertEqual(m.presentationSlides()[1], "# Architecture\n- Fast core")
    }

    // MARK: - Per-Studio Departments

    @MainActor
    func testOfficeRoomDecodesOldJsonWithoutDepartments() throws {
        let json = #"[{"id":"r1","name":"Studio A","folder":"/tmp/a","colorIndex":1}]"#
        let rooms = try JSONDecoder().decode([OfficeRoom].self, from: Data(json.utf8))
        XCTAssertEqual(rooms.count, 1)
        XCTAssertNil(rooms[0].departments)
        XCTAssertEqual(OfficeDepartments.label("data lab"), "Data Lab")
    }

    @MainActor
    func testPerStudioDepartmentsAddRemoveMoveLimitAndWorkerReassign() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ai-link-depts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)

        // Seed old-format office-rooms.json without departments and a single worker in ENG
        let seedJson = #"[{"id":"room-a","name":"Studio A","folder":"/tmp","colorIndex":0}]"#
        try seedJson.write(to: tmp.appendingPathComponent("office-rooms.json"), atomically: true, encoding: .utf8)
        let workerSeed = try JSONEncoder().encode([OfficeWorker(name: "Base", department: "ENG", cli: "claude", workingDir: "/tmp", roomId: "room-a")])
        try workerSeed.write(to: tmp.appendingPathComponent("office-workers.json"), options: .atomic)

        let m = LinkMonitor(linkHome: tmp, accountsRoot: tmp.appendingPathComponent("accts"))
        XCTAssertEqual(m.roomDepartments("room-a"), ["ENG"])

        // Validation: empty, >12 chars, duplicate
        XCTAssertFalse(m.addDepartment("   ", toRoom: "room-a"))
        XCTAssertFalse(m.addDepartment("THIRTEENCHARS", toRoom: "room-a"))
        XCTAssertFalse(m.addDepartment("eng", toRoom: "room-a"))

        // Add up to limit 5
        XCTAssertTrue(m.addDepartment("  design ", toRoom: "room-a"))
        XCTAssertTrue(m.addDepartment("qa", toRoom: "room-a"))
        XCTAssertTrue(m.addDepartment("data", toRoom: "room-a"))
        XCTAssertTrue(m.addDepartment("ops", toRoom: "room-a"))
        XCTAssertEqual(m.roomDepartments("room-a"), ["ENG", "DESIGN", "QA", "DATA", "OPS"])
        // Limit 5 enforced
        XCTAssertFalse(m.addDepartment("RESEARCH", toRoom: "room-a"))

        // Reorder
        m.moveDepartment("DATA", inRoom: "room-a", by: -2)
        XCTAssertEqual(m.roomDepartments("room-a"), ["ENG", "DATA", "DESIGN", "QA", "OPS"])

        // Hire a worker in DATA, then remove DATA -> worker moves to first remaining ("ENG")
        m.hireOfficeWorker(name: "Ada", cli: "claude", workingDir: "/tmp", department: "DATA", roomId: "room-a")
        XCTAssertEqual(m.workers(inRoom: "room-a").first(where: { $0.name == "Ada" })?.department, "DATA")
        XCTAssertTrue(m.removeDepartment("DATA", fromRoom: "room-a"))
        XCTAssertEqual(m.roomDepartments("room-a"), ["ENG", "DESIGN", "QA", "OPS"])
        XCTAssertEqual(m.workers(inRoom: "room-a").first(where: { $0.name == "Ada" })?.department, "ENG")

        // Remove down to 1, then refuse removing the last
        XCTAssertTrue(m.removeDepartment("DESIGN", fromRoom: "room-a"))
        XCTAssertTrue(m.removeDepartment("QA", fromRoom: "room-a"))
        XCTAssertTrue(m.removeDepartment("OPS", fromRoom: "room-a"))
        XCTAssertEqual(m.roomDepartments("room-a"), ["ENG"])
        XCTAssertFalse(m.removeDepartment("ENG", fromRoom: "room-a"))
        XCTAssertEqual(m.roomDepartments("room-a"), ["ENG"])

        // Persistence round-trip
        XCTAssertTrue(m.addDepartment("MOBILE", toRoom: "room-a"))
        let reloaded = LinkMonitor(linkHome: tmp, accountsRoot: tmp.appendingPathComponent("accts"))
        XCTAssertEqual(reloaded.roomDepartments("room-a"), ["ENG", "MOBILE"])
    }

    @MainActor
    func testPollStudioInboxHandlesAllActions() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ai-link-studio-inbox-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let inbox = tmp.appendingPathComponent("studio-inbox")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)

        let seedJson = """
        [
          {"id":"r1","name":"Studio A","folder":"/tmp/a","colorIndex":0,"departments":["ENG","DESIGN"]},
          {"id":"r2","name":"Studio B","folder":"/tmp/b","colorIndex":1,"departments":["ENG"]}
        ]
        """
        try seedJson.write(to: tmp.appendingPathComponent("office-rooms.json"), atomically: true, encoding: .utf8)

        let m = LinkMonitor(linkHome: tmp, accountsRoot: tmp.appendingPathComponent("accts"))

        let commands: [(String, [String: Any])] = [
            ("01-rename.json", ["action": "rename", "id": "r1", "name": "Alpha Lab"]),
            ("02-folder.json", ["action": "folder", "id": "r1", "folder": "/tmp/alpha"]),
            ("03-deptAdd.json", ["action": "deptAdd", "id": "r1", "dept": "qa"]),
            ("04-deptMove.json", ["action": "deptMove", "id": "r1", "dept": "QA", "delta": -1]),
            ("05-deptRemove.json", ["action": "deptRemove", "id": "r1", "dept": "DESIGN"]),
            ("06-add.json", ["action": "add", "name": "Gamma", "folder": "/tmp/gamma"]),
            ("07-delete.json", ["action": "delete", "id": "r2"]),
        ]
        for (file, payload) in commands {
            let data = try JSONSerialization.data(withJSONObject: payload)
            try data.write(to: inbox.appendingPathComponent(file))
        }

        m.pollStudioInbox()

        XCTAssertFalse(m.officeRooms.contains(where: { $0.id == "r2" }))
        let r1 = try XCTUnwrap(m.officeRooms.first(where: { $0.id == "r1" }))
        XCTAssertEqual(r1.name, "Alpha Lab")
        XCTAssertEqual(r1.folder, "/tmp/alpha")
        XCTAssertEqual(m.roomDepartments("r1"), ["ENG", "QA"])
        XCTAssertTrue(m.officeRooms.contains(where: { $0.name == "Gamma" && $0.folder == "/tmp/gamma" }))

        let remaining = try FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil)
        XCTAssertTrue(remaining.isEmpty)
    }

    func testDecodeTeamListJSONIntoTeamPanes() throws {
        let stdout = """
        warning: non-json preamble line
        {"ok":true,"session":"25","window":"25:0","panes":[{"pane":"%118","name":"agy-core","cli":"agy","model":"gemini-4-hydrogen-high","role":"worker"},{"pane":"%119","name":"host","cli":"claude","model":"opus","role":"host"}]}

        """
        let panes = try XCTUnwrap(LinkMonitor.parseTeamList(stdout))
        XCTAssertEqual(panes.count, 2)
        XCTAssertEqual(panes[0], TeamPane(pane: "%118", name: "agy-core", cli: "agy", model: "gemini-4-hydrogen-high", role: "worker"))
        XCTAssertEqual(panes[0].id, "%118")
        XCTAssertEqual(panes[1].name, "host")
        XCTAssertEqual(panes[1].cli, "claude")
        XCTAssertEqual(panes[1].model, "opus")
        XCTAssertEqual(panes[1].role, "host")
    }

    func testDecodeTeamListWithSessionWindowCwdAndTmuxTeamPropagation() throws {
        let stdout = """
        {"ok":true,"session":"25","window":"25:0","sessions":["25","studio-b"],"panes":[{"pane":"%464","name":"host","cli":"agy","model":"","role":"host","session":"25","window":"25:0","cwd":"/Users/peemaimac"},{"pane":"%458","name":"b-core","cli":"agy","model":"gemini-helium-medium","role":"worker","session":"studio-b","window":"studio-b:0","cwd":"/Users/peemaimac/.claude/mods/ai-link"}]}
        """
        let panes = try XCTUnwrap(LinkMonitor.parseTeamList(stdout))
        XCTAssertEqual(panes.count, 2)
        XCTAssertEqual(panes[0].session, "25")
        XCTAssertEqual(panes[0].window, "25:0")
        XCTAssertEqual(panes[0].cwd, "/Users/peemaimac")
        XCTAssertEqual(panes[1].session, "studio-b")
        XCTAssertEqual(panes[1].cwd, "/Users/peemaimac/.claude/mods/ai-link")

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ai-link-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let built = LinkMonitor.buildTmuxTeam(panes: panes, linkHome: tmp, capturePane: { _ in nil })
        XCTAssertEqual(built.members.first(where: { $0.pane == "%464" })?.session, "25")
        XCTAssertEqual(built.members.first(where: { $0.pane == "%458" })?.session, "studio-b")

        let rooms = [
            OfficeRoom(id: "r1", name: "ai -link", folder: "/Users/peemaimac", colorIndex: 0),
            OfficeRoom(id: "r2", name: "Studio B", folder: "/Users/peemaimac/.claude/mods/ai-link", colorIndex: 2),
        ]
        XCTAssertEqual(LinkMonitor.studioRoomId(forCwd: "/Users/peemaimac", rooms: rooms), "r1")
        XCTAssertEqual(LinkMonitor.studioRoomId(forCwd: "/Users/peemaimac/.claude/mods/ai-link", rooms: rooms), "r2")
    }

    func testANSIParserSGRColorsBoldAndReset() {
        let esc = "\u{001B}"
        let sample = "\(esc)[1;31;44mERR\(esc)[0m \(esc)[92mOK\(esc)[38;5;196mHOT\(esc)[38;2;10;20;30mRGB\(esc)[0m\(esc)]0;title\u{0007}!"
        let attr = ANSIParser.attributed(sample)
        XCTAssertEqual(String(attr.characters), "ERR OKHOTRGB!")
        XCTAssertEqual(ANSIParser.strip(sample), "ERR OKHOTRGB!")

        let runs = Array(attr.runs)
        XCTAssertGreaterThanOrEqual(runs.count, 5)

        let errRun = runs[0]
        XCTAssertEqual(String(attr[errRun.range].characters), "ERR")
        XCTAssertEqual(errRun.inlinePresentationIntent?.contains(.stronglyEmphasized), true)
        XCTAssertNotNil(errRun.foregroundColor)
        XCTAssertNotNil(errRun.backgroundColor)

        let spaceRun = runs[1]
        XCTAssertEqual(String(attr[spaceRun.range].characters), " ")
        XCTAssertNil(spaceRun.foregroundColor)
        XCTAssertNil(spaceRun.backgroundColor)
        XCTAssertNil(spaceRun.inlinePresentationIntent)

        let rgbRun = runs[4]
        XCTAssertEqual(String(attr[rgbRun.range].characters), "RGB")
        XCTAssertEqual(rgbRun.foregroundColor, Color(red: 10.0 / 255.0, green: 20.0 / 255.0, blue: 30.0 / 255.0))

        let tailRun = runs[5]
        XCTAssertEqual(String(attr[tailRun.range].characters), "!")
        XCTAssertNil(tailRun.foregroundColor)
    }

    func testDecodeDeskModelsFromJSON() throws {
        let statsOut = """
        debug line
        {"ok":true,"panes":[{"pane":"%118","name":"agy-core","cpu":12.3,"memMB":210,"procs":[{"pid":4242,"etime":"22:33:25","secs":81205,"cpu":4.5,"memMB":88.5,"cmd":"node --test"}]}],"mac":{"load1":2.4,"memFreePct":48.2,"swapUsedMB":128}}
        """
        let stats = try XCTUnwrap(LinkMonitor.parseDeskStats(statsOut))
        XCTAssertEqual(stats.mac, MacLoad(load1: 2.4, memFreePct: 48.2, swapUsedMB: 128))
        XCTAssertEqual(stats.panes.count, 1)
        XCTAssertEqual(stats.panes[0].id, "%118")
        XCTAssertEqual(stats.panes[0].procs.first?.pid, 4242)
        XCTAssertEqual(stats.panes[0].procs.first?.secs, 81205)

        let boardOut = #"{"ok":true,"tasks":[{"id":"te964","worker":"agy-core","status":"open","title":"Mac core Desk","at":1766000000000,"doneAt":null,"result":""}]}"#
        let board = try XCTUnwrap(LinkMonitor.parseDeskBoard(boardOut))
        XCTAssertEqual(board.first?.id, "te964")
        XCTAssertNil(board.first?.doneAt)

        let presetsOut = #"{"ok":true,"presets":[{"name":"default","hostModel":"sonnet","dir":"~","workers":[{"cli":"claude","model":"opus","name":"coder"}]}]}"#
        let presets = try XCTUnwrap(LinkMonitor.parseTeamPresets(presetsOut))
        XCTAssertEqual(presets.first?.id, "default")
        XCTAssertEqual(presets.first?.workers.first, PresetWorker(cli: "claude", model: "opus", name: "coder"))

        let skillsOut = #"{"ok":true,"skills":[{"name":"crucible","description":"Stress test","home":"/tmp/crucible","in":{"claude":true,"codex":false,"agents":true,"agy":true}}]}"#
        let skills = try XCTUnwrap(LinkMonitor.parseSkillsList(skillsOut))
        XCTAssertEqual(skills.first?.id, "crucible")
        XCTAssertEqual(skills.first?.in["codex"], false)

        let rulesOut = #"{"ok":true,"text":"Be concise"}"#
        XCTAssertEqual(LinkMonitor.parseSharedRules(rulesOut), "Be concise")
    }

    func testBossSystemPromptStaysOnFloorAndRespectsLength() {
        let boss = OfficeWorker(
            id: "b1",
            name: "Chief",
            role: "Boss",
            department: "BOSS",
            cli: "claude",
            workingDir: "/Users/dev/project",
            isBoss: true
        )
        let mates = (1...12).map { i in
            OfficeWorker(
                id: "w\(i)",
                name: "Worker\(i)",
                role: "Engineer",
                department: "ENG",
                cli: "claude",
                workingDir: "/Users/dev/project",
                roomId: "r1"
            )
        }
        let longFolder = "/Users/dev/workspaces/" + String(repeating: "very-long-segment/", count: 15)
        let promptLimited = Parsers.workerSystemPrompt(
            worker: boss,
            roomName: "Studio A",
            folder: longFolder,
            teammates: mates,
            bossName: "Chief",
            hireLimit: 3,
            hiredByBossCount: 1
        )
        XCTAssertTrue(promptLimited.contains("Only work with your floor"))
        XCTAssertTrue(promptLimited.contains("link_hire"))
        XCTAssertTrue(promptLimited.contains("you may hire 2 more; limit 3"))
        XCTAssertTrue(promptLimited.contains("Load the ai-link-boss skill. Call link_usage before assigning."))
        XCTAssertLessThanOrEqual(promptLimited.count, 899)

        let promptZero = Parsers.workerSystemPrompt(
            worker: boss,
            roomName: "Studio A",
            folder: "/Users/dev/project",
            teammates: Array(mates.prefix(2)),
            bossName: "Chief",
            hireLimit: 0,
            hiredByBossCount: 0
        )
        XCTAssertTrue(promptZero.contains("Only work with your floor"))
        XCTAssertTrue(promptZero.contains("You cannot hire; ask the user."))
        XCTAssertLessThanOrEqual(promptZero.count, 899)
    }

    @MainActor
    func testHireLimitAndStudioInboxHireActions() throws {
        let oldRoomData = Data(#"{"id":"r1","name":"Studio A","folder":"/tmp/a","colorIndex":0}"#.utf8)
        let decodedRoom = try JSONDecoder().decode(OfficeRoom.self, from: oldRoomData)
        XCTAssertNil(decodedRoom.hireLimit)

        let oldWorkerData = Data(#"{"id":"w0","name":"Pip","cli":"claude","workingDir":"/tmp/a"}"#.utf8)
        let decodedWorker = try JSONDecoder().decode(OfficeWorker.self, from: oldWorkerData)
        XCTAssertNil(decodedWorker.hiredByBoss)

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("hire-\(UUID().uuidString)")
        let inbox = tmp.appendingPathComponent("studio-inbox")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let roomsData = try JSONEncoder().encode([decodedRoom])
        try roomsData.write(to: tmp.appendingPathComponent("office-rooms.json"))
        let boss = OfficeWorker(
            id: "b1", name: "Chief", role: "Boss", department: "BOSS",
            cli: "claude", workingDir: "/tmp/a", roomId: "r1", isBoss: true
        )
        try JSONEncoder().encode([boss]).write(to: tmp.appendingPathComponent("office-workers.json"))

        let m = LinkMonitor(linkHome: tmp, accountsRoot: tmp.appendingPathComponent("accts"))
        XCTAssertEqual(m.hiredCount(roomId: "r1"), 0)

        // Limit defaults to 0 -> hire refused
        let deniedPayload: [String: Any] = [
            "action": "hire", "roomId": "r1", "bossId": "b1",
            "name": "NoHire", "cli": "claude", "department": "QA", "job": "Test things"
        ]
        try JSONSerialization.data(withJSONObject: deniedPayload)
            .write(to: inbox.appendingPathComponent("01-hire-denied.json"))
        m.pollStudioInbox()
        XCTAssertEqual(m.hiredCount(roomId: "r1"), 0)
        XCTAssertFalse(m.officeWorkers.contains(where: { $0.name == "NoHire" }))

        // Set limit = 1 via inbox, then hire 1 (accepted) and a 2nd (refused)
        let setLimitPayload: [String: Any] = ["action": "hireLimit", "id": "r1", "limit": 1]
        let allowedHire: [String: Any] = [
            "action": "hire", "roomId": "r1", "bossId": "b1",
            "name": "Scout", "cli": "codex", "department": "QA", "job": "Verify edge cases"
        ]
        let secondDenied: [String: Any] = [
            "action": "hire", "roomId": "r1", "bossId": "b1",
            "name": "Extra", "cli": "agy", "department": "ENG", "job": "Overflow"
        ]
        try JSONSerialization.data(withJSONObject: setLimitPayload)
            .write(to: inbox.appendingPathComponent("02-limit.json"))
        try JSONSerialization.data(withJSONObject: allowedHire)
            .write(to: inbox.appendingPathComponent("03-hire-ok.json"))
        try JSONSerialization.data(withJSONObject: secondDenied)
            .write(to: inbox.appendingPathComponent("04-hire-over.json"))
        m.pollStudioInbox()

        XCTAssertEqual(m.officeRooms.first(where: { $0.id == "r1" })?.hireLimit, 1)
        XCTAssertEqual(m.hiredCount(roomId: "r1"), 1)
        let hired = try XCTUnwrap(m.officeWorkers.first(where: { $0.name == "Scout" }))
        XCTAssertEqual(hired.hiredByBoss, true)
        XCTAssertEqual(hired.department, "QA")
        XCTAssertEqual(hired.jobPrompt, "Verify edge cases")
        XCTAssertFalse(m.officeWorkers.contains(where: { $0.name == "Extra" }))

        m.setHireLimit(roomId: "r1", limit: 15)
        XCTAssertEqual(m.officeRooms.first(where: { $0.id == "r1" })?.hireLimit, 8)
    }

    @MainActor
    func testStandaloneWorkerModelArgsChoicesAndInsideAppPrompt() throws {
        // Claude, Codex (fresh & resume), Agy model flags + invalid model rejection
        let claudeArgs = LinkMonitor.standaloneWorkerArguments(
            cli: "claude", prompt: "hi", workingDir: "/tmp", sessionId: nil, systemPrompt: "", model: "sonnet"
        )
        XCTAssertEqual(claudeArgs.suffix(2), ["--model", "sonnet"])

        let codexFresh = LinkMonitor.standaloneWorkerArguments(
            cli: "codex", prompt: "hi", workingDir: "/tmp", sessionId: nil, systemPrompt: "", model: "gpt-6-luna"
        )
        XCTAssertEqual(codexFresh, ["codex", "exec", "--dangerously-bypass-approvals-and-sandbox", "--json", "-C", "/tmp", "-m", "gpt-6-luna", "hi"])

        let codexResume = LinkMonitor.standaloneWorkerArguments(
            cli: "codex", prompt: "next", workingDir: "/tmp", sessionId: "sess-9", systemPrompt: "", model: "gpt-5.6-terra"
        )
        XCTAssertEqual(codexResume, ["codex", "exec", "resume", "sess-9", "--dangerously-bypass-approvals-and-sandbox", "--json", "-m", "gpt-5.6-terra", "next"])

        let agyArgs = LinkMonitor.standaloneWorkerArguments(
            cli: "agy", prompt: "hi", workingDir: "/tmp", sessionId: "s1", systemPrompt: "", model: "gemini-4-hydrogen-high"
        )
        XCTAssertTrue(agyArgs.contains("--model"))
        XCTAssertTrue(agyArgs.contains("gemini-4-hydrogen-high"))

        let invalidModel = LinkMonitor.standaloneWorkerArguments(
            cli: "claude", prompt: "hi", workingDir: "/tmp", sessionId: nil, systemPrompt: "", model: "bad model;rm"
        )
        XCTAssertFalse(invalidModel.contains("--model"))

        // OfficeWorker.model backward-compatible decode + setWorkerModel + modelChoices
        let oldData = Data(#"{"id":"w1","name":"Pip","cli":"claude","workingDir":"/tmp"}"#.utf8)
        let oldWorker = try JSONDecoder().decode(OfficeWorker.self, from: oldData)
        XCTAssertNil(oldWorker.model)

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("model-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        var w1 = OfficeWorker(id: "w1", name: "Pip", cli: "claude", workingDir: tmp.path, sessionId: "keep-sid")
        try JSONEncoder().encode([w1]).write(to: tmp.appendingPathComponent("office-workers.json"))

        let m = LinkMonitor(linkHome: tmp, accountsRoot: tmp.appendingPathComponent("accts"))
        XCTAssertEqual(m.modelChoices(cli: "claude"), ["haiku", "sonnet", "opus"])
        XCTAssertEqual(m.modelChoices(cli: "codex"), ["gpt-6-luna", "gpt-5.6-terra", "gpt-5.6-luna"])
        XCTAssertTrue(m.modelChoices(cli: "agy").contains("gemini-4-hydrogen-low"))
        m.teamModels["claude"] = ["opus", "sonnet"]
        XCTAssertEqual(m.modelChoices(cli: "claude"), ["opus", "sonnet"])

        m.setWorkerModel(workerId: "w1", model: "opus")
        XCTAssertEqual(m.officeWorkers.first?.model, "opus")
        XCTAssertEqual(m.officeWorkers.first?.sessionId, "keep-sid")
        m.setWorkerModel(workerId: "w1", model: "")
        XCTAssertNil(m.officeWorkers.first?.model)

        // Stay-inside prompt rule for all workers <= 899
        w1 = m.officeWorkers[0]
        let workerPrompt = Parsers.workerSystemPrompt(
            worker: w1,
            roomName: "Studio A",
            folder: tmp.path,
            teammates: [],
            bossName: "Chief"
        )
        XCTAssertTrue(workerPrompt.contains("inside the LinkOffice app"))
        XCTAssertTrue(workerPrompt.contains("Never use link_peers, link_tell, link_assign"))
        XCTAssertLessThanOrEqual(workerPrompt.count, 899)
    }

    func testBuildTmuxTeamStatesFromPeersTasksAndCapture() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("tmuxteam-\(UUID().uuidString)")
        let peersDir = tmp.appendingPathComponent("peers")
        let tasksDir = tmp.appendingPathComponent("tasks")
        try FileManager.default.createDirectory(at: peersDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tasksDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let now = Date(timeIntervalSince1970: 1_766_000_000)
        let freshMs = now.timeIntervalSince1970 * 1000.0
        let staleMs = (now.timeIntervalSince1970 - 600) * 1000.0

        try Data(#"{"id":"p-host","name":"host","pane":"%1","seen":\#(freshMs)}"#.utf8)
            .write(to: peersDir.appendingPathComponent("p-host.json"))
        try Data(#"{"id":"p-work","name":"coder","pane":"%2","seen":\#(freshMs)}"#.utf8)
            .write(to: peersDir.appendingPathComponent("p-work.json"))
        try Data(#"{"id":"p-wait","name":"reviewer","pane":"%3","seen":\#(freshMs)}"#.utf8)
            .write(to: peersDir.appendingPathComponent("p-wait.json"))
        try Data(#"{"id":"p-off","name":"old","pane":"%4","seen":\#(staleMs)}"#.utf8)
            .write(to: peersDir.appendingPathComponent("p-off.json"))
        try Data(#"[{"id":"t1","toId":"p-work","toName":"coder","status":"open","at":\#(freshMs)}]"#.utf8)
            .write(to: tasksDir.appendingPathComponent("p-work.json"))

        let panes = [
            TeamPane(pane: "%1", name: "host", cli: "claude", model: "opus", role: "host"),
            TeamPane(pane: "%2", name: "coder", cli: "codex", model: "gpt-6-luna", role: "worker"),
            TeamPane(pane: "%3", name: "reviewer", cli: "agy", model: "gemini-4-hydrogen-high", role: "worker"),
            TeamPane(pane: "%4", name: "old", cli: "claude", model: "sonnet", role: "worker"),
            TeamPane(pane: "%5", name: "radar", cli: "node", model: "", role: "radar"),
        ]

        let built = LinkMonitor.buildTmuxTeam(
            panes: panes,
            linkHome: tmp,
            now: now,
            capturePane: { pane in
                if pane == "%3" { return "Allow command?\n[y/N]\n" }
                if pane == "%1" { return "ready >\n" }
                return nil
            }
        )

        XCTAssertEqual(built.members.count, 4)
        XCTAssertEqual(built.members.first?.name, "host")
        XCTAssertEqual(built.members.first(where: { $0.pane == "%1" })?.state, "idle")
        XCTAssertEqual(built.members.first(where: { $0.pane == "%2" })?.state, "working")
        XCTAssertEqual(built.members.first(where: { $0.pane == "%3" })?.state, "waiting")
        XCTAssertEqual(built.members.first(where: { $0.pane == "%4" })?.state, "offline")
    }

    func testBossPlanPromptIncludesUsageAnd90PercentRule() {
        let usage = [
            UsageAccount(
                cli: "claude",
                account: "main",
                limits: [
                    AccountLimit(name: "5h", pct: 18),
                    AccountLimit(name: "wk", pct: 42),
                ]
            ),
            UsageAccount(
                cli: "codex",
                account: "alt",
                limits: [AccountLimit(name: "5h", pct: 95)]
            ),
        ]
        let prompt = Parsers.bossPlanPrompt(
            goal: "Ship feature",
            folder: "/tmp/proj",
            team: [],
            maxWorkers: 3,
            usage: usage
        )
        XCTAssertTrue(prompt.contains("Usage now:"))
        XCTAssertTrue(prompt.contains("claude/main: 5h 18%, wk 42%"))
        XCTAssertTrue(prompt.contains("codex/alt: 5h 95%"))
        XCTAssertTrue(prompt.contains("Do not give tasks to a cli whose limits are above 90%"))
    }
}
