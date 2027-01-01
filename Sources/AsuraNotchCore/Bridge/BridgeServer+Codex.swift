import Foundation

extension BridgeServer {
    func handleCodexHook(_ payload: CodexHookPayload, from clientID: UUID) {
        if CodexInternalSessionFilter.isInternalReview(transcriptPath: payload.transcriptPath) {
            send(.response(.acknowledged), to: clientID)
            return
        }

        // Filter out Codex.app internal invocations (e.g. conversation title
        // generation).  These fire hooks but have no transcript file — they're
        // ephemeral API calls, not user-facing sessions.
        if payload.terminalApp == "Codex.app",
           (payload.transcriptPath ?? "").isEmpty {
            send(.response(.acknowledged), to: clientID)
            return
        }

        switch payload.hookEventName {
        case .sessionStart:
            let event = AgentEvent.sessionStarted(
                SessionStarted(
                    sessionID: payload.sessionID,
                    title: payload.sessionTitle,
                    tool: .codex,
                    origin: .live,
                    summary: payload.implicitStartSummary,
                    timestamp: .now,
                    jumpTarget: payload.defaultJumpTarget,
                    codexMetadata: payload.defaultCodexMetadata.isEmpty ? nil : payload.defaultCodexMetadata
                )
            )

            emit(event)
            send(.response(.acknowledged), to: clientID)

        case .userPromptSubmit:
            ensureSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            synchronizeCodexMetadata(for: payload)
            let prompt = payload.prompt ?? payload.promptPreview ?? "User submitted a prompt to Codex."
            emitActivity(payload.sessionID, summary: "Prompt: \(prompt)")
            send(.response(.acknowledged), to: clientID)

        case .preToolUse:
            ensureSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            synchronizeCodexMetadata(for: payload)

            let command = payload.commandPreview ?? "Bash command"

            let approvalEvent = AgentEvent.permissionRequested(
                PermissionRequested(
                    sessionID: payload.sessionID,
                    request: PermissionRequest(
                        title: "Run Bash command",
                        summary: "Codex wants to run a shell command.",
                        affectedPath: payload.commandText ?? command,
                        primaryActionTitle: "Allow",
                        secondaryActionTitle: "Deny"
                    ),
                    timestamp: .now
                )
            )

            ask(
                PendingApproval(clientID: clientID, hookEventName: .preToolUse, event: approvalEvent),
                for: payload.sessionID, in: \.pendingApprovals
            )

        case .permissionRequest:
            ensureSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            synchronizeCodexMetadata(for: payload)

            let approvalEvent = AgentEvent.permissionRequested(
                PermissionRequested(
                    sessionID: payload.sessionID,
                    request: PermissionRequest(
                        title: payload.permissionRequestTitle,
                        summary: payload.permissionRequestSummary,
                        affectedPath: payload.permissionRequestAffectedPath,
                        primaryActionTitle: "Allow",
                        secondaryActionTitle: "Deny",
                        toolName: payload.toolName,
                        toolUseID: payload.toolUseID
                    ),
                    timestamp: .now
                )
            )

            ask(
                PendingApproval(clientID: clientID, hookEventName: .permissionRequest, event: approvalEvent),
                for: payload.sessionID, in: \.pendingApprovals
            )

        case .postToolUse:
            ensureSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            synchronizeCodexMetadata(for: payload)
            let command = payload.commandPreview ?? "Bash command"
            let responsePreview = payload.toolResponsePreview
            let summary = responsePreview.map { "Bash finished: \(command) · \($0)" } ?? "Bash finished: \(command)"

            emitActivity(payload.sessionID, summary: summary)
            send(.response(.acknowledged), to: clientID)

        case .stop:
            // The turn is over. A hook that still waits would hold up the next turn's requests.
            for approval in pendingApprovals.removeValue(forKey: payload.sessionID) ?? [] {
                send(.response(.acknowledged), to: approval.clientID)
            }
            ensureSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            synchronizeCodexMetadata(for: payload)
            let summary = payload.lastAssistantMessage ?? payload.assistantMessagePreview ?? "Codex completed the turn."

            emitCompleted(payload.sessionID, summary: summary)
            send(.response(.acknowledged), to: clientID)
        }
    }

