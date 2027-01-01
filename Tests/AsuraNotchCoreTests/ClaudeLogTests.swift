import Foundation
import SQLite3
import Testing
@testable import AsuraNotchCore

struct ClaudeLogTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "claude-log-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func append(_ records: [[String: Any]], to file: URL) throws {
        var data = (try? Data(contentsOf: file)) ?? Data()
        for record in records { data += try JSONSerialization.data(withJSONObject: record) + Data("\n".utf8) }
        try data.write(to: file)
    }

    private func prompt(_ text: String, at time: String = "2027-01-01T10:00:00.000Z") -> [String: Any] {
        ["type": "user", "timestamp": time, "message": ["role": "user", "content": text]]
    }

    private func answer(
        _ id: String, tool: String? = nil, input: [String: Any] = [:], tokens: Int = 1_000,
        model: String = "claude-opus-5-6", at time: String = "2027-01-01T10:00:01.000Z"
    ) -> [String: Any] {
        ["type": "assistant", "timestamp": time, "message": [
            "id": id, "role": "assistant", "model": model,
            "content": tool.map { [["type": "tool_use", "id": "tool-\(id)", "name": $0, "input": input]] } ?? [],
            "usage": ["input_tokens": tokens, "output_tokens": 100],
        ] as [String: Any]]
    }

    private func result(_ id: String, failed: Bool = false) -> [String: Any] {
        ["type": "user", "message": ["role": "user", "content": [
            ["type": "tool_result", "tool_use_id": "tool-\(id)", "is_error": failed],
        ]]]
    }

    @Test func followsTheStepsSinceTheLastMessage() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "chat.jsonl")
        try append([
            prompt("An old wish"), answer("0", tool: "Read", input: ["file_path": "/a/old.swift"]), result("0"),
            prompt("Fix the login page"),
            answer("1", tool: "Read", input: ["file_path": "/a/Login.tsx"]), result("1"),
            answer("2", tool: "TaskUpdate"), result("2"),
            answer("3", tool: "Bash", input: ["command": "npm test", "description": "Run the tests"]),
            ["type": "pr-link", "prNumber": 214, "prUrl": "https://github.com/a/b/pull/214", "gitBranch": "login"],
        ], to: file)

        var log = ClaudeLog(path: file.path)
        try log.update()
        #expect(log.steps.map(\.subject) == ["Login.tsx", "Run the tests"])
        #expect(log.steps.map(\.isRunning) == [false, true])
        #expect(log.pullRequest?.number == 214)
        #expect(log.branch == "login")
        #expect(log.promptedAt != nil)

        // Only the new lines are read, and a line that is still being written waits.
        try append([result("3", failed: true)], to: file)
        let half = try FileHandle(forWritingTo: file)
        try half.seekToEnd()
        try half.write(contentsOf: Data(#"{"type":"assist"#.utf8))
        try half.close()
        try log.update()
        #expect(log.steps.last?.hasFailed == true)
        #expect(log.steps.count == 2)
    }

    @Test func knowsHowFullAChatIs() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "chat.jsonl")
        try append([answer("1", tokens: 185_000)], to: file)
        var log = ClaudeLog(path: file.path)
        try log.update()
        #expect(log.memory == 0.5)

        try append([["type": "system", "subtype": "compact_boundary", "compactMetadata": [
            "trigger": "auto", "preTokens": 971_000, "postTokens": 97_000,
        ]]], to: file)
        try log.update()
        #expect(log.memory == 0.1)
    }

    @Test func listsHelpersAtWorkAndThoseThatJustFinished() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let helpers = folder.appending(path: "chat/subagents")
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        try append([answer("1", tool: "Bash", input: ["command": "swift test"])], to: helpers.appending(path: "agent-a.jsonl"))
        try append([["description": "Write tests"]], to: helpers.appending(path: "agent-a.meta.json"))
        try append([answer("2")], to: helpers.appending(path: "agent-b.jsonl"))
        try append([["description": "Check rules", "finished": true]], to: helpers.appending(path: "agent-b.meta.json"))

        let path = folder.appending(path: "chat.jsonl").path
        let found = ClaudeCrew.helpers(ofTranscriptAt: path, since: .now.addingTimeInterval(-60))
        #expect(found.first { $0.id == "a" }?.command == "swift test")
        #expect(Set(found.filter(\.isDone).map(\.name)) == ["Check rules"])
        // Finished before the user's last message.
        #expect(ClaudeCrew.helpers(ofTranscriptAt: path, since: .now.addingTimeInterval(60)).map(\.id) == ["a"])
        // Nothing written for a long time: it was stopped.
        #expect(ClaudeCrew.helpers(ofTranscriptAt: path, since: nil, now: .now.addingTimeInterval(3_600)).isEmpty)
    }

    @Test func findsWhoStartedAT3CodeHelper() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "state.sqlite")
        var db: OpaquePointer?
        #expect(sqlite3_open(file.path, &db) == SQLITE_OK)
        #expect(sqlite3_exec(db, """
        CREATE TABLE orchestration_v2_projection_subagents (thread_id TEXT, child_thread_id TEXT);
        CREATE TABLE orchestration_v2_projection_threads (thread_id TEXT, title TEXT);
        INSERT INTO orchestration_v2_projection_subagents VALUES ('main', 'thread:task:1');
        INSERT INTO orchestration_v2_projection_threads VALUES ('thread:task:1', 'Check the menu');
        """, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(db)

        let thread = try #require(T3CodeHelpers.threadID(in: "t3code://threads/machine/thread:task:1"))
        #expect(try T3CodeHelpers.parent(ofThread: thread, in: file) == .init(threadID: "main", helperName: "Check the menu"))
        #expect(try T3CodeHelpers.parent(ofThread: "main", in: file) == nil)
        #expect(throws: (any Error).self) { try T3CodeHelpers.parent(ofThread: "main", in: folder.appending(path: "none")) }
    }

    @Test func countsEveryAnswerOnce() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let now = try Date("2027-01-01T12:00:00Z", strategy: .iso8601)
        let first = answer("1", tokens: 1_000_000)
        // The same answer on two lines, and again in a chat that was split off.
        try append([first, first], to: folder.appending(path: "a.jsonl"))
        try append([first, answer("2", model: "gpt-9")], to: folder.appending(path: "b.jsonl"))
        var costs = ClaudeCosts()
        try costs.update(from: folder, now: now)
        let day = ClaudeCosts.key(for: try Date("2027-01-01T10:00:01Z", strategy: .iso8601))
        #expect(abs((costs.days[day]?["claude-opus-5-6"] ?? 0) - 4.002) < 0.000_001)
        #expect(costs.days[day]?.count == 1)

        // Saved and read back, with the old logs gone.
        let saved = folder.appending(path: "costs.plist")
        try costs.write(to: saved)
        try FileManager.default.removeItem(at: folder.appending(path: "a.jsonl"))
        costs = try ClaudeCosts(contentsOf: saved)
        try append([answer("3", tokens: 1_000_000)], to: folder.appending(path: "b.jsonl"))
        try costs.update(from: folder, now: now)
        #expect(abs((costs.days[day]?["claude-opus-5-6"] ?? 0) - 8.004) < 0.000_001)
    }

    /// Checked against the totals Claude Code itself writes to its logs.
    @Test func pricesMatchClaudesOwn() throws {
        func cost(_ model: String, _ input: Int, _ output: Int, _ read: Int, _ short: Int, _ hour: Int) throws -> Double {
            try #require(ClaudeCosts.cost(of: [
                "input_tokens": input, "output_tokens": output, "cache_read_input_tokens": read,
                "cache_creation_input_tokens": short + hour, "cache_creation": ["ephemeral_1h_input_tokens": hour],
            ], model: model))
        }
        #expect(abs(try cost("claude-fable-5-2", 15_102, 67_428, 16_791_971, 605_976, 669_179) - 22.9429542) < 0.000_1)
        #expect(abs(try cost("claude-opus-5-6", 4_972, 32_683, 9_210_574, 0, 327_689) - 5.1371748) < 0.000_1)
        #expect(abs(try cost("claude-haiku-5-5", 1_313, 295, 0, 0, 0) - 0.0002788) < 0.000_000_1)
    }
}
