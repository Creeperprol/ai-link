import AppKit
import XCTest
@testable import AILinkMacCore

final class ChatCommandTests: XCTestCase {
    override func setUp() {
        super.setUp()
        LinkMonitor.opensLoginWindows = false
    }

    func testParseWorkerCommand() {
        XCTAssertEqual(LinkMonitor.parseWorkerCommand("/clear"), .clear)
        XCTAssertEqual(LinkMonitor.parseWorkerCommand("  /CLEAR  "), .clear)
        XCTAssertEqual(LinkMonitor.parseWorkerCommand("/compact"), .compact)
        XCTAssertEqual(LinkMonitor.parseWorkerCommand("/model x"), .model("x"))
        XCTAssertEqual(LinkMonitor.parseWorkerCommand("/model   claude-sonnet-5-5-high "), .model("claude-sonnet-5-5-high"))
        XCTAssertEqual(LinkMonitor.parseWorkerCommand("/model"), .model(nil))
        XCTAssertEqual(LinkMonitor.parseWorkerCommand("/help"), .help)
        XCTAssertEqual(LinkMonitor.parseWorkerCommand("/cost"), .cost)
        XCTAssertEqual(LinkMonitor.parseWorkerCommand("/usage"), .usage)
        XCTAssertEqual(LinkMonitor.parseWorkerCommand("/status"), .status)
        XCTAssertEqual(LinkMonitor.parseWorkerCommand("/context"), .context)
        XCTAssertEqual(LinkMonitor.parseWorkerCommand("/export"), .export)
        XCTAssertEqual(LinkMonitor.parseWorkerCommand("/resume"), .resume(nil))
        XCTAssertEqual(LinkMonitor.parseWorkerCommand("/resume sess-99"), .resume("sess-99"))
        XCTAssertEqual(LinkMonitor.parseWorkerCommand("/rename Nova"), .rename("Nova"))
        XCTAssertEqual(LinkMonitor.parseWorkerCommand("/rename"), .rename(nil))
        XCTAssertEqual(LinkMonitor.parseWorkerCommand("/cd /tmp"), .cd("/tmp"))
        XCTAssertEqual(LinkMonitor.parseWorkerCommand("/cd"), .cd(nil))
        XCTAssertEqual(LinkMonitor.parseWorkerCommand("/stop"), .stop)
        XCTAssertEqual(LinkMonitor.parseWorkerCommand("/retry"), .retry)
        XCTAssertEqual(LinkMonitor.parseWorkerCommand("/copy"), .copy)
        XCTAssertEqual(LinkMonitor.parseWorkerCommand("!ls"), .shell("ls"))
        XCTAssertEqual(LinkMonitor.parseWorkerCommand("!  ls -la /tmp "), .shell("ls -la /tmp"))

        // Pass-through commands
        XCTAssertEqual(LinkMonitor.parseWorkerCommand("/review"), .passthrough("/review"))
        XCTAssertEqual(LinkMonitor.parseWorkerCommand("/foo bar"), .passthrough("/foo bar"))
        XCTAssertEqual(LinkMonitor.parseWorkerCommand("/effort high"), .passthrough("/effort high"))

        XCTAssertNil(LinkMonitor.parseWorkerCommand("hello world"))
        XCTAssertNil(LinkMonitor.parseWorkerCommand("   "))
    }

    func testFormatShellOutputTruncationAndStatus() {
        let big = Data(repeating: UInt8(ascii: "a"), count: 5000)
        let formatted = LinkMonitor.formatShellOutput(data: big, exitCode: 0, timedOut: false, maxBytes: 4096)
        XCTAssertTrue(formatted.hasPrefix("```\n"))
        XCTAssertTrue(formatted.contains("… (truncated to 4 KB)"))
        XCTAssertTrue(formatted.hasSuffix("\n```"))

        let errOut = LinkMonitor.formatShellOutput(data: Data("boom\n".utf8), exitCode: 2, timedOut: false)
        XCTAssertTrue(errOut.contains("boom"))
        XCTAssertTrue(errOut.contains("Exit 2"))

        let timeoutOut = LinkMonitor.formatShellOutput(data: Data(), exitCode: 15, timedOut: true)
        XCTAssertTrue(timeoutOut.contains("(no output)"))
        XCTAssertTrue(timeoutOut.contains("Timed out after 60 s"))
    }

    @MainActor
    func testHandleWorkerCommandNativeCommandsAndShell() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ai-link-cmd-\(UUID().uuidString)")
        let subDir = tmp.appendingPathComponent("sub")
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let monitor = LinkMonitor(linkHome: tmp)
        monitor.accounts = [
            UsageAccount(cli: "claude", account: "main", limits: [AccountLimit(name: "5h", pct: 25)])
        ]
        let worker = OfficeWorker(
            id: "w-1",
            name: "coder",
            cli: "claude",
            workingDir: tmp.path,
            sessionId: "sess-123",
            state: .working,
            messages: [
                WorkerChatMessage(isUser: true, text: "hi"),
                WorkerChatMessage(isUser: false, text: "hello back"),
            ],
            model: "haiku"
        )
        monitor.officeWorkers = [worker]

