import Foundation

public struct ClaudeHookInstallerManifest: Equatable, Codable, Sendable {
    public static let fileName = "asura-notch-claude-hooks-install.json"
    public static let legacyFileName = "open-island-claude-hooks-install.json"

    public var hookCommand: String
    public var installedAt: Date

    public init(hookCommand: String, installedAt: Date = .now) {
        self.hookCommand = hookCommand
        self.installedAt = installedAt
    }
}

public struct ClaudeHookFileMutation: Equatable, Sendable {
    public var contents: Data?
    public var changed: Bool
    public var managedHooksPresent: Bool
    public var hasClaudeIslandHooks: Bool

    public init(
        contents: Data?,
        changed: Bool,
        managedHooksPresent: Bool,
        hasClaudeIslandHooks: Bool
    ) {
        self.contents = contents
        self.changed = changed
        self.managedHooksPresent = managedHooksPresent
        self.hasClaudeIslandHooks = hasClaudeIslandHooks
    }
}

public enum ClaudeHookInstallerError: Error, LocalizedError {
    case invalidSettingsJSON

    public var errorDescription: String? {
        switch self {
        case .invalidSettingsJSON:
            "The existing Claude settings.json is not valid JSON."
        }
    }
}

public enum ClaudeHookInstaller {
    public static let managedTimeout = 86_400

    private static let eventSpecs: [(name: String, matcher: String?, timeout: Int?)] = [
        ("UserPromptSubmit", nil, nil),
        ("SessionStart", nil, nil),
        ("SessionEnd", nil, nil),
        ("Stop", nil, nil),
        ("StopFailure", nil, nil),
        ("SubagentStart", nil, nil),
        ("SubagentStop", nil, nil),
        ("Notification", "*", nil),
        ("PreToolUse", "*", nil),
        ("PermissionRequest", "*", managedTimeout),
        ("PostToolUse", "*", nil),
        ("PostToolUseFailure", "*", nil),
        ("PermissionDenied", "*", nil),
        ("PreCompact", nil, nil),
    ]

    public static func hookCommand(for binaryPath: String, source: String = "claude") -> String {
        "\(HookConfigFile.shellQuote(binaryPath)) --source \(source)"
    }

    public static func installSettingsJSON(
        existingData: Data?,
        hookCommand: String
    ) throws -> ClaudeHookFileMutation {
        var rootObject = try HookConfigFile.rootObject(from: existingData, orThrow: ClaudeHookInstallerError.invalidSettingsJSON)
        let existingHooksObject = rootObject["hooks"] as? [String: Any] ?? [:]
        var hooksObject: [String: Any] = [:]

        for (eventName, value) in existingHooksObject {
            let existingGroups = value as? [Any] ?? []
            let cleanedGroups = HookConfigFile.removeHooks(from: existingGroups) {
                isManagedHook($0, managedCommand: hookCommand)
            }

            if !cleanedGroups.isEmpty {
                hooksObject[eventName] = cleanedGroups
            }
        }

        for spec in eventSpecs {
            let existingGroups = hooksObject[spec.name] as? [Any] ?? []
            let cleanedGroups = HookConfigFile.removeHooks(from: existingGroups) {
                isManagedHook($0, managedCommand: hookCommand)
            }
            hooksObject[spec.name] = cleanedGroups + [
                HookConfigFile.managedGroup(command: hookCommand, matcher: spec.matcher, timeout: spec.timeout)
            ]
        }

        rootObject["hooks"] = hooksObject
        let data = try HookConfigFile.serialize(rootObject)

        return ClaudeHookFileMutation(
            contents: data,
            changed: data != existingData,
            managedHooksPresent: true,
            hasClaudeIslandHooks: containsClaudeIslandHook(in: hooksObject)
        )
    }

    public static func uninstallSettingsJSON(
        existingData: Data?,
        managedCommand: String?
    ) throws -> ClaudeHookFileMutation {
        guard let existingData else {
            return ClaudeHookFileMutation(
                contents: nil,
                changed: false,
                managedHooksPresent: false,
                hasClaudeIslandHooks: false
            )
        }

        var rootObject = try HookConfigFile.rootObject(from: existingData, orThrow: ClaudeHookInstallerError.invalidSettingsJSON)
        var hooksObject = rootObject["hooks"] as? [String: Any] ?? [:]
        var mutated = false

        for spec in eventSpecs {
            let existingGroups = hooksObject[spec.name] as? [Any] ?? []
            let cleanedGroups = HookConfigFile.removeHooks(from: existingGroups) {
                isManagedHook($0, managedCommand: managedCommand)
            }
            let hadManagedHook = HookConfigFile.containsHook(in: existingGroups) {
                isManagedHook($0, managedCommand: managedCommand)
            }
            if cleanedGroups.count != existingGroups.count || hadManagedHook {
                mutated = true
            }

            if cleanedGroups.isEmpty {
                hooksObject.removeValue(forKey: spec.name)
            } else {
                hooksObject[spec.name] = cleanedGroups
            }
        }

        if hooksObject.isEmpty {
            rootObject.removeValue(forKey: "hooks")
        } else {
            rootObject["hooks"] = hooksObject
        }

        let contents = rootObject.isEmpty ? nil : try HookConfigFile.serialize(rootObject)
        return ClaudeHookFileMutation(
            contents: contents,
            changed: mutated || contents != existingData,
            managedHooksPresent: mutated,
            hasClaudeIslandHooks: containsClaudeIslandHook(in: hooksObject)
        )
    }

    private static func containsClaudeIslandHook(in hooksObject: [String: Any]) -> Bool {
        hooksObject.values.contains { value in
            HookConfigFile.containsHook(in: value as? [Any] ?? []) { hook in
                (hook["command"] as? String)?.contains("claude-island-state.py") == true
            }
        }
    }

    private static func isManagedHook(_ hook: [String: Any], managedCommand: String?) -> Bool {
        guard let command = hook["command"] as? String else {
            return false
        }

        if let managedCommand, command == managedCommand {
            return true
        }

        return isLegacyAsuraNotchHookCommand(command)
    }

    private static func isLegacyAsuraNotchHookCommand(_ command: String) -> Bool {
        let normalized = command.lowercased()
        if (normalized.contains("asuranotchhooks") || normalized.contains("openislandhooks")) && normalized.contains("--source claude") {
            return true
        }

        return (normalized.contains("asura-notch-bridge") || normalized.contains("open-island-bridge"))
            && normalized.contains("claude")
    }
}
