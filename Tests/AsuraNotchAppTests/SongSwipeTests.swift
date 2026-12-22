import AppKit
import Testing
@testable import AsuraNotchApp

struct SongSwipeTests {
    /// Ten steps of one gesture, then the momentum macOS sends after it.
    private func commands(x: CGFloat, y: CGFloat, seconds: Double) -> [String] {
        var swipe = SongSwipe()
        let steps = (0..<10).compactMap { step in
            swipe.command(phase: step == 0 ? .began : .changed, x: x / 10, y: y / 10, at: seconds * Double(step) / 9)
        }
        return steps + (0..<10).compactMap { _ in swipe.command(phase: [], x: x, y: y, at: seconds) }
    }

    @Test func oneSwipeSkipsOneSong() {
        #expect(commands(x: -300, y: 10, seconds: 0.2) == ["next track"])
        #expect(commands(x: 300, y: 10, seconds: 0.2) == ["previous track"])
    }

    @Test func scrollingNeverSkips() {
        #expect(commands(x: -80, y: 200, seconds: 0.2).isEmpty)
        #expect(commands(x: -100, y: 60, seconds: 0.2).isEmpty)
        #expect(commands(x: -80, y: 0, seconds: 1.5).isEmpty)
        #expect(commands(x: -30, y: 0, seconds: 0.2).isEmpty)
    }
}
