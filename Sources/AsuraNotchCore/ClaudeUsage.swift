import Foundation

public struct ClaudeUsageWindow: Equatable, Codable, Sendable {
    public var usedPercentage: Double
    public var resetsAt: Date?

    public init(usedPercentage: Double, resetsAt: Date?) {
        self.usedPercentage = usedPercentage
        self.resetsAt = resetsAt
    }

    public var roundedUsedPercentage: Int {
        Int(usedPercentage.rounded())
    }
}

public struct ClaudeUsageSnapshot: Equatable, Codable, Sendable {
    public var fiveHour: ClaudeUsageWindow?
    public var sevenDay: ClaudeUsageWindow?
    public var cachedAt: Date?

    public init(
        fiveHour: ClaudeUsageWindow?,
        sevenDay: ClaudeUsageWindow?,
        cachedAt: Date? = nil
    ) {
        self.fiveHour = fiveHour
        self.sevenDay = sevenDay
        self.cachedAt = cachedAt
    }

    public var isEmpty: Bool {
        fiveHour == nil && sevenDay == nil
    }
}

public enum ClaudeUsageLoader {
    public static let defaultCacheURL = URL(fileURLWithPath: "/tmp/asura-notch-rl.json")
    public static let legacyCacheURL = URL(fileURLWithPath: "/tmp/open-island-rl.json")

    /// The newest reading Claude left on this Mac, without periods that are already over.
    /// The status line runs only in a terminal; sessions in Claude's desktop app leave theirs in `.claude.json`.
    public static func load(
        statusLineCaches: [URL] = [defaultCacheURL, legacyCacheURL],
        claudeFile: URL = claudeFileURL,
        now: Date = .now
    ) throws -> ClaudeUsageSnapshot? {
        var newest = try load(from: statusLineCaches)
        // Claude rewrites this file often. If it can't be read just now, the next look in 30 seconds will do.
        // Only the usage numbers are taken from it.
        if let data = try? Data(contentsOf: claudeFile),
           let cache = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["cachedUsageUtilization"] as? [String: Any],
           let payload = cache["utilization"] as? [String: Any],
           let milliseconds = number(from: cache["fetchedAtMs"]) {
            let readAt = Date(timeIntervalSince1970: milliseconds / 1_000)
            if readAt > newest?.cachedAt ?? .distantPast {
                newest = ClaudeUsageSnapshot(
                    fiveHour: usageWindow(for: "five_hour", in: payload),
                    sevenDay: usageWindow(for: "seven_day", in: payload),
                    cachedAt: readAt
                )
            }
        }
        if let reset = newest?.fiveHour?.resetsAt, reset <= now { newest?.fiveHour = nil }
        if let reset = newest?.sevenDay?.resetsAt, reset <= now { newest?.sevenDay = nil }
        return newest?.isEmpty == false ? newest : nil
    }

    /// `.claude.json` is beside the default `~/.claude`, but inside a folder the user chose.
    public static var claudeFileURL: URL {
        let folder = ClaudeConfigDirectory.resolved().standardizedFileURL
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        return (folder.path == home.appendingPathComponent(".claude").path ? home : folder).appendingPathComponent(".claude.json")
    }

    public static func load(from url: URL) throws -> ClaudeUsageSnapshot? {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }

        let data = try Data(contentsOf: url)
        let object = try JSONSerialization.jsonObject(with: data)
        guard let payload = object as? [String: Any] else {
            return nil
        }

        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let cachedAt = attributes?[.modificationDate] as? Date
        let snapshot = ClaudeUsageSnapshot(
            fiveHour: usageWindow(for: "five_hour", in: payload),
            sevenDay: usageWindow(for: "seven_day", in: payload),
            cachedAt: cachedAt
        )

        return snapshot.isEmpty ? nil : snapshot
    }

    public static func load(from urls: [URL]) throws -> ClaudeUsageSnapshot? {
        let candidates = urls
            .filter { FileManager.default.fileExists(atPath: $0.path) }
            .map { url in
                let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
                let modificationDate = attributes?[.modificationDate] as? Date ?? .distantPast
                return (url, modificationDate)
            }
            .sorted { lhs, rhs in
                lhs.1 > rhs.1
            }

        for (url, _) in candidates {
            if let snapshot = try load(from: url) {
                return snapshot
            }
        }

        return nil
    }

    private static func usageWindow(for key: String, in payload: [String: Any]) -> ClaudeUsageWindow? {
        guard let window = payload[key] as? [String: Any],
              let rawPercentage = number(from: window["used_percentage"]) ?? number(from: window["utilization"]) else {
            return nil
        }

        return ClaudeUsageWindow(
            usedPercentage: rawPercentage,
            resetsAt: date(from: window["resets_at"])
        )
    }

    private static func number(from value: Any?) -> Double? {
        switch value {
        case let value as NSNumber:
            value.doubleValue
        case let value as String:
            Double(value)
        default:
            nil
        }
    }

    private static func date(from value: Any?) -> Date? {
        switch value {
        case let value as NSNumber:
            return Date(timeIntervalSince1970: value.doubleValue)
        case let value as String:
            if let seconds = Double(value) {
                return Date(timeIntervalSince1970: seconds)
            }
            let formatterWithFractionalSeconds = ISO8601DateFormatter()
            formatterWithFractionalSeconds.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = formatterWithFractionalSeconds.date(from: value) {
                return date
            }
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime]
            if let date = formatter.date(from: value) {
                return date
            }
            return nil
        default:
            return nil
        }
    }
}
