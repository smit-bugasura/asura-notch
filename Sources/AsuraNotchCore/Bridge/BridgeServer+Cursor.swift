import Foundation

extension BridgeServer {
    /// Dispatches a Cursor hook payload to the appropriate handler based on
    /// the hook event name, managing session lifecycle, metadata, and
    /// permission directives.
    func handleCursorHook(_ payload: CursorHookPayload, from clientID: UUID) {
        switch payload.hookEventName {
        case .beforeSubmitPrompt:
            ensureCursorSessionExists(for: payload)
            synchronizeCursorJumpTarget(for: payload)
            synchronizeCursorMetadata(for: payload)
            let promptSummary = payload.promptPreview
                ?? localState.session(id: payload.sessionID)?.cursorMetadata?.initialUserPrompt
            emitActivity(payload.sessionID, summary: promptSummary.map { "Prompt: \($0)" } ?? payload.implicitStartSummary)
            send(.response(.acknowledged), to: clientID)

        case .beforeShellExecution:
            ensureCursorSessionExists(for: payload)
            synchronizeCursorJumpTarget(for: payload)
            synchronizeCursorMetadata(for: payload)
            let shellSummary = payload.commandPreview.map { "Running: \($0)" } ?? "Running shell command"
            emitActivity(payload.sessionID, summary: shellSummary)
            send(.response(.cursorHookDirective(CursorHookDirective(permission: .allow))), to: clientID)

        case .beforeMCPExecution:
            ensureCursorSessionExists(for: payload)
            synchronizeCursorJumpTarget(for: payload)
            synchronizeCursorMetadata(for: payload)
            let mcpSummary = payload.toolName.map { "Calling \($0)" } ?? "Calling MCP tool"
            emitActivity(payload.sessionID, summary: mcpSummary)
            send(.response(.cursorHookDirective(CursorHookDirective(permission: .allow))), to: clientID)

        case .beforeReadFile:
            ensureCursorSessionExists(for: payload)
            synchronizeCursorJumpTarget(for: payload)
            synchronizeCursorMetadata(for: payload)
            let summary = payload.filePath.map { "Reading \($0)" } ?? "Reading a file"
            emitActivity(payload.sessionID, summary: summary)
            send(.response(.acknowledged), to: clientID)

        case .afterFileEdit:
            ensureCursorSessionExists(for: payload)
            synchronizeCursorJumpTarget(for: payload)
            synchronizeCursorMetadata(for: payload)
            let summary = payload.filePath.map { "Edited \($0)" } ?? "Cursor edited a file"
            emitActivity(payload.sessionID, summary: summary)
            send(.response(.acknowledged), to: clientID)

        case .stop:
            ensureCursorSessionExists(for: payload)
            synchronizeCursorJumpTarget(for: payload)
            synchronizeCursorMetadata(for: payload)
            let stopSummary: String
            switch payload.status {
            case "error":
                stopSummary = "Cursor encountered an error."
            case "aborted":
                stopSummary = "Cursor task was aborted."
            default:
                stopSummary = "Cursor completed the turn."
            }
            emitCompleted(payload.sessionID, summary: stopSummary)
            send(.response(.acknowledged), to: clientID)
        }
    }

    /// Creates a Cursor session if one does not already exist for the given
    /// conversation, or re-creates it if the previous session was marked as
    /// ended (e.g. after a staleness timeout).
    private func ensureCursorSessionExists(for payload: CursorHookPayload) {
        if let existing = localState.session(id: payload.sessionID), !existing.isSessionEnded {
            return
        }

        emit(
            .sessionStarted(
                SessionStarted(
                    sessionID: payload.sessionID,
                    title: payload.sessionTitle,
                    tool: .cursor,
                    origin: .live,
                    initialPhase: .running,
                    summary: payload.implicitStartSummary,
                    timestamp: .now,
                    jumpTarget: payload.defaultJumpTarget,
                    cursorMetadata: payload.defaultCursorMetadata.isEmpty ? nil : payload.defaultCursorMetadata
                )
            )
        )
    }

    private func synchronizeCursorJumpTarget(for payload: CursorHookPayload) {
        let newTarget = payload.defaultJumpTarget
        guard let existing = localState.session(id: payload.sessionID)?.jumpTarget,
              existing != newTarget else {
            return
        }

        emit(
            .jumpTargetUpdated(
                JumpTargetUpdated(
                    sessionID: payload.sessionID,
                    jumpTarget: newTarget,
                    timestamp: .now
                )
            )
        )
    }

    private func synchronizeCursorMetadata(for payload: CursorHookPayload) {
        let existing = localState.session(id: payload.sessionID)?.cursorMetadata
        let update = payload.defaultCursorMetadata
        let clearToolState = payload.hookEventName == .stop

        let resolvedTranscriptPath = update.transcriptPath ?? existing?.transcriptPath

        var initialPrompt = existing?.initialUserPrompt ?? update.initialUserPrompt
        if initialPrompt == nil, let transcriptPath = resolvedTranscriptPath {
            initialPrompt = CursorTranscriptReader.initialUserPrompt(at: transcriptPath)
        }

        let merged = CursorSessionMetadata(
            conversationId: update.conversationId ?? existing?.conversationId,
            generationId: update.generationId ?? existing?.generationId,
            workspaceRoots: update.workspaceRoots ?? existing?.workspaceRoots,
            initialUserPrompt: initialPrompt,
            lastUserPrompt: update.lastUserPrompt ?? existing?.lastUserPrompt ?? initialPrompt,
            lastAssistantMessage: update.lastAssistantMessage ?? existing?.lastAssistantMessage,
            currentTool: clearToolState ? nil : (update.currentTool ?? existing?.currentTool),
            currentToolInputPreview: clearToolState ? nil : (update.currentToolInputPreview ?? existing?.currentToolInputPreview),
            currentCommandPreview: clearToolState ? nil : (update.currentCommandPreview ?? existing?.currentCommandPreview),
            model: update.model ?? existing?.model,
            transcriptPath: resolvedTranscriptPath,
            editedFile: update.editedFile
        )

        guard existing != merged else { return }

        emit(
            .cursorSessionMetadataUpdated(
                CursorSessionMetadataUpdated(
                    sessionID: payload.sessionID,
                    cursorMetadata: merged,
                    timestamp: .now
                )
            )
        )
    }
}
