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
    func sessionLocationLinksToTheExactSession() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        func sessionID(_ app: String, _ environment: [String: String], tty: String? = nil) -> String? {
            HostAppResolver.sessionLocation(
                app: app, sessionID: "own-id", tty: tty, environment: environment, homeDirectory: home, host: nil
            ).sessionID
        }

        #expect(sessionID("T3 Code", ["T3CODE_THREAD_ID": "thread"]) == "own-id")
        let userdata = home.appendingPathComponent(".t3/userdata")
        try FileManager.default.createDirectory(at: userdata, withIntermediateDirectories: true)
        try "machine\n".write(to: userdata.appendingPathComponent("environment-id"), atomically: true, encoding: .utf8)
        #expect(sessionID("T3 Code", ["T3CODE_THREAD_ID": "thread"]) == "t3code://threads/machine/thread")

        #expect(sessionID("Claude.app", ["CLAUDE_CODE_HOST_SESSION_ID": "local_1"]) == "claude://code/continue?session=local_1")

        let warp = ["WARP_FOCUS_URL": "warp://session/abc"]
        #expect(sessionID("Warp", warp, tty: "/dev/ttys001") == "warp://session/abc")
        #expect(sessionID("Warp", warp.merging(["TMUX": "/tmp/tmux"]) { $1 }, tty: "/dev/ttys001") == "own-id")
        // Warp's variables leak into an app opened from it.
        #expect(sessionID("VS Code", warp, tty: "/dev/ttys001") == "own-id")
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
