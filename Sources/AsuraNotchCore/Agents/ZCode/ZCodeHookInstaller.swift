import Foundation

public struct ZCodeHookInstallerManifest: Equatable, Codable, Sendable {
    public static let fileName = "asura-notch-zcode-hooks-install.json"

    public var hookCommand: String
    public var installedAt: Date

    public init(hookCommand: String, installedAt: Date = .now) {
        self.hookCommand = hookCommand
        self.installedAt = installedAt
    }
}

public struct ZCodeHookFileMutation: Equatable, Codable, Sendable {
    public var contents: Data?
    public var changed: Bool
    public var managedHooksPresent: Bool

    public init(contents: Data?, changed: Bool, managedHooksPresent: Bool) {
        self.contents = contents
        self.changed = changed
        self.managedHooksPresent = managedHooksPresent
    }
}

public enum ZCodeHookInstallerError: Error, LocalizedError {
    case invalidConfigJSON

    public var errorDescription: String? {
        switch self {
        case .invalidConfigJSON:
            "The existing ZCode config.json is not valid JSON."
        }
    }
}

/// Installs/uninstalls Asura Notch's managed hook entries in
/// `~/.zcode/cli/config.json`.
///
/// ZCode's hook payloads are Claude Code compatible on the wire
/// (`hook_event_name`, `session_id`, `cwd`, snake_case tool fields), so the
/// runtime side reuses `ClaudeHookPayload`. What differs is the configuration
/// file: ZCode reads hooks from the top-level `hooks` object of
/// `config.json`, shaped as `{ enabled?, timeoutMs?, events: { <Event>: [group] } }`,
/// and configuration hooks are disabled unless `hooks.enabled` is `true`.
///
/// The managed v1 event set is intentionally minimal (`SessionStart`,
/// `UserPromptSubmit`, `Stop`) — the same low-noise lifecycle coverage as the
/// Codex integration. ZCode supports additional blocking events
/// (`PreToolUse`, `PermissionRequest`), but they are not registered until
/// approval round-trips are designed for this surface.
public enum ZCodeHookInstaller {
    private static let eventNames = ["SessionStart", "UserPromptSubmit", "Stop"]

    public static func hookCommand(for binaryPath: String) -> String {
        "\(HookConfigFile.shellQuote(binaryPath)) --source zcode"
    }

    public static func installConfigJSON(
        existingData: Data?,
        hookCommand: String
    ) throws -> ZCodeHookFileMutation {
        var rootObject = try HookConfigFile.rootObject(from: existingData, orThrow: ZCodeHookInstallerError.invalidConfigJSON)
        var hooksObject = rootObject["hooks"] as? [String: Any] ?? [:]
        var eventsObject = hooksObject["events"] as? [String: Any] ?? [:]

        for eventName in eventNames {
            let existingGroups = eventsObject[eventName] as? [Any] ?? []
            let cleanedGroups = HookConfigFile.removeHooks(from: existingGroups) {
                isManagedHook($0, managedCommand: hookCommand)
            }
            eventsObject[eventName] = cleanedGroups + [HookConfigFile.managedGroup(command: hookCommand)]
        }

        // Configuration-file hooks are disabled by default; the installer is
        // responsible for turning the runner on. Left untouched on uninstall —
        // an enabled runner with no events is a no-op.
        hooksObject["enabled"] = true
        hooksObject["events"] = eventsObject
        rootObject["hooks"] = hooksObject

        let data = try HookConfigFile.serialize(rootObject)
        return ZCodeHookFileMutation(
            contents: data,
            changed: data != existingData,
            managedHooksPresent: true
        )
    }

    public static func uninstallConfigJSON(
        existingData: Data?,
        managedCommand: String?
    ) throws -> ZCodeHookFileMutation {
        guard let existingData else {
            return ZCodeHookFileMutation(contents: nil, changed: false, managedHooksPresent: false)
        }

        var rootObject = try HookConfigFile.rootObject(from: existingData, orThrow: ZCodeHookInstallerError.invalidConfigJSON)
        guard var hooksObject = rootObject["hooks"] as? [String: Any] else {
            return ZCodeHookFileMutation(contents: existingData, changed: false, managedHooksPresent: false)
        }

        // Exact removal signal: whether any managed hook entry was actually
        // dropped from a group. Group-count comparison alone would miss a
        // managed hook sharing a group with user hooks.
        var removedManagedHook = false
        if var eventsObject = hooksObject["events"] as? [String: Any] {
            for eventName in eventNames {
                let existingGroups = eventsObject[eventName] as? [Any] ?? []
                let cleanedGroups = HookConfigFile.removeHooks(from: existingGroups) {
                    isManagedHook($0, managedCommand: managedCommand)
                }

                for (existing, cleaned) in zip(existingGroups, cleanedGroups) {
                    let existingCount = (existing as? [String: Any])?["hooks"] as? [Any] ?? []
                    let cleanedCount = (cleaned as? [String: Any])?["hooks"] as? [Any] ?? []
                    if cleanedCount.count < existingCount.count {
                        removedManagedHook = true
                    }
                }
                if cleanedGroups.count < existingGroups.count {
                    removedManagedHook = true
                }

                if cleanedGroups.isEmpty {
                    eventsObject.removeValue(forKey: eventName)
                } else {
                    eventsObject[eventName] = cleanedGroups
                }
            }

            if eventsObject.isEmpty {
                hooksObject.removeValue(forKey: "events")
            } else {
                hooksObject["events"] = eventsObject
            }
        }

        // `enabled` only matters while managed events exist; drop it when
        // nothing else remains so uninstall restores a hooks-free config.
        if hooksObject.keys.allSatisfy({ $0 == "enabled" }) {
            hooksObject.removeValue(forKey: "enabled")
        }

        if hooksObject.isEmpty {
            rootObject.removeValue(forKey: "hooks")
        } else {
            rootObject["hooks"] = hooksObject
        }

        let contents = rootObject.isEmpty ? nil : try HookConfigFile.serialize(rootObject)
        return ZCodeHookFileMutation(
            contents: contents,
            changed: removedManagedHook || contents != existingData,
            managedHooksPresent: removedManagedHook
        )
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
        guard normalized.contains("--source zcode") else {
            return false
        }

        return normalized.contains("asuranotchhooks")
            || normalized.contains("openislandhooks")
            || normalized.contains("asura-notch-bridge")
            || normalized.contains("open-island-bridge")
    }
}
