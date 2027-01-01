import AsuraNotchCore
import Foundation

/// Decides which Ghostty terminal hosts which session.
extension TerminalSessionAttachmentProbe {
    private static let inactiveClaudeMatchWindow: TimeInterval = 120

    func attachedGhosttySessions(
        for sessions: [AgentSession],
        availability: SnapshotAvailability<GhosttyTerminalSnapshot>,
        activeSessionIDs: Set<String>,
        activeProcessesBySessionID: [String: ActiveProcessSnapshot],
        now: Date
    ) -> [String: GhosttyTerminalSnapshot] {
        guard let snapshots = availability.snapshots else {
            return [:]
        }

        var assignments: [String: GhosttyTerminalSnapshot] = [:]
        var claimedSessionIDs: Set<String> = []
        var claimedSnapshotIDs: Set<String> = []

        for snapshot in snapshots where !claimedSnapshotIDs.contains(snapshot.sessionID) {
            let matches = sessions.filter { session in
                guard !claimedSessionIDs.contains(session.id) else {
                    return false
                }

                return snapshotTitleMentionsSessionID(snapshot, session: session)
            }

            guard let preferred = preferredSession(from: matches, activeSessionIDs: activeSessionIDs) else {
                continue
            }

            assignments[preferred.id] = snapshot
            claimedSessionIDs.insert(preferred.id)
            claimedSnapshotIDs.insert(snapshot.sessionID)
        }

        for snapshot in snapshots where !claimedSnapshotIDs.contains(snapshot.sessionID) {
            let matches = sessions.filter { session in
                exactGhosttySnapshotMatches(
                    snapshot,
                    session: session,
                    activeSessionIDs: activeSessionIDs,
                    now: now
                ) && activeSessionIDs.contains(session.id)
            }

            guard let preferred = preferredSession(from: matches, activeSessionIDs: activeSessionIDs) else {
                continue
            }

            assignments[preferred.id] = snapshot
            claimedSessionIDs.insert(preferred.id)
            claimedSnapshotIDs.insert(snapshot.sessionID)
        }

        for snapshot in snapshots where !claimedSnapshotIDs.contains(snapshot.sessionID) {
            let matches = sessions.filter { session in
                ghosttyFallbackCandidateMatches(
                    snapshot,
                    session: session,
                    claimedSessionIDs: claimedSessionIDs,
                    claimedSnapshotIDs: claimedSnapshotIDs,
                    activeSessionIDs: activeSessionIDs,
                    activeProcessesBySessionID: activeProcessesBySessionID,
                    requireActiveSession: true,
                    now: now
                )
            }

            guard let preferred = preferredSession(from: matches, activeSessionIDs: activeSessionIDs) else {
                continue
            }

            assignments[preferred.id] = snapshot
            claimedSessionIDs.insert(preferred.id)
            claimedSnapshotIDs.insert(snapshot.sessionID)
        }

        for snapshot in snapshots where !claimedSnapshotIDs.contains(snapshot.sessionID) {
            let matches = sessions.filter { session in
                !activeSessionIDs.contains(session.id)
                    && isRecentEnoughForInactiveMatch(session, now: now)
                    && exactGhosttySnapshotMatches(
                        snapshot,
                        session: session,
                        activeSessionIDs: activeSessionIDs,
                        now: now
                    )
            }

            guard let preferred = preferredSession(from: matches, activeSessionIDs: activeSessionIDs) else {
                continue
            }

            assignments[preferred.id] = snapshot
            claimedSessionIDs.insert(preferred.id)
            claimedSnapshotIDs.insert(snapshot.sessionID)
        }

        for snapshot in snapshots where !claimedSnapshotIDs.contains(snapshot.sessionID) {
            let matches = sessions.filter { session in
                isRecentEnoughForInactiveMatch(session, now: now)
                    && ghosttyFallbackCandidateMatches(
                        snapshot,
                        session: session,
                        claimedSessionIDs: claimedSessionIDs,
                        claimedSnapshotIDs: claimedSnapshotIDs,
                        activeSessionIDs: activeSessionIDs,
                        activeProcessesBySessionID: activeProcessesBySessionID,
                        requireActiveSession: false,
                        now: now
                    )
            }

            guard let preferred = preferredSession(from: matches, activeSessionIDs: activeSessionIDs) else {
                continue
            }

            assignments[preferred.id] = snapshot
            claimedSessionIDs.insert(preferred.id)
            claimedSnapshotIDs.insert(snapshot.sessionID)
        }

        return assignments
    }

