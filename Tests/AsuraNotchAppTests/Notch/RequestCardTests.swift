import Foundation
import Testing
@testable import AsuraNotchApp
import AsuraNotchCore

/// A card that asks the user something must not get lost when another session has news.
@MainActor
struct RequestCardTests {
    private func model(isFrontmost: @escaping @Sendable (AgentSession) async -> Bool = { _ in false }) -> AppModel {
        let model = AppModel(isNotificationSessionAlreadyFrontmost: isFrontmost)
        model.isSoundMuted = true
        model.state = SessionState(sessions: ["asks", "works"].map {
            AgentSession(id: $0, title: $0, tool: .claudeCode, attachmentState: .attached, phase: .running, summary: "", updatedAt: .now)
        })
        return model
    }

    private let request = AgentEvent.permissionRequested(PermissionRequested(
        sessionID: "asks", request: PermissionRequest(title: "Edit", summary: "a.swift", affectedPath: "/tmp/a.swift"), timestamp: .now
    ))
    private let news = AgentEvent.sessionCompleted(SessionCompleted(sessionID: "works", summary: "Done", timestamp: .now))

    @Test func newsDoesNotCancelARequestThatIsAboutToShow() async throws {
        // Looking for the front window takes a moment; the other session finishes meanwhile.
        let model = model { session in
            if session.id == "asks" { try? await Task.sleep(for: .milliseconds(600)) }
            return session.id == "works"
        }
        model.applyTrackedEvent(request)
        try await Task.sleep(for: AppModel.requestSettlingTime + .milliseconds(200))
        model.applyTrackedEvent(news)
        for _ in 0..<40 where model.notchStatus == .closed { try await Task.sleep(for: .milliseconds(50)) }

        #expect(model.notchStatus == .opened)
        #expect(model.notchSurface.sessionID == "asks")
    }

    @Test func newsDoesNotCoverARequest() {
        let model = model()
        model.overlay.pointerLocationProvider = { .init(x: -10_000, y: -10_000) }
        model.state.apply(request)
        model.state.apply(news)
        model.notchStatus = .opened
        model.notchOpenReason = .notification
        model.notchSurface = .sessionList(actionableSessionID: "asks")

        #expect(model.overlay.shouldPreserveCurrentNotificationSurface(against: .sessionList(actionableSessionID: "works")))
        // Once it is answered, the news may show.
        model.state.resolvePermission(sessionID: "asks", resolution: .allowOnce())
        #expect(!model.overlay.shouldPreserveCurrentNotificationSurface(against: .sessionList(actionableSessionID: "works")))
    }
}
