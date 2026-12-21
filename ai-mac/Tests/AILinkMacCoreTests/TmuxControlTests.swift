import XCTest
@testable import AILinkMacCore

final class TmuxControlTests: XCTestCase {
    func testTmuxNudgeCommandsMatchPhoneSemantics() {
        XCTAssertEqual(
            LinkMonitor.tmuxNudgeCommands(pane: "%12", action: .yes),
            [
                ["send-keys", "-t", "%12", "-l", "y"],
                ["send-keys", "-t", "%12", "Enter"],
            ]
        )
        XCTAssertEqual(LinkMonitor.tmuxNudgeCommands(pane: "%12", action: .enter), [["send-keys", "-t", "%12", "Enter"]])
        XCTAssertEqual(LinkMonitor.tmuxNudgeCommands(pane: "%12", action: .up), [["send-keys", "-t", "%12", "Up"]])
        XCTAssertEqual(LinkMonitor.tmuxNudgeCommands(pane: "%12", action: .down), [["send-keys", "-t", "%12", "Down"]])
        XCTAssertEqual(LinkMonitor.tmuxNudgeCommands(pane: "%12", action: .left), [["send-keys", "-t", "%12", "Left"]])
        XCTAssertEqual(LinkMonitor.tmuxNudgeCommands(pane: "%12", action: .right), [["send-keys", "-t", "%12", "Right"]])
        XCTAssertEqual(LinkMonitor.tmuxNudgeCommands(pane: "%12", action: .esc), [["send-keys", "-t", "%12", "Escape"]])
        XCTAssertEqual(LinkMonitor.tmuxNudgeCommands(pane: "%12", action: .ctrlC), [["send-keys", "-t", "%12", "C-c"]])
        XCTAssertEqual(LinkMonitor.tmuxNudgeCommands(pane: "%12", action: .tab), [["send-keys", "-t", "%12", "Tab"]])
        XCTAssertEqual(LinkMonitor.tmuxNudgeCommands(pane: "   ", action: .enter), [])
        XCTAssertEqual(LinkMonitor.TmuxNudgeAction.allCases.count, 9)
    }

    func testCleanScreenCaptureStripsANSIAndLimitsTo60Lines() {
        var lines = (1...80).map { "\u{001B}[32mline \($0)\u{001B}[0m" }
        lines.append("")
        lines.append("   ")
        let raw = lines.joined(separator: "\r\n")

        let cleaned = LinkMonitor.cleanScreenCapture(raw, maxLines: 60)
        let resultLines = cleaned.components(separatedBy: "\n")

        XCTAssertEqual(resultLines.count, 60)
        XCTAssertEqual(resultLines.first, "line 21")
        XCTAssertEqual(resultLines.last, "line 80")
        XCTAssertFalse(cleaned.contains("\u{001B}"))
        XCTAssertFalse(cleaned.contains("\r"))
    }

    func testTmuxAddArgsValidatesCLIAndOptionalFlags() {
        XCTAssertNil(LinkMonitor.tmuxAddArgs(cli: "unknown", dir: "/tmp"))
        XCTAssertEqual(
            LinkMonitor.tmuxAddArgs(cli: "CLAUDE", dir: "/Users/me/proj"),
            ["add", "--cli", "claude", "--dir", "/Users/me/proj"]
        )
        XCTAssertEqual(
            LinkMonitor.tmuxAddArgs(
                cli: "codex",
                dir: "/Users/me/proj",
                model: "gpt-5",
                name: "worker-a",
                session: "team"
            ),
            [
                "add", "--cli", "codex",
                "--dir", "/Users/me/proj",
                "--model", "gpt-5",
                "--name", "worker-a",
                "--session", "team",
            ]
        )
        XCTAssertEqual(
            LinkMonitor.tmuxAddArgs(cli: "agy", dir: "  ", model: "  ", name: ""),
            ["add", "--cli", "agy"]
        )
        XCTAssertEqual(
            LinkMonitor.tmuxAddArgs(cli: "agy", dir: "/tmp", account: "2"),
            ["add", "--cli", "agy", "--dir", "/tmp", "--account", "2"]
        )
        XCTAssertEqual(
            LinkMonitor.tmuxAddArgs(cli: "agy", dir: "/tmp", account: "default"),
            ["add", "--cli", "agy", "--dir", "/tmp"]
        )
        XCTAssertEqual(
            LinkMonitor.tmuxAddArgs(cli: "codex", dir: "/tmp", account: "main"),
            ["add", "--cli", "codex", "--dir", "/tmp"]
        )
    }

