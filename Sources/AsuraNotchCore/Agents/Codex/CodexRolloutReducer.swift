import Foundation

public struct CodexRolloutSnapshot: Equatable, Sendable {
    public var summary: String?
    public var phase: SessionPhase
    public var updatedAt: Date?
    public var initialUserPrompt: String?
    public var lastUserPrompt: String?
    public var lastAssistantMessage: String?
    public var currentTool: String?
    public var currentCommandPreview: String?
    public var isCompleted: Bool
    public var isInterrupted: Bool

    public init(
        summary: String? = nil,
        phase: SessionPhase = .running,
        updatedAt: Date? = nil,
        initialUserPrompt: String? = nil,
        lastUserPrompt: String? = nil,
        lastAssistantMessage: String? = nil,
        currentTool: String? = nil,
        currentCommandPreview: String? = nil,
        isCompleted: Bool = false,
        isInterrupted: Bool = false
    ) {
        self.summary = summary
        self.phase = phase
        self.updatedAt = updatedAt
        self.initialUserPrompt = initialUserPrompt
        self.lastUserPrompt = lastUserPrompt
        self.lastAssistantMessage = lastAssistantMessage
        self.currentTool = currentTool
        self.currentCommandPreview = currentCommandPreview
        self.isCompleted = isCompleted
        self.isInterrupted = isInterrupted
    }
}

public enum CodexRolloutReducer {
    public static func snapshot(for lines: [String]) -> CodexRolloutSnapshot {
        var snapshot = CodexRolloutSnapshot()
        lines.forEach { apply(line: $0, to: &snapshot) }
        return snapshot
    }

    public static func apply(line: String, to snapshot: inout CodexRolloutSnapshot) {
        guard let object = jsonObject(for: line) else {
            return
        }

        let timestamp = parseTimestamp(object["timestamp"] as? String)
        let payload = object["payload"] as? [String: Any] ?? [:]

        switch object["type"] as? String {
        case "event_msg":
            applyEventMessage(payload, timestamp: timestamp, to: &snapshot)
        case "response_item":
            applyResponseItem(payload, timestamp: timestamp, to: &snapshot)
        default:
            break
        }
    }

    public static func events(
        from oldSnapshot: CodexRolloutSnapshot?,
        to newSnapshot: CodexRolloutSnapshot,
        sessionID: String,
        transcriptPath: String
    ) -> [AgentEvent] {
        var events: [AgentEvent] = []
        let timestamp = newSnapshot.updatedAt ?? .now
        let oldMetadata = oldSnapshot.map {
            CodexSessionMetadata(
                transcriptPath: transcriptPath,
                initialUserPrompt: $0.initialUserPrompt,
                lastUserPrompt: $0.lastUserPrompt,
                lastAssistantMessage: $0.lastAssistantMessage,
                currentTool: $0.currentTool,
                currentCommandPreview: $0.currentCommandPreview
            )
        }
        let newMetadata = CodexSessionMetadata(
            transcriptPath: transcriptPath,
            initialUserPrompt: newSnapshot.initialUserPrompt,
            lastUserPrompt: newSnapshot.lastUserPrompt,
            lastAssistantMessage: newSnapshot.lastAssistantMessage,
            currentTool: newSnapshot.currentTool,
            currentCommandPreview: newSnapshot.currentCommandPreview
        )

        if oldMetadata != newMetadata {
            events.append(
                .sessionMetadataUpdated(
                    SessionMetadataUpdated(
                        sessionID: sessionID,
                        codexMetadata: newMetadata,
                        timestamp: timestamp
                    )
                )
            )
        }

        let oldSummary = oldSnapshot?.summary
        let oldPhase = oldSnapshot?.phase
        let oldCompleted = oldSnapshot?.isCompleted ?? false
        let oldInterrupted = oldSnapshot?.isInterrupted ?? false
        let newSummary = newSnapshot.summary ?? oldSummary ?? "Codex updated the current turn."

        if newSnapshot.isCompleted {
            if !oldCompleted || oldSummary != newSummary || oldInterrupted != newSnapshot.isInterrupted {
                events.append(
                    .sessionCompleted(
                        SessionCompleted(
                            sessionID: sessionID,
                            summary: newSummary,
                            timestamp: timestamp,
                            isInterrupt: newSnapshot.isInterrupted
                        )
                    )
                )
            }
        } else if oldSummary != newSummary || oldPhase != newSnapshot.phase {
            events.append(
                .activityUpdated(
                    SessionActivityUpdated(
                        sessionID: sessionID,
                        summary: newSummary,
                        phase: newSnapshot.phase,
                        timestamp: timestamp
                    )
                )
            )
        }

        return events
    }

