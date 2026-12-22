import Foundation
import Testing
@testable import AsuraNotchCore

struct ClaudeTranscriptDiscoveryTests {
    /// Writes a single-line jsonl transcript into a throwaway root and returns
    /// the discovery instance pointed at it. Caller is responsible for cleanup
    /// via the returned root URL.
    private func makeDiscovery(
        line: String,
        fileName: String = "\(UUID().uuidString).jsonl"
    ) throws -> (discovery: ClaudeTranscriptDiscovery, root: URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("asura-notch-transcript-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try line.write(
            to: root.appendingPathComponent(fileName),
            atomically: true,
            encoding: .utf8
        )
        return (ClaudeTranscriptDiscovery(rootURL: root), root)
    }

    @Test
    func desktopEntrypointTagsSessionAsClaudeApp() throws {
        let line = #"{"type":"attachment","sessionId":"abc12345","cwd":"/Users/test/project","entrypoint":"claude-desktop","timestamp":"2026-07-22T18:00:00Z"}"#
        let (discovery, root) = try makeDiscovery(line: line)
        defer { try? FileManager.default.removeItem(at: root) }

        let sessions = discovery.discoverRecentSessions()

        #expect(sessions.count == 1)
        #expect(sessions.first?.jumpTarget?.terminalApp == "Claude.app")
    }

    @Test
    func cliEntrypointStaysUnknown() throws {
        // A terminal (`cli`) session has no claude-desktop entrypoint and must
        // keep the "Unknown" sentinel — the terminal resolver handles it later.
        let line = #"{"type":"attachment","sessionId":"def67890","cwd":"/Users/test/project","entrypoint":"cli","timestamp":"2026-07-22T18:00:00Z"}"#
        let (discovery, root) = try makeDiscovery(line: line)
        defer { try? FileManager.default.removeItem(at: root) }

        let sessions = discovery.discoverRecentSessions()

        #expect(sessions.count == 1)
        #expect(sessions.first?.jumpTarget?.terminalApp == "Unknown")
    }

    @Test
    func absentEntrypointFieldStaysUnknown() throws {
        // Older transcripts predate the entrypoint field entirely; they must
        // still resolve to "Unknown" rather than crashing or misclassifying.
        let line = #"{"type":"attachment","sessionId":"aaa11111","cwd":"/Users/test/project","timestamp":"2026-07-22T18:00:00Z"}"#
        let (discovery, root) = try makeDiscovery(line: line)
        defer { try? FileManager.default.removeItem(at: root) }

        let sessions = discovery.discoverRecentSessions()

        #expect(sessions.count == 1)
        #expect(sessions.first?.jumpTarget?.terminalApp == "Unknown")
    }

    @Test
    func firstNonEmptyEntrypointIsLatched() throws {
        // An empty earlier entrypoint is skipped, the first non-empty value is
        // latched ("claude-desktop"), and a later record ("cli") must not
        // overwrite it.
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("asura-notch-transcript-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let lines = [
            #"{"type":"attachment","sessionId":"bbb22222","cwd":"/Users/test/project","entrypoint":"","timestamp":"2026-07-22T17:55:00Z"}"#,
            #"{"type":"attachment","sessionId":"bbb22222","entrypoint":"claude-desktop","timestamp":"2026-07-22T18:00:00Z"}"#,
            #"{"type":"attachment","sessionId":"bbb22222","entrypoint":"cli","timestamp":"2026-07-22T18:05:00Z"}"#,
        ].joined(separator: "\n") + "\n"
        try lines.write(
            to: root.appendingPathComponent("bbb22222.jsonl"),
            atomically: true,
            encoding: .utf8
        )

        let sessions = ClaudeTranscriptDiscovery(rootURL: root).discoverRecentSessions()

        #expect(sessions.count == 1)
        #expect(sessions.first?.jumpTarget?.terminalApp == "Claude.app")
    }

    @Test
    func longReplyIsKeptWholeWhileSummaryStaysShort() throws {
        let reply = "**Done.**\n\n- first\n- second\n\n" + String(repeating: "word ", count: 100) + "end"
        let record: [String: Any] = [
            "type": "assistant", "sessionId": "ccc33333", "cwd": "/Users/test/project",
            "message": ["role": "assistant", "content": [["type": "text", "text": reply]]],
        ]
        let line = String(decoding: try JSONSerialization.data(withJSONObject: record), as: UTF8.self)
        let (discovery, root) = try makeDiscovery(line: line)
        defer { try? FileManager.default.removeItem(at: root) }

        let session = try #require(discovery.discoverRecentSessions().first)

        #expect(session.claudeMetadata?.lastAssistantMessage == reply)
        #expect(session.summary.count == 140)
        #expect(!session.summary.contains("\n"))
    }

