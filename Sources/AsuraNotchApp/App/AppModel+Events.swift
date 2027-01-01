import AsuraNotchCore
import Foundation

/// Applies what the agents report, and decides when the notch opens for it.
extension AppModel {
    func applyTrackedEvent(
        _ event: AgentEvent,
        updateLastActionMessage: Bool = true,
        ingress: TrackedEventIngress = .bridge
    ) {
        if case .sessionHeartbeat = event {
            state.apply(event)
            return
        }

        // Snapshot whether this session was already completed before applying
        // the event. Used to suppress duplicate/stale completion notifications
        // (e.g. rollout watcher re-discovering an old completion on startup,
        // or producing a duplicate sessionCompleted that races with the bridge).
        let wasAlreadyCompleted: Bool = {
            guard case let .sessionCompleted(payload) = event else { return false }
            let previous = state.session(id: payload.sessionID)
            if previous?.tool == .antigravity,
               let completedAt = payload.antigravityMetadata?.turn?.completedAt,
               completedAt != previous?.antigravityMetadata?.turn?.completedAt {
                return false
            }
            return previous?.phase == .completed
        }()

        // Guard: don't let rollout events downgrade a session from completed
        // back to running. The bridge's sessionCompleted is authoritative; the
        // rollout watcher may have read the JSONL before task_complete was
        // flushed, producing a stale activityUpdated(phase: .running).
        if ingress == .rollout,
           case let .activityUpdated(payload) = event,
           payload.phase == .running,
           state.session(id: payload.sessionID)?.phase == .completed {
            return
        }

        // One assignment, because each one redraws the notch and informs the bridge.
        var next = state
        next.apply(event)
        if ingress == .bridge {
            next.reconcileAttachmentStates([event.sessionID: .attached])
            next.markSingleSessionAlive(sessionID: event.sessionID)
        }
        state = next
        extras.track(event, sessions: sessions)
        overlay.reconcileNotchSurfaceAfterStateChange()
        discovery.refreshCodexRolloutTracking()
        overlay.refreshOverlayPlacementIfVisible()
        // Only the file of this agent can have changed.
        switch state.session(id: event.sessionID)?.tool {
        case .codex: discovery.scheduleCodexSessionPersistence()
        case .claudeCode: discovery.scheduleClaudeSessionPersistence()
        case .openCode: discovery.scheduleOpenCodeSessionPersistence()
        case .cursor: discovery.scheduleCursorSessionPersistence()
        case .pi, .ohMyPi: discovery.schedulePiSessionPersistence()
        case .antigravity: discovery.scheduleAntigravitySessionPersistence()
        default: break
        }

        if updateLastActionMessage {
            lastActionMessage = describe(event)
        }

        if let surface = NotchSurface.notificationSurface(for: event) {
            scheduleNotificationSurfacePresentationIfNeeded(
                surface,
                wasAlreadyCompleted: wasAlreadyCompleted,
                ingress: ingress
            )
        }
    }

    static let requestSettlingTime: Duration = .milliseconds(600)

