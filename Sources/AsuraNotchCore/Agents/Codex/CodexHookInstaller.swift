import Foundation

public struct CodexHookInstallerManifest: Equatable, Codable, Sendable {
    public static let fileName = "asura-notch-install.json"
    public static let legacyFileName = "open-island-install.json"

    public var hookCommand: String
    public var enabledCodexHooksFeature: Bool
    public var installedAt: Date

    public init(
        hookCommand: String,
        enabledCodexHooksFeature: Bool,
        installedAt: Date = .now
    ) {
        self.hookCommand = hookCommand
        self.enabledCodexHooksFeature = enabledCodexHooksFeature
        self.installedAt = installedAt
    }
}

public struct CodexFeatureMutation: Equatable, Sendable {
    public var contents: String
    public var changed: Bool
    public var featureEnabledByInstaller: Bool

    public init(contents: String, changed: Bool, featureEnabledByInstaller: Bool) {
        self.contents = contents
        self.changed = changed
        self.featureEnabledByInstaller = featureEnabledByInstaller
    }
}

public struct CodexHookFileMutation: Equatable, Sendable {
    public var contents: Data?
    public var changed: Bool
    public var hasRemainingHooks: Bool

    public init(contents: Data?, changed: Bool, hasRemainingHooks: Bool) {
        self.contents = contents
        self.changed = changed
        self.hasRemainingHooks = hasRemainingHooks
    }
}

public enum CodexHooksFeatureFlagKey: String, Equatable, Sendable {
    case current = "hooks"
    case legacy = "codex_hooks"

    var alternate: CodexHooksFeatureFlagKey {
        switch self {
        case .current:
            return .legacy
        case .legacy:
            return .current
        }
    }
}

public enum CodexHookInstallerError: Error, LocalizedError {
    case invalidHooksJSON

    public var errorDescription: String? {
        switch self {
        case .invalidHooksJSON:
            "The existing Codex hooks file is not valid JSON."
        }
    }
}

public enum CodexHookInstaller {
    // Keep matching the legacy status message so uninstall/status still recognize older installs.
    public static let managedStatusMessage = "Managed by Asura Notch"
    public static let legacyManagedStatusMessage = "Managed by Open Island"
    public static let managedTimeout = 45
    public static let managedInteractiveTimeout = 60 * 60
    private static let currentFeatureKey = CodexHooksFeatureFlagKey.current.rawValue
    private static let legacyFeatureKey = CodexHooksFeatureFlagKey.legacy.rawValue

    // Keep the managed Codex install aligned with the original app's low-noise footprint.
    // The bridge still understands richer hook events, but we do not install them by default
    // because per-command Bash hooks produce a large amount of terminal log spam.
    private static let eventSpecs: [(name: String, matcher: String?, timeout: Int)] = [
        ("SessionStart", "startup|resume", managedTimeout),
        ("UserPromptSubmit", nil, managedTimeout),
        ("PermissionRequest", nil, managedInteractiveTimeout),
        ("Stop", nil, managedTimeout),
    ]

    public static func hookCommand(for binaryPath: String) -> String {
        HookConfigFile.shellQuote(binaryPath)
    }

    public static func installHooksJSON(
        existingData: Data?,
        hookCommand: String
    ) throws -> CodexHookFileMutation {
        var rootObject = try HookConfigFile.rootObject(from: existingData, orThrow: CodexHookInstallerError.invalidHooksJSON)
        let existingHooksObject = rootObject["hooks"] as? [String: Any] ?? [:]
        var hooksObject: [String: Any] = [:]

        for (eventName, value) in existingHooksObject {
            let existingGroups = value as? [Any] ?? []
            let cleanedGroups = HookConfigFile.removeHooks(from: existingGroups) {
                isManagedHookForInstall($0, replacingCommand: hookCommand)
            }

            if !cleanedGroups.isEmpty {
                hooksObject[eventName] = cleanedGroups
            }
        }

        for spec in eventSpecs {
            let existingGroups = hooksObject[spec.name] as? [Any] ?? []
            let cleanedGroups = HookConfigFile.removeHooks(from: existingGroups) {
                isManagedHookForInstall($0, replacingCommand: hookCommand)
            }
            hooksObject[spec.name] = cleanedGroups + [
                HookConfigFile.managedGroup(command: hookCommand, matcher: spec.matcher, timeout: spec.timeout)
            ]
        }

        rootObject["hooks"] = hooksObject
        let data = try HookConfigFile.serialize(rootObject)
        let changed = data != existingData
        return CodexHookFileMutation(contents: data, changed: changed, hasRemainingHooks: true)
    }

    public static func uninstallHooksJSON(
        existingData: Data?,
        managedCommand: String?
    ) throws -> CodexHookFileMutation {
        guard let existingData else {
            return CodexHookFileMutation(contents: nil, changed: false, hasRemainingHooks: false)
        }

        var rootObject = try HookConfigFile.rootObject(from: existingData, orThrow: CodexHookInstallerError.invalidHooksJSON)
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
            return CodexHookFileMutation(contents: nil, changed: mutated, hasRemainingHooks: false)
        }

