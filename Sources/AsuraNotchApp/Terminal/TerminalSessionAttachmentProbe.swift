import Foundation
import AsuraNotchCore

struct TerminalSessionAttachmentProbe {
    struct SessionResolution {
        var attachmentState: SessionAttachmentState
        var correctedJumpTarget: JumpTarget?
    }

    struct ResolutionReport {
        var resolutions: [String: SessionResolution]
        var isAuthoritative: Bool
    }

    typealias ActiveProcessSnapshot = ActiveAgentProcessDiscovery.ProcessSnapshot

    private static let liveGraceWindow: TimeInterval = 120
    private static let staleGraceWindow: TimeInterval = 15 * 60

    func sessionResolutionReport(
        for sessions: [AgentSession],
        activeProcesses: [ActiveProcessSnapshot] = [],
        allowRecentAttachmentGrace: Bool = true,
        now: Date = .now
    ) -> ResolutionReport {
        sessionResolutionReport(
            for: sessions,
            ghosttyAvailability: ghosttySnapshotAvailability(),
            terminalAvailability: terminalSnapshotAvailability(),
            itermAvailability: itermSnapshotAvailability(),
            activeProcesses: activeProcesses,
            allowRecentAttachmentGrace: allowRecentAttachmentGrace,
            now: now
        )
    }

