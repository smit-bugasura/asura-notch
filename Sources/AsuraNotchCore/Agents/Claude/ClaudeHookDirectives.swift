import Foundation

public struct ClaudePreToolUseDirective: Equatable, Codable, Sendable {
    public var permissionDecision: ClaudePermissionBehavior?
    public var permissionDecisionReason: String?
    public var updatedInput: ClaudeHookJSONValue?
    public var additionalContext: String?

    public init(
        permissionDecision: ClaudePermissionBehavior? = nil,
        permissionDecisionReason: String? = nil,
        updatedInput: ClaudeHookJSONValue? = nil,
        additionalContext: String? = nil
    ) {
        self.permissionDecision = permissionDecision
        self.permissionDecisionReason = permissionDecisionReason
        self.updatedInput = updatedInput
        self.additionalContext = additionalContext
    }
}

public enum ClaudePermissionRequestDecision: Equatable, Codable, Sendable {
    case allow(updatedInput: ClaudeHookJSONValue? = nil, updatedPermissions: [ClaudePermissionUpdate] = [])
    case deny(message: String? = nil, interrupt: Bool = false)

    private enum CodingKeys: String, CodingKey {
        case behavior
        case updatedInput
        case updatedPermissions
        case message
        case interrupt
    }

    private enum Behavior: String, Codable {
        case allow
        case deny
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let behavior = try container.decode(Behavior.self, forKey: .behavior)

        switch behavior {
        case .allow:
            self = .allow(
                updatedInput: try container.decodeIfPresent(ClaudeHookJSONValue.self, forKey: .updatedInput),
                updatedPermissions: try container.decodeIfPresent([ClaudePermissionUpdate].self, forKey: .updatedPermissions) ?? []
            )
        case .deny:
            self = .deny(
                message: try container.decodeIfPresent(String.self, forKey: .message),
                interrupt: try container.decodeIfPresent(Bool.self, forKey: .interrupt) ?? false
            )
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        switch self {
        case let .allow(updatedInput, updatedPermissions):
            try container.encode(Behavior.allow, forKey: .behavior)
            try container.encodeIfPresent(updatedInput, forKey: .updatedInput)
            if !updatedPermissions.isEmpty {
                try container.encode(updatedPermissions, forKey: .updatedPermissions)
            }
        case let .deny(message, interrupt):
            try container.encode(Behavior.deny, forKey: .behavior)
            try container.encodeIfPresent(message, forKey: .message)
            if interrupt {
                try container.encode(true, forKey: .interrupt)
            }
        }
    }
}

public enum ClaudeHookDirective: Equatable, Codable, Sendable {
    case preToolUse(ClaudePreToolUseDirective)
    case permissionRequest(ClaudePermissionRequestDecision)

    private enum CodingKeys: String, CodingKey {
        case type
        case directive
    }

    private enum DirectiveType: String, Codable {
        case preToolUse
        case permissionRequest
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(DirectiveType.self, forKey: .type)

        switch type {
        case .preToolUse:
            self = .preToolUse(try container.decode(ClaudePreToolUseDirective.self, forKey: .directive))
        case .permissionRequest:
            self = .permissionRequest(try container.decode(ClaudePermissionRequestDecision.self, forKey: .directive))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        switch self {
        case let .preToolUse(directive):
            try container.encode(DirectiveType.preToolUse, forKey: .type)
            try container.encode(directive, forKey: .directive)
        case let .permissionRequest(directive):
            try container.encode(DirectiveType.permissionRequest, forKey: .type)
            try container.encode(directive, forKey: .directive)
        }
    }
}

public enum ClaudeHookOutputEncoder {
    private struct PreToolUseOutput: Encodable {
        struct HookSpecificOutput: Encodable {
            var hookEventName = ClaudeHookEventName.preToolUse.rawValue
            var permissionDecision: ClaudePermissionBehavior?
            var permissionDecisionReason: String?
            var updatedInput: ClaudeHookJSONValue?
            var additionalContext: String?
        }

        var continue_: Bool = true
        var suppressOutput: Bool = true
        var hookSpecificOutput: HookSpecificOutput

        private enum CodingKeys: String, CodingKey {
            case continue_ = "continue"
            case suppressOutput
            case hookSpecificOutput
        }
    }

    private struct PermissionRequestOutput: Encodable {
        struct HookSpecificOutput: Encodable {
            var hookEventName = ClaudeHookEventName.permissionRequest.rawValue
            var decision: ClaudePermissionRequestDecision
        }

        var continue_: Bool = true
        var suppressOutput: Bool = true
        var hookSpecificOutput: HookSpecificOutput

        private enum CodingKeys: String, CodingKey {
            case continue_ = "continue"
            case suppressOutput
            case hookSpecificOutput
        }
    }

    public static func standardOutput(for response: BridgeResponse) throws -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]

        let data: Data?
        switch response {
        case .acknowledged:
            data = nil
        case .codexHookDirective:
            data = nil
        case .openCodeHookDirective:
            data = nil
        case .cursorHookDirective:
            data = nil
        case let .claudeHookDirective(directive):
            switch directive {
            case let .preToolUse(payload):
                data = try encoder.encode(
                    PreToolUseOutput(
                        hookSpecificOutput: PreToolUseOutput.HookSpecificOutput(
                            permissionDecision: payload.permissionDecision,
                            permissionDecisionReason: payload.permissionDecisionReason,
                            updatedInput: payload.updatedInput,
                            additionalContext: payload.additionalContext
                        )
                    )
                )
            case let .permissionRequest(decision):
                data = try encoder.encode(
                    PermissionRequestOutput(
                        hookSpecificOutput: PermissionRequestOutput.HookSpecificOutput(decision: decision)
                    )
                )
            }
        }

        guard var line = data else {
            return nil
        }

        line.append(UInt8(ascii: "\n"))
        return line
    }
}