    private func scheduleNotificationSurfacePresentationIfNeeded(
        _ surface: NotchSurface,
        wasAlreadyCompleted: Bool,
        ingress: TrackedEventIngress,
        hasWaited: Bool = false
    ) {
        guard !wasAlreadyCompleted,
              notificationSurfaceIsEligibleForPresentation(surface, ingress: ingress),
              let sessionID = surface.sessionID,
              let session = state.session(id: sessionID),
              // The session that started a helper tells when all the work is done.
              session.phase != .completed || extras.logs.parentSession(of: session) == nil,
              !extras.holdsBack(session) else {
            return
        }

        // T3 Code, the Claude app and others are asked at the same time as Asura, and in
        // auto mode they often answer at once. Only open for a request that still waits.
        if session.phase == .waitingForApproval, !hasWaited {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: Self.requestSettlingTime)
                guard let self, let request = session.permissionRequest,
                      self.state.session(id: sessionID)?.permissionRequest?.id == request.id else { return }
                self.scheduleNotificationSurfacePresentationIfNeeded(
                    surface, wasAlreadyCompleted: false, ingress: ingress, hasWaited: true
                )
            }
            return
        }

        guard suppressFrontmostNotifications else {
            overlay.presentNotificationSurface(surface)
            return
        }

        notificationPresentationTasks[sessionID]?.cancel()
        notificationPresentationTasks[sessionID] = Task { @MainActor [weak self] in
            guard let self else {
                return
            }

            let shouldSuppress = await self.isNotificationSessionAlreadyFrontmost(session)
            guard !Task.isCancelled else { return }
            self.notificationPresentationTasks[sessionID] = nil
            guard !shouldSuppress,
                  self.notificationSurfaceIsEligibleForPresentation(surface, ingress: ingress) else {
                return
            }

            self.overlay.presentNotificationSurface(surface)
        }
    }

    private func notificationSurfaceIsEligibleForPresentation(
        _ surface: NotchSurface,
        ingress: TrackedEventIngress
    ) -> Bool {
        guard let sessionID = surface.sessionID,
              let session = state.session(id: sessionID) else {
            return false
        }

        return (ingress == .bridge || !isResolvingInitialLiveSessions)
            && (notchStatus == .closed || notchOpenReason == .notification)
            && !overlay.shouldPreserveCurrentNotificationSurface(against: surface)
            && surface.matchesCurrentState(of: session)
    }

    private func describe(_ event: AgentEvent) -> String {
        switch event {
        case let .sessionStarted(payload):
            return "Session started: \(payload.title)"
        case let .activityUpdated(payload):
            return payload.summary
        case let .permissionRequested(payload):
            return payload.request.summary
        case let .questionAsked(payload):
            return payload.prompt.title
        case let .sessionCompleted(payload):
            return payload.summary
        case let .jumpTargetUpdated(payload):
            return "Jump target updated to \(payload.jumpTarget.terminalApp)."
        case let .sessionMetadataUpdated(payload):
            if let currentTool = payload.codexMetadata.currentTool {
                return "Codex is running \(currentTool)."
            }

            return payload.codexMetadata.lastAssistantMessage ?? "Codex session metadata updated."
        case let .claudeSessionMetadataUpdated(payload):
            if let currentTool = payload.claudeMetadata.currentTool {
                return "Claude is running \(currentTool)."
            }

            return payload.claudeMetadata.lastAssistantMessage ?? "Claude session metadata updated."
        case let .geminiSessionMetadataUpdated(payload):
            return payload.geminiMetadata.lastAssistantMessage ?? "Gemini session metadata updated."
        case let .openCodeSessionMetadataUpdated(payload):
            if let currentTool = payload.openCodeMetadata.currentTool {
                return "OpenCode is running \(currentTool)."
            }

            return payload.openCodeMetadata.lastAssistantMessage ?? "OpenCode session metadata updated."
        case let .cursorSessionMetadataUpdated(payload):
            if let currentTool = payload.cursorMetadata.currentTool {
                return "Cursor is running \(currentTool)."
            }

            return payload.cursorMetadata.lastAssistantMessage ?? "Cursor session metadata updated."
        case let .piSessionMetadataUpdated(payload):
            if let currentTool = payload.piMetadata.currentTool {
                return "\(state.session(id: payload.sessionID)?.tool.displayName ?? "Pi") is running \(currentTool)."
            }
            return payload.piMetadata.lastAssistantMessage ?? "Pi session metadata updated."
        case let .hermesSessionMetadataUpdated(payload):
            return payload.hermesMetadata.lastAssistantMessage ?? "Hermes session metadata updated."
        case let .sessionHeartbeat(payload):
            return "Heartbeat received for session \(payload.sessionID)."
        case let .actionableStateResolved(payload):
            return "Actionable state resolved for session \(payload.sessionID)."
        }
    }
}