    func sessionResolutionReport(
        for sessions: [AgentSession],
        ghosttyAvailability: SnapshotAvailability<GhosttyTerminalSnapshot>,
        terminalAvailability: SnapshotAvailability<TerminalTabSnapshot>,
        itermAvailability: SnapshotAvailability<ITermSessionSnapshot> = .available([], appIsRunning: false),
        activeProcesses: [ActiveProcessSnapshot] = [],
        allowRecentAttachmentGrace: Bool = true,
        now: Date = .now
    ) -> ResolutionReport {
        guard !sessions.isEmpty else {
            return ResolutionReport(
                resolutions: [:],
                isAuthoritative: ghosttyAvailability.isAuthoritative
                    && terminalAvailability.isAuthoritative
                    && itermAvailability.isAuthoritative
            )
        }

        let ghosttySessions = sessions.filter { normalizedTerminalName(for: $0.jumpTarget?.terminalApp) == "ghostty" }
        let terminalSessions = sessions.filter { normalizedTerminalName(for: $0.jumpTarget?.terminalApp) == "terminal" }
        let itermSessions = sessions.filter { normalizedTerminalName(for: $0.jumpTarget?.terminalApp) == "iterm" }
        let ambiguousSessions = sessions.filter { session in
            if session.tool == .antigravity && session.antigravityMetadata?.surface != .cli {
                return false
            }
            guard let terminalName = normalizedTerminalName(for: session.jumpTarget?.terminalApp) else {
                return true
            }

            return terminalName != "ghostty" && terminalName != "terminal"
                && terminalName != "iterm"
                && terminalName != "kaku" && terminalName != "wezterm"
                && terminalName != "rex"
                && terminalName != "antigravity.app"
                && terminalName != "antigravity"
                && terminalName != "antigravity ide"
        }
        let activeProcessesBySessionID = activeProcessesBySessionID(
            for: sessions,
            activeProcesses: activeProcesses
        )
        let activeSessionIDs = Set(activeProcessesBySessionID.keys)
        let attachedGhosttySessions = attachedGhosttySessions(
            for: ghosttySessions + ambiguousSessions,
            availability: ghosttyAvailability,
            activeSessionIDs: activeSessionIDs,
            activeProcessesBySessionID: activeProcessesBySessionID,
            now: now
        )
        let attachedTerminalSessions = attachedTerminalSessions(
            for: terminalSessions + ambiguousSessions,
            availability: terminalAvailability
        )
        let attachedITermSessions = attachedITermSessions(
            for: itermSessions + ambiguousSessions,
            availability: itermAvailability
        )

        var resolutions: [String: SessionResolution] = [:]

        for session in sessions {
            if ghosttySessions.contains(where: { $0.id == session.id })
                || attachedGhosttySessions[session.id] != nil {
                let matchedSnapshot = attachedGhosttySessions[session.id]
                resolutions[session.id] = SessionResolution(
                    attachmentState: resolveAttachmentState(
                        for: session,
                        isMatched: matchedSnapshot != nil,
                        isActiveProcess: activeProcessesBySessionID[session.id] != nil,
                        availability: ghosttyAvailability,
                        allowRecentAttachmentGrace: allowRecentAttachmentGrace,
                        now: now
                    ),
                    correctedJumpTarget: matchedSnapshot.flatMap { correctedGhosttyJumpTarget(for: session, snapshot: $0) }
                )
                continue
            }

            if itermSessions.contains(where: { $0.id == session.id })
                || attachedITermSessions[session.id] != nil {
                let matchedSnapshot = attachedITermSessions[session.id]
                resolutions[session.id] = SessionResolution(
                    attachmentState: resolveAttachmentState(
                        for: session,
                        isMatched: matchedSnapshot != nil,
                        isActiveProcess: activeProcessesBySessionID[session.id] != nil,
                        availability: itermAvailability,
                        allowRecentAttachmentGrace: allowRecentAttachmentGrace,
                        now: now
                    ),
                    correctedJumpTarget: matchedSnapshot.flatMap { correctedITermJumpTarget(for: session, snapshot: $0) }
                )
                continue
            }

            if terminalSessions.contains(where: { $0.id == session.id })
                || attachedTerminalSessions[session.id] != nil {
                let matchedSnapshot = attachedTerminalSessions[session.id]
                resolutions[session.id] = SessionResolution(
                    attachmentState: resolveAttachmentState(
                        for: session,
                        isMatched: matchedSnapshot != nil,
                        isActiveProcess: activeProcessesBySessionID[session.id] != nil,
                        availability: terminalAvailability,
                        allowRecentAttachmentGrace: allowRecentAttachmentGrace,
                        now: now
                    ),
                    correctedJumpTarget: matchedSnapshot.flatMap { $0.correctedJumpTarget(from: session.jumpTarget) }
                )
                continue
            }

            // For sessions from unsupported terminals, keep them
            // attached if they have an active process OR were recently active
            // via hooks (origin == .live and updated recently).
            // However, skip the recent-hook grace when the session's working
            // directory is contested: either another session at the same CWD
            // already owns a process, or an unassigned process shares the CWD
            // (ambiguous match).
            let isActiveProcess = activeProcessesBySessionID[session.id] != nil
            let cwdContested: Bool = {
                guard !isActiveProcess,
                      let cwd = normalizedPathForMatching(session.jumpTarget?.workingDirectory) else {
                    return false
                }
                let peerOwnsProcess = activeProcessesBySessionID.contains { entry in
                    entry.key != session.id
                        && normalizedPathForMatching(
                            sessions.first(where: { $0.id == entry.key })?.jumpTarget?.workingDirectory
                        ) == cwd
                }
                if peerOwnsProcess { return true }
                let unassignedProcessSharesCWD = activeProcesses.contains { process in
                    process.tool == .claudeCode
                        && !activeSessionIDs.contains(where: {
                            activeProcessesBySessionID[$0]?.terminalTTY == process.terminalTTY
                                && activeProcessesBySessionID[$0]?.workingDirectory == process.workingDirectory
                        })
                        && normalizedPathForMatching(process.workingDirectory) == cwd
                }
                return unassignedProcessSharesCWD
            }()
            let isRecentHookSession = !cwdContested
                && session.origin == .live
                && now.timeIntervalSince(session.updatedAt) < Self.staleGraceWindow
            resolutions[session.id] = SessionResolution(
                attachmentState: (isActiveProcess || isRecentHookSession)
                    ? .attached
                    : fallbackAttachmentState(
                        for: session,
                        allowRecentAttachmentGrace: allowRecentAttachmentGrace,
                        now: now
                    ),
                correctedJumpTarget: nil
            )
        }

        // When a new session starts on the same TTY as an old session (e.g.
        // user closed Claude and reopened in the same terminal tab), both may
        // resolve as attached — the new one via process match, the old one via
        // grace period.  Keep only the most recently updated session per TTY.
        deduplicateAttachedSessionsByTTY(sessions: sessions, resolutions: &resolutions)

        return ResolutionReport(
            resolutions: resolutions,
            isAuthoritative: ghosttyAvailability.isAuthoritative
                && terminalAvailability.isAuthoritative
                && itermAvailability.isAuthoritative
        )
    }

