import Foundation
import Testing
@testable import AsuraNotchCore

struct ProjectIconTests {
    private let base = FileManager.default.temporaryDirectory.appending(path: "project-icon-\(UUID().uuidString)")
    private var project: URL { base.appending(path: "home/work/project") }
    private var icons: URL { base.appending(path: "icons") }

    /// A picture's first bytes hold its size, and only those are read.
    private func png(_ width: UInt8, _ height: UInt8) -> Data {
        Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52, 0, 0, 0, width, 0, 0, 0, height])
    }

    private func write(_ data: Data, to path: String, in folder: URL? = nil) throws {
        let file = (folder ?? project).appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
    }

    @Test
    func filesMadeAsIconsComeFirst() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let steps: [(String, Data)] = [
            ("logo.png", png(200, 200)),
            ("web/public/favicon.png", png(96, 96)),
            ("web/public/icon-192.png", png(192, 192)),
            ("web/public/assets/img/favicon_io/apple-touch-icon.png", png(180, 180)),
            ("App/Assets.xcassets/AppIcon.appiconset/small.png", png(64, 64)),
            ("App/Assets.xcassets/AppIcon.appiconset/large.png", png(255, 255)),
            ("Brand/App.icns", Data("icns".utf8)),
        ]
        for (path, data) in steps {
            try write(data, to: path)
            #expect(ProjectIcon.find(in: project)?.path.hasSuffix("/" + path) == true)
        }
    }

    @Test
    func picturesThatAreNoIconAreLeftOut() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        try write(png(32, 32), to: "favicon.png")
        try write(png(200, 60), to: "logo.png")
        try write(Data("not a picture".utf8), to: "icon.png")
        try write(png(200, 200), to: "screenshot.png")
        try write(png(200, 200), to: "node_modules/tool/icon.png")
        try write(png(200, 200), to: "Tests/icon.png")
        try write(Data("icns".utf8), to: "Installer/VolumeIcon.icns")
        // A link could point at any file of the user.
        try write(png(200, 200), to: "secret.png", in: base)
        try FileManager.default.createSymbolicLink(
            at: project.appending(path: "apple-touch-icon.png"), withDestinationURL: base.appending(path: "secret.png")
        )
        #expect(ProjectIcon.find(in: project) == nil)
    }

    @Test
    func looksOnceADayAndOnlyWhileTheFeatureIsOn() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        try write(png(64, 64), to: "icon.png")
        try write(Data(), to: ".git")
        let home = base.appending(path: "home")
        let subfolder = project.appending(path: "Sources/App").path
        let file = ProjectIcon.file(for: subfolder, in: icons)

        try ProjectIcon.update(for: subfolder, in: icons, home: home)
        #expect(!FileManager.default.fileExists(atPath: icons.path))

        try FileManager.default.createDirectory(at: icons, withIntermediateDirectories: true)
        try ProjectIcon.update(for: subfolder, in: icons, home: home)
        #expect(try Data(contentsOf: file) == png(64, 64))

        try write(png(128, 128), to: "icon.png")
        try ProjectIcon.update(for: subfolder, in: icons, home: home)
        #expect(try Data(contentsOf: file) == png(64, 64))

        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-90_000)], ofItemAtPath: file.path)
        try ProjectIcon.update(for: subfolder, in: icons, home: home)
        #expect(try Data(contentsOf: file) == png(128, 128))
    }

    @Test
    func theHomeFolderIsNoProject() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let home = base.appending(path: "home")
        for folder in ["", "Documents", "work"] { try write(png(64, 64), to: "\(folder)/icon.png", in: home) }
        try write(Data(), to: ".git", in: home)
        try FileManager.default.createDirectory(at: icons, withIntermediateDirectories: true)

        for (folder, size) in [("", 0), ("Documents", 0), ("work", 24)] {
            let path = home.appending(path: folder).path
            try ProjectIcon.update(for: path, in: icons, home: home)
            #expect(try Data(contentsOf: ProjectIcon.file(for: path, in: icons)).count == size)
        }
    }

    @Test
    func worktreesShareTheIconOfTheirProject() {
        #expect(ProjectIcon.file(for: "/x/app/.claude/worktrees/feat+one/Sources") == ProjectIcon.file(for: "/x/app/"))
        #expect(ProjectIcon.file(for: "/x/app") != ProjectIcon.file(for: "/x/api"))
    }
}
