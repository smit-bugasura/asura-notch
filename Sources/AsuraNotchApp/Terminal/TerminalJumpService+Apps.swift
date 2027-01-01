import AsuraNotchCore
import Foundation

/// The apps a jump can reach, and how a name from a hook maps to one of them.
extension TerminalJumpService {
    struct TerminalAppDescriptor {
        let displayName: String
        let bundleIdentifier: String
        let aliases: [String]
        let alternateBundleIdentifiers: [String]
        let preferredBundleIdentifiersByAlias: [String: String]

        init(
            displayName: String,
            bundleIdentifier: String,
            aliases: [String],
            alternateBundleIdentifiers: [String] = [],
            preferredBundleIdentifiersByAlias: [String: String] = [:]
        ) {
            self.displayName = displayName
            self.bundleIdentifier = bundleIdentifier
            self.aliases = aliases
            self.alternateBundleIdentifiers = alternateBundleIdentifiers
            self.preferredBundleIdentifiersByAlias = preferredBundleIdentifiersByAlias
        }

        var allBundleIdentifiers: [String] {
            [bundleIdentifier] + alternateBundleIdentifiers
        }
    }

    private static let knownApps: [TerminalAppDescriptor] = [
        TerminalAppDescriptor(
            displayName: "iTerm",
            bundleIdentifier: "com.googlecode.iterm2",
            aliases: ["iterm", "iterm2", "iterm.app"]
        ),
        TerminalAppDescriptor(
            displayName: "cmux",
            bundleIdentifier: "com.cmuxterm.app",
            aliases: ["cmux"]
        ),
        TerminalAppDescriptor(
            displayName: "Rex",
            bundleIdentifier: "com.superlogical.rex",
            aliases: ["rex"]
        ),
        TerminalAppDescriptor(
            displayName: "Ghostty",
            bundleIdentifier: "com.mitchellh.ghostty",
            aliases: ["ghostty"]
        ),
        TerminalAppDescriptor(
            displayName: "Terminal",
            bundleIdentifier: "com.apple.Terminal",
            aliases: ["terminal", "apple_terminal"]
        ),
        TerminalAppDescriptor(
            displayName: "Warp",
            bundleIdentifier: "dev.warp.Warp-Stable",
            aliases: ["warp", "warpterminal"]
        ),
        TerminalAppDescriptor(
            displayName: "WezTerm",
            bundleIdentifier: "com.github.wez.wezterm",
            aliases: ["wezterm"]
        ),
        TerminalAppDescriptor(
            displayName: "Codex.app",
            bundleIdentifier: "com.openai.codex",
            aliases: ["codex.app"]
        ),
        TerminalAppDescriptor(
            displayName: AntigravityRuntime.desktopAppName,
            bundleIdentifier: AntigravityRuntime.desktopBundleIdentifier,
            aliases: ["antigravity", "antigravity.app"]
        ),
        TerminalAppDescriptor(
            displayName: AntigravityRuntime.ideAppName,
            bundleIdentifier: AntigravityRuntime.ideBundleIdentifier,
            aliases: ["antigravity ide", "antigravity-ide"]
        ),
        TerminalAppDescriptor(
            displayName: "OpenCode.app",
            bundleIdentifier: "ai.opencode.desktop",
            aliases: ["opencode.app", "opencode desktop"]
        ),
        TerminalAppDescriptor(
            displayName: "Claude.app",
            bundleIdentifier: "com.anthropic.claudefordesktop",
            aliases: ["claude.app"]
        ),
        TerminalAppDescriptor(
            displayName: "Kaku",
            bundleIdentifier: "fun.tw93.kaku",
            aliases: ["kaku"]
        ),
        TerminalAppDescriptor(
            displayName: "Cursor",
            bundleIdentifier: "com.todesktop.230313mzl4w4u92",
            aliases: ["cursor"]
        ),
        TerminalAppDescriptor(
            displayName: "VS Code",
            bundleIdentifier: "com.microsoft.VSCode",
            aliases: ["vscode", "code", "visual studio code"]
        ),
        TerminalAppDescriptor(
            displayName: "VS Code Insiders",
            bundleIdentifier: "com.microsoft.VSCodeInsiders",
            aliases: ["vscode-insiders", "code-insiders"]
        ),
        TerminalAppDescriptor(
            displayName: "Windsurf",
            bundleIdentifier: "com.exafunction.windsurf",
            aliases: ["windsurf"]
        ),
        TerminalAppDescriptor(
            displayName: "Trae",
            bundleIdentifier: "com.trae.app",
            aliases: ["trae", "trae cn", "trae-cn", "traecn"],
            alternateBundleIdentifiers: ["cn.trae.app"],
            preferredBundleIdentifiersByAlias: [
                "trae": "com.trae.app",
                "trae cn": "cn.trae.app",
                "trae-cn": "cn.trae.app",
                "traecn": "cn.trae.app",
            ]
        ),
        TerminalAppDescriptor(
            displayName: "Qoder",
            bundleIdentifier: "com.qoder.app",
            aliases: ["qoder"],
            alternateBundleIdentifiers: ["com.qoder.qoder"]
        ),
        TerminalAppDescriptor(
            displayName: "Zed",
            bundleIdentifier: "dev.zed.Zed",
            aliases: ["zed"],
            alternateBundleIdentifiers: ["dev.zed.Zed-Preview"]
        ),
        TerminalAppDescriptor(
            displayName: "Conductor",
            bundleIdentifier: "com.conductor.app",
            aliases: ["conductor"]
        ),
        TerminalAppDescriptor(
            displayName: "T3 Code",
            bundleIdentifier: "com.t3tools.t3code",
            aliases: ["t3 code", "t3code", "t3 code (beta)", "t3 code (nightly)"]
        ),
        TerminalAppDescriptor(
            displayName: "IntelliJ IDEA",
            bundleIdentifier: "com.jetbrains.intellij",
            aliases: ["intellij", "idea"]
        ),
        TerminalAppDescriptor(
            displayName: "WebStorm",
            bundleIdentifier: "com.jetbrains.WebStorm",
            aliases: ["webstorm"]
        ),
        TerminalAppDescriptor(
            displayName: "PyCharm",
            bundleIdentifier: "com.jetbrains.pycharm",
            aliases: ["pycharm"]
        ),
        TerminalAppDescriptor(
            displayName: "GoLand",
            bundleIdentifier: "com.jetbrains.goland",
            aliases: ["goland"]
        ),
        TerminalAppDescriptor(
            displayName: "CLion",
            bundleIdentifier: "com.jetbrains.CLion",
            aliases: ["clion"]
        ),
        TerminalAppDescriptor(
            displayName: "RubyMine",
            bundleIdentifier: "com.jetbrains.rubymine",
            aliases: ["rubymine"]
        ),
        TerminalAppDescriptor(
            displayName: "PhpStorm",
            bundleIdentifier: "com.jetbrains.PhpStorm",
            aliases: ["phpstorm"]
        ),
        TerminalAppDescriptor(
            displayName: "Rider",
            bundleIdentifier: "com.jetbrains.rider",
            aliases: ["rider"]
        ),
        TerminalAppDescriptor(
            displayName: "RustRover",
            bundleIdentifier: "com.jetbrains.rustrover",
            aliases: ["rustrover"]
        ),
    ]

