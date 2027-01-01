import Foundation

/// The picture a project uses as its own icon, copied to where the app can show it.
///
/// The hook helper looks for it, not the app: the agent that started the helper may
/// already read the project, while macOS would ask the user before letting the app in.
/// It reads file names, and one picture. Nothing leaves this Mac.
public enum ProjectIcon {
    /// The app creates this folder while the feature is on. Without it nothing is searched.
    public static let folder = URL.applicationSupportDirectory
        .appending(path: "asura-notch/project-icons", directoryHint: .isDirectory)

    /// Where the icon of the project at `directory` is kept. An empty file means it has none.
    public static func file(for directory: String, in folder: URL = folder) -> URL {
        let path = WorkspaceNameResolver.projectPath(for: directory)
        // FNV-1a: the same in the helper and in the app, unlike Swift's own hashes.
        let hash = path.utf8.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
        return folder.appending(path: String(hash, radix: 16), directoryHint: .notDirectory)
    }

    /// Looks for the icon at most once a day, so a hook almost never waits for it.
    public static func update(
        for directory: String,
        in folder: URL = folder,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) throws {
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        let file = file(for: directory, in: folder)
        if let checked = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
           Date.now.timeIntervalSince(checked) < 24 * 60 * 60 {
            return
        }

        // An agent often works in a subfolder; the icon belongs to the whole repository.
        let start = URL(filePath: WorkspaceNameResolver.projectPath(for: directory), directoryHint: .isDirectory)
        var root = start, parent = start
        while parent.pathComponents.count > 1, parent.path != home.path {
            if FileManager.default.fileExists(atPath: parent.appending(path: ".git").path) {
                root = parent
                break
            }
            parent.deleteLastPathComponent()
        }

        // The home folder and its big folders are no project, and looking around in
        // them could make macOS ask the user for access.
        let isShared = home.path.hasPrefix(root.path)
            || root.deletingLastPathComponent().path == home.path && [
                "Desktop", "Documents", "Downloads", "Library", "Movies", "Music", "Pictures", "Public",
            ].contains(root.lastPathComponent)
        let icon = isShared ? nil : find(in: root)
        try (icon.map { try Data(contentsOf: $0) } ?? Data()).write(to: file, options: .atomic)
    }

    /// The best icon in a project: files made as icons first, then the one nearest to the top.
    static func find(in root: URL, limit: Duration = .milliseconds(300)) -> URL? {
        let deadline = ContinuousClock.now + limit
        var folders = [(url: root, depth: 0)]
        var next = 0
        var best: (url: URL, order: [Int])?

        while next < folders.count, ContinuousClock.now < deadline {
            let (folder, depth) = folders[next]
            next += 1
            // `readdir` already tells files from folders, so large folders cost almost nothing.
            guard let stream = opendir(folder.path) else { continue } // It may not read this one: leave it out.
            defer { closedir(stream) }
            while let entry = readdir(stream) {
                let name = withUnsafeBytes(of: &entry.pointee.d_name) {
                    String(decoding: $0.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self)
                }
                guard !name.hasPrefix(".") else { continue }
                // Links are neither, so none leads out of the project.
                if entry.pointee.d_type == DT_DIR {
                    if isWorthOpening(name.lowercased(), depth: depth + 1) {
                        folders.append((folder.appending(path: name, directoryHint: .isDirectory), depth + 1))
                    }
                } else if entry.pointee.d_type == DT_REG,
                          let rank = rank(of: name.lowercased(), in: folder.pathExtension, depth: depth) {
                    let file = folder.appending(path: name, directoryHint: .notDirectory)
                    guard let pixels = pixels(of: file) else { continue }
                    let order = [rank, depth, -pixels]
                    if best.map({ order.lexicographicallyPrecedes($0.order) || order == $0.order && file.path < $0.url.path }) ?? true {
                        best = (file, order)
                    }
                }
            }
        }
        return best?.url
    }

    private static func isWorthOpening(_ name: String, depth: Int) -> Bool {
        if [
            "node_modules", "bower_components", "vendor", "third_party", "pods", "carthage", "venv", "env",
            "site-packages", "dist", "out", "target", "deriveddata", "test", "tests", "__tests__", "fixtures",
            "backup", "backups", "archive", "old", "tmp", "temp",
        ].contains(name) || [".app", ".framework", ".xcframework", ".bundle", ".xcodeproj"].contains(where: name.hasSuffix) {
            return false
        }
        // Near the top any folder may hold the app; further down only where icons are kept.
        return depth < 3 || depth < 9 && (
            [
                "public", "static", "assets", "img", "images", "icons", "icon", "app", "src", "web", "www",
                "resources", "res", "main", "media", "brand", "branding", "android", "ios", "macos", "runner",
                "mipmap-xxxhdpi",
            ].contains(name) || name.hasPrefix("favicon") || name.hasSuffix(".xcassets") || name.hasSuffix(".appiconset")
        )
    }

    /// How surely this is the project's icon, judged by its name; lower is surer.
    private static func rank(of name: String, in folderExtension: String, depth: Int) -> Int? {
        if name.hasSuffix(".icns") {
            return ["doc", "file", "volume", "install", "dmg"].contains(where: name.contains) ? nil : 0
        }
        guard name.hasSuffix(".png") || name.hasSuffix(".ico") else { return nil }
        if folderExtension == "appiconset" { return 0 }
        if ["apple-touch-icon", "apple-icon", "ic_launcher."].contains(where: name.hasPrefix) { return 1 }
        if ["android-chrome", "icon-512", "icon-192", "icon_512", "pwa-512"].contains(where: name.hasPrefix) { return 2 }
        if name.hasPrefix("favicon") { return 3 }
        return depth < 4 && ["icon.png", "appicon.png", "app-icon.png", "logo.png"].contains(name) ? 4 : nil
    }

    /// Width in pixels, read from the first bytes. Nil unless it is a square picture
    /// that is large enough, whatever the file calls itself.
    private static func pixels(of file: URL) -> Int? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 512), let size = try? handle.seekToEnd(), size < 5_000_000 else { return nil }
        let bytes = [UInt8](data)
        if bytes.starts(with: Array("icns".utf8)) { return 1_024 }

        var width = 0, height = 0
        if bytes.starts(with: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), bytes.count >= 24 {
            width = bytes[16..<20].reduce(0) { $0 << 8 | Int($1) }
            height = bytes[20..<24].reduce(0) { $0 << 8 | Int($1) }
        } else if bytes.starts(with: [0, 0, 1, 0]), bytes.count >= 6 {
            // Holds several sizes; 0 stands for 256.
            for entry in stride(from: 6, to: min(6 + Int(bytes[4]) * 16, bytes.count - 15), by: 16) {
                let size = bytes[entry] == 0 ? 256 : Int(bytes[entry])
                if size > width { (width, height) = (size, size) }
            }
        }
        return width >= 48 && abs(width - height) * 20 <= width ? width : nil
    }
}
