import Foundation

extension BridgeServer {
    private struct AntigravityReplyRequest: Sendable {
        let token: UUID
        let surface: AntigravitySurface
        let conversationID: String
        let suppliedTranscriptPath: String?
        let expectedPrompt: String?
        let correlation: AntigravityReplyReader.Correlation
    }

    func handleAntigravityHook(_ payload: AntigravityHookPayload) {
        let id = payload.sessionID
        let session = localState.session(id: id)
        let now = Date.now
        let previous = session?.antigravityMetadata
        var turn = previous?.turn ?? AntigravityTurnState()
        let isUnstartedSessionPlaceholder = turn.completedAt == nil
            && session?.summary.hasPrefix("Started Antigravity session") == true
        let completedCard = session?.phase == .completed
            && session?.isSessionEnded != true
            && session?.summary != AntigravityRuntime.disconnectedSummary
            && !isUnstartedSessionPlaceholder
        if completedCard, turn.completedAt == nil {
            turn.completedAt = session?.updatedAt
        }
        if completedCard, turn.completedPrompt == nil {
            turn.completedPrompt = previous?.lastUserPrompt
        }

        var metadata = payload.metadata ?? AntigravitySessionMetadata(surface: payload.surface)
        let incomingPrompt = metadata.lastUserPrompt
        let promptChanged = incomingPrompt.map { newPrompt in
            previous?.lastUserPrompt.map { $0 != newPrompt } ?? false
        } ?? false

        switch payload.event {
        case .sessionStart:
            pendingAntigravityReplies.removeValue(forKey: id)
            metadata.lastUserPrompt = incomingPrompt ?? previous?.lastUserPrompt
            metadata.currentTool = nil
            metadata.currentToolInputPreview = nil
            metadata.lastAssistantMessage = nil
            metadata.lastAssistantMessageBody = nil
            metadata.turn = turn
            emit(.sessionStarted(SessionStarted(
                sessionID: id,
                title: payload.workspaceName,
                tool: .antigravity,
                origin: .live,
                initialPhase: .completed,
                summary: "Started Antigravity session in \(payload.workspaceName).",
                timestamp: now,
                jumpTarget: payload.jumpTarget,
                antigravityMetadata: metadata
            )))

        case .postInvocation:
            if session == nil || session?.isSessionEnded == true {
                turn.startedAt = now
                metadata.lastUserPrompt = incomingPrompt ?? previous?.lastUserPrompt
                metadata.turn = turn
                emit(.sessionStarted(SessionStarted(
                    sessionID: id,
                    title: payload.workspaceName,
                    tool: .antigravity,
                    origin: .live,
                    initialPhase: .running,
                    summary: AntigravityRuntime.workingSummary,
                    timestamp: now,
                    jumpTarget: payload.jumpTarget,
                    antigravityMetadata: metadata
                )))
            } else {
                synchronizeAntigravityJumpTarget(payload, session: session, at: now)
            }

        case .preInvocation:
            pendingAntigravityReplies.removeValue(forKey: id)
            if completedCard || session == nil || session?.isSessionEnded == true || promptChanged || turn.startedAt == nil {
                turn.startedAt = now
                turn.activeExecutionNumber = nil
                turn.firstReplyStepIndex = nil
            }
            turn.activeExecutionNumber = payload.executionNumber ?? turn.activeExecutionNumber
            turn.firstReplyStepIndex = turn.firstReplyStepIndex ?? payload.firstReplyStepIndex

            metadata.lastUserPrompt = incomingPrompt ?? previous?.lastUserPrompt
            metadata.lastAssistantMessage = nil
            metadata.lastAssistantMessageBody = nil
            metadata.currentTool = nil
            metadata.currentToolInputPreview = nil
            metadata.turn = turn

            if session == nil || session?.isSessionEnded == true {
                emit(.sessionStarted(SessionStarted(
                    sessionID: id,
                    title: payload.workspaceName,
                    tool: .antigravity,
                    origin: .live,
                    initialPhase: .running,
                    summary: AntigravityRuntime.workingSummary,
                    timestamp: now,
                    jumpTarget: payload.jumpTarget,
                    antigravityMetadata: metadata
                )))
            } else {
                synchronizeAntigravityJumpTarget(payload, session: session, at: now)
                if session?.phase == .waitingForAnswer {
                    emit(.actionableStateResolved(ActionableStateResolved(
                        sessionID: id,
                        summary: AntigravityRuntime.workingSummary,
                        timestamp: now
                    )))
                }
                emit(.activityUpdated(SessionActivityUpdated(
                    sessionID: id,
                    summary: AntigravityRuntime.workingSummary,
                    phase: .running,
                    timestamp: now,
                    antigravityMetadata: metadata
                )))
            }

        case .preToolUse:
            pendingAntigravityReplies.removeValue(forKey: id)
            if completedCard || session == nil || session?.isSessionEnded == true || promptChanged || turn.startedAt == nil {
                turn.startedAt = now
                turn.activeExecutionNumber = nil
                turn.firstReplyStepIndex = nil
            }
            turn.activeExecutionNumber = payload.executionNumber ?? turn.activeExecutionNumber

            metadata.lastUserPrompt = incomingPrompt ?? previous?.lastUserPrompt
            metadata.lastAssistantMessage = nil
            metadata.lastAssistantMessageBody = nil
            metadata.turn = turn

            let questionPrompt = payload.hitlQuestionPrompt
            let summary = questionPrompt?.title
                ?? payload.toolName.map { "Running \($0)" }
                ?? AntigravityRuntime.workingSummary

            if session == nil || session?.isSessionEnded == true {
                emit(.sessionStarted(SessionStarted(
                    sessionID: id,
                    title: payload.workspaceName,
                    tool: .antigravity,
                    origin: .live,
                    initialPhase: questionPrompt != nil ? .waitingForAnswer : .running,
                    summary: summary,
                    timestamp: now,
                    jumpTarget: payload.jumpTarget,
                    antigravityMetadata: metadata
                )))
            } else {
                synchronizeAntigravityJumpTarget(payload, session: session, at: now)
                if questionPrompt == nil, session?.phase == .waitingForAnswer {
                    emit(.actionableStateResolved(ActionableStateResolved(
                        sessionID: id,
                        summary: summary,
                        timestamp: now
                    )))
                }
                emit(.activityUpdated(SessionActivityUpdated(
                    sessionID: id,
                    summary: summary,
                    phase: questionPrompt != nil ? .waitingForAnswer : .running,
                    timestamp: now,
                    antigravityMetadata: metadata
                )))
            }

            if let questionPrompt {
                emit(.questionAsked(QuestionAsked(
                    sessionID: id,
                    prompt: questionPrompt,
                    timestamp: now
                )))
            }

        case .postToolUse:
            guard let existing = session, !existing.isSessionEnded else { return }
            synchronizeAntigravityJumpTarget(payload, session: existing, at: now)
            metadata.lastUserPrompt = incomingPrompt ?? previous?.lastUserPrompt
            metadata.currentTool = nil
            metadata.currentToolInputPreview = nil
            metadata.lastAssistantMessage = previous?.lastAssistantMessage
            metadata.lastAssistantMessageBody = previous?.lastAssistantMessageBody
            metadata.turn = turn

            if existing.phase == .waitingForAnswer {
                emit(.actionableStateResolved(ActionableStateResolved(
                    sessionID: id,
                    summary: AntigravityRuntime.workingSummary,
                    timestamp: now
                )))
            }
            if existing.phase != .completed {
                let summary = payload.errorMessage.map { "Tool failed: \($0)" }
                    ?? AntigravityRuntime.workingSummary
                emit(.activityUpdated(SessionActivityUpdated(
                    sessionID: id,
                    summary: summary,
                    phase: .running,
                    timestamp: now,
                    antigravityMetadata: metadata
                )))
            }

        case .stop:
            guard payload.fullyIdle != nil || payload.hasExplicitTerminalFailure,
                  antigravityStopMatchesTurn(
                      payload,
                      turn: turn,
                      completedCard: completedCard,
                      currentPrompt: previous?.lastUserPrompt,
                      incomingPrompt: incomingPrompt
                  ) else {
                return
            }

            let finished = payload.fullyIdle == true
                || (payload.fullyIdle == nil && payload.hasExplicitTerminalFailure)

            if !finished {
                // Record turn evidence when a background-work Stop resumes a
                // restored or missed-start card so the subsequent idle Stop matches.
                if completedCard || session == nil || session?.isSessionEnded == true || promptChanged || turn.startedAt == nil {
                    turn.startedAt = now
                    turn.firstReplyStepIndex = nil
                    if promptChanged || completedCard {
                        turn.activeExecutionNumber = nil
                    }
                }
                if let execution = payload.executionNumber {
                    turn.activeExecutionNumber = execution
                }
            }

            metadata.lastUserPrompt = incomingPrompt ?? previous?.lastUserPrompt
            metadata.currentTool = nil
            metadata.currentToolInputPreview = nil
            metadata.lastAssistantMessage = nil
            metadata.lastAssistantMessageBody = nil
            metadata.turn = turn

            if session == nil || session?.isSessionEnded == true {
                emit(.sessionStarted(SessionStarted(
                    sessionID: id,
                    title: payload.workspaceName,
                    tool: .antigravity,
                    origin: .live,
                    initialPhase: .running,
                    summary: finished ? AntigravityRuntime.workingSummary : AntigravityRuntime.backgroundWorkSummary,
                    timestamp: now,
                    jumpTarget: payload.jumpTarget,
                    antigravityMetadata: metadata
                )))
            } else {
                synchronizeAntigravityJumpTarget(payload, session: session, at: now)
                if !finished {
                    if session?.phase == .waitingForAnswer {
                        emit(.actionableStateResolved(ActionableStateResolved(
                            sessionID: id,
                            summary: AntigravityRuntime.backgroundWorkSummary,
                            timestamp: now
                        )))
                    }
                    emit(.activityUpdated(SessionActivityUpdated(
                        sessionID: id,
                        summary: AntigravityRuntime.backgroundWorkSummary,
                        phase: .running,
                        timestamp: now,
                        antigravityMetadata: metadata
                    )))
                }
            }

            if finished {
                pendingAntigravityReplies.removeValue(forKey: id)
                let completionID = UUID()
                let hasTurnHistory = turn.startedAt != nil
                    || turn.firstReplyStepIndex != nil
                    || turn.completedAt != nil
                    || turn.confirmedReplyStepIndex != nil

                var immediateReply: AntigravityReplyReader.Reply?
                var baseline: AntigravityReplyReader.ReadResult = .unreadable

                if payload.canReadCompletedReply {
                    let initialRead = AntigravityReplyReader.read(
                        homeDirectory: antigravityHomeDirectory,
                        surface: payload.surface,
                        conversationID: payload.conversationID,
                        suppliedTranscriptPath: metadata.transcriptPath ?? previous?.transcriptPath,
                        expectedPrompt: metadata.lastUserPrompt,
                        startedAt: turn.startedAt
                    )
                    if hasTurnHistory {
                        let immediateCorrelation = AntigravityReplyReader.Correlation(
                            startedAt: turn.startedAt,
                            firstReplyStepIndex: turn.firstReplyStepIndex,
                            previousCompletion: turn.completedAt,
                            lastConfirmedReplyStepIndex: turn.confirmedReplyStepIndex,
                            previousTurnHadReply: turn.completedReplyStepIndex != nil,
                            baseline: .unreadable
                        )
                        if case let .reply(candidate) = initialRead,
                           immediateCorrelation.accepts(candidate) {
                            immediateReply = candidate
                        }
                    } else {
                        baseline = initialRead
                    }
                }

                completeAntigravityTurn(
                    payload,
                    metadata: metadata,
                    immediateReply: immediateReply,
                    completionID: completionID,
                    at: now
                )

                if payload.canReadCompletedReply, immediateReply == nil {
                    scheduleAntigravityReply(
                        for: payload,
                        transcriptPath: metadata.transcriptPath ?? previous?.transcriptPath,
                        expectedPrompt: metadata.lastUserPrompt,
                        turn: turn,
                        baseline: baseline,
                        completionID: completionID
                    )
                }
            }
        }
    }

