import Foundation

public final class ClaudeTranscriptDiscovery: @unchecked Sendable {
    private struct Candidate {
        var fileURL: URL
        var modifiedAt: Date
    }

    public static var defaultRootURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/projects", isDirectory: true)
    }

    /// What the user did not type in a prompt: Claude's own notes, in tags like `<system-reminder>`,
    /// and only the tags around a text that was pasted.
    static let untypedText =
        #"(?s)<(?!pasted_content\b)([a-z]+(?:[-_][a-z]+)+)\b[^>]*>.*?</\1\b[^>]*>|</?pasted_content\b[^>]*>"#

    private let rootURL: URL
    private let fileManager: FileManager
    private let maxAge: TimeInterval
    private let maxFiles: Int

    public init(
        rootURL: URL = ClaudeTranscriptDiscovery.defaultRootURL,
        fileManager: FileManager = .default,
        maxAge: TimeInterval = 86_400,
        maxFiles: Int = 40
    ) {
        self.rootURL = rootURL
        self.fileManager = fileManager
        self.maxAge = maxAge
        self.maxFiles = maxFiles
    }

    public func discoverRecentSessions(now: Date = .now) -> [AgentSession] {
        guard fileManager.fileExists(atPath: rootURL.path),
              let enumerator = fileManager.enumerator(
                at: rootURL,
                includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
              ) else {
            return []
        }

        let cutoff = now.addingTimeInterval(-maxAge)
        var candidates: [Candidate] = []

        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension == "jsonl",
                  !fileURL.path.contains("/subagents/") else {
                continue
            }

            let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey])
            guard values?.isRegularFile == true,
                  let modifiedAt = values?.contentModificationDate,
                  modifiedAt >= cutoff else {
                continue
            }

            candidates.append(Candidate(fileURL: fileURL, modifiedAt: modifiedAt))
        }

        let sortedCandidates = candidates
            .sorted { $0.modifiedAt > $1.modifiedAt }
            .prefix(maxFiles)

        return sortedCandidates.compactMap { candidate in
            parseSession(at: candidate.fileURL, fallbackUpdatedAt: candidate.modifiedAt)
        }
    }

    /// The short name that Claude's own list of sessions shows for a conversation.
    /// Claude writes it again every few messages, so only the end of the file is read.
    public static func conversationName(inTranscriptAt path: String) -> String? {
        guard let file = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? file.close() }
        let end = (try? file.seekToEnd()) ?? 0
        try? file.seek(toOffset: end - min(end, 256 * 1_024))
        guard let tail = try? file.readToEnd() else { return nil }

        var generatedName: String?
        for line in tail.split(separator: UInt8(ascii: "\n")).reversed() where line.count < 2_048 {
            guard let record = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            // A name the user typed always wins.
            if let name = record["customTitle"] as? String, !name.isEmpty { return name }
            if generatedName == nil, let name = record["aiTitle"] as? String, !name.isEmpty { generatedName = name }
        }
        return generatedName
    }

    private func parseSession(at fileURL: URL, fallbackUpdatedAt: Date) -> AgentSession? {
        // Only the first and the last messages matter, and a transcript can be hundreds of
        // megabytes because every screenshot is in it. So it is read from both ends.
        guard let file = try? FileHandle(forReadingFrom: fileURL) else {
            return nil
        }
        defer { try? file.close() }

        // Claude Code records how it was launched ("claude-desktop" vs
        // "cli") as a top-level field. The desktop app runs a TTY-less
        // subprocess that process discovery can't see, so latch the
        // entrypoint here to stamp a "Claude.app" jump target below —
        // mirroring the hook path's inferTerminalApp detection. The first
        // non-empty value counts, whatever later records say.
        var entrypoint: String?
        var initialUserPrompt: String?
        // A session can go on for hours without a word from the user, so give up looking for one.
        let maxRecords = 1_000
        var recordCount = 0
        forEachRecord(in: file, fromEnd: false) { record in
            recordCount += 1
            if entrypoint == nil, let value = record["entrypoint"] as? String, !value.isEmpty {
                entrypoint = value
            }
            let message = record["message"] as? [String: Any]
            if initialUserPrompt == nil, message?["role"] as? String == "user" {
                initialUserPrompt = Self.promptText(from: record)
            }
            return entrypoint == nil || (initialUserPrompt == nil && recordCount < maxRecords)
        }

        var sessionID: String?
        var cwd: String?
        var updatedAt: Date?
        var lastUserPrompt: String?
        var lastAssistantMessage: String?
        var model: String?
        var currentTool: String?
        var currentToolInputPreview: String?
        var finishedToolIDs: Set<String> = []
        var hasNewerText = false
        recordCount = 0
        let timestampFormatter = ISO8601DateFormatter()
        forEachRecord(in: file, fromEnd: true) { record in
            recordCount += 1
            if sessionID == nil, let value = record["sessionId"] as? String, !value.isEmpty {
                sessionID = value
            }
            if cwd == nil, let value = record["cwd"] as? String, !value.isEmpty {
                // Some transcripts dump non-ASCII cwd as `\xHH` byte escapes.
                cwd = HexEscapedUTF8.decodeIfNeeded(value)
            }
            if updatedAt == nil, let value = record["timestamp"] as? String {
                updatedAt = timestampFormatter.date(from: value)
            }

            let message = record["message"] as? [String: Any]
            let content = message?["content"]
            switch message?["role"] as? String {
            case "user":
                finishedToolIDs.formUnion(toolResultIDs(from: content) ?? [])
                if content is String || (content as? [[String: Any]])?.contains(where: { $0["type"] as? String == "text" }) == true {
                    hasNewerText = true
                }
                if lastUserPrompt == nil {
                    lastUserPrompt = Self.promptText(from: record)
                }
            case "assistant":
                if lastAssistantMessage == nil {
                    lastAssistantMessage = assistantText(from: content)
                }
                if model == nil, let value = message?["model"] as? String, !value.isEmpty {
                    model = value
                }
                // A tool without a result still runs, unless something was written since.
                if currentTool == nil, !hasNewerText,
                   let tool = toolUses(from: content)?.last(where: { !finishedToolIDs.contains($0.id) }) {
                    currentTool = tool.name
                    currentToolInputPreview = tool.preview
                }
            default:
                if lastAssistantMessage == nil, record["type"] as? String == "summary",
                   let summary = record["summary"] as? String, !summary.isEmpty {
                    lastAssistantMessage = summary
                }
            }
            return cwd == nil || lastAssistantMessage == nil || model == nil
                || (lastUserPrompt == nil && recordCount < maxRecords)
        }

        guard let cwd else {
            return nil
        }

        let workspaceName = WorkspaceNameResolver.workspaceName(for: cwd)
        let id = sessionID ?? fileURL.deletingPathExtension().lastPathComponent
        let metadata = ClaudeSessionMetadata(
            transcriptPath: fileURL.path,
            conversationName: Self.conversationName(inTranscriptAt: fileURL.path),
            initialUserPrompt: initialUserPrompt,
            lastUserPrompt: lastUserPrompt,
            lastAssistantMessage: lastAssistantMessage,
            currentTool: currentTool,
            currentToolInputPreview: currentToolInputPreview,
            model: model
        )
        let summary = lastAssistantMessage.flatMap(Self.normalizedText)
            ?? lastUserPrompt
            ?? "Recovered Claude session in \(workspaceName)."

        return AgentSession(
            id: id,
            title: "Claude · \(workspaceName)",
            tool: .claudeCode,
            origin: .live,
            attachmentState: .stale,
            phase: .completed,
            summary: summary,
            updatedAt: updatedAt ?? fallbackUpdatedAt,
            jumpTarget: JumpTarget(
                terminalApp: entrypoint == "claude-desktop" ? "Claude.app" : "Unknown",
                workspaceName: workspaceName,
                paneTitle: "Claude \(id.prefix(8))",
                workingDirectory: cwd
            ),
            claudeMetadata: metadata.isEmpty ? nil : metadata
        )
    }

    /// Calls `body` with one record (a line of JSON) after the other, starting at either
    /// end of the file, until it returns false. Reads in chunks to keep memory small.
    private func forEachRecord(in file: FileHandle, fromEnd: Bool, _ body: ([String: Any]) -> Bool) {
        let chunkSize: UInt64 = 256 * 1_024
        let newline = UInt8(ascii: "\n")
        var position = fromEnd ? (try? file.seekToEnd()) ?? 0 : 0
        var cutLine = Data() // The part of a line that was in the chunk before.
        var isReading = true

        while isReading {
            autoreleasepool {
                let size = fromEnd ? min(chunkSize, position) : chunkSize
                if fromEnd { position -= size }
                try? file.seek(toOffset: position)
                let chunk = (size > 0 ? try? file.read(upToCount: Int(size)) : nil) ?? Data()
                if !fromEnd { position += UInt64(chunk.count) }

                var lines: [Data] = []
                if chunk.isEmpty {
                    lines = [cutLine]
                    isReading = false
                } else {
                    var start = 0
                    let newlines = chunk.withUnsafeBytes { bytes in bytes.indices.filter { bytes[$0] == newline } }
                    for end in newlines + [chunk.count] {
                        lines.append(chunk[start..<end])
                        start = end + 1
                    }
                    if fromEnd { lines.reverse() }
                    // Joined in new memory: on macOS 26, growing a slice of a chunk with `+` can crash.
                    var whole = Data(capacity: lines[0].count + cutLine.count)
                    for part in fromEnd ? [lines[0], cutLine] : [cutLine, lines[0]] { whole.append(part) }
                    lines[0] = whole
                    cutLine = lines.removeLast()
                }

                for line in lines where !line.isEmpty {
                    guard let record = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
                    guard body(record) else {
                        isReading = false
                        return
                    }
                }
            }
        }
    }

    /// What the user typed in a record, or nil for everything else.
    static func promptText(from record: [String: Any]) -> String? {
        guard record["isMeta"] as? Bool != true, record["isCompactSummary"] as? Bool != true else { return nil }
        let content = (record["message"] as? [String: Any])?["content"]
        let blocks = content as? [[String: Any]] ?? [["type": "text", "text": content as? String ?? ""]]
        for block in blocks where block["type"] as? String == "text" {
            let typed = (block["text"] as? String ?? "")
                .replacingOccurrences(of: Self.untypedText, with: "", options: .regularExpression)
            if let text = normalizedText(typed), !text.hasPrefix("[Request interrupted"), !text.hasPrefix("[Image: ") {
                return text
            }
        }
        return nil
    }

    private func assistantText(from content: Any?) -> String? {
        guard let blocks = content as? [[String: Any]] else {
            return nil
        }

        for block in blocks {
            if block["type"] as? String == "text",
               let text = block["text"] as? String {
                // Keep the whole reply with its line breaks: the session list can show it in full.
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }

        return nil
    }

    private func toolResultIDs(from content: Any?) -> [String]? {
        guard let blocks = content as? [[String: Any]] else {
            return nil
        }

        let ids = blocks.compactMap { block -> String? in
            guard block["type"] as? String == "tool_result" else {
                return nil
            }

            return block["tool_use_id"] as? String
        }

        return ids.isEmpty ? nil : ids
    }

    private func toolUses(from content: Any?) -> [(id: String, name: String, preview: String?)]? {
        guard let blocks = content as? [[String: Any]] else {
            return nil
        }

        let uses = blocks.compactMap { block -> (id: String, name: String, preview: String?)? in
            guard block["type"] as? String == "tool_use",
                  let name = block["name"] as? String,
                  let id = block["id"] as? String else {
                return nil
            }

            let inputPreview: String?
            if let input = block["input"] {
                inputPreview = previewText(for: input)
            } else {
                inputPreview = nil
            }

            return (id: id, name: name, preview: inputPreview)
        }

        return uses.isEmpty ? nil : uses
    }

    private func previewText(for value: Any) -> String? {
        if let text = value as? String {
            return Self.normalizedText(text)
        }

        guard JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }

        return Self.normalizedText(text)
    }

    private static func normalizedText(_ value: String) -> String? {
        let collapsed = value
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")

        guard !collapsed.isEmpty else {
            return nil
        }

        guard collapsed.count > 140 else {
            return collapsed
        }

        let endIndex = collapsed.index(collapsed.startIndex, offsetBy: 139)
        return "\(collapsed[..<endIndex])…"
    }
}
