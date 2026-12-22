import AppKit
import Observation

/// Files parked in the notch. Only their places are kept; the files themselves are never moved, copied or deleted.
@MainActor
@Observable
final class FileShelf {
    static let defaultsKey = "file.shelf"

    var files: [URL] {
        didSet { defaults.set(files.map(\.path), forKey: Self.defaultsKey) }
    }
    /// Files are being dragged to the notch right now.
    private(set) var isReceiving = false

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var monitors: [Any] = []
    @ObservationIgnored private var dragCount = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        files = (defaults.stringArray(forKey: Self.defaultsKey) ?? []).map { URL(filePath: $0) }
    }

    func add(_ urls: [URL]) {
        for url in urls.map(\.standardizedFileURL) where url.isFileURL && !files.contains(where: { $0.path == url.path }) {
            files.append(url)
        }
        isReceiving = false
    }

    func remove(_ url: URL) {
        files.removeAll { $0 == url }
    }

    /// Drops the files that were moved or deleted since.
    func refresh() {
        let found = files.filter { FileManager.default.fileExists(atPath: $0.path) }
        if found != files { files = found }
    }

    /// Calls `onDrag` with the pointer while files are dragged in another app.
    /// macOS only sends these events during a drag, so nothing runs in between.
    func watchDrags(_ onDrag: @escaping (NSPoint) -> Bool, onEnd: @escaping () -> Void) {
        guard monitors.isEmpty else { return }
        let pasteboard = NSPasteboard(name: .drag)
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
                MainActor.assumeIsolated { self?.dragCount = pasteboard.changeCount }
            },
            NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [weak self] _ in
                MainActor.assumeIsolated {
                    // Moving a window or marking text is a drag too, but it carries nothing.
                    guard let self, !self.isReceiving, pasteboard.changeCount != self.dragCount,
                          pasteboard.types?.contains(.fileURL) == true else { return }
                    self.isReceiving = onDrag(NSEvent.mouseLocation)
                }
            },
            NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.isReceiving else { return }
                    self.isReceiving = false
                    onEnd()
                }
            },
        ].compactMap { $0 }
    }

    func stopWatching() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        isReceiving = false
    }
}
