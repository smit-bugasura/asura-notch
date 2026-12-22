import Testing
@testable import AsuraNotchApp

struct QuickNoticeTests {
    @Test func eachBatteryEventIsToldOnce() {
        func news(_ old: (Int, Bool), _ new: (Int, Bool)) -> BatteryWatch.News? {
            BatteryWatch.news(
                from: LidAwake.Battery(percent: old.0, isUnplugged: old.1), to: LidAwake.Battery(percent: new.0, isUnplugged: new.1)
            )
        }
        #expect(news((68, true), (68, false)) == .pluggedIn)
        #expect(news((68, false), (69, false)) == nil)
        #expect(news((80, false), (80, true)) == .unplugged)
        #expect(news((21, true), (20, true)) == .low)
        #expect(news((20, true), (19, true)) == nil)
        #expect(news((11, true), (9, true)) == .low)
    }

    @Test @MainActor func readsTheSoundOutput() {
        #expect(HeadphoneWatch.icon(for: "Sam’s AirPods Pro") == "airpodspro")
        #expect(HeadphoneWatch.icon(for: "WH-1000XM5") == "headphones")
        // Machines that run the tests may have no sound output at all.
        if let output = HeadphoneWatch.output() { #expect(!output.name.isEmpty) }
    }
}
