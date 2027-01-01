import Foundation
import Testing
@testable import AsuraNotchCore

struct RequestRestartTests {
    private let plan = "# Plan\n\n1. Do it"

    private func payload() -> ClaudeHookPayload {
        ClaudeHookPayload(
            cwd: "/tmp/project", hookEventName: .permissionRequest, sessionID: "restart-session",
            toolName: "ExitPlanMode", toolInput: .object(["plan": .string(plan)])
        )
    }

    /// The first app quits while a plan waits; a new one gets the same plan and its answer reaches the hook.
    @Test func aWaitingPlanComesBackAndTakesFeedback() async throws {
        let socket = URL(fileURLWithPath: "/tmp/asura-restart-\(UUID().uuidString.prefix(8)).sock")
        defer { try? FileManager.default.removeItem(at: socket) }
        let first = BridgeServer(socketURL: socket)
        try first.start()

        let command = BridgeCommand.processClaudeHook(payload())
        let answer = runBlocking {
            try BridgeCommandClient(socketURL: socket).sendSurvivingRestart(command, timeout: 20)
        }
        try await Task.sleep(for: .milliseconds(400))
        first.stop()

        let second = BridgeServer(socketURL: socket)
        try second.start()
        defer { second.stop() }
        // The hook gets there first, so the request must also reach an observer that comes later.
        try await Task.sleep(for: .milliseconds(1_800))
        let observer = LocalBridgeClient(socketURL: socket)
        let events = try observer.connect()
        defer { observer.disconnect() }
        try await observer.send(.registerClient(role: .observer))

        var state = SessionState()
        for try await event in events {
            state.apply(event)
            if case .permissionRequested = event { break }
        }
        #expect(state.session(id: "restart-session")?.permissionRequest?.plan == plan)

        let resolution = PermissionResolution.deny(message: "Add tests", interrupt: false)
        state.resolvePermission(sessionID: "restart-session", resolution: resolution)
        #expect(state.session(id: "restart-session")?.phase == .running)
        try await observer.send(.resolvePermission(sessionID: "restart-session", resolution: resolution))

        let response = try await answer.value
        #expect(response == .claudeHookDirective(.permissionRequest(.deny(message: "Add tests", interrupt: false))))
    }

    @Test func anAppThatIsNotRunningFailsAtOnce() {
        let start = Date.now
        #expect(throws: BridgeTransportError.self) {
            try BridgeCommandClient(socketURL: URL(fileURLWithPath: "/tmp/asura-nobody.sock"))
                .sendSurvivingRestart(.processClaudeHook(payload()), timeout: 5)
        }
        #expect(Date.now.timeIntervalSince(start) < 1)
    }

    /// Parallel commands and helper agents share the session. One of them finishing must not
    /// take away the buttons of the request that still waits; the asked tool itself finishing must.
    @Test(arguments: [("other", true), ("asked", false)])
    func onlyTheAskedToolSettlesItsRequest(finished: String, staysOpen: Bool) async throws {
        let socket = URL(fileURLWithPath: "/tmp/asura-parallel-\(UUID().uuidString.prefix(8)).sock")
        defer { try? FileManager.default.removeItem(at: socket) }
        let server = BridgeServer(socketURL: socket)
        try server.start()
        defer { server.stop() }

        func payload(_ event: ClaudeHookEventName, _ id: String) -> ClaudeHookPayload {
            ClaudeHookPayload(
                cwd: "/tmp/project", hookEventName: event, sessionID: "parallel", toolName: "Bash",
                toolInput: .object(["command": .string(id)]),
                // Claude leaves the ID out of permission requests.
                toolUseID: event == .permissionRequest ? nil : id
            )
        }
        let client = BridgeCommandClient(socketURL: socket)
        for id in ["asked", "other"] { _ = try client.send(.processClaudeHook(payload(.preToolUse, id)), timeout: 5) }
        let request = BridgeCommand.processClaudeHook(payload(.permissionRequest, "asked"))
        let observer = LocalBridgeClient(socketURL: socket)
        let events = try observer.connect()
        defer { observer.disconnect() }
        try await observer.send(.registerClient(role: .observer))
        let answer = runBlocking { try? BridgeCommandClient(socketURL: socket).send(request, timeout: 20) }
        for try await event in events {
            if case .permissionRequested = event { break }
        }
        _ = try client.send(.processClaudeHook(payload(.postToolUse, finished)), timeout: 5)
        _ = try client.send(.resolvePermission(sessionID: "parallel", resolution: .allowOnce()), timeout: 5)

        let isAnswered = if case .claudeHookDirective(.permissionRequest(.allow)) = try await answer.value { true } else { false }
        #expect(isAnswered == staysOpen)
    }
}
