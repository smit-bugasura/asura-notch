import Foundation
import AsuraNotchCore

/// Resolves precise jump targets for sessions by querying Ghostty and
/// Terminal.app via AppleScript. This type is responsible ONLY for jump
/// target precision — it never affects session visibility or attachment state.
///
/// Introduced in Phase 2 of the session state refactoring to separate
/// jump-target resolution from the attachment state machine.
struct TerminalJumpTargetResolver {
    typealias ActiveProcessSnapshot = ActiveAgentProcessDiscovery.ProcessSnapshot
    typealias GhosttyTerminalSnapshot = TerminalSessionAttachmentProbe.GhosttyTerminalSnapshot
    typealias TerminalTabSnapshot = TerminalSessionAttachmentProbe.TerminalTabSnapshot
    typealias WeztermFamilyPane = TerminalCommandLineTools.WeztermFamilyPane

    struct TmuxPaneSnapshot: Sendable {
        var paneID: String
        var tty: String
        var title: String
    }

    private static let probeTimeout: TimeInterval = 3

    // MARK: - Public API

    /// Resolve jump target updates for the given sessions. Returns a dictionary
    /// of session ID → corrected JumpTarget for sessions whose targets changed.
    func resolveJumpTargets(
        for sessions: [AgentSession],
        activeProcesses: [ActiveProcessSnapshot]
    ) -> [String: JumpTarget] {
        guard !sessions.isEmpty else { return [:] }

        let ghosttySessions = sessions.filter { normalizedTerminalName(for: $0.jumpTarget?.terminalApp) == "ghostty" }
        let terminalSessions = sessions.filter { normalizedTerminalName(for: $0.jumpTarget?.terminalApp) == "terminal" }
        let weztermFamilySessions = sessions.filter {
            let name = normalizedTerminalName(for: $0.jumpTarget?.terminalApp)
            return name == "kaku" || name == "wezterm"
        }
        // Tmux candidates: sessions that already have a tmuxTarget, OR sessions
        // whose terminalTTY maps to a tmux pane (e.g. OpenCode sessions created
        // by BridgeServer without tmux info). We discover the mapping below.
        let tmuxSessions = sessions.filter {
            $0.jumpTarget?.tmuxTarget != nil || $0.jumpTarget?.terminalTTY != nil
        }

        var jumpTargetUpdates: [String: JumpTarget] = [:]

        // Tmux: match sessions and resolve their tmux pane info.
        // Also discovers tmux targets for sessions that only have a TTY.
        if !tmuxSessions.isEmpty {
            let tmuxSnapshots = fetchTmuxSnapshots()
            if let snapshots = tmuxSnapshots {
                let matched = matchTmuxSnapshots(snapshots, to: tmuxSessions)
                for (sessionID, snapshot) in matched {
                    if let session = sessions.first(where: { $0.id == sessionID }),
                       let corrected = correctedTmuxJumpTarget(for: session, snapshot: snapshot) {
                        jumpTargetUpdates[sessionID] = corrected
                    }
                }
            }
        }

        // Ghostty: match sessions to AppleScript snapshots.
        if !ghosttySessions.isEmpty || sessions.contains(where: { needsGhosttyProbe($0) }) {
            if isAppRunning(bundleIdentifier: "com.mitchellh.ghostty"),
               let snapshots = TerminalSessionAttachmentProbe.ghosttySnapshots(timeout: Self.probeTimeout) {
                let allGhosttyCandidates = sessions.filter {
                    normalizedTerminalName(for: $0.jumpTarget?.terminalApp) == "ghostty"
                        || ($0.jumpTarget?.terminalApp == nil && $0.jumpTarget == nil)
                }
                let matched = matchGhosttySnapshots(snapshots, to: allGhosttyCandidates)
                for (sessionID, snapshot) in matched {
                    if let session = sessions.first(where: { $0.id == sessionID }),
                       let corrected = snapshot.correctedJumpTarget(from: session.jumpTarget) {
                        jumpTargetUpdates[sessionID] = corrected
                    }
                }
            }
        }

        // WezTerm-family (Kaku / WezTerm): match sessions to CLI snapshots.
        if !weztermFamilySessions.isEmpty {
            // One listing per app, however many sessions it has.
            var panesByApp: [String: [WeztermFamilyPane]] = [:]
            for terminalName in Set(weztermFamilySessions.compactMap { normalizedTerminalName(for: $0.jumpTarget?.terminalApp) }) {
                let bundleID = terminalName == "kaku" ? "fun.tw93.kaku" : "com.github.wez.wezterm"
                if isAppRunning(bundleIdentifier: bundleID),
                   let cliPath = TerminalCommandLineTools.weztermFamilyPath(for: bundleID) {
                    panesByApp[terminalName] = TerminalCommandLineTools.weztermFamilyPanes(
                        cliPath: cliPath, timeout: Self.probeTimeout
                    )
                }
            }

            for session in weztermFamilySessions {
                let terminalName = normalizedTerminalName(for: session.jumpTarget?.terminalApp) ?? ""
                if let pane = matchWeztermFamilyPanes(panesByApp[terminalName] ?? [], to: [session])[session.id],
                   let corrected = correctedWeztermFamilyJumpTarget(
                       for: session, pane: pane, terminalName: terminalName
                   ) {
                    jumpTargetUpdates[session.id] = corrected
                }
            }
        }

        // Terminal.app: match sessions to AppleScript snapshots.
        if !terminalSessions.isEmpty {
            if isAppRunning(bundleIdentifier: "com.apple.Terminal"),
               let snapshots = TerminalSessionAttachmentProbe.terminalSnapshots(timeout: Self.probeTimeout) {
                let matched = matchTerminalSnapshots(snapshots, to: terminalSessions)
                for (sessionID, snapshot) in matched {
                    if let session = sessions.first(where: { $0.id == sessionID }),
                       let corrected = snapshot.correctedJumpTarget(from: session.jumpTarget) {
                        jumpTargetUpdates[sessionID] = corrected
                    }
                }
            }
        }

        return jumpTargetUpdates
    }

