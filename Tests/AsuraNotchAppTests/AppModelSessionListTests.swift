import Foundation
import Testing
@testable import AsuraNotchApp
import AsuraNotchCore

@MainActor
@Suite(.serialized)
struct AppModelSessionListTests {
    init() {
        [
            "appearance.island.v8.stateIndicator",
            "appearance.island.v8.sessionGroup",
            "appearance.island.v8.sessionSort",
            "appearance.island.v8.completedStaleThreshold",
            "appearance.island.v8.notch.rightSlot",
            "appearance.island.v8.notch.centerLabel",
            "appearance.island.v8.notch.stateIndicator",
            "appearance.island.v8.notch.sessionGroup",
            "appearance.island.v8.notch.sessionSort",
            "appearance.island.v8.notch.completedStaleThreshold",
            "appearance.island.v8.notch.idleSessions",
            "appearance.island.v8.topBar.rightSlot",
            "appearance.island.v8.topBar.centerLabel",
            "appearance.island.v8.topBar.stateIndicator",
            "appearance.island.v8.topBar.sessionGroup",
            "appearance.island.v8.topBar.sessionSort",
            "appearance.island.v8.topBar.completedStaleThreshold",
            "appearance.island.v8.topBar.idleSessions",
            "app.suppressFrontmostNotifications",
            "overlay.sound.muted",
        ].forEach(UserDefaults.standard.removeObject(forKey:))
    }

    @Test
    func notchListSessionsOnlyIncludeLiveAttachedSessions() {
        let now = Date(timeIntervalSince1970: 2_000)
        let model = AppModel()

        var liveSession = AgentSession(
            id: "live-session",
            title: "Claude · active",
            tool: .claudeCode,
            origin: .live,
            attachmentState: .attached,
            phase: .running,
            summary: "Running",
            updatedAt: now,
            jumpTarget: JumpTarget(
                terminalApp: "Ghostty",
                workspaceName: "active",
                paneTitle: "claude ~/active",
                workingDirectory: "/tmp/active",
                terminalSessionID: "ghostty-1"
            ),
            claudeMetadata: ClaudeSessionMetadata(
                transcriptPath: "/tmp/live.jsonl",
                currentTool: "Task"
            )
        )
        liveSession.isProcessAlive = true

        model.state = SessionState(
            sessions: [
                liveSession,
                AgentSession(
                    id: "recent-session",
                    title: "Claude · recent",
                    tool: .claudeCode,
                    origin: .live,
                    attachmentState: .stale,
                    phase: .completed,
                    summary: "Finished",
                    updatedAt: now.addingTimeInterval(-300),
                    jumpTarget: JumpTarget(
                        terminalApp: "Ghostty",
                        workspaceName: "recent",
                        paneTitle: "claude ~/recent",
                        workingDirectory: "/tmp/recent",
                        terminalSessionID: "ghostty-2"
                    ),
                    claudeMetadata: ClaudeSessionMetadata(
                        transcriptPath: "/tmp/recent.jsonl",
                        lastAssistantMessage: "Finished"
                    )
                ),
            ]
        )

        #expect(model.surfacedSessions.map(\.id) == ["live-session"])
        #expect(model.recentSessions.map(\.id) == ["recent-session"])
        #expect(model.notchListSessions.map(\.id) == ["live-session"])
    }

    @Test
    func notchListDeduplicatesSessionsSharingTheSameLiveGhosttyTerminal() {
        let now = Date(timeIntervalSince1970: 2_000)
        let model = AppModel()

        var runningLive = AgentSession(
            id: "running-live",
            title: "Codex · asura-notch",
            tool: .codex,
            origin: .live,
            attachmentState: .attached,
            phase: .running,
            summary: "Current live turn",
            updatedAt: now,
            jumpTarget: JumpTarget(
                terminalApp: "Ghostty",
                workspaceName: "asura-notch",
                paneTitle: "codex ~/p/asura-notch",
                workingDirectory: "/tmp/asura-notch",
                terminalSessionID: "ghostty-split-1"
            )
        )
        runningLive.isProcessAlive = true

        var oldTurnSameSplit = AgentSession(
            id: "old-turn-same-split",
            title: "Codex · asura-notch",
            tool: .codex,
            origin: .live,
            attachmentState: .attached,
            phase: .completed,
            summary: "Historical turn on the same split",
            updatedAt: now.addingTimeInterval(-90),
            jumpTarget: JumpTarget(
                terminalApp: "Ghostty",
                workspaceName: "asura-notch",
                paneTitle: "codex ~/p/asura-notch",
                workingDirectory: "/tmp/asura-notch",
                terminalSessionID: "ghostty-split-1"
            )
        )
        oldTurnSameSplit.isProcessAlive = true

        var otherLive = AgentSession(
            id: "other-live",
            title: "Codex · asura-notch",
            tool: .codex,
            origin: .live,
            attachmentState: .attached,
            phase: .completed,
            summary: "Another live split",
            updatedAt: now.addingTimeInterval(-30),
            jumpTarget: JumpTarget(
                terminalApp: "Ghostty",
                workspaceName: "asura-notch",
                paneTitle: "codex ~/p/asura-notch",
                workingDirectory: "/tmp/asura-notch",
                terminalSessionID: "ghostty-split-2"
            )
        )
        otherLive.isProcessAlive = true

        model.state = SessionState(
            sessions: [runningLive, oldTurnSameSplit, otherLive]
        )

        #expect(model.surfacedSessions.map(\.id) == ["running-live", "other-live"])
        #expect(model.recentSessions.map(\.id).contains("old-turn-same-split"))
        #expect(model.liveSessionCount == 2)
        #expect(model.liveRunningCount == 1)
        #expect(model.liveAttentionCount == 0)
    }

    @Test
    func notchListKeepsDistinctCodexAppThreadsInTheSameWorkspace() {
        let now = Date(timeIntervalSince1970: 2_000)
        let model = AppModel()

        var firstThread = AgentSession(
            id: "codex-app-thread-1",
            title: "Codex · asura-notch",
            tool: .codex,
            origin: .live,
            attachmentState: .attached,
            phase: .completed,
            summary: "First Codex.app thread",
            updatedAt: now,
            jumpTarget: JumpTarget(
                terminalApp: "Codex.app",
                workspaceName: "asura-notch",
                paneTitle: "Codex · asura-notch",
                workingDirectory: "/tmp/asura-notch",
                codexThreadID: "codex-app-thread-1"
            )
        )
        firstThread.isCodexAppSession = true
        firstThread.isProcessAlive = true

        var secondThread = AgentSession(
            id: "codex-app-thread-2",
            title: "Codex · asura-notch",
            tool: .codex,
            origin: .live,
            attachmentState: .attached,
            phase: .completed,
            summary: "Second Codex.app thread",
            updatedAt: now.addingTimeInterval(-30),
            jumpTarget: JumpTarget(
                terminalApp: "Codex.app",
                workspaceName: "asura-notch",
                paneTitle: "Codex · asura-notch",
                workingDirectory: "/tmp/asura-notch",
                codexThreadID: "codex-app-thread-2"
            )
        )
        secondThread.isCodexAppSession = true
        secondThread.isProcessAlive = true

        model.state = SessionState(sessions: [firstThread, secondThread])

        #expect(model.surfacedSessions.map(\.id) == ["codex-app-thread-1", "codex-app-thread-2"])
        #expect(model.liveSessionCount == 2)
    }

    @Test
    func sessionBootstrapPlaceholderAppearsWhileStartupResolutionIsPending() {
        let now = Date(timeIntervalSince1970: 2_000)
        let model = AppModel()
        model.isResolvingInitialLiveSessions = true
        model.state = SessionState(
            sessions: [
                AgentSession(
                    id: "recovered-session",
                    title: "Codex · asura-notch",
                    tool: .codex,
                    origin: .live,
                    attachmentState: .stale,
                    phase: .running,
                    summary: "Recovered from cache",
                    updatedAt: now
                ),
            ]
        )

        #expect(model.liveSessionCount == 0)
        #expect(model.shouldShowSessionBootstrapPlaceholder)
    }

