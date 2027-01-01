import Foundation

public struct CodexSessionMetadata: Equatable, Codable, Sendable {
    public var transcriptPath: String?
    public var initialUserPrompt: String?
    public var lastUserPrompt: String?
    public var lastAssistantMessage: String?
    public var currentTool: String?
    public var currentCommandPreview: String?

    public init(
        transcriptPath: String? = nil,
        initialUserPrompt: String? = nil,
        lastUserPrompt: String? = nil,
        lastAssistantMessage: String? = nil,
        currentTool: String? = nil,
        currentCommandPreview: String? = nil
    ) {
        self.transcriptPath = transcriptPath
        self.initialUserPrompt = initialUserPrompt
        self.lastUserPrompt = lastUserPrompt
        self.lastAssistantMessage = lastAssistantMessage
        self.currentTool = currentTool
        self.currentCommandPreview = currentCommandPreview
    }

    public var isEmpty: Bool {
        transcriptPath == nil
            && initialUserPrompt == nil
            && lastUserPrompt == nil
            && lastAssistantMessage == nil
            && currentTool == nil
            && currentCommandPreview == nil
    }

    package var sanitizedPrompts: Self {
        var metadata = self
        metadata.initialUserPrompt = initialUserPrompt.flatMap(CodexRolloutReducer.userVisiblePromptSegment)
        metadata.lastUserPrompt = lastUserPrompt.flatMap(CodexRolloutReducer.userVisiblePromptSegment)
        return metadata
    }
}

public struct CodexTrackedSessionRecord: Equatable, Codable, Sendable {
    public var sessionID: String
    public var title: String
    public var origin: SessionOrigin?
    public var attachmentState: SessionAttachmentState
    public var summary: String
    public var phase: SessionPhase
    public var updatedAt: Date
    public var jumpTarget: JumpTarget?
    public var codexMetadata: CodexSessionMetadata?

    public init(
        sessionID: String,
        title: String,
        origin: SessionOrigin? = nil,
        attachmentState: SessionAttachmentState = .stale,
        summary: String,
        phase: SessionPhase,
        updatedAt: Date,
        jumpTarget: JumpTarget? = nil,
        codexMetadata: CodexSessionMetadata? = nil
    ) {
        self.sessionID = sessionID
        self.title = title
        self.origin = origin
        self.attachmentState = attachmentState
        self.summary = summary
        self.phase = phase
        self.updatedAt = updatedAt
        self.jumpTarget = jumpTarget
        self.codexMetadata = codexMetadata
    }

    public init(session: AgentSession) {
        self.init(
            sessionID: session.id,
            title: session.title,
            origin: session.origin,
            attachmentState: session.attachmentState,
            summary: session.summary,
            phase: session.phase,
            updatedAt: session.updatedAt,
            jumpTarget: session.jumpTarget,
            codexMetadata: session.codexMetadata
        )
    }

    public var session: AgentSession {
        var session = AgentSession(
            id: sessionID,
            title: title,
            tool: .codex,
            origin: origin,
            attachmentState: attachmentState,
            phase: phase,
            summary: summary,
            updatedAt: updatedAt,
            jumpTarget: jumpTarget,
            codexMetadata: codexMetadata?.sanitizedPrompts
        )
        // Re-derive the Codex.app flag from the persisted terminalApp so
        // restarted sessions continue to use app-level liveness rather than
        // falling back to CLI subprocess matching (which would kill them).
        session.isCodexAppSession = jumpTarget?.terminalApp == "Codex.app"
        return session
    }

    private enum CodingKeys: String, CodingKey {
        case sessionID
        case title
        case origin
        case attachmentState
        case summary
        case phase
        case updatedAt
        case jumpTarget
        case codexMetadata
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sessionID = try container.decode(String.self, forKey: .sessionID)
        title = try container.decode(String.self, forKey: .title)
        origin = try container.decodeIfPresent(SessionOrigin.self, forKey: .origin)
        attachmentState = try container.decodeIfPresent(SessionAttachmentState.self, forKey: .attachmentState) ?? .stale
        summary = try container.decode(String.self, forKey: .summary)
        phase = try container.decode(SessionPhase.self, forKey: .phase)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        jumpTarget = try container.decodeIfPresent(JumpTarget.self, forKey: .jumpTarget)
        codexMetadata = try container.decodeIfPresent(CodexSessionMetadata.self, forKey: .codexMetadata)
    }
}

public extension CodexTrackedSessionRecord {
    var restorableSession: AgentSession {
        var session = session
        session.attachmentState = .stale
        return session
    }

    var shouldRestoreToLiveState: Bool {
        origin != .demo && !LegacyMockSessionIDs.all.contains(sessionID)
            && !CodexInternalSessionFilter.isInternalReview(transcriptPath: codexMetadata?.transcriptPath)
    }
}

private enum LegacyMockSessionIDs {
    static let all: Set<String> = [
        "claude-fix-auth-bug",
        "codex-backend-server",
        "gemini-optimize-queries",
        "session-running",
        "session-recent",
        "session-claude-research",
        "session-personal",
        "session-open-agent-sdk",
        "session-voice-input",
        "session-agents",
        "session-claude",
        "session-hooks",
        "session-approval",
        "session-question",
        "session-completion",
        "session-completion-long",
    ]
}

public final class CodexSessionStore: SessionRecordFile<CodexTrackedSessionRecord>, @unchecked Sendable {
    public static var defaultDirectoryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/asura-notch", isDirectory: true)
    }

    public static var defaultFileURL: URL {
        defaultDirectoryURL.appendingPathComponent("session-terminals.json")
    }

    public override init(fileURL: URL = CodexSessionStore.defaultFileURL) {
        super.init(fileURL: fileURL)
    }
}
