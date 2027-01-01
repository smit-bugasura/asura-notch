import AsuraNotchCore
import Foundation

/// Tells which session belongs to which running agent.
extension ProcessMonitoringCoordinator {
    // MARK: - Process matching

    func representedCursorProcessKeys(
        sessions: [AgentSession],
        activeProcesses: [ActiveProcessSnapshot]
    ) -> Set<String> {
        var representedProcessKeys: Set<String> = []
        var claimedSessionIDs: Set<String> = []

        for process in activeProcesses {
            guard let processSessionID = process.sessionID,
                  sessions.contains(where: {
                      $0.id == processSessionID
                          || $0.cursorMetadata?.conversationId == processSessionID
                  }) else {
                continue
            }

            representedProcessKeys.insert(processIdentityKey(process))
        }

        for process in activeProcesses {
            let processKey = processIdentityKey(process)
            guard !representedProcessKeys.contains(processKey) else {
                continue
            }

            guard let matchedSession = uniqueTrackedCursorSession(
                for: process,
                sessions: sessions,
                claimedSessionIDs: claimedSessionIDs
            ) else {
                continue
            }

            representedProcessKeys.insert(processKey)
            claimedSessionIDs.insert(matchedSession.id)
        }

        return representedProcessKeys
    }

    func uniqueTrackedCursorSession(
        for process: ActiveProcessSnapshot,
        sessions: [AgentSession],
        claimedSessionIDs: Set<String>
    ) -> AgentSession? {
        let unclaimedSessions = sessions.filter { !claimedSessionIDs.contains($0.id) }
        guard !unclaimedSessions.isEmpty else {
            return nil
        }

        if let processSessionID = process.sessionID {
            let exactMatches = unclaimedSessions.filter {
                $0.id == processSessionID
                    || $0.cursorMetadata?.conversationId == processSessionID
            }
            if exactMatches.count == 1 {
                return exactMatches[0]
            }
        }

        if let terminalTTY = normalizedTTYForMatching(process.terminalTTY) {
            let ttyMatches = unclaimedSessions.filter {
                normalizedTTYForMatching($0.jumpTarget?.terminalTTY) == terminalTTY
            }
            if ttyMatches.count == 1 {
                return ttyMatches[0]
            }
            if ttyMatches.count > 1,
               let processCWD = normalizedPathForMatching(process.workingDirectory) {
                let cwdMatches = ttyMatches.filter {
                    normalizedPathForMatching($0.jumpTarget?.workingDirectory) == processCWD
                }
                if cwdMatches.count == 1 {
                    return cwdMatches[0]
                }
            }
        }

        if let processCWD = normalizedPathForMatching(process.workingDirectory) {
            let cwdMatches = unclaimedSessions.filter {
                normalizedPathForMatching($0.jumpTarget?.workingDirectory) == processCWD
            }
            if cwdMatches.count == 1 {
                return cwdMatches[0]
            }
        }

        return nil
    }

    func representedClaudeProcessKeys(
        sessions: [AgentSession],
        activeProcesses: [ActiveProcessSnapshot]
    ) -> Set<String> {
        let trackedClaudeSessions = sessions.filter { session in
            session.tool == .claudeCode && !isSyntheticClaudeSession(session)
        }

        var representedProcessKeys: Set<String> = []
        var claimedSessionIDs: Set<String> = []

        for process in activeProcesses {
            guard let processSessionID = process.sessionID,
                  let matchedSession = trackedClaudeSessions.first(where: {
                      !claimedSessionIDs.contains($0.id) && $0.id == processSessionID
                  }) else {
                continue
            }

            representedProcessKeys.insert(processIdentityKey(process))
            claimedSessionIDs.insert(matchedSession.id)
        }

        for process in activeProcesses {
            let processKey = processIdentityKey(process)
            guard !representedProcessKeys.contains(processKey),
                  let transcriptPath = process.transcriptPath,
                  let matchedSession = trackedClaudeSessions.first(where: {
                      !claimedSessionIDs.contains($0.id)
                          && $0.claudeMetadata?.transcriptPath == transcriptPath
                  }) else {
                continue
            }

            representedProcessKeys.insert(processKey)
            claimedSessionIDs.insert(matchedSession.id)
        }

        for process in activeProcesses {
            let processKey = processIdentityKey(process)
            guard !representedProcessKeys.contains(processKey),
                  let matchedSession = uniqueTrackedClaudeSession(
                      for: process,
                      sessions: trackedClaudeSessions,
                      claimedSessionIDs: claimedSessionIDs
                  ) else {
                continue
            }

            representedProcessKeys.insert(processKey)
            claimedSessionIDs.insert(matchedSession.id)
        }

        return representedProcessKeys
    }

