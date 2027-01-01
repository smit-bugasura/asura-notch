import AppKit
import Foundation
import Observation
import AsuraNotchCore

typealias ActiveProcessSnapshot = ActiveAgentProcessDiscovery.ProcessSnapshot

@MainActor
@Observable
final class ProcessMonitoringCoordinator {
    var isResolvingInitialLiveSessions = false

    @ObservationIgnored
    var syntheticClaudeSessionPrefix = ""

    @ObservationIgnored
    var stateAccessor: (() -> SessionState)?

    @ObservationIgnored
    var stateUpdater: ((SessionState) -> Void)?

    @ObservationIgnored
    var onSessionsReconciled: (() -> Void)?

    @ObservationIgnored
    var onPersistenceNeeded: (() -> Void)?

    /// Fires when Codex.app is detected as running / no longer running.
    @ObservationIgnored
    var onCodexAppRunningChanged: ((_ isRunning: Bool) -> Void)?

    /// Fires on each monitor tick while Codex.app is running (every 10s, or 2s at startup).
    @ObservationIgnored
    var onCodexAppMaintenanceTick: (() -> Void)?

    @ObservationIgnored
    let activeAgentProcessDiscovery = ActiveAgentProcessDiscovery()

    @ObservationIgnored
    private let terminalSessionAttachmentProbe = TerminalSessionAttachmentProbe()

    @ObservationIgnored
    private let terminalJumpTargetResolver = TerminalJumpTargetResolver()

    @ObservationIgnored
    private var sessionAttachmentMonitorTask: Task<Void, Never>?

    @ObservationIgnored
    private var wasCodexAppRunning = false

    private static let startupPollInterval: TimeInterval = 2
    private static let codexAppRunningProbeInterval: TimeInterval = 10
    private static let activePollInterval: TimeInterval = 60
    private static let idlePollInterval: TimeInterval = 300
    /// Without macOS's permission to ask a terminal, no scan can finish the startup.
    /// After these the normal interval applies, or the scans would drain the battery.
    private static let maximumStartupScans = 10
    private static let piHeartbeatTimeout: TimeInterval = 45

    static func monitoringPollInterval(
        isResolvingInitialLiveSessions: Bool,
        hasTrackedLiveSessions: Bool
    ) -> TimeInterval {
        if isResolvingInitialLiveSessions {
            return startupPollInterval
        }

        return hasTrackedLiveSessions ? activePollInterval : idlePollInterval
    }

    static func monitoringWakeInterval(
        isResolvingInitialLiveSessions: Bool,
        hasTrackedLiveSessions: Bool
    ) -> TimeInterval {
        min(
            codexAppRunningProbeInterval,
            monitoringPollInterval(
                isResolvingInitialLiveSessions: isResolvingInitialLiveSessions,
                hasTrackedLiveSessions: hasTrackedLiveSessions
            )
        )
    }

    static func shouldPerformFullMonitorReconcile(
        now: Date,
        nextFullReconcileAt: Date,
        isResolvingInitialLiveSessions: Bool,
        hasTrackedLiveSessions: Bool,
        hadTrackedLiveSessions: Bool
    ) -> Bool {
        if isResolvingInitialLiveSessions {
            return true
        }
        if hasTrackedLiveSessions, !hadTrackedLiveSessions {
            return true
        }
        return now >= nextFullReconcileAt
    }

    var state: SessionState {
        get { stateAccessor?() ?? SessionState() }
        set { stateUpdater?(newValue) }
    }

    // MARK: - Monitoring lifecycle