    private func antigravityStopMatchesTurn(
        _ payload: AntigravityHookPayload,
        turn: AntigravityTurnState,
        completedCard: Bool,
        currentPrompt: String?,
        incomingPrompt: String?
    ) -> Bool {
        let promptDiffersFromActive = turn.startedAt != nil
            && incomingPrompt != nil
            && currentPrompt != nil
            && incomingPrompt != currentPrompt

        if promptDiffersFromActive {
            // Never let a Stop for an earlier turn hijack a positively identified active execution.
            if let active = turn.activeExecutionNumber {
                guard let incoming = payload.executionNumber, incoming == active else {
                    return false
                }
            }
            // Reject a stale replay from the previously completed prompt unless
            // a strictly higher execution number proves a newer turn completed.
            if let completed = turn.completedExecutionNumber {
                guard let incoming = payload.executionNumber, incoming > completed else {
                    return false
                }
                return true
            }
            if let completedPrompt = turn.completedPrompt, incomingPrompt == completedPrompt {
                return false
            }
            return payload.executionNumber != nil
        }

        let matchesNewPrompt = incomingPrompt.map { prompt in
            guard let completedPrompt = turn.completedPrompt, prompt != completedPrompt else {
                return false
            }
            return turn.startedAt != nil && prompt == currentPrompt
        } ?? false

        if let active = turn.activeExecutionNumber, let incoming = payload.executionNumber {
            guard active == incoming else { return false }
            return turn.completedExecutionNumber != incoming || matchesNewPrompt || incoming == 0
        }

        // Antigravity resets `executionNum` to 0 at the start of every new user turn
        // (only incrementing on Stop-hook continuations within the same turn). Once a
        // live turn has been opened via PreInvocation/PreToolUse (`!completedCard` and
        // `turn.startedAt != nil`) and its prompt matches, accept `executionNum == 0`
        // or omitted execution numbers even when the user repeats the same prompt.
        if !completedCard, turn.startedAt != nil, turn.activeExecutionNumber == nil {
            if let incoming = payload.executionNumber {
                if incoming == 0 {
                    return true
                }
                if let completed = turn.completedExecutionNumber {
                    return incoming > completed || (incoming == completed && matchesNewPrompt)
                }
                return true
            }
            return true
        }

        if let incoming = payload.executionNumber, let completed = turn.completedExecutionNumber {
            return incoming > completed || (incoming == completed && matchesNewPrompt)
        }

        if completedCard {
            // A Stop without an execution number can still identify a new turn
            // whose start hook was missed when its prompt differs from the last completed card.
            return incomingPrompt.map { $0 != turn.completedPrompt } == true && turn.completedPrompt != nil
        }

        if turn.completedAt != nil {
            return matchesNewPrompt
        }
        return true
    }