    private func deduplicateAttachedSessionsByTTY(
        sessions: [AgentSession],
        resolutions: inout [String: SessionResolution]
    ) {
        var ttyOwners: [String: (sessionID: String, updatedAt: Date)] = [:]

        for session in sessions {
            guard let tty = normalizedTTYForMatching(session.jumpTarget?.terminalTTY),
                  resolutions[session.id]?.attachmentState == .attached else {
                continue
            }

            if let existing = ttyOwners[tty] {
                if session.updatedAt > existing.updatedAt {
                    resolutions[existing.sessionID]?.attachmentState = .stale
                    ttyOwners[tty] = (sessionID: session.id, updatedAt: session.updatedAt)
                } else {
                    resolutions[session.id]?.attachmentState = .stale
                }
            } else {
                ttyOwners[tty] = (sessionID: session.id, updatedAt: session.updatedAt)
            }
        }
    }

    func sessionResolutions(
        for sessions: [AgentSession],
        ghosttyAvailability: SnapshotAvailability<GhosttyTerminalSnapshot>,
        terminalAvailability: SnapshotAvailability<TerminalTabSnapshot>,
        itermAvailability: SnapshotAvailability<ITermSessionSnapshot> = .available([], appIsRunning: false),
        activeProcesses: [ActiveProcessSnapshot] = [],
        allowRecentAttachmentGrace: Bool = true,
        now: Date = .now
    ) -> [String: SessionResolution] {
        sessionResolutionReport(
            for: sessions,
            ghosttyAvailability: ghosttyAvailability,
            terminalAvailability: terminalAvailability,
            itermAvailability: itermAvailability,
            activeProcesses: activeProcesses,
            allowRecentAttachmentGrace: allowRecentAttachmentGrace,
            now: now
        ).resolutions
    }

    func attachmentStates(
        for sessions: [AgentSession],
        ghosttyAvailability: SnapshotAvailability<GhosttyTerminalSnapshot>,
        terminalAvailability: SnapshotAvailability<TerminalTabSnapshot>,
        itermAvailability: SnapshotAvailability<ITermSessionSnapshot> = .available([], appIsRunning: false),
        activeProcesses: [ActiveProcessSnapshot] = [],
        allowRecentAttachmentGrace: Bool = true,
        now: Date = .now
    ) -> [String: SessionAttachmentState] {
        sessionResolutionReport(
            for: sessions,
            ghosttyAvailability: ghosttyAvailability,
            terminalAvailability: terminalAvailability,
            itermAvailability: itermAvailability,
            activeProcesses: activeProcesses,
            allowRecentAttachmentGrace: allowRecentAttachmentGrace,
            now: now
        ).resolutions.mapValues(\.attachmentState)
    }

    private func resolveAttachmentState<Snapshot>(
        for session: AgentSession,
        isMatched: Bool,
        isActiveProcess: Bool,
        availability: SnapshotAvailability<Snapshot>,
        allowRecentAttachmentGrace: Bool,
        now: Date
    ) -> SessionAttachmentState {
        if isMatched {
            return .attached
        }

        if isActiveProcess {
            return .attached
        }

        return fallbackAttachmentState(
            for: session,
            allowRecentAttachmentGrace: allowRecentAttachmentGrace && !availability.hasExplicitSnapshotData,
            now: now
        )
    }