    /// Bundle identifiers of JetBrains IDEs.
    static let jetbrainsBundleIDs: Set<String> = Set(
        knownApps
            .filter { $0.bundleIdentifier.hasPrefix("com.jetbrains.") }
            .map(\.bundleIdentifier)
    )

    /// Bundle identifiers of VS Code family editors. Derived from
    /// `vscodeFamilyCLI` so the two maps cannot drift.
    static let vscodeFamilyBundleIDs: Set<String> = Set(vscodeFamilyCLI.keys)

    /// Bundle identifiers of standalone desktop agent apps that should not be
    /// activated as Zellij terminal parents.
    private static let nonTerminalDesktopAgentBundleIDs: Set<String> = [
        "com.openai.codex",
        AntigravityRuntime.desktopBundleIdentifier,
        "ai.opencode.desktop",
        "com.anthropic.claudefordesktop",
        "com.t3tools.t3code",
    ]

    /// Bundle identifiers of terminals and IDEs that can host Zellij,
    /// derived from `knownApps` so it stays in sync automatically.
    static let zellijParentTerminals = knownApps
        .map(\.bundleIdentifier)
        .filter { !nonTerminalDesktopAgentBundleIDs.contains($0) }

    // MARK: - VS Code family (VS Code, Insiders, Cursor, Windsurf, Trae, Qoder)

