import Foundation

extension BridgeServer {
    func handlePiHook(_ payload: PiHookPayload) {
        let displayName = payload.agent.tool.displayName

        switch payload.hookEventName {
        case .sessionStart:
            emit(
                .sessionStarted(
                    piSessionStarted(for: payload, initialPhase: .completed)
                )
            )

        case .heartbeat:
            if localState.session(id: payload.sessionID)?.isSessionEnded == true {
                return
            }
            ensurePiSessionExists(for: payload, initialPhase: .completed)
            emit(
                .sessionHeartbeat(
                    SessionHeartbeat(
                        sessionID: payload.sessionID,
                        timestamp: .now,
                        recoverySession: piSessionStarted(
                            for: payload,
                            initialPhase: .completed
                        )
                    )
                )
            )

        case .userPromptSubmit:
            ensurePiSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            synchronizePiMetadata(for: payload)
            emitActivity(payload.sessionID, summary: payload.promptPreview.map { "Prompt: \($0)" } ?? payload.implicitStartSummary)

        case .preToolUse:
            ensurePiSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            synchronizePiMetadata(for: payload)
            let summary = payload.toolName.map { "Running \($0)" } ?? "Running \(displayName) tool"
            emitActivity(payload.sessionID, summary: payload.toolInputPreview.map { "\(summary): \($0)" } ?? summary)

        case .postToolUse:
            ensurePiSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            synchronizePiMetadata(for: payload)
            emitActivity(payload.sessionID, summary: payload.toolName.map { "\($0) finished." } ?? "\(displayName) tool finished.")

        case .stop:
            ensurePiSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            synchronizePiMetadata(for: payload)
            emitCompleted(payload.sessionID, summary: payload.assistantMessagePreview ?? "\(displayName) completed the turn.")

        case .sessionEnd:
            ensurePiSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            synchronizePiMetadata(for: payload)
            emit(
                .sessionCompleted(
                    SessionCompleted(
                        sessionID: payload.sessionID,
                        summary: "\(displayName) session ended.",
                        timestamp: .now,
                        isInterrupt: true,
                        isSessionEnd: true
                    )
                )
            )
        }
    }

    private func piSessionStarted(
        for payload: PiHookPayload,
        initialPhase: SessionPhase
    ) -> SessionStarted {
        SessionStarted(
            sessionID: payload.sessionID,
            title: payload.sessionTitle,
            tool: payload.agent.tool,
            origin: .live,
            initialPhase: initialPhase,
            summary: payload.implicitStartSummary,
            timestamp: .now,
            jumpTarget: payload.defaultJumpTarget,
            piMetadata: payload.defaultPiMetadata.isEmpty ? nil : payload.defaultPiMetadata
        )
    }

    private func ensurePiSessionExists(
        for payload: PiHookPayload,
        initialPhase: SessionPhase = .running
    ) {
        guard !hasSession(id: payload.sessionID) else { return }
        emit(
            .sessionStarted(
                piSessionStarted(for: payload, initialPhase: initialPhase)
            )
        )
    }

    private func synchronizePiMetadata(for payload: PiHookPayload) {
        guard let existingSession = localState.session(id: payload.sessionID) else { return }
        let existing = existingSession.piMetadata
        let update = payload.defaultPiMetadata
        let clearsTool = payload.hookEventName == .postToolUse
            || payload.hookEventName == .stop
            || payload.hookEventName == .sessionEnd
        let merged = PiSessionMetadata.merged(
            existing: existing,
            update: update,
            clearsCurrentTool: clearsTool
        )
        guard !merged.isEmpty, existing != merged else { return }
        emit(
            .piSessionMetadataUpdated(
                PiSessionMetadataUpdated(
                    sessionID: payload.sessionID,
                    piMetadata: merged,
                    timestamp: .now
                )
            )
        )
    }
}
