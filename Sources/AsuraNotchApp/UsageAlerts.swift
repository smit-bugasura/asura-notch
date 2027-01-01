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

/// A limit that ends before it resets, if work goes on as it did so far.
struct LimitFuse: Equatable {
    let limit: UsageLimit
    let startedAt: Date
    let runsOutAt: Date
    let resetsAt: Date

    /// Nil while there is no reason to worry, or too little to tell.
    init?(_ limit: UsageLimit, now: Date) {
        guard let resetsAt = limit.resetsAt, resetsAt > now, limit.percent >= 20, limit.percent < 100,
              let match = limit.label.wholeMatch(of: /(\d+)([hd])/), let count = Double(match.1) else { return nil }
        let length = count * (match.2 == "h" ? 3_600 : 86_400)
        let startedAt = resetsAt.addingTimeInterval(-length)
        let elapsed = now.timeIntervalSince(startedAt)
        guard elapsed >= length * 0.1 else { return nil }
        let runsOutAt = startedAt.addingTimeInterval(elapsed * 100 / limit.percent)
        // A close finish is not worth a warning.
        guard resetsAt.timeIntervalSince(runsOutAt) > length * 0.05 else { return nil }
        self.limit = limit
        self.startedAt = startedAt
        self.runsOutAt = runsOutAt
        self.resetsAt = resetsAt
    }

    /// From 0 at the start of the limit's period to 1 at its reset.
    func position(of date: Date) -> Double {
        min(1, max(0, date.timeIntervalSince(startedAt) / resetsAt.timeIntervalSince(startedAt)))
    }

    /// "Claude, 5 hours"
    @MainActor
    func name(in lang: LanguageManager) -> String {
        let period = ["5h", "7d"].contains(limit.label) ? lang.t("fuse.period.\(limit.label)") : limit.label
        return "\(limit.agent), \(period)"
    }
}

/// How each limit was used in its current period, for the curve behind the fuse.
struct UsageHistory: Codable, Equatable {
    static let defaultsKey = "usage.history"

    struct Point: Codable, Equatable {
        let date: Date
        let percent: Double
    }

    struct Period: Codable, Equatable {
        var resetsAt: Date
        var points: [Point] = []
    }

    private(set) var periods: [String: Period] = [:]

    /// Returns whether there was something new. Only changes are kept, so a week stays small.
    mutating func add(_ limits: [UsageLimit], now: Date) -> Bool {
        let before = self
        for limit in limits {
            guard let resetsAt = limit.resetsAt, resetsAt > now else { continue }
            var period = periods[limit.id] ?? Period(resetsAt: resetsAt)
            // The reported time moves by a few seconds within one period.
            if abs(resetsAt.timeIntervalSince(period.resetsAt)) > 30 * 60 { period = Period(resetsAt: resetsAt) }
            if (period.points.last?.percent ?? 0) + 1 <= limit.percent {
                period.points.append(Point(date: now, percent: limit.percent))
            }
            periods[limit.id] = period
        }
        return self != before
    }

    func points(for fuse: LimitFuse) -> [Point] {
        guard let period = periods[fuse.limit.id], abs(period.resetsAt.timeIntervalSince(fuse.resetsAt)) < 30 * 60 else { return [] }
        return period.points
    }
}

struct UsageAlert: Equatable, Identifiable {
    enum Kind: Equatable {
        case level, usedUp, reset, runsOut
    }

    let id = UUID()
    let kind: Kind
    let agent: String
    let label: String
    let percent: Double
    let resetsAt: Date?
    var fuse: LimitFuse?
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
    /// The resets of the periods for which an early end was announced. Logs from before 1.4 have none.
    var fuses: [String: Date]?

    mutating func check(_ limits: [UsageLimit], levels: Set<Int>, warnsEarly: Bool = false, now: Date) -> [UsageAlert] {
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

        guard warnsEarly else { return alerts }
        for fuse in limits.compactMap({ LimitFuse($0, now: now) }) where fuse.limit.percent >= 40 {
            let id = fuse.limit.id
            if let known = fuses?[id], abs(known.timeIntervalSince(fuse.resetsAt)) < 30 * 60 { continue }
            fuses = (fuses ?? [:]).merging([id: fuse.resetsAt]) { $1 }
            // It says more than the percentage alone.
            alerts.removeAll { $0.kind == .level && $0.agent == fuse.limit.agent && $0.label == fuse.limit.label }
            alerts.append(UsageAlert(
                kind: .runsOut, agent: fuse.limit.agent, label: fuse.limit.label,
                percent: fuse.limit.percent, resetsAt: fuse.resetsAt, fuse: fuse
            ))
        }
        return alerts
    }
}
