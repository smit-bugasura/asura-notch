import Foundation

extension BridgeServer {
    func handleClaudeHook(_ hookPayload: ClaudeHookPayload, from clientID: UUID) {
        var payload = hookPayload
        let typedPrompt = payload.prompt?
            .replacingOccurrences(of: ClaudeTranscriptDiscovery.untypedText, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        payload.prompt = typedPrompt?.isEmpty == true ? nil : typedPrompt

        // Subagent processes fire their own hooks with agentID set.
        // The parent session already receives SubagentStart/SubagentStop events,
        // so we suppress subagent hooks to avoid creating duplicate sessions.
        if payload.agentID != nil,
           payload.hookEventName != .subagentStart,
           payload.hookEventName != .subagentStop {
            send(.response(.acknowledged), to: clientID)
            return
        }

        reconcileCompletedClaudeSubagents(for: payload)

        // On every event from the parent session, opportunistically clean up
        // subagents whose SubagentStop and task notification were never received.
        cleanUpStaleSubagents(forSession: payload.sessionID)

        switch payload.hookEventName {
        case .sessionStart:
            clearStaleClaudeInteractionIfNeeded(for: payload.sessionID)
            emit(claudeSessionStarted(for: payload))
            send(.response(.acknowledged), to: clientID)

        case .userPromptSubmit:
            clearStaleClaudeInteractionIfNeeded(for: payload.sessionID)
            ensureClaudeSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            synchronizeClaudeMetadata(for: payload)
            emitActivity(payload.sessionID, summary: payload.promptPreview.map { "Prompt: \($0)" } ?? payload.implicitStartSummary)
            send(.response(.acknowledged), to: clientID)

        case .preToolUse:
            ensureClaudeSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            synchronizeClaudeMetadata(for: payload)
            pendingClaudeToolContexts[payload.permissionCorrelationKey] = PendingClaudeToolContext(
                sessionID: payload.sessionID,
                toolUseID: payload.toolUseID
            )

            // Cache Agent tool description for upcoming subagentStart
            if payload.toolName == "Agent",
               case let .object(obj) = payload.toolInput,
               case let .string(desc) = obj["description"],
               !desc.isEmpty {
                pendingAgentDescriptions[payload.sessionID] = desc
            }

            // Capture task creation/updates from TaskCreate, TaskUpdate tools
            if let toolName = payload.toolName,
               case let .object(obj) = payload.toolInput {
                if toolName == "TaskCreate" {
                    let tempID = updateTask(from: obj, toolName: toolName, sessionID: payload.sessionID)
                    if let tempID, let toolUseID = payload.toolUseID {
                        pendingTaskCreations[toolUseID] = PendingTaskCreation(
                            sessionID: payload.sessionID,
                            tempID: tempID
                        )
                    }
                } else if toolName == "TaskUpdate" {
                    _ = updateTask(from: obj, toolName: toolName, sessionID: payload.sessionID)
                }
            }

            let summary = payload.toolName.map { "Running \($0)" } ?? "Running \(payload.resolvedAgentTool.displayName) tool"
            emitActivity(payload.sessionID, summary: payload.toolInputPreview.map { "\(summary): \($0)" } ?? summary)
            send(.response(.acknowledged), to: clientID)

        case .permissionRequest:
            ensureClaudeSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            synchronizeClaudeMetadata(for: payload)

            if let prompt = payload.questionPrompt {
                let event = AgentEvent.questionAsked(
                    QuestionAsked(
                        sessionID: payload.sessionID,
                        prompt: prompt,
                        timestamp: .now
                    )
                )
                ask(
                    PendingClaudeInteraction(clientID: clientID, kind: .question(payload, prompt), event: event),
                    for: payload.sessionID, in: \.pendingClaudeInteractions
                )
            } else {
                let suggestions = payload.permissionSuggestions ?? []

                let event = AgentEvent.permissionRequested(
                    PermissionRequested(
                        sessionID: payload.sessionID,
                        request: PermissionRequest(
                            title: payload.permissionRequestTitle,
                            summary: payload.permissionRequestSummary,
                            affectedPath: payload.permissionAffectedPath,
                            primaryActionTitle: "Allow Once",
                            secondaryActionTitle: "Deny",
                            toolName: payload.toolName,
                            toolUseID: claudeToolUseID(for: payload),
                            suggestedUpdates: suggestions,
                            change: FileChange(
                                toolName: payload.toolName,
                                input: payload.toolInput,
                                previousContent: payload.previousFileContent,
                                // Remote hooks do not look, so a Write there may hide an old file.
                                fileExists: payload.fileExists ?? true
                            ),
                            plan: payload.planText
                        ),
                        timestamp: .now
                    )
                )
                ask(
                    PendingClaudeInteraction(clientID: clientID, kind: .permission(payload), event: event),
                    for: payload.sessionID, in: \.pendingClaudeInteractions
                )
            }

        case .postToolUse:
            clearClaudeInteraction(settledBy: payload)
            ensureClaudeSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            synchronizeClaudeMetadata(for: payload)
            pendingClaudeToolContexts.removeValue(forKey: payload.permissionCorrelationKey)

            // After TaskCreate completes, update the temporary ID with the real task_id from the response
            if payload.toolName == "TaskCreate",
               let toolUseID = payload.toolUseID,
               let pending = pendingTaskCreations.removeValue(forKey: toolUseID) {
                replaceTaskID(
                    sessionID: payload.sessionID,
                    tempID: pending.tempID,
                    response: payload.toolResponse
                )
            }

            let summary = {
                if payload.toolName == "AskUserQuestion" {
                    return "\(payload.resolvedAgentTool.displayName) captured your answers."
                }

                if let preview = payload.toolResponsePreview,
                   let toolName = payload.toolName {
                    return "\(toolName) finished: \(preview)"
                }

                if let toolName = payload.toolName {
                    return "\(toolName) finished."
                }

                return payload.implicitStartSummary
            }()

            emitActivity(payload.sessionID, summary: summary)
            send(.response(.acknowledged), to: clientID)

        case .postToolUseFailure:
            clearClaudeInteraction(settledBy: payload)
            ensureClaudeSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            synchronizeClaudeMetadata(for: payload)
            pendingClaudeToolContexts.removeValue(forKey: payload.permissionCorrelationKey)

            emitActivity(
                payload.sessionID,
                summary: payload.error ?? "\(payload.resolvedAgentTool.displayName) tool failed.",
                phase: payload.isInterrupt == true ? .completed : .running
            )
            send(.response(.acknowledged), to: clientID)

        case .permissionDenied:
            clearClaudeInteraction(settledBy: payload)
            ensureClaudeSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            synchronizeClaudeMetadata(for: payload)

            // Auto mode turned one tool down. Claude carries on; `Stop` ends the turn.
            emitActivity(payload.sessionID, summary: payload.error ?? "\(payload.resolvedAgentTool.displayName) permission was denied.")
            send(.response(.acknowledged), to: clientID)

        case .notification:
            ensureClaudeSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            synchronizeClaudeMetadata(for: payload)

            let currentPhase = localState.session(id: payload.sessionID)?.phase ?? .completed
            let notificationPhase: SessionPhase
            if payload.isIdleNotification {
                notificationPhase = .completed
            } else {
                // Notifications are informational — never escalate phase to running.
                notificationPhase = currentPhase
            }

            emitActivity(payload.sessionID, summary: payload.notificationPreview ?? payload.implicitStartSummary, phase: notificationPhase)
            send(.response(.acknowledged), to: clientID)

        case .stop:
            clearStaleClaudeInteractionIfNeeded(for: payload.sessionID)
            ensureClaudeSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            synchronizeClaudeMetadata(for: payload)

            // Turn is complete — all subagents from this turn must be finished.
            clearAllActiveSubagents(fromSession: payload.sessionID)
            dropPendingClaudeContexts(forSession: payload.sessionID)

            emit(
                .sessionCompleted(
                    SessionCompleted(
                        sessionID: payload.sessionID,
                        summary: payload.lastAssistantMessage ?? payload.assistantMessagePreview ?? "\(payload.resolvedAgentTool.displayName) completed the turn.",
                        timestamp: .now,
                        isInterrupt: payload.isInterrupt
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .stopFailure:
            clearStaleClaudeInteractionIfNeeded(for: payload.sessionID)
            ensureClaudeSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            synchronizeClaudeMetadata(for: payload)

            // Turn failed — all subagents from this turn must be finished.
            clearAllActiveSubagents(fromSession: payload.sessionID)
            dropPendingClaudeContexts(forSession: payload.sessionID)

            emit(
                .sessionCompleted(
                    SessionCompleted(
                        sessionID: payload.sessionID,
                        summary: payload.error ?? payload.lastAssistantMessage ?? payload.assistantMessagePreview ?? "\(payload.resolvedAgentTool.displayName) failed to finish the turn.",
                        timestamp: .now,
                        isInterrupt: payload.isInterrupt,
                        isFailure: payload.isInterrupt != true
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case .subagentStart:
            ensureClaudeSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            synchronizeClaudeMetadata(for: payload)

            if let agentID = payload.agentID {
                let desc = pendingAgentDescriptions.removeValue(forKey: payload.sessionID)
                addSubagent(
                    ClaudeSubagentInfo(
                        agentID: agentID,
                        agentType: payload.agentType,
                        taskDescription: desc,
                        startedAt: .now
                    ),
                    toSession: payload.sessionID
                )
            }

            let summary = payload.agentType.map { "Started \($0) subagent." } ?? "Started \(payload.resolvedAgentTool.displayName) subagent."
            emitActivity(payload.sessionID, summary: summary)
            send(.response(.acknowledged), to: clientID)

        case .subagentStop:
            ensureClaudeSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            let sessionWasAlreadyCompleted = localState.session(id: payload.sessionID)?.phase == .completed
            if !sessionWasAlreadyCompleted {
                synchronizeClaudeMetadata(for: payload)
            }

            if let agentID = payload.agentID {
                removeSubagents(agentIDs: [agentID], fromSession: payload.sessionID)
            }

            if sessionWasAlreadyCompleted {
                send(.response(.acknowledged), to: clientID)
                return
            }

            let summary = payload.lastAssistantMessage ?? payload.assistantMessagePreview
                ?? payload.agentType.map { "Finished \($0) subagent." }
                ?? "Finished \(payload.resolvedAgentTool.displayName) subagent."
            emitActivity(payload.sessionID, summary: summary)
            send(.response(.acknowledged), to: clientID)

        case .preCompact:
            ensureClaudeSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            synchronizeClaudeMetadata(for: payload)

            emitActivity(payload.sessionID, summary: "\(payload.resolvedAgentTool.displayName) is compacting the conversation.")
            send(.response(.acknowledged), to: clientID)

        case .sessionEnd:
            clearStaleClaudeInteractionIfNeeded(for: payload.sessionID)
            ensureClaudeSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            synchronizeClaudeMetadata(for: payload)

            // Session is ending — clean up any lingering subagents.
            clearAllActiveSubagents(fromSession: payload.sessionID)
            dropPendingClaudeContexts(forSession: payload.sessionID)

            emit(
                .sessionCompleted(
                    SessionCompleted(
                        sessionID: payload.sessionID,
                        summary: "\(payload.resolvedAgentTool.displayName) session ended.",
                        timestamp: .now,
                        isInterrupt: true,
                        isSessionEnd: true
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)
        }
    }

    /// Parallel tools and subagents report under the same session, so a finished tool only
    /// settles the request that asked for it. A request answered elsewhere in another way
    /// goes when Claude ends its hook.
    private func clearClaudeInteraction(settledBy payload: ClaudeHookPayload) {
        let settled = pendingClaudeInteractions[payload.sessionID]?.first { interaction in
            let asked = switch interaction.kind {
            case let .permission(request), let .question(request, _): request
            }
            if let askedID = claudeToolUseID(for: asked), let finishedID = payload.toolUseID {
                return askedID == finishedID
            }
            return asked.permissionCorrelationKey == payload.permissionCorrelationKey
        }
        guard let settled else { return }

        if settle(settled.clientID, for: payload.sessionID, in: \.pendingClaudeInteractions) {
            emitResolved(payload.sessionID, summary: "Approval was handled outside Asura Notch.")
        }
    }

    private func clearStaleClaudeInteractionIfNeeded(for sessionID: String) {
        guard pendingClaudeInteractions.removeValue(forKey: sessionID) != nil else {
            return
        }

        emitResolved(sessionID, summary: "Approval was handled outside Asura Notch.")
    }

    private func ensureClaudeSessionExists(for payload: ClaudeHookPayload) {
        guard !hasSession(id: payload.sessionID) else {
            return
        }

        emit(claudeSessionStarted(for: payload))
    }

    func claudeSessionStarted(for payload: ClaudeHookPayload) -> AgentEvent {
        .sessionStarted(
            SessionStarted(
                sessionID: payload.sessionID,
                title: payload.sessionTitle,
                tool: payload.resolvedAgentTool,
                origin: .live,
                initialPhase: .completed,
                summary: payload.implicitStartSummary,
                timestamp: .now,
                jumpTarget: payload.defaultJumpTarget,
                claudeMetadata: payload.defaultClaudeMetadata.isEmpty ? nil : payload.defaultClaudeMetadata,
                isRemote: payload.remote == true
            )
        )
    }

    private func synchronizeClaudeMetadata(for payload: ClaudeHookPayload) {
        guard let existingSession = localState.session(id: payload.sessionID) else {
            return
        }

        let mergedMetadata = mergedClaudeMetadata(
            existing: existingSession.claudeMetadata,
            update: payload.defaultClaudeMetadata,
            hookEventName: payload.hookEventName
        )
        guard !mergedMetadata.isEmpty else {
            return
        }

        guard existingSession.claudeMetadata != mergedMetadata else {
            return
        }

        emitClaudeMetadata(mergedMetadata, for: payload.sessionID)
    }

    private func mergedClaudeMetadata(
        existing: ClaudeSessionMetadata?,
        update: ClaudeSessionMetadata,
        hookEventName: ClaudeHookEventName
    ) -> ClaudeSessionMetadata {
        ClaudeSessionMetadata(
            transcriptPath: update.transcriptPath ?? existing?.transcriptPath,
            conversationName: update.conversationName ?? existing?.conversationName,
            initialUserPrompt: existing?.initialUserPrompt ?? update.initialUserPrompt ?? update.lastUserPrompt,
            lastUserPrompt: update.lastUserPrompt ?? existing?.lastUserPrompt,
            lastAssistantMessage: update.lastAssistantMessage ?? existing?.lastAssistantMessage,
            currentTool: mergedClaudeCurrentTool(
                existing: existing?.currentTool,
                update: update.currentTool,
                hookEventName: hookEventName
            ),
            currentToolInputPreview: mergedClaudeCurrentTool(
                existing: existing?.currentToolInputPreview,
                update: update.currentToolInputPreview,
                hookEventName: hookEventName
            ),
            // A new call never keeps the words of the one before it.
            currentToolSummary: update.currentTool != nil ? update.currentToolSummary : mergedClaudeCurrentTool(
                existing: existing?.currentToolSummary, update: nil, hookEventName: hookEventName
            ),
            editedFile: update.editedFile,
            model: update.model ?? existing?.model,
            startupSource: update.startupSource ?? existing?.startupSource,
            permissionMode: update.permissionMode ?? existing?.permissionMode,
            agentID: hookEventName.isSubagentLifecycle
                ? existing?.agentID
                : update.agentID ?? existing?.agentID,
            agentType: hookEventName.isSubagentLifecycle
                ? existing?.agentType
                : update.agentType ?? existing?.agentType,
            worktreeBranch: update.worktreeBranch ?? existing?.worktreeBranch,
            paysPerUse: update.paysPerUse ?? existing?.paysPerUse,
            activeSubagents: existing?.activeSubagents ?? [],
            activeTasks: existing?.activeTasks ?? []
        )
    }

    /// The running tool, or its input preview, until the tool or the turn ends.
    private func mergedClaudeCurrentTool(
        existing: String?,
        update: String?,
        hookEventName: ClaudeHookEventName
    ) -> String? {
        if let update {
            return update
        }

        switch hookEventName {
        case .postToolUse, .postToolUseFailure, .permissionDenied, .stop, .stopFailure, .sessionEnd:
            return nil
        case .sessionStart, .userPromptSubmit, .preToolUse, .permissionRequest, .notification, .subagentStart, .subagentStop, .preCompact:
            return existing
        }
    }

    func resolvePendingClaudeInteraction(
        sessionID: String,
        resolution: PermissionResolution
    ) {
        guard let pendingInteraction = pendingClaudeInteractions[sessionID]?.first else {
            return
        }
        settle(pendingInteraction.clientID, for: sessionID, in: \.pendingClaudeInteractions)

        let directive: ClaudeHookDirective
        let summary: String
        let phase: SessionPhase

        switch (pendingInteraction.kind, resolution) {
        case let (.permission(payload), .allowOnce(updatedInput, updatedPermissions)):
            let finalInput = updatedInput ?? payload.toolInput
            directive = .permissionRequest(
                .allow(updatedInput: finalInput, updatedPermissions: updatedPermissions)
            )
            summary = payload.toolName.map { "Permission approved for \($0)." } ?? "Permission approved."
            phase = .running

        case let (.permission(payload), .deny(message, interrupt)):
            directive = .permissionRequest(
                .deny(message: message ?? "Permission denied in Asura Notch.", interrupt: interrupt)
            )
            if payload.planText != nil {
                summary = "Plan sent back. \(payload.resolvedAgentTool.displayName) keeps planning."
                phase = .running
            } else {
                summary = message ?? "Permission denied in Asura Notch."
                phase = .completed
            }

        case let (.question(payload, _), .allowOnce(updatedInput, updatedPermissions)):
            let finalInput = updatedInput ?? payload.toolInput
            directive = .permissionRequest(
                .allow(updatedInput: finalInput, updatedPermissions: updatedPermissions)
            )
            summary = "\(payload.resolvedAgentTool.displayName)'s questions were answered."
            phase = .running

        case let (.question(payload, _), .deny(message, interrupt)):
            let fallback = "Declined to answer \(payload.resolvedAgentTool.displayName)'s questions."
            directive = .permissionRequest(
                .deny(message: message ?? fallback, interrupt: interrupt)
            )
            summary = message ?? fallback
            phase = .completed
        }

        if phase == .completed {
            emitCompleted(sessionID, summary: summary)
        } else {
            emitActivity(sessionID, summary: summary, phase: phase)
        }

        send(.response(.claudeHookDirective(directive)), to: pendingInteraction.clientID)
    }

    func resolvePendingClaudeQuestion(
        sessionID: String,
        response: QuestionPromptResponse
    ) {
        guard let pendingInteraction = pendingClaudeInteractions[sessionID]?.first,
              case let .question(payload, prompt) = pendingInteraction.kind else {
            return
        }
        settle(pendingInteraction.clientID, for: sessionID, in: \.pendingClaudeInteractions)

        let updatedInput = mergedClaudeQuestionInput(
            payload: payload,
            prompt: prompt,
            response: response
        )
        let summary = response.displaySummary.isEmpty
            ? "Answered \(payload.resolvedAgentTool.displayName)'s questions."
            : "Answered: \(response.displaySummary)"

        emitActivity(sessionID, summary: summary)

        send(
            .response(
                .claudeHookDirective(
                    .permissionRequest(.allow(updatedInput: updatedInput))
                )
            ),
            to: pendingInteraction.clientID
        )
    }

    private func claudeToolUseID(for payload: ClaudeHookPayload) -> String? {
        payload.toolUseID ?? pendingClaudeToolContexts[payload.permissionCorrelationKey]?.toolUseID
    }

    private func mergedClaudeQuestionInput(
        payload: ClaudeHookPayload,
        prompt: QuestionPrompt,
        response: QuestionPromptResponse
    ) -> ClaudeHookJSONValue {
        let fallbackQuestion = prompt.questions.first?.question

        var answers = response.answers
        if answers.isEmpty,
           let rawAnswer = response.rawAnswer,
           !rawAnswer.isEmpty,
           let fallbackQuestion {
            answers[fallbackQuestion] = rawAnswer
        }

        var annotationsObject: [String: ClaudeHookJSONValue] = [:]
        for key in response.annotations.keys.sorted() {
            guard let annotation = response.annotations[key] else {
                continue
            }

            var object: [String: ClaudeHookJSONValue] = [:]
            if let preview = annotation.preview, !preview.isEmpty {
                object["preview"] = .string(preview)
            }
            if let notes = annotation.notes, !notes.isEmpty {
                object["notes"] = .string(notes)
            }
            if !object.isEmpty {
                annotationsObject[key] = .object(object)
            }
        }

        guard case let .object(existingObject) = payload.toolInput else {
            return .object([
                "answers": .object(answers.mapValues { .string($0) }),
                "annotations": .object(annotationsObject),
            ])
        }

        var updatedObject = existingObject
        updatedObject["answers"] = .object(answers.mapValues { .string($0) })
        if !annotationsObject.isEmpty {
            updatedObject["annotations"] = .object(annotationsObject)
        }

        return .object(updatedObject)
    }
}

private extension ClaudeHookEventName {
    var isSubagentLifecycle: Bool {
        self == .subagentStart || self == .subagentStop
    }
}
