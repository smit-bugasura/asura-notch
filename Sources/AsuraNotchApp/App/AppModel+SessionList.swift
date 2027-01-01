import AsuraNotchCore
import Foundation
import SwiftUI

/// Which sessions the notch shows, in which order, and what the closed notch says about them.
extension AppModel {
    private static let agentsGridObservedSequenceLimit = 512

    /// All sessions, the latest first. Sorted once per change of the state.
    var sessions: [AgentSession] {
        // Read every time, so that views showing the cached list still hear of changes.
        let current = state
        if let cachedSessions { return cachedSessions }
        let sorted = current.sessions
        cachedSessions = sorted
        return sorted
    }

    var allSessions: [AgentSession] {
        sessions
    }

    var surfacedSessions: [AgentSession] {
        sessionBuckets.primary
    }

    var recentSessions: [AgentSession] {
        sessionBuckets.overflow
    }

    var notchListSessions: [AgentSession] {
        notchSessionSections.flatMap(\.sessions)
    }

    var notchSessionSections: [NotchSessionSection] {
        let threshold = completedStaleThreshold.seconds
        let missed = extras.focusSummary?.sessionIDs
        let sessions = sortNotchSessions(surfacedSessions).filter {
            // After the focus time only what is new.
            if let missed { return missed.contains($0.id) || $0.phase.requiresAttention }
            return notchIdleSessions != .hidden || !$0.isIdleInNotch(at: .now, threshold: threshold)
        }
        switch notchSessionGroup {
        case .none:
            return [
                NotchSessionSection(
                    id: "all",
                    title: "island.section.sessions",
                    sessions: sessions
                )
            ]
        case .state:
            return stateGroupedSections(for: sessions)
        case .agent:
            return AgentTool.allCases.compactMap { tool in
                let list = sessions.filter { $0.tool == tool }
                guard !list.isEmpty else { return nil }
                return NotchSessionSection(id: "agent-\(tool.rawValue)", title: tool.displayName, sessions: list)
            }
        case .project:
            let names = Set(sessions.map(projectGroupName(for:))).sorted {
                $0.localizedStandardCompare($1) == .orderedAscending
            }
            return names.compactMap { name in
                let list = sessions.filter { projectGroupName(for: $0) == name }
                guard !list.isEmpty else { return nil }
                return NotchSessionSection(id: "project-\(name)", title: name, sessions: list)
            }
        }
    }

    var liveSessionCount: Int {
        surfacedSessions.count
    }

    var liveAttentionCount: Int {
        surfacedSessions.filter { $0.phase.requiresAttention }.count
    }

    var liveRunningCount: Int {
        surfacedSessions.filter { $0.phase == .running }.count
    }

    private func sortNotchSessions(_ sessions: [AgentSession]) -> [AgentSession] {
        switch notchSessionSort {
        case .attention:
            // Who waits for the user, who stopped, what is done, what is at work, and the rest.
            let now = Date.now
            let groups = Dictionary(grouping: sessions) { session in
                if needsUser(session, at: now) { return session.phase.requiresAttention ? 0 : 1 }
                if session.phase == .running { return 3 }
                return session.isIdleInNotch(at: now, threshold: completedStaleThreshold.seconds) ? 4 : 2
            }
            return (0...4).flatMap { groups[$0] ?? [] }
        case .lastUpdate:
            return sessions.sorted { lhs, rhs in
                if lhs.notchActivityDate == rhs.notchActivityDate {
                    return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
                }
                return lhs.notchActivityDate > rhs.notchActivityDate
            }
        }
    }

    /// Waits for an answer, or stopped before it was done.
    func needsUser(_ session: AgentSession, at date: Date) -> Bool {
        session.phase.requiresAttention || (session.phase == .completed && session.lastTurnFailed
            && !session.isIdleInNotch(at: date, threshold: completedStaleThreshold.seconds))
    }

    /// The last session above the line that parts who needs the user from the others.
    var lastSessionNeedingUser: String? {
        guard notchSessionSort == .attention, notchSessionGroup == .none else { return nil }
        let sessions = notchListSessions, now = Date.now
        let count = sessions.prefix { needsUser($0, at: now) }.count
        return count > 0 && count < sessions.count ? sessions[count - 1].id : nil
    }