    /// Long transcripts are read from both ends, in chunks smaller than this screenshot.
    @Test(arguments: [true, false])
    func longTranscriptIsReadFromBothEnds(endsWithNewline: Bool) throws {
        func line(_ role: String, _ content: Any, _ extra: [String: Any] = [:]) throws -> String {
            let record: [String: Any] = ["type": role, "sessionId": "ddd44444", "cwd": "/Users/test/project", "message": ["role": role, "content": content, "model": "opus"]]
            return String(decoding: try JSONSerialization.data(withJSONObject: record.merging(extra) { $1 }), as: UTF8.self)
        }
        let screenshot = String(repeating: "x", count: 700_000)
        let lines = try [
            line("user", "First question", ["entrypoint": "claude-desktop"]),
            line("assistant", [["type": "tool_use", "id": "old", "name": "Read", "input": ["file_path": "a"]]]),
            line("user", [["type": "tool_result", "tool_use_id": "old", "content": screenshot]]),
            line("user", "Second question", ["entrypoint": "cli"]),
            line("assistant", [["type": "text", "text": "I will look."]]),
            line("assistant", [["type": "tool_use", "id": "running", "name": "Bash", "input": ["command": "ls"]]]),
            line("assistant", [["type": "tool_use", "id": "finished", "name": "Grep", "input": ["pattern": "b"]]]),
            line("user", [["type": "tool_result", "tool_use_id": "finished", "content": screenshot]]),
        ].joined(separator: "\n\n") + (endsWithNewline ? "\n" : "")
        let (discovery, root) = try makeDiscovery(line: lines)
        defer { try? FileManager.default.removeItem(at: root) }

        let session = try #require(discovery.discoverRecentSessions().first)
        let metadata = try #require(session.claudeMetadata)

        #expect(session.id == "ddd44444")
        #expect(session.jumpTarget?.terminalApp == "Claude.app")
        #expect(metadata.initialUserPrompt == "First question")
        #expect(metadata.lastUserPrompt == "Second question")
        #expect(metadata.lastAssistantMessage == "I will look.")
        #expect(metadata.currentTool == "Bash")
        #expect(metadata.model == "opus")
    }

    @Test
    func claudesOwnNotesAreNotWhatTheUserTyped() throws {
        let messages: [(content: Any, extra: [String: Any])] = [
            ([["type": "text", "text": "<system-reminder>a</system-reminder>"], ["type": "text", "text": "Fix the login page"]], [:]),
            ("<pasted_content id=\"1\">Why is <div>this</div> red?</pasted_content id=\"1\"> <system-reminder>\nb\n</system-reminder>", [:]),
            ("<task-notification id=\"1\">c</task-notification id=\"1\">", [:]),
            ("[Image: original 100x100]", [:]),
            ("Continue where you left off", ["isMeta": true]),
            ("[Request interrupted by user]", [:]),
        ]
        let lines = try messages.map { message in
            var record: [String: Any] = ["sessionId": "notes", "cwd": "/tmp/demo", "message": ["role": "user", "content": message.content]]
            record.merge(message.extra) { $1 }
            return String(decoding: try JSONSerialization.data(withJSONObject: record), as: UTF8.self)
        }
        let (discovery, root) = try makeDiscovery(line: lines.joined(separator: "\n"))
        defer { try? FileManager.default.removeItem(at: root) }

        let metadata = discovery.discoverRecentSessions().first?.claudeMetadata
        #expect(metadata?.initialUserPrompt == "Fix the login page")
        #expect(metadata?.lastUserPrompt == "Why is <div>this</div> red?")
    }

    @Test
    func conversationKeepsItsNameFromClaudesOwnList() throws {
        let message = #"{"type":"user","sessionId":"eee55555","cwd":"/Users/test/project","message":{"role":"user","content":"Fix it"}}"#
        let generated = #"{"type":"ai-title","aiTitle":"Login page on Safari","sessionId":"eee55555"}"#
        let newer = #"{"type":"ai-title","aiTitle":"Login page and errors","sessionId":"eee55555"}"#
        let typed = #"{"type":"custom-title","customTitle":"Safari fix","sessionId":"eee55555"}"#
        for (lines, name) in [
            ([message], nil),
            ([generated, message, newer, message], "Login page and errors"),
            ([typed, message, generated], "Safari fix"),
        ] as [([String], String?)] {
            let (discovery, root) = try makeDiscovery(line: lines.joined(separator: "\n"))
            defer { try? FileManager.default.removeItem(at: root) }
            let session = try #require(discovery.discoverRecentSessions().first)
            #expect(session.claudeMetadata?.conversationName == name)
        }
    }
}
