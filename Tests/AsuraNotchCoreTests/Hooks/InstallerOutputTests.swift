import Foundation
import Testing
@testable import AsuraNotchCore

/// Pins the exact text the installers write into other tools' config folders,
/// with the backups and manifests. Everything happens in a temporary folder.
struct InstallerOutputTests {
    private static let userHook = [#""command" : "echo mine""#, #""type" : "command""#]

    // MARK: - Gemini

    @Test
    func geminiKeepsUserSettings() throws {
        let folder = try ConfigFolder()
        defer { folder.remove() }
        let original = #"{"theme":"dark","hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"echo mine"}]}]}}"#
        try folder.write(original, to: "settings.json")
        let manager = GeminiHookInstallationManager(geminiDirectory: folder.config, managedHooksBinaryURL: folder.binary)

        #expect(try !manager.status().managedHooksPresent)
        #expect(try manager.install(hooksBinaryURL: folder.sourceBinary).managedHooksPresent)
        let installed = geminiSettings(userGroups: [group(Self.userHook)], tail: ",\n  \"theme\" : \"dark\"")
        let manifest = simpleManifest("BIN --source gemini")
        #expect(try folder.takeFiles() == [
            "settings.json": installed,
            "settings.json.backup.DATE": original,
            "asura-notch-gemini-hooks-install.json": manifest,
        ])
        try folder.expectOnlyTheHelperInBin()

