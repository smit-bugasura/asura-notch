import AppKit
import AsuraNotchCore
import Foundation

/// Finds out which sessions still have an agent at work behind them.
extension ProcessMonitoringCoordinator {
    /// A finished session of an app that never says when a conversation is closed
    /// leaves the notch after this time.
    private static let stalenessTimeout: TimeInterval = 600  // 10 minutes

    private enum ProcessMatch {
        case matched(AgentSession)
        case ambiguous
        case rejectedConflict
    }

    /// Returns the set of session IDs whose backing agent process is still
    /// alive, based on ``ActiveProcessSnapshot`` matching and per-tool
    /// heuristics (e.g. bundle-ID liveness for Cursor, PID matching for
    /// Codex/Claude/Gemini).
    func sessionIDsWithAliveProcesses(
        activeProcesses: [ActiveProcessSnapshot],
        isCodexAppRunning: Bool,
        isOpenCodeAppRunning: Bool? = nil
    ) -> Set<String> {
        var aliveIDs: Set<String> = []
        let sessions = state.sessions
        // `NSRunningApplication.runningApplications(withBundleIdentifier:)` can briefly
        // return nothing while the app runs, see `isCodexDesktopAppRunning`.
        let runningApps = NSWorkspace.shared.runningApplications
        let runningBundleIDs = Set(runningApps.compactMap(\.bundleIdentifier))
        let isOpenCodeAppRunning = isOpenCodeAppRunning ?? runningBundleIDs.contains("ai.opencode.desktop")
        let staleBefore = Date.now.addingTimeInterval(-Self.stalenessTimeout)

        // Codex CLI sessions: match by session ID directly.
        let codexProcessIDs = Set(
            activeProcesses
                .filter { $0.tool == .codex }
                .compactMap(\.sessionID)
        )
        // Codex.app sessions: keep alive while the desktop app is running.
        for session in sessions where session.tool == .codex && !session.isDemoSession {
            if session.isCodexAppSession {
                if session.isSessionEnded {
                    continue
                }
                let isStale = session.phase == .completed && session.updatedAt < staleBefore
                if isCodexAppRunning, !isStale {
                    aliveIDs.insert(session.id)
                }
            } else if codexProcessIDs.contains(session.id) {
                aliveIDs.insert(session.id)
            }
        }

        // Claude sessions: reuse the multi-pass matching from representedClaudeProcessKeys.
        let claudeProcesses = activeProcesses.filter { $0.tool == .claudeCode }
        let trackedClaudeSessions = sessions.filter { $0.tool == .claudeCode && !isSyntheticClaudeSession($0) }
        var claimedSessionIDs: Set<String> = []

        // Pass 1: exact session ID match.
        for process in claudeProcesses {
            guard let processSessionID = process.sessionID,
                  let matched = trackedClaudeSessions.first(where: {
                      !claimedSessionIDs.contains($0.id) && $0.id == processSessionID
                  }) else { continue }
            aliveIDs.insert(matched.id)
            claimedSessionIDs.insert(matched.id)
        }

        // Pass 2: transcript path match.
        for process in claudeProcesses {
            guard let transcriptPath = process.transcriptPath,
                  let matched = trackedClaudeSessions.first(where: {
                      !claimedSessionIDs.contains($0.id)
                          && $0.claudeMetadata?.transcriptPath == transcriptPath
                  }) else { continue }
            aliveIDs.insert(matched.id)
            claimedSessionIDs.insert(matched.id)
        }

        // Pass 3: TTY + CWD fallback match.
        for process in claudeProcesses {
            guard let matched = uniqueTrackedClaudeSession(
                for: process,
                sessions: trackedClaudeSessions,
                claimedSessionIDs: claimedSessionIDs
            ) else { continue }
            aliveIDs.insert(matched.id)
            claimedSessionIDs.insert(matched.id)
        }

        // OpenCode sessions are hook-managed, but OpenCode does not expose a stable
        // session ID through process discovery. Match each active OpenCode process
        // to at most one tracked session.
        // Do not filter by `isHookManaged` here because restored sessions drop that flag.
        let trackedOpenCodeSessions = sessions.filter { $0.tool == .openCode && !$0.isDemoSession }
        aliveIDs.formUnion(sessionIDsMatched(
            by: activeProcesses.filter { $0.tool == .openCode },
            in: trackedOpenCodeSessions,
            keepsAllWithoutMatch: false
        ))

        if isOpenCodeAppRunning {
            for session in trackedOpenCodeSessions where session.jumpTarget?.terminalApp == "OpenCode.app" {
                if session.isSessionEnded { continue }
                let isStale = session.phase == .completed && session.updatedAt < staleBefore
                if !isStale {
                    aliveIDs.insert(session.id)
                }
            }
        }

        // Gemini sessions are hook-managed, but Gemini does not expose a stable
        // session ID through process discovery. Match each active Gemini process
        // to at most one tracked session, preferring the freshest transcript in
        // the same workspace while still keeping idle transcripts alive as long
        // as the Gemini CLI process remains running.
        let geminiProcesses = activeProcesses.filter { $0.tool == .geminiCLI }
        let trackedGeminiSessions = sessions.filter { $0.tool == .geminiCLI && !$0.isDemoSession }
        var claimedGeminiSessionIDs: Set<String> = []
        for process in geminiProcesses {
            guard let matched = uniqueTrackedGeminiSession(
                for: process,
                sessions: trackedGeminiSessions,
                claimedSessionIDs: claimedGeminiSessionIDs
            ) else {
                continue
            }
            aliveIDs.insert(matched.id)
            claimedGeminiSessionIDs.insert(matched.id)
        }

        // Kimi sessions are hook-managed and use UUIDs that Asura Notch cannot
        // recover from ps/lsof. ZCode sessions all share one Electron app process.
        // As long as any process of the tool exists, keep every tracked session of
        // it alive so Stop/completed sessions don't get evicted by the hook-managed
        // liveness fallback in SessionState.markProcessLiveness.
        for tool in [AgentTool.kimiCLI, .zcode] where activeProcesses.contains(where: { $0.tool == tool }) {
            for session in sessions where session.tool == tool && !session.isDemoSession {
                aliveIDs.insert(session.id)
            }
        }

        // Antigravity spans three surfaces (Desktop app, IDE, CLI `agy`) sharing
        // `~/.gemini/config/hooks.json`. Keep each tracked session alive while its
        // owning surface has a live process (or running macOS app bundle).
        let trackedAntigravitySessions = sessions.filter {
            $0.tool == .antigravity && !$0.isDemoSession && !$0.isSessionEnded
        }
        if !trackedAntigravitySessions.isEmpty {
            let antigravityProcesses = activeProcesses.filter { $0.tool == .antigravity }
            let hasDesktop = runningBundleIDs.contains(AntigravityRuntime.desktopBundleIdentifier)
                || antigravityProcesses.contains { $0.terminalApp == AntigravityRuntime.desktopAppName }
            let hasIDE = runningBundleIDs.contains(AntigravityRuntime.ideBundleIdentifier)
                || antigravityProcesses.contains { $0.terminalApp == AntigravityRuntime.ideAppName }
            let cliProcesses = antigravityProcesses.filter {
                $0.terminalApp != AntigravityRuntime.desktopAppName
                    && $0.terminalApp != AntigravityRuntime.ideAppName
            }

            aliveIDs.formUnion(sessionIDsMatched(
                by: cliProcesses,
                in: trackedAntigravitySessions.filter { $0.antigravityMetadata?.surface == .cli },
                keepsAllWithoutMatch: true
            ))

            for session in trackedAntigravitySessions {
                switch session.antigravityMetadata?.surface ?? .desktop {
                case .desktop:
                    if hasDesktop {
                        aliveIDs.insert(session.id)
                    }
                case .ide:
                    if hasIDE {
                        aliveIDs.insert(session.id)
                    }
                case .cli:
                    break
                }
            }
        }

        // Grok sessions are hook-managed. Process discovery sees a `grok`
        // binary but cannot recover Grok's session UUID from ps/lsof.
        // Prefer TTY / CWD matches when unique; otherwise use a conservative
        // fallback (same idea as Kimi): while any Grok process is alive, keep
        // non-ended Grok sessions in the alive set so the hook-managed
        // processNotSeenCount path does not kill them after two scans.
        // Explicit SessionEnd still wins — ended sessions are skipped here and
        // ignored by SessionState.markProcessLiveness once isSessionEnded.
        aliveIDs.formUnion(sessionIDsMatched(
            by: activeProcesses.filter { $0.tool == .grokBuild },
            in: sessions.filter { $0.tool == .grokBuild && !$0.isDemoSession && !$0.isSessionEnded },
            keepsAllWithoutMatch: true
        ))

        // Hermes sessions are hook-managed. ps/lsof can see the Hermes TUI
        // processes (node ui-tui/entry.js + python tui_gateway.entry) but
        // cannot recover a Hermes session ID, so no unique per-session match
        // is possible (same situation as Grok). While any Hermes process is
        // alive, keep non-ended Hermes sessions in the alive set so the
        // hook-managed processNotSeenCount path does not evict them two
        // polls after their last hook event. Explicit SessionEnd still wins —
        // ended sessions are skipped here and ignored by
        // SessionState.markProcessLiveness once isSessionEnded.
        // Completed sessions expire after a staleness window (same as Codex,
        // Cursor, Claude Desktop) so idle sessions don't accumulate forever.
        let hasHermesProcess = activeProcesses.contains { $0.tool == .hermes }
        if hasHermesProcess {
            for session in sessions
            where session.tool == .hermes && !session.isDemoSession && !session.isSessionEnded {
                let isStale = session.phase == .completed && session.updatedAt < staleBefore
                if !isStale {
                    aliveIDs.insert(session.id)
                }
            }
        }

        // Cursor sessions: prefer concrete cursor-agent processes when they
        // are visible (Cursor CLI / integrated terminal), then fall back to
        // app-level liveness for IDE-only hook sessions where there is no
        // stable subprocess to match.
        let cursorProcesses = activeProcesses.filter { $0.tool == .cursor }
        let trackedCursorSessions = sessions.filter { $0.tool == .cursor && !$0.isDemoSession }
        var claimedCursorSessionIDs: Set<String> = []
        for process in cursorProcesses {
            guard let matched = uniqueTrackedCursorSession(
                for: process,
                sessions: trackedCursorSessions,
                claimedSessionIDs: claimedCursorSessionIDs
            ) else {
                continue
            }

            aliveIDs.insert(matched.id)
            claimedCursorSessionIDs.insert(matched.id)
        }

        let isCursorRunning = !NSRunningApplication.runningApplications(
            withBundleIdentifier: "com.todesktop.230313mzl4w4u92"
        ).isEmpty
        if isCursorRunning {
            for session in trackedCursorSessions where !claimedCursorSessionIDs.contains(session.id) {
                if session.isSessionEnded { continue }
                if normalizedTTYForMatching(session.jumpTarget?.terminalTTY) != nil { continue }
                let isStale = session.phase == .completed && session.updatedAt < staleBefore
                if !isStale {
                    aliveIDs.insert(session.id)
                }
            }
        }

        // Claude.app ("local agent mode") and Conductor (conductor.build) run Claude
        // Code as a subprocess without a TTY that ps/lsof discovery never sees, so the
        // hook-managed liveness fallback in SessionState.markProcessLiveness would evict
        // these sessions two scans after they appear (#510). Keep them alive while the
        // app is running, but let completed sessions expire after a staleness window:
        // there is no per-conversation "closed" signal beyond the SessionEnd hook.
        // The sessions are identified by the terminalApp tag stamped by the hook.
        for (app, bundleID) in [("Claude.app", "com.anthropic.claudefordesktop"), ("Conductor", "com.conductor.app")]
        where runningBundleIDs.contains(bundleID) {
            for session in sessions
            where session.tool == .claudeCode
                && !session.isDemoSession
                && session.jumpTarget?.terminalApp == app {
                if session.isSessionEnded { continue }
                let isStale = session.phase == .completed && session.updatedAt < staleBefore
                if !isStale {
                    aliveIDs.insert(session.id)
                }
            }
        }

        // Any other app that runs agents without a terminal, such as T3 Code: its
        // sessions follow the app, known to us or not, like the ones above.
        let runningAppNames = runningApps.compactMap { $0.localizedName?.lowercased() }
        for session in sessions {
            guard let app = session.jumpTarget?.terminalApp, app == "T3 Code" || !TerminalJumpService.isKnown(app),
                  normalizedTTYForMatching(session.jumpTarget?.terminalTTY) == nil,
                  !session.isRemote, !session.isDemoSession, !session.isSessionEnded,
                  // "T3 Code" also runs as "T3 Code (Beta)".
                  runningAppNames.contains(where: { $0.hasPrefix(app.lowercased()) }) else { continue }
            let isStale = session.phase == .completed && session.updatedAt < staleBefore
            if !isStale { aliveIDs.insert(session.id) }
        }

        // Synthetic sessions: always alive if the process exists.
        for session in sessions where isSyntheticClaudeSession(session) {
            aliveIDs.insert(session.id)
        }

        return aliveIDs
    }