        rootObject["hooks"] = hooksObject
        let data = try HookConfigFile.serialize(rootObject)
        return CodexHookFileMutation(contents: data, changed: mutated || data != existingData, hasRemainingHooks: true)
    }

    /// Enables the current Codex hooks feature flag and migrates the legacy flag when present.
    public static func enableCodexHooksFeature(
        in contents: String,
        preferredKey: CodexHooksFeatureFlagKey = .current
    ) -> CodexFeatureMutation {
        var lines = contents.components(separatedBy: "\n")
        let featureKey = preferredKey.rawValue
        let alternateFeatureKey = preferredKey.alternate.rawValue

        if let hooksIndex = lineIndex(ofKey: featureKey, inSection: "features", lines: lines) {
            let alternateWasEnabled = featureValue(for: alternateFeatureKey, lines: lines) == true
            if featureValue(for: featureKey, lines: lines) == true {
                removeFeatureLine(alternateFeatureKey, from: &lines)
                let updatedContents = lines.joined(separator: "\n")
                return CodexFeatureMutation(
                    contents: updatedContents,
                    changed: updatedContents != contents,
                    featureEnabledByInstaller: false
                )
            }

            lines[hooksIndex] = "\(featureKey) = true"
            removeFeatureLine(alternateFeatureKey, from: &lines)
            return CodexFeatureMutation(
                contents: lines.joined(separator: "\n"),
                changed: true,
                featureEnabledByInstaller: !alternateWasEnabled
            )
        }

        if let legacyHookIndex = lineIndex(ofKey: alternateFeatureKey, inSection: "features", lines: lines) {
            let legacyWasEnabled = featureValue(for: alternateFeatureKey, lines: lines) == true
            lines[legacyHookIndex] = "\(featureKey) = true"
            return CodexFeatureMutation(
                contents: lines.joined(separator: "\n"),
                changed: true,
                featureEnabledByInstaller: !legacyWasEnabled
            )
        }

        if let featuresRange = sectionRange(named: "features", lines: lines) {
            let insertIndex = featuresRange.upperBound
            lines.insert("\(featureKey) = true", at: insertIndex)
            return CodexFeatureMutation(
                contents: lines.joined(separator: "\n"),
                changed: true,
                featureEnabledByInstaller: true
            )
        }

        if !lines.isEmpty, lines.last?.isEmpty == false {
            lines.append("")
        }
        lines.append("[features]")
        lines.append("\(featureKey) = true")

        return CodexFeatureMutation(
            contents: lines.joined(separator: "\n"),
            changed: true,
            featureEnabledByInstaller: true
        )
    }

    /// Removes hook feature flags that were previously enabled by the managed installer.
    public static func disableCodexHooksFeatureIfManaged(in contents: String) -> CodexFeatureMutation {
        var lines = contents.components(separatedBy: "\n")
        guard let featuresRange = sectionRange(named: "features", lines: lines) else {
            return CodexFeatureMutation(contents: contents, changed: false, featureEnabledByInstaller: false)
        }

        var removedFeatureFlag = false
        for key in [currentFeatureKey, legacyFeatureKey] {
            if let index = lineIndex(ofKey: key, inSection: "features", lines: lines) {
                lines.remove(at: index)
                removedFeatureFlag = true
            }
        }
        guard removedFeatureFlag else {
            return CodexFeatureMutation(contents: contents, changed: false, featureEnabledByInstaller: false)
        }

        let updatedRange = sectionRange(named: "features", lines: lines) ?? featuresRange
        let remainingFeatureLines = lines[updatedRange.lowerBound + 1..<updatedRange.upperBound]
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }

        if remainingFeatureLines.isEmpty, let featuresHeaderIndex = lines.firstIndex(of: "[features]") {
            lines.remove(at: featuresHeaderIndex)
            if featuresHeaderIndex < lines.count, lines[featuresHeaderIndex].isEmpty {
                lines.remove(at: featuresHeaderIndex)
            }
        }

        return CodexFeatureMutation(
            contents: lines.joined(separator: "\n"),
            changed: true,
            featureEnabledByInstaller: false
        )
    }

    /// Returns whether the config enables Codex hooks using either the current or legacy flag.
    public static func isCodexHooksFeatureEnabled(in contents: String) -> Bool {
        let lines = contents.components(separatedBy: "\n")
        return featureValue(for: currentFeatureKey, lines: lines) == true
            || featureValue(for: legacyFeatureKey, lines: lines) == true
    }

    /// Detects the Codex hook feature flag supported by the installed CLI.
    public static func preferredCodexHooksFeatureKey() -> CodexHooksFeatureFlagKey {
        if let featureKey = commandOutput(arguments: ["features", "list"])
            .flatMap(preferredCodexHooksFeatureKey(fromFeatureList:)) {
            return featureKey
        }

        if let featureKey = commandOutput(arguments: ["--version"])
            .flatMap(preferredCodexHooksFeatureKey(fromVersionOutput:)) {
            return featureKey
        }

        return .current
    }

    private static func isManagedHook(_ hook: [String: Any], managedCommand: String?) -> Bool {
        if let statusMessage = hook["statusMessage"] as? String,
           statusMessage == managedStatusMessage || statusMessage == legacyManagedStatusMessage {
            return true
        }

        guard let managedCommand else {
            return false
        }

        return hook["command"] as? String == managedCommand
    }

    private static func isManagedHookForInstall(_ hook: [String: Any], replacingCommand: String) -> Bool {
        if isManagedHook(hook, managedCommand: replacingCommand) {
            return true
        }

        guard let command = hook["command"] as? String else {
            return false
        }

        return isLegacyAsuraNotchHookCommand(command)
    }

    private static func isLegacyAsuraNotchHookCommand(_ command: String) -> Bool {
        let normalized = command.lowercased()
        if normalized.contains("asuranotchhooks") || normalized.contains("openislandhooks") {
            return true
        }

        return normalized.contains("asura-notch-bridge") || normalized.contains("open-island-bridge")
    }

    private static func sectionRange(named section: String, lines: [String]) -> Range<Int>? {
        guard let headerIndex = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "[\(section)]" }) else {
            return nil
        }

        var endIndex = lines.count
        for index in (headerIndex + 1)..<lines.count {
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
                endIndex = index
                break
            }
        }

        return headerIndex..<endIndex
    }

    private static func lineIndex(ofKey key: String, inSection section: String, lines: [String]) -> Int? {
        guard let range = sectionRange(named: section, lines: lines) else {
            return nil
        }

        for index in (range.lowerBound + 1)..<range.upperBound {
            if featureAssignment(in: lines[index])?.key == key {
                return index
            }
        }

        return nil
    }

    /// Removes a feature flag line from the `[features]` section if it exists.
    private static func removeFeatureLine(_ key: String, from lines: inout [String]) {
        if let index = lineIndex(ofKey: key, inSection: "features", lines: lines) {
            lines.remove(at: index)
        }
    }

    /// Reads a boolean value from a feature flag line in the `[features]` section.
    private static func featureValue(for key: String, lines: [String]) -> Bool? {
        guard let index = lineIndex(ofKey: key, inSection: "features", lines: lines) else {
            return nil
        }

        guard let assignment = featureAssignment(in: lines[index]) else {
            return nil
        }

        switch assignment.value.lowercased() {
        case "true":
            return true
        case "false":
            return false
        default:
            return nil
        }
    }

    /// Parses a simple TOML-style key/value assignment and ignores trailing comments.
    private static func featureAssignment(in line: String) -> (key: String, value: String)? {
        let uncommented = line
            .split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
            .first
            .map(String.init) ?? line
        let parts = uncommented.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard parts.count == 2, !parts[0].isEmpty else {
            return nil
        }

        return (key: parts[0], value: parts[1])
    }

    /// Parses `codex features list` output to find the supported hook feature flag.
    static func preferredCodexHooksFeatureKey(fromFeatureList output: String) -> CodexHooksFeatureFlagKey? {
        let featureNames = Set(output.split(whereSeparator: \.isNewline).compactMap { line -> String? in
            line.split(whereSeparator: \.isWhitespace).first.map(String.init)
        })

        if featureNames.contains(currentFeatureKey) {
            return .current
        }
        if featureNames.contains(legacyFeatureKey) {
            return .legacy
        }
        return nil
    }

    /// Infers the hook feature flag from `codex --version` when feature listing is unavailable.
    static func preferredCodexHooksFeatureKey(fromVersionOutput output: String) -> CodexHooksFeatureFlagKey? {
        guard let versionToken = output.split(whereSeparator: \.isWhitespace).first(where: { token in
            token.first?.isNumber == true
        }) else {
            return nil
        }

        let components = versionToken.split(separator: ".").compactMap { Int($0) }
        guard components.count >= 2 else {
            return nil
        }

        let major = components[0]
        let minor = components[1]
        return major > 0 || minor >= 130 ? .current : .legacy
    }

    private static func commandOutput(arguments: [String]) -> String? {
        for command in codexCommandCandidates() {
            if let output = runCommand(
                executableURL: command.executableURL,
                arguments: command.prefixArguments + arguments
            ) {
                return output
            }
        }

        return nil
    }

    /// Returns Codex CLI locations to probe, including app-bundled and shell-installed builds.
    private static func codexCommandCandidates() -> [(executableURL: URL, prefixArguments: [String])] {
        var candidates: [(executableURL: URL, prefixArguments: [String])] = [
            (URL(fileURLWithPath: "/usr/bin/env"), ["codex"]),
        ]

        for path in [
            "/Applications/Codex.app/Contents/Resources/codex",
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
        ] {
            if FileManager.default.isExecutableFile(atPath: path) {
                candidates.append((URL(fileURLWithPath: path), []))
            }
        }

        return candidates
    }

    private static func runCommand(executableURL: URL, arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments

        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return nil
        }

        guard process.terminationStatus == 0 else {
            return nil
        }

        let data = output.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)
    }
}
