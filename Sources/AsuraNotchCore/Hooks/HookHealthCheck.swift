import Foundation

/// Structured diagnostic result for a single hook integration.
public struct HookHealthReport: Equatable, Sendable, Identifiable {
    public enum Severity: Equatable, Sendable {
        /// A real problem that may prevent hooks from working.
        case error
        /// Informational notice — hooks still work fine.
        case info
    }

    public enum Issue: Equatable, Sendable, CustomStringConvertible {
        /// The hooks binary is not found at any candidate location.
        case binaryNotFound
        /// The hooks binary exists but is not executable.
        case binaryNotExecutable(path: String)
        /// The config file (settings.json / hooks.json) contains invalid JSON.
        case configMalformedJSON(path: String)
        /// The command path recorded in the config doesn't point to an existing binary.
        case staleCommandPath(recorded: String, configPath: String)
        /// Other hooks detected alongside Asura Notch hooks (informational).
        case otherHooksDetected(names: [String])
        /// The manifest file is missing even though hooks appear installed.
        case manifestMissing(expectedPath: String)
        /// The OpenCode plugin file is missing even though it should be installed.
        case pluginMissing(expectedPath: String)

        public var description: String {
            switch self {
            case .binaryNotFound:
                "Hook binary not found at any candidate location."
            case .binaryNotExecutable(let path):
                "Hook binary exists but is not executable: \(path)"
            case .configMalformedJSON(let path):
                "Config file is not valid JSON: \(path)"
            case .staleCommandPath(let recorded, let configPath):
                "Command path in \(configPath) points to missing binary: \(recorded)"
            case .otherHooksDetected(let names):
                "Other hooks coexist: \(names.joined(separator: ", "))"
            case .manifestMissing(let expectedPath):
                "Installation manifest missing: \(expectedPath)"
            case .pluginMissing(let expectedPath):
                "OpenCode plugin file is missing: \(expectedPath)"
            }
        }

        public var severity: Severity {
            switch self {
            case .otherHooksDetected:
                .info
            default:
                .error
            }
        }

        public var isAutoRepairable: Bool {
            switch self {
            case .staleCommandPath, .binaryNotExecutable, .manifestMissing, .pluginMissing:
                true
            default:
                false
            }
        }
    }

    /// The integration a report covers. Adding an agent here is what makes it
    /// show up correctly in Settings diagnostics — the UI reads `displayName`
    /// instead of pattern-matching identifiers.
    public enum Agent: String, CaseIterable, Codable, Sendable {
        case claude
        case codex
        case openCode = "opencode"

        public var displayName: String {
            switch self {
            case .claude:
                "Claude Code"
            case .codex:
                "Codex"
            case .openCode:
                "OpenCode"
            }
        }
    }

    public var agent: Agent
    public var issues: [Issue]
    public var binaryPath: String?
    public var configPath: String?

    public var id: Agent { agent }

    /// True when there are no errors (info-level notices are fine).
    public var isHealthy: Bool { errors.isEmpty }

    /// Only error-severity issues.
    public var errors: [Issue] {
        issues.filter { $0.severity == .error }
    }

    /// Issues that can be fixed by re-running install.
    public var repairableIssues: [Issue] {
        issues.filter(\.isAutoRepairable)
    }

    public init(agent: Agent, issues: [Issue] = [], binaryPath: String? = nil, configPath: String? = nil) {
        self.agent = agent
        self.issues = issues
        self.binaryPath = binaryPath
        self.configPath = configPath
    }
}

/// Performs deep health checks on hook installations, beyond the simple "managed hooks present" check.
public enum HookHealthCheck {
    /// Check Claude Code hook health.
    public static func checkClaude(
        claudeDirectory: URL = ClaudeConfigDirectory.resolved(),
        hooksBinaryURL: URL? = nil,
        managedHooksBinaryURL: URL = ManagedHooksBinary.defaultURL(),
        fileManager: FileManager = .default
    ) -> HookHealthReport {
        checkHooks(
            agent: .claude,
            configURL: claudeDirectory.appendingPathComponent("settings.json"),
            manifestURL: claudeDirectory.appendingPathComponent(ClaudeHookInstallerManifest.fileName),
            legacyManifestURL: claudeDirectory.appendingPathComponent(ClaudeHookInstallerManifest.legacyFileName),
            hooksBinaryURL: hooksBinaryURL,
            managedHooksBinaryURL: managedHooksBinaryURL,
            fileManager: fileManager
        )
    }

