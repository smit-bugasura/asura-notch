import AsuraNotchCore
import Foundation
import Observation

/// What the agents' own logs on this Mac say about the sessions in the notch.
/// Chats are read only while the notch is open.
@MainActor
@Observable
final class SessionLogs {
    /// From here the outline turns amber, and a little later the row says why.
    static let nearlyFull = 0.85
    static let shortenedSoon = 0.95
    /// The features that need the chats.
    private static let readers: Set<NotchFeature> = [.crew, .trail, .branch, .memory, .goals, .changes]

    @ObservationIgnored weak var model: AppModel?
    private(set) var chats: [String: ClaudeLog] = [:]
    private(set) var crews: [String: [AgentHelper]] = [:]
    /// Who started each T3 Code thread; nil for the user.
    var parents: [String: T3CodeHelpers.Parent?] = [:]
    private(set) var costs = ClaudeCosts()
    private(set) var hasReadCosts = false
    /// Claude's own files say that its work is paid by use.
    var accountPaysPerUse = false
    /// The treasure is open in place of the sessions.
    var showsTreasure = false
    @ObservationIgnored private var askedParents: Set<String> = []
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var costsReadAt: Date?
    @ObservationIgnored private var isReadingCosts = false

    /// On a plan the work costs nothing extra, so there is no treasure.
    var hasTreasure: Bool {
        features.contains(.treasure)
            && (accountPaysPerUse || model?.sessions.contains { $0.claudeMetadata?.paysPerUse == true } == true)
    }

    private var features: Set<NotchFeature> { model?.asura.features ?? [] }

    func featuresChanged() {
        if !features.contains(.crew) { crews = [:] }
        if features.isDisjoint(with: Self.readers) { chats = [:] }
        readCosts()
        if !hasTreasure { showsTreasure = false }
        findParents()
        watch()
    }

    // MARK: - Chats

