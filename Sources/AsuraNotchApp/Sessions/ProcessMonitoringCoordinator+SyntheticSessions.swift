import AsuraNotchCore
import Foundation

/// Stand-ins for agents that run without telling us through a hook.
extension ProcessMonitoringCoordinator {
    // MARK: - Synthetic Claude sessions

    func mergedWithSyntheticClaudeSessions(
        existingSessions: [AgentSession],
        activeProcesses: [ActiveProcessSnapshot],
        now: Date = .now
    ) -> [AgentSession] {
        let baseSessions = existingSessions.filter { !isSyntheticClaudeSession($0) }
        let syntheticSessions = syntheticClaudeSessions(
            existingSessions: baseSessions,
            activeProcesses: activeProcesses,
            now: now
        )

        return baseSessions + syntheticSessions
    }

    private func syntheticClaudeSessions(
        existingSessions: [AgentSession],
        activeProcesses: [ActiveProcessSnapshot],
        now: Date
    ) -> [AgentSession] {
        let activeClaudeProcesses = activeProcesses.filter { process in
            process.tool == .claudeCode
        }
        let trackedClaudeSessions = existingSessions.filter { session in
            session.tool == .claudeCode && !isSyntheticClaudeSession(session)
        }

        let representedProcessKeys = representedClaudeProcessKeys(
            sessions: trackedClaudeSessions,
            activeProcesses: activeClaudeProcesses
        )

        return activeClaudeProcesses
            .filter { !representedProcessKeys.contains(processIdentityKey($0)) }
            .sorted { processIdentityKey($0) < processIdentityKey($1) }
            .map { syntheticClaudeSession(for: $0, now: now) }
    }

    private func syntheticClaudeSession(
        for process: ActiveProcessSnapshot,
        now: Date
    ) -> AgentSession {
        let workingDirectory = process.workingDirectory
        let workspaceName = workingDirectory.map { WorkspaceNameResolver.workspaceName(for: $0) } ?? "Workspace"
        let terminalApp = supportedTerminalApp(for: process.terminalApp) ?? "Unknown"
        let identity = processIdentityKey(process)

        var session = AgentSession(
            id: "\(syntheticClaudeSessionPrefix)\(identity)",
            title: "Claude · \(workspaceName)",
            tool: .claudeCode,
            origin: .live,
            attachmentState: .attached,
            phase: .completed,
            summary: "Claude session detected from \(terminalApp).",
            updatedAt: now,
            jumpTarget: JumpTarget(
                terminalApp: terminalApp,
                workspaceName: workspaceName,
                paneTitle: "Claude \(workspaceName)",
                workingDirectory: workingDirectory,
                terminalTTY: process.terminalTTY,
                tmuxTarget: process.tmuxTarget,
                tmuxSocketPath: process.tmuxSocketPath
            )
        )
        session.isProcessAlive = true
        return session
    }

    func isSyntheticClaudeSession(_ session: AgentSession) -> Bool {
        session.tool == .claudeCode && session.id.hasPrefix(syntheticClaudeSessionPrefix)
    }

    // MARK: - Synthetic Cursor sessions

    func mergedWithSyntheticCursorSessions(
        existingSessions: [AgentSession],
        activeProcesses: [ActiveProcessSnapshot],
        now: Date = .now
    ) -> [AgentSession] {
        let activeCursorProcesses = activeProcesses.filter { $0.tool == .cursor }
        guard !activeCursorProcesses.isEmpty else {
            return existingSessions
        }

        let trackedCursorSessions = existingSessions.filter { $0.tool == .cursor && !$0.isDemoSession }
        let representedProcessKeys = representedCursorProcessKeys(
            sessions: trackedCursorSessions,
            activeProcesses: activeCursorProcesses
        )

        var seenSessionIDs = Set(existingSessions.map(\.id))
        var syntheticSessions: [AgentSession] = []
        for process in activeCursorProcesses
            .filter({ !representedProcessKeys.contains(processIdentityKey($0)) })
            .sorted(by: { processIdentityKey($0) < processIdentityKey($1) }) {
            let candidateID = cursorSyntheticSessionID(for: process)
            guard seenSessionIDs.insert(candidateID).inserted else {
                continue
            }

            syntheticSessions.append(syntheticCursorSession(for: process, sessionID: candidateID, now: now))
        }

        return existingSessions + syntheticSessions
    }

    private func cursorSyntheticSessionID(for process: ActiveProcessSnapshot) -> String {
        process.sessionID ?? "cursor-process:\(processIdentityKey(process))"
    }

    private func syntheticCursorSession(
        for process: ActiveProcessSnapshot,
        sessionID: String? = nil,
        now: Date
    ) -> AgentSession {
        let workingDirectory = process.workingDirectory
        let workspaceName = workingDirectory.map { WorkspaceNameResolver.workspaceName(for: $0) } ?? "Workspace"
        let terminalApp = supportedTerminalApp(for: process.terminalApp)
            ?? process.terminalApp?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? "Unknown"
        let sessionID = sessionID ?? cursorSyntheticSessionID(for: process)

        var session = AgentSession(
            id: sessionID,
            title: "Cursor · \(workspaceName)",
            tool: .cursor,
            origin: .live,
            attachmentState: .attached,
            phase: .running,
            summary: "Cursor agent detected from \(terminalApp).",
            updatedAt: now,
            jumpTarget: JumpTarget(
                terminalApp: terminalApp,
                workspaceName: workspaceName,
                paneTitle: "Cursor \(sessionID.prefix(8))",
                workingDirectory: workingDirectory,
                terminalTTY: process.terminalTTY,
                tmuxTarget: process.tmuxTarget,
                tmuxSocketPath: process.tmuxSocketPath
            ),
            cursorMetadata: CursorSessionMetadata(
                conversationId: process.sessionID,
                workspaceRoots: workingDirectory.map { [$0] }
            )
        )
        session.isProcessAlive = true
        return session
    }
}