    private func synchronizeAntigravityJumpTarget(
        _ payload: AntigravityHookPayload,
        session: AgentSession?,
        at timestamp: Date
    ) {
        guard let existingSession = session else { return }
        let merged: JumpTarget
        if payload.surface == .desktop,
           existingSession.jumpTarget?.terminalApp != AntigravityRuntime.desktopAppName {
            merged = payload.jumpTarget
        } else {
            merged = Self.mergeJumpTargetPreservingExistingResolvedFields(
                incoming: payload.jumpTarget,
                existing: existingSession.jumpTarget
            )
        }
        guard existingSession.jumpTarget != merged else { return }
        emit(.jumpTargetUpdated(JumpTargetUpdated(
            sessionID: payload.sessionID,
            jumpTarget: merged,
            timestamp: timestamp
        )))
    }

    private func completeAntigravityTurn(
        _ payload: AntigravityHookPayload,
        metadata: AntigravitySessionMetadata,
        immediateReply: AntigravityReplyReader.Reply?,
        completionID: UUID,
        at timestamp: Date
    ) {
        var completed = metadata
        var turn = completed.turn ?? AntigravityTurnState()
        let preservedStep = turn.confirmedReplyStepIndex
        turn.startedAt = nil
        turn.firstReplyStepIndex = nil
        turn.completedAt = timestamp
        turn.completedTurnID = completionID
        turn.completedExecutionNumber = payload.executionNumber
            ?? turn.activeExecutionNumber
            ?? turn.completedExecutionNumber
        turn.activeExecutionNumber = nil
        turn.completedPrompt = completed.lastUserPrompt
        if let immediateReply {
            completed.lastAssistantMessage = immediateReply.preview
            completed.lastAssistantMessageBody = immediateReply.body
            turn.completedReplyStepIndex = immediateReply.stepIndex
            turn.lastConfirmedReplyStepIndex = immediateReply.stepIndex ?? preservedStep
        } else {
            turn.completedReplyStepIndex = nil
            turn.lastConfirmedReplyStepIndex = preservedStep
        }
        completed.turn = turn
        emit(.sessionCompleted(SessionCompleted(
            sessionID: payload.sessionID,
            summary: payload.completionSummary,
            timestamp: timestamp,
            isInterrupt: payload.isUserCanceled ? true : nil,
            antigravityMetadata: completed
        )))
    }

