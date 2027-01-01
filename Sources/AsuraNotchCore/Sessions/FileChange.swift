import Foundation

/// One line of the change an agent asks permission for.
public struct DiffLine: Equatable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case context, added, removed
        /// Unchanged lines left out between two changes.
        case gap
    }

    public var kind: Kind
    public var text: String

    public init(_ kind: Kind, _ text: String = "") {
        self.kind = kind
        self.text = text
    }
}

/// What an Edit, MultiEdit, Write or NotebookEdit would do to a file.
public struct FileChange: Equatable, Codable, Sendable {
    public static let maximumLines = 400
    private static let contextLines = 3
    private static let maximumComparedLines = 3_000

    public var path: String
    public var lines: [DiffLine] = []
    public var addedCount = 0
    public var removedCount = 0
    /// Lines that did not fit. The card must say so, because the user decides from it.
    public var hiddenCount = 0
    /// A Write over a file whose old text is not known.
    public var replacesUnknownFile = false

    /// - Parameter previousContent: The file's text before a Write; nil when there is no such file.
    public init?(toolName: String?, input: ClaudeHookJSONValue?, previousContent: String?, fileExists: Bool) {
        guard case let .object(fields) = input,
              case let .string(path)? = fields["file_path"] ?? fields["notebook_path"] else { return nil }
        self.path = path

        var edits: [(old: String, new: String)] = []
        switch toolName {
        case "Edit", "MultiEdit":
            var items = [fields]
            if case let .array(list)? = fields["edits"] {
                items = list.compactMap { if case let .object(item) = $0 { item } else { nil } }
            }
            for item in items {
                guard case let .string(old)? = item["old_string"], case let .string(new)? = item["new_string"] else { return nil }
                edits.append((old, new))
            }
        case "Write":
            guard case let .string(content)? = fields["content"] else { return nil }
            edits = [(previousContent ?? "", content)]
            replacesUnknownFile = fileExists && previousContent == nil
        case "NotebookEdit":
            guard case let .string(source)? = fields["new_source"] else { return nil }
            edits = [("", source)]
        default:
            return nil
        }

        for (index, edit) in edits.enumerated() {
            if index > 0 { lines.append(DiffLine(.gap)) }
            lines += Self.compare(edit.old, edit.new)
        }
        guard !lines.isEmpty else { return nil }
        addedCount = lines.count { $0.kind == .added }
        removedCount = lines.count { $0.kind == .removed }
        hiddenCount = max(0, lines.count - Self.maximumLines)
        lines = Array(lines.prefix(Self.maximumLines))
    }

    static func compare(_ old: String, _ new: String) -> [DiffLine] {
        // A trailing newline ends the last line; it is not an empty line of its own.
        let before = old.isEmpty ? [] : (old.hasSuffix("\n") ? String(old.dropLast()) : old).components(separatedBy: "\n")
        let after = new.isEmpty ? [] : (new.hasSuffix("\n") ? String(new.dropLast()) : new).components(separatedBy: "\n")

        var removed = IndexSet(), added = IndexSet()
        if before.count + after.count <= maximumComparedLines {
            for change in after.difference(from: before) {
                switch change {
                case let .remove(offset, _, _): removed.insert(offset)
                case let .insert(offset, _, _): added.insert(offset)
                }
            }
        } else {
            removed = IndexSet(before.indices)
            added = IndexSet(after.indices)
        }

        var all: [DiffLine] = []
        var oldIndex = 0, newIndex = 0
        while oldIndex < before.count || newIndex < after.count {
            if removed.contains(oldIndex) {
                all.append(DiffLine(.removed, before[oldIndex]))
                oldIndex += 1
            } else if added.contains(newIndex) {
                all.append(DiffLine(.added, after[newIndex]))
                newIndex += 1
            } else {
                all.append(DiffLine(.context, before[oldIndex]))
                oldIndex += 1
                newIndex += 1
            }
        }

        // Keep only the unchanged lines next to a change.
        var kept = IndexSet()
        for (index, line) in all.enumerated() where line.kind != .context {
            kept.insert(integersIn: max(0, index - contextLines)...min(all.count - 1, index + contextLines))
        }
        var result: [DiffLine] = []
        var last = -1
        for index in kept {
            if index > last + 1, last >= 0 { result.append(DiffLine(.gap)) }
            result.append(all[index])
            last = index
        }
        return result
    }
}
