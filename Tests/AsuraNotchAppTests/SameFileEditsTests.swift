import AsuraNotchCore
import Foundation
import Testing
@testable import AsuraNotchApp

struct SameFileEditsTests {
    @Test func warnsOnceWhileBothSessionsWork() {
        var edits = SameFileEdits()
        #expect(edits.edited("/app/Login.swift", by: "a") == nil)
        #expect(edits.edited("/app/Login.swift", by: "a") == nil)
        #expect(edits.edited("/app/Other.swift", by: "b") == nil)
        // The same name in another worktree is another file.
        #expect(edits.edited("/app-worktree/Login.swift", by: "b") == nil)

        #expect(edits.edited("/app/Login.swift", by: "b")?.otherSessionID == "a")
        #expect(edits.clashes["a"]?.otherSessionID == "b")
        #expect(edits.edited("/app/Login.swift", by: "b") == nil)
        #expect(edits.edited("/app/Login.swift", by: "a") == nil)

        edits.keep(["b"])
        #expect(edits.clashes.isEmpty)
        #expect(edits.edited("/app/Login.swift", by: "b") == nil)
    }

    @Test func readsThePathFromAnEditOnly() throws {
        func file(_ tool: String, _ path: String) throws -> String? {
            let json = #"{"hook_event_name":"PreToolUse","session_id":"s","cwd":"/app","tool_name":"\#(tool)","tool_input":{"file_path":"\#(path)"}}"#
            return try JSONDecoder().decode(ClaudeHookPayload.self, from: Data(json.utf8)).defaultClaudeMetadata.editedFile
        }
        #expect(try file("Edit", "/app/a/../Login.swift") == "/app/Login.swift")
        #expect(try file("Write", "src/Login.swift") == "/app/src/Login.swift")
        #expect(try file("Read", "/app/Login.swift") == nil)
    }
}
