import Dispatch
import Darwin
import Foundation

public final class BridgeServer: @unchecked Sendable {
    /// A class, so that a growing buffer stays in place and is never copied.
    private final class ClientConnection {
        let id: UUID
        let fileDescriptor: Int32
        let readSource: DispatchSourceRead
        /// A hook waits only for its own answer, so it gets no events.
        var isHook = false
        var buffer = Data()
        var scanCursor = 0

        init(id: UUID, fileDescriptor: Int32, readSource: DispatchSourceRead) {
            self.id = id
            self.fileDescriptor = fileDescriptor
            self.readSource = readSource
        }
    }

    struct PendingApproval: PendingRequest {
        let clientID: UUID
        let hookEventName: CodexHookEventName
        let event: AgentEvent
    }

    struct PendingClaudeToolContext {
        let sessionID: String
        let toolUseID: String?
    }

    struct PendingTaskCreation {
        let sessionID: String
        let tempID: String
    }

    struct ClaudeTranscriptCursor {
        var transcriptPath: String
        var readOffset: UInt64
        var pendingData = Data()
    }

    struct PendingClaudeInteraction: PendingRequest {
        enum Kind {
            case permission(ClaudeHookPayload)
            case question(ClaudeHookPayload, QuestionPrompt)
        }

        let clientID: UUID
        let kind: Kind
        let event: AgentEvent
    }

    struct PendingOpenCodeInteraction {
        enum Kind {
            case permission(OpenCodeHookPayload)
            case question(OpenCodeHookPayload)
        }

        let clientID: UUID
        let kind: Kind
    }

    private struct Listener {
        let fileDescriptor: Int32
        let acceptSource: DispatchSourceRead
        let socketURL: URL
    }

    private let socketURL: URL
    let antigravityHomeDirectory: URL
    let antigravityReplyPollDelays: [TimeInterval]
    let onAntigravityReplyPoll: (@Sendable (Int) -> Void)?
    var pendingAntigravityReplies: [String: UUID] = [:]
    let queue = DispatchQueue(label: "app.asuranotch.bridge.server")
    private let queueKey = DispatchSpecificKey<Void>()

    private var listeners: [Listener] = []
    private var clients: [UUID: ClientConnection] = [:]
    /// By session, in the order they came in. The app shows the first.
    var pendingApprovals: [String: [PendingApproval]] = [:]
    var pendingClaudeToolContexts: [String: PendingClaudeToolContext] = [:]
    var pendingClaudeInteractions: [String: [PendingClaudeInteraction]] = [:]
    var pendingOpenCodeInteractions: [String: PendingOpenCodeInteraction] = [:]
    /// Caches Agent tool description from preToolUse for use by the next subagentStart.
    var pendingAgentDescriptions: [String: String] = [:]
    /// Maps toolUseID → temporary task ID for TaskCreate, so postToolUse can update with real ID.
    var pendingTaskCreations: [String: PendingTaskCreation] = [:]
    /// Tracks the portion of each live Claude transcript already inspected for
    /// terminal background-agent task notifications.
    var claudeTranscriptCursors: [String: ClaudeTranscriptCursor] = [:]
    private var stateSnapshot = SessionState()
    /// Local working state: tracks sessions emitted by this server between
    /// snapshot pushes from AppModel. This is NOT a duplicate of AppModel's
    /// state — it only contains sessions created via bridge hooks and is
    /// overwritten whenever AppModel pushes a fresh snapshot.
    var localState = SessionState()

    public init(
        socketURL: URL = BridgeSocketLocation.defaultURL,
        antigravityHomeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        antigravityReplyPollDelays: [TimeInterval] = [0.15, 0.4, 0.8, 1.5, 3.0, 5.0],
        onAntigravityReplyPoll: (@Sendable (Int) -> Void)? = nil
    ) {
        self.socketURL = socketURL
        self.antigravityHomeDirectory = antigravityHomeDirectory
        self.antigravityReplyPollDelays = antigravityReplyPollDelays
        self.onAntigravityReplyPoll = onAntigravityReplyPoll
        queue.setSpecific(key: queueKey, value: ())
    }

