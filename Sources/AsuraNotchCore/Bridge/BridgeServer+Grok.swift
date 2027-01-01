import Foundation

extension BridgeServer {
    func handleGrokHook(_ payload: GrokHookPayload) {
        // SessionStart always re-opens; every other event ignores ended sessions
        // so late hooks cannot rewrite phase/summary after SessionEnd.
        if payload.hookEventName != .sessionStart,
           localState.session(id: payload.sessionID)?.isSessionEnded == true {
            return
        }

        switch payload.hookEventName {
        case .sessionStart:
            emit(
                .sessionStarted(
                    SessionStarted(
                        sessionID: payload.sessionID,
                        title: payload.sessionTitle,
                        tool: .grokBuild,
                        origin: .live,
                        initialPhase: .completed,
                        summary: payload.implicitSummary,
                        timestamp: .now,
                        jumpTarget: payload.defaultJumpTarget
                    )
                )
            )

        case .userPromptSubmit:
            ensureGrokSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            emitActivity(payload.sessionID, summary: payload.implicitSummary)

        case .preToolUse:
            // Fire-and-forget: Grok fails open without a decision on stdout.
            ensureGrokSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            emitActivity(payload.sessionID, summary: payload.implicitSummary)

        // PermissionDenied fires for both a user Reject (a StopCancelled with
        // permission_rejected follows) and a configured PolicyDeny rule (the
        // model is told the tool was skipped and keeps working), so it must
        // not settle the turn on its own.
        case .postToolUse, .subagentStart, .subagentStop, .preCompact, .postCompact, .permissionDenied:
            ensureGrokSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            let currentPhase = localState.session(id: payload.sessionID)?.phase ?? .running
            emitActivity(payload.sessionID, summary: payload.implicitSummary, phase: currentPhase == .completed ? .completed : .running)

        case .notification:
            ensureGrokSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            let currentPhase = localState.session(id: payload.sessionID)?.phase ?? .running
            if payload.isIdlePromptNotification {
                // `idle_prompt` is Grok's backstop for turns that reported none
                // of the Stop-family events: settle a still-running session.
                // Once already completed, leave the Stop summary untouched.
                if currentPhase != .completed {
                    emitCompleted(payload.sessionID, summary: payload.implicitSummary)
                }
            } else {
                emitActivity(payload.sessionID, summary: payload.implicitSummary, phase: currentPhase == .completed ? .completed : .running)
            }

        case .postToolUseFailure, .stopFailure:
            ensureGrokSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            emitActivity(payload.sessionID, summary: payload.implicitSummary, phase: .completed)

        case .stop:
            ensureGrokSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            // Ignore observe-only session-end Stop fires (reason != end_turn).
            if payload.isGenuineTurnStop {
                emitCompleted(payload.sessionID, summary: payload.implicitSummary)
            }

        case .stopCancelled:
            // Fires *instead of* Stop when a turn ends without completing
            // (user interrupt, declined permission, --max-turns, no-progress
            // bail-out). Settle the turn like a genuine Stop. A cancellation
            // the user caused is flagged as an interrupt so the island does
            // not pop for something they just did; a runtime bail-out
            // (`cancelledBy == "runtime"`, e.g. max turns) is worth surfacing.
            ensureGrokSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            emit(
                .sessionCompleted(
                    SessionCompleted(
                        sessionID: payload.sessionID,
                        summary: payload.implicitSummary,
                        timestamp: .now,
                        isInterrupt: payload.isUserInitiatedCancellation
                    )
                )
            )

        case .sessionEnd:
            ensureGrokSessionExists(for: payload)
            synchronizeJumpTarget(payload.defaultJumpTarget, for: payload.sessionID)
            emit(
                .sessionCompleted(
                    SessionCompleted(
                        sessionID: payload.sessionID,
                        summary: payload.implicitSummary,
                        timestamp: .now,
                        isInterrupt: true,
                        isSessionEnd: true
                    )
                )
            )
        }
    }

    /// Ensures a Grok session row exists for non-`SessionStart` events.
    ///
    /// Policy: if a session with this ID already exists — including after
    /// `SessionEnd` — do **not** recreate it from tool/prompt/stop events.
    /// Only `SessionStart` (which always emits `sessionStarted`) may re-open
    /// an ended session. This prevents late hooks or process-liveness churn
    /// from resurrecting terminated sessions.
    private func ensureGrokSessionExists(for payload: GrokHookPayload) {
        if localState.session(id: payload.sessionID) != nil {
            return
        }

        emit(
            .sessionStarted(
                SessionStarted(
                    sessionID: payload.sessionID,
                    title: payload.sessionTitle,
                    tool: .grokBuild,
                    origin: .live,
                    initialPhase: .completed,
                    summary: payload.implicitSummary,
                    timestamp: .now,
                    jumpTarget: payload.defaultJumpTarget
                )
            )
        )
    }
}