    /// Maps bundle identifiers to the CLI command used to open a workspace.
    /// Single source of truth — `vscodeFamilyBundleIDs` is derived from these
    /// keys, so adding a fork here automatically routes its activation case.
    private static let vscodeFamilyCLI: [String: String] = [
        "com.microsoft.VSCode": "code",
        "com.microsoft.VSCodeInsiders": "code-insiders",
        "com.todesktop.230313mzl4w4u92": "cursor",
        "com.exafunction.windsurf": "windsurf",
        "com.trae.app": "trae",
        "cn.trae.app": "trae",
        "com.qoder.qoder": "qoder",
        "com.qoder.app": "qoder",
    ]

    func jumpToVSCodeFamilyWorkspace(_ workspacePath: String, bundleIdentifier: String) -> Bool {
        guard let cli = Self.vscodeFamilyCLI[bundleIdentifier] else {
            return false
        }
        return processRunner(cli, ["-r", workspacePath])
    }

    // MARK: - JetBrains IDE family

    /// Maps bundle identifiers to the CLI launcher script name (typically in
    /// `/usr/local/bin/` or `~/Library/Application Support/JetBrains/Toolbox/scripts/`).
    private static let jetbrainsCLI: [String: String] = [
        "com.jetbrains.intellij": "idea",
        "com.jetbrains.WebStorm": "webstorm",
        "com.jetbrains.pycharm": "pycharm",
        "com.jetbrains.goland": "goland",
        "com.jetbrains.CLion": "clion",
        "com.jetbrains.rubymine": "rubymine",
        "com.jetbrains.PhpStorm": "phpstorm",
        "com.jetbrains.rider": "rider",
        "com.jetbrains.rustrover": "rustrover",
    ]

    func jumpToJetBrainsProject(_ projectPath: String, bundleIdentifier: String) -> Bool {
        guard let cli = Self.jetbrainsCLI[bundleIdentifier] else {
            return false
        }
        return processRunner(cli, [projectPath])
    }

    // MARK: - Resolving a name

    func resolveTerminalApp(preferredName: String) -> TerminalAppDescriptor? {
        let normalized = normalizeTerminalAppName(preferredName)

        // nil for a name we don't know lets jump() fall through to the Finder
        // cwd fallback. Never guess an installed terminal: that opened Ghostty
        // for sessions that had nothing to do with it.
        return Self.knownApps.first { descriptor in
            descriptor.displayName.lowercased() == normalized || descriptor.aliases.contains(normalized)
        }
    }

    /// Whether the app has its own handling here, or is the "Unknown" placeholder.
    static func isKnown(_ name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return name == "unknown" || knownApps.contains { $0.displayName.lowercased() == name || $0.aliases.contains(name) }
    }

    /// A host app named by the hook's process-ancestry fallback rather than a terminal we integrate with.
    func unrecognizedHostAppName(_ preferredName: String) -> String? {
        let normalized = normalizeTerminalAppName(preferredName)
        guard !normalized.isEmpty, normalized != "zellij", !Self.isKnown(preferredName) else { return nil }
        return preferredName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func normalizeTerminalAppName(_ preferredName: String) -> String {
        preferredName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    func preferredBundleIdentifierForAlias(
        for descriptor: TerminalAppDescriptor,
        normalizedPreferredName: String
    ) -> String? {
        if let aliasSpecific = descriptor.preferredBundleIdentifiersByAlias[normalizedPreferredName] {
            return aliasSpecific
        }
        if descriptor.displayName.lowercased() == normalizedPreferredName {
            return descriptor.bundleIdentifier
        }
        return nil
    }

    func resolveBundleIdentifier(
        for descriptor: TerminalAppDescriptor,
        preferredBundleIdentifier: String?
    ) -> String {
        if let preferredBundleIdentifier, appRunningChecker(preferredBundleIdentifier) {
            return preferredBundleIdentifier
        }
        if let preferredBundleIdentifier, applicationResolver(preferredBundleIdentifier) != nil {
            return preferredBundleIdentifier
        }
        if let running = descriptor.allBundleIdentifiers.first(where: appRunningChecker) {
            return running
        }
        if let installed = descriptor.allBundleIdentifiers.first(where: { applicationResolver($0) != nil }) {
            return installed
        }
        return preferredBundleIdentifier ?? descriptor.bundleIdentifier
    }
}