    private static func applyEventMessage(
        _ payload: [String: Any],
        timestamp: Date?,
        to snapshot: inout CodexRolloutSnapshot
    ) {
        switch payload["type"] as? String {
        case "task_started", "turn_started":
            snapshot.phase = .running
            snapshot.isCompleted = false
            snapshot.isInterrupted = false
            snapshot.summary = snapshot.summary ?? "Codex started a new turn."
        case "user_message":
            guard let message = userPromptText(from: payload["message"] as? String), !message.isEmpty else {
                break
            }

            applyUserMessage(message, timestamp: timestamp, to: &snapshot)
            return
        case "agent_message":
            guard let message = clipped(payload["message"] as? String), !message.isEmpty else {
                break
            }

            applyAssistantMessage(message, timestamp: timestamp, to: &snapshot)
            return
        case "task_complete", "turn_complete":
            snapshot.currentTool = nil
            snapshot.currentCommandPreview = nil
            snapshot.phase = .completed
            snapshot.isCompleted = true
            snapshot.isInterrupted = false

            if let message = payload["last_agent_message"] as? String, !message.isEmpty {
                snapshot.lastAssistantMessage = message
                snapshot.summary = message
            } else {
                snapshot.summary = snapshot.summary ?? "Codex completed the turn."
            }
        case "turn_aborted":
            snapshot.currentTool = nil
            snapshot.currentCommandPreview = nil
            snapshot.phase = .completed
            snapshot.isCompleted = true
            snapshot.isInterrupted = true
            snapshot.summary = "Codex turn was interrupted."
        case "agent_reasoning", "agent_reasoning_raw_content", "agent_reasoning_section_break":
            applyThinking(to: &snapshot)
        case "exec_command_begin":
            applyToolActivity(
                "exec_command",
                preview: commandPreview(fromCommandValue: payload["command"]),
                to: &snapshot
            )
        case "terminal_interaction":
            applyToolActivity(
                "write_stdin",
                preview: clipped(payload["stdin"] as? String),
                to: &snapshot
            )
        case "exec_command_end":
            applyThinking(to: &snapshot)
        case "patch_apply_begin", "patch_apply_updated":
            applyToolActivity(
                "apply_patch",
                preview: changesPreview(from: payload),
                to: &snapshot
            )
        case "patch_apply_end":
            applyThinking(to: &snapshot)
        case "mcp_tool_call_begin":
            if let toolName = mcpToolName(from: payload) {
                applyToolActivity(
                    toolName,
                    preview: mcpToolPreview(from: payload),
                    to: &snapshot
                )
            }
        case "mcp_tool_call_end", "dynamic_tool_call_response":
            applyThinking(to: &snapshot)
        case "dynamic_tool_call_request":
            if let toolName = clipped(payload["tool"] as? String) {
                applyToolActivity(
                    toolName,
                    preview: jsonPreview(from: payload["arguments"]),
                    to: &snapshot
                )
            }
        case "web_search_begin":
            applyToolActivity("web_search", preview: nil, to: &snapshot)
        case "web_search_end":
            applyToolActivity(
                "web_search",
                preview: webSearchPreview(from: payload),
                to: &snapshot
            )
        case "image_generation_begin":
            applyToolActivity("image_generation", preview: nil, to: &snapshot)
        case "image_generation_end":
            applyToolActivity(
                "image_generation",
                preview: clipped(payload["revised_prompt"] as? String),
                to: &snapshot
            )
        case "view_image_tool_call":
            applyToolActivity(
                "view_image",
                preview: clipped(payload["path"] as? String),
                to: &snapshot
            )
        case "plan_update":
            applyToolActivity("update_plan", preview: nil, to: &snapshot)
        case "request_user_input", "elicitation_request":
            applyQuestionRequest(
                summary: clipped(payload["prompt"] as? String)
                    ?? clipped(payload["message"] as? String),
                to: &snapshot
            )
        case "exec_approval_request", "apply_patch_approval_request", "request_permissions":
            applyApprovalRequest(
                summary: clipped(payload["reason"] as? String)
                    ?? clipped(payload["message"] as? String),
                to: &snapshot
            )
        case "context_compacted":
            applyThinking(to: &snapshot)
        case "token_count":
            applyRateLimitSignal(payload, to: &snapshot)
        default:
            break
        }

        if let timestamp {
            snapshot.updatedAt = timestamp
        }
    }