    private func attachedTerminalSessions(
        for sessions: [AgentSession],
        availability: SnapshotAvailability<TerminalTabSnapshot>
    ) -> [String: TerminalTabSnapshot] {
        guard let snapshots = availability.snapshots else {
            return [:]
        }

        return snapshots.reduce(into: [String: TerminalTabSnapshot]()) { partialResult, snapshot in
            guard let session = preferredSession(
                from: sessions.filter { terminalSnapshot(snapshot, matches: $0) }
            ) else {
                return
            }

            partialResult[session.id] = snapshot
        }
    }

    // MARK: - iTerm attachment

    private func attachedITermSessions(
        for sessions: [AgentSession],
        availability: SnapshotAvailability<ITermSessionSnapshot>
    ) -> [String: ITermSessionSnapshot] {
        guard let snapshots = availability.snapshots else {
            return [:]
        }

        return snapshots.reduce(into: [String: ITermSessionSnapshot]()) { partialResult, snapshot in
            guard let session = preferredSession(
                from: sessions.filter { itermSnapshot(snapshot, matches: $0) }
            ) else {
                return
            }

            partialResult[session.id] = snapshot
        }
    }

    private func itermSnapshot(_ snapshot: ITermSessionSnapshot, matches session: AgentSession) -> Bool {
        guard let jumpTarget = session.jumpTarget else {
            return false
        }

        if let sessionID = nonEmptyValue(jumpTarget.terminalSessionID),
           snapshot.sessionID == sessionID {
            return true
        }

        if let tty = nonEmptyValue(jumpTarget.terminalTTY),
           snapshot.tty == tty {
            return true
        }

        guard let paneTitle = nonEmptyValue(jumpTarget.paneTitle) else {
            return false
        }

        return snapshot.title.contains(paneTitle)
    }

    private func correctedITermJumpTarget(
        for session: AgentSession,
        snapshot: ITermSessionSnapshot
    ) -> JumpTarget? {
        guard var jumpTarget = session.jumpTarget else {
            return nil
        }

        var changed = false

        if normalizedTerminalName(for: jumpTarget.terminalApp) != "iterm" {
            jumpTarget.terminalApp = "iTerm"
            changed = true
        }

        if nonEmptyValue(jumpTarget.terminalSessionID) != snapshot.sessionID {
            jumpTarget.terminalSessionID = snapshot.sessionID
            changed = true
        }

        if nonEmptyValue(jumpTarget.terminalTTY) != snapshot.tty {
            jumpTarget.terminalTTY = snapshot.tty
            changed = true
        }

        if let title = nonEmptyValue(snapshot.title),
           title != jumpTarget.paneTitle {
            jumpTarget.paneTitle = title
            changed = true
        }

        return changed ? jumpTarget : nil
    }

    private func terminalSnapshot(_ snapshot: TerminalTabSnapshot, matches session: AgentSession) -> Bool {
        guard let jumpTarget = session.jumpTarget else {
            return false
        }

        if let tty = nonEmptyValue(jumpTarget.terminalTTY) {
            return snapshot.tty == tty
        }

        guard let paneTitle = nonEmptyValue(jumpTarget.paneTitle) else {
            return false
        }

        return snapshot.customTitle.contains(paneTitle)
    }

