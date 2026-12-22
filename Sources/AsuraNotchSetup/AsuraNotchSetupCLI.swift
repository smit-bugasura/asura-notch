import Foundation
import AsuraNotchCore

@main
struct AsuraNotchSetupCLI {
    static func main() {
        if CommandLine.arguments.dropFirst().first == LidSleep.holdCommand { LidSleep.holdUntilInputEnds() }
        do {
            let command = try SetupCommand(arguments: Array(CommandLine.arguments.dropFirst()))
            try command.run()
        } catch let error as SetupError {
            fputs("error: \(error.localizedDescription)\n", stderr)
            exit(1)
        } catch {
            fputs("error: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }
}

private struct SetupCommand {
    enum Action: String {
        case install
        case uninstall
        case status
        case installClaude
        case uninstallClaude
        case statusClaude
        case installKimi
        case uninstallKimi
        case statusKimi
        case installGrok
        case uninstallGrok
        case statusGrok
        case installZcode
        case uninstallZcode
        case statusZcode
        case installHermes
        case uninstallHermes
        case statusHermes
        case installAntigravity
        case uninstallAntigravity
        case statusAntigravity
    }

    let action: Action
    let codexDirectory: URL
    let claudeDirectory: URL
    let kimiDirectory: URL
    let grokDirectory: URL
    let zcodeDirectory: URL
    let hermesDirectory: URL
    let antigravityConfigDirectory: URL
    let hooksBinary: URL?

    init(arguments: [String]) throws {
        guard let rawAction = arguments.first,
              let action = Action(rawValue: rawAction) else {
            throw SetupError.usage
        }

        self.action = action

        var hooksBinary: URL?
        var codexDirectory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true)
        var claudeDirectory = ClaudeConfigDirectory.resolved()
        var kimiDirectory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".kimi", isDirectory: true)
        var grokDirectory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".grok", isDirectory: true)
        var zcodeDirectory = ZCodeHookInstallationManager.defaultDirectory
        var hermesDirectory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".hermes", isDirectory: true)
        var antigravityConfigDirectory = AntigravityHookInstallationManager.defaultConfigDirectory

        var index = 1
        while index < arguments.count {
            switch arguments[index] {
            case "--hooks-binary":
                index += 1
                guard index < arguments.count else {
                    throw SetupError.missingValue("--hooks-binary")
                }
                hooksBinary = URL(fileURLWithPath: arguments[index]).standardizedFileURL

            case "--codex-dir":
                index += 1
                guard index < arguments.count else {
                    throw SetupError.missingValue("--codex-dir")
                }
                codexDirectory = URL(fileURLWithPath: arguments[index]).standardizedFileURL

            case "--claude-dir":
                index += 1
                guard index < arguments.count else {
                    throw SetupError.missingValue("--claude-dir")
                }
                claudeDirectory = URL(fileURLWithPath: arguments[index]).standardizedFileURL

            case "--kimi-dir":
                index += 1
                guard index < arguments.count else {
                    throw SetupError.missingValue("--kimi-dir")
                }
                kimiDirectory = URL(fileURLWithPath: arguments[index]).standardizedFileURL

            case "--grok-dir":
                index += 1
                guard index < arguments.count else {
                    throw SetupError.missingValue("--grok-dir")
                }
                grokDirectory = URL(fileURLWithPath: arguments[index]).standardizedFileURL

            case "--zcode-dir":
                index += 1
                guard index < arguments.count else {
                    throw SetupError.missingValue("--zcode-dir")
                }
                zcodeDirectory = URL(fileURLWithPath: arguments[index]).standardizedFileURL

            case "--hermes-dir":
                index += 1
                guard index < arguments.count else {
                    throw SetupError.missingValue("--hermes-dir")
                }
                hermesDirectory = URL(fileURLWithPath: arguments[index]).standardizedFileURL

            case "--antigravity-config-dir":
                index += 1
                guard index < arguments.count else {
                    throw SetupError.missingValue("--antigravity-config-dir")
                }
                antigravityConfigDirectory = URL(fileURLWithPath: arguments[index]).standardizedFileURL

            default:
                throw SetupError.unexpectedArgument(arguments[index])
            }

            index += 1
        }