    @Test
    func sessionBootstrapPlaceholderClearsOnceALiveSessionIsConfirmed() {
        let now = Date(timeIntervalSince1970: 2_000)
        let model = AppModel()
        model.isResolvingInitialLiveSessions = true

        var liveSession = AgentSession(
            id: "live-session",
            title: "Codex · asura-notch",
            tool: .codex,
            origin: .live,
            attachmentState: .attached,
            phase: .running,
            summary: "Working",
            updatedAt: now
        )
        liveSession.isProcessAlive = true

        model.state = SessionState(sessions: [liveSession])

        #expect(model.liveSessionCount == 1)
        #expect(!model.shouldShowSessionBootstrapPlaceholder)
    }

    @Test
    func freshCompletedSessionsSortAheadOfV8StaleCompletedSessions() {
        let now = Date()
        let model = AppModel()

        var staleCompleted = AgentSession(
            id: "stale-completed",
            title: "Codex · stale",
            tool: .codex,
            origin: .live,
            attachmentState: .attached,
            phase: .completed,
            summary: "Finished earlier",
            updatedAt: now.addingTimeInterval(-301),
            jumpTarget: JumpTarget(
                terminalApp: "Ghostty",
                workspaceName: "stale",
                paneTitle: "codex ~/stale",
                workingDirectory: "/tmp/stale",
                terminalSessionID: "ghostty-stale"
            )
        )
        staleCompleted.isProcessAlive = true

        var freshCompleted = AgentSession(
            id: "fresh-completed",
            title: "Codex · fresh",
            tool: .codex,
            origin: .live,
            attachmentState: .attached,
            phase: .completed,
            summary: "Finished just now",
            updatedAt: now.addingTimeInterval(-299),
            jumpTarget: JumpTarget(
                terminalApp: "Ghostty",
                workspaceName: "fresh",
                paneTitle: "codex ~/fresh",
                workingDirectory: "/tmp/fresh",
                terminalSessionID: "ghostty-fresh"
            )
        )
        freshCompleted.isProcessAlive = true

        model.state = SessionState(sessions: [staleCompleted, freshCompleted])

        #expect(model.notchListSessions.map(\.id) == ["fresh-completed", "stale-completed"])
    }

    @Test
    func notchSessionSectionsGroupStaleCompletedIntoIdle() {
        let now = Date()
        let model = AppModel()
        // Write and read through an explicit display profile: the implicit
        // setters resolve against the machine's real screen, which flips from
        // .topBar to .notch mid-test on notched MacBooks.
        model.updateAppearancePreferences(for: .topBar) {
            $0.sessionGroup = .state
            $0.completedStaleThreshold = .fiveMinutes
        }

        var approval = listSession(id: "approval", phase: .waitingForApproval, updatedAt: now)
        approval.permissionRequest = PermissionRequest(
            title: "Approve",
            summary: "Run tool",
            affectedPath: "/tmp"
        )

        var done = listSession(id: "done", phase: .completed, updatedAt: now.addingTimeInterval(-60))
        var stale = listSession(id: "stale", phase: .completed, updatedAt: now.addingTimeInterval(-360))
        approval.isProcessAlive = true
        done.isProcessAlive = true
        stale.isProcessAlive = true

        model.state = SessionState(sessions: [stale, done, approval])
        model.overlayPlacementDiagnostics = placementDiagnostics(mode: .topBar)

        #expect(model.notchSessionSections.map(\.id) == ["state-approval", "state-done", "state-idle"])
        #expect(model.notchSessionSections.map(\.sessions.first?.id) == ["approval", "done", "stale"])
    }

    @Test
    func notchSessionSectionsKeepCompletedInDoneWhenStaleThresholdIsNever() {
        let now = Date()
        let model = AppModel()
        model.updateAppearancePreferences(for: .topBar) {
            $0.sessionGroup = .state
            $0.completedStaleThreshold = .never
        }

        var oldDone = listSession(id: "old-done", phase: .completed, updatedAt: now.addingTimeInterval(-86_400))
        oldDone.isProcessAlive = true
        model.state = SessionState(sessions: [oldDone])
        model.overlayPlacementDiagnostics = placementDiagnostics(mode: .topBar)

        #expect(model.notchSessionSections.map(\.id) == ["state-done"])
        #expect(model.notchSessionSections.first?.sessions.first?.id == "old-done")
    }

    @Test
    func finishedSessionsAreInOrderOfTheirLastActivity() {
        let now = Date()
        let model = AppModel()
        var older = listSession(id: "older", phase: .completed, updatedAt: now.addingTimeInterval(-10_800))
        older.claudeMetadata = ClaudeSessionMetadata(currentTool: "Bash")
        var newer = listSession(id: "newer", phase: .completed, updatedAt: now.addingTimeInterval(-7_200))
        older.isProcessAlive = true
        newer.isProcessAlive = true
        model.state = SessionState(sessions: [older, newer])

        #expect(model.notchListSessions.map(\.id) == ["newer", "older"])
    }

    @Test
    func idleSessionsTakeOneLineOrNone() {
        let now = Date()
        let model = AppModel()
        var done = listSession(id: "done", phase: .completed, updatedAt: now.addingTimeInterval(-60))
        var idle = listSession(id: "idle", phase: .completed, updatedAt: now.addingTimeInterval(-3_600))
        done.isProcessAlive = true
        idle.isProcessAlive = true
        model.state = SessionState(sessions: [idle, done])
        model.overlayPlacementDiagnostics = placementDiagnostics(mode: .topBar)

        #expect(model.notchListSessions.map(\.id) == ["done", "idle"])
        #expect(idle.estimatedNotchRowHeight(at: now, in: model) < done.estimatedNotchRowHeight(at: now, in: model))

        model.updateAppearancePreferences(for: .topBar) { $0.idleSessions = .hidden }
        // A changed setting measures the real screen again.
        model.overlayPlacementDiagnostics = placementDiagnostics(mode: .topBar)
        #expect(model.notchListSessions.map(\.id) == ["done"])
        #expect(model.surfacedSessions.count == 2) // The header still counts it.
        #expect(AppModel().appearancePreferences(for: .topBar).idleSessions == .hidden)
    }

    @Test
    func whatNeedsTheUserComesFirst() {
        let now = Date()
        let model = AppModel()
        var sessions = [
            listSession(id: "working", phase: .running, updatedAt: now),
            listSession(id: "done", phase: .completed, updatedAt: now.addingTimeInterval(-10)),
            listSession(id: "stopped", phase: .completed, updatedAt: now.addingTimeInterval(-60)),
            listSession(id: "waiting", phase: .waitingForApproval, updatedAt: now.addingTimeInterval(-90)),
        ]
        for index in sessions.indices { sessions[index].isProcessAlive = true }
        sessions[2].lastTurnFailed = true
        model.state = SessionState(sessions: sessions)
        model.overlayPlacementDiagnostics = placementDiagnostics(mode: .topBar)
        #expect(model.notchListSessions.map(\.id) == ["waiting", "stopped", "done", "working"])
        #expect(model.lastSessionNeedingUser == "stopped")

        model.state = SessionState(sessions: [sessions[3]])
        #expect(model.lastSessionNeedingUser == nil) // Nothing to part it from.
    }