    private func ensureSessionExists(for payload: CodexHookPayload) {
        guard !hasSession(id: payload.sessionID) else {
            return
        }

        emit(
            .sessionStarted(
                SessionStarted(
                    sessionID: payload.sessionID,
                    title: payload.sessionTitle,
                    tool: .codex,
                    origin: .live,
                    summary: payload.implicitStartSummary,
                    timestamp: .now,
                    jumpTarget: payload.defaultJumpTarget,
                    codexMetadata: payload.defaultCodexMetadata.isEmpty ? nil : payload.defaultCodexMetadata
                )
            )
        )
    }

    private func synchronizeCodexMetadata(for payload: CodexHookPayload) {
        guard let existingSession = localState.session(id: payload.sessionID) else {
            return
        }

        let mergedMetadata = mergedCodexMetadata(
            existing: existingSession.codexMetadata,
            update: payload.defaultCodexMetadata,
            hookEventName: payload.hookEventName
        )
        guard !mergedMetadata.isEmpty else {
            return
        }

        guard existingSession.codexMetadata != mergedMetadata else {
            return
        }

        emit(
            .sessionMetadataUpdated(
                SessionMetadataUpdated(
                    sessionID: payload.sessionID,
                    codexMetadata: mergedMetadata,
                    timestamp: .now
                )
            )
        )
    }

    private func mergedCodexMetadata(
        existing: CodexSessionMetadata?,
        update: CodexSessionMetadata,
        hookEventName: CodexHookEventName
    ) -> CodexSessionMetadata {
        CodexSessionMetadata(
            transcriptPath: update.transcriptPath ?? existing?.transcriptPath,
            initialUserPrompt: existing?.initialUserPrompt ?? update.initialUserPrompt ?? update.lastUserPrompt,
            lastUserPrompt: update.lastUserPrompt ?? existing?.lastUserPrompt,
            lastAssistantMessage: update.lastAssistantMessage ?? existing?.lastAssistantMessage,
            currentTool: mergedCurrentTool(
                existing: existing?.currentTool,
                update: update.currentTool,
                hookEventName: hookEventName
            ),
            currentCommandPreview: mergedCurrentTool(
                existing: existing?.currentCommandPreview,
                update: update.currentCommandPreview,
                hookEventName: hookEventName
            )
        )
    }

    /// The running tool, or its input preview, until the tool or the turn ends.
    private func mergedCurrentTool(
        existing: String?,
        update: String?,
        hookEventName: CodexHookEventName
    ) -> String? {
        if let update {
            return update
        }

        switch hookEventName {
        case .userPromptSubmit, .postToolUse, .stop:
            return nil
        case .sessionStart, .preToolUse, .permissionRequest:
            return existing
        }
    }

    func resolvePendingApproval(sessionID: String, resolution: PermissionResolution) {
        guard let pendingApproval = pendingApprovals[sessionID]?.first else {
            return
        }
        settle(pendingApproval.clientID, for: sessionID, in: \.pendingApprovals)

        let response: BridgeResponse
        switch (pendingApproval.hookEventName, resolution) {
        case (.preToolUse, .allowOnce):
            response = .acknowledged
        case let (.preToolUse, .deny(message, _)):
            response = .codexHookDirective(.deny(reason: message ?? "Permission denied in Asura Notch."))
        case (.permissionRequest, .allowOnce):
            response = .codexHookDirective(.permissionRequest(.allow))
        case let (.permissionRequest, .deny(message, _)):
            response = .codexHookDirective(
                .permissionRequest(.deny(message: message ?? "Permission denied in Asura Notch."))
            )
        case (.sessionStart, _), (.postToolUse, _), (.userPromptSubmit, _), (.stop, _):
            assertionFailure("Unexpected Codex hook waiting for permission.")
            response = .acknowledged
        }

        send(.response(response), to: pendingApproval.clientID)
    }
}