    private func stateGroupedSections(for sessions: [AgentSession]) -> [NotchSessionSection] {
        let definitions: [(id: String, title: String, include: (AgentSession) -> Bool)] = [
            ("approval", "island.section.needsApproval", { $0.phase == .waitingForApproval }),
            ("answer", "island.section.needsAnswer", { $0.phase == .waitingForAnswer }),
            ("running", "island.section.inProgress", { $0.phase == .running }),
            ("done", "island.section.justDone", { [completedStaleThreshold] session in
                session.phase == .completed
                    && !session.isStaleCompletedForNotch(at: .now, threshold: completedStaleThreshold.seconds)
            }),
            ("idle", "island.section.idle", { [completedStaleThreshold] session in
                session.phase == .completed
                    && session.isStaleCompletedForNotch(at: .now, threshold: completedStaleThreshold.seconds)
            }),
        ]

        return definitions.compactMap { definition in
            let list = sessions.filter(definition.include)
            guard !list.isEmpty else { return nil }
            return NotchSessionSection(id: "state-\(definition.id)", title: definition.title, sessions: list)
        }
    }

    func projectGroupName(for session: AgentSession) -> String {
        if let workspace = session.jumpTarget?.workspaceName.trimmingCharacters(in: .whitespacesAndNewlines),
           !workspace.isEmpty {
            return workspace
        }

        let title = session.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return session.tool.displayName }

        let pieces = title.split(separator: "·", maxSplits: 1).map {
            String($0).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return pieces.last?.isEmpty == false ? pieces.last! : title
    }

    // MARK: - v6 closed-island derivation

    /// The aggregate UnifiedBars state for the closed island. Waiting beats
    /// running; everything else is idle. Completed sessions are absorbed
    /// directly into idle so the pill never stops on a tick glyph.
    var notchClosedMode: UnifiedBars.Mode {
        let sessions = surfacedSessions
        if sessions.contains(where: { $0.phase.requiresAttention }) { return .waiting }
        if sessions.contains(where: { $0.phase == .running })       { return .running }
        return .idle
    }

    /// The spotlight session powering the center label (if any). Attention
    /// sessions first, then the most recent running one, then whatever's
    /// first.
    var notchClosedSpotlight: AgentSession? {
        surfacedSessions.first(where: { $0.phase.requiresAttention })
            ?? surfacedSessions.first(where: { $0.phase == .running })
            ?? surfacedSessions.first
    }

    /// Text to show in the closed island's center label. Respects the
    /// `notchCenterLabel` user preference.
    func notchClosedLabel() -> String? {
        guard notchCenterLabel != .off,
              let session = notchClosedSpotlight else { return nil }

        switch notchCenterLabel {
        case .off:
            return nil
        case .sessionName:
            let workspace = session.jumpTarget?.workspaceName ?? ""
            if !workspace.isEmpty { return workspace }
            return session.title.isEmpty ? session.tool.displayName : session.title
        case .agentAction:
            let action = session.displayCurrentToolName
            if let action, !action.isEmpty {
                return "\(session.tool.displayName) · \(action)"
            }
            return session.tool.displayName
        }
    }