    func uniqueTrackedClaudeSession(
        for process: ActiveProcessSnapshot,
        sessions: [AgentSession],
        claimedSessionIDs: Set<String>
    ) -> AgentSession? {
        if let terminalTTY = normalizedTTYForMatching(process.terminalTTY),
           let workingDirectory = normalizedPathForMatching(process.workingDirectory) {
            let candidates = claudeTrackedSessions(
                in: sessions,
                claimedSessionIDs: claimedSessionIDs,
                terminalTTY: terminalTTY,
                workingDirectory: workingDirectory
            )
            if candidates.count == 1 {
                return candidates[0]
            }
        }

        if let terminalTTY = normalizedTTYForMatching(process.terminalTTY) {
            let candidates = claudeTrackedSessions(
                in: sessions,
                claimedSessionIDs: claimedSessionIDs,
                terminalTTY: terminalTTY,
                workingDirectory: nil
            )
            if candidates.count == 1 {
                return candidates[0]
            }
        }

        if let workingDirectory = normalizedPathForMatching(process.workingDirectory) {
            let processTTY = normalizedTTYForMatching(process.terminalTTY)
            // When matching by cwd alone, skip sessions whose TTY is known but
            // differs from the process — they belong to a different terminal and
            // should not consume this process's slot.
            let candidates = claudeTrackedSessions(
                in: sessions,
                claimedSessionIDs: claimedSessionIDs,
                terminalTTY: nil,
                workingDirectory: workingDirectory
            ).filter { session in
                guard let sessionTTY = normalizedTTYForMatching(session.jumpTarget?.terminalTTY) else {
                    return true
                }
                return processTTY == nil || sessionTTY == processTTY
            }
            if candidates.count == 1 {
                return candidates[0]
            }

            if candidates.count > 1 {
                return candidates.max(by: { $0.updatedAt < $1.updatedAt })
            }
        }

        return nil
    }

    private func claudeTrackedSessions(
        in sessions: [AgentSession],
        claimedSessionIDs: Set<String>,
        terminalTTY: String?,
        workingDirectory: String?
    ) -> [AgentSession] {
        sessions.filter { session in
            guard session.tool == .claudeCode,
                  !claimedSessionIDs.contains(session.id) else {
                return false
            }

            if let terminalTTY,
               normalizedTTYForMatching(session.jumpTarget?.terminalTTY) != terminalTTY {
                return false
            }

            if let workingDirectory,
               normalizedPathForMatching(session.jumpTarget?.workingDirectory) != workingDirectory {
                return false
            }

            return true
        }
    }

