import Foundation

public struct HermesHookInstallationStatus: Codable, Equatable, Sendable {
    public var hermesDirectory: URL
    public var configURL: URL
    public var manifestURL: URL
    public var hooksBinaryURL: URL?
    public var managedHooksPresent: Bool
    public var manifest: HermesHookInstallationManifest?

    public init(
        hermesDirectory: URL,
        configURL: URL,
        manifestURL: URL,
        hooksBinaryURL: URL?,
        managedHooksPresent: Bool,
        manifest: HermesHookInstallationManifest?
    ) {
        self.hermesDirectory = hermesDirectory
        self.configURL = configURL
        self.manifestURL = manifestURL
        self.hooksBinaryURL = hooksBinaryURL
        self.managedHooksPresent = managedHooksPresent
        self.manifest = manifest
    }
}

public final class HermesHookInstallationManager: @unchecked Sendable {
    public let hermesDirectory: URL
    public let managedHooksBinaryURL: URL
    private let fileManager: FileManager

    public init(
        hermesDirectory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".hermes", isDirectory: true),
        managedHooksBinaryURL: URL = ManagedHooksBinary.defaultURL(),
        fileManager: FileManager = .default
    ) {
        self.hermesDirectory = hermesDirectory
        self.managedHooksBinaryURL = managedHooksBinaryURL.standardizedFileURL
        self.fileManager = fileManager
    }

    public func status(hooksBinaryURL: URL? = nil) throws -> HermesHookInstallationStatus {
        let configURL = hermesDirectory.appendingPathComponent("config.yaml")
        let manifestURL = hermesDirectory.appendingPathComponent(HermesHookInstallationManifest.fileName)
        let resolvedBinaryURL = HookConfigFile.hooksBinary(
            explicit: hooksBinaryURL,
            managed: managedHooksBinaryURL,
            fileManager: fileManager
        )
        let configData = try? Data(contentsOf: configURL)
        let manifest = try HookConfigFile.loadManifest(HermesHookInstallationManifest.self, at: manifestURL, fileManager: fileManager)
        let managedHooksPresent = try HermesHookInstaller.configYAMLHasAsuraNotchHooks(existingData: configData)

        return HermesHookInstallationStatus(
            hermesDirectory: hermesDirectory,
            configURL: configURL,
            manifestURL: manifestURL,
            hooksBinaryURL: resolvedBinaryURL,
            managedHooksPresent: managedHooksPresent,
            manifest: manifest
        )
    }

    @discardableResult
    public func install(hooksBinaryURL: URL) throws -> HermesHookInstallationStatus {
        try fileManager.createDirectory(at: hermesDirectory, withIntermediateDirectories: true)

        let configURL = hermesDirectory.appendingPathComponent("config.yaml")
        let manifestURL = hermesDirectory.appendingPathComponent(HermesHookInstallationManifest.fileName)
        let existingConfig = try? Data(contentsOf: configURL)
        let installedBinaryURL = try ManagedHooksBinary.install(
            from: hooksBinaryURL,
            to: managedHooksBinaryURL,
            fileManager: fileManager
        )
        let command = HermesHookInstaller.hookCommand(for: installedBinaryURL.path)
        let mutation = try HermesHookInstaller.installConfigYAML(
            existingData: existingConfig,
            hookCommand: command
        )

        if mutation.changed, fileManager.fileExists(atPath: configURL.path) {
            try HookConfigFile.backUp(configURL, fileManager: fileManager)
        }

        if let contents = mutation.contents {
            try contents.write(to: configURL, options: .atomic)
        }

        let manifest = HermesHookInstallationManifest(hookCommand: command)
        try HookConfigFile.writeManifest(manifest, to: manifestURL)

        return try status(hooksBinaryURL: installedBinaryURL)
    }

    @discardableResult
    public func uninstall() throws -> HermesHookInstallationStatus {
        let configURL = hermesDirectory.appendingPathComponent("config.yaml")
        let manifestURL = hermesDirectory.appendingPathComponent(HermesHookInstallationManifest.fileName)
        let manifest = try HookConfigFile.loadManifest(HermesHookInstallationManifest.self, at: manifestURL, fileManager: fileManager)
        let existingConfig = try? Data(contentsOf: configURL)
        let mutation = try HermesHookInstaller.uninstallConfigYAML(
            existingData: existingConfig,
            managedCommand: manifest?.hookCommand
        )

        if mutation.changed, fileManager.fileExists(atPath: configURL.path) {
            try HookConfigFile.backUp(configURL, fileManager: fileManager)
        }

        if let contents = mutation.contents {
            try contents.write(to: configURL, options: .atomic)
        } else if mutation.changed, fileManager.fileExists(atPath: configURL.path) {
            // The file held nothing but the managed hooks block — uninstall
            // removed the whole config. Leaving the file in place would keep
            // `status()` reporting the hooks as installed.
            try fileManager.removeItem(at: configURL)
        }

        if fileManager.fileExists(atPath: manifestURL.path) {
            try fileManager.removeItem(at: manifestURL)
        }

        return try status()
    }
}
