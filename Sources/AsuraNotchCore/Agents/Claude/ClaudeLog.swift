import Foundation
import ImageIO
import UniformTypeIdentifiers

/// What a Claude Code chat wrote to its own log since the user's last message.
/// Read only while the notch is open, and after the first time only the new lines.
public struct ClaudeLog: Equatable, Sendable {
    public struct Step: Equatable, Sendable, Identifiable {
        public let id: String
        public let tool: String
        /// A file's name, what was searched for, or Claude's own few words about a command.
        public let subject: String?
        public let command: String?
        public internal(set) var isRunning = true
        public internal(set) var hasFailed = false
    }

    /// One step of Claude's own to-do list.
    public struct Goal: Equatable, Sendable, Identifiable {
        public enum Status: Equatable, Sendable { case open, current, done }

        public internal(set) var id: String
        public let title: String
        public internal(set) var status: Status

        public init(id: String, title: String, status: Status) {
            self.id = id
            self.title = title
            self.status = status
        }
    }

    public struct PullRequest: Equatable, Sendable {
        public let number: Int
        public let url: URL
    }

    public let path: String
    /// The newest ones, oldest first.
    public private(set) var steps: [Step] = []
    /// Claude's list, once it worked on it since the user's last message.
    public var goals: [Goal] { hasTouchedGoals ? allGoals : [] }
    private var allGoals: [Goal] = []
    private var hasTouchedGoals = false
    /// Lines that Claude's edits added and removed since the user's last message.
    public private(set) var addedLines = 0
    public private(set) var removedLines = 0
    public private(set) var promptedAt: Date?
    /// The first picture in the user's message, made small.
    public private(set) var promptPicture: Data?
    public private(set) var branch: String?
    public private(set) var pullRequest: PullRequest?
    /// How much of the chat Claude has in mind right now.
    public private(set) var contextTokens: Int?
    /// Where Claude shortens this chat by itself.
    public private(set) var shortensAt = smallLimit

    /// Claude shortens most chats at about 370,000 tokens, and those with a larger memory at about 970,000.
    static let smallLimit = 370_000
    static let largeLimit = 970_000
    private static let maxSteps = 60
    /// Logs grow to hundreds of megabytes, and the last message is almost always near the end.
    private static let tailLength: UInt64 = 8 * 1_024 * 1_024
    /// Claude's own bookkeeping says nothing about the work.
    private static let quietTools = ["ToolSearch", "TodoWrite", "TaskCreate", "TaskUpdate", "TaskList", "TaskGet"]

    private var offset: UInt64 = 0

    public init(path: String) {
        self.path = path
    }

    /// How full the chat's memory is, from 0 to 1.
    public var memory: Double? {
        contextTokens.map { min(1, Double($0) / Double(shortensAt)) }
    }

