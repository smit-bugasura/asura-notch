import Foundation

public typealias ClaudeHookJSONValue = CodexHookJSONValue

public enum ClaudeHookEventName: String, Codable, Sendable {
    case sessionStart = "SessionStart"
    case sessionEnd = "SessionEnd"
    case userPromptSubmit = "UserPromptSubmit"
    case preToolUse = "PreToolUse"
    case postToolUse = "PostToolUse"
    case postToolUseFailure = "PostToolUseFailure"
    case permissionRequest = "PermissionRequest"
    case permissionDenied = "PermissionDenied"
    case notification = "Notification"
    case stop = "Stop"
    case stopFailure = "StopFailure"
    case subagentStart = "SubagentStart"
    case subagentStop = "SubagentStop"
    case preCompact = "PreCompact"
}

public enum ClaudeSessionStartSource: String, Codable, Sendable {
    case startup
    case resume
    case clear
    case compact
}

public struct ClaudeHookPayload: Equatable, Codable, Sendable {
    public var cwd: String
    public var hookEventName: ClaudeHookEventName
    public var sessionID: String
    public var transcriptPath: String?
    public var permissionMode: ClaudePermissionMode?
    public var agentID: String?
    public var agentType: String?
    public var model: String?
    public var source: ClaudeSessionStartSource?
    public var toolName: String?
    public var toolInput: ClaudeHookJSONValue?
    public var toolUseID: String?
    public var toolResponse: ClaudeHookJSONValue?
    public var permissionSuggestions: [ClaudePermissionUpdate]?
    public var prompt: String?
    public var message: String?
    public var title: String?
    public var notificationType: String?
    public var subtype: String?
    public var stopHookActive: Bool?
    public var lastAssistantMessage: String?
    public var error: String?
    public var errorDetails: String?
    public var isInterrupt: Bool?
    public var agentTranscriptPath: String?
    public var terminalApp: String?
    public var terminalSessionID: String?
    public var terminalTTY: String?
    public var terminalTitle: String?
    /// Warp-specific per-pane identifier discovered via Warp's SQLite state
    /// at hook runtime. Not sent over the wire by the hook script — populated
    /// in `withRuntimeContext` and serialized through the bridge.
    public var warpPaneUUID: String?
    /// Set to `true` by the Python hook client to indicate a remote (SSH) session.
    public var remote: Bool?

    /// The agent tool that produced this hook payload (e.g. "claude", "qoder", "factory", "codebuddy", "kimi").
    /// Set by the hooks CLI from the `--source` argument; absent from the JSON emitted by agents
    /// themselves but included on the Unix-socket wire so `BridgeServer.resolvedAgentTool` can
    /// dispatch to the correct `AgentTool`.
    public var hookSource: String?

    /// Text of the file a Write would replace. The hook reads it, because it already
    /// runs with the agent's access; the app would make macOS ask for permission.
    public var previousFileContent: String?
    public var fileExists: Bool?

    /// The short name in Claude's own list of sessions. The hook reads it from the transcript.
    public var conversationName: String?
    /// Whether the session runs with an API key or a cloud provider. The hook only says yes or no, never the key.
    public var paysPerUse: Bool?

    private enum CodingKeys: String, CodingKey {
        case cwd
        case hookEventName = "hook_event_name"
        case sessionID = "session_id"
        case transcriptPath = "transcript_path"
        case hookSource = "hook_source"
        case permissionMode = "permission_mode"
        case agentID = "agent_id"
        case agentType = "agent_type"
        case model
        case source
        case toolName = "tool_name"
        case toolInput = "tool_input"
        case toolUseID = "tool_use_id"
        case toolResponse = "tool_response"
        case permissionSuggestions = "permission_suggestions"
        case prompt
        case message
        case title
        case notificationType = "notification_type"
        case subtype
        case stopHookActive = "stop_hook_active"
        case lastAssistantMessage = "last_assistant_message"
        case error
        case errorDetails = "error_details"
        case isInterrupt = "is_interrupt"
        case agentTranscriptPath = "agent_transcript_path"
        case terminalApp = "terminal_app"
        case terminalSessionID = "terminal_session_id"
        case terminalTTY = "terminal_tty"
        case terminalTitle = "terminal_title"
        case warpPaneUUID = "warp_pane_uuid"
        case remote
        case previousFileContent = "previous_file_content"
        case fileExists = "file_exists"
        case conversationName = "conversation_name"
        case paysPerUse = "pays_per_use"
    }

    public init(
        cwd: String,
        hookEventName: ClaudeHookEventName,
        sessionID: String,
        transcriptPath: String? = nil,
        permissionMode: ClaudePermissionMode? = nil,
        agentID: String? = nil,
        agentType: String? = nil,
        model: String? = nil,
        source: ClaudeSessionStartSource? = nil,
        toolName: String? = nil,
        toolInput: ClaudeHookJSONValue? = nil,
        toolUseID: String? = nil,
        toolResponse: ClaudeHookJSONValue? = nil,
        permissionSuggestions: [ClaudePermissionUpdate]? = nil,
        prompt: String? = nil,
        message: String? = nil,
        title: String? = nil,
        notificationType: String? = nil,
        subtype: String? = nil,
        stopHookActive: Bool? = nil,
        lastAssistantMessage: String? = nil,
        error: String? = nil,
        errorDetails: String? = nil,
        isInterrupt: Bool? = nil,
        agentTranscriptPath: String? = nil,
        terminalApp: String? = nil,
        terminalSessionID: String? = nil,
        terminalTTY: String? = nil,
        terminalTitle: String? = nil,
        warpPaneUUID: String? = nil,
        remote: Bool? = nil
    ) {
        self.cwd = cwd
        self.hookEventName = hookEventName
        self.sessionID = sessionID
        self.transcriptPath = transcriptPath
        self.permissionMode = permissionMode
        self.agentID = agentID
        self.agentType = agentType
        self.model = model
        self.source = source
        self.toolName = toolName
        self.toolInput = toolInput
        self.toolUseID = toolUseID
        self.toolResponse = toolResponse
        self.permissionSuggestions = permissionSuggestions
        self.prompt = prompt
        self.message = message
        self.title = title
        self.notificationType = notificationType
        self.subtype = subtype
        self.stopHookActive = stopHookActive
        self.lastAssistantMessage = lastAssistantMessage
        self.error = error
        self.errorDetails = errorDetails
        self.isInterrupt = isInterrupt
        self.agentTranscriptPath = agentTranscriptPath
        self.terminalApp = terminalApp
        self.terminalSessionID = terminalSessionID
        self.terminalTTY = terminalTTY
        self.terminalTitle = terminalTitle
        self.warpPaneUUID = warpPaneUUID
        self.remote = remote
    }
}
