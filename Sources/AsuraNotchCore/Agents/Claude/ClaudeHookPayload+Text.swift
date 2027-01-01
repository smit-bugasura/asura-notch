import Foundation

public extension ClaudeHookPayload {
    var workspaceName: String {
        WorkspaceNameResolver.workspaceName(for: cwd)
    }

    var worktreeBranch: String? {
        WorkspaceNameResolver.worktreeBranch(for: cwd)
    }

    var sessionTitle: String {
        "\(resolvedAgentTool.displayName) · \(workspaceName)"
    }

    var defaultJumpTarget: JumpTarget {
        JumpTarget(
            terminalApp: terminalApp ?? "Unknown",
            workspaceName: workspaceName,
            paneTitle: terminalTitle ?? "\(resolvedAgentTool.displayName) \(sessionID.prefix(8))",
            workingDirectory: cwd,
            terminalSessionID: terminalSessionID,
            terminalTTY: terminalTTY,
            warpPaneUUID: warpPaneUUID
        )
    }

    var defaultClaudeMetadata: ClaudeSessionMetadata {
        ClaudeSessionMetadata(
            transcriptPath: transcriptPath ?? agentTranscriptPath,
            conversationName: conversationName,
            initialUserPrompt: prompt ?? promptPreview,
            lastUserPrompt: prompt ?? promptPreview,
            lastAssistantMessage: lastAssistantMessage ?? assistantMessagePreview,
            currentTool: toolName,
            currentToolInputPreview: toolInputPreview,
            currentToolSummary: toolSummary,
            editedFile: editedFile,
            model: model,
            startupSource: source,
            permissionMode: permissionMode,
            agentID: agentID,
            agentType: agentType,
            worktreeBranch: worktreeBranch,
            paysPerUse: paysPerUse
        )
    }

    var implicitStartSummary: String {
        let agent = resolvedAgentTool.displayName
        switch hookEventName {
        case .sessionStart:
            switch source {
            case .resume:
                return "Resumed \(agent) session in \(workspaceName)."
            case .clear:
                return "Cleared \(agent) context in \(workspaceName)."
            case .compact:
                return "Compacted \(agent) context in \(workspaceName)."
            case .startup, .none:
                return "Started \(agent) session in \(workspaceName)."
            }
        case .userPromptSubmit:
            return "\(agent) received a new prompt in \(workspaceName)."
        case .preToolUse:
            return "\(agent) is preparing \(toolName ?? "a tool") in \(workspaceName)."
        case .postToolUse:
            return "\(agent) finished \(toolName ?? "a tool") in \(workspaceName)."
        case .postToolUseFailure:
            return "\(agent) hit a tool error in \(workspaceName)."
        case .permissionRequest:
            return "\(agent) needs approval in \(workspaceName)."
        case .permissionDenied:
            return "\(agent) permission was denied in \(workspaceName)."
        case .notification:
            return "\(agent) sent a notification in \(workspaceName)."
        case .stop:
            return "\(agent) completed a turn in \(workspaceName)."
        case .stopFailure:
            return "\(agent) failed to finish a turn in \(workspaceName)."
        case .subagentStart:
            return "\(agent) started a subagent in \(workspaceName)."
        case .subagentStop:
            return "\(agent) finished a subagent in \(workspaceName)."
        case .preCompact:
            return "\(agent) is compacting the conversation in \(workspaceName)."
        case .sessionEnd:
            return "\(agent) session ended in \(workspaceName)."
        }
    }

    var isIdleNotification: Bool {
        let values = [notificationType, subtype]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        return values.contains("idle_prompt") || values.contains("away_summary")
    }

    var promptPreview: String? {
        clipped(prompt)
    }

    var assistantMessagePreview: String? {
        clipped(lastAssistantMessage)
    }

    var toolInputPreview: String? {
        // For object-type tool inputs, extract the most relevant field
        // instead of serializing the entire JSON structure.
        if case let .object(obj) = toolInput {
            let keyPriority = ["command", "file_path", "pattern", "query", "prompt", "description", "skill", "url"]
            for key in keyPriority {
                if let val = obj[key]?.stringValue, !val.isEmpty {
                    return clipped(val)
                }
            }
        }
        return clipped(stringValue(for: toolInput))
    }

    var toolSummary: String? {
        guard case let .object(input) = toolInput else { return nil }
        if let description = clipped(input["description"]?.stringValue) { return description }
        if let file = (input["file_path"] ?? input["notebook_path"])?.stringValue { return URL(filePath: file).lastPathComponent }
        return (input["url"]?.stringValue).flatMap { URL(string: $0)?.host() }
    }

    var editedFile: String? {
        guard ["Edit", "MultiEdit", "Write", "NotebookEdit"].contains(toolName), case let .object(input) = toolInput,
              let file = (input["file_path"] ?? input["notebook_path"])?.stringValue else { return nil }
        return URL(filePath: file, relativeTo: URL(filePath: cwd, directoryHint: .isDirectory)).standardizedFileURL.path
    }

    var toolResponsePreview: String? {
        clipped(stringValue(for: toolResponse))
    }