    func testTmuxRemoveRefusesHostRadarAndRoom() {
        XCTAssertFalse(LinkMonitor.tmuxCanRemove(role: "host"))
        XCTAssertFalse(LinkMonitor.tmuxCanRemove(role: "HOST"))
        XCTAssertFalse(LinkMonitor.tmuxCanRemove(role: "radar"))
        XCTAssertFalse(LinkMonitor.tmuxCanRemove(role: "room"))
        XCTAssertTrue(LinkMonitor.tmuxCanRemove(role: "worker"))

        XCTAssertNil(LinkMonitor.tmuxRemoveArgs(pane: "%1", role: "host"))
        XCTAssertNil(LinkMonitor.tmuxRemoveArgs(pane: "%2", role: "radar"))
        XCTAssertNil(LinkMonitor.tmuxRemoveArgs(pane: "%3", role: "room"))
        XCTAssertEqual(LinkMonitor.tmuxRemoveArgs(pane: "%4", role: "worker"), ["remove", "--pane", "%4"])
    }

    func testTmuxRenameAndModelCommands() {
        XCTAssertEqual(
            LinkMonitor.tmuxRenameCommands(pane: "%9", name: "builder"),
            [
                ["select-pane", "-t", "%9", "-T", "builder"],
                ["set-option", "-p", "-t", "%9", "@link_name", "builder"],
            ]
        )
        XCTAssertEqual(LinkMonitor.tmuxRenameCommands(pane: "", name: "x"), [])
        XCTAssertEqual(
            LinkMonitor.tmuxSetModelArgs(pane: "%9", model: "sonnet"),
            ["model", "--pane", "%9", "--model", "sonnet"]
        )
        XCTAssertNil(LinkMonitor.tmuxSetModelArgs(pane: "%9", model: "  "))
    }

    func testStudioRoomIdLongestPrefixMatchWithFallback() {
        let rooms = [
            OfficeRoom(id: "r1", name: "Home", folder: "/Users/me"),
            OfficeRoom(id: "r2", name: "AILink", folder: "/Users/me/Projects/ai-link"),
            OfficeRoom(id: "r3", name: "Mac", folder: "/Users/me/Projects/ai-link/ai-mac/"),
        ]
        XCTAssertEqual(LinkMonitor.studioRoomId(forCwd: "/Users/me/Projects/ai-link/ai-mac/Sources", rooms: rooms), "r3")
        XCTAssertEqual(LinkMonitor.studioRoomId(forCwd: "/Users/me/Projects/ai-link/link-bridge", rooms: rooms), "r2")
        XCTAssertEqual(LinkMonitor.studioRoomId(forCwd: "/Users/me/Projects/ai-link", rooms: rooms), "r2")
        XCTAssertEqual(LinkMonitor.studioRoomId(forCwd: "/Users/me/Projects/ai-link-other", rooms: rooms), "r1")
        XCTAssertEqual(LinkMonitor.studioRoomId(forCwd: "/nowhere/else", rooms: rooms), "r1")
        XCTAssertEqual(LinkMonitor.studioRoomId(forCwd: "", rooms: rooms), "r1")
        XCTAssertNil(LinkMonitor.studioRoomId(forCwd: "/Users/me", rooms: []))
    }

    func testTmuxWorkspaceSplitSwapAndLayoutArgs() {
        XCTAssertEqual(
            LinkMonitor.tmuxSplitPaneArgs("%12", horizontal: true),
            ["split-window", "-d", "-t", "%12", "-h"]
        )
        XCTAssertEqual(
            LinkMonitor.tmuxSplitPaneArgs("%12", horizontal: false),
            ["split-window", "-d", "-t", "%12", "-v"]
        )
        XCTAssertNil(LinkMonitor.tmuxSplitPaneArgs("  ", horizontal: true))
        XCTAssertNil(LinkMonitor.tmuxSplitPaneArgs("-bad", horizontal: false))

        XCTAssertEqual(
            LinkMonitor.tmuxSwapPaneArgs("%1", with: "%2"),
            ["swap-pane", "-s", "%1", "-t", "%2"]
        )
        XCTAssertNil(LinkMonitor.tmuxSwapPaneArgs("", with: "%2"))
        XCTAssertNil(LinkMonitor.tmuxSwapPaneArgs("%1", with: "-t"))

        for layout in ["tiled", "even-horizontal", "even-vertical", "main-vertical", "main-horizontal"] {
            XCTAssertEqual(
                LinkMonitor.tmuxSelectLayoutArgs(session: "team", layout: layout),
                ["select-layout", "-t", "team:0", layout]
            )
        }
        XCTAssertNil(LinkMonitor.tmuxSelectLayoutArgs(session: "team", layout: "custom"))
        XCTAssertNil(LinkMonitor.tmuxSelectLayoutArgs(session: "   ", layout: "tiled"))
    }

