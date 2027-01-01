import AppKit
import AsuraNotchCore
import Foundation

/// What the user can do with a session.
extension AppModel {
    private static let jumpOverlayDismissLeadTime: Duration = .milliseconds(20)

    func jumpToSession(_ session: AgentSession) {
        guard let jumpTarget = session.jumpTarget,
              jumpTarget.terminalApp.lowercased() != "unknown" else {
            lastActionMessage = "Cannot jump: terminal app is unknown."
            return
        }
        jump(to: jumpTarget)
    }

    private func jump(to jumpTarget: JumpTarget) {
        let shouldDelayForDismissAnimation = isOverlayVisible
        let jumpAction = terminalJumpAction

        overlay.dismissOverlayForJump()
        jumpTask?.cancel()
        jumpTask = Task { [weak self] in
            if shouldDelayForDismissAnimation {
                try? await Task.sleep(for: Self.jumpOverlayDismissLeadTime)
            }

            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try jumpAction(jumpTarget)
                }.value

                guard !Task.isCancelled else {
                    return
                }

                self?.lastActionMessage = result
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else {
                    return
                }

                self?.lastActionMessage = "Jump failed: \(error.localizedDescription)"
            }
        }
    }

    func approvePermission(for sessionID: String, action: ApprovalAction) {
        guard let session = state.session(id: sessionID) else {
            return
        }

        let resolution: PermissionResolution
        let message: String

        switch action {
        case .deny:
            resolution = .deny(message: "Permission denied in Asura Notch.", interrupt: false)
            message = "Denying permission for \(session.title)."
        case .allowOnce:
            resolution = .allowOnce()
            message = "Approving permission for \(session.title)."
        case let .allowWithUpdates(updates):
            resolution = .allowOnce(updatedPermissions: updates)
            message = "Always allowing for \(session.title)."
        case let .feedback(text):
            resolution = .deny(message: text, interrupt: false)
            message = "Sending your feedback to \(session.title)."
        }

        switch action {
        case .allowOnce, .allowWithUpdates:
            extras.confirm(.allowed, for: sessionID, detail: session.permissionRequest?.plan == nil ? session.currentCommandPreviewText : nil)
        case .deny: extras.confirm(.denied, for: sessionID, detail: session.currentCommandPreviewText)
        case let .feedback(text): extras.confirm(.sent, for: sessionID, detail: text)
        }
        state.resolvePermission(sessionID: session.id, resolution: resolution)
        overlay.refreshOverlayPlacementIfVisible()

        send(
            .resolvePermission(sessionID: session.id, resolution: resolution),
            userMessage: message
        )
    }

    func dismissSession(_ sessionID: String) {
        let wasAntigravity = state.session(id: sessionID)?.tool == .antigravity
        state.dismissSession(id: sessionID)
        if wasAntigravity {
            discovery.scheduleAntigravitySessionPersistence()
        }
        overlay.dismissNotificationSurfaceIfPresent(for: sessionID)
    }

    func answerQuestion(for sessionID: String, answer: QuestionPromptResponse) {
        guard let session = state.session(id: sessionID) else {
            return
        }
        if session.tool == .antigravity {
            // Antigravity hooks are fire-and-forget and cannot deliver answers back.
            jumpToSession(session)
            return
        }

        extras.confirm(.answered, for: sessionID)
        state.answerQuestion(sessionID: session.id, response: answer)
        overlay.refreshOverlayPlacementIfVisible()

        send(
            .answerQuestion(sessionID: session.id, response: answer),
            userMessage: "Sending answer for \(session.title)."
        )
    }

    /// Goes out at once, or when the limit is back.
    func replyToSession(_ session: AgentSession, text: String) {
        let waits = extras.messages.blockedUntil(session) != nil
        extras.messages.submit(text, to: session)
        extras.confirm(waits ? .queued : .sent, for: session.id, detail: text)
    }

    private func send(_ command: BridgeCommand, userMessage: String) {
        lastActionMessage = userMessage

        Task { [weak self] in
            guard let self else {
                return
            }

            do {
                try await self.bridgeClient.send(command)
            } catch {
                self.lastActionMessage = "Failed to send bridge command: \(error.localizedDescription)"
            }
        }
    }
}
