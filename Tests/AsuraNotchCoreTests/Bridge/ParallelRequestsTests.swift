import Foundation
import Testing
@testable import AsuraNotchCore

/// Parallel tools of one session ask at the same time, and every hook must get its own answer.
struct ParallelRequestsTests {
    private func claude(_ id: String) -> BridgeCommand {
        .processClaudeHook(ClaudeHookPayload(
            cwd: "/tmp/project", hookEventName: .permissionRequest, sessionID: "parallel", toolName: "Bash",
            toolInput: .object(["command": .string(id)]), toolUseID: id
        ))
    }

    private func codex(_ id: String) -> BridgeCommand {
        .processCodexHook(CodexHookPayload(
            cwd: "/tmp/project", hookEventName: .permissionRequest, model: "x", permissionMode: .default,
            sessionID: "parallel", transcriptPath: "/tmp/x.jsonl", toolName: "Bash", toolUseID: id
        ))
    }

    /// The tool IDs of the requests the app gets to see, in order.
    private func shown(_ events: AsyncThrowingStream<AgentEvent, Error>, until last: String) async throws -> [String?] {
        var ids: [String?] = []
        for try await event in events {
            guard case let .permissionRequested(payload) = event else { continue }
            ids.append(payload.request.toolUseID)
            if payload.request.toolUseID == last { break }
        }
        return ids
    }

    @Test(arguments: [true, false])
    func everyRequestGetsItsOwnAnswer(isClaude: Bool) async throws {
        let socket = BridgeSocketLocation.uniqueTestURL()
        let server = BridgeServer(socketURL: socket)
        try server.start()
        defer { server.stop() }
        let observer = LocalBridgeClient(socketURL: socket)
        let events = try observer.connect()
        defer { observer.disconnect() }
        try await observer.send(.registerClient(role: .observer))

        let first = isClaude ? claude("first") : codex("first"), second = isClaude ? claude("second") : codex("second")
        let firstAnswer = runBlocking { try BridgeCommandClient(socketURL: socket).send(first, timeout: 20) }
        #expect(try await shown(events, until: "first") == ["first"])
        let secondAnswer = runBlocking { try BridgeCommandClient(socketURL: socket).send(second, timeout: 20) }
        try await Task.sleep(for: .milliseconds(300))

        // The first is still on show, so this answer is for it.
        try await observer.send(.resolvePermission(sessionID: "parallel", resolution: .deny(message: "no", interrupt: false)))
        #expect(try await shown(events, until: "second") == ["second"])
        try await observer.send(.resolvePermission(sessionID: "parallel", resolution: .allowOnce()))

        if isClaude {
            #expect(try await firstAnswer.value == .claudeHookDirective(.permissionRequest(.deny(message: "no", interrupt: false))))
            guard case .claudeHookDirective(.permissionRequest(.allow)) = try await secondAnswer.value else {
                Issue.record("The second request was not allowed.")
                return
            }
        } else {
            #expect(try await firstAnswer.value == .codexHookDirective(.permissionRequest(.deny(message: "no"))))
            #expect(try await secondAnswer.value == .codexHookDirective(.permissionRequest(.allow)))
        }
    }

    /// The first was answered in the terminal: the next one takes its place.
    @Test func theNextRequestShowsWhenTheFirstIsSettledElsewhere() async throws {
        let socket = BridgeSocketLocation.uniqueTestURL()
        let server = BridgeServer(socketURL: socket)
        try server.start()
        defer { server.stop() }
        let observer = LocalBridgeClient(socketURL: socket)
        let events = try observer.connect()
        defer { observer.disconnect() }
        try await observer.send(.registerClient(role: .observer))

        let first = claude("first"), second = claude("second")
        _ = runBlocking { try? BridgeCommandClient(socketURL: socket).send(first, timeout: 20) }
        #expect(try await shown(events, until: "first") == ["first"])
        let answer = runBlocking { try BridgeCommandClient(socketURL: socket).send(second, timeout: 20) }
        try await Task.sleep(for: .milliseconds(300))

        _ = try BridgeCommandClient(socketURL: socket).send(.processClaudeHook(ClaudeHookPayload(
            cwd: "/tmp/project", hookEventName: .postToolUse, sessionID: "parallel", toolName: "Bash",
            toolInput: .object(["command": .string("first")]), toolUseID: "first"
        )), timeout: 5)
        #expect(try await shown(events, until: "second") == ["second"])
        try await observer.send(.resolvePermission(sessionID: "parallel", resolution: .allowOnce()))
        guard case .claudeHookDirective(.permissionRequest(.allow)) = try await answer.value else {
            Issue.record("The second request was not allowed.")
            return
        }
    }
}