    private static func applyRateLimitSignal(
        _ payload: [String: Any],
        to snapshot: inout CodexRolloutSnapshot
    ) {
        guard !snapshot.isCompleted else {
            return
        }

        let rateLimits = (payload["info"] as? [String: Any])?["rate_limits"] as? [String: Any]
            ?? payload["rate_limits"] as? [String: Any]
        guard let rateLimits else {
            return
        }

        if let reachedType = rateLimits["rate_limit_reached_type"] as? String,
           !reachedType.isEmpty {
            markRateLimitReached(on: &snapshot)
            return
        }

        guard let primary = rateLimits["primary"] as? [String: Any],
              let usedPercent = number(from: primary["used_percent"]),
              usedPercent >= 100,
              turnAwaitingAgentResponse(snapshot) else {
            return
        }

        markRateLimitReached(on: &snapshot)
    }

    private static func turnAwaitingAgentResponse(_ snapshot: CodexRolloutSnapshot) -> Bool {
        guard let summary = snapshot.summary?.trimmingCharacters(in: .whitespacesAndNewlines),
              !summary.isEmpty else {
            return true
        }

        if summary.hasPrefix("Prompt:") {
            return true
        }

        return summary == "Thinking."
            || summary == "Codex started a new turn."
    }

    private static func markRateLimitReached(on snapshot: inout CodexRolloutSnapshot) {
        snapshot.currentTool = nil
        snapshot.currentCommandPreview = nil
        snapshot.phase = .completed
        snapshot.isCompleted = true
        snapshot.isInterrupted = false
        snapshot.summary = "Rate limit reached."
    }

    private static func number(from value: Any?) -> Double? {
        switch value {
        case let number as Double:
            number
        case let number as Int:
            Double(number)
        case let number as NSNumber:
            number.doubleValue
        default:
            nil
        }
    }

    private static func applyResponseItem(
        _ payload: [String: Any],
        timestamp: Date?,
        to snapshot: inout CodexRolloutSnapshot
    ) {
        switch payload["type"] as? String {
        case "message":
            guard let role = payload["role"] as? String else {
                return
            }

            switch role {
            case "user":
                guard let message = responseMessageText(from: payload, textType: "input_text", skipsInjectedBlocks: true) else {
                    return
                }

                applyUserMessage(message, timestamp: timestamp, to: &snapshot)
            case "assistant":
                guard let message = responseMessageText(from: payload, textType: "output_text", skipsInjectedBlocks: false) else {
                    return
                }

                applyAssistantMessage(message, timestamp: timestamp, to: &snapshot)
            default:
                return
            }

            return
        case "reasoning":
            applyThinking(to: &snapshot)
        case "function_call", "custom_tool_call":
            guard let toolName = payload["name"] as? String, !toolName.isEmpty else {
                return
            }

            applyToolActivity(
                toolName,
                preview: commandPreview(for: toolName, payload: payload),
                to: &snapshot
            )
        case "local_shell_call":
            applyToolActivity(
                "exec_command",
                preview: localShellCommandPreview(from: payload),
                to: &snapshot
            )
        case "tool_search_call":
            applyToolActivity(
                "tool_search",
                preview: toolSearchPreview(from: payload),
                to: &snapshot
            )
        case "web_search_call":
            applyToolActivity(
                "web_search",
                preview: webSearchPreview(from: payload),
                to: &snapshot
            )
        case "image_generation_call":
            applyToolActivity(
                "image_generation",
                preview: clipped(payload["revised_prompt"] as? String),
                to: &snapshot
            )
        case "compaction", "compaction_summary", "context_compaction":
            applyToolActivity("context_compaction", preview: nil, to: &snapshot)
        case "function_call_output", "custom_tool_call_output", "tool_search_output":
            applyThinking(to: &snapshot)
        default:
            return
        }

        if let timestamp {
            snapshot.updatedAt = timestamp
        }
    }

