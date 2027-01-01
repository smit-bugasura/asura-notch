import Foundation

public struct CursorHookInstallerManifest: Equatable, Codable, Sendable {
    public static let fileName = "asura-notch-cursor-hooks-install.json"

    public var hookCommand: String
    public var installedAt: Date

    public init(hookCommand: String, installedAt: Date = .now) {
        self.hookCommand = hookCommand
        self.installedAt = installedAt
    }
}

public struct CursorHookFileMutation: Equatable, Sendable {
    public var contents: Data?
    public var changed: Bool
    public var managedHooksPresent: Bool

    public init(contents: Data?, changed: Bool, managedHooksPresent: Bool) {
        self.contents = contents
        self.changed = changed
        self.managedHooksPresent = managedHooksPresent
    }
}

public enum CursorHookInstallerError: Error, LocalizedError {
    case invalidHooksJSON

    public var errorDescription: String? {
        switch self {
        case .invalidHooksJSON:
            "The existing Cursor hooks.json is not valid JSON."
        }
    }
}

public enum CursorHookInstaller {
    private static let hookEvents: [String] = [
        "beforeSubmitPrompt",
        "beforeShellExecution",
        "beforeMCPExecution",
        "beforeReadFile",
        "afterFileEdit",
        "stop",
    ]

    public static func hookCommand(for binaryPath: String) -> String {
        "\(HookConfigFile.shellQuote(binaryPath)) --source cursor"
    }

    public static func installHooksJSON(
        existingData: Data?,
        hookCommand: String
    ) throws -> CursorHookFileMutation {
        var rootObject = try HookConfigFile.rootObject(from: existingData, orThrow: CursorHookInstallerError.invalidHooksJSON)
        rootObject["version"] = 1

        var hooksObject = rootObject["hooks"] as? [String: Any] ?? [:]

        for event in hookEvents {
            var entries = hooksObject[event] as? [[String: Any]] ?? []
            entries = entries.filter { !isManagedHook($0, managedCommand: hookCommand) }
            entries.append(["command": hookCommand])
            hooksObject[event] = entries
        }

        rootObject["hooks"] = hooksObject
        let data = try HookConfigFile.serialize(rootObject)

        return CursorHookFileMutation(
            contents: data,
            changed: data != existingData,
            managedHooksPresent: true
        )
    }

    public static func uninstallHooksJSON(
        existingData: Data?,
        managedCommand: String?
    ) throws -> CursorHookFileMutation {
        guard let existingData else {
            return CursorHookFileMutation(contents: nil, changed: false, managedHooksPresent: false)
        }

        var rootObject = try HookConfigFile.rootObject(from: existingData, orThrow: CursorHookInstallerError.invalidHooksJSON)
        var hooksObject = rootObject["hooks"] as? [String: Any] ?? [:]
        var mutated = false

        for event in hookEvents {
            let entries = hooksObject[event] as? [[String: Any]] ?? []
            let filtered = entries.filter { !isManagedHook($0, managedCommand: managedCommand) }

            if filtered.count != entries.count {
                mutated = true
            }

            if filtered.isEmpty {
                hooksObject.removeValue(forKey: event)
            } else {
                hooksObject[event] = filtered
            }
        }

        if hooksObject.isEmpty {
            rootObject.removeValue(forKey: "hooks")
        } else {
            rootObject["hooks"] = hooksObject
        }

        if rootObject.count == 1, rootObject["version"] != nil {
            rootObject = [:]
        }

        let contents = rootObject.isEmpty ? nil : try HookConfigFile.serialize(rootObject)

        return CursorHookFileMutation(
            contents: contents,
            changed: mutated || contents != existingData,
            managedHooksPresent: mutated
        )
    }

    private static func isManagedHook(_ hook: [String: Any], managedCommand: String?) -> Bool {
        guard let command = hook["command"] as? String else { return false }

        if let managedCommand, command == managedCommand {
            return true
        }

        return isAsuraNotchCursorHookCommand(command)
    }

    private static func isAsuraNotchCursorHookCommand(_ command: String) -> Bool {
        let normalized = command.lowercased()
        return (normalized.contains("asuranotchhooks") || normalized.contains("openislandhooks"))
            && normalized.contains("cursor")
    }
}
