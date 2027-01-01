import Foundation
import Testing
@testable import AsuraNotchCore

struct OpenIslandMigrationTests {
    /// An Open Island install is flagged for repair even though its files still exist,
    /// and the repair keeps the user's own hooks, settings and status line.
    @Test
    func oldInstallIsReplacedAndUserSettingsAreKept() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("asura-notch-migration-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let claude = root.appendingPathComponent(".claude", isDirectory: true)
        let oldBin = root.appendingPathComponent(".open-island/bin", isDirectory: true)
        try fm.createDirectory(at: claude, withIntermediateDirectories: true)
        try fm.createDirectory(at: oldBin, withIntermediateDirectories: true)

        let oldBinary = oldBin.appendingPathComponent("OpenIslandHooks")
        let oldScript = oldBin.appendingPathComponent("open-island-statusline")
        let oldDelegate = oldBin.appendingPathComponent("open-island-statusline-delegate")
        let newBinarySource = root.appendingPathComponent("source-hooks")
        for url in [oldBinary, oldScript, oldDelegate, newBinarySource] {
            try "#!/bin/sh\n".write(to: url, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }

        let settingsURL = claude.appendingPathComponent("settings.json")
        try JSONSerialization.data(withJSONObject: [
            "model": "opus",
            "hooks": ["Stop": [
                ["hooks": [["type": "command", "command": "'\(oldBinary.path)' --source claude"]]],
                ["hooks": [["type": "command", "command": "/usr/bin/true"]]],
            ]],
            "statusLine": ["type": "command", "command": oldScript.path],
            "_openIslandOriginalStatusLine": ["type": "command", "command": "echo mine"],
        ]).write(to: settingsURL)

        let newBinary = root.appendingPathComponent("AsuraNotch/bin/AsuraNotchHooks")
        let before = HookHealthCheck.checkClaude(claudeDirectory: claude, hooksBinaryURL: newBinarySource, managedHooksBinaryURL: newBinary)
        #expect(before.repairableIssues.contains(.staleCommandPath(recorded: oldBinary.path, configPath: settingsURL.path)))

        try ClaudeHookInstallationManager(claudeDirectory: claude, managedHooksBinaryURL: newBinary).install(hooksBinaryURL: newBinarySource)
        let statusLine = ClaudeStatusLineInstallationManager(
            claudeDirectory: claude,
            scriptDirectoryURL: root.appendingPathComponent(".asura-notch/bin", isDirectory: true),
            legacyScriptDirectoryURL: oldBin
        )
        #expect(try statusLine.status().managedStatusLineNeedsRepair)
        let after = try statusLine.install()
        #expect(!after.managedStatusLineNeedsRepair)
        #expect(after.managedStatusLineIsWrapper)
        #expect(!fm.fileExists(atPath: oldScript.path) && !fm.fileExists(atPath: oldDelegate.path))

        let text = try String(contentsOf: settingsURL, encoding: .utf8)
        #expect(!text.contains("OpenIsland") && !text.contains("_openIsland") && !text.contains("open-island"))
        let settings = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        #expect(settings["model"] as? String == "opus")
        #expect((settings["_asuraNotchOriginalStatusLine"] as? [String: Any])?["command"] as? String == "echo mine")
        let stop = try #require((settings["hooks"] as? [String: Any])?["Stop"] as? [[String: Any]])
        #expect(stop.count == 2)

        try statusLine.uninstall()
        let restored = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: settingsURL)) as? [String: Any])
        #expect((restored["statusLine"] as? [String: Any])?["command"] as? String == "echo mine")
    }
}
