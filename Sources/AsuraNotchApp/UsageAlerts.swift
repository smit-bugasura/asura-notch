import Foundation

/// One limit of one agent, such as Claude's 5-hour limit.
struct UsageLimit: Equatable, Identifiable {
    let id: String
    let agent: String
    /// Short name as the agents report it: "5h", "7d".
    let label: String
    let percent: Double
    let resetsAt: Date?

    /// Nobody reports a reset until the agent runs again, so an old number means 0%.
    func currentPercent(at now: Date) -> Double {
        resetsAt.map { $0 <= now } == true ? 0 : percent
    }
}

struct UsageAlert: Equatable, Identifiable {
    enum Kind: Equatable {
        case level, usedUp, reset
    }

    let id = UUID()
    let kind: Kind
    let agent: String
    let label: String
    let percent: Double
    let resetsAt: Date?
}

/// Remembers what was announced, so each level shows once per limit window, also after a restart.
struct UsageAlertLog: Codable, Equatable {
    static let defaultsKey = "usage.alerts"
    /// A reset that happened while the Mac slept is old news after this.
    private static let resetNewsLifetime: TimeInterval = 10 * 60

    struct Entry: Codable, Equatable {
        var agent: String
        var label: String
        var level: Int
        var resetsAt: Date?
    }

    var entries: [String: Entry] = [:]

    mutating func check(_ limits: [UsageLimit], levels: Set<Int>, now: Date) -> [UsageAlert] {
        var alerts: [UsageAlert] = []

        for (id, entry) in entries {
            guard let resetsAt = entry.resetsAt, resetsAt <= now else { continue }
            entries[id] = nil
            if now.timeIntervalSince(resetsAt) < Self.resetNewsLifetime {
                alerts.append(UsageAlert(kind: .reset, agent: entry.agent, label: entry.label, percent: 0, resetsAt: nil))
            }
        }

        for limit in limits where limit.resetsAt.map({ $0 > now }) ?? true {
            if let known = entries[limit.id]?.resetsAt, let next = limit.resetsAt, next.timeIntervalSince(known) > 30 * 60 {
                entries[limit.id] = nil
            }
            let percent = Int(limit.percent.rounded())
            guard let level = levels.union([100]).filter({ $0 <= percent }).max() else {
                entries[limit.id] = nil
                continue
            }
            guard level > entries[limit.id]?.level ?? 0 else { continue }
            entries[limit.id] = Entry(agent: limit.agent, label: limit.label, level: level, resetsAt: limit.resetsAt)
            alerts.append(UsageAlert(
                kind: level == 100 ? .usedUp : .level,
                agent: limit.agent, label: limit.label, percent: limit.percent, resetsAt: limit.resetsAt
            ))
        }
        return alerts
    }
}