    private static func applyToolActivity(
        _ toolName: String,
        preview: String?,
        to snapshot: inout CodexRolloutSnapshot
    ) {
        // After task_complete, trailing tool lifecycle records can still be
        // flushed into the JSONL. They may refresh updatedAt, but must not
        // reopen the completed turn or replace the final assistant summary.
        guard !snapshot.isCompleted else {
            return
        }

        snapshot.currentTool = toolName
        snapshot.currentCommandPreview = preview
        snapshot.phase = .running
        snapshot.isCompleted = false
        snapshot.isInterrupted = false
        snapshot.summary = "Running \(displayName(for: toolName))."
    }

    private static func applyThinking(to snapshot: inout CodexRolloutSnapshot) {
        guard !snapshot.isCompleted else {
            return
        }

        snapshot.currentTool = nil
        snapshot.currentCommandPreview = nil
        snapshot.phase = .running
        snapshot.isCompleted = false
        snapshot.isInterrupted = false
        snapshot.summary = "Thinking."
    }

    private static func applyApprovalRequest(summary: String?, to snapshot: inout CodexRolloutSnapshot) {
        guard !snapshot.isCompleted else {
            return
        }

        snapshot.currentTool = nil
        snapshot.currentCommandPreview = nil
        snapshot.phase = .waitingForApproval
        snapshot.isCompleted = false
        snapshot.isInterrupted = false
        snapshot.summary = summary ?? "Approval needed."
    }

    private static func applyQuestionRequest(summary: String?, to snapshot: inout CodexRolloutSnapshot) {
        guard !snapshot.isCompleted else {
            return
        }

        snapshot.currentTool = nil
        snapshot.currentCommandPreview = nil
        snapshot.phase = .waitingForAnswer
        snapshot.isCompleted = false
        snapshot.isInterrupted = false
        snapshot.summary = summary ?? "Answer needed."
    }

    private static func applyUserMessage(
        _ message: String,
        timestamp: Date?,
        to snapshot: inout CodexRolloutSnapshot
    ) {
        snapshot.initialUserPrompt = snapshot.initialUserPrompt ?? message
        snapshot.lastUserPrompt = message
        snapshot.currentTool = nil
        snapshot.currentCommandPreview = nil
        snapshot.phase = .running
        snapshot.isCompleted = false
        snapshot.isInterrupted = false
        snapshot.summary = "Prompt: \(message)"

        if let timestamp {
            snapshot.updatedAt = timestamp
        }
    }

    private static func applyAssistantMessage(
        _ message: String,
        timestamp: Date?,
        to snapshot: inout CodexRolloutSnapshot
    ) {
        snapshot.lastAssistantMessage = message
        snapshot.summary = message

        if !snapshot.isCompleted, isTerminalFailureMessage(message) {
            snapshot.currentTool = nil
            snapshot.currentCommandPreview = nil
            snapshot.phase = .completed
            snapshot.isCompleted = true
            snapshot.isInterrupted = false
        } else if !snapshot.isCompleted {
            // After task_complete, the JSONL may still contain trailing
            // response_item entries (the final assistant message). These should
            // update content but NOT reset the completion state — only a new
            // user prompt (applyUserMessage) starts a fresh turn.
            snapshot.currentTool = nil
            snapshot.currentCommandPreview = nil
            snapshot.phase = .running
            snapshot.isInterrupted = false
        }

        if let timestamp {
            snapshot.updatedAt = timestamp
        }
    }

    /// Detects assistant messages that terminate the current turn without a
    /// trailing `turn_complete`, such as Codex quota-limit errors.
    static func isTerminalFailureMessage(_ message: String) -> Bool {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return false
        }