    func watch() {
        loop?.cancel()
        guard !features.isDisjoint(with: Self.readers) else { return }
        loop = Task { [weak self] in
            while let self, !Task.isCancelled, self.model?.notchStatus == .opened {
                await self.readChats()
                guard (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            }
        }
    }

    private func readChats() async {
        guard let model else { return }
        let withCrew = features.contains(.crew)
        let sessions = model.surfacedSessions.filter { $0.tool == .claudeCode && !$0.isRemote }
        var seen: Set<String> = []
        for session in sessions {
            guard let path = session.claudeMetadata?.transcriptPath else { continue }
            seen.insert(session.id)
            let old = chats[session.id].flatMap { $0.path == path ? $0 : nil } ?? ClaudeLog(path: path)
            let (log, crew) = await Task.detached(priority: .userInitiated) {
                var log = old
                // A new chat has no log yet.
                try? log.update()
                return (log, withCrew ? ClaudeCrew.helpers(ofTranscriptAt: path, since: log.promptedAt) : [])
            }.value
            guard !Task.isCancelled else { return }
            // Setting an observed value redraws the notch, even when it is the same.
            if chats[session.id] != log { chats[session.id] = log }
            if crews[session.id, default: []] != crew { crews[session.id] = crew }
        }
        for id in chats.keys where !seen.contains(id) {
            chats[id] = nil
            crews[id] = nil
        }
    }

    // MARK: - Helpers

    /// Looks up T3 Code threads that are new since the last time.
    func findParents() {
        guard features.contains(.crew), let model else { return }
        let threads = Set(model.sessions.compactMap { T3CodeHelpers.threadID(in: $0.jumpTarget?.terminalSessionID) })
        for thread in threads where askedParents.insert(thread).inserted {
            let isNew = model.sessions.contains {
                T3CodeHelpers.threadID(in: $0.jumpTarget?.terminalSessionID) == thread && $0.firstSeenAt > .now.addingTimeInterval(-60)
            }
            Task { [weak self] in
                let answer = await Task.detached { Result { try T3CodeHelpers.parent(ofThread: thread) } }.value
                switch answer {
                case let .success(parent):
                    self?.parents[thread] = .some(parent)
                    if parent != nil {
                        self?.model?.helpersChanged()
                    } else if isNew {
                        // T3 Code may not have saved it yet.
                        self?.askedParents.remove(thread)
                    }
                case let .failure(error):
                    self?.model?.lastActionMessage = "Could not read T3 Code's helpers: \(error.localizedDescription)"
                }
            }
        }
    }

    /// The session that started this one, while both are known.
    func parentSession(of session: AgentSession) -> AgentSession? {
        guard features.contains(.crew), let thread = T3CodeHelpers.threadID(in: session.jumpTarget?.terminalSessionID),
              let parent = parents[thread] ?? nil else { return nil }
        return model?.sessions.first { T3CodeHelpers.threadID(in: $0.jumpTarget?.terminalSessionID) == parent.threadID }
    }

    /// Everyone who works for this session, as long as the session or one of them is at work.
    func helpers(of session: AgentSession) -> [AgentHelper] {
        guard features.contains(.crew) else { return [] }
        var helpers = crews[session.id] ?? []
        // Other agents only tell through their hooks.
        for info in session.claudeMetadata?.activeSubagents ?? [] where !helpers.contains(where: { $0.id == info.agentID }) {
            helpers.append(AgentHelper(
                id: info.agentID, name: info.taskDescription ?? info.agentType ?? "", startedAt: info.startedAt, isDone: info.summary != nil
            ))
        }
        if session.phase != .completed, let thread = T3CodeHelpers.threadID(in: session.jumpTarget?.terminalSessionID), let model {
            let start = chats[session.id]?.promptedAt ?? model.extras.runStarts[session.id] ?? .now
            for other in model.sessions {
                guard let link = T3CodeHelpers.threadID(in: other.jumpTarget?.terminalSessionID),
                      let parent = parents[link] ?? nil, parent.threadID == thread,
                      other.phase != .completed || other.updatedAt >= start else { continue }
                helpers.append(AgentHelper(
                    id: other.id, name: parent.helperName.isEmpty ? other.spotlightHeadlineText : parent.helperName,
                    startedAt: model.extras.runStarts[other.id] ?? other.firstSeenAt, isDone: other.phase == .completed,
                    tool: other.currentToolName, command: other.currentCommandPreviewText
                ))
            }
        }
        guard session.phase != .completed || helpers.contains(where: { !$0.isDone }) else { return [] }
        // Those at work come first, then the ones that finished last.
        return helpers.filter { !$0.isDone } + helpers.filter(\.isDone).reversed()
    }

    /// Claude's own list of steps. Older versions only tell it through their hooks.
    func goals(of session: AgentSession) -> [ClaudeLog.Goal] {
        guard features.contains(.goals) else { return [] }
        if let goals = chats[session.id]?.goals, !goals.isEmpty { return goals }
        return (session.claudeMetadata?.activeTasks ?? []).map {
            .init(id: $0.id, title: $0.title, status: $0.status == .completed ? .done : $0.status == .inProgress ? .current : .open)
        }
    }

    // MARK: - Cost

    func readCosts(now: Date = .now) {
        guard features.contains(.treasure) else { return }
        let paysPerUse = ClaudeBilling.paysPerUse()
        if accountPaysPerUse != paysPerUse { accountPaysPerUse = paysPerUse }
        guard hasTreasure, !isReadingCosts, costsReadAt.map({ now.timeIntervalSince($0) > 60 }) ?? true else { return }
        isReadingCosts = true
        let isFirstTime = costsReadAt == nil, old = costs
        Task { [weak self] in
            let result = await Task.detached(priority: .utility) {
                Result {
                    var costs = old
                    if isFirstTime, FileManager.default.fileExists(atPath: ClaudeCosts.file.path) {
                        costs = try ClaudeCosts(contentsOf: ClaudeCosts.file)
                    }
                    let saved = costs
                    try costs.update()
                    if costs != saved { try costs.write(to: ClaudeCosts.file) }
                    return costs
                }
            }.value
            guard let self else { return }
            isReadingCosts = false
            switch result {
            case let .success(costs):
                costsReadAt = now
                if !hasReadCosts { hasReadCosts = true }
                if self.costs != costs { self.costs = costs }
            case let .failure(error):
                model?.lastActionMessage = "Could not count the cost: \(error.localizedDescription)"
            }
        }
    }
}
