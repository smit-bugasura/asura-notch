import Foundation
import Testing
@testable import AsuraNotchCore

struct HostAppResolverTests {
    @Test
    func resolvesOutermostBundleForNestedHelpers() {
        #expect(HostAppResolver.outermostAppBundle(containing: "/Applications/Superset.app/Contents/MacOS/Superset")?.path == "/Applications/Superset.app")
        #expect(HostAppResolver.outermostAppBundle(
            containing: "/Applications/Yab.app/Contents/Frameworks/Yab Helper.app/Contents/MacOS/Yab Helper"
        )?.path == "/Applications/Yab.app")
        #expect(HostAppResolver.outermostAppBundle(containing: "/opt/homebrew/bin/fish") == nil)
        #expect(HostAppResolver.outermostAppBundle(containing: "/Users/u/project.app/bin/runner") == nil)
        #expect(HostAppResolver.outermostAppBundle(containing: "/Applications/Codex.app/Contents/Resources/codex") == nil)
    }

    @Test
    func sessionAppIsTheOneThatStartedTheAgent() {
        // An app nobody listed.
        #expect(HostAppResolver.sessionApp(detected: nil, tty: nil, host: "Future Code") == "Future Code")
        // Opened from Ghostty, whose variables leaked in.
        #expect(HostAppResolver.sessionApp(detected: "Ghostty", tty: nil, host: "Future Code") == "Future Code")
        // Real terminals, and apps with their own markers, stay as they are.
        #expect(HostAppResolver.sessionApp(detected: "Ghostty", tty: "/dev/ttys001", host: "Future Code") == "Ghostty")
        #expect(HostAppResolver.sessionApp(detected: "iTerm", tty: nil, host: "iTerm2") == "iTerm")
        #expect(HostAppResolver.sessionApp(detected: "T3 Code", tty: nil, host: "T3 Code (Beta)") == "T3 Code")
    }

    @Test
    func appNamePrefersInfoPlistOverBundleFolderName() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let bundle = root.appendingPathComponent("yab.app")
        try FileManager.default.createDirectory(at: bundle.appendingPathComponent("Contents"), withIntermediateDirectories: true)

        #expect(HostAppResolver.appName(for: bundle) == "yab")

        try (["CFBundleName": "Yab"] as NSDictionary).write(to: bundle.appendingPathComponent("Contents/Info.plist"))
        #expect(HostAppResolver.appName(for: bundle) == "Yab")
    }
}