        // Normal message returns false
        let normal = await monitor.handleWorkerCommand(worker: worker, text: "just chatting")
        XCTAssertFalse(normal)

        // /stop resets state to idle
        let stopHandled = await monitor.handleWorkerCommand(worker: worker, text: "/stop")
        XCTAssertTrue(stopHandled)
        XCTAssertEqual(monitor.officeWorkers.first?.state, CrewState.idle)

        // /cost and /usage
        let costOk = await monitor.handleWorkerCommand(worker: worker, text: "/cost")
        XCTAssertTrue(costOk)
        XCTAssertTrue(monitor.officeWorkers.first?.messages.last?.text.contains("5h: 25%") ?? false)
        let usageOk = await monitor.handleWorkerCommand(worker: worker, text: "/usage")
        XCTAssertTrue(usageOk)
        XCTAssertTrue(monitor.officeWorkers.first?.messages.last?.text.contains("tokens") ?? false)

        // /status and /context
        let statusOk = await monitor.handleWorkerCommand(worker: worker, text: "/status")
        XCTAssertTrue(statusOk)
        let statusText = monitor.officeWorkers.first?.messages.last?.text ?? ""
        XCTAssertTrue(statusText.contains("claude") && statusText.contains("sess-123"))
        let contextOk = await monitor.handleWorkerCommand(worker: worker, text: "/context")
        XCTAssertTrue(contextOk)
        XCTAssertTrue(monitor.officeWorkers.first?.messages.last?.text.contains("tokens") ?? false)

        // /model x
        let modelOk = await monitor.handleWorkerCommand(worker: worker, text: "/model sonnet")
        XCTAssertTrue(modelOk)
        XCTAssertEqual(monitor.officeWorkers.first?.model, "sonnet")

        // /rename and /cd
        let renameOk = await monitor.handleWorkerCommand(worker: worker, text: "/rename Nova")
        XCTAssertTrue(renameOk)
        XCTAssertEqual(monitor.officeWorkers.first?.name, "Nova")
        let cdOk = await monitor.handleWorkerCommand(worker: worker, text: "/cd sub")
        XCTAssertTrue(cdOk)
        XCTAssertEqual(monitor.officeWorkers.first?.workingDir, subDir.path)

        // /resume
        let resumeOk = await monitor.handleWorkerCommand(worker: worker, text: "/resume sess-999")
        XCTAssertTrue(resumeOk)
        XCTAssertEqual(monitor.officeWorkers.first?.sessionId, "sess-999")

        // /export
        let desktopExport = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Desktop/nova-chat.md")
        defer { try? FileManager.default.removeItem(at: desktopExport) }
        let exportOk = await monitor.handleWorkerCommand(worker: worker, text: "/export")
        XCTAssertTrue(exportOk)
        let exportReply = monitor.officeWorkers.first?.messages.last?.text ?? ""
        XCTAssertTrue(exportReply.contains("Desktop/nova-chat.md"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: desktopExport.path))

        // /copy
        let copyOk = await monitor.handleWorkerCommand(worker: worker, text: "/copy")
        XCTAssertTrue(copyOk)
        XCTAssertTrue(monitor.officeWorkers.first?.messages.last?.text.contains("Copied last reply") ?? false)

        // /help lists native commands and pass-through note
        let helpOk = await monitor.handleWorkerCommand(worker: worker, text: "/help")
        XCTAssertTrue(helpOk)
        let helpText = monitor.officeWorkers.first?.messages.last?.text ?? ""
        XCTAssertTrue(helpText.contains("/export") && helpText.contains("Any other /x goes to the AI"))

        // !pwd runs in worker folder and formats as code block
        let shellOk = await monitor.handleWorkerCommand(worker: worker, text: "!pwd")
        XCTAssertTrue(shellOk)
        let shellReply = monitor.officeWorkers.first?.messages.last?.text ?? ""
        XCTAssertTrue(shellReply.hasPrefix("```\n"))
        XCTAssertTrue(shellReply.contains("sub"))

        // /clear resets sessionId to nil and adds a note
        let clearOk = await monitor.handleWorkerCommand(worker: worker, text: "/clear")
        XCTAssertTrue(clearOk)
        XCTAssertNil(monitor.officeWorkers.first?.sessionId)
        XCTAssertEqual(monitor.officeWorkers.first?.messages.count, 1)
    }
}
