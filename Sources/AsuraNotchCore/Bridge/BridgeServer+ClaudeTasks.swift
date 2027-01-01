import Foundation

extension BridgeServer {
    func addSubagent(_ subagent: ClaudeSubagentInfo, toSession sessionID: String) {
        guard var metadata = localState.session(id: sessionID)?.claudeMetadata else {
            return
        }

        metadata.activeSubagents.removeAll { $0.agentID == subagent.agentID }
        metadata.activeSubagents.append(subagent)

        emitClaudeMetadata(metadata, for: sessionID)
    }

    func removeSubagents(agentIDs: Set<String>, fromSession sessionID: String) {
        guard !agentIDs.isEmpty else { return }
        guard var metadata = localState.session(id: sessionID)?.claudeMetadata else {
            return
        }

        let previousCount = metadata.activeSubagents.count
        metadata.activeSubagents.removeAll { agentIDs.contains($0.agentID) }
        guard metadata.activeSubagents.count != previousCount else {
            return
        }

        emitClaudeMetadata(metadata, for: sessionID)
    }

    func reconcileCompletedClaudeSubagents(for payload: ClaudeHookPayload) {
        let notifications = readNewClaudeTaskNotifications(
            sessionID: payload.sessionID,
            transcriptPath: payload.transcriptPath
        )
        let completedAgentIDs = Set(notifications.compactMap(\.taskID))
        removeSubagents(agentIDs: completedAgentIDs, fromSession: payload.sessionID)
    }

