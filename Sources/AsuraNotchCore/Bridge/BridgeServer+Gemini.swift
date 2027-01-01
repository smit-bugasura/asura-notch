import Foundation

extension BridgeServer {
    func handleGeminiHook(_ payload: GeminiHookPayload) {
        switch payload.hookEventName {
        case .sessionStart:
            emit(
                .sessionStarted(
                    SessionStarted(
                        sessionID: payload.sessionID,
                        title: payload.sessionTitle,
                        tool: .geminiCLI,
                        origin: .live,
                        initialPhase: .completed,
                        summary: payload.implicitSummary,
                        timestamp: .now,
                        jumpTarget: payload.defaultJumpTarget,
                        geminiMetadata: payload.defaultGeminiMetadata.isEmpty ? nil : payload.defaultGeminiMetadata
                    )
                )
            )

        case .beforeAgent:
            ensureGeminiSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            synchronizeGeminiMetadata(for: payload)
            emitActivity(payload.sessionID, summary: payload.implicitSummary)

        case .afterAgent:
            ensureGeminiSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            synchronizeGeminiMetadata(for: payload)
            emitCompleted(payload.sessionID, summary: payload.implicitSummary)

        case .sessionEnd:
            ensureGeminiSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            synchronizeGeminiMetadata(for: payload)
            emit(
                .sessionCompleted(
                    SessionCompleted(
                        sessionID: payload.sessionID,
                        summary: payload.reason.map { "Gemini CLI session ended: \($0)." } ?? payload.implicitSummary,
                        timestamp: .now,
                        isInterrupt: true,
                        isSessionEnd: true
                    )
                )
            )

        case .notification:
            ensureGeminiSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            synchronizeGeminiMetadata(for: payload)

            let currentPhase = localState.session(id: payload.sessionID)?.phase ?? .completed
            emitActivity(payload.sessionID, summary: payload.notificationSummary, phase: currentPhase)
        }
    }

    private func ensureGeminiSessionExists(for payload: GeminiHookPayload) {
        guard !hasSession(id: payload.sessionID) else {
            return
        }

        emit(
            .sessionStarted(
                SessionStarted(
                    sessionID: payload.sessionID,
                    title: payload.sessionTitle,
                    tool: .geminiCLI,
                    origin: .live,
                    initialPhase: .completed,
                    summary: payload.hookEventName == .notification ? payload.notificationSummary : payload.implicitSummary,
                    timestamp: .now,
                    jumpTarget: payload.defaultJumpTarget,
                    geminiMetadata: payload.defaultGeminiMetadata.isEmpty ? nil : payload.defaultGeminiMetadata
                )
            )
        )
    }

    private func synchronizeGeminiMetadata(for payload: GeminiHookPayload) {
        guard let existingSession = localState.session(id: payload.sessionID) else {
            return
        }

        let update = payload.defaultGeminiMetadata
        let merged = GeminiSessionMetadata(
            transcriptPath: update.transcriptPath ?? existingSession.geminiMetadata?.transcriptPath,
            initialUserPrompt: existingSession.geminiMetadata?.initialUserPrompt ?? update.initialUserPrompt ?? update.lastUserPrompt,
            lastUserPrompt: update.lastUserPrompt ?? existingSession.geminiMetadata?.lastUserPrompt,
            lastAssistantMessage: update.lastAssistantMessage ?? existingSession.geminiMetadata?.lastAssistantMessage,
            lastAssistantMessageBody: update.lastAssistantMessageBody ?? existingSession.geminiMetadata?.lastAssistantMessageBody
        )
        guard !merged.isEmpty else {
            return
        }

        guard existingSession.geminiMetadata != merged else {
            return
        }

        emit(
            .geminiSessionMetadataUpdated(
                GeminiSessionMetadataUpdated(
                    sessionID: payload.sessionID,
                    geminiMetadata: merged,
                    timestamp: .now
                )
            )
        )
    }
}