    private func scheduleAntigravityReply(
        for payload: AntigravityHookPayload,
        transcriptPath: String?,
        expectedPrompt: String?,
        turn: AntigravityTurnState,
        baseline: AntigravityReplyReader.ReadResult,
        completionID: UUID
    ) {
        let correlation = AntigravityReplyReader.Correlation(
            startedAt: turn.startedAt,
            firstReplyStepIndex: turn.firstReplyStepIndex,
            previousCompletion: turn.completedAt,
            lastConfirmedReplyStepIndex: turn.confirmedReplyStepIndex,
            previousTurnHadReply: turn.completedReplyStepIndex != nil,
            baseline: baseline
        )
        let request = AntigravityReplyRequest(
            token: completionID,
            surface: payload.surface,
            conversationID: payload.conversationID,
            suppliedTranscriptPath: transcriptPath,
            expectedPrompt: expectedPrompt,
            correlation: correlation
        )
        pendingAntigravityReplies[payload.sessionID] = request.token
        refreshAntigravityReply(
            request,
            sessionID: payload.sessionID,
            attempt: 1,
            delays: antigravityReplyPollDelays[...]
        )
    }

    private func refreshAntigravityReply(
        _ request: AntigravityReplyRequest,
        sessionID id: String,
        attempt: Int,
        delays: ArraySlice<TimeInterval>
    ) {
        guard let delay = delays.first else {
            pendingAntigravityReplies.removeValue(forKey: id)
            return
        }
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.pendingAntigravityReplies[id] == request.token else { return }
            guard let session = self.localState.session(id: id),
                  !session.isSessionEnded,
                  session.phase == .completed,
                  var turn = session.antigravityMetadata?.turn,
                  turn.completedTurnID == request.token else {
                self.pendingAntigravityReplies.removeValue(forKey: id)
                return
            }

            let readResult = AntigravityReplyReader.read(
                homeDirectory: self.antigravityHomeDirectory,
                surface: request.surface,
                conversationID: request.conversationID,
                suppliedTranscriptPath: request.suppliedTranscriptPath,
                expectedPrompt: request.expectedPrompt,
                startedAt: request.correlation.startedAt
            )
            self.onAntigravityReplyPoll?(attempt)

            guard case let .reply(reply) = readResult,
                  request.correlation.accepts(reply) else {
                self.refreshAntigravityReply(
                    request,
                    sessionID: id,
                    attempt: attempt + 1,
                    delays: delays.dropFirst()
                )
                return
            }

            self.pendingAntigravityReplies.removeValue(forKey: id)
            if let step = reply.stepIndex {
                turn.completedReplyStepIndex = step
                turn.lastConfirmedReplyStepIndex = step
            }
            var metadata = AntigravitySessionMetadata(
                lastAssistantMessage: reply.preview,
                lastAssistantMessageBody: reply.body
            )
            metadata.turn = turn
            self.emit(.activityUpdated(SessionActivityUpdated(
                sessionID: id,
                summary: session.summary,
                phase: .completed,
                timestamp: session.updatedAt,
                antigravityMetadata: metadata
            )))
        }
    }
}
