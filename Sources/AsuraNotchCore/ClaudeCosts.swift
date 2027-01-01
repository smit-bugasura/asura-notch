import Foundation

/// What Claude Code's work would have cost at API prices, per day and model.
///
/// Claude writes the tokens of every answer to its logs. It deletes old logs after a while,
/// so the sums are kept in a file of their own on this Mac.
public struct ClaudeCosts: Codable, Equatable, Sendable {
    /// US dollars by day ("2027-01-31") and model.
    public private(set) var days: [String: [String: Double]] = [:]
    /// How far each log has been read.
    private var offsets: [String: UInt64] = [:]
    /// Answers that were counted, by day: a chat that was split off holds copies of earlier ones.
    private var counted: [String: Set<UInt64>] = [:]

    /// Copies older than this are never counted, so the list of answers can stay short.
    private static let memory: TimeInterval = 35 * 86_400

    public static let file = URL.applicationSupportDirectory.appending(path: "asura-notch/claude-costs.plist")

    public init() {}

    public init(contentsOf file: URL) throws {
        self = try PropertyListDecoder().decode(Self.self, from: Data(contentsOf: file))
    }

    public func write(to file: URL) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(self).write(to: file, options: .atomic)
    }

    public static func key(for day: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Adds everything that is new in the logs.
    public mutating func update(from root: URL = ClaudeTranscriptDiscovery.defaultRootURL, now: Date = .now) throws {
        guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) else { return }
        let isFirstTime = offsets.isEmpty
        let oldest = Self.key(for: now.addingTimeInterval(-Self.memory))
        let usage = #""usage""#, assistant = #""type":"assistant""#
        var found: Set<String> = []

        for case let file as URL in files where file.pathExtension == "jsonl" {
            found.insert(file.path)
            guard let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else { continue }
            var start = Int(offsets[file.path] ?? 0)
            guard size != start else { continue }
            if size < start { start = 0 }
            let data = try Data(contentsOf: file, options: .alwaysMapped)
            guard start < data.count else { continue }

            // Most of a log is pictures, so lines without an answer are skipped at the speed of memory.
            data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                guard let base = bytes.baseAddress else { return }
                while let newline = memchr(base + start, 0x0A, bytes.count - start) {
                    let line = base + start, length = UnsafeRawPointer(newline) - line
                    start += length + 1
                    guard memmem(line, length, usage, usage.utf8.count) != nil,
                          memmem(line, length, assistant, assistant.utf8.count) != nil else { continue }
                    autoreleasepool {
                        count(Data(bytes: line, count: length), since: isFirstTime ? nil : oldest)
                    }
                }
            }
            offsets[file.path] = UInt64(start)
        }
        offsets = offsets.filter { found.contains($0.key) }
        counted = counted.filter { $0.key >= oldest }
    }

    private mutating func count(_ line: Data, since oldest: String?) {
        guard let record = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              record["type"] as? String == "assistant",
              let message = record["message"] as? [String: Any],
              let id = message["id"] as? String, let model = message["model"] as? String,
              let tokens = message["usage"] as? [String: Any],
              let date = (record["timestamp"] as? String).flatMap({
                  try? Date($0, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true))
              }),
              let cost = Self.cost(of: tokens, model: model) else { return }
        let day = Self.key(for: date)
        if let oldest, day < oldest { return }
        let hash = id.utf8.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
        guard counted[day, default: []].insert(hash).inserted else { return }
        days[day, default: [:]][model, default: 0] += cost
    }

    /// Dollars for a million tokens: input, output, cache read. Writing to the cache costs 1.25 times
    /// the input for 5 minutes and twice the input for an hour.
    /// From https://platform.claude.com/docs/en/about-claude/pricing (December 2026).
    private static let prices: [(model: String, input: Double, output: Double, cacheRead: Double)] = [
        ("fable-5-2", 8, 40, 0.2), ("mythos-5-2", 8, 40, 0.2),
        ("fable-5-1", 10, 50, 0.25), ("mythos-5-1", 10, 50, 0.25),
        ("fable-5", 10, 50, 1), ("mythos-5", 10, 50, 1),
        ("opus-5-6", 4, 20, 0.2), ("opus-5-5", 4, 20, 0.2), ("opus-5", 5, 25, 0.5),
        ("opus-4-1", 15, 75, 1.5), ("opus-4-2025", 15, 75, 1.5), ("opus-4", 5, 25, 0.5),
        ("sonnet-5-6", 2, 10, 0.1), ("sonnet-5-5", 2, 10, 0.1), ("sonnet-5", 2, 10, 0.2), ("sonnet-4", 3, 15, 0.3),
        ("haiku-5-5", 0.1, 0.5, 0.01), ("haiku-4-5", 1, 5, 0.1),
    ]

    /// Nil for a model whose price is not known.
    static func cost(of usage: [String: Any], model: String) -> Double? {
        // A newer version of a known model counts like the newest one here.
        guard let price = prices.first(where: { model.contains($0.model) })
            ?? prices.first(where: { model.contains($0.model.prefix { $0 != "-" }) }) else { return nil }
        let creation = usage["cache_creation"] as? [String: Any]
        let input = Double(usage["input_tokens"] as? Int ?? 0)
        let output = Double(usage["output_tokens"] as? Int ?? 0)
        let read = Double(usage["cache_read_input_tokens"] as? Int ?? 0)
        let written = Double(usage["cache_creation_input_tokens"] as? Int ?? 0)
        let hourly = Double(creation?["ephemeral_1h_input_tokens"] as? Int ?? 0)

        let inputCost = input + 1.25 * (written - hourly) + 2 * hourly
        var cost = (inputCost * price.input + output * price.output + read * price.cacheRead) / 1_000_000
        if usage["speed"] as? String == "fast" { cost *= 2 }
        // Haiku 5.5 costs five times as much for long requests.
        if price.model == "haiku-5-5", input + read + written > 100_000 { cost *= 5 }
        return cost
    }
}
