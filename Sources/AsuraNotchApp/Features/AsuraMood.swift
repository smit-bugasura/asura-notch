import Foundation
import AsuraNotchCore

/// What the Asura avatar is doing, derived from live session state.
enum AsuraMood: String, CaseIterable {
    case hello, code, read, search, run, plan, test, ask, done, fail, idle
    case meeting, nap, tired, music

    /// How long a finished turn keeps its celebration before the avatar rests.
    static let finishedDuration: TimeInterval = 45

    var isWorking: Bool {
        switch self {
        case .code, .read, .search, .run, .plan, .test: true
        case .hello, .ask, .done, .fail, .idle, .meeting, .nap, .tired, .music: false
        }
    }

    var defaultArt: String {
        switch self {
        case .hello: "pose-3"
        case .code: "item-12"
        case .read: "item-14"
        case .search: "item-6"
        case .run: "item-10"
        case .plan: "item-13"
        case .test: "item-15"
        case .ask: "pose-9"
        case .done: "thumbs"
        case .fail: "pose-4"
        case .idle: "item-18"
        case .meeting: "item-1"
        case .nap: "item-16"
        case .tired: "pose-5"
        case .music: "item-5"
        }
    }

    /// Lets the optional features show on Asura without hiding what matters more.
    func reacting(onBreak: Bool, meetingSoon: Bool, nearLimit: Bool, musicPlaying: Bool) -> AsuraMood {
        if self == .ask { return self }
        if onBreak { return .nap }
        if self == .done || self == .fail { return self }
        if meetingSoon { return .meeting }
        if nearLimit { return .tired }
        return musicPlaying && self == .idle ? .music : self
    }

    init(sessions: [AgentSession], at date: Date) {
        if sessions.contains(where: { $0.phase.requiresAttention }) {
            self = .ask
        } else if let running = sessions.first(where: { $0.phase == .running }) {
            self = AsuraMood(session: running, at: date)
        } else if let latest = sessions.filter({ $0.phase == .completed }).max(by: { $0.updatedAt < $1.updatedAt }) {
            self = AsuraMood(session: latest, at: date)
        } else {
            self = .idle
        }
    }

    init(session: AgentSession, at date: Date) {
        switch session.phase {
        case .waitingForApproval, .waitingForAnswer:
            self = .ask
        case .completed:
            if date.timeIntervalSince(session.updatedAt) > Self.finishedDuration {
                self = .idle
            } else {
                self = session.lastTurnFailed ? .fail : .done
            }
        case .running:
            self = AsuraMood(toolName: session.currentToolName, input: session.currentCommandPreviewText)
        }
    }

    /// Matches on fragments because every agent names its tools differently.
    init(toolName: String?, input: String?) {
        let tool = (toolName ?? "").lowercased()
        if ["plan", "todo", "task", "agent"].contains(where: tool.contains) {
            self = .plan
        } else if tool == "ls" || ["grep", "glob", "search", "fetch", "find", "list", "browser", "chrome"].contains(where: tool.contains) {
            self = .search
        } else if ["read", "view"].contains(where: tool.contains) {
            self = .read
        } else if ["bash", "command", "shell", "exec", "stdin", "terminal"].contains(where: tool.contains) {
            // "cat Tests/A.swift" reads a test, it does not run one.
            let testRunner = #"\b(pytest|jest|vitest|phpunit|playwright|cypress|rspec|tests?\.sh)\b|(?<![\w/.=-])tests?(?![\w/.=])"#
            self = input?.range(of: testRunner, options: [.regularExpression, .caseInsensitive]) != nil ? .test : .run
        } else {
            self = .code
        }
    }
}
