import AppKit
import Testing
@testable import AsuraNotchApp

@MainActor
struct ClipboardHistoryTests {
    @Test func remembersTextsButNeverPasswords() {
        // A clipboard of its own, so the test neither reads nor changes the user's.
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let history = ClipboardHistory(pasteboard: pasteboard)
        func copy(_ text: String, marked type: String? = nil) {
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            if let type { pasteboard.setString("", forType: .init(type)) }
            history.check()
        }

        copy("one")
        copy("two")
        copy("secret", marked: "org.nspasteboard.ConcealedType")
        copy("code", marked: "org.nspasteboard.TransientType")
        copy("  \n")
        #expect(history.texts == ["two", "one"])

        history.copy("one")
        #expect(history.texts == ["one", "two"])
        #expect(pasteboard.string(forType: .string) == "one")

        for number in 1...20 { copy("\(number)") }
        #expect(history.texts.count == ClipboardHistory.limit)
        history.stop()
        #expect(history.texts.isEmpty)
    }
}