    deinit {
        stop()
    }

    public func start() throws {
        guard listeners.isEmpty else {
            return
        }

        // Primary socket in a stable, user-owned directory.
        let primaryListener = try bindListener(at: socketURL)
        listeners.append(primaryListener)

        // Older hook binaries still use the legacy /tmp path. Only bind it for
        // the default production socket so isolated test/harness servers never
        // steal the running app's legacy listener.
        if socketURL == BridgeSocketLocation.defaultURL,
           let legacyListener = try? bindListener(at: BridgeSocketLocation.legacyURL) {
            listeners.append(legacyListener)
        }
    }

    private func bindListener(at url: URL) throws -> Listener {
        let parentURL = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentURL, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: url)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd != -1 else {
            throw BridgeTransportError.systemCallFailed("socket", errno)
        }

        do {
            var reuseAddress: Int32 = 1
            guard setsockopt(
                fd, SOL_SOCKET, SO_REUSEADDR,
                &reuseAddress, socklen_t(MemoryLayout<Int32>.size)
            ) != -1 else {
                throw BridgeTransportError.systemCallFailed("setsockopt", errno)
            }

            try withUnixSocketAddress(path: url.path) { address, length in
                guard bind(fd, address, length) != -1 else {
                    throw BridgeTransportError.systemCallFailed("bind", errno)
                }
            }

            guard listen(fd, 16) != -1 else {
                throw BridgeTransportError.systemCallFailed("listen", errno)
            }

            try makeSocketNonBlocking(fd)
        } catch {
            close(fd)
            try? FileManager.default.removeItem(at: url)
            throw error
        }

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            self?.acceptPendingClients(on: fd)
        }
        source.setCancelHandler {
            close(fd)
        }
        source.resume()

        return Listener(fileDescriptor: fd, acceptSource: source, socketURL: url)
    }

    public func stop() {
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            stopLocked()
        } else {
            queue.sync {
                stopLocked()
            }
        }
    }

    /// Hands waiting Claude requests back to the agents, which then ask in the terminal.
    /// Without this a hook waits for the app to come back.
    public func releasePendingClaudeInteractions() {
        queue.sync {
            for interaction in pendingClaudeInteractions.values.joined() {
                send(.response(.acknowledged), to: interaction.clientID)
            }
            pendingClaudeInteractions.removeAll()
        }
    }

    /// Pushes the authoritative session state from AppModel so BridgeServer
    /// can read session data without maintaining its own copy.
    public func updateStateSnapshot(_ snapshot: SessionState) {
        queue.async { [self] in
            stateSnapshot = snapshot
            localState = snapshot
        }
    }

    private func stopLocked() {
        pendingApprovals.removeAll()
        pendingClaudeInteractions.removeAll()
        pendingClaudeToolContexts.removeAll()
        pendingAgentDescriptions.removeAll()
        pendingTaskCreations.removeAll()
        pendingOpenCodeInteractions.removeAll()
        pendingAntigravityReplies.removeAll()

        let activeConnections = Array(clients.values)
        activeConnections.forEach { $0.readSource.cancel() }
        clients.removeAll()

        for listener in listeners {
            listener.acceptSource.cancel()
        }
        listeners.removeAll()

        // Do NOT delete socket files here.  start() / bindListener() already
        // clean up stale sockets before binding.  Deleting in stop() causes
        // a race when the old process is being terminated while a new process
        // has already created its socket at the same path.
    }

    private func acceptPendingClients(on listeningFileDescriptor: Int32) {
        while true {
            let clientFileDescriptor = accept(listeningFileDescriptor, nil, nil)

            if clientFileDescriptor == -1 {
                return
            }

            do {
                try disableSocketSigPipe(clientFileDescriptor)
                try makeSocketNonBlocking(clientFileDescriptor)
                configureClient(fileDescriptor: clientFileDescriptor)
            } catch {
                close(clientFileDescriptor)
            }
        }
    }

    private func configureClient(fileDescriptor: Int32) {
        let clientID = UUID()
        let readSource = DispatchSource.makeReadSource(fileDescriptor: fileDescriptor, queue: queue)

        readSource.setEventHandler { [weak self] in
            self?.readAvailableData(from: clientID)
        }
        readSource.setCancelHandler { [weak self] in
            guard let self else {
                return
            }

            if let client = self.clients[clientID] {
                close(client.fileDescriptor)
            } else {
                close(fileDescriptor)
            }
        }

        clients[clientID] = ClientConnection(
            id: clientID,
            fileDescriptor: fileDescriptor,
            readSource: readSource
        )
        readSource.resume()

        send(.hello(BridgeHello()), to: clientID)
    }

    private func readAvailableData(from clientID: UUID) {
        guard let client = clients[clientID] else {
            return
        }

        var localBuffer = [UInt8](repeating: 0, count: 65_536)
        var bytesRead: Int
        var readError: Int32

        repeat {
            bytesRead = read(client.fileDescriptor, &localBuffer, localBuffer.count)
            readError = errno
            if bytesRead > 0 {
                client.buffer.append(localBuffer, count: bytesRead)
            }
        } while bytesRead > 0

        do {
            let envelopes = try BridgeCodec.decodeLines(from: &client.buffer, scanCursor: &client.scanCursor)
            for envelope in envelopes {
                if case let .command(command) = envelope {
                    handle(command, from: clientID)
                }
            }
        } catch {
            removeClient(clientID)
            return
        }

        if bytesRead == 0 || (readError != EAGAIN && readError != EWOULDBLOCK) {
            removeClient(clientID)
        }
    }

    private func handle(_ command: BridgeCommand, from clientID: UUID) {
        switch command {
        case .registerClient, .requestQuestion, .resolvePermission, .answerQuestion:
            break
        case .processCodexHook, .processClaudeHook, .processOpenCodeHook, .processCursorHook, .processGeminiHook,
             .processAntigravityHook, .processGrokHook, .processPiHook, .processHermesHook:
            clients[clientID]?.isHook = true
        }

        switch command {
        case .registerClient:
            send(.response(.acknowledged), to: clientID)

            // A waiting hook can reach a restarted app before this observer does.
            for (sessionID, waiting) in pendingClaudeInteractions {
                guard let interaction = waiting.first else { continue }
                let payload = switch interaction.kind {
                case let .permission(payload), let .question(payload, _): payload
                }
                if stateSnapshot.session(id: sessionID) == nil {
                    send(.event(claudeSessionStarted(for: payload)), to: clientID)
                }
                send(.event(interaction.event), to: clientID)
            }

        case let .requestQuestion(sessionID, prompt):
            guard hasSession(id: sessionID) else {
                send(.response(.acknowledged), to: clientID)
                return
            }

            emit(
                .questionAsked(
                    QuestionAsked(
                        sessionID: sessionID,
                        prompt: prompt,
                        timestamp: .now
                    )
                )
            )
            send(.response(.acknowledged), to: clientID)

        case let .resolvePermission(sessionID, resolution):
            if pendingClaudeInteractions[sessionID] != nil {
                resolvePendingClaudeInteraction(sessionID: sessionID, resolution: resolution)
                send(.response(.acknowledged), to: clientID)
                return
            }

            if pendingOpenCodeInteractions[sessionID] != nil {
                resolvePendingOpenCodeInteraction(sessionID: sessionID, resolution: resolution)
                send(.response(.acknowledged), to: clientID)
                return
            }

            guard let pendingApproval = pendingApprovals[sessionID]?.first else {
                emitResolved(sessionID, summary: "Permission request is no longer active.")
                send(.response(.acknowledged), to: clientID)
                return
            }

            let approvedSummary = pendingApproval.hookEventName == .permissionRequest
                ? "Permission approved. Codex continued the tool."
                : "Permission approved. Codex continued the command."
            let deniedSummary: String = {
                if case let .deny(message, _) = resolution {
                    return message ?? "Permission denied in Asura Notch."
                }

                return "Permission denied in Asura Notch."
            }()

            localState.resolvePermission(sessionID: sessionID, resolution: resolution)
            broadcast(
                resolution.isApproved
                    ? .activityUpdated(
                        SessionActivityUpdated(
                            sessionID: sessionID,
                            summary: approvedSummary,
                            phase: .running,
                            timestamp: .now
                        )
                    )
                    : .sessionCompleted(
                        SessionCompleted(
                            sessionID: sessionID,
                            summary: deniedSummary,
                            timestamp: .now
                        )
                    )
            )
            resolvePendingApproval(sessionID: sessionID, resolution: resolution)
            send(.response(.acknowledged), to: clientID)

        case let .answerQuestion(sessionID, response):
            if pendingClaudeInteractions[sessionID] != nil {
                resolvePendingClaudeQuestion(sessionID: sessionID, response: response)
                send(.response(.acknowledged), to: clientID)
                return
            }

            if pendingOpenCodeInteractions[sessionID] != nil {
                resolvePendingOpenCodeQuestion(sessionID: sessionID, response: response)
                send(.response(.acknowledged), to: clientID)
                return
            }

            let summary = response.displaySummary.isEmpty
                ? "Answered the question."
                : "Answered: \(response.displaySummary)"
            emitActivity(sessionID, summary: summary)
            send(.response(.acknowledged), to: clientID)

        case let .processCodexHook(payload):
            handleCodexHook(payload, from: clientID)

        case let .processClaudeHook(payload):
            handleClaudeHook(payload, from: clientID)

        case let .processOpenCodeHook(payload):
            handleOpenCodeHook(payload, from: clientID)

        case let .processCursorHook(payload):
            handleCursorHook(payload, from: clientID)

        case let .processGeminiHook(payload):
            handleGeminiHook(payload)
            send(.response(.acknowledged), to: clientID)

        case let .processAntigravityHook(payload):
            handleAntigravityHook(payload)
            send(.response(.acknowledged), to: clientID)

        case let .processGrokHook(payload):
            handleGrokHook(payload)
            send(.response(.acknowledged), to: clientID)

        case let .processPiHook(payload):
            handlePiHook(payload)
            send(.response(.acknowledged), to: clientID)

        case let .processHermesHook(payload):
            handleHermesHook(payload)
            send(.response(.acknowledged), to: clientID)
        }
    }

    /// Merges an incoming jumpTarget with the session's existing one so
    /// that expensive-to-resolve fields are not silently cleared by a
    /// later hook that failed to re-resolve them.
    ///
    /// Two fields fall into this category:
    ///
    /// 1. `terminalSessionID` — only SessionStart hooks actually query
    ///    Ghostty's focused-terminal locator (subsequent hooks leave it
    ///    nil to avoid stamping the wrong terminal if the user has
    ///    since switched tabs). Without preservation, every non-start
    ///    hook would overwrite a correctly-resolved session id with
    ///    nil. Preservation has been in place since the Ghostty jump
    ///    feature landed.
    ///
    /// 2. `warpPaneUUID` — resolved via a SQLite + process-tree walk
    ///    at hook time. Legitimate transient failures (pgrep race,
    ///    SQLite lock contention, Warp mid-startup) make the resolver
    ///    return nil. Without preservation, the first such transient
    ///    failure after a successful resolve would permanently drop
    ///    the mapping for the rest of the session, demoting precision
    ///    jump to bare activation until the NEXT lucky hook.
    ///
    /// Both are "resolved fields": the hook either succeeds at
    /// finding them or reports nil. nil does NOT mean "absence is the
    /// ground truth" — it means "this invocation could not determine
    /// the value, prefer the last known good one".
    static func mergeJumpTargetPreservingExistingResolvedFields(
        incoming: JumpTarget,
        existing: JumpTarget?
    ) -> JumpTarget {
        var merged = incoming
        if merged.terminalSessionID == nil,
           let existingID = existing?.terminalSessionID,
           !existingID.isEmpty {
            merged.terminalSessionID = existingID
        }
        if merged.warpPaneUUID == nil,
           let existingUUID = existing?.warpPaneUUID,
           !existingUUID.isEmpty {
            merged.warpPaneUUID = existingUUID
        }
        return merged
    }

    func synchronizeJumpTarget(_ incoming: JumpTarget, for sessionID: String) {
        guard let existingSession = localState.session(id: sessionID) else {
            return
        }

        let jumpTarget = Self.mergeJumpTargetPreservingExistingResolvedFields(
            incoming: incoming,
            existing: existingSession.jumpTarget
        )

        guard existingSession.jumpTarget != jumpTarget else {
            return
        }

        emit(
            .jumpTargetUpdated(
                JumpTargetUpdated(
                    sessionID: sessionID,
                    jumpTarget: jumpTarget,
                    timestamp: .now
                )
            )
        )
    }

    func emit(_ event: AgentEvent) {
        localState.apply(event)
        broadcast(event)
    }

    func emitActivity(_ sessionID: String, summary: String, phase: SessionPhase = .running) {
        emit(
            .activityUpdated(
                SessionActivityUpdated(sessionID: sessionID, summary: summary, phase: phase, timestamp: .now)
            )
        )
    }

    /// The turn is over; the session itself goes on.
    func emitCompleted(_ sessionID: String, summary: String) {
        emit(.sessionCompleted(SessionCompleted(sessionID: sessionID, summary: summary, timestamp: .now)))
    }

    /// The session no longer waits for the user.
    func emitResolved(_ sessionID: String, summary: String) {
        emit(
            .actionableStateResolved(
                ActionableStateResolved(sessionID: sessionID, summary: summary, timestamp: .now)
            )
        )
    }

    func hasSession(id: String) -> Bool {
        localState.session(id: id) != nil
    }

    func send(_ envelope: BridgeEnvelope, to clientID: UUID) {
        guard let client = clients[clientID] else {
            return
        }

        do {
            try writeAll(BridgeCodec.encodeLine(envelope), to: client.fileDescriptor)
        } catch {
            removeClient(clientID)
        }
    }

    private func broadcast(_ event: AgentEvent) {
        for client in Array(clients.values) where !client.isHook {
            send(.event(event), to: client.id)
        }
    }

    private func removeClient(_ clientID: UUID) {
        guard let client = clients.removeValue(forKey: clientID) else {
            return
        }

        let hookSessionIDs = pendingApprovals.keys.filter { settle(clientID, for: $0, in: \.pendingApprovals) }
            + pendingClaudeInteractions.keys.filter { settle(clientID, for: $0, in: \.pendingClaudeInteractions) }
        let pluginSessionIDs = pendingOpenCodeInteractions.filter { $0.value.clientID == clientID }.map(\.key)
        pendingOpenCodeInteractions = pendingOpenCodeInteractions.filter { $0.value.clientID != clientID }

        for sessionID in hookSessionIDs {
            emitResolved(sessionID, summary: "Hook process disconnected.")
        }
        for sessionID in pluginSessionIDs {
            emitResolved(sessionID, summary: "Plugin process disconnected.")
        }

        client.readSource.cancel()
    }

    struct PendingClaudeStateSnapshot: Sendable, Equatable {
        let toolContextCount: Int
        let agentDescriptionCount: Int
        let taskCreationCount: Int

        var totalCount: Int {
            toolContextCount + agentDescriptionCount + taskCreationCount
        }
    }

    /// Test-only accessor for verifying pending-context cleanup. Goes
    /// through the bridge's serial queue so the read is consistent.
    func pendingClaudeStateSnapshotForTests() -> PendingClaudeStateSnapshot {
        queue.sync {
            PendingClaudeStateSnapshot(
                toolContextCount: pendingClaudeToolContexts.count,
                agentDescriptionCount: pendingAgentDescriptions.count,
                taskCreationCount: pendingTaskCreations.count
            )
        }
    }

    /// Test-only accessor for the bridge's local session state after hook events.
    /// Reuses the `queueKey` guard from `stop()` so a caller already on the
    /// bridge queue reads directly instead of deadlocking in `queue.sync`.
    func sessionStateSnapshotForTests() -> SessionState {
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            return localState
        }
        return queue.sync { localState }
    }
}
