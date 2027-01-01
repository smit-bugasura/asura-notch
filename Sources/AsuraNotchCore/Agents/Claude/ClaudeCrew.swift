import Foundation
import SQLite3

/// A helper that a chat started, doing its own job.
public struct AgentHelper: Equatable, Sendable, Identifiable {
    public let id: String
    public var name: String
    public var startedAt: Date?
    public var isDone: Bool
    public var tool: String?
    public var command: String?

    public init(id: String, name: String, startedAt: Date? = nil, isDone: Bool = false, tool: String? = nil, command: String? = nil) {
        self.id = id
        self.name = name
        self.startedAt = startedAt
        self.isDone = isDone
        self.tool = tool
        self.command = command
    }
}

public enum ClaudeCrew {
    /// A helper that wrote nothing for this long was stopped without a word.
    private static let silence: TimeInterval = 15 * 60

    /// The helpers of one chat: those at work, and those that finished since `start`.
    /// Claude keeps a log for each one in a folder beside the chat's own log.
    public static func helpers(ofTranscriptAt path: String, since start: Date?, now: Date = .now) -> [AgentHelper] {
        let folder = URL(filePath: path).deletingPathExtension().appending(path: "subagents", directoryHint: .isDirectory)
        let keys: [URLResourceKey] = [.contentModificationDateKey, .creationDateKey]
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { return [] }

        var helpers: [AgentHelper] = []
        for case let file as URL in files where file.pathExtension == "jsonl" && file.lastPathComponent.hasPrefix("agent-") {
            guard let values = try? file.resourceValues(forKeys: Set(keys)), let changed = values.contentModificationDate else { continue }
            let isSilent = now.timeIntervalSince(changed) > silence
            guard !isSilent || start.map({ changed >= $0 }) == true else { continue }

            let about = (try? Data(contentsOf: file.deletingPathExtension().appendingPathExtension("meta.json")))
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            guard about["spawnDepth"] as? Int ?? 1 == 1 else { continue }
            var helper = AgentHelper(
                id: file.deletingPathExtension().lastPathComponent.replacing("agent-", with: ""),
                name: about["description"] as? String ?? about["agentType"] as? String ?? "",
                startedAt: values.creationDate,
                isDone: isSilent || about["finished"] as? Bool == true
            )
            if !helper.isDone { readLastStep(of: &helper, in: file) }
            if helper.isDone, start.map({ changed < $0 }) ?? true { continue }
            helpers.append(helper)
        }
        return helpers.sorted { ($0.startedAt ?? .distantPast, $0.id) < ($1.startedAt ?? .distantPast, $1.id) }
    }

    private static func readLastStep(of helper: inout AgentHelper, in url: URL) {
        guard let file = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? file.close() }
        let size = (try? file.seekToEnd()) ?? 0
        try? file.seek(toOffset: size - min(size, 256 * 1_024))
        guard let tail = try? file.readToEnd() else { return }
        var isLast = true
        for line in tail.split(separator: UInt8(ascii: "\n")).reversed() {
            guard let record = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let message = record["message"] as? [String: Any] else { continue }
            if isLast, message["stop_reason"] as? String == "end_turn" {
                helper.isDone = true
                return
            }
            isLast = false
            if let step = (message["content"] as? [[String: Any]])?.last(where: { $0["type"] as? String == "tool_use" }) {
                helper.tool = step["name"] as? String
                helper.command = (step["input"] as? [String: Any])?["command"] as? String
                return
            }
        }
    }
}

/// T3 Code runs its helpers as chats of their own. Its database on this Mac says who started them.
public enum T3CodeHelpers {
    public struct Parent: Equatable, Sendable {
        /// The thread that started the helper.
        public let threadID: String
        public let helperName: String

        public init(threadID: String, helperName: String) {
            self.threadID = threadID
            self.helperName = helperName
        }
    }

    public struct ReadError: LocalizedError {
        let message: String
        public var errorDescription: String? { message }
    }

    public static var databaseURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: ".t3/userdata/statev2.sqlite")
    }

    /// The thread in a link like `t3code://threads/<machine>/<thread>`.
    public static func threadID(in link: String?) -> String? {
        guard let link, link.hasPrefix("t3code://threads/") else { return nil }
        let parts = link.split(separator: "/", maxSplits: 3)
        return parts.count == 4 ? String(parts[3]) : nil
    }

    /// Nil for a chat that the user started.
    public static func parent(ofThread thread: String, in database: URL = databaseURL) throws -> Parent? {
        var db: OpaquePointer?
        var statement: OpaquePointer?
        defer {
            sqlite3_finalize(statement)
            sqlite3_close(db)
        }
        let query = """
        SELECT s.thread_id, coalesce(t.title, '') FROM orchestration_v2_projection_subagents s
        LEFT JOIN orchestration_v2_projection_threads t ON t.thread_id = s.child_thread_id
        WHERE s.child_thread_id = ? LIMIT 1
        """
        guard sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              sqlite3_busy_timeout(db, 500) == SQLITE_OK,
              sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else {
            throw ReadError(message: String(cString: sqlite3_errmsg(db)))
        }
        // SQLite must copy the text: Swift's own is gone after this call.
        sqlite3_bind_text(statement, 1, thread, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        switch sqlite3_step(statement) {
        case SQLITE_ROW:
            return Parent(
                threadID: String(cString: sqlite3_column_text(statement, 0)),
                helperName: String(cString: sqlite3_column_text(statement, 1))
            )
        case SQLITE_DONE:
            return nil
        default:
            throw ReadError(message: String(cString: sqlite3_errmsg(db)))
        }
    }
}