    private func activeProcessesBySessionID(
        for sessions: [AgentSession],
        activeProcesses: [ActiveProcessSnapshot]
    ) -> [String: ActiveProcessSnapshot] {
        var assignments: [String: ActiveProcessSnapshot] = [:]
        let activeCodexSessionIDs = Set(
            activeProcesses
                .filter { $0.tool == .codex }
                .compactMap(\.sessionID)
        )
        let activeClaudeProcesses = activeProcesses.filter { $0.tool == .claudeCode }

        for session in sessions {
            if session.tool == .codex,
               activeCodexSessionIDs.contains(session.id),
               let matchedProcess = activeProcesses.first(where: { $0.tool == .codex && $0.sessionID == session.id }) {
                assignments[session.id] = matchedProcess
            }
        }

        var claimedClaudeSessionIDs = Set(assignments.keys)
        var claimedClaudeProcessIndexes: Set<Int> = []

        for (index, process) in activeClaudeProcesses.enumerated() {
            guard let processSessionID = nonEmptyValue(process.sessionID),
                  let matchedSession = sessions.first(where: {
                      $0.tool == .claudeCode
                          && !claimedClaudeSessionIDs.contains($0.id)
                          && $0.id == processSessionID
                  }) else {
                continue
            }

            assignments[matchedSession.id] = process
            claimedClaudeSessionIDs.insert(matchedSession.id)
            claimedClaudeProcessIndexes.insert(index)
        }

        for (index, process) in activeClaudeProcesses.enumerated() where !claimedClaudeProcessIndexes.contains(index) {
            guard let matchedSession = uniqueClaudeFallbackCandidate(
                for: process,
                sessions: sessions,
                claimedSessionIDs: claimedClaudeSessionIDs
            ) else {
                continue
            }

            assignments[matchedSession.id] = process
            claimedClaudeSessionIDs.insert(matchedSession.id)
            claimedClaudeProcessIndexes.insert(index)
        }

        return assignments
    }

    private func uniqueClaudeFallbackCandidate(
        for process: ActiveProcessSnapshot,
        sessions: [AgentSession],
        claimedSessionIDs: Set<String>
    ) -> AgentSession? {
        if let terminalTTY = normalizedTTYForMatching(process.terminalTTY),
           let workingDirectory = normalizedPathForMatching(process.workingDirectory) {
            let candidates = claudeCandidates(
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
            let candidates = claudeCandidates(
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
            let candidates = claudeCandidates(
                in: sessions,
                claimedSessionIDs: claimedSessionIDs,
                terminalTTY: nil,
                workingDirectory: workingDirectory
            )
            if candidates.count == 1 {
                return candidates[0]
            }
        }

        return nil
    }

    private func claudeCandidates(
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

    func preferredSession(
        from sessions: [AgentSession],
        activeSessionIDs: Set<String> = []
    ) -> AgentSession? {
        sessions.sorted { lhs, rhs in
            let lhsIsActive = activeSessionIDs.contains(lhs.id)
            let rhsIsActive = activeSessionIDs.contains(rhs.id)
            if lhsIsActive != rhsIsActive {
                return lhsIsActive && !rhsIsActive
            }

            if phasePriority(lhs.phase) != phasePriority(rhs.phase) {
                return phasePriority(lhs.phase) > phasePriority(rhs.phase)
            }

            if lhs.updatedAt != rhs.updatedAt {
                return lhs.updatedAt > rhs.updatedAt
            }

            return lhs.id.localizedStandardCompare(rhs.id) == .orderedAscending
        }.first
    }

    private func phasePriority(_ phase: SessionPhase) -> Int {
        switch phase {
        case .waitingForApproval:
            4
        case .waitingForAnswer:
            3
        case .running:
            2
        case .completed:
            1
        }
    }

    private func fallbackAttachmentState(
        for session: AgentSession,
        allowRecentAttachmentGrace: Bool,
        now: Date
    ) -> SessionAttachmentState {
        let age = now.timeIntervalSince(session.updatedAt)

        if allowRecentAttachmentGrace && recentAttachmentGraceApplies(to: session, now: now) {
            return .attached
        }

        return age <= Self.staleGraceWindow ? .stale : .detached
    }

    func recentAttachmentGraceApplies(
        to session: AgentSession,
        now: Date
    ) -> Bool {
        let age = now.timeIntervalSince(session.updatedAt)
        guard age <= Self.liveGraceWindow else {
            return false
        }

        guard session.attachmentState == .attached else {
            return false
        }

        return session.origin == .live
            || session.currentToolName?.isEmpty == false
    }
}
