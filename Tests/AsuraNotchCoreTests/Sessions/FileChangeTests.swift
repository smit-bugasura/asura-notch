import Foundation
import Testing
@testable import AsuraNotchCore

struct FileChangeTests {
    @Test func editShowsOnlyTheChangedLinesWithContext() throws {
        let old = (1...20).map { "line \($0)" }.joined(separator: "\n")
        let new = old.replacingOccurrences(of: "line 10\n", with: "line ten\nline ten and a half\n")
        let change = try #require(FileChange(
            toolName: "Edit",
            input: .object(["file_path": .string("/tmp/a.swift"), "old_string": .string(old), "new_string": .string(new)]),
            previousContent: nil, fileExists: true
        ))
        #expect(change.addedCount == 2)
        #expect(change.removedCount == 1)
        #expect(change.lines.count == 9)
        #expect(change.lines.first == DiffLine(.context, "line 7"))
        #expect(!change.replacesUnknownFile)
    }

    @Test func multiEditSeparatesItsParts() throws {
        let edits: [ClaudeHookJSONValue] = [("a", "b"), ("c", "d")].map {
            .object(["old_string": .string($0.0), "new_string": .string($0.1)])
        }
        let change = try #require(FileChange(
            toolName: "MultiEdit", input: .object(["file_path": .string("/tmp/a"), "edits": .array(edits)]),
            previousContent: nil, fileExists: true
        ))
        #expect(change.lines.map(\.kind) == [.removed, .added, .gap, .removed, .added])
    }

    @Test func writeSaysWhatItCannotShow() throws {
        let input = ClaudeHookJSONValue.object([
            "file_path": .string("/tmp/a"), "content": .string((1...500).map(String.init).joined(separator: "\n") + "\n"),
        ])
        let unknown = try #require(FileChange(toolName: "Write", input: input, previousContent: nil, fileExists: true))
        #expect(unknown.replacesUnknownFile)
        #expect(unknown.addedCount == 500)
        #expect(unknown.hiddenCount == 100)

        let known = try #require(FileChange(toolName: "Write", input: input, previousContent: "1\n2\nold\n", fileExists: true))
        #expect(!known.replacesUnknownFile)
        #expect(known.removedCount == 1)
        #expect(FileChange(toolName: "Bash", input: input, previousContent: nil, fileExists: false) == nil)
    }
}