    /// Right-slot payload derived from the user's `notchRightSlot`
    /// preference and current live state. Returns nil when the preference
    /// is `.none` or there's nothing meaningful to show.
    func notchClosedRightSlotContent() -> NotchRightSlotContent? {
        let sessions = surfacedSessions
        switch notchRightSlot {
        case .none:
            return nil
        case .sign:
            if liveAttentionCount > 0 { return .sign(.needsYou(liveAttentionCount)) }
            if liveRunningCount > 0 { return .sign(.working(liveRunningCount)) }
            guard let latest = surfacedSessions.max(by: { $0.updatedAt < $1.updatedAt }) else { return nil }
            guard Date.now.timeIntervalSince(latest.updatedAt) <= AsuraMood.finishedDuration else { return .sign(.resting) }
            return .sign(latest.lastTurnFailed ? .failed : .done)
        case .count:
            let n = sessions.count
            guard n > 0 else { return nil }
            return .count(n)
        case .usage:
            // Nothing to show until an agent has reported its usage once.
            return usageLimits.first.map { .usage(Int($0.currentPercent(at: .now).rounded())) }
        case .agents:
            // Display order = order-of-first-observation-in-the-island. A
            // session that later flips visibility (e.g. attachment churn,
            // completed↔running) keeps its existing slot instead of being
            // reshuffled by session.firstSeenAt, which tracks the historical
            // event time and can be older than visible peers. Bulk-observing
            // N sessions at once (e.g. at app launch) breaks the tie by
            // session.firstSeenAt so historical order is preserved.
            stampAgentsGridObservationTickets(for: sessions)
            let ordered = sessions.sorted { a, b in
                let ta = agentsGridObservedSequence[a.id] ?? .max
                let tb = agentsGridObservedSequence[b.id] ?? .max
                if ta != tb { return ta < tb }
                return a.id < b.id
            }
            var cells: [AgentGridCell] = []
            if ordered.count <= 9 {
                cells = ordered.map(Self.agentsGridCell(for:))
            } else {
                cells = ordered.prefix(7).map(Self.agentsGridCell(for:))
                cells.append(.overflow(ordered.count - 7))
            }
            return cells.isEmpty ? nil : .agents(cells)
        }
    }

    /// Every known limit, Claude's 5-hour one first.
    var usageLimits: [UsageLimit] {
        var limits: [UsageLimit] = []
        for (window, label) in [(claudeUsageSnapshot?.fiveHour, "5h"), (claudeUsageSnapshot?.sevenDay, "7d")] {
            guard let window else { continue }
            limits.append(UsageLimit(
                id: "claude-\(label)", agent: "Claude", label: label, percent: window.usedPercentage, resetsAt: window.resetsAt
            ))
        }
        if showCodexUsage, let windows = codexUsageSnapshot?.windows {
            limits += windows.map {
                UsageLimit(id: "codex-\($0.key)", agent: "Codex", label: $0.label, percent: $0.usedPercentage, resetsAt: $0.resetsAt)
            }
        }
        return limits
    }

    /// The request on screen that ⌘Y, ⌘N and ⌘1–4 answer.
    var shortcutTarget: ShortcutTarget? {
        guard asura.features.contains(.shortcuts), notchStatus == .opened else { return nil }
        let card = activeNotchCardSession
        guard let session = card?.phase.requiresAttention == true
            ? card : (notchOpenReason == .notification ? nil : notchListSessions.first { $0.phase.requiresAttention }) else { return nil }
        if session.phase == .waitingForApproval, let request = session.permissionRequest, !request.requiresTerminalApproval {
            return ShortcutTarget(sessionID: session.id, requestID: request.id, optionCount: nil)
        }
        if session.phase == .waitingForAnswer, let prompt = session.questionPrompt, session.tool != .antigravity {
            let count = prompt.questions.first?.options.count ?? prompt.options.count
            return ShortcutTarget(sessionID: session.id, requestID: prompt.id, optionCount: min(4, count))
        }
        return nil
    }

    private func stampAgentsGridObservationTickets(for sessions: [AgentSession]) {
        let newcomers = sessions.filter { agentsGridObservedSequence[$0.id] == nil }
        guard !newcomers.isEmpty else { return }
        let orderedNewcomers = newcomers.sorted { a, b in
            if a.firstSeenAt != b.firstSeenAt { return a.firstSeenAt < b.firstSeenAt }
            return a.id < b.id
        }
        for session in orderedNewcomers {
            agentsGridObservedSequence[session.id] = agentsGridNextTicket
            agentsGridNextTicket += 1
        }
    }

    func pruneAgentsGridObservationTicketsIfNeeded() {
        guard agentsGridObservedSequence.count > Self.agentsGridObservedSequenceLimit else {
            return
        }

        let liveIDs = Set(state.sessionsByID.keys)
        let retainedHistoricalCapacity = max(Self.agentsGridObservedSequenceLimit - liveIDs.count, 0)
        let retainedHistoricalIDs = agentsGridObservedSequence
            .filter { !liveIDs.contains($0.key) }
            .sorted { $0.value > $1.value }
            .prefix(retainedHistoricalCapacity)
            .map(\.key)
        let retainedIDs = liveIDs.union(retainedHistoricalIDs)
        agentsGridObservedSequence = agentsGridObservedSequence.filter {
            retainedIDs.contains($0.key)
        }
    }