    func startMonitoringIfNeeded() {
        guard sessionAttachmentMonitorTask == nil else {
            return
        }

        sessionAttachmentMonitorTask = Task { @MainActor [weak self] in
            guard let self else {
                return
            }

            var nextFullReconcileAt = Date.distantPast
            var hadTrackedLiveSessions = false
            var startupScans = 0

            while !Task.isCancelled {
                let liveSessions = self.state.sessions.filter(\.isTrackedLiveSession)
                let hasTrackedLiveSessions = !liveSessions.isEmpty
                let shouldRunFullReconcile = Self.shouldPerformFullMonitorReconcile(
                    now: Date(),
                    nextFullReconcileAt: nextFullReconcileAt,
                    isResolvingInitialLiveSessions: self.isResolvingInitialLiveSessions,
                    hasTrackedLiveSessions: hasTrackedLiveSessions,
                    hadTrackedLiveSessions: hadTrackedLiveSessions
                )

                if shouldRunFullReconcile {
                    let discovery = self.activeAgentProcessDiscovery
                    let probe = self.terminalSessionAttachmentProbe
                    let resolver = self.terminalJumpTargetResolver
                    let shouldResolveTerminals = hasTrackedLiveSessions
                    let (snapshots, ghosttyAvail, terminalAvail, itermAvail, jumpTargets) = await Task.detached(priority: .utility) {
                        let s = discovery.discover()
                        let g: TerminalSessionAttachmentProbe.SnapshotAvailability<TerminalSessionAttachmentProbe.GhosttyTerminalSnapshot>
                        let t: TerminalSessionAttachmentProbe.SnapshotAvailability<TerminalSessionAttachmentProbe.TerminalTabSnapshot>
                        let i: TerminalSessionAttachmentProbe.SnapshotAvailability<TerminalSessionAttachmentProbe.ITermSessionSnapshot>
                        let j: [String: JumpTarget]

                        if shouldResolveTerminals {
                            g = probe.ghosttySnapshotAvailability()
                            t = probe.terminalSnapshotAvailability()
                            i = probe.itermSnapshotAvailability()
                            j = resolver.resolveJumpTargets(for: liveSessions, activeProcesses: s)
                        } else {
                            g = .available([], appIsRunning: false)
                            t = .available([], appIsRunning: false)
                            i = .available([], appIsRunning: false)
                            j = [:]
                        }

                        return (s, g, t, i, j)
                    }.value
                    let isCodexAppRunning = Self.isCodexDesktopAppRunning()
                    self.reconcileSessionAttachments(
                        activeProcesses: snapshots,
                        ghosttyAvailability: ghosttyAvail,
                        terminalAvailability: terminalAvail,
                        itermAvailability: itermAvail,
                        preResolvedJumpTargets: jumpTargets,
                        observedCodexAppRunning: isCodexAppRunning
                    )
                    if isCodexAppRunning {
                        self.onCodexAppMaintenanceTick?()
                    }

                    if self.isResolvingInitialLiveSessions {
                        startupScans += 1
                        if startupScans >= Self.maximumStartupScans { self.isResolvingInitialLiveSessions = false }
                    }

                    let pollInterval = Self.monitoringPollInterval(
                        isResolvingInitialLiveSessions: self.isResolvingInitialLiveSessions,
                        hasTrackedLiveSessions: self.state.sessions.contains(where: \.isTrackedLiveSession)
                    )
                    nextFullReconcileAt = Date().addingTimeInterval(pollInterval)
                    hadTrackedLiveSessions = self.state.sessions.contains(where: \.isTrackedLiveSession)
                } else {
                    let isCodexAppRunning = Self.isCodexDesktopAppRunning()
                    self.reconcileCodexAppRunningState(isCodexAppRunning)
                    if isCodexAppRunning {
                        self.onCodexAppMaintenanceTick?()
                    }
                    hadTrackedLiveSessions = hasTrackedLiveSessions
                }

                self.expireStalePiHeartbeatSessions()

                let wakeInterval = Self.monitoringWakeInterval(
                    isResolvingInitialLiveSessions: self.isResolvingInitialLiveSessions,
                    hasTrackedLiveSessions: self.state.sessions.contains(where: \.isTrackedLiveSession)
                )
                try? await Task.sleep(for: .milliseconds(Int(wakeInterval * 1_000)))
            }
        }
    }

    private func reconcileCodexAppRunningState(_ isCodexAppRunning: Bool) {
        if isCodexAppRunning != wasCodexAppRunning {
            wasCodexAppRunning = isCodexAppRunning
            onCodexAppRunningChanged?(isCodexAppRunning)
        }
    }

    // MARK: - Reconciliation