    /// Gives each process at most one session. A process that fits more than one keeps all
    /// the others alive too, so that none is ended by mistake. `keepsAllWithoutMatch` does
    /// the same when every process turned out to belong elsewhere.
    private func sessionIDsMatched(
        by processes: [ActiveProcessSnapshot],
        in sessions: [AgentSession],
        keepsAllWithoutMatch: Bool
    ) -> Set<String> {
        var claimedSessionIDs: Set<String> = []
        var hasUnmatchedProcess = false
        for process in processes {
            switch uniqueTrackedSession(for: process, sessions: sessions, claimedSessionIDs: claimedSessionIDs) {
            case .matched(let matched):
                claimedSessionIDs.insert(matched.id)
            case .ambiguous:
                hasUnmatchedProcess = true
            case .rejectedConflict:
                break
            }
        }

        if hasUnmatchedProcess || (keepsAllWithoutMatch && !processes.isEmpty && claimedSessionIDs.isEmpty) {
            return Set(sessions.map(\.id))
        }
        return claimedSessionIDs
    }

    /// Unique TTY (+ optional CWD check), then unique CWD. No blind
    /// single-session attach without a signal.
    private func uniqueTrackedSession(
        for process: ActiveProcessSnapshot,
        sessions: [AgentSession],
        claimedSessionIDs: Set<String>
    ) -> ProcessMatch {
        let unclaimedSessions = sessions.filter { !claimedSessionIDs.contains($0.id) }
        guard !unclaimedSessions.isEmpty else {
            return .ambiguous
        }

        if let terminalTTY = normalizedTTYForMatching(process.terminalTTY) {
            let candidates = unclaimedSessions.filter {
                normalizedTTYForMatching($0.jumpTarget?.terminalTTY) == terminalTTY
            }
            if candidates.count == 1 {
                let candidate = candidates[0]
                if let processCWD = normalizedPathForMatching(process.workingDirectory),
                   let sessionCWD = normalizedPathForMatching(candidate.jumpTarget?.workingDirectory),
                   processCWD != sessionCWD {
                    // TTY matched, but CWD explicitly differs (e.g., terminal tab was reused in another directory).
                    return .rejectedConflict
                }
                return .matched(candidate)
            }
            if !candidates.isEmpty {
                if let processCWD = normalizedPathForMatching(process.workingDirectory) {
                    let cwdCandidates = candidates.filter {
                        normalizedPathForMatching($0.jumpTarget?.workingDirectory) == processCWD
                    }
                    if cwdCandidates.count == 1 {
                        return .matched(cwdCandidates[0])
                    }
                }
                return .ambiguous
            }
        }

        if let processCWD = normalizedPathForMatching(process.workingDirectory) {
            let workspaceMatches = unclaimedSessions.filter {
                normalizedPathForMatching($0.jumpTarget?.workingDirectory) == processCWD
            }
            if workspaceMatches.count == 1 {
                return .matched(workspaceMatches[0])
            }
        }

        // We require at least a positive match on TTY or CWD.
        // Do not blindly link the process just because only one session remains.
        return .ambiguous
    }