    private static func agentsGridCell(for session: AgentSession) -> AgentGridCell {
        let color = Color(hex: session.tool.brandColorHex) ?? .gray
        let state: AgentGridCellState
        if session.phase.requiresAttention {
            state = .waiting
        } else if session.phase == .running {
            state = .running
        } else {
            state = .idle
        }
        return .session(color: color, state: state)
    }

    var shouldShowSessionBootstrapPlaceholder: Bool {
        isResolvingInitialLiveSessions
            && liveSessionCount == 0
            && sessions.contains(where: \.isTrackedLiveSession)
    }

    var activeNotchCardSession: AgentSession? {
        guard let sessionID = notchSurface.sessionID else {
            return nil
        }

        return state.session(id: sessionID)
    }

    // MARK: - Ranking

    private var sessionBuckets: (primary: [AgentSession], overflow: [AgentSession]) {
        // Read every time, so that views showing the cached lists still hear of changes.
        _ = state
        _ = extras.logs.parents
        if let cached = cachedSessionBuckets {
            return cached
        }
        let result = computeSessionBuckets()
        cachedSessionBuckets = result
        return result
    }

    private func computeSessionBuckets() -> (primary: [AgentSession], overflow: [AgentSession]) {
        let now = Date.now
        let shownSessions = sessions.filter { !$0.isSubagentSession && !isShownAsHelper($0) }
        let rankedSessions = shownSessions.sorted { lhs, rhs in
            let lhsScore = displayPriority(for: lhs, now: now)
            let rhsScore = displayPriority(for: rhs, now: now)

            if lhsScore == rhsScore {
                if lhs.notchActivityDate == rhs.notchActivityDate {
                    return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
                }

                return lhs.notchActivityDate > rhs.notchActivityDate
            }

            return lhsScore > rhsScore
        }

        var primary: [AgentSession] = []
        var claimedLiveAttachmentKeys: Set<String> = []

        for session in rankedSessions where session.isVisibleInNotch {
            if let liveAttachmentKey = monitoring.liveAttachmentKey(for: session) {
                guard claimedLiveAttachmentKeys.insert(liveAttachmentKey).inserted else {
                    continue
                }
            }

            primary.append(session)
        }

        let primaryIDs = Set(primary.map(\.id))
        let overflow = rankedSessions.filter { !primaryIDs.contains($0.id) }
        return (primary, overflow)
    }

    /// A helper is part of the session that started it, unless it needs the user
    /// or keeps working after that session is done.
    private func isShownAsHelper(_ session: AgentSession) -> Bool {
        guard !session.phase.requiresAttention, let parent = extras.logs.parentSession(of: session) else { return false }
        return session.phase == .completed || parent.phase != .completed
    }

    /// Call when it became known who started a session.
    func helpersChanged() {
        state = state
    }

    private func displayPriority(for session: AgentSession, now: Date) -> Int {
        var score = 0

        let presence = session.notchPresence(at: now)

        if session.isProcessAlive {
            score += presence == .inactive ? 3_000 : 12_000
        } else if session.isDemoSession || session.phase.requiresAttention {
            score += 6_000
        }

        if session.phase.requiresAttention {
            score += 10_000
        }

        // A finished session may still name the tool it used last.
        if session.phase != .completed, session.currentToolName?.isEmpty == false {
            score += 6_000
        }

        if session.jumpTarget != nil {
            score += 4_000
        }

        switch session.phase {
        case .running:
            score += 2_000
        case .waitingForApproval:
            score += 1_500
        case .waitingForAnswer:
            score += 1_200
        case .completed:
            score += 600
        }

        if session.isStaleCompletedForNotch(at: now, threshold: completedStaleThreshold.seconds) {
            score -= 900
        }

        let age = now.timeIntervalSince(session.notchActivityDate)
        switch age {
        case ..<120:
            score += 500
        case ..<900:
            score += 250
        case ..<3_600:
            score += 120
        case ..<21_600:
            score += 40
        default:
            break
        }

        return score
    }
}