    func testTmuxKillPaneAndNewSessionValidation() {
        XCTAssertEqual(LinkMonitor.tmuxKillPaneArgs("%7"), ["kill-pane", "-t", "%7"])
        XCTAssertEqual(LinkMonitor.tmuxKillPaneArgs(" %42 "), ["kill-pane", "-t", "%42"])
        XCTAssertNil(LinkMonitor.tmuxKillPaneArgs("7"))
        XCTAssertNil(LinkMonitor.tmuxKillPaneArgs("%abc"))
        XCTAssertNil(LinkMonitor.tmuxKillPaneArgs("session:0.1"))
        XCTAssertNil(LinkMonitor.tmuxKillPaneArgs(""))

        XCTAssertEqual(
            LinkMonitor.tmuxNewSessionArgs(name: "dev_room-1.0", folder: "/Users/me/proj"),
            ["new-session", "-d", "-s", "dev_room-1.0", "-c", "/Users/me/proj"]
        )
        XCTAssertEqual(
            LinkMonitor.tmuxNewSessionArgs(name: "solo", folder: "   "),
            ["new-session", "-d", "-s", "solo"]
        )
        XCTAssertNil(LinkMonitor.tmuxNewSessionArgs(name: "", folder: "/tmp"))
        XCTAssertNil(LinkMonitor.tmuxNewSessionArgs(name: "bad name", folder: "/tmp"))
        XCTAssertNil(LinkMonitor.tmuxNewSessionArgs(name: "bad:name", folder: "/tmp"))
        XCTAssertNil(LinkMonitor.tmuxNewSessionArgs(name: String(repeating: "a", count: 33), folder: "/tmp"))
    }

    func testTmuxSyncSizeArgsClampsAndValidates() {
        XCTAssertEqual(
            LinkMonitor.tmuxSyncSizeArgs(session: "team_1.0-a", pane: "%12", cols: 120, rows: 40),
            [
                ["set-window-option", "-t", "team_1.0-a:0", "window-size", "manual"],
                ["resize-window", "-t", "team_1.0-a:0", "-x", "120", "-y", "40"],
                ["resize-pane", "-t", "%12", "-x", "120", "-y", "40"],
            ]
        )
        XCTAssertEqual(
            LinkMonitor.tmuxSyncSizeArgs(session: "team", pane: nil, cols: 10, rows: 200),
            [
                ["set-window-option", "-t", "team:0", "window-size", "manual"],
                ["resize-window", "-t", "team:0", "-x", "40", "-y", "120"],
            ]
        )
        XCTAssertEqual(
            LinkMonitor.tmuxSyncSizeArgs(session: "team", pane: "invalid", cols: 500, rows: 2),
            [
                ["set-window-option", "-t", "team:0", "window-size", "manual"],
                ["resize-window", "-t", "team:0", "-x", "300", "-y", "12"],
            ]
        )
        XCTAssertEqual(LinkMonitor.tmuxSyncSizeArgs(session: "bad:name", pane: "%1", cols: 80, rows: 24), [])
        XCTAssertEqual(LinkMonitor.tmuxSyncSizeArgs(session: "", pane: "%1", cols: 80, rows: 24), [])
        XCTAssertEqual(
            LinkMonitor.tmuxSyncSizeArgs(session: String(repeating: "x", count: 33), pane: "%1", cols: 80, rows: 24),
            []
        )
    }

    func testTmuxKillSessionArgsValidation() {
        XCTAssertEqual(LinkMonitor.tmuxKillSessionArgs("dev_1.0-a"), ["kill-session", "-t", "dev_1.0-a"])
        XCTAssertEqual(LinkMonitor.tmuxKillSessionArgs(" team "), ["kill-session", "-t", "team"])
        XCTAssertNil(LinkMonitor.tmuxKillSessionArgs(""))
        XCTAssertNil(LinkMonitor.tmuxKillSessionArgs("bad name"))
        XCTAssertNil(LinkMonitor.tmuxKillSessionArgs("bad:0"))
        XCTAssertNil(LinkMonitor.tmuxKillSessionArgs(String(repeating: "a", count: 33)))
    }
}
