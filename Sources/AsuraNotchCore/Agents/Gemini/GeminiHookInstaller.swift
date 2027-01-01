import Foundation

public struct GeminiHookInstallerManifest: Equatable, Codable, Sendable {
    public static let fileName = "asura-notch-gemini-hooks-install.json"

    public var hookCommand: String
    public var installedAt: Date

    public init(hookCommand: String, installedAt: Date = .now) {
        self.hookCommand = hookCommand
        self.installedAt = installedAt
    }
}

public struct GeminiHookFileMutation: Equatable, Sendable {
    public var contents: Data?
    public var changed: Bool
    public var managedHooksPresent: Bool

    public init(contents: Data?, changed: Bool, managedHooksPresent: Bool) {
        self.contents = contents
        self.changed = changed
        self.managedHooksPresent = managedHooksPresent
    }
}

public enum GeminiHookInstallerError: Error, LocalizedError {
    case invalidSettingsJSON

    public var errorDescription: String? {
        switch self {
        case .invalidSettingsJSON:
            "The existing Gemini settings.json is not valid JSON."
        }
    }
}

public enum GeminiHookInstaller {
    private static let eventSpecs: [(name: String, matcher: String?)] = [
        ("SessionStart", "*"),
        ("SessionEnd", "*"),
        ("BeforeAgent", "*"),
        ("AfterAgent", "*"),
        ("Notification", "*"),
    ]

    public static func hookCommand(for binaryPath: String) -> String {
        "\(HookConfigFile.shellQuote(binaryPath)) --source gemini"
    }

    public static func installSettingsJSON(
        existingData: Data?,
        hookCommand: String
    ) throws -> GeminiHookFileMutation {
        var rootObject = try HookConfigFile.rootObject(from: existingData, orThrow: GeminiHookInstallerError.invalidSettingsJSON)
        var hooksObject = rootObject["hooks"] as? [String: Any] ?? [:]

        for spec in eventSpecs {
            var groups = hooksObject[spec.name] as? [[String: Any]] ?? []
            groups = groups.filter { !isManagedGroup($0, managedCommand: hookCommand) }
            groups.append(managedGroup(matcher: spec.matcher, hookCommand: hookCommand))
            hooksObject[spec.name] = groups
        }

        rootObject["hooks"] = hooksObject
        let data = try HookConfigFile.serialize(rootObject)
        return GeminiHookFileMutation(
            contents: data,
            changed: data != existingData,
            managedHooksPresent: true
        )
    }

    public static func uninstallSettingsJSON(
        existingData: Data?,
        managedCommand: String?
    ) throws -> GeminiHookFileMutation {
        guard let existingData else {
            return GeminiHookFileMutation(contents: nil, changed: false, managedHooksPresent: false)
        }

        var rootObject = try HookConfigFile.rootObject(from: existingData, orThrow: GeminiHookInstallerError.invalidSettingsJSON)
        var hooksObject = rootObject["hooks"] as? [String: Any] ?? [:]
        var mutated = false

        for spec in eventSpecs {
            let groups = hooksObject[spec.name] as? [[String: Any]] ?? []
            let filtered = groups.filter { !isManagedGroup($0, managedCommand: managedCommand) }
            if filtered.count != groups.count {
                mutated = true
            }

            if filtered.isEmpty {
                hooksObject.removeValue(forKey: spec.name)
            } else {
                hooksObject[spec.name] = filtered
            }
        }

        if hooksObject.isEmpty {
            rootObject.removeValue(forKey: "hooks")
        } else {
            rootObject["hooks"] = hooksObject
        }

        let contents = rootObject.isEmpty ? nil : try HookConfigFile.serialize(rootObject)
        return GeminiHookFileMutation(
            contents: contents,
            changed: mutated || contents != existingData,
            managedHooksPresent: mutated
        )
    }

    private static func managedGroup(matcher: String?, hookCommand: String) -> [String: Any] {
        let hook: [String: Any] = [
            "type": "command",
            "command": hookCommand,
            "name": "Asura Notch"
        ]

        var group: [String: Any] = [
            "hooks": [hook]
        ]

        if let matcher {
            group["matcher"] = matcher
        }

        return group
    }

    private static func isManagedGroup(_ group: [String: Any], managedCommand: String?) -> Bool {
        guard let hooks = group["hooks"] as? [[String: Any]] else {
            return false
        }

        return hooks.contains { hook in
            guard let command = hook["command"] as? String else { return false }
            if let managedCommand, command == managedCommand {
                return true
            }
            return isAsuraNotchGeminiHookCommand(command)
        }
    }

    private static func isAsuraNotchGeminiHookCommand(_ command: String) -> Bool {
        let normalized = command.lowercased()
        return (normalized.contains("asuranotchhooks") || normalized.contains("openislandhooks"))
            && normalized.contains("gemini")
    }
}