    var notificationPreview: String? {
        let preview = [title, message]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
        return clipped(preview)
    }

    var permissionCorrelationKey: String {
        let input = serializedToolInput ?? "<none>"
        return "\(sessionID)|\(toolName ?? "<unknown>")|\(input)"
    }

    var serializedToolInput: String? {
        guard let toolInput else {
            return nil
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try? encoder.encode(toolInput)
        return data.flatMap { String(data: $0, encoding: .utf8) }
    }

    var questionPrompt: QuestionPrompt? {
        guard toolName == "AskUserQuestion",
              case let .object(root) = toolInput,
              case let .array(rawQuestions) = root["questions"] else {
            return nil
        }

        let questions = rawQuestions.compactMap { rawQuestion -> QuestionPromptItem? in
            guard case let .object(questionObject) = rawQuestion,
                  let questionText = questionObject["question"]?.stringValue,
                  let header = questionObject["header"]?.stringValue,
                  case let .array(rawOptions) = questionObject["options"] else {
                return nil
            }

            let options = rawOptions.compactMap { rawOption -> QuestionOption? in
                guard case let .object(optionObject) = rawOption,
                      let label = optionObject["label"]?.stringValue else {
                    return nil
                }

                return QuestionOption(
                    label: label,
                    description: optionObject["description"]?.stringValue ?? ""
                )
            }

            guard !options.isEmpty else {
                return nil
            }

            // CLIs add "Other" client-side and tell the model not to include one; mirror that here.
            var resolvedOptions = options
            resolvedOptions.append(
                QuestionOption(label: "Other", description: "", allowsFreeform: true)
            )

            return QuestionPromptItem(
                question: questionText,
                header: header,
                options: resolvedOptions,
                multiSelect: questionObject["multiSelect"]?.boolValue ?? false
            )
        }

        guard !questions.isEmpty else {
            return nil
        }

        let title: String
        if questions.count == 1, let firstQuestion = questions.first?.question {
            title = firstQuestion
        } else {
            title = "Claude has \(questions.count) questions for you."
        }

        return QuestionPrompt(title: title, questions: questions)
    }

    /// Resolves the `AgentTool` for this payload based on `hookSource`.
    /// Defaults to `.claudeCode` for unknown or nil sources.
    var resolvedAgentTool: AgentTool {
        switch hookSource {
        case "qoder":
            return .qoder
        case "qwen":
            return .qwenCode
        case "factory", "droid":
            return .factory
        case "codebuddy":
            return .codebuddy
        case "kimi":
            return .kimiCLI
        case "zcode":
            return .zcode
        default:
            return .claudeCode
        }
    }

    var permissionRequestTitle: String {
        switch toolName {
        case "ExitPlanMode":
            return "Exit plan mode"
        case "AskUserQuestion":
            return "Answer Claude's questions"
        case let toolName?:
            return "Allow \(toolName)"
        case nil:
            return "Allow Claude tool"
        }
    }

    var permissionRequestSummary: String {
        if toolName == "ExitPlanMode" {
            return "Claude wants to exit plan mode and start implementation."
        }

        if let questionPrompt {
            return questionPrompt.title
        }

        if let notificationPreview {
            return notificationPreview
        }

        let agent = resolvedAgentTool.displayName

        if let toolName {
            return "\(agent) wants to run \(toolName)."
        }

        return "\(agent) needs permission to continue."
    }

    var planText: String? {
        guard toolName == "ExitPlanMode", case let .object(fields) = toolInput,
              case let .string(plan)? = fields["plan"],
              !plan.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return plan
    }

    var permissionAffectedPath: String {
        if let explicitPath = extractedPathValue, !explicitPath.isEmpty {
            return explicitPath
        }

        if let preview = toolInputPreview, !preview.isEmpty {
            return preview
        }

        return cwd
    }

    private var extractedPathValue: String? {
        guard case let .object(root) = toolInput else {
            return nil
        }

        let candidateKeys = [
            "file_path",
            "path",
            "notebook_path",
            "target_file",
            "working_directory",
        ]

        for key in candidateKeys {
            if let value = root[key]?.stringValue, !value.isEmpty {
                return value
            }
        }

        return nil
    }

    private func stringValue(for value: ClaudeHookJSONValue?) -> String? {
        guard let value else {
            return nil
        }

        switch value {
        case let .string(text):
            return text
        case let .number(number):
            return String(number)
        case let .boolean(flag):
            return flag ? "true" : "false"
        case .null:
            return "null"
        case let .array(items):
            return "[\(items.compactMap { stringValue(for: $0) }.joined(separator: ", "))]"
        case let .object(object):
            let rendered = object
                .keys
                .sorted()
                .map { key in
                    let value = stringValue(for: object[key]) ?? "null"
                    return "\(key): \(value)"
                }
                .joined(separator: ", ")
            return "{\(rendered)}"
        }
    }
}

private extension ClaudeHookJSONValue {
    var stringValue: String? {
        if case let .string(value) = self {
            value
        } else {
            nil
        }
    }

    var boolValue: Bool? {
        if case let .boolean(value) = self {
            value
        } else {
            nil
        }
    }
}
