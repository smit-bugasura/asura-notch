import Foundation

public struct ClaudeSubagentInfo: Equatable, Codable, Sendable {
    public var agentID: String
    public var agentType: String?
    public var summary: String?
    public var taskDescription: String?
    public var startedAt: Date?

    public init(
        agentID: String,
        agentType: String? = nil,
        summary: String? = nil,
        taskDescription: String? = nil,
        startedAt: Date? = nil
    ) {
        self.agentID = agentID
        self.agentType = agentType
        self.summary = summary
        self.taskDescription = taskDescription
        self.startedAt = startedAt
    }
}

public struct ClaudeTaskInfo: Equatable, Codable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var status: Status

    public enum Status: String, Codable, Sendable {
        case pending, inProgress = "in_progress", completed
    }

    public init(id: String, title: String, status: Status = .pending) {
        self.id = id
        self.title = title
        self.status = status
    }
}

public struct ClaudeSessionMetadata: Equatable, Codable, Sendable {
    public var transcriptPath: String?
    /// The short name in Claude's own list of sessions.
    public var conversationName: String?
    public var initialUserPrompt: String?
    public var lastUserPrompt: String?
    public var lastAssistantMessage: String?
    public var currentTool: String?
    public var currentToolInputPreview: String?
    /// What the call is for in a few words: Claude's own description, or the name of the file.
    public var currentToolSummary: String?
    /// Full path of the file this call changes.
    public var editedFile: String?
    public var model: String?
    public var startupSource: ClaudeSessionStartSource?
    public var permissionMode: ClaudePermissionMode?
    public var agentID: String?
    public var agentType: String?
    public var worktreeBranch: String?
    /// True while this session runs with an API key or a cloud provider instead of a plan.
    public var paysPerUse: Bool?
    public var activeSubagents: [ClaudeSubagentInfo]
    public var activeTasks: [ClaudeTaskInfo]

    public init(
        transcriptPath: String? = nil,
        conversationName: String? = nil,
        initialUserPrompt: String? = nil,
        lastUserPrompt: String? = nil,
        lastAssistantMessage: String? = nil,
        currentTool: String? = nil,
        currentToolInputPreview: String? = nil,
        currentToolSummary: String? = nil,
        editedFile: String? = nil,
        model: String? = nil,
        startupSource: ClaudeSessionStartSource? = nil,
        permissionMode: ClaudePermissionMode? = nil,
        agentID: String? = nil,
        agentType: String? = nil,
        worktreeBranch: String? = nil,
        paysPerUse: Bool? = nil,
        activeSubagents: [ClaudeSubagentInfo] = [],
        activeTasks: [ClaudeTaskInfo] = []
    ) {
        self.transcriptPath = transcriptPath
        self.conversationName = conversationName
        self.initialUserPrompt = initialUserPrompt
        self.lastUserPrompt = lastUserPrompt
        self.lastAssistantMessage = lastAssistantMessage
        self.currentTool = currentTool
        self.currentToolInputPreview = currentToolInputPreview
        self.currentToolSummary = currentToolSummary
        self.editedFile = editedFile
        self.model = model
        self.startupSource = startupSource
        self.permissionMode = permissionMode
        self.agentID = agentID
        self.agentType = agentType
        self.worktreeBranch = worktreeBranch
        self.paysPerUse = paysPerUse
        self.activeSubagents = activeSubagents
        self.activeTasks = activeTasks
    }

    public var isEmpty: Bool {
        transcriptPath == nil
            && conversationName == nil
            && initialUserPrompt == nil
            && lastUserPrompt == nil
            && lastAssistantMessage == nil
            && currentTool == nil
            && currentToolInputPreview == nil
            && currentToolSummary == nil
            && model == nil
            && startupSource == nil
            && permissionMode == nil
            && agentID == nil
            && agentType == nil
            && worktreeBranch == nil
            && paysPerUse == nil
            && activeSubagents.isEmpty
            && activeTasks.isEmpty
    }
}
