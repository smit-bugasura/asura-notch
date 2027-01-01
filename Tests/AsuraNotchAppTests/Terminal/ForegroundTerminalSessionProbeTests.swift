import Testing
@testable import AsuraNotchApp
import AsuraNotchCore

@Suite(.serialized)
struct ForegroundTerminalSessionProbeTests {
    @Test
    func matchesGhosttyFrontmostTerminalBySessionID() async {
        let probe = ForegroundTerminalSessionProbe(
            frontmostBundleIdentifierProvider: { "com.mitchellh.ghostty" },
            appleScriptRunner: { _ in "ghostty-frontmost" }
        )

        let matches = await probe.matches(
            jumpTarget: JumpTarget(
                terminalApp: "Ghostty",
                workspaceName: "asura-notch",
                paneTitle: "codex ~/asura-notch",
                terminalSessionID: "ghostty-frontmost"
            )
        )

        #expect(matches)
    }

    @Test
    func matchesTerminalFrontmostTabByTTY() async {
        let probe = ForegroundTerminalSessionProbe(
            frontmostBundleIdentifierProvider: { "com.apple.Terminal" },
            appleScriptRunner: { _ in "ttys001" }
        )

        let matches = await probe.matches(
            jumpTarget: JumpTarget(
                terminalApp: "Terminal",
                workspaceName: "asura-notch",
                paneTitle: "codex ~/asura-notch",
                terminalTTY: "/dev/ttys001"
            )
        )

        #expect(matches)
    }

    @Test
    func matchesITermFrontmostSessionByTTYFallback() async {
        let probe = ForegroundTerminalSessionProbe(
            frontmostBundleIdentifierProvider: { "com.googlecode.iterm2" },
            appleScriptRunner: { _ in "different-session\u{1f}/dev/ttys002" }
        )

        let matches = await probe.matches(
            jumpTarget: JumpTarget(
                terminalApp: "iTerm",
                workspaceName: "asura-notch",
                paneTitle: "codex ~/asura-notch",
                terminalSessionID: "tracked-session",
                terminalTTY: "/dev/ttys002"
            )
        )

        #expect(matches)
    }

    @Test
    func returnsFalseForUnsupportedFrontmostApp() async {
        let probe = ForegroundTerminalSessionProbe(
            frontmostBundleIdentifierProvider: { "com.example.Editor" },
            appleScriptRunner: { _ in "" }
        )

        let matches = await probe.matches(
            jumpTarget: JumpTarget(
                terminalApp: "Ghostty",
                workspaceName: "asura-notch",
                paneTitle: "codex ~/asura-notch",
                terminalSessionID: "ghostty-frontmost"
            )
        )

        #expect(!matches)
    }
}