        if (action == .install || action == .installClaude || action == .installKimi || action == .installGrok || action == .installZcode || action == .installHermes || action == .installAntigravity), hooksBinary == nil {
            hooksBinary = HooksBinaryLocator.locate()
        }

        self.codexDirectory = codexDirectory
        self.claudeDirectory = claudeDirectory
        self.kimiDirectory = kimiDirectory
        self.grokDirectory = grokDirectory
        self.zcodeDirectory = zcodeDirectory
        self.hermesDirectory = hermesDirectory
        self.antigravityConfigDirectory = antigravityConfigDirectory
        self.hooksBinary = hooksBinary
    }

    func run() throws {
        switch action {
        case .install:
            try install()
        case .uninstall:
            try uninstall()
        case .status:
            try status()
        case .installClaude:
            try installClaude()
        case .uninstallClaude:
            try uninstallClaude()
        case .statusClaude:
            try statusClaude()
        case .installKimi:
            try installKimi()
        case .uninstallKimi:
            try uninstallKimi()
        case .statusKimi:
            try statusKimi()
        case .installGrok:
            try installGrok()
        case .uninstallGrok:
            try uninstallGrok()
        case .statusGrok:
            try statusGrok()
        case .installZcode:
            try installZcode()
        case .uninstallZcode:
            try uninstallZcode()
        case .statusZcode:
            try statusZcode()
        case .installHermes:
            try installHermes()
        case .uninstallHermes:
            try uninstallHermes()
        case .statusHermes:
            try statusHermes()
        case .installAntigravity:
            try installAntigravity()
        case .uninstallAntigravity:
            try uninstallAntigravity()
        case .statusAntigravity:
            try statusAntigravity()
        }
    }

    private func install() throws {
        guard let hooksBinary else {
            throw SetupError.usage
        }

        let manager = CodexHookInstallationManager(codexDirectory: codexDirectory)
        let status = try manager.install(hooksBinaryURL: hooksBinary)

        print("Installed Asura Notch Codex hooks.")
        print("Codex dir: \(status.codexDirectory.path)")
        print("Hooks binary: \(hooksBinary.path)")
        if status.manifest?.enabledCodexHooksFeature == true {
            print("Updated config.toml to enable Codex hooks")
        } else {
            print("config.toml already had Codex hooks enabled")
        }
    }

    private func uninstall() throws {
        let manager = CodexHookInstallationManager(codexDirectory: codexDirectory)
        let status = try manager.uninstall()

        print("Removed Asura Notch Codex hooks.")
        print("Codex dir: \(status.codexDirectory.path)")
        if FileManager.default.fileExists(atPath: status.hooksURL.path) {
            print("Preserved unrelated hooks.json entries.")
        }
    }

    private func status() throws {
        let manager = CodexHookInstallationManager(codexDirectory: codexDirectory)
        let status = try manager.status(hooksBinaryURL: hooksBinary)

        print("Codex dir: \(status.codexDirectory.path)")
        print("Feature flag enabled: \(status.featureFlagEnabled ? "yes" : "no")")
        print("Managed hooks present: \(status.managedHooksPresent ? "yes" : "no")")
        if let hooksBinary {
            print("Hooks binary: \(hooksBinary.path)")
        }
        if let manifest = status.manifest {
            print("Manifest: present")
            print("Feature enabled by installer: \(manifest.enabledCodexHooksFeature ? "yes" : "no")")
        } else {
            print("Manifest: missing")
        }
    }

    private func installClaude() throws {
        guard let hooksBinary else {
            throw SetupError.usage
        }

        let manager = ClaudeHookInstallationManager(claudeDirectory: claudeDirectory)
        let status = try manager.install(hooksBinaryURL: hooksBinary)

        print("Installed Asura Notch Claude hooks.")
        print("Claude dir: \(status.claudeDirectory.path)")
        print("Hooks binary: \(hooksBinary.path)")
        if status.hasClaudeIslandHooks {
            print("Note: claude-island hooks are still present alongside Asura Notch hooks.")
        }
    }

    private func uninstallClaude() throws {
        let manager = ClaudeHookInstallationManager(claudeDirectory: claudeDirectory)
        let status = try manager.uninstall()

        print("Removed Asura Notch Claude hooks.")
        print("Claude dir: \(status.claudeDirectory.path)")
        if status.hasClaudeIslandHooks {
            print("Preserved claude-island hooks.")
        }
    }

    private func statusClaude() throws {
        let manager = ClaudeHookInstallationManager(claudeDirectory: claudeDirectory)
        let status = try manager.status(hooksBinaryURL: hooksBinary)

        print("Claude dir: \(status.claudeDirectory.path)")
        print("Managed hooks present: \(status.managedHooksPresent ? "yes" : "no")")
        print("claude-island hooks present: \(status.hasClaudeIslandHooks ? "yes" : "no")")
        if let hooksBinary {
            print("Hooks binary: \(hooksBinary.path)")
        }
        if let manifest = status.manifest {
            print("Manifest: present")
            print("Hook command: \(manifest.hookCommand)")
        } else {
            print("Manifest: missing")
        }
    }

    private func installKimi() throws {
        guard let hooksBinary else {
            throw SetupError.usage
        }

        let manager = KimiHookInstallationManager(kimiDirectory: kimiDirectory)
        let status = try manager.install(hooksBinaryURL: hooksBinary)

        print("Installed Asura Notch Kimi hooks.")
        print("Kimi dir: \(status.kimiDirectory.path)")
        print("Hooks binary: \(hooksBinary.path)")
    }

    private func uninstallKimi() throws {
        let manager = KimiHookInstallationManager(kimiDirectory: kimiDirectory)
        let status = try manager.uninstall()

        print("Removed Asura Notch Kimi hooks.")
        print("Kimi dir: \(status.kimiDirectory.path)")
        if FileManager.default.fileExists(atPath: status.configURL.path) {
            print("Preserved unrelated [[hooks]] entries in config.toml.")
        }
    }

    private func statusKimi() throws {
        let manager = KimiHookInstallationManager(kimiDirectory: kimiDirectory)
        let status = try manager.status(hooksBinaryURL: hooksBinary)

        print("Kimi dir: \(status.kimiDirectory.path)")
        print("Managed hooks present: \(status.managedHooksPresent ? "yes" : "no")")
        if let hooksBinary {
            print("Hooks binary: \(hooksBinary.path)")
        }
        if let manifest = status.manifest {
            print("Manifest: present")
            print("Hook command: \(manifest.hookCommand)")
        } else {
            print("Manifest: missing")
        }
    }

    private func installGrok() throws {
        guard let hooksBinary else {
            throw SetupError.usage
        }

        let manager = GrokHookInstallationManager(grokDirectory: grokDirectory)
        let status = try manager.install(hooksBinaryURL: hooksBinary)

        print("Installed Asura Notch Grok hooks.")
        print("Grok dir: \(status.grokDirectory.path)")
        print("Hooks file: \(status.hooksURL.path)")
        print("Hooks binary: \(hooksBinary.path)")
    }

    private func uninstallGrok() throws {
        let manager = GrokHookInstallationManager(grokDirectory: grokDirectory)
        let status = try manager.uninstall()

        print("Removed Asura Notch Grok hooks.")
        print("Grok dir: \(status.grokDirectory.path)")
        if FileManager.default.fileExists(atPath: status.hooksURL.path) {
            print("Note: hooks file still present.")
        }
    }

    private func statusGrok() throws {
        let manager = GrokHookInstallationManager(grokDirectory: grokDirectory)
        let status = try manager.status(hooksBinaryURL: hooksBinary)

        print("Grok dir: \(status.grokDirectory.path)")
        print("Hooks file: \(status.hooksURL.path)")
        print("Managed hooks present: \(status.managedHooksPresent ? "yes" : "no")")
        if let hooksBinary {
            print("Hooks binary: \(hooksBinary.path)")
        }
        if let manifest = status.manifest {
            print("Manifest: present")
            print("Hook command: \(manifest.hookCommand)")
        } else {
            print("Manifest: missing")
        }
    }

    private func installZcode() throws {
        guard let hooksBinary else {
            throw SetupError.usage
        }

        let manager = ZCodeHookInstallationManager(zcodeDirectory: zcodeDirectory)
        let status = try manager.install(hooksBinaryURL: hooksBinary)

        print("Installed Asura Notch ZCode hooks.")
        print("ZCode dir: \(status.zcodeDirectory.path)")
        print("Config file: \(status.configURL.path)")
        if let resolvedBinaryURL = status.hooksBinaryURL {
            print("Hooks binary: \(resolvedBinaryURL.path)")
        }
    }

    private func uninstallZcode() throws {
        let manager = ZCodeHookInstallationManager(zcodeDirectory: zcodeDirectory)
        let status = try manager.uninstall()

        print("Removed Asura Notch ZCode hooks.")
        print("ZCode dir: \(status.zcodeDirectory.path)")
        if FileManager.default.fileExists(atPath: status.configURL.path) {
            print("Preserved unrelated hooks entries in config.json.")
        }
    }

    private func statusZcode() throws {
        let manager = ZCodeHookInstallationManager(zcodeDirectory: zcodeDirectory)
        let status = try manager.status(hooksBinaryURL: hooksBinary)

        print("ZCode dir: \(status.zcodeDirectory.path)")
        print("Config file: \(status.configURL.path)")
        print("Managed hooks present: \(status.managedHooksPresent ? "yes" : "no")")
        if let resolvedBinaryURL = status.hooksBinaryURL {
            print("Hooks binary: \(resolvedBinaryURL.path)")
        }
        if let manifest = status.manifest {
            print("Manifest: present")
            print("Hook command: \(manifest.hookCommand)")
        } else {
            print("Manifest: missing")
        }
    }

    private func installHermes() throws {
        guard let hooksBinary else {
            throw SetupError.usage
        }

        let manager = HermesHookInstallationManager(hermesDirectory: hermesDirectory)
        let status = try manager.install(hooksBinaryURL: hooksBinary)

        print("Installed Asura Notch Hermes hooks.")
        print("Hermes dir: \(status.hermesDirectory.path)")
        print("Config: \(status.configURL.path)")
        print("Hooks binary: \(hooksBinary.path)")
    }

    private func uninstallHermes() throws {
        let manager = HermesHookInstallationManager(hermesDirectory: hermesDirectory)
        let status = try manager.uninstall()

        print("Removed Asura Notch Hermes hooks.")
        print("Hermes dir: \(status.hermesDirectory.path)")
        print("Config: \(status.configURL.path)")
        if status.managedHooksPresent {
            print("Note: managed hooks still present.")
        }
    }

    private func statusHermes() throws {
        let manager = HermesHookInstallationManager(hermesDirectory: hermesDirectory)
        let status = try manager.status(hooksBinaryURL: hooksBinary)

        print("Hermes dir: \(status.hermesDirectory.path)")
        print("Config: \(status.configURL.path)")
        print("Managed hooks present: \(status.managedHooksPresent ? "yes" : "no")")
        if let manifest = status.manifest {
            print("Manifest: present")
            print("Hook command: \(manifest.hookCommand)")
        } else {
            print("Manifest: missing")
        }
    }

    private func installAntigravity() throws {
        guard let hooksBinary else {
            throw SetupError.usage
        }

        let manager = AntigravityHookInstallationManager(configDirectory: antigravityConfigDirectory)
        let status = try manager.install(hooksBinaryURL: hooksBinary)

        print("Installed Asura Notch Antigravity hooks.")
        print("Config dir: \(status.configDirectory.path)")
        print("Hooks file: \(status.hooksURL.path)")
        print("Hooks binary: \(status.hooksBinaryURL?.path ?? hooksBinary.path)")
    }

    private func uninstallAntigravity() throws {
        let manager = AntigravityHookInstallationManager(configDirectory: antigravityConfigDirectory)
        let status = try manager.uninstall()

        print("Removed Asura Notch Antigravity hooks.")
        print("Config dir: \(status.configDirectory.path)")
        print("Hooks file: \(status.hooksURL.path)")
        if FileManager.default.fileExists(atPath: status.hooksURL.path) {
            print("Preserved unrelated hook definitions in hooks.json.")
        }
    }

    private func statusAntigravity() throws {
        let manager = AntigravityHookInstallationManager(configDirectory: antigravityConfigDirectory)
        let status = try manager.status(hooksBinaryURL: hooksBinary)

        print("Config dir: \(status.configDirectory.path)")
        print("Hooks file: \(status.hooksURL.path)")
        print("Managed definition present: \(status.hasManagedDefinition ? "yes" : "no")")
        print("Managed hooks ready: \(status.managedHooksPresent ? "yes" : "no")")
        if let resolvedBinary = status.hooksBinaryURL {
            print("Hooks binary: \(resolvedBinary.path)")
        } else {
            print("Hooks binary: missing")
        }
        if let manifest = status.manifest {
            print("Manifest: present")
            print("Binary path: \(manifest.binaryPath)")
        } else {
            print("Manifest: missing")
        }
    }
}