    @Test
    func notchSessionListCanSortByLastUpdate() {
        let now = Date()
        let model = AppModel()
        model.updateAppearancePreferences(for: .topBar) {
            $0.sessionSort = .lastUpdate
        }

        var olderRunning = listSession(id: "older-running", phase: .running, updatedAt: now.addingTimeInterval(-120))
        var newerCompleted = listSession(id: "newer-completed", phase: .completed, updatedAt: now.addingTimeInterval(-10))
        olderRunning.isProcessAlive = true
        newerCompleted.isProcessAlive = true

        model.state = SessionState(sessions: [olderRunning, newerCompleted])
        model.overlayPlacementDiagnostics = placementDiagnostics(mode: .topBar)

        #expect(model.notchListSessions.map(\.id) == ["newer-completed", "older-running"])
    }

    @Test
    func notchAppearancePreferencesPersistPerDisplayProfile() {
        let model = AppModel()
        model.updateAppearancePreferences(for: .notch) {
            $0.usageDisplay = .hidden
            $0.sessionGroup = .state
            $0.sessionStateIndicator = .bar
            $0.completedStaleThreshold = .twoMinutes
        }
        model.updateAppearancePreferences(for: .topBar) {
            $0.usageDisplay = .compact
            $0.sessionGroup = .project
            $0.sessionStateIndicator = .tint
            $0.completedStaleThreshold = .never
        }

        model.overlayPlacementDiagnostics = placementDiagnostics(mode: .notch)
        #expect(model.notchUsageDisplay == .hidden)
        #expect(model.notchSessionGroup == .state)
        #expect(model.notchSessionStateIndicator == .bar)
        #expect(model.completedStaleThreshold == .twoMinutes)

        model.overlayPlacementDiagnostics = placementDiagnostics(mode: .topBar)
        #expect(model.notchUsageDisplay == .compact)
        #expect(model.notchSessionGroup == .project)
        #expect(model.notchSessionStateIndicator == .tint)
        #expect(model.completedStaleThreshold == .never)

        let reloaded = AppModel()
        reloaded.overlayPlacementDiagnostics = placementDiagnostics(mode: .notch)
        #expect(reloaded.notchUsageDisplay == .hidden)
        #expect(reloaded.notchSessionGroup == .state)
        #expect(reloaded.notchSessionStateIndicator == .bar)
        reloaded.overlayPlacementDiagnostics = placementDiagnostics(mode: .topBar)
        #expect(reloaded.notchUsageDisplay == .compact)
        #expect(reloaded.notchSessionGroup == .project)
        #expect(reloaded.notchSessionStateIndicator == .tint)
        #expect(reloaded.completedStaleThreshold == .never)
    }

    @Test
    func jumpToSessionClosesOverlayBeforeTerminalJumpFinishes() async throws {
        let now = Date(timeIntervalSince1970: 2_000)
        let model = AppModel { _ in
            Thread.sleep(forTimeInterval: 0.25)
            return "Focused the matching Ghostty terminal."
        }
        model.notchStatus = .opened
        model.notchOpenReason = .click
        model.notchSurface = .sessionList()

        let session = AgentSession(
            id: "live-session",
            title: "Codex · asura-notch",
            tool: .codex,
            origin: .live,
            attachmentState: .attached,
            phase: .running,
            summary: "Running",
            updatedAt: now,
            jumpTarget: JumpTarget(
                terminalApp: "Ghostty",
                workspaceName: "asura-notch",
                paneTitle: "codex ~/p/asura-notch",
                workingDirectory: "/tmp/asura-notch",
                terminalSessionID: "ghostty-1"
            )
        )

        model.jumpToSession(session)

        #expect(model.notchStatus == .closed)
        #expect(model.notchOpenReason == nil)
        #expect(model.notchSurface == .sessionList())

        let expected = "Focused the matching Ghostty terminal."
        for _ in 0..<20 {
            if model.lastActionMessage == expected { break }
            try await Task.sleep(for: .milliseconds(100))
        }

        #expect(model.lastActionMessage == expected)
    }

    @Test
    func rolloutEventsDoNotPromoteRecoveredSessionsToAttachedDuringColdStart() {
        let now = Date(timeIntervalSince1970: 2_000)
        let model = AppModel()
        model.isResolvingInitialLiveSessions = true
        model.state = SessionState(
            sessions: [
                AgentSession(
                    id: "recovered-session",
                    title: "Codex · asura-notch",
                    tool: .codex,
                    origin: .live,
                    attachmentState: .stale,
                    phase: .running,
                    summary: "Recovered from cache",
                    updatedAt: now
                ),
            ]
        )

        model.applyTrackedEvent(
            .activityUpdated(
                SessionActivityUpdated(
                    sessionID: "recovered-session",
                    summary: "Reading recent rollout lines.",
                    phase: .running,
                    timestamp: now.addingTimeInterval(1)
                )
            ),
            updateLastActionMessage: false,
            ingress: .rollout
        )

        #expect(model.liveSessionCount == 0)
        #expect(model.state.session(id: "recovered-session")?.attachmentState == .stale)
        #expect(model.shouldShowSessionBootstrapPlaceholder)
    }

    @Test
    func bridgeEventsStillPromoteSessionsToAttached() {
        let now = Date(timeIntervalSince1970: 2_000)
        let model = AppModel()
        model.state = SessionState(
            sessions: [
                AgentSession(
                    id: "live-session",
                    title: "Codex · asura-notch",
                    tool: .codex,
                    origin: .live,
                    attachmentState: .stale,
                    phase: .running,
                    summary: "Recovered from cache",
                    updatedAt: now
                ),
            ]
        )

        model.applyTrackedEvent(
            .activityUpdated(
                SessionActivityUpdated(
                    sessionID: "live-session",
                    summary: "Bridge says the agent is running.",
                    phase: .running,
                    timestamp: now.addingTimeInterval(1)
                )
            ),
            updateLastActionMessage: false,
            ingress: .bridge
        )

        #expect(model.liveSessionCount == 1)
        #expect(model.state.session(id: "live-session")?.attachmentState == .attached)
    }

    @Test
    func rolloutCompletionDoesNotPresentNotificationDuringColdStart() {
        let now = Date(timeIntervalSince1970: 2_000)
        let model = AppModel()
        model.isResolvingInitialLiveSessions = true
        model.notchStatus = .closed
        model.notchOpenReason = nil
        model.state = SessionState(
            sessions: [
                AgentSession(
                    id: "recovered-session",
                    title: "Codex · asura-notch",
                    tool: .codex,
                    origin: .live,
                    attachmentState: .stale,
                    phase: .running,
                    summary: "Recovered from cache",
                    updatedAt: now
                ),
            ]
        )

        model.applyTrackedEvent(
            .sessionCompleted(
                SessionCompleted(
                    sessionID: "recovered-session",
                    summary: "Recovered rollout finished.",
                    timestamp: now.addingTimeInterval(1)
                )
            ),
            updateLastActionMessage: false,
            ingress: .rollout
        )

        #expect(model.notchStatus == .closed)
        #expect(model.notchOpenReason == nil)
        #expect(model.notchSurface == .sessionList())
    }