    /// When a Claude session was matched to a process by cwd but has a nil or
    /// mismatched TTY, adopt the process's TTY so that the subsequent terminal
    /// attachment resolution can find and promote the session.
    @discardableResult
    func adoptProcessTTYsForClaudeSessions(
        activeProcesses: [ActiveProcessSnapshot],
        sessions localState: inout SessionState
    ) -> Bool {
        let claudeProcesses = activeProcesses.filter { $0.tool == .claudeCode }
        guard !claudeProcesses.isEmpty else { return false }

        var sessions = localState.sessions
        var changed = false

        for process in claudeProcesses {
            guard let processTTY = process.terminalTTY, !processTTY.isEmpty else { continue }
            let processCWD = normalizedPathForMatching(process.workingDirectory)

            for index in sessions.indices {
                let session = sessions[index]
                guard session.tool == .claudeCode,
                      !isSyntheticClaudeSession(session),
                      let jumpTarget = session.jumpTarget,
                      normalizedPathForMatching(jumpTarget.workingDirectory) == processCWD,
                      normalizedTTYForMatching(jumpTarget.terminalTTY) != normalizedTTYForMatching(processTTY) else {
                    continue
                }

                // Only adopt if no other session already owns this TTY.
                let ttyAlreadyClaimed = sessions.contains { other in
                    other.id != session.id
                        && other.tool == .claudeCode
                        && normalizedTTYForMatching(other.jumpTarget?.terminalTTY) == normalizedTTYForMatching(processTTY)
                }
                guard !ttyAlreadyClaimed else { continue }

                // Only adopt if no other process has the same cwd and already
                // matches this session's TTY (would mean a different process owns it).
                let sessionOwnedByOtherProcess = claudeProcesses.contains { other in
                    normalizedTTYForMatching(other.terminalTTY) == normalizedTTYForMatching(session.jumpTarget?.terminalTTY)
                        && normalizedPathForMatching(other.workingDirectory) == processCWD
                }
                guard !sessionOwnedByOtherProcess else { continue }

                sessions[index].jumpTarget?.terminalTTY = processTTY
                sessions[index].attachmentState = .attached
                sessions[index].updatedAt = .now
                changed = true
                break
            }
        }

        if changed {
            localState = SessionState(sessions: sessions)
        }
        return changed
    }

    @discardableResult
    func adoptProcessTTYsForCursorSessions(
        activeProcesses: [ActiveProcessSnapshot],
        sessions localState: inout SessionState
    ) -> Bool {
        let cursorProcesses = activeProcesses.filter { $0.tool == .cursor }
        guard !cursorProcesses.isEmpty else { return false }

        var sessions = localState.sessions
        var changed = false

        for process in cursorProcesses {
            guard let processSessionID = process.sessionID else {
                continue
            }

            guard let index = sessions.firstIndex(where: {
                $0.tool == .cursor
                    && ($0.id == processSessionID || $0.cursorMetadata?.conversationId == processSessionID)
            }) else {
                continue
            }

            let session = sessions[index]
            let workingDirectory = process.workingDirectory ?? session.jumpTarget?.workingDirectory
            let workspaceName = workingDirectory.map { WorkspaceNameResolver.workspaceName(for: $0) }
                ?? session.jumpTarget?.workspaceName
                ?? "Workspace"
            let terminalApp = supportedTerminalApp(for: process.terminalApp)
                ?? process.terminalApp?.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? session.jumpTarget?.terminalApp
                ?? "Unknown"
            let existingPaneTitle = session.jumpTarget?.paneTitle
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let paneTitle: String
            if let existingPaneTitle, !existingPaneTitle.isEmpty {
                paneTitle = existingPaneTitle
            } else {
                paneTitle = "Cursor \(processSessionID.prefix(8))"
            }

            let jumpTarget = JumpTarget(
                terminalApp: terminalApp,
                workspaceName: workspaceName,
                paneTitle: paneTitle,
                workingDirectory: workingDirectory,
                terminalSessionID: session.jumpTarget?.terminalSessionID,
                terminalTTY: process.terminalTTY ?? session.jumpTarget?.terminalTTY,
                tmuxTarget: process.tmuxTarget ?? session.jumpTarget?.tmuxTarget,
                tmuxSocketPath: process.tmuxSocketPath ?? session.jumpTarget?.tmuxSocketPath,
                warpPaneUUID: session.jumpTarget?.warpPaneUUID,
                codexThreadID: session.jumpTarget?.codexThreadID
            )

            guard jumpTarget != session.jumpTarget
                    || session.attachmentState != .attached
                    || !session.isProcessAlive else {
                continue
            }

            sessions[index].jumpTarget = jumpTarget
            sessions[index].attachmentState = .attached
            sessions[index].isProcessAlive = true
            sessions[index].processNotSeenCount = 0
            sessions[index].updatedAt = .now
            changed = true
        }

        if changed {
            localState = SessionState(sessions: sessions)
        }
        return changed
    }
}
