import AppKit
import UniformTypeIdentifiers

/// Plays the notification sound: one of macOS's own, or a file the user added.
@MainActor
struct NotificationSoundService {
    private static let soundsDirectory = "/System/Library/Sounds"
    private static let defaultsKey = "notification.sound.name"
    /// Marks a saved name as one of the user's own files.
    private static let customPrefix = "custom:"
    static let defaultSoundName = "Bottle"
    nonisolated static let maximumDuration: TimeInterval = 15

    static var customSoundsDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "AsuraNotch/Sounds", directoryHint: .isDirectory)
    }

    /// A sound that is not held on to stops at once.
    private static var playing: NSSound?

    enum ImportError: LocalizedError {
        case unreadable, tooLong

        var errorDescription: String? {
            switch self {
            case .unreadable: LanguageManager.shared.t("settings.sound.unreadable")
            case .tooLong: LanguageManager.shared.t("settings.sound.tooLong", Int(maximumDuration))
            }
        }
    }

    /// Returns the list of available system sound names (without file extension).
    static func availableSounds() -> [String] {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(atPath: soundsDirectory) else {
            return []
        }
        return contents
            .filter { $0.hasSuffix(".aiff") }
            .map { ($0 as NSString).deletingPathExtension }
            .sorted()
    }

    /// Names of the user's own sounds, in the form `play` and `selectedSoundName` use.
    static func customSounds() -> [String] {
        // The folder does not exist until a first sound is added.
        let files = (try? FileManager.default.contentsOfDirectory(atPath: customSoundsDirectory.path)) ?? []
        return files.filter { !$0.hasPrefix(".") }.sorted().map { customPrefix + $0 }
    }

    static func displayName(_ name: String) -> String {
        name.hasPrefix(customPrefix) ? (String(name.dropFirst(customPrefix.count)) as NSString).deletingPathExtension : name
    }

    /// Copies a sound into the app's own folder, so it keeps working when the original moves.
    static func add(_ file: URL) throws -> String {
        guard let sound = NSSound(contentsOf: file, byReference: true) else { throw ImportError.unreadable }
        guard sound.duration <= maximumDuration else { throw ImportError.tooLong }
        try FileManager.default.createDirectory(at: customSoundsDirectory, withIntermediateDirectories: true)
        let target = customSoundsDirectory.appending(path: file.lastPathComponent)
        if FileManager.default.fileExists(atPath: target.path) {
            try FileManager.default.trashItem(at: target, resultingItemURL: nil)
        }
        try FileManager.default.copyItem(at: file, to: target)
        return customPrefix + target.lastPathComponent
    }

    static func remove(_ name: String) throws {
        let file = customSoundsDirectory.appending(path: String(name.dropFirst(customPrefix.count)))
        try FileManager.default.trashItem(at: file, resultingItemURL: nil)
    }

    /// The currently selected sound name, persisted in UserDefaults.
    static var selectedSoundName: String {
        get {
            UserDefaults.standard.string(forKey: defaultsKey) ?? defaultSoundName
        }
        set {
            UserDefaults.standard.set(newValue, forKey: defaultsKey)
        }
    }

    static func play(_ name: String) {
        let sound = name.hasPrefix(customPrefix)
            ? NSSound(contentsOf: customSoundsDirectory.appending(path: String(name.dropFirst(customPrefix.count))), byReference: true)
            : NSSound(named: NSSound.Name(name))
        // A file that was deleted by hand must not make notifications silent.
        guard let sound = sound ?? NSSound(named: NSSound.Name(defaultSoundName)) else {
            return
        }
        playing?.stop()
        playing = sound
        sound.play()
    }

    /// Plays the user-selected notification sound, respecting the mute setting.
    static func playNotification(isMuted: Bool) {
        guard !isMuted else { return }
        play(selectedSoundName)
    }
}