    /// Reads what is new in the file.
    public mutating func update() throws {
        let file = try FileHandle(forReadingFrom: URL(filePath: path))
        defer { try? file.close() }
        let size = try file.seekToEnd()
        guard size != offset else { return }
        if size < offset { self = ClaudeLog(path: path) }
        if offset == 0, size > Self.tailLength {
            // Only this tells a chat with a large memory from others, and it can be far back.
            let whole = try Data(contentsOf: URL(filePath: path), options: .alwaysMapped)
            if let found = whole.range(of: Data(#""subtype":"compact_boundary""#.utf8), options: .backwards) {
                let newline = UInt8(ascii: "\n")
                let start = whole[..<found.lowerBound].lastIndex(of: newline).map { $0 + 1 } ?? 0
                let end = whole[found.upperBound...].firstIndex(of: newline) ?? whole.endIndex
                if let record = try? JSONSerialization.jsonObject(with: whole[start..<end]) as? [String: Any] { add(record) }
            }
        }
        var skipsCutLine = false
        if size - offset > Self.tailLength {
            offset = size - Self.tailLength
            skipsCutLine = true
        }
        try file.seek(toOffset: offset)
        guard var new = try file.readToEnd(), let end = new.lastIndex(of: UInt8(ascii: "\n")) else { return }
        offset += UInt64(end + 1)
        new = new[...end]
        if skipsCutLine, let first = new.firstIndex(of: UInt8(ascii: "\n")) { new = new[(first + 1)...] }
        for line in new.split(separator: UInt8(ascii: "\n")) {
            autoreleasepool {
                if let record = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { add(record) }
            }
        }
    }

    /// Claude keeps its list with one of three tools, depending on its version and app.
    private mutating func updateGoals(_ call: [String: Any]) {
        guard let tool = call["name"] as? String, let input = call["input"] as? [String: Any] else { return }
        let statuses: [String: Goal.Status] = ["pending": .open, "in_progress": .current, "completed": .done]
        if tool == "TodoWrite" || tool.hasSuffix("__update_plan") {
            if let items = (input["todos"] ?? input["items"]) as? [[String: Any]] {
                allGoals = items.enumerated().compactMap { index, item in
                    (item["content"] as? String).map {
                        Goal(id: "\(index + 1)", title: $0, status: statuses[item["status"] as? String ?? ""] ?? .open)
                    }
                }
            }
            if input["advance"] as? Bool == true {
                for index in allGoals.indices where allGoals[index].status == .current { allGoals[index].status = .done }
                if let next = allGoals.firstIndex(where: { $0.status == .open }) { allGoals[next].status = .current }
            }
            for number in input["done"] as? [Int] ?? [] where allGoals.indices.contains(number - 1) {
                allGoals[number - 1].status = .done
            }
            if let number = input["start"] as? Int, allGoals.indices.contains(number - 1) { allGoals[number - 1].status = .current }
        } else if tool == "TaskCreate", let id = call["id"] as? String, let title = input["subject"] as? String {
            allGoals.append(Goal(id: id, title: title, status: .open))
        } else if tool == "TaskUpdate", let id = input["taskId"].map({ "\($0)" }), let index = allGoals.firstIndex(where: { $0.id == id }) {
            if input["status"] as? String == "deleted" {
                allGoals.remove(at: index)
            } else if let status = statuses[input["status"] as? String ?? ""] {
                allGoals[index].status = status
            }
        } else {
            return
        }
        hasTouchedGoals = true
    }

    private mutating func add(_ record: [String: Any]) {
        guard record["isSidechain"] as? Bool != true else { return }
        if let value = record["gitBranch"] as? String, !value.isEmpty { branch = value == "HEAD" ? nil : value }

        let message = record["message"] as? [String: Any]
        let blocks = message?["content"] as? [[String: Any]] ?? []
        switch record["type"] as? String {
        case "pr-link":
            if let number = record["prNumber"] as? Int, let url = (record["prUrl"] as? String).flatMap(URL.init),
               url.scheme == "https" {
                pullRequest = PullRequest(number: number, url: url)
            }
        case "system":
            guard record["subtype"] as? String == "compact_boundary",
                  let details = record["compactMetadata"] as? [String: Any] else { return }
            contextTokens = details["postTokens"] as? Int
            if details["trigger"] as? String == "auto", let before = details["preTokens"] as? Int {
                shortensAt = before > 600_000 ? Self.largeLimit : Self.smallLimit
            }
        case "assistant":
            if let usage = message?["usage"] as? [String: Any], message?["model"] as? String != "<synthetic>" {
                let tokens = ["input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"]
                    .reduce(0) { $0 + (usage[$1] as? Int ?? 0) }
                contextTokens = tokens
                if tokens > Self.smallLimit + 30_000 { shortensAt = Self.largeLimit }
            }
            for block in blocks where block["type"] as? String == "tool_use" {
                updateGoals(block)
                guard let id = block["id"] as? String, let tool = block["name"] as? String,
                      !Self.quietTools.contains(tool), !tool.hasPrefix("mcp__ccd_"),
                      !steps.contains(where: { $0.id == id }) else { continue }
                let input = block["input"] as? [String: Any] ?? [:]
                let file = (input["file_path"] ?? input["notebook_path"]) as? String
                let subject = file.map { URL(filePath: $0).lastPathComponent }
                    ?? ((input["pattern"] ?? input["query"]) as? String).map { "“\($0)”" }
                    ?? input["description"] as? String
                    ?? (input["url"] as? String).flatMap { URL(string: $0)?.host() }
                steps.append(Step(id: id, tool: tool, subject: subject, command: input["command"] as? String))
                if steps.count > Self.maxSteps { steps.removeFirst() }
            }
        case "user":
            if let result = record["toolUseResult"] as? [String: Any] {
                if let number = (result["task"] as? [String: Any])?["id"],
                   let call = blocks.first(where: { $0["type"] as? String == "tool_result" })?["tool_use_id"] as? String,
                   let index = allGoals.firstIndex(where: { $0.id == call }) {
                    allGoals[index].id = "\(number)"
                }
                let hunks = result["structuredPatch"] as? [[String: Any]] ?? []
                for line in hunks.flatMap({ $0["lines"] as? [String] ?? [] }) {
                    if line.hasPrefix("+") { addedLines += 1 } else if line.hasPrefix("-") { removedLines += 1 }
                }
                // A new file comes without a patch.
                if hunks.isEmpty, result["type"] as? String == "create", let content = result["content"] as? String {
                    addedLines += content.split(separator: "\n", omittingEmptySubsequences: false).count - (content.hasSuffix("\n") ? 1 : 0)
                }
            }
            for block in blocks where block["type"] as? String == "tool_result" {
                guard let index = steps.lastIndex(where: { $0.id == block["tool_use_id"] as? String }) else { continue }
                steps[index].isRunning = false
                steps[index].hasFailed = block["is_error"] as? Bool == true
            }
            let pictures = blocks.filter { $0["type"] as? String == "image" }
            guard ClaudeTranscriptDiscovery.promptText(from: record) != nil
                    || (!pictures.isEmpty && record["isMeta"] as? Bool != true) else { return }
            steps = []
            addedLines = 0
            removedLines = 0
            hasTouchedGoals = false
            if allGoals.allSatisfy({ $0.status == .done }) { allGoals = [] }
            promptedAt = (record["timestamp"] as? String).flatMap { try? Date($0, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)) }
            promptPicture = nil
            guard let text = (pictures.first?["source"] as? [String: Any])?["data"] as? String,
                  let data = Data(base64Encoded: text),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 240,
                  ] as CFDictionary) else { return }
            let small = NSMutableData()
            if let destination = CGImageDestinationCreateWithData(small, UTType.png.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(destination, picture, nil)
                if CGImageDestinationFinalize(destination) { promptPicture = small as Data }
            }
        default:
            break
        }
    }
}
