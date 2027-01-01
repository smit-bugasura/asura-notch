import Foundation

public struct GrokHookInstallationStatus: Equatable, Sendable {
    public var grokDirectory: URL
    public var hooksDirectory: URL
    public var hooksURL: URL
    public var manifestURL: URL
    public var hooksBinaryURL: URL?
    public var managedHooksPresent: Bool
    public var manifest: GrokHookInstallerManifest?

    public init(
        grokDirectory: URL,
        hooksDirectory: URL,
        hooksURL: URL,
        manifestURL: URL,
        hooksBinaryURL: URL?,
        managedHooksPresent: Bool,
        manifest: GrokHookInstallerManifest?
    ) {
        self.grokDirectory = grokDirectory
        self.hooksDirectory = hooksDirectory
        self.hooksURL = hooksURL
        self.manifestURL = manifestURL
        self.hooksBinaryURL = hooksBinaryURL
        self.managedHooksPresent = managedHooksPresent
        self.manifest = manifest
    }
}

public final class GrokHookInstallationManager: @unchecked Sendable {
    public let grokDirectory: URL
    public let managedHooksBinaryURL: URL
    private let fileManager: FileManager

    public init(
        grokDirectory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".grok", isDirectory: true),
        managedHooksBinaryURL: URL = ManagedHooksBinary.defaultURL(),
        fileManager: FileManager = .default
    ) {
        self.grokDirectory = grokDirectory
        self.managedHooksBinaryURL = managedHooksBinaryURL.standardizedFileURL
        self.fileManager = fileManager
    }

    public var hooksDirectory: URL {
        grokDirectory.appendingPathComponent("hooks", isDirectory: true)
    }

    public var hooksURL: URL {
        hooksDirectory.appendingPathComponent(GrokHookInstaller.managedHooksFileName)
    }

    public var manifestURL: URL {
        grokDirectory.appendingPathComponent(GrokHookInstallerManifest.fileName)
    }

    public func status(hooksBinaryURL: URL? = nil) throws -> GrokHookInstallationStatus {
        let resolvedBinaryURL = HookConfigFile.hooksBinary(
            explicit: hooksBinaryURL,
            managed: managedHooksBinaryURL,
            fileManager: fileManager
        )
        let hooksData = try? Data(contentsOf: hooksURL)
        // Corrupt/partial manifests must not block status reads — treat as absent.
        let manifest = try? HookConfigFile.loadManifest(GrokHookInstallerManifest.self, at: manifestURL, fileManager: fileManager)
        let managedCommand = manifest?.hookCommand
            ?? resolvedBinaryURL.map { GrokHookInstaller.hookCommand(for: $0.path) }

        return GrokHookInstallationStatus(
            grokDirectory: grokDirectory,
            hooksDirectory: hooksDirectory,
            hooksURL: hooksURL,
            manifestURL: manifestURL,
            hooksBinaryURL: resolvedBinaryURL,
            managedHooksPresent: GrokHookInstaller.managedHooksPresent(
                in: hooksData,
                managedCommand: managedCommand
            ),
            manifest: manifest
        )
    }

    @discardableResult
    public func install(hooksBinaryURL: URL) throws -> GrokHookInstallationStatus {
        try fileManager.createDirectory(at: hooksDirectory, withIntermediateDirectories: true)

        let installedBinaryURL = try ManagedHooksBinary.install(
            from: hooksBinaryURL,
            to: managedHooksBinaryURL,
            fileManager: fileManager
        )
        let command = GrokHookInstaller.hookCommand(for: installedBinaryURL.path)
        let existingData = try? Data(contentsOf: hooksURL)
        let mutation = try GrokHookInstaller.installHooksJSON(
            existingData: existingData,
            hookCommand: command
        )

        if mutation.changed {
            if fileManager.fileExists(atPath: hooksURL.path) {
                try HookConfigFile.backUp(hooksURL, fileManager: fileManager)
            }
            if let contents = mutation.contents {
                try contents.write(to: hooksURL, options: .atomic)
            }
        }

        // Rewrite manifest whenever the command changes or the previous
        // file was missing/corrupt (loadManifest returns nil in both cases).
        let previousManifest = try? HookConfigFile.loadManifest(GrokHookInstallerManifest.self, at: manifestURL, fileManager: fileManager)
        if previousManifest?.hookCommand != command {
            let manifest = GrokHookInstallerManifest(hookCommand: command)
            try HookConfigFile.writeManifest(manifest, to: manifestURL)
        }

        return try status(hooksBinaryURL: installedBinaryURL)
    }

    @discardableResult
    public func uninstall() throws -> GrokHookInstallationStatus {
        if fileManager.fileExists(atPath: hooksURL.path) {
            let existingData = try? Data(contentsOf: hooksURL)
            guard GrokHookInstaller.isAsuraNotchOwnedManagedFile(existingData) else {
                throw GrokHookInstallerError.managedFileNotOwnedByAsuraNotch
            }
            try HookConfigFile.backUp(hooksURL, fileManager: fileManager)
            try fileManager.removeItem(at: hooksURL)
        }

        if fileManager.fileExists(atPath: manifestURL.path) {
            try fileManager.removeItem(at: manifestURL)
        }

        return try status()
    }
}