    /// Check Codex hook health.
    public static func checkCodex(
        codexDirectory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true),
        hooksBinaryURL: URL? = nil,
        managedHooksBinaryURL: URL = ManagedHooksBinary.defaultURL(),
        fileManager: FileManager = .default
    ) -> HookHealthReport {
        checkHooks(
            agent: .codex,
            configURL: codexDirectory.appendingPathComponent("hooks.json"),
            manifestURL: codexDirectory.appendingPathComponent(CodexHookInstallerManifest.fileName),
            legacyManifestURL: codexDirectory.appendingPathComponent(CodexHookInstallerManifest.legacyFileName),
            hooksBinaryURL: hooksBinaryURL,
            managedHooksBinaryURL: managedHooksBinaryURL,
            fileManager: fileManager
        )
    }

    /// Check OpenCode plugin health.
    public static func checkOpenCode(
        opencodeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/opencode", isDirectory: true),
        fileManager: FileManager = .default
    ) -> HookHealthReport {
        var issues: [HookHealthReport.Issue] = []
        let pluginsDir = opencodeDirectory.appendingPathComponent("plugins", isDirectory: true)
        let pluginFileURL = pluginsDir.appendingPathComponent("asura-notch.js")

        if !fileManager.fileExists(atPath: pluginFileURL.path) {
            // Only report as an issue if the plugins directory itself exists,
            // implying OpenCode is likely installed and intended to be used.
            if fileManager.fileExists(atPath: opencodeDirectory.path) {
                issues.append(.pluginMissing(expectedPath: pluginFileURL.path))
            }
        }

        return HookHealthReport(
            agent: .openCode,
            issues: issues,
            binaryPath: nil,
            configPath: pluginFileURL.path
        )
    }

    // MARK: - Private helpers

    /// The checks Claude Code and Codex share: helper binary, config file and manifest.
    private static func checkHooks(
        agent: HookHealthReport.Agent,
        configURL: URL,
        manifestURL: URL,
        legacyManifestURL: URL,
        hooksBinaryURL: URL?,
        managedHooksBinaryURL: URL,
        fileManager: FileManager
    ) -> HookHealthReport {
        var issues: [HookHealthReport.Issue] = []

        // 1. Helper binary
        let binaryPath = resolveBinaryPath(
            explicit: hooksBinaryURL,
            managed: managedHooksBinaryURL,
            fileManager: fileManager
        )
        if let binaryPath {
            if !fileManager.isExecutableFile(atPath: binaryPath) {
                issues.append(.binaryNotExecutable(path: binaryPath))
            }
        } else {
            issues.append(.binaryNotFound)
        }

        // 2. Config file
        var commands: [String] = []
        if let data = try? Data(contentsOf: configURL) {
            if let config = try? JSONSerialization.jsonObject(with: data) {
                commands = hookCommands(in: config)
                issues += staleCommandPaths(in: commands, fileManager: fileManager).map {
                    HookHealthReport.Issue.staleCommandPath(recorded: $0, configPath: configURL.path)
                }

                // Other tools' hooks are only mentioned, not a problem.
                var otherNames = Set(
                    commands
                        .filter { !mentionsOurs($0) && !$0.lowercased().contains("claude-island") }
                        .map(extractCommandName)
                        .filter { !$0.isEmpty }
                ).sorted()
                if agent == .claude, commands.contains(where: { $0.contains("claude-island-state.py") }) {
                    otherNames.append("claude-island")
                }
                if !otherNames.isEmpty {
                    issues.append(.otherHooksDetected(names: otherNames.sorted()))
                }
            } else {
                issues.append(.configMalformedJSON(path: configURL.path))
            }
        }

        // 3. Manifest
        let hasOurHooks = commands.contains {
            let normalized = $0.lowercased()
            return normalized.contains("asuranotchhooks") || normalized.contains("openislandhooks")
        }
        if hasOurHooks,
           !fileManager.fileExists(atPath: manifestURL.path),
           !fileManager.fileExists(atPath: legacyManifestURL.path) {
            issues.append(.manifestMissing(expectedPath: manifestURL.path))
        }

        return HookHealthReport(
            agent: agent,
            issues: issues,
            binaryPath: binaryPath,
            configPath: configURL.path
        )
    }

    private static func resolveBinaryPath(
        explicit: URL?,
        managed: URL,
        fileManager: FileManager
    ) -> String? {
        if let explicit, fileManager.fileExists(atPath: explicit.path) {
            return explicit.path
        }

        if fileManager.fileExists(atPath: managed.path) {
            return managed.path
        }

        // Check all candidate URLs
        for candidate in ManagedHooksBinary.candidateURLs(fileManager: fileManager) {
            if fileManager.fileExists(atPath: candidate.path) {
                return candidate.path
            }
        }

        return nil
    }

    /// Every hook command in a Claude-style config.
    private static func hookCommands(in config: Any) -> [String] {
        guard let hooks = (config as? [String: Any])?["hooks"] as? [String: Any] else { return [] }

        return hooks.values.flatMap { event -> [String] in
            guard let groups = event as? [[String: Any]] else { return [] }
            return groups.flatMap { group -> [String] in
                guard let entries = group["hooks"] as? [[String: Any]] else { return [] }
                return entries.compactMap { $0["command"] as? String }
            }
        }
    }

    /// Whether the command mentions Asura Notch or Open Island.
    private static func mentionsOurs(_ command: String) -> Bool {
        let normalized = command.lowercased()
        return normalized.contains("asuranotchhooks") || normalized.contains("openislandhooks")
            || normalized.contains("asura-notch") || normalized.contains("open-island")
    }

    /// Paths of our helper in `commands` that are missing or belong to Open Island.
    private static func staleCommandPaths(in commands: [String], fileManager: FileManager) -> [String] {
        var stale: [String] = []
        var seen: Set<String> = []

        for command in commands where mentionsOurs(command) {
            let binaryPath = extractBinaryPath(from: command)
            guard seen.insert(binaryPath).inserted else { continue }

            // A hook still running Open Island's binary talks to a socket this app
            // doesn't listen on, so it needs the same repair as a missing binary.
            if !fileManager.fileExists(atPath: binaryPath)
                || URL(fileURLWithPath: binaryPath).lastPathComponent == ManagedHooksBinary.legacyBinaryName {
                stale.append(binaryPath)
            }
        }

        return stale
    }

    /// Extracts the binary path from a potentially shell-quoted command string.
    /// e.g. "'/path/to/binary' --source claude" → "/path/to/binary"
    private static func extractBinaryPath(from command: String) -> String {
        let trimmed = command.trimmingCharacters(in: .whitespaces)

        if trimmed.hasPrefix("'") {
            // Shell-quoted path: find closing quote
            if let endQuote = trimmed.dropFirst().firstIndex(of: "'") {
                return String(trimmed[trimmed.index(after: trimmed.startIndex)..<endQuote])
            }
        }

        if trimmed.hasPrefix("\"") {
            if let endQuote = trimmed.dropFirst().firstIndex(of: "\"") {
                return String(trimmed[trimmed.index(after: trimmed.startIndex)..<endQuote])
            }
        }

        // No quoting — take the first word
        return String(trimmed.prefix(while: { !$0.isWhitespace }))
    }

    /// Extracts a human-readable name from a hook command.
    private static func extractCommandName(from command: String) -> String {
        let binaryPath = extractBinaryPath(from: command)
        let lastComponent = (binaryPath as NSString).lastPathComponent
        return lastComponent.isEmpty ? binaryPath : lastComponent
    }
}