    // MARK: - Ghostty matching

    private func matchGhosttySnapshots(
        _ snapshots: [GhosttyTerminalSnapshot],
        to sessions: [AgentSession]
    ) -> [String: GhosttyTerminalSnapshot] {
        var assignments: [String: GhosttyTerminalSnapshot] = [:]
        var claimedSessionIDs: Set<String> = []
        var claimedSnapshotIDs: Set<String> = []

        // Pass 1: exact session ID match via terminal session ID.
        for snapshot in snapshots where !claimedSnapshotIDs.contains(snapshot.sessionID) {
            if let session = sessions.first(where: {
                !claimedSessionIDs.contains($0.id)
                    && nonEmptyValue($0.jumpTarget?.terminalSessionID) == snapshot.sessionID
            }) {
                assignments[session.id] = snapshot
                claimedSessionIDs.insert(session.id)
                claimedSnapshotIDs.insert(snapshot.sessionID)
            }
        }

        // Pass 2: working directory match.
        for snapshot in snapshots where !claimedSnapshotIDs.contains(snapshot.sessionID) {
            let snapshotCWD = normalizedPathForMatching(snapshot.workingDirectory)
            if let session = sessions.first(where: {
                !claimedSessionIDs.contains($0.id)
                    && snapshotCWD != nil
                    && normalizedPathForMatching($0.jumpTarget?.workingDirectory) == snapshotCWD
            }) {
                assignments[session.id] = snapshot
                claimedSessionIDs.insert(session.id)
                claimedSnapshotIDs.insert(snapshot.sessionID)
            }
        }

        // Pass 3: pane title match.
        for snapshot in snapshots where !claimedSnapshotIDs.contains(snapshot.sessionID) {
            if let session = sessions.first(where: {
                !claimedSessionIDs.contains($0.id)
                    && nonEmptyValue($0.jumpTarget?.paneTitle).map { snapshot.title.contains($0) } == true
            }) {
                assignments[session.id] = snapshot
                claimedSessionIDs.insert(session.id)
                claimedSnapshotIDs.insert(snapshot.sessionID)
            }
        }

        return assignments
    }