        try manager.install(hooksBinaryURL: folder.sourceBinary)
        #expect(try folder.takeFiles() == [
            "settings.json": installed,
            "asura-notch-gemini-hooks-install.json": manifest,
        ])

        #expect(try !manager.uninstall().managedHooksPresent)
        #expect(try folder.takeFiles() == [
            "settings.json": hooksFile([("SessionStart", [group(Self.userHook)])], tail: ",\n  \"theme\" : \"dark\""),
            "settings.json.backup.DATE": installed,
        ])
    }

    @Test
    func geminiRemovesAFileItMadeItself() throws {
        let folder = try ConfigFolder()
        defer { folder.remove() }
        let manager = GeminiHookInstallationManager(geminiDirectory: folder.config, managedHooksBinaryURL: folder.binary)
        let installed = geminiSettings(userGroups: [], tail: "")

        try manager.install(hooksBinaryURL: folder.sourceBinary)
        #expect(try folder.takeFiles() == [
            "settings.json": installed,
            "asura-notch-gemini-hooks-install.json": simpleManifest("BIN --source gemini"),
        ])
        try manager.uninstall()
        #expect(try folder.takeFiles() == ["settings.json.backup.DATE": installed])
    }

    private func geminiSettings(userGroups: [String], tail: String) -> String {
        let managed = group(
            [#""command" : "BIN --source gemini""#, #""name" : "Asura Notch""#, #""type" : "command""#],
            matcher: "*"
        )
        return hooksFile([
            ("AfterAgent", [managed]),
            ("BeforeAgent", [managed]),
            ("Notification", [managed]),
            ("SessionEnd", [managed]),
            ("SessionStart", userGroups + [managed]),
        ], tail: tail)
    }

    // MARK: - Kimi

    @Test
    func kimiKeepsUserConfig() throws {
        let folder = try ConfigFolder()
        defer { folder.remove() }
        let userPart = """
        model = "k2"

        [[hooks]]
        event = "Stop"
        command = "echo mine"

        """
        let original = "hooks = []\n" + userPart
        try folder.write(original, to: "config.toml")
        let manager = KimiHookInstallationManager(kimiDirectory: folder.config, managedHooksBinaryURL: folder.binary)

        #expect(try !manager.status().managedHooksPresent)
        #expect(try manager.install(hooksBinaryURL: folder.sourceBinary).managedHooksPresent)
        let installed = userPart + "\n" + Self.kimiBlocks
        let manifest = simpleManifest("BIN --source kimi")
        #expect(try folder.takeFiles() == [
            "config.toml": installed,
            "config.toml.backup.DATE": original,
            "asura-notch-kimi-hooks-install.json": manifest,
        ])
        try folder.expectOnlyTheHelperInBin()

        try manager.install(hooksBinaryURL: folder.sourceBinary)
        #expect(try folder.takeFiles() == [
            "config.toml": installed,
            "asura-notch-kimi-hooks-install.json": manifest,
        ])

        #expect(try !manager.uninstall().managedHooksPresent)
        #expect(try folder.takeFiles() == [
            "config.toml": userPart,
            "config.toml.backup.DATE": installed,
        ])
    }

    @Test
    func kimiRemovesAFileItMadeItself() throws {
        let folder = try ConfigFolder()
        defer { folder.remove() }
        let manager = KimiHookInstallationManager(kimiDirectory: folder.config, managedHooksBinaryURL: folder.binary)

        try manager.install(hooksBinaryURL: folder.sourceBinary)
        #expect(try folder.takeFiles() == [
            "config.toml": Self.kimiBlocks,
            "asura-notch-kimi-hooks-install.json": simpleManifest("BIN --source kimi"),
        ])
        try manager.uninstall()
        #expect(try folder.takeFiles() == ["config.toml.backup.DATE": Self.kimiBlocks])
    }

    private static let kimiBlocks = """
    # asura-notch: managed hook — do not edit
    [[hooks]]
    event = "SessionStart"
    matcher = "startup|resume"
    command = "BIN --source kimi"
    timeout = 45

    # asura-notch: managed hook — do not edit
    [[hooks]]
    event = "UserPromptSubmit"
    command = "BIN --source kimi"
    timeout = 45

    # asura-notch: managed hook — do not edit
    [[hooks]]
    event = "Stop"
    command = "BIN --source kimi"
    timeout = 45

    # asura-notch: managed hook — do not edit
    [[hooks]]
    event = "Notification"
    command = "BIN --source kimi"
    timeout = 45

    # asura-notch: managed hook — do not edit
    [[hooks]]
    event = "PreToolUse"
    command = "BIN --source kimi"
    timeout = 45

    # asura-notch: managed hook — do not edit
    [[hooks]]
    event = "PostToolUse"
    command = "BIN --source kimi"
    timeout = 45


    """

    // MARK: - Codex

    @Test
    func codexKeepsUserHooksAndConfig() throws {
        let folder = try ConfigFolder()
        defer { folder.remove() }
        let originalHooks = #"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo mine"}]}]}}"#
        let originalConfig = "model = \"o3\"\n"
        try folder.write(originalHooks, to: "hooks.json")
        try folder.write(originalConfig, to: "config.toml")
        let manager = codexManager(folder)

        #expect(try manager.install(hooksBinaryURL: folder.sourceBinary).managedHooksPresent)
        let installedHooks = codexHooks(userGroups: [group(Self.userHook)])
        let installedConfig = "model = \"o3\"\n\n[features]\nhooks = true"
        #expect(try folder.takeFiles() == [
            "hooks.json": installedHooks,
            "hooks.json.backup.DATE": originalHooks,
            "config.toml": installedConfig,
            "config.toml.backup.DATE": originalConfig,
            "asura-notch-install.json": codexManifest(enabledFeature: true),
        ])
        try folder.expectOnlyTheHelperInBin()

        // The second install finds the feature already on and records that.
        try manager.install(hooksBinaryURL: folder.sourceBinary)
        #expect(try folder.takeFiles() == [
            "hooks.json": installedHooks,
            "config.toml": installedConfig,
            "asura-notch-install.json": codexManifest(enabledFeature: false),
        ])

        try manager.uninstall()
        #expect(try folder.takeFiles() == [
            "hooks.json": hooksFile([("Stop", [group(Self.userHook)])]),
            "hooks.json.backup.DATE": installedHooks,
            "config.toml": installedConfig,
        ])
    }

    @Test
    func codexTurnsOffTheFeatureItTurnedOn() throws {
        let folder = try ConfigFolder()
        defer { folder.remove() }
        try folder.write("model = \"o3\"\n", to: "config.toml")
        let manager = codexManager(folder)
        let installedHooks = codexHooks(userGroups: [])

        try manager.install(hooksBinaryURL: folder.sourceBinary)
        #expect(try folder.takeFiles()["hooks.json"] == installedHooks)
        #expect(try !manager.uninstall().managedHooksPresent)
        #expect(try folder.takeFiles() == [
            "hooks.json.backup.DATE": installedHooks,
            "config.toml": "model = \"o3\"\n",
            "config.toml.backup.DATE": "model = \"o3\"\n\n[features]\nhooks = true",
        ])
    }

    private func codexManager(_ folder: ConfigFolder) -> CodexHookInstallationManager {
        CodexHookInstallationManager(
            codexDirectory: folder.config,
            managedHooksBinaryURL: folder.binary,
            featureKeyProvider: { .current }
        )
    }

    private func codexHooks(userGroups: [String]) -> String {
        let managed = [#""command" : "BIN""#, #""timeout" : 45"#, #""type" : "command""#]
        return hooksFile([
            ("PermissionRequest", [group([#""command" : "BIN""#, #""timeout" : 3600"#, #""type" : "command""#])]),
            ("SessionStart", [group(managed, matcher: "startup|resume")]),
            ("Stop", userGroups + [group(managed)]),
            ("UserPromptSubmit", [group(managed)]),
        ])
    }

    private func codexManifest(enabledFeature: Bool) -> String {
        """
        {
          "enabledCodexHooksFeature" : \(enabledFeature),
          "hookCommand" : "BIN",
          "installedAt" : "DATE"
        }
        """
    }

    // MARK: - Claude Code forks

    @Test(arguments: ["qoder", "qwen", "factory", "codebuddy"])
    func claudeForkKeepsUserSettings(source: String) throws {
        let folder = try ConfigFolder()
        defer { folder.remove() }
        let original = #"{"model":"opus","hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo mine"}]}]}}"#
        try folder.write(original, to: "settings.json")
        // An old Open Island manifest is replaced by ours.
        try folder.write(
            #"{"hookCommand":"old --source \#(source)","installedAt":"2026-01-01T00:00:00Z"}"#,
            to: "open-island-claude-hooks-install.json"
        )
        let manager = ClaudeHookInstallationManager(
            claudeDirectory: folder.config,
            managedHooksBinaryURL: folder.binary,
            hookSource: source
        )

        #expect(try !manager.status().managedHooksPresent)
        #expect(try manager.install(hooksBinaryURL: folder.sourceBinary).managedHooksPresent)
        let plain = group([#""command" : "BIN --source \#(source)""#, #""type" : "command""#])
        let matched = group([#""command" : "BIN --source \#(source)""#, #""type" : "command""#], matcher: "*")
        let permission = group(
            [#""command" : "BIN --source \#(source)""#, #""timeout" : 86400"#, #""type" : "command""#],
            matcher: "*"
        )
        let tail = ",\n  \"model\" : \"opus\""
        let installed = hooksFile([
            ("Notification", [matched]),
            ("PermissionDenied", [matched]),
            ("PermissionRequest", [permission]),
            ("PostToolUse", [matched]),
            ("PostToolUseFailure", [matched]),
            ("PreCompact", [plain]),
            ("PreToolUse", [matched]),
            ("SessionEnd", [plain]),
            ("SessionStart", [plain]),
            ("Stop", [group(Self.userHook), plain]),
            ("StopFailure", [plain]),
            ("SubagentStart", [plain]),
            ("SubagentStop", [plain]),
            ("UserPromptSubmit", [plain]),
        ], tail: tail)
        let manifest = simpleManifest("BIN --source \(source)")
        #expect(try folder.takeFiles() == [
            "settings.json": installed,
            "settings.json.backup.DATE": original,
            "asura-notch-claude-hooks-install.json": manifest,
        ])
        try folder.expectOnlyTheHelperInBin()

        try manager.install(hooksBinaryURL: folder.sourceBinary)
        #expect(try folder.takeFiles() == [
            "settings.json": installed,
            "asura-notch-claude-hooks-install.json": manifest,
        ])

        #expect(try !manager.uninstall().managedHooksPresent)
        #expect(try folder.takeFiles() == [
            "settings.json": hooksFile([("Stop", [group(Self.userHook)])], tail: tail),
            "settings.json.backup.DATE": installed,
        ])
    }

    // MARK: - Expected text

    /// One hook group, indented as it appears inside `hooksFile`.
    private func group(_ hookLines: [String], matcher: String? = nil) -> String {
        let hook = hookLines.map { "            \($0)" }.joined(separator: ",\n")
        let end = matcher.map { ",\n        \"matcher\" : \"\($0)\"" } ?? ""
        return "      {\n        \"hooks\" : [\n          {\n\(hook)\n          }\n        ]\(end)\n      }"
    }

    private func hooksFile(_ events: [(name: String, groups: [String])], tail: String = "") -> String {
        let text = events.map { event in
            let groups = event.groups.joined(separator: ",\n")
            return "    \"\(event.name)\" : [\n\(groups)\n    ]"
        }.joined(separator: ",\n")
        return "{\n  \"hooks\" : {\n\(text)\n  }\(tail)\n}"
    }

    private func simpleManifest(_ command: String) -> String {
        "{\n  \"hookCommand\" : \"\(command)\",\n  \"installedAt\" : \"DATE\"\n}"
    }
}

/// A throwaway config folder with a fake helper binary beside it.
private struct ConfigFolder {
    let root: URL
    let config: URL
    let sourceBinary: URL
    let binary: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("asura-notch-installer-output-\(UUID().uuidString)", isDirectory: true)
        config = root.appendingPathComponent("config", isDirectory: true)
        sourceBinary = root.appendingPathComponent("source-hooks")
        binary = root.appendingPathComponent("bin/AsuraNotchHooks")
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: sourceBinary)
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }

    func write(_ text: String, to name: String) throws {
        try Data(text.utf8).write(to: config.appendingPathComponent(name))
    }

    /// Every file in the folder, with the helper's quoted path as BIN and times as DATE.
    /// Backups are then deleted, so the next call shows only new ones.
    func takeFiles() throws -> [String: String] {
        let quotedBinary = "'\(binary.standardizedFileURL.path)'"
        var files: [String: String] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: config.path) {
            let url = config.appendingPathComponent(name)
            files[name.replacing(/\d{4}-\d\d-\d\dT\d\d-\d\d-\d\dZ/, with: "DATE")] = try String(contentsOf: url, encoding: .utf8)
                .replacingOccurrences(of: quotedBinary.replacingOccurrences(of: "/", with: "\\/"), with: "BIN")
                .replacingOccurrences(of: quotedBinary, with: "BIN")
                .replacing(/\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ/, with: "DATE")
            if name.contains(".backup.") {
                try FileManager.default.removeItem(at: url)
            }
        }
        return files
    }

    func expectOnlyTheHelperInBin() throws {
        let folder = binary.deletingLastPathComponent().path
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder) == ["AsuraNotchHooks"])
        let mode = try FileManager.default.attributesOfItem(atPath: binary.path)[.posixPermissions] as? Int
        #expect(mode == 0o755)
    }
}