    private func uniqueTrackedGeminiSession(
        for process: ActiveProcessSnapshot,
        sessions: [AgentSession],
        claimedSessionIDs: Set<String>
    ) -> AgentSession? {
        let unclaimedSessions = sessions.filter { !claimedSessionIDs.contains($0.id) }
        guard !unclaimedSessions.isEmpty else {
            return nil
        }

        if let transcriptPath = process.transcriptPath,
           let transcriptMatched = unclaimedSessions.first(where: { $0.geminiMetadata?.transcriptPath == transcriptPath }) {
            return transcriptMatched
        }

        if let processWorkingDirectory = process.workingDirectory {
            let workspaceMatches = unclaimedSessions.filter {
                $0.jumpTarget?.workingDirectory == processWorkingDirectory
            }
            if !workspaceMatches.isEmpty {
                return preferredGeminiSession(from: workspaceMatches)
            }
            return nil
        }

        return unclaimedSessions.count == 1 ? unclaimedSessions[0] : nil
    }

    private func preferredGeminiSession(from sessions: [AgentSession]) -> AgentSession? {
        sessions.max { lhs, rhs in
            let lhsDate = modificationDate(atPath: lhs.geminiMetadata?.transcriptPath) ?? .distantPast
            let rhsDate = modificationDate(atPath: rhs.geminiMetadata?.transcriptPath) ?? .distantPast
            if lhsDate == rhsDate {
                return lhs.updatedAt < rhs.updatedAt
            }
            return lhsDate < rhsDate
        }
    }

    private func modificationDate(atPath path: String?) -> Date? {
        guard let path, !path.isEmpty else {
            return nil
        }

        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        return attributes?[.modificationDate] as? Date
    }
}