    // MARK: - Tmux matching

    private func matchTmuxSnapshots(
        _ snapshots: [TmuxPaneSnapshot],
        to sessions: [AgentSession]
    ) -> [String: TmuxPaneSnapshot] {
        var assignments: [String: TmuxPaneSnapshot] = [:]

        for snapshot in snapshots {
            // TTY match
            if let session = sessions.first(where: {
                assignments[$0.id] == nil
                    && nonEmptyValue($0.jumpTarget?.terminalTTY) == snapshot.tty
            }) {
                assignments[session.id] = snapshot
                continue
            }

            // Pane ID match (tmuxTarget)
            if let session = sessions.first(where: {
                assignments[$0.id] == nil
                    && nonEmptyValue($0.jumpTarget?.tmuxTarget) == snapshot.paneID
            }) {
                assignments[session.id] = snapshot
                continue
            }

            // Title match
            if let session = sessions.first(where: {
                assignments[$0.id] == nil
                    && nonEmptyValue($0.jumpTarget?.paneTitle).map { snapshot.title.contains($0) } == true
            }) {
                assignments[session.id] = snapshot
            }
        }

        return assignments
    }

    private func correctedTmuxJumpTarget(
        for session: AgentSession,
        snapshot: TmuxPaneSnapshot
    ) -> JumpTarget? {
        guard var jumpTarget = session.jumpTarget else {
            return nil
        }

        var changed = false

        if nonEmptyValue(jumpTarget.terminalTTY) != snapshot.tty {
            jumpTarget.terminalTTY = snapshot.tty
            changed = true
        }

        if nonEmptyValue(jumpTarget.tmuxTarget) != snapshot.paneID {
            jumpTarget.tmuxTarget = snapshot.paneID
            changed = true
        }

        if let title = nonEmptyValue(snapshot.title),
           title != jumpTarget.paneTitle {
            jumpTarget.paneTitle = title
            changed = true
        }

        return changed ? jumpTarget : nil
    }

    // MARK: - Tmux fetching

    private func fetchTmuxSnapshots() -> [TmuxPaneSnapshot]? {
        guard let tmuxPath = TerminalCommandLineTools.tmuxPath() else {
            return nil
        }

        // Use a printable multi-char separator — tmux converts control
        // characters (0x09, 0x1F, etc.) to printable equivalents.
        // Use session:window.pane target format so the jump service can
        // extract session name for switch-client and session:window for
        // select-window. Also fetch pane_tty for TTY matching.
        let tmuxSep = "<|>"
        guard let output = SubprocessRunner.output(
            executablePath: tmuxPath,
            arguments: [
                "list-panes", "-a", "-F",
                "#{session_name}:#{window_index}.#{pane_index}\(tmuxSep)#{pane_tty}\(tmuxSep)#{pane_title}",
            ],
            timeout: Self.probeTimeout
        ) else {
            return nil
        }

        let lines = output.split(separator: "\n")

        return lines
            .compactMap { line in
                let parts = line.components(separatedBy: tmuxSep)
                guard parts.count == 3 else {
                    return nil
                }

                return TmuxPaneSnapshot(
                    paneID: parts[0],  // e.g. "rust-projects:5.3"
                    tty: parts[1],
                    title: parts[2]
                )
            }
    }

    // MARK: - Terminal.app matching

    private func matchTerminalSnapshots(
        _ snapshots: [TerminalTabSnapshot],
        to sessions: [AgentSession]
    ) -> [String: TerminalTabSnapshot] {
        var assignments: [String: TerminalTabSnapshot] = [:]

        for snapshot in snapshots {
            // TTY match.
            if let session = sessions.first(where: {
                assignments[$0.id] == nil
                    && nonEmptyValue($0.jumpTarget?.terminalTTY) == snapshot.tty
            }) {
                assignments[session.id] = snapshot
                continue
            }

            // Pane title match.
            if let session = sessions.first(where: {
                assignments[$0.id] == nil
                    && nonEmptyValue($0.jumpTarget?.paneTitle).map { snapshot.customTitle.contains($0) } == true
            }) {
                assignments[session.id] = snapshot
            }
        }

        return assignments
    }