    private func ghosttyFallbackCandidateMatches(
        _ snapshot: GhosttyTerminalSnapshot,
        session: AgentSession,
        claimedSessionIDs: Set<String>,
        claimedSnapshotIDs: Set<String>,
        activeSessionIDs: Set<String>,
        activeProcessesBySessionID: [String: ActiveProcessSnapshot],
        requireActiveSession: Bool,
        now: Date
    ) -> Bool {
        guard !claimedSessionIDs.contains(session.id) else {
            return false
        }

        let isActiveSession = activeSessionIDs.contains(session.id)
        if requireActiveSession && !isActiveSession {
            return false
        }

        guard snapshotLikelyHostsSession(
            snapshot,
            session: session,
            isActiveSession: isActiveSession,
            now: now
        ) else {
            return false
        }

        let jumpTarget = session.jumpTarget
        let activeProcess = activeProcessesBySessionID[session.id]

        let snapshotHint = hintedTool(for: snapshot.title)
        if let snapshotHint, session.tool != snapshotHint {
            return false
        }

        // When the snapshot title carries no tool hint (e.g. a plain shell
        // prompt like "~/project"), do not match it to agent sessions.  This
        // prevents Claude/Codex sessions from binding to an unrelated terminal
        // that just happens to share the same working directory.
        if snapshotHint == nil && (session.tool == .claudeCode || session.tool == .codex) {
            return false
        }

        if let jumpTarget {
            guard canFallbackFromRecordedGhosttySessionID(
                jumpTarget,
                allowRecordedSessionIDOverride: isActiveSession,
                claimedSnapshotIDs: claimedSnapshotIDs
            ) else {
                return false
            }
        }

        let candidateWorkingDirectory = normalizedPathForMatching(jumpTarget?.workingDirectory)
            ?? normalizedPathForMatching(activeProcess?.workingDirectory)
        if candidateWorkingDirectory == normalizedPathForMatching(snapshot.workingDirectory) {
            return true
        }

        return sessionWorkspaceNameCandidates(for: session).contains(snapshotWorkspaceName(for: snapshot))
    }

    private func exactGhosttySnapshotMatches(
        _ snapshot: GhosttyTerminalSnapshot,
        session: AgentSession,
        activeSessionIDs: Set<String>,
        now: Date
    ) -> Bool {
        guard nonEmptyValue(session.jumpTarget?.terminalSessionID) == snapshot.sessionID else {
            return false
        }

        return snapshotLikelyHostsSession(
            snapshot,
            session: session,
            isActiveSession: activeSessionIDs.contains(session.id),
            now: now
        )
    }

    private func snapshotLikelyHostsSession(
        _ snapshot: GhosttyTerminalSnapshot,
        session: AgentSession,
        isActiveSession: Bool,
        now: Date
    ) -> Bool {
        if let hintedTool = hintedTool(for: snapshot.title) {
            return hintedTool == session.tool
        }

        if isActiveSession {
            return true
        }

        return recentAttachmentGraceApplies(to: session, now: now)
    }

    private func canFallbackFromRecordedGhosttySessionID(
        _ jumpTarget: JumpTarget,
        allowRecordedSessionIDOverride: Bool,
        claimedSnapshotIDs: Set<String>
    ) -> Bool {
        if allowRecordedSessionIDOverride {
            return true
        }

        guard let recordedSessionID = nonEmptyValue(jumpTarget.terminalSessionID) else {
            return true
        }

        return claimedSnapshotIDs.contains(recordedSessionID)
    }

    private func sessionWorkspaceNameCandidates(for session: AgentSession) -> Set<String> {
        var candidates: Set<String> = []

        if let workspaceName = nonEmptyValue(session.jumpTarget?.workspaceName) {
            candidates.insert(workspaceName)
        }

        if let workingDirectory = nonEmptyValue(session.jumpTarget?.workingDirectory) {
            let derivedWorkspace = URL(fileURLWithPath: workingDirectory).lastPathComponent
            if !derivedWorkspace.isEmpty {
                candidates.insert(derivedWorkspace)
            }
        }

        let titlePieces = session.title
            .split(separator: "·", maxSplits: 1)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
        if titlePieces.count == 2, !titlePieces[1].isEmpty {
            candidates.insert(titlePieces[1])
        }

        return candidates
    }

    private func snapshotWorkspaceName(for snapshot: GhosttyTerminalSnapshot) -> String {
        URL(fileURLWithPath: snapshot.workingDirectory).lastPathComponent
    }

    private func hintedTool(for title: String) -> AgentTool? {
        let normalizedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalizedTitle.contains("codex") {
            return .codex
        }

        if normalizedTitle.contains("claude") {
            return .claudeCode
        }

        return nil
    }

    private func snapshotTitleMentionsSessionID(
        _ snapshot: GhosttyTerminalSnapshot,
        session: AgentSession
    ) -> Bool {
        let normalizedTitle = snapshot.title.lowercased()
        return sessionIDPrefixes(for: session).contains { normalizedTitle.contains($0) }
    }

    private func sessionIDPrefixes(for session: AgentSession) -> [String] {
        let normalizedID = session.id.lowercased()
        let prefixLengths = [normalizedID.count, 18, 13, 8]

        return prefixLengths.compactMap { length in
            guard length > 0, normalizedID.count >= length else {
                return nil
            }

            return String(normalizedID.prefix(length))
        }
    }

    /// Claude Code sessions without an active process should only match
    /// Ghostty snapshots if they were updated very recently (within
    /// `inactiveClaudeMatchWindow`). This prevents old completed sessions
    /// from staying attached just because the terminal tab is still open.
    /// Non-Claude sessions (Codex) are always eligible.
    private func isRecentEnoughForInactiveMatch(_ session: AgentSession, now: Date) -> Bool {
        guard session.tool == .claudeCode else { return true }
        return now.timeIntervalSince(session.updatedAt) <= Self.inactiveClaudeMatchWindow
    }

    func correctedGhosttyJumpTarget(
        for session: AgentSession,
        snapshot: GhosttyTerminalSnapshot
    ) -> JumpTarget? {
        // Zellij runs inside Ghostty but has its own jump-back mechanism
        // via pane IDs. Don't overwrite Zellij's terminal info with
        // Ghostty's session ID, as it would break Zellij pane targeting.
        if session.jumpTarget?.terminalApp.lowercased() == "zellij" {
            return nil
        }

        return snapshot.correctedJumpTarget(from: session.jumpTarget)
    }
}
