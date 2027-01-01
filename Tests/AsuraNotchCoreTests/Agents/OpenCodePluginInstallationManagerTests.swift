import Foundation
import Testing
@testable import AsuraNotchCore

struct OpenCodePluginInstallationManagerTests {
    @Test
    func statusDetectsOutdatedManagedPlugin() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let manager = OpenCodePluginInstallationManager(openCodeConfigDirectory: directory)
        let currentPlugin = Data("current plugin".utf8)
        let installed = try manager.install(pluginSourceData: currentPlugin)

        #expect(installed.isCurrent)

        let updatedPlugin = Data("updated plugin".utf8)
        let outdated = try manager.status(expectedPluginData: updatedPlugin)

        #expect(outdated.isInstalled)
        #expect(!outdated.isCurrent)
    }

    @Test
    func statusDoesNotAssumePluginIsCurrentWithoutExpectedData() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let manager = OpenCodePluginInstallationManager(openCodeConfigDirectory: directory)
        _ = try manager.install(pluginSourceData: Data("plugin".utf8))

        #expect(!(try manager.status()).isCurrent)
    }

    @Test
    func aConfigWithCommentsKeepsItsSettings() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let config = directory.appendingPathComponent("config.json")
        try Data("""
        {
          // my model
          "model": "anthropic/claude",
          "server": { "url": "http://localhost:1234", },
          "plugin": ["other-plugin", ["with-options", { "a": 1 }]],
        }
        """.utf8).write(to: config)

        let manager = OpenCodePluginInstallationManager(openCodeConfigDirectory: directory)
        #expect(try manager.install(pluginSourceData: Data("plugin".utf8)).isInstalled)
        func read() throws -> [String: Any] {
            try #require(JSONSerialization.jsonObject(with: Data(contentsOf: config)) as? [String: Any])
        }
        #expect(try read()["model"] as? String == "anthropic/claude")
        #expect(try (read()["server"] as? [String: String])?["url"] == "http://localhost:1234")
        #expect(try (read()["plugin"] as? [Any])?.count == 3)

        #expect(try !manager.uninstall().isInstalled)
        #expect(try (read()["plugin"] as? [Any])?.count == 2)
    }

    @Test
    func aBrokenConfigIsLeftAlone() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let config = directory.appendingPathComponent("config.json")
        let broken = Data("{ \"model\": \"x\" ".utf8)
        try broken.write(to: config)

        let manager = OpenCodePluginInstallationManager(openCodeConfigDirectory: directory)
        #expect(throws: (any Error).self) { try manager.install(pluginSourceData: Data("plugin".utf8)) }
        #expect(try Data(contentsOf: config) == broken)
        #expect(try !manager.status().pluginFilePresent)
    }
}
