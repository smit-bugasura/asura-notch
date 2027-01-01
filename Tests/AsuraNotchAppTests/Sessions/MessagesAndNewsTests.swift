import AsuraNotchCore
import Foundation
import Testing
@testable import AsuraNotchApp

/// Writing to a session, and how the notch tells what happened. They share saved settings.
@MainActor
@Suite(.serialized)
struct MessagesAndNewsTests {
    private let now = Date.now

    private final class Outbox: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [(text: String, route: MessageSender.Route)] = []
        func add(_ text: String, _ route: MessageSender.Route) { lock.withLock { items.append((text, route)) } }
        var texts: [String] { lock.withLock { items.map(\.text) } }
    }

    private func session(
        _ id: String, _ phase: SessionPhase, app: String = "Ghostty", tab: String? = "tab", tty: String? = nil, tool: AgentTool = .claudeCode
    ) -> AgentSession {
        var session = AgentSession(
            id: id, title: id, tool: tool, origin: .live, attachmentState: .attached, phase: phase, summary: "", updatedAt: now,
            jumpTarget: JumpTarget(
                terminalApp: app, workspaceName: "shop", paneTitle: "", workingDirectory: "/tmp/shop", terminalSessionID: tab, terminalTTY: tty
            )
        )
        session.isProcessAlive = true
        if phase == .waitingForApproval {
            session.permissionRequest = PermissionRequest(title: "Bash", summary: "npm test", affectedPath: "", toolName: "Bash")
        }
        return session
    }

    private func wait(until condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }

    @Test func eachAppGetsItsMessageItsOwnWay() {
        let link = "t3code://threads/mac/abc"
        #expect(MessageSender.route(for: session("a", .completed, app: "T3 Code", tab: link), isOpen: true) == .t3Code(thread: "abc"))
        #expect(MessageSender.route(for: session("a", .completed), isOpen: true) == .terminal)
        #expect(MessageSender.route(for: session("a", .completed, app: "Terminal", tab: nil, tty: "/dev/ttys001"), isOpen: true) == .terminal)
        #expect(MessageSender.route(for: session("a", .completed, app: "VS Code"), isOpen: true) == .paste)
        // Typed after the agent has ended, the words would run as a command.
        #expect(MessageSender.route(for: session("a", .completed), isOpen: false) == .resume)
        #expect(MessageSender.route(for: session("a", .completed, tool: .codex), isOpen: false) == .paste)
        #expect(MessageSender.route(for: session("a", .completed, app: "Claude.app"), isOpen: false) == .paste)
        #expect(!MessageSender.canMessage(session("a", .running)))
    }

    @Test func anOpenChatIsNotOpenedTwice() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "claude-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(try !MessageSender.isOpenInClaude("one", directory: directory))
        try FileManager.default.createDirectory(at: directory.appending(path: "sessions"), withIntermediateDirectories: true)
        let pid = ProcessInfo.processInfo.processIdentifier
        try Data(#"{"pid":\#(pid),"sessionId":"one"}"#.utf8).write(to: directory.appending(path: "sessions/1.json"))
        try Data(#"{"pid":\#(pid),"sessionId":"two","startedAt":1000}"#.utf8).write(to: directory.appending(path: "sessions/2.json"))
        #expect(try MessageSender.isOpenInClaude("one", directory: directory))
        #expect(try !MessageSender.isOpenInClaude("two", directory: directory), "Another program has this number now")
        #expect(try !MessageSender.isOpenInClaude("three", directory: directory))
    }

    @Test func aProgramThatFailsSaysWhy() async throws {
        try await MessageSender.run("/bin/cat", [], input: String(repeating: "x", count: 300_000))
        let error = await #expect(throws: MessageSender.Failure.self) {
            try await MessageSender.run("/bin/sh", ["-c", "echo first; echo No such thread >&2; exit 1"])
        }
        #expect(error?.errorDescription == "No such thread")
    }

    @Test func aMessageWaitsForTheLimit() async throws {
        UserDefaults.standard.removeObject(forKey: NotchMessages.defaultsKey)
        defer { UserDefaults.standard.removeObject(forKey: NotchMessages.defaultsKey) }
        let model = AppModel(), messages = model.extras.messages, outbox = Outbox()
        messages.model = model
        messages.deliver = { text, _, route in outbox.add(text, route) }
        let codex = session("a", .completed, tool: .codex)
        model.state = SessionState(sessions: [codex])
        let reset = now.addingTimeInterval(600)
        model.showCodexUsage = true
        model.hooks.codexUsageSnapshot = CodexUsageSnapshot(
            sourceFilePath: "", capturedAt: now, planType: nil, limitID: nil,
            windows: [CodexUsageWindow(key: "primary", label: "5h", usedPercentage: 100, leftPercentage: 0, windowMinutes: 300, resetsAt: reset)]
        )
        #expect(messages.blockedUntil(codex, now: now) == reset)

        messages.submit("Write the tests", to: codex, now: now)
        #expect(messages.messages["a"]?.sendsAt == reset.addingTimeInterval(30))
        messages.sendDue(now: now.addingTimeInterval(300))
        #expect(outbox.texts.isEmpty)
        // Kept over a restart.
        let later = AppModel()
        later.extras.messages.model = later
        later.extras.messages.start()
        #expect(later.extras.messages.messages["a"]?.text == "Write the tests")
        later.extras.messages.cancel("a")

        messages.sendDue(now: now.addingTimeInterval(700))
        try await wait { outbox.texts == ["Write the tests"] && messages.messages.isEmpty }

        // Hours later it asks first.
        messages.submit("Old news", to: codex, now: now)
        messages.sendDue(now: now.addingTimeInterval(8 * 3_600))
        #expect(messages.messages["a"]?.error != nil)
        messages.edit("a")
        #expect(messages.drafts["a"] == "Old news")
        #expect(messages.messages.isEmpty)
        #expect(outbox.texts.count == 1)
    }

    @Test func aMessageThatFailedIsKept() async throws {
        UserDefaults.standard.removeObject(forKey: NotchMessages.defaultsKey)
        defer { UserDefaults.standard.removeObject(forKey: NotchMessages.defaultsKey) }
        let model = AppModel(), messages = model.extras.messages
        messages.model = model
        messages.deliver = { _, _, _ in throw MessageSender.Failure(errorDescription: "No such thread") }
        let codex = session("a", .completed, tool: .codex)
        model.state = SessionState(sessions: [codex])
        messages.submit("Hello", to: codex)
        try await wait { messages.messages["a"]?.error == "No such thread" }
        #expect(messages.messages["a"]?.text == "Hello")
    }

    @Test func doneNewsWaitsForTheEndOfTheFocusTime() {
        let model = AppModel(), extras = model.extras
        extras.start(with: model)
        #expect(!extras.holdsBack(session("a", .completed)))
        extras.startFocus()
        defer { extras.stopFocus() }
        #expect(extras.holdsBack(session("a", .completed)))
        #expect(extras.holdsBack(session("b", .completed)))
        #expect(extras.holdsBack(session("a", .completed)))
        #expect(extras.missed == ["b", "a"])
        #expect(!extras.holdsBack(session("c", .waitingForApproval)), "An agent would stand still")
        extras.stopFocus()
        #expect(extras.missed.isEmpty)
    }

    @Test func theCurveKeepsOnePeriod() throws {
        func limit(_ percent: Double, resets: TimeInterval) -> UsageLimit {
            UsageLimit(id: "claude-5h", agent: "Claude", label: "5h", percent: percent, resetsAt: now.addingTimeInterval(resets))
        }
        var history = UsageHistory()
        let first = history.add([limit(10, resets: 9_000)], now: now)
        let tooSmall = history.add([limit(10.4, resets: 9_005)], now: now)
        let second = history.add([limit(80, resets: 9_003)], now: now)
        #expect([first, tooSmall, second] == [true, false, true])
        let fuse = try #require(LimitFuse(limit(80, resets: 9_000), now: now))
        #expect(history.points(for: fuse).map(\.percent) == [10, 80])
        // The next period starts over.
        _ = history.add([limit(3, resets: 27_000)], now: now)
        #expect(history.points(for: fuse).isEmpty)
    }

    @Test func theChecklistIsReadFromEveryTool() throws {
        func read(_ records: [[String: Any]]) throws -> ClaudeLog {
            let file = FileManager.default.temporaryDirectory.appending(path: "goals-\(UUID().uuidString).jsonl")
            defer { try? FileManager.default.removeItem(at: file) }
            try Data(records.map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) + "\n" }.joined().utf8).write(to: file)
            var log = ClaudeLog(path: file.path)
            try log.update()
            return log
        }
        func call(_ tool: String, _ input: [String: Any], id: String = UUID().uuidString) -> [String: Any] {
            ["type": "assistant", "message": ["content": [["type": "tool_use", "id": id, "name": tool, "input": input]]]]
        }
        func result(_ id: String, _ value: [String: Any]) -> [String: Any] {
            ["type": "user", "toolUseResult": value, "message": ["content": [["type": "tool_result", "tool_use_id": id]]]]
        }
        let items = [["content": "Read", "status": "in_progress"], ["content": "Write", "status": "pending"], ["content": "Test", "status": "pending"]]

        #expect(try read([call("TodoWrite", ["todos": items])]).goals.map(\.status) == [.current, .open, .open])
        #expect(try read([call("mcp__app__update_plan", ["items": items]), call("mcp__app__update_plan", ["advance": true])]).goals.map(\.status)
            == [.done, .current, .open])
        #expect(try read([call("mcp__app__update_plan", ["items": items]), call("mcp__app__update_plan", ["done": [1, 9], "start": 3])]).goals.map(\.status)
            == [.done, .open, .current])
        let tasks = try read([
            call("TaskCreate", ["subject": "Read"], id: "x"), result("x", ["task": ["id": "1", "subject": "Read"]]),
            call("TaskCreate", ["subject": "Write"], id: "y"), result("y", ["task": ["id": "2", "subject": "Write"]]),
            call("TaskUpdate", ["taskId": "1", "status": "completed"]), call("TaskUpdate", ["taskId": "2", "status": "deleted"]),
        ])
        #expect(tasks.goals == [.init(id: "1", title: "Read", status: .done)])

        let changes = try read([
            result("a", ["structuredPatch": [["lines": [" same", "+new", "+new", "-old"]]]]),
            result("b", ["type": "create", "structuredPatch": [], "content": "one\ntwo\n"]),
        ])
        #expect(changes.addedLines == 4)
        #expect(changes.removedLines == 1)
    }
}
