import Foundation
import Testing
@testable import AsuraNotchApp

@MainActor
struct FileShelfTests {
    @Test func keepsPlacesAndNeverTouchesTheFiles() throws {
        let name = "shelf-\(UUID().uuidString)", defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let folder = FileManager.default.temporaryDirectory.appending(path: name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = folder.appending(path: "a.txt"), second = folder.appending(path: "b.txt")
        for file in [first, second] { try Data().write(to: file) }

        let shelf = FileShelf(defaults: defaults)
        shelf.add([first, second, first, URL(string: "https://example.com")!])
        shelf.add([first])
        #expect(shelf.files.map(\.lastPathComponent) == ["a.txt", "b.txt"])

        shelf.remove(shelf.files[0])
        #expect(FileManager.default.fileExists(atPath: first.path))

        try FileManager.default.removeItem(at: second)
        let later = FileShelf(defaults: defaults)
        #expect(later.files.count == 1)
        later.refresh()
        #expect(later.files.isEmpty)
    }
}