        // Only how the error itself starts: a normal reply may also be about limits.
        let normalized = trimmed.lowercased().replacingOccurrences(of: "’", with: "'")
        let errorStarts = [
            "你已达到使用上限",
            "you've hit your usage limit",
            "you have hit your usage limit",
            "you've reached your usage limit",
            "you have reached your usage limit",
            "you've reached your rate limit",
            "you have reached your rate limit",
            "usage limit reached",
            "usage limit exceeded",
            "rate limit reached",
            "rate limit exceeded",
            "quota exceeded",
        ]
        return errorStarts.contains { normalized.hasPrefix($0) }
    }

    private static func displayName(for toolName: String) -> String {
        switch toolName {
        case "exec_command":
            "command"
        case "apply_patch":
            "patch"
        case "write_stdin":
            "input"
        case "web_search":
            "web search"
        case "tool_search":
            "tool search"
        case "image_generation":
            "image generation"
        case "context_compaction":
            "context compaction"
        case "view_image":
            "image"
        case "update_plan":
            "plan"
        case "request_user_input":
            "question"
        default:
            readableToolName(toolName)
        }
    }

    private static func commandPreview(for toolName: String, payload: [String: Any]) -> String? {
        guard let object = decodedArguments(from: payload) else {
            return nil
        }

        switch toolName {
        case "exec_command":
            return clipped(object["cmd"] as? String)
        case "write_stdin":
            return clipped(object["chars"] as? String)
        case "view_image":
            return clipped(object["path"] as? String)
        default:
            return nil
        }
    }

    private static func decodedArguments(from payload: [String: Any]) -> [String: Any]? {
        if let object = payload["arguments"] as? [String: Any] {
            return object
        }

        guard let arguments = payload["arguments"] as? String,
              let data = arguments.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        return object
    }

    private static func localShellCommandPreview(from payload: [String: Any]) -> String? {
        if let action = payload["action"] as? [String: Any] {
            return commandPreview(fromCommandValue: action["command"])
        }

        return commandPreview(fromCommandValue: payload["command"])
    }

    private static func commandPreview(fromCommandValue value: Any?) -> String? {
        if let command = value as? String {
            return clipped(command)
        }

        if let command = value as? [String] {
            if command.count >= 3, command[1] == "-lc" {
                return clipped(command[2])
            }
            return clipped(command.joined(separator: " "))
        }

        if let command = value as? [Any] {
            let pieces = command.compactMap { $0 as? String }
            guard !pieces.isEmpty else {
                return nil
            }
            if pieces.count >= 3, pieces[1] == "-lc" {
                return clipped(pieces[2])
            }
            return clipped(pieces.joined(separator: " "))
        }

        return nil
    }

    private static func toolSearchPreview(from payload: [String: Any]) -> String? {
        clipped(payload["execution"] as? String)
            ?? jsonPreview(from: payload["arguments"])
    }

    private static func mcpToolName(from payload: [String: Any]) -> String? {
        guard let invocation = payload["invocation"] as? [String: Any] else {
            return nil
        }

        return clipped(invocation["tool"] as? String)
    }

    private static func mcpToolPreview(from payload: [String: Any]) -> String? {
        guard let invocation = payload["invocation"] as? [String: Any] else {
            return nil
        }

        return jsonPreview(from: invocation["arguments"])
    }

    private static func webSearchPreview(from payload: [String: Any]) -> String? {
        if let action = payload["action"] as? [String: Any],
           let detail = webSearchActionDetail(from: action) {
            return detail
        }

        return clipped(payload["query"] as? String)
    }

    private static func webSearchActionDetail(from action: [String: Any]) -> String? {
        switch action["type"] as? String {
        case "search":
            if let query = clipped(action["query"] as? String) {
                return query
            }

            guard let queries = action["queries"] as? [String],
                  let firstQuery = clipped(queries.first) else {
                return nil
            }

            return queries.count > 1 ? "\(firstQuery) ..." : firstQuery
        case "open_page", "openPage":
            return clipped(action["url"] as? String)
        case "find_in_page", "findInPage":
            let pattern = clipped(action["pattern"] as? String)
            let url = clipped(action["url"] as? String)

            switch (pattern, url) {
            case let (pattern?, url?):
                return "'\(pattern)' in \(url)"
            case let (pattern?, nil):
                return pattern
            case let (nil, url?):
                return url
            case (nil, nil):
                return nil
            }
        default:
            return nil
        }
    }

    private static func changesPreview(from payload: [String: Any]) -> String? {
        guard let changes = payload["changes"] as? [String: Any],
              !changes.isEmpty else {
            return nil
        }

        let visibleNames = changes.keys.sorted().prefix(3).map { path in
            let lastPathComponent = URL(fileURLWithPath: path).lastPathComponent
            return lastPathComponent.isEmpty ? path : lastPathComponent
        }
        let suffix = changes.count > visibleNames.count ? " ..." : ""
        return clipped("\(visibleNames.joined(separator: ", "))\(suffix)")
    }

    private static func jsonPreview(from value: Any?) -> String? {
        guard let value else {
            return nil
        }

        if let string = value as? String {
            return clipped(string)
        }

        if let number = value as? NSNumber {
            return clipped(number.stringValue)
        }

        guard JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
              let string = String(data: data, encoding: .utf8) else {
            return nil
        }

        return clipped(string)
    }

    private static func readableToolName(_ toolName: String) -> String {
        let trimmed = toolName.trimmingCharacters(in: .whitespacesAndNewlines)
        let withoutPrivatePrefix = String(trimmed.drop(while: { $0 == "_" }))
        let readable = withoutPrivatePrefix.replacingOccurrences(of: "_", with: " ")
        return readable.isEmpty ? toolName : readable
    }

    private static func responseMessageText(
        from payload: [String: Any],
        textType: String,
        skipsInjectedBlocks: Bool
    ) -> String? {
        guard let content = payload["content"] as? [[String: Any]] else {
            return nil
        }

        let segments = content.compactMap { item -> String? in
            guard item["type"] as? String == textType,
                  let text = item["text"] as? String else {
                return nil
            }

            if skipsInjectedBlocks {
                return userVisiblePromptSegment(from: text)
            }

            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        guard !segments.isEmpty else {
            return nil
        }

        return clipped(segments.joined(separator: " "))
    }

    private static func userPromptText(from text: String?) -> String? {
        guard let text,
              let segment = userVisiblePromptSegment(from: text) else {
            return nil
        }

        return clipped(segment)
    }

    package static func userVisiblePromptSegment(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }

        let requestRange = ["## My request for Codex:", "## My request:"]
            .compactMap { trimmed.range(of: $0, options: .backwards) }
            .max { $0.lowerBound < $1.lowerBound }
        if let markerRange = requestRange {
            let request = trimmed[markerRange.upperBound...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return request.isEmpty ? nil : request
        }

        // Desktop context messages are transport metadata. If a context block
        // and a real prompt share one text item, retain the prompt after it.
        if trimmed.hasPrefix("<external_codex_apps_") || trimmed.hasPrefix("<in-app-browser-context"),
           let openingEnd = trimmed.firstIndex(of: ">") {
            let tag = trimmed[trimmed.index(after: trimmed.startIndex)..<openingEnd]
                .split(whereSeparator: { $0.isWhitespace }).first ?? ""
            if let end = trimmed.range(of: "</\(tag)>") {
                return userVisiblePromptSegment(from: String(trimmed[end.upperBound...]))
            }
        }

        let replyTag = "send_user_message_question_reply"
        if trimmed.hasPrefix("<\(replyTag)>"),
           let end = trimmed.range(of: "</\(replyTag)>") {
            let start = trimmed.index(trimmed.startIndex, offsetBy: replyTag.count + 2)
            let body = String(trimmed[start..<end.lowerBound])
            if let replies = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [[String: Any]] {
                let answers = replies.compactMap { $0["answer"] as? String }
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                return answers.isEmpty ? nil : answers.joined(separator: "; ")
            }
        }

        return isInjectedPromptBlock(trimmed) ? nil : trimmed
    }

    package static func isInjectedPromptBlock(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("<recommended_plugins>")
            || trimmed.hasPrefix("<external_codex_apps_")
            || trimmed.hasPrefix("<in-app-browser-context")
            || trimmed.hasPrefix("<send_user_message_question_reply>")
            || trimmed.hasPrefix("# AGENTS.md instructions")
            || trimmed.hasPrefix("# Files mentioned by the user:")
            || trimmed.hasPrefix("# Chrome tabs:")
            || trimmed.hasPrefix("## Referenced chats with Codex:")
            || trimmed.hasPrefix("<image name=")
            || trimmed == "</image>"
            || trimmed.hasPrefix("<environment_context>")
            || trimmed.hasPrefix("<permissions instructions>")
            || trimmed.hasPrefix("<collaboration_mode>")
            || trimmed.hasPrefix("<skills_instructions>")
    }

    static func jsonObject(for line: String) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
    }

    /// Shared because making a formatter for every line is slow. It is safe to
    /// use from several threads as long as nobody changes it.
    nonisolated(unsafe) private static let timestampFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    static func parseTimestamp(_ string: String?) -> Date? {
        string.flatMap(timestampFormatter.date(from:))
    }
}
