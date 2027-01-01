import Foundation

public struct OpenCodePluginInstallationStatus: Equatable, Sendable {
    public var openCodeConfigDirectory: URL
    public var pluginsDirectory: URL
    public var configURL: URL
    public var pluginFileURL: URL
    public var manifestURL: URL
    public var pluginFilePresent: Bool
    public var pluginRegistered: Bool
    public var pluginCurrent: Bool
    public var manifest: OpenCodePluginInstallerManifest?

    public var isInstalled: Bool {
        pluginFilePresent && pluginRegistered
    }

    public var isCurrent: Bool {
        isInstalled && pluginCurrent
    }

    public init(
        openCodeConfigDirectory: URL,
        pluginsDirectory: URL,
        configURL: URL,
        pluginFileURL: URL,
        manifestURL: URL,
        pluginFilePresent: Bool,
        pluginRegistered: Bool,
        pluginCurrent: Bool,
        manifest: OpenCodePluginInstallerManifest?
    ) {
        self.openCodeConfigDirectory = openCodeConfigDirectory
        self.pluginsDirectory = pluginsDirectory
        self.configURL = configURL
        self.pluginFileURL = pluginFileURL
        self.manifestURL = manifestURL
        self.pluginFilePresent = pluginFilePresent
        self.pluginRegistered = pluginRegistered
        self.pluginCurrent = pluginCurrent
        self.manifest = manifest
    }
}

public struct OpenCodePluginInstallerManifest: Equatable, Codable, Sendable {
    public static let fileName = "asura-notch-opencode-plugin-install.json"

    public var pluginPath: String
    public var installedAt: Date

    public init(pluginPath: String, installedAt: Date = .now) {
        self.pluginPath = pluginPath
        self.installedAt = installedAt
    }
}

public final class OpenCodePluginInstallationManager: @unchecked Sendable {
    public static let pluginFileName = "asura-notch.js"

    public let openCodeConfigDirectory: URL
    private let fileManager: FileManager

    public init(
        openCodeConfigDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/opencode", isDirectory: true),
        fileManager: FileManager = .default
    ) {
        self.openCodeConfigDirectory = openCodeConfigDirectory
        self.fileManager = fileManager
    }

    private var pluginsDirectory: URL {
        openCodeConfigDirectory.appendingPathComponent("plugins", isDirectory: true)
    }

    private var pluginFileURL: URL {
        pluginsDirectory.appendingPathComponent(Self.pluginFileName)
    }

    private var configURL: URL {
        openCodeConfigDirectory.appendingPathComponent("config.json")
    }

    private var manifestURL: URL {
        openCodeConfigDirectory.appendingPathComponent(OpenCodePluginInstallerManifest.fileName)
    }

    public func status(expectedPluginData: Data? = nil) throws -> OpenCodePluginInstallationStatus {
        let pluginPresent = fileManager.fileExists(atPath: pluginFileURL.path)
        let registered = isPluginRegistered()
        let pluginCurrent = expectedPluginData.map { (try? Data(contentsOf: pluginFileURL)) == $0 } ?? false
        let manifest = try HookConfigFile.loadManifest(
            OpenCodePluginInstallerManifest.self,
            at: manifestURL,
            fileManager: fileManager
        )

        return OpenCodePluginInstallationStatus(
            openCodeConfigDirectory: openCodeConfigDirectory,
            pluginsDirectory: pluginsDirectory,
            configURL: configURL,
            pluginFileURL: pluginFileURL,
            manifestURL: manifestURL,
            pluginFilePresent: pluginPresent,
            pluginRegistered: registered,
            pluginCurrent: pluginCurrent,
            manifest: manifest
        )
    }

    @discardableResult
    public func install(pluginSourceData: Data) throws -> OpenCodePluginInstallationStatus {
        try fileManager.createDirectory(at: pluginsDirectory, withIntermediateDirectories: true)

        // Register in config.json first: when it cannot be read, nothing is changed.
        try registerPluginInConfig()

        // Write the JS plugin file
        try pluginSourceData.write(to: pluginFileURL, options: .atomic)

        // Write manifest
        let manifest = OpenCodePluginInstallerManifest(pluginPath: pluginFileURL.path)
        try HookConfigFile.writeManifest(manifest, to: manifestURL)

        return try status(expectedPluginData: pluginSourceData)
    }

    @discardableResult
    public func uninstall() throws -> OpenCodePluginInstallationStatus {
        // Remove from config.json
        try unregisterPluginFromConfig()

        // Remove plugin file
        if fileManager.fileExists(atPath: pluginFileURL.path) {
            try fileManager.removeItem(at: pluginFileURL)
        }

        // Remove manifest
        if fileManager.fileExists(atPath: manifestURL.path) {
            try fileManager.removeItem(at: manifestURL)
        }

        return try status()
    }

    // MARK: - Config.json manipulation

    private func pluginFileReference() -> String {
        "file://\(pluginFileURL.path)"
    }

    /// OpenCode allows comments and trailing commas in this file. A file that cannot be
    /// read throws, so that it is never replaced by one without the user's settings.
    private func readConfig() throws -> [String: Any] {
        guard fileManager.fileExists(atPath: configURL.path) else { return [:] }
        let data = try Data(contentsOf: configURL)
        guard !data.isEmpty else { return [:] }
        guard let config = try JSONSerialization.jsonObject(with: data, options: .json5Allowed) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: configURL.path])
        }
        return config
    }

    /// Entries can also be a plugin with options, which are never ours.
    private func isOurs(_ plugin: Any) -> Bool {
        (plugin as? String)?.hasSuffix("/\(Self.pluginFileName)") == true
    }

    private func isPluginRegistered() -> Bool {
        guard let json = try? readConfig(),
              let plugins = json["plugin"] as? [Any] else {
            return false
        }

        return plugins.contains(where: isOurs)
    }

    private func registerPluginInConfig() throws {
        var json = try readConfig()
        var plugins = (json["plugin"] as? [Any]) ?? []

        // Remove any existing Asura Notch plugin references
        plugins.removeAll(where: isOurs)
        plugins.append(pluginFileReference())

        json["plugin"] = plugins

        if fileManager.fileExists(atPath: configURL.path) {
            try HookConfigFile.backUp(configURL, fileManager: fileManager)
        }

        try HookConfigFile.serialize(json).write(to: configURL, options: .atomic)
    }

    private func unregisterPluginFromConfig() throws {
        var json = try readConfig()
        guard var plugins = json["plugin"] as? [Any] else {
            return
        }

        let before = plugins.count
        plugins.removeAll(where: isOurs)

        guard plugins.count != before else {
            return
        }

        if fileManager.fileExists(atPath: configURL.path) {
            try HookConfigFile.backUp(configURL, fileManager: fileManager)
        }

        if plugins.isEmpty {
            json.removeValue(forKey: "plugin")
        } else {
            json["plugin"] = plugins
        }

        try HookConfigFile.serialize(json).write(to: configURL, options: .atomic)
    }
}