private enum SetupError: Error, LocalizedError {
    case usage
    case missingValue(String)
    case unexpectedArgument(String)

    var errorDescription: String? {
        switch self {
        case .usage:
            """
            Usage:
              swift run AsuraNotchSetup install [--hooks-binary /abs/path/to/AsuraNotchHooks] [--codex-dir /abs/path/to/.codex]
              swift run AsuraNotchSetup uninstall [--codex-dir /abs/path/to/.codex]
              swift run AsuraNotchSetup status [--hooks-binary /abs/path/to/AsuraNotchHooks] [--codex-dir /abs/path/to/.codex]
              swift run AsuraNotchSetup installClaude [--hooks-binary /abs/path/to/AsuraNotchHooks] [--claude-dir /abs/path/to/.claude]
              swift run AsuraNotchSetup uninstallClaude [--claude-dir /abs/path/to/.claude]
              swift run AsuraNotchSetup statusClaude [--hooks-binary /abs/path/to/AsuraNotchHooks] [--claude-dir /abs/path/to/.claude]
              swift run AsuraNotchSetup installKimi [--hooks-binary /abs/path/to/AsuraNotchHooks] [--kimi-dir /abs/path/to/.kimi]
              swift run AsuraNotchSetup uninstallKimi [--kimi-dir /abs/path/to/.kimi]
              swift run AsuraNotchSetup statusKimi [--hooks-binary /abs/path/to/AsuraNotchHooks] [--kimi-dir /abs/path/to/.kimi]
              swift run AsuraNotchSetup installGrok [--hooks-binary /abs/path/to/AsuraNotchHooks] [--grok-dir /abs/path/to/.grok]
              swift run AsuraNotchSetup uninstallGrok [--grok-dir /abs/path/to/.grok]
              swift run AsuraNotchSetup statusGrok [--hooks-binary /abs/path/to/AsuraNotchHooks] [--grok-dir /abs/path/to/.grok]
              swift run AsuraNotchSetup installZcode [--hooks-binary /abs/path/to/AsuraNotchHooks] [--zcode-dir /abs/path/to/.zcode/cli]
              swift run AsuraNotchSetup uninstallZcode [--zcode-dir /abs/path/to/.zcode/cli]
              swift run AsuraNotchSetup statusZcode [--hooks-binary /abs/path/to/AsuraNotchHooks] [--zcode-dir /abs/path/to/.zcode/cli]
              swift run AsuraNotchSetup installHermes [--hooks-binary /abs/path/to/AsuraNotchHooks] [--hermes-dir /abs/path/to/.hermes]
              swift run AsuraNotchSetup uninstallHermes [--hermes-dir /abs/path/to/.hermes]
              swift run AsuraNotchSetup statusHermes [--hooks-binary /abs/path/to/AsuraNotchHooks] [--hermes-dir /abs/path/to/.hermes]
              swift run AsuraNotchSetup installAntigravity [--hooks-binary /abs/path/to/AsuraNotchHooks] [--antigravity-config-dir /abs/path/to/.gemini/config]
              swift run AsuraNotchSetup uninstallAntigravity [--antigravity-config-dir /abs/path/to/.gemini/config]
              swift run AsuraNotchSetup statusAntigravity [--hooks-binary /abs/path/to/AsuraNotchHooks] [--antigravity-config-dir /abs/path/to/.gemini/config]
            """
        case let .missingValue(flag):
            "Missing value for \(flag)"
        case let .unexpectedArgument(argument):
            "Unexpected argument: \(argument)"
        }
    }
}