    // MARK: - WezTerm-family matching

    private func matchWeztermFamilyPanes(
        _ panes: [WeztermFamilyPane],
        to sessions: [AgentSession]
    ) -> [String: WeztermFamilyPane] {
        var assignments: [String: WeztermFamilyPane] = [:]

        // Pass 1: pane ID match via terminalSessionID.
        for pane in panes {
            if let session = sessions.first(where: {
                assignments[$0.id] == nil
                    && nonEmptyValue($0.jumpTarget?.terminalSessionID) == "\(pane.paneID)"
            }) {
                assignments[session.id] = pane
            }
        }

        // Pass 2: TTY match.
        for pane in panes where !assignments.values.contains(where: { $0.paneID == pane.paneID }) {
            guard let paneTTY = nonEmptyValue(pane.ttyName) else { continue }
            if let session = sessions.first(where: {
                assignments[$0.id] == nil
                    && nonEmptyValue($0.jumpTarget?.terminalTTY) == paneTTY
            }) {
                assignments[session.id] = pane
            }
        }

        // Pass 3: working directory match.
        for pane in panes where !assignments.values.contains(where: { $0.paneID == pane.paneID }) {
            let paneCWD = normalizedPathForMatching(pane.workingDirectory)
            if let session = sessions.first(where: {
                assignments[$0.id] == nil
                    && paneCWD != nil
                    && normalizedPathForMatching($0.jumpTarget?.workingDirectory) == paneCWD
            }) {
                assignments[session.id] = pane
            }
        }

        // Pass 4: title match.
        for pane in panes where !assignments.values.contains(where: { $0.paneID == pane.paneID }) {
            if let session = sessions.first(where: {
                assignments[$0.id] == nil
                    && nonEmptyValue($0.jumpTarget?.paneTitle).map { pane.title.contains($0) } == true
            }) {
                assignments[session.id] = pane
            }
        }

        return assignments
    }

    private func correctedWeztermFamilyJumpTarget(
        for session: AgentSession,
        pane: WeztermFamilyPane,
        terminalName: String
    ) -> JumpTarget? {
        let displayName = terminalName == "kaku" ? "Kaku" : "WezTerm"
        let cwd = pane.workingDirectory
        let hadExistingJumpTarget = session.jumpTarget != nil
        var jumpTarget = session.jumpTarget ?? JumpTarget(
            terminalApp: displayName,
            workspaceName: URL(fileURLWithPath: cwd).lastPathComponent,
            paneTitle: pane.title,
            workingDirectory: cwd,
            terminalSessionID: "\(pane.paneID)"
        )

        var changed = !hadExistingJumpTarget

        if normalizedTerminalName(for: jumpTarget.terminalApp) != terminalName {
            jumpTarget.terminalApp = displayName
            changed = true
        }

        if nonEmptyValue(jumpTarget.terminalSessionID) != "\(pane.paneID)" {
            jumpTarget.terminalSessionID = "\(pane.paneID)"
            changed = true
        }

        if nonEmptyValue(jumpTarget.workingDirectory) != cwd {
            jumpTarget.workingDirectory = cwd
            changed = true
        }

        if let title = nonEmptyValue(pane.title), title != jumpTarget.paneTitle {
            jumpTarget.paneTitle = title
            changed = true
        }

        if let tty = nonEmptyValue(pane.ttyName), tty != jumpTarget.terminalTTY {
            jumpTarget.terminalTTY = tty
            changed = true
        }

        let workspaceName = URL(fileURLWithPath: cwd).lastPathComponent
        if !workspaceName.isEmpty, workspaceName != jumpTarget.workspaceName {
            jumpTarget.workspaceName = workspaceName
            changed = true
        }

        return changed ? jumpTarget : nil
    }

    // MARK: - Helpers

    private func needsGhosttyProbe(_ session: AgentSession) -> Bool {
        session.jumpTarget == nil && session.isProcessAlive
    }
}