    @Test
    func bridgeNotificationIsSuppressedWhenSessionIsAlreadyFrontmost() async throws {
        let now = Date(timeIntervalSince1970: 2_000)
        let model = AppModel(
            isNotificationSessionAlreadyFrontmost: { session in
                session.id == "frontmost-session"
            }
        )
        model.notchStatus = .closed
        model.notchOpenReason = nil
        model.state = SessionState(
            sessions: [
                AgentSession(
                    id: "frontmost-session",
                    title: "Codex · asura-notch",
                    tool: .codex,
                    origin: .live,
                    attachmentState: .attached,
                    phase: .running,
                    summary: "Already focused in the front terminal.",
                    updatedAt: now
                ),
            ]
        )

        model.applyTrackedEvent(
            .permissionRequested(
                PermissionRequested(
                    sessionID: "frontmost-session",
                    request: PermissionRequest(
                        title: "Edit",
                        summary: "main.swift",
                        affectedPath: "/tmp/main.swift"
                    ),
                    timestamp: now.addingTimeInterval(1)
                )
            ),
            updateLastActionMessage: false,
            ingress: .bridge
        )

        for _ in 0..<20 {
            await Task.yield()
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(model.notchStatus == .closed)
        #expect(model.notchOpenReason == nil)
        #expect(model.notchSurface == .sessionList())
    }

    @Test
    func bridgeNotificationStillPresentsWhenSessionIsNotFrontmost() async throws {
        let now = Date(timeIntervalSince1970: 2_000)
        let model = AppModel(
            isNotificationSessionAlreadyFrontmost: { _ in false }
        )
        model.notchStatus = .closed
        model.notchOpenReason = nil
        model.state = SessionState(
            sessions: [
                AgentSession(
                    id: "background-session",
                    title: "Codex · asura-notch",
                    tool: .codex,
                    origin: .live,
                    attachmentState: .attached,
                    phase: .running,
                    summary: "Needs approval.",
                    updatedAt: now
                ),
            ]
        )

        model.applyTrackedEvent(
            .permissionRequested(
                PermissionRequested(
                    sessionID: "background-session",
                    request: PermissionRequest(
                        title: "Edit",
                        summary: "main.swift",
                        affectedPath: "/tmp/main.swift"
                    ),
                    timestamp: now.addingTimeInterval(1)
                )
            ),
            updateLastActionMessage: false,
            ingress: .bridge
        )

        // Not at once: it may be answered elsewhere first.
        #expect(model.notchStatus == .closed)
        for _ in 0..<200 {
            if model.notchStatus == .opened {
                break
            }
            await Task.yield()
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(model.notchStatus == .opened)
        #expect(model.notchOpenReason == .notification)
        #expect(model.notchSurface == .sessionList(actionableSessionID: "background-session"))
    }

    /// In auto mode the agent's own app often answers right away. The notch must not flash open for that.
    @Test
    func requestAnsweredAtOnceNeverOpensTheNotch() async throws {
        let model = AppModel()
        model.isSoundMuted = true
        model.suppressFrontmostNotifications = false
        defer { model.suppressFrontmostNotifications = true }
        model.notchStatus = .closed
        model.state = SessionState(sessions: [
            AgentSession(
                id: "auto", title: "Claude · api", tool: .claudeCode, attachmentState: .attached, phase: .running,
                summary: "", updatedAt: .now
            ),
        ])

        model.applyTrackedEvent(.permissionRequested(PermissionRequested(
            sessionID: "auto", request: PermissionRequest(title: "Bash", summary: "npm test", affectedPath: ""), timestamp: .now
        )))
        try await Task.sleep(for: .milliseconds(200))
        model.applyTrackedEvent(.actionableStateResolved(ActionableStateResolved(sessionID: "auto", summary: "", timestamp: .now)))
        try await Task.sleep(for: AppModel.requestSettlingTime)

        #expect(model.notchStatus == .closed)
    }

    @Test
    func hoverOpenedSessionListAutoCollapsesOnPointerExit() {
        let model = AppModel()
        model.notchStatus = .opened
        model.notchOpenReason = .hover
        model.notchSurface = .sessionList()

        #expect(model.shouldAutoCollapseOnMouseLeave)

        model.handlePointerExitedNotchSurface()

        #expect(model.notchStatus == .closed)
        #expect(model.notchOpenReason == nil)
        #expect(model.notchSurface == .sessionList())
    }

    @Test
    func closeTransitionSetsStateImmediatelyAndClearsPending() {
        let model = AppModel()
        model.notchStatus = .opened
        model.notchOpenReason = .hover
        model.notchSurface = .sessionList()

        model.notchClose()

        // State changes immediately; pending clears synchronously in tests
        // (no panel → fadeOutAndClose calls completion inline).
        #expect(model.notchStatus == .closed)
        #expect(model.notchOpenReason == nil)
        #expect(!model.isOverlayCloseTransitionPending)
    }

    @Test
    func clickedSessionListDoesNotAutoCollapseOnPointerExit() {
        let model = AppModel()
        model.notchStatus = .opened
        model.notchOpenReason = .click
        model.notchSurface = .sessionList()

        #expect(!model.shouldAutoCollapseOnMouseLeave)

        model.notePointerInsideNotchSurface()
        model.handlePointerExitedNotchSurface()

        #expect(model.notchStatus == .opened)
        #expect(model.notchOpenReason == .click)
        #expect(model.notchSurface == .sessionList())
    }

    @Test
    func completionNotificationRequiresSurfaceEntryBeforePointerExitCollapse() {
        let model = AppModel()
        // Add a completed session so autoDismissesWhenPresentedAsNotification can check phase
        model.applyTrackedEvent(
            .sessionStarted(SessionStarted(
                sessionID: "session-1",
                title: "Test",
                tool: .codex,
                summary: "Done",
                timestamp: .now
            )),
            updateLastActionMessage: false
        )
        model.applyTrackedEvent(
            .sessionCompleted(SessionCompleted(
                sessionID: "session-1",
                summary: "Done",
                timestamp: .now
            )),
            updateLastActionMessage: false
        )
        model.notchStatus = .opened
        model.notchOpenReason = .notification
        model.notchSurface = .sessionList(actionableSessionID: "session-1")

        #expect(model.shouldAutoCollapseOnMouseLeave)

        model.handlePointerExitedNotchSurface()

        #expect(model.notchStatus == .opened)
        #expect(model.notchOpenReason == .notification)

        model.notePointerInsideNotchSurface()
        model.handlePointerExitedNotchSurface()

        #expect(model.notchStatus == .closed)
        #expect(model.notchOpenReason == nil)
    }

    @Test
    func completionNotificationDefersTimedCollapseWhilePointerIsInside() {
        let model = AppModel()
        model.overlay.pointerLocationProvider = { NSPoint(x: -10_000, y: -10_000) }
        model.applyTrackedEvent(
            .sessionStarted(SessionStarted(
                sessionID: "session-1",
                title: "Test",
                tool: .codex,
                summary: "Done",
                timestamp: .now
            )),
            updateLastActionMessage: false
        )
        model.applyTrackedEvent(
            .sessionCompleted(SessionCompleted(
                sessionID: "session-1",
                summary: "Done",
                timestamp: .now
            )),
            updateLastActionMessage: false
        )
        model.notchStatus = .opened
        model.notchOpenReason = .notification
        model.notchSurface = .sessionList(actionableSessionID: "session-1")

        #expect(model.shouldAutoCollapseOnMouseLeave)
        #expect(!model.shouldDeferTimedNotificationAutoCollapse)

        model.notePointerInsideNotchSurface()

        #expect(model.shouldDeferTimedNotificationAutoCollapse)

        model.handlePointerExitedNotchSurface()

        #expect(model.notchStatus == .closed)
        #expect(model.notchOpenReason == nil)
    }

    @Test
    func completionNotificationHoverCancelsPendingTimedCollapse() {
        let model = AppModel()
        // Pin the pointer far outside the overlay: auto-collapse is never
        // scheduled when the machine's real cursor sits inside the expanded
        // area, which made this test depend on the host's mouse position.
        model.overlay.pointerLocationProvider = { NSPoint(x: -10_000, y: -10_000) }
        model.state = SessionState(
            sessions: [
                AgentSession(
                    id: "session-1",
                    title: "Test",
                    tool: .codex,
                    attachmentState: .attached,
                    phase: .completed,
                    summary: "Done",
                    updatedAt: .now
                )
            ]
        )

        model.notchOpen(reason: .notification, surface: .sessionList(actionableSessionID: "session-1"))

        #expect(model.hasPendingNotificationAutoCollapse)

        model.notePointerInsideNotchSurface()

        #expect(!model.hasPendingNotificationAutoCollapse)
        #expect(model.shouldDeferTimedNotificationAutoCollapse)
        #expect(model.notchStatus == .opened)
        #expect(model.notchOpenReason == .notification)
    }

    @Test
    func mergeDiscoveredClaudeSessionsPreservesRegistryJumpTargetAndAddsTranscriptMetadata() {
        let now = Date(timeIntervalSince1970: 2_000)
        let model = AppModel()
        model.state = SessionState(
            sessions: [
                AgentSession(
                    id: "claude-session",
                    title: "Claude · asura-notch",
                    tool: .claudeCode,
                    origin: .live,
                    attachmentState: .stale,
                    phase: .completed,
                    summary: "Recovered from registry",
                    updatedAt: now.addingTimeInterval(-60),
                    jumpTarget: JumpTarget(
                        terminalApp: "Ghostty",
                        workspaceName: "asura-notch",
                        paneTitle: "claude ~/asura-notch",
                        workingDirectory: "/tmp/asura-notch",
                        terminalSessionID: "ghostty-claude",
                        terminalTTY: "/dev/ttys002"
                    )
                ),
            ]
        )

        let merged = model.discovery.mergeDiscoveredSessions([
            AgentSession(
                id: "claude-session",
                title: "Claude · asura-notch",
                tool: .claudeCode,
                origin: .live,
                attachmentState: .stale,
                phase: .running,
                summary: "Recovered from transcript",
                updatedAt: now,
                jumpTarget: JumpTarget(
                    terminalApp: "Unknown",
                    workspaceName: "asura-notch",
                    paneTitle: "Claude deadbeef",
                    workingDirectory: "/tmp/asura-notch"
                ),
                claudeMetadata: ClaudeSessionMetadata(
                    transcriptPath: "/tmp/claude.jsonl",
                    lastUserPrompt: "Check the Claude session registry.",
                    currentTool: "Task"
                )
            ),
        ])

        #expect(merged.count == 1)
        #expect(merged.first?.jumpTarget?.terminalApp == "Ghostty")
        #expect(merged.first?.jumpTarget?.terminalSessionID == "ghostty-claude")
        #expect(merged.first?.claudeMetadata?.transcriptPath == "/tmp/claude.jsonl")
        #expect(merged.first?.claudeMetadata?.lastUserPrompt == "Check the Claude session registry.")
        #expect(merged.first?.phase == .running)
    }

    @Test
    func mergeDiscoveredCodexSessionsReplacesInjectedCachedInitialPromptOnly() {
        let now = Date(timeIntervalSince1970: 2_000)
        let model = AppModel()
        model.state = SessionState(
            sessions: [
                AgentSession(
                    id: "wrapped-codex-session",
                    title: "Codex · /",
                    tool: .codex,
                    origin: .live,
                    attachmentState: .stale,
                    phase: .completed,
                    summary: "Recovered from cache",
                    updatedAt: now.addingTimeInterval(-60),
                    codexMetadata: CodexSessionMetadata(
                        initialUserPrompt: "# Files mentioned by the user: ## screenshot.png: /tmp/screenshot.png",
                        lastUserPrompt: "# Chrome tabs: - Current URL: https://example.com"
                    )
                ),
                AgentSession(
                    id: "valid-codex-session",
                    title: "Codex · project",
                    tool: .codex,
                    origin: .live,
                    attachmentState: .stale,
                    phase: .completed,
                    summary: "Recovered from cache",
                    updatedAt: now.addingTimeInterval(-60),
                    codexMetadata: CodexSessionMetadata(
                        initialUserPrompt: "Keep this valid cached topic."
                    )
                ),
                AgentSession(
                    id: "environment-context-codex-session",
                    title: "Codex · /",
                    tool: .codex,
                    origin: .live,
                    attachmentState: .stale,
                    phase: .completed,
                    summary: "Recovered from cache",
                    updatedAt: now.addingTimeInterval(-60),
                    codexMetadata: CodexSessionMetadata(
                        initialUserPrompt: """
                            <environment_context>
                              <cwd>/tmp/asura-notch</cwd>
                            </environment_context>
                            """
                    )
                ),
            ]
        )

        let merged = model.discovery.mergeDiscoveredSessions([
            AgentSession(
                id: "wrapped-codex-session",
                title: "Codex · /",
                tool: .codex,
                origin: .live,
                attachmentState: .stale,
                phase: .completed,
                summary: "Recovered from rollout",
                updatedAt: now,
                codexMetadata: CodexSessionMetadata(
                    initialUserPrompt: "Fix the session headline.",
                    lastUserPrompt: "The headline still looks wrong."
                )
            ),
            AgentSession(
                id: "valid-codex-session",
                title: "Codex · project",
                tool: .codex,
                origin: .live,
                attachmentState: .stale,
                phase: .completed,
                summary: "Recovered from rollout",
                updatedAt: now,
                codexMetadata: CodexSessionMetadata(
                    initialUserPrompt: "Do not replace the cached topic."
                )
            ),
            AgentSession(
                id: "environment-context-codex-session",
                title: "Codex · /",
                tool: .codex,
                origin: .live,
                attachmentState: .stale,
                phase: .completed,
                summary: "Recovered from rollout",
                updatedAt: now,
                codexMetadata: CodexSessionMetadata(
                    initialUserPrompt: "Replace the injected environment context."
                )
            ),
        ])

        let wrapped = merged.first(where: { $0.id == "wrapped-codex-session" })
        let valid = merged.first(where: { $0.id == "valid-codex-session" })
        let environmentContext = merged.first(where: { $0.id == "environment-context-codex-session" })
        #expect(wrapped?.codexMetadata?.initialUserPrompt == "Fix the session headline.")
        #expect(wrapped?.codexMetadata?.lastUserPrompt == "The headline still looks wrong.")
        #expect(valid?.codexMetadata?.initialUserPrompt == "Keep this valid cached topic.")
        #expect(
            environmentContext?.codexMetadata?.initialUserPrompt
                == "Replace the injected environment context."
        )
    }

    @Test
    func mergeDiscoveredCodexSessionsUpgradesUnknownDesktopJumpTarget() {
        let now = Date(timeIntervalSince1970: 2_000)
        let model = AppModel()
        model.state = SessionState(sessions: [
            AgentSession(
                id: "desktop-session",
                title: "Codex · project",
                tool: .codex,
                origin: .live,
                attachmentState: .attached,
                phase: .running,
                summary: "Hook session",
                updatedAt: now,
                jumpTarget: JumpTarget(
                    terminalApp: "Unknown",
                    workspaceName: "project",
                    paneTitle: "Codex desktop",
                    workingDirectory: "/Users/u/project"
                )
            ),
        ])

        var discovered = AgentSession(
            id: "desktop-session",
            title: "Codex · project",
            tool: .codex,
            origin: .live,
            attachmentState: .stale,
            phase: .running,
            summary: "Rollout session",
            updatedAt: now,
            jumpTarget: JumpTarget(
                terminalApp: "Codex.app",
                workspaceName: "project",
                paneTitle: "Codex · project",
                workingDirectory: "/Users/u/project",
                codexThreadID: "desktop-session"
            )
        )
        discovered.isCodexAppSession = true
        discovered.isProcessAlive = true

        let merged = model.discovery.mergeDiscoveredSessions([discovered])

        #expect(merged.first?.jumpTarget?.terminalApp == "Codex.app")
        #expect(merged.first?.jumpTarget?.codexThreadID == "desktop-session")
        #expect(merged.first?.isCodexAppSession == true)
        #expect(merged.first?.isProcessAlive == false)
        model.state = SessionState(sessions: merged)
        #expect(model.monitoring.sessionIDsWithAliveProcesses(
            activeProcesses: [], isCodexAppRunning: true
        ).contains("desktop-session"))
    }

    @Test
    func codexAppRediscoveryExcludesCLIRecordsWithNewTranscriptPaths() {
        let model = AppModel()
        let cliRecord = CodexTrackedSessionRecord(
            sessionID: "cli-session",
            title: "Codex · project",
            summary: "CLI rollout",
            phase: .running,
            updatedAt: Date(timeIntervalSince1970: 2_000),
            codexMetadata: CodexSessionMetadata(transcriptPath: "/tmp/new-cli-rollout.jsonl")
        )

        let selected = model.discovery.codexAppRediscoveryRecords(
            from: [cliRecord],
            existingSessions: []
        )

        #expect(selected.isEmpty)
    }

    @Test(arguments: [false, true])
    func desktopRediscoveryPreservesLivenessUntilMonitoring(hasNewActivity: Bool) {
        let model = AppModel()
        var expired = AgentSession(
            id: "expired-desktop-session",
            title: "Codex · project",
            tool: .codex,
            origin: .live,
            attachmentState: .attached,
            phase: .completed,
            summary: "Completed earlier",
            updatedAt: Date.now.addingTimeInterval(-1_800),
            jumpTarget: JumpTarget(terminalApp: "Unknown", workspaceName: "project", paneTitle: "Codex")
        )
        expired.isProcessAlive = false
        model.state = SessionState(sessions: [expired])
        var discovered = expired
        discovered.jumpTarget?.terminalApp = "Codex.app"
        discovered.jumpTarget?.codexThreadID = expired.id
        discovered.isCodexAppSession = true
        discovered.isProcessAlive = true
        if hasNewActivity {
            discovered.updatedAt = .now
            discovered.phase = .running
        }

        let merged = model.discovery.mergeDiscoveredSessions([discovered])
        #expect(merged.first?.isProcessAlive == false)
        #expect(merged.first?.isCodexAppSession == true)
        #expect(merged.first?.jumpTarget?.codexThreadID == expired.id)
        model.state = SessionState(sessions: merged)
        let aliveIDs = model.monitoring.sessionIDsWithAliveProcesses(
            activeProcesses: [], isCodexAppRunning: true
        )
        #expect(aliveIDs.contains(expired.id) == hasNewActivity)
    }

    @Test(arguments: [false, true])
    func desktopRediscoveryPreservesPendingRequests(isQuestion: Bool) {
        let model = AppModel()
        var pending = AgentSession(
            id: "desktop-request", title: "Codex", tool: .codex,
            phase: isQuestion ? .waitingForAnswer : .waitingForApproval,
            summary: "Waiting for user", updatedAt: .now
        )
        if isQuestion {
            pending.questionPrompt = QuestionPrompt(title: "Choose an option", options: ["A", "B"])
        } else {
            pending.permissionRequest = PermissionRequest(title: "Approve tool", summary: "Run command", affectedPath: "/tmp")
        }
        model.state = SessionState(sessions: [pending])
        var discovered = AgentSession(
            id: pending.id, title: "Recovered title", tool: .codex,
            phase: .running, summary: "Thinking", updatedAt: pending.updatedAt.addingTimeInterval(1)
        )
        discovered.isCodexAppSession = true
        let merged = model.discovery.mergeDiscoveredSessions([discovered]).first
        #expect(merged?.title == "Recovered title")
        #expect(merged?.phase == pending.phase)
        #expect(merged?.summary == pending.summary)
        #expect(merged?.permissionRequest == pending.permissionRequest)
        #expect(merged?.questionPrompt == pending.questionPrompt)
    }

    @Test
    func codexAppRediscoveryReconcilesAlreadyIdentifiedDesktopSessions() {
        let model = AppModel()
        let now = Date(timeIntervalSince1970: 2_000)
        let existing = AgentSession(
            id: "desktop-session",
            title: "Codex · project",
            tool: .codex,
            origin: .live,
            attachmentState: .attached,
            phase: .running,
            summary: "Earlier rollout metadata",
            updatedAt: now,
            jumpTarget: JumpTarget(
                terminalApp: "Codex.app",
                workspaceName: "project",
                paneTitle: "Codex · project",
                workingDirectory: "/Users/u/project",
                codexThreadID: "desktop-session"
            ),
            codexMetadata: CodexSessionMetadata(
                transcriptPath: "/tmp/desktop-rollout.jsonl",
                lastAssistantMessage: "Earlier response"
            )
        )
        let updatedRecord = CodexTrackedSessionRecord(
            sessionID: "desktop-session",
            title: "Codex · project",
            origin: .live,
            attachmentState: .stale,
            summary: "Updated rollout metadata",
            phase: .running,
            updatedAt: now.addingTimeInterval(10),
            jumpTarget: existing.jumpTarget,
            codexMetadata: CodexSessionMetadata(
                transcriptPath: "/tmp/desktop-rollout.jsonl",
                lastAssistantMessage: "Latest response"
            )
        )

        let selected = model.discovery.codexAppRediscoveryRecords(
            from: [updatedRecord],
            existingSessions: [existing]
        )
        let merged = model.discovery.mergeDiscoveredSessions(selected.map(\.session))

        #expect(selected.map(\.sessionID) == ["desktop-session"])
        #expect(merged.first?.summary == "Updated rollout metadata")
        #expect(merged.first?.codexMetadata?.lastAssistantMessage == "Latest response")
    }

    @Test
    func mergedWithSyntheticClaudeSessionsAddsGhosttyClaudeProcessWhenNoTrackedSessionExists() {
        let now = Date(timeIntervalSince1970: 2_000)
        let model = AppModel()

        let merged = model.monitoring.mergedWithSyntheticClaudeSessions(
            existingSessions: [],
            activeProcesses: [
                .init(
                    tool: .claudeCode,
                    sessionID: nil,
                    workingDirectory: "/tmp/asura-notch",
                    terminalTTY: "/dev/ttys002",
                    terminalApp: "Ghostty"
                ),
            ],
            now: now
        )

        #expect(merged.count == 1)
        #expect(merged.first?.id.hasPrefix("claude-process:") == true)
        #expect(merged.first?.attachmentState == .attached)
        #expect(merged.first?.jumpTarget?.terminalApp == "Ghostty")
        #expect(merged.first?.jumpTarget?.terminalTTY == "/dev/ttys002")
    }

    @Test
    func sanitizeCrossToolGhosttyJumpTargetsClearsClaudeMisbinding() {
        let now = Date(timeIntervalSince1970: 2_000)
        let model = AppModel()
        let misboundClaudeSession = AgentSession(
            id: "e45d5e87-66d0-4f67-8399-6ebc02f3d453",
            title: "Claude · asura-notch",
            tool: .claudeCode,
            origin: .live,
            attachmentState: .stale,
            phase: .running,
            summary: "Running",
            updatedAt: now,
            jumpTarget: JumpTarget(
                terminalApp: "Ghostty",
                workspaceName: "asura-notch",
                paneTitle: "codex ~/p/asura-notch",
                workingDirectory: "/tmp/asura-notch",
                terminalSessionID: "ghostty-codex"
            )
        )

        let sanitized = model.monitoring.sanitizeCrossToolGhosttyJumpTargets(in: [misboundClaudeSession])

        #expect(sanitized.first?.jumpTarget?.terminalSessionID == nil)
        #expect(sanitized.first?.jumpTarget?.paneTitle == "Claude e45d5e87")
    }

    @Test
    func mergedWithSyntheticClaudeSessionsSkipsSyntheticWhenAttachedClaudeAlreadyRepresentsGroup() {
        let now = Date(timeIntervalSince1970: 2_000)
        let model = AppModel()
        let existing = AgentSession(
            id: "e45d5e87-66d0-4f67-8399-6ebc02f3d453",
            title: "Claude · asura-notch",
            tool: .claudeCode,
            origin: .live,
            attachmentState: .attached,
            phase: .running,
            summary: "Running",
            updatedAt: now,
            jumpTarget: JumpTarget(
                terminalApp: "Ghostty",
                workspaceName: "asura-notch",
                paneTitle: "asura-notch · hi · e45d5e87",
                workingDirectory: "/tmp/asura-notch",
                terminalSessionID: "ghostty-claude"
            )
        )

        let merged = model.monitoring.mergedWithSyntheticClaudeSessions(
            existingSessions: [existing],
            activeProcesses: [
                .init(
                    tool: .claudeCode,
                    sessionID: nil,
                    workingDirectory: "/tmp/asura-notch",
                    terminalTTY: "/dev/ttys002",
                    terminalApp: "Ghostty"
                ),
            ],
            now: now
        )

        #expect(merged.map(\.id) == [existing.id])
    }

    @Test
    func mergedWithSyntheticClaudeSessionsSkipsSyntheticWhenStaleClaudeSessionMatchesActiveProcess() {
        let now = Date(timeIntervalSince1970: 2_000)
        let model = AppModel()
        let existing = AgentSession(
            id: "e45d5e87-66d0-4f67-8399-6ebc02f3d453",
            title: "Claude · asura-notch-readme",
            tool: .claudeCode,
            origin: .live,
            attachmentState: .stale,
            phase: .completed,
            summary: "Recovered transcript",
            updatedAt: now.addingTimeInterval(-120),
            jumpTarget: JumpTarget(
                terminalApp: "Ghostty",
                workspaceName: "asura-notch-readme",
                paneTitle: "Claude e45d5e87",
                workingDirectory: "/tmp/asura-notch-readme"
            ),
            claudeMetadata: ClaudeSessionMetadata(
                transcriptPath: "/tmp/claude-session.jsonl",
                lastUserPrompt: "整理 readme。"
            )
        )

        let merged = model.monitoring.mergedWithSyntheticClaudeSessions(
            existingSessions: [existing],
            activeProcesses: [
                .init(
                    tool: .claudeCode,
                    sessionID: existing.id,
                    workingDirectory: "/tmp/asura-notch-readme",
                    terminalTTY: "/dev/ttys008",
                    terminalApp: "Ghostty"
                ),
            ],
            now: now
        )

        #expect(merged.map(\.id) == [existing.id])
    }

    @Test
    func mergedWithSyntheticCursorSessionsAddsCursorAgentWhenNoTrackedSessionExists() {
        let now = Date(timeIntervalSince1970: 2_000)
        let model = AppModel()

        let merged = model.monitoring.mergedWithSyntheticCursorSessions(
            existingSessions: [],
            activeProcesses: [
                .init(
                    tool: .cursor,
                    sessionID: "6f7b9f8a-2bd0-48b4-a497-9801dd191d03",
                    workingDirectory: "/tmp/simple-agent-lab",
                    terminalTTY: "/dev/ttys003",
                    terminalApp: "Ghostty"
                ),
            ],
            now: now
        )

        #expect(merged.count == 1)
        #expect(merged.first?.id == "6f7b9f8a-2bd0-48b4-a497-9801dd191d03")
        #expect(merged.first?.tool == .cursor)
        #expect(merged.first?.attachmentState == .attached)
        #expect(merged.first?.jumpTarget?.terminalApp == "Ghostty")
        #expect(merged.first?.jumpTarget?.terminalTTY == "/dev/ttys003")
        #expect(merged.first?.cursorMetadata?.conversationId == "6f7b9f8a-2bd0-48b4-a497-9801dd191d03")
    }

    @Test
    func mergedWithSyntheticCursorSessionsSkipsSyntheticWhenHookSessionMatchesConversation() {
        let now = Date(timeIntervalSince1970: 2_000)
        let model = AppModel()
        let existing = AgentSession(
            id: "6f7b9f8a-2bd0-48b4-a497-9801dd191d03",
            title: "Cursor · simple-agent-lab",
            tool: .cursor,
            origin: .live,
            attachmentState: .attached,
            phase: .running,
            summary: "Running",
            updatedAt: now,
            jumpTarget: JumpTarget(
                terminalApp: "Cursor",
                workspaceName: "simple-agent-lab",
                paneTitle: "Cursor 6f7b9f8a",
                workingDirectory: "/tmp/simple-agent-lab"
            ),
            cursorMetadata: CursorSessionMetadata(
                conversationId: "6f7b9f8a-2bd0-48b4-a497-9801dd191d03"
            )
        )

        let merged = model.monitoring.mergedWithSyntheticCursorSessions(
            existingSessions: [existing],
            activeProcesses: [
                .init(
                    tool: .cursor,
                    sessionID: "6f7b9f8a-2bd0-48b4-a497-9801dd191d03",
                    workingDirectory: "/tmp/simple-agent-lab",
                    terminalTTY: "/dev/ttys003",
                    terminalApp: "Ghostty"
                ),
            ],
            now: now
        )

        #expect(merged.map(\.id) == [existing.id])
    }

    @Test
    func mergedWithSyntheticCursorSessionsDeduplicatesRepeatedConversationProcesses() {
        let now = Date(timeIntervalSince1970: 2_000)
        let model = AppModel()

        let merged = model.monitoring.mergedWithSyntheticCursorSessions(
            existingSessions: [],
            activeProcesses: [
                .init(
                    tool: .cursor,
                    sessionID: "6f7b9f8a-2bd0-48b4-a497-9801dd191d03",
                    workingDirectory: "/tmp/simple-agent-lab",
                    terminalTTY: "/dev/ttys003",
                    terminalApp: "Ghostty"
                ),
                .init(
                    tool: .cursor,
                    sessionID: "6f7b9f8a-2bd0-48b4-a497-9801dd191d03",
                    workingDirectory: "/tmp/simple-agent-lab",
                    terminalTTY: "/dev/ttys004",
                    terminalApp: "Ghostty"
                ),
            ],
            now: now
        )

        #expect(merged.map(\.id) == ["6f7b9f8a-2bd0-48b4-a497-9801dd191d03"])
    }


    /// Regression test: `measuredNotificationContentHeight` MUST be cleared when the
    /// surface changes to a different session, to avoid sizing the new card with stale
    /// measurements from the previous one.
    @Test
    @MainActor
    func approvalCardMeasuredHeightClearedWhenSurfaceSessionChanges() {
        let model = AppModel()

        var sessionA = AgentSession(
            id: "approval-session-A",
            title: "Claude · proj-A",
            tool: .claudeCode,
            attachmentState: .attached,
            phase: .waitingForApproval,
            summary: "Approve edit A",
            updatedAt: .now,
            permissionRequest: PermissionRequest(
                title: "Edit",
                summary: "file_a.swift",
                affectedPath: "/tmp/file_a.swift"
            )
        )
        sessionA.isProcessAlive = true

        var sessionB = AgentSession(
            id: "approval-session-B",
            title: "Claude · proj-B",
            tool: .claudeCode,
            attachmentState: .attached,
            phase: .waitingForApproval,
            summary: "Approve edit B",
            updatedAt: .now,
            permissionRequest: PermissionRequest(
                title: "Edit",
                summary: "file_b.swift",
                affectedPath: "/tmp/file_b.swift"
            )
        )
        sessionB.isProcessAlive = true

        model.state = SessionState(sessions: [sessionA, sessionB])

        let surfaceA = NotchSurface.sessionList(actionableSessionID: "approval-session-A")
        model.notchStatus = .opened
        model.notchOpenReason = .notification
        model.notchSurface = surfaceA
        model.measuredNotificationContentHeight = 320

        model.notchClose()

        let surfaceB = NotchSurface.sessionList(actionableSessionID: "approval-session-B")
        model.notchOpen(reason: .notification, surface: surfaceB)

        #expect(
            model.measuredNotificationContentHeight == 0,
            "Switching to a different session's card must clear the stale measurement from the previous session to prevent wrong initial panel sizing."
        )
    }

    @Test
    @MainActor
    func notificationMeasuredHeightClearedWhenSameSessionCardContentChanges() {
        let model = AppModel()
        model.isSoundMuted = true

        var session = AgentSession(
            id: "same-session",
            title: "Codex · proj",
            tool: .codex,
            attachmentState: .attached,
            phase: .waitingForApproval,
            summary: "Approve edit",
            updatedAt: .now,
            permissionRequest: PermissionRequest(
                title: "Edit",
                summary: "A longer approval card",
                affectedPath: "/tmp/long-file-name.swift"
            )
        )
        session.isProcessAlive = true
        session.phase = .completed
        session.permissionRequest = nil
        session.summary = "Done"
        model.state = SessionState(sessions: [session])

        let surface = NotchSurface.sessionList(actionableSessionID: "same-session")
        model.notchStatus = .opened
        model.notchOpenReason = .notification
        model.notchSurface = surface
        model.measuredNotificationContentHeight = 360

        model.overlay.presentNotificationSurface(surface)

        #expect(model.notchStatus == .opened)
        #expect(model.notchOpenReason == .notification)
        #expect(model.notchSurface == surface)
        #expect(model.activeNotchCardSession?.phase == .completed)
        #expect(
            model.measuredNotificationContentHeight == 0,
            "Replacing a notification with different content for the same session must discard the previous card's measured height."
        )
    }

    @Test
    @MainActor
    func hoveredNotificationCardIsNotReplacedByAnotherNotification() {
        let model = AppModel()
        model.isSoundMuted = true

        var currentSession = AgentSession(
            id: "current-session",
            title: "Claude · current",
            tool: .claudeCode,
            attachmentState: .attached,
            phase: .waitingForApproval,
            summary: "Approve current edit",
            updatedAt: .now,
            permissionRequest: PermissionRequest(
                title: "Edit",
                summary: "current.swift",
                affectedPath: "/tmp/current.swift"
            )
        )
        currentSession.isProcessAlive = true

        var incomingSession = AgentSession(
            id: "incoming-session",
            title: "Codex · incoming",
            tool: .codex,
            attachmentState: .attached,
            phase: .running,
            summary: "Working",
            updatedAt: .now
        )
        incomingSession.isProcessAlive = true

        let currentSurface = NotchSurface.sessionList(actionableSessionID: "current-session")
        model.state = SessionState(sessions: [currentSession, incomingSession])
        model.notchStatus = .opened
        model.notchOpenReason = .notification
        model.notchSurface = currentSurface
        model.measuredNotificationContentHeight = 280

        model.notePointerInsideNotchSurface()

        model.applyTrackedEvent(
            .permissionRequested(PermissionRequested(
                sessionID: "incoming-session",
                request: PermissionRequest(
                    title: "Edit",
                    summary: "incoming.swift",
                    affectedPath: "/tmp/incoming.swift"
                ),
                timestamp: .now
            )),
            updateLastActionMessage: false,
            ingress: .bridge
        )

        #expect(model.state.session(id: "incoming-session")?.phase == .waitingForApproval)
        #expect(model.notchStatus == .opened)
        #expect(model.notchOpenReason == .notification)
        #expect(model.notchSurface == currentSurface)
        #expect(model.activeNotchCardSession?.id == "current-session")
        #expect(model.measuredNotificationContentHeight == 280)
    }

    @Test
    func recoveredSessionMatchesLiveGhosttyProcessByCWDWhenMultipleCandidatesExist() {
        let now = Date(timeIntervalSince1970: 2_000)
        let model = AppModel()
        let recoveredSessions = [
            AgentSession(
                id: "e45d5e87-66d0-4f67-8399-6ebc02f3d453",
                title: "Claude · asura-notch",
                tool: .claudeCode,
                origin: .live,
                attachmentState: .stale,
                phase: .completed,
                summary: "Recovered transcript",
                updatedAt: now.addingTimeInterval(-10_800),
                jumpTarget: JumpTarget(
                    terminalApp: "Unknown",
                    workspaceName: "asura-notch",
                    paneTitle: "Claude e45d5e87",
                    workingDirectory: "/tmp/asura-notch"
                )
            ),
            AgentSession(
                id: "c9a48d05-c1f9-4e39-ab66-19edef0c2bc9",
                title: "Claude · asura-notch",
                tool: .claudeCode,
                origin: .live,
                attachmentState: .stale,
                phase: .completed,
                summary: "Recovered transcript",
                updatedAt: now.addingTimeInterval(-64_800),
                jumpTarget: JumpTarget(
                    terminalApp: "Unknown",
                    workspaceName: "asura-notch",
                    paneTitle: "Claude c9a48d05",
                    workingDirectory: "/tmp/asura-notch"
                )
            ),
        ]
        let activeProcesses: [ActiveProcessSnapshot] = [
            .init(
                tool: .claudeCode,
                sessionID: nil,
                workingDirectory: "/tmp/asura-notch",
                terminalTTY: "/dev/ttys002",
                terminalApp: "Ghostty"
            ),
        ]

        let merged = model.monitoring.mergedWithSyntheticClaudeSessions(
            existingSessions: recoveredSessions,
            activeProcesses: activeProcesses,
            now: now
        )

        // With relaxed CWD matching, recovered session matches the process
        // so no synthetic session is created.
        #expect(merged.count == 2)
        #expect(merged.allSatisfy { !$0.id.hasPrefix("claude-process:") })

        let probe = TerminalSessionAttachmentProbe()
        let resolutions = probe.sessionResolutions(
            for: merged,
            ghosttyAvailability: .unavailable(appIsRunning: true),
            terminalAvailability: .available([] as [TerminalSessionAttachmentProbe.TerminalTabSnapshot], appIsRunning: false),
            activeProcesses: activeProcesses,
            now: now
        )

        model.state = SessionState(sessions: merged)
        _ = model.state.reconcileAttachmentStates(resolutions.mapValues(\.attachmentState))
        _ = model.state.reconcileJumpTargets(
            resolutions.reduce(into: [String: JumpTarget]()) { partialResult, entry in
                if let correctedJumpTarget = entry.value.correctedJumpTarget {
                    partialResult[entry.key] = correctedJumpTarget
                }
            }
        )

        let claudeSessions = model.state.sessions.filter { $0.tool == .claudeCode }
        #expect(claudeSessions.count == 2)
    }

    private func listSession(id: String, phase: SessionPhase, updatedAt: Date) -> AgentSession {
        AgentSession(
            id: id,
            title: "Codex · \(id)",
            tool: .codex,
            origin: .live,
            attachmentState: .attached,
            phase: phase,
            summary: phase.displayName,
            updatedAt: updatedAt,
            jumpTarget: JumpTarget(
                terminalApp: "Ghostty",
                workspaceName: id,
                paneTitle: "codex ~/\(id)",
                workingDirectory: "/tmp/\(id)",
                terminalSessionID: "ghostty-\(id)"
            )
        )
    }

    private func placementDiagnostics(mode: OverlayPlacementMode) -> OverlayPlacementDiagnostics {
        OverlayPlacementDiagnostics(
            targetScreenID: mode == .notch ? "display-notch" : "display-topbar",
            targetScreenName: mode == .notch ? "Built-in Display" : "External Display",
            selectionSummary: "test",
            mode: mode,
            screenFrame: NSRect(x: 0, y: 0, width: 1512, height: 982),
            visibleFrame: NSRect(x: 0, y: 0, width: 1512, height: 944),
            safeAreaInsets: NSEdgeInsets(top: mode == .notch ? 37 : 0, left: 0, bottom: 0, right: 0),
            overlayFrame: NSRect(x: 400, y: 820, width: 700, height: 160)
        )
    }
}