    private func readNewClaudeTaskNotifications(
        sessionID: String,
        transcriptPath: String?
    ) -> [ClaudeTaskNotification] {
        guard let transcriptPath,
              !transcriptPath.isEmpty,
              let fileSize = fileSize(atPath: transcriptPath) else {
            return []
        }

        // Only a running subagent can finish, so without one the new lines are skipped unread.
        guard localState.session(id: sessionID)?.claudeMetadata?.activeSubagents.isEmpty == false,
              var cursor = claudeTranscriptCursors[sessionID],
              cursor.transcriptPath == transcriptPath else {
            claudeTranscriptCursors[sessionID] = ClaudeTranscriptCursor(
                transcriptPath: transcriptPath,
                readOffset: fileSize
            )
            return []
        }

        if fileSize < cursor.readOffset {
            cursor.readOffset = fileSize
            cursor.pendingData.removeAll(keepingCapacity: false)
            claudeTranscriptCursors[sessionID] = cursor
            return []
        }

        guard fileSize > cursor.readOffset,
              let fileHandle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: transcriptPath)) else {
            return []
        }
        defer { try? fileHandle.close() }

        do {
            try fileHandle.seek(toOffset: cursor.readOffset)
        } catch {
            cursor.readOffset = fileSize
            cursor.pendingData.removeAll(keepingCapacity: false)
            claudeTranscriptCursors[sessionID] = cursor
            return []
        }

        var bytesRead: UInt64 = 0
        while let chunk = try? fileHandle.read(upToCount: 64 * 1_024),
              !chunk.isEmpty {
            cursor.pendingData.append(chunk)
            bytesRead += UInt64(chunk.count)
        }
        cursor.readOffset += bytesRead

        var notifications: [ClaudeTaskNotification] = []
        let newline = UInt8(ascii: "\n")
        var lineStart = cursor.pendingData.startIndex
        while let newlineIndex = cursor.pendingData[lineStart...].firstIndex(of: newline) {
            let lineData = cursor.pendingData[lineStart..<newlineIndex]
            lineStart = cursor.pendingData.index(after: newlineIndex)
            guard !lineData.isEmpty,
                  let object = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                continue
            }
            notifications.append(
                contentsOf: ClaudeTaskNotificationParser.terminalNotifications(in: object)
            )
        }
        cursor.pendingData.removeSubrange(..<lineStart)

        claudeTranscriptCursors[sessionID] = cursor
        return notifications
    }

    private func fileSize(atPath path: String) -> UInt64? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let size = attributes[.size] as? NSNumber else {
            return nil
        }
        return size.uint64Value
    }

    private static let subagentStaleTimeout: TimeInterval = 3 * 60  // 3 minutes

    /// Removes subagents that started too long ago.
    /// Called on each hook event from the parent session as a fallback
    /// in case `SubagentStop` was never received (e.g. hook connection dropped).
    func cleanUpStaleSubagents(forSession sessionID: String) {
        guard var metadata = localState.session(id: sessionID)?.claudeMetadata,
              !metadata.activeSubagents.isEmpty else {
            return
        }

        let now = Date.now
        let before = metadata.activeSubagents.count
        metadata.activeSubagents.removeAll { sub in
            guard let started = sub.startedAt else { return false }
            return now.timeIntervalSince(started) > Self.subagentStaleTimeout
        }

        guard metadata.activeSubagents.count != before else { return }

        emitClaudeMetadata(metadata, for: sessionID)
    }

    /// Drops cached preToolUse/Agent/TaskCreate context for a session.
    ///
    /// Normal pre→post pairs self-clean at `postToolUse`. When Claude
    /// is interrupted between pre and post (Ctrl-C, crash, network drop)
    /// the entries would otherwise pin large `toolInput` payloads in
    /// memory until the app restarts. Called on `.stop` / `.stopFailure`
    /// / `.sessionEnd`, by which point any in-flight tool for this
    /// session is provably dead.
    func dropPendingClaudeContexts(forSession sessionID: String) {
        pendingClaudeToolContexts = pendingClaudeToolContexts.filter { _, context in
            context.sessionID != sessionID
        }
        pendingTaskCreations = pendingTaskCreations.filter { _, pending in
            pending.sessionID != sessionID
        }
        pendingAgentDescriptions.removeValue(forKey: sessionID)
    }

    /// Clears all active subagents from the session.
    /// Called when the session's turn ends (`stop`, `stopFailure`, `sessionEnd`)
    /// to ensure no stale subagent indicators linger.
    func clearAllActiveSubagents(fromSession sessionID: String) {
        claudeTranscriptCursors.removeValue(forKey: sessionID)
        guard var metadata = localState.session(id: sessionID)?.claudeMetadata,
              !metadata.activeSubagents.isEmpty else {
            return
        }

        metadata.activeSubagents.removeAll()

        emitClaudeMetadata(metadata, for: sessionID)
    }

    /// Returns the temporary task ID if a task was created, nil otherwise.
    @discardableResult
    func updateTask(
        from input: [String: ClaudeHookJSONValue],
        toolName: String,
        sessionID: String
    ) -> String? {
        guard var metadata = localState.session(id: sessionID)?.claudeMetadata else {
            return nil
        }

        var createdID: String?

        if toolName == "TaskCreate" {
            guard case let .string(title) = input["subject"] ?? input["description"] else { return nil }
            let id = (input["id"]).flatMap { if case let .string(s) = $0 { s } else { nil } }
                ?? UUID().uuidString
            let statusStr = (input["status"]).flatMap { if case let .string(s) = $0 { s } else { nil } }
            let status = statusStr.flatMap { ClaudeTaskInfo.Status(rawValue: $0) } ?? .pending
            metadata.activeTasks.append(ClaudeTaskInfo(id: id, title: title, status: status))
            createdID = id
        } else if toolName == "TaskUpdate" {
            // Claude Code sends "taskId" (camelCase) in TaskUpdate tool_input
            let taskId: String? = (input["taskId"] ?? input["task_id"] ?? input["id"]).flatMap {
                if case let .string(s) = $0 { s } else { nil }
            }
            guard let taskId else { return nil }
            if let idx = metadata.activeTasks.firstIndex(where: { $0.id == taskId }) {
                if let statusStr = (input["status"]).flatMap({ if case let .string(s) = $0 { s } else { nil } }),
                   let status = ClaudeTaskInfo.Status(rawValue: statusStr) {
                    metadata.activeTasks[idx].status = status
                }
            }
        }

        emitClaudeMetadata(metadata, for: sessionID)

        return createdID
    }

    /// Replace a temporary task ID with the real ID from the TaskCreate tool response.
    func replaceTaskID(
        sessionID: String,
        tempID: String,
        response: ClaudeHookJSONValue?
    ) {
        guard var metadata = localState.session(id: sessionID)?.claudeMetadata,
              let idx = metadata.activeTasks.firstIndex(where: { $0.id == tempID }) else {
            return
        }

        // Try to extract the real task ID from the tool response.
        // Actual response format: {"task": {"id": "7", "subject": "..."}}
        let realID: String? = {
            switch response {
            case let .object(obj):
                // Primary: nested under "task" object — {"task": {"id": "7"}}
                if case let .object(taskObj) = obj["task"],
                   let idVal = taskObj["id"] ?? taskObj["taskId"] {
                    if case let .string(s) = idVal { return s }
                    if case let .number(n) = idVal { return String(Int(n)) }
                }
                // Fallback: top-level "taskId", "task_id", "id"
                return (obj["taskId"] ?? obj["task_id"] ?? obj["id"]).flatMap {
                    if case let .string(s) = $0 { s } else { nil }
                }
            case let .string(s):
                // Fallback for string responses like "Task #7 created successfully"
                if let idRange = s.range(of: #"(?<=Task #)\S+"#, options: .regularExpression) {
                    return String(s[idRange])
                }
                let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            default:
                return nil
            }
        }()

        guard let realID, !realID.isEmpty else { return }

        metadata.activeTasks[idx].id = realID
        emitClaudeMetadata(metadata, for: sessionID)
    }

    func emitClaudeMetadata(_ metadata: ClaudeSessionMetadata, for sessionID: String) {
        emit(
            .claudeSessionMetadataUpdated(
                ClaudeSessionMetadataUpdated(sessionID: sessionID, claudeMetadata: metadata, timestamp: .now)
            )
        )
    }
}