    private func reconcileSessionAttachments(
        activeProcesses: [ActiveProcessSnapshot],
        ghosttyAvailability: TerminalSessionAttachmentProbe.SnapshotAvailability<TerminalSessionAttachmentProbe.GhosttyTerminalSnapshot>,
        terminalAvailability: TerminalSessionAttachmentProbe.SnapshotAvailability<TerminalSessionAttachmentProbe.TerminalTabSnapshot>,
        itermAvailability: TerminalSessionAttachmentProbe.SnapshotAvailability<TerminalSessionAttachmentProbe.ITermSessionSnapshot>,
        preResolvedJumpTargets: [String: JumpTarget],
        observedCodexAppRunning isCodexAppRunning: Bool
    ) {
        // Work on a local copy to avoid triggering didSet (and its queue.sync +
        // view invalidation) on every intermediate mutation.
        let originalState = state
        var local = originalState

        let sanitizedSessions = sanitizeCrossToolGhosttyJumpTargets(in: local.sessions)
        if sanitizedSessions != local.sessions {
            local = SessionState(sessions: sanitizedSessions)
        }

        let mergedClaudeSessions = mergedWithSyntheticClaudeSessions(
            existingSessions: local.sessions,
            activeProcesses: activeProcesses
        )
        let mergedSessions = mergedWithSyntheticCursorSessions(
            existingSessions: mergedClaudeSessions,
            activeProcesses: activeProcesses
        )
        if mergedSessions != local.sessions {
            local = SessionState(sessions: mergedSessions)
        }

        // Adopt process TTYs inline on local copy.
        adoptProcessTTYsForClaudeSessions(activeProcesses: activeProcesses, sessions: &local)
        adoptProcessTTYsForCursorSessions(activeProcesses: activeProcesses, sessions: &local)

        // Detect Codex.app running state BEFORE the empty-sessions early
        // return — we need to fire the callback on a brand-new Codex.app
        // launch even when no sessions exist yet, so the app-server
        // coordinator can connect and report threads.
        reconcileCodexAppRunningState(isCodexAppRunning)
        let sessions = local.sessions.filter(\.isTrackedLiveSession)
        guard !sessions.isEmpty else {
            // Flush local changes only if something actually changed.
            if local != originalState {
                state = local
            }
            isResolvingInitialLiveSessions = false
            return
        }

        let resolutionReport = terminalSessionAttachmentProbe.sessionResolutionReport(
            for: sessions,
            ghosttyAvailability: ghosttyAvailability,
            terminalAvailability: terminalAvailability,
            itermAvailability: itermAvailability,
            activeProcesses: activeProcesses,
            allowRecentAttachmentGrace: !isResolvingInitialLiveSessions
        )
        let resolutions = resolutionReport.resolutions
        let attachmentUpdates = resolutions.mapValues { $0.attachmentState }
        let jumpTargetUpdates = resolutions.reduce(into: [String: JumpTarget]()) { partialResult, entry in
            if let correctedJumpTarget = entry.value.correctedJumpTarget {
                partialResult[entry.key] = correctedJumpTarget
            }
        }

        _ = local.reconcileAttachmentStates(attachmentUpdates)
        _ = local.reconcileJumpTargets(jumpTargetUpdates)

        // Phase 1: populate isProcessAlive in parallel with existing system.
        let aliveIDs = sessionIDsWithAliveProcesses(
            activeProcesses: activeProcesses,
            isCodexAppRunning: isCodexAppRunning
        )
        _ = local.markProcessLiveness(
            aliveSessionIDs: aliveIDs,
            isCodexAppRunning: isCodexAppRunning
        )

        // Resolved off the main thread, because it runs AppleScript.
        _ = local.reconcileJumpTargets(preResolvedJumpTargets)

        // Phase 4: remove sessions that are no longer visible.
        _ = local.removeInvisibleSessions()

        // Single state assignment — triggers didSet exactly once.
        // Compare against the original snapshot to catch all mutations
        // (including liveness and resolver jump targets) and skip the
        // write when nothing actually changed, avoiding unnecessary
        // SwiftUI view invalidation.
        let anyChange = local != originalState
        if anyChange {
            state = local
        }
        if resolutionReport.isAuthoritative {
            isResolvingInitialLiveSessions = false
        }
        guard anyChange else { return }
        onSessionsReconciled?()
        onPersistenceNeeded?()
    }

    private func expireStalePiHeartbeatSessions(now: Date = .now) {
        var local = state
        let expired = local.expireStalePiHeartbeats(
            before: now.addingTimeInterval(-Self.piHeartbeatTimeout)
        )
        guard !expired.isEmpty else { return }

        _ = local.removeInvisibleSessions()
        state = local
        onSessionsReconciled?()
        onPersistenceNeeded?()
    }

    /// Check whether Codex.app is currently running.  Uses
    /// `NSWorkspace.shared.runningApplications` directly because
    /// `NSRunningApplication.runningApplications(withBundleIdentifier:)`
    /// has been observed to intermittently return an empty array even
    /// when the app is running (likely a brief indexing window after
    /// app launch / conversation switch), which would cause Asura Notch
    /// to incorrectly kill visible Codex sessions.
    static func isCodexDesktopAppRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains { app in
            app.bundleIdentifier == "com.openai.codex"
        }
    }

    /// Check whether the Claude desktop app is currently running.  Uses
    /// `NSWorkspace.shared.runningApplications` for the same reason as
    /// ``isCodexDesktopAppRunning()`` — the
    /// `NSRunningApplication.runningApplications(withBundleIdentifier:)` API
    /// can transiently return an empty array even while the app is running,
    /// which would flicker visible Claude Desktop sessions out of the island.
    static func isClaudeDesktopAppRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains { app in
            app.bundleIdentifier == "com.anthropic.claudefordesktop"
        }
    }
}
