import Foundation
import Testing
@testable import AsuraNotchApp

@MainActor
struct LidAwakeTests {
    private func status(
        after: LidAwake.Status = .ready, isOn: Bool = true, workedAgo: TimeInterval? = 0,
        battery: LidAwake.Battery? = .init(percent: 80, isUnplugged: true), thermal: ProcessInfo.ThermalState = .nominal
    ) -> LidAwake.Status {
        let now = Date.now
        return LidAwake.status(
            after: after, isOn: isOn, lastWork: workedAgo.map { now.addingTimeInterval(-$0) }, battery: battery, thermal: thermal, now: now
        )
    }

    @Test func holdsOnlyWhileASessionWorks() {
        #expect(status() == .holding)
        #expect(status(workedAgo: 170) == .holding)
        #expect(status(workedAgo: 181) == .ready)
        #expect(status(workedAgo: nil) == .ready)
        #expect(status(isOn: false) == .off)
    }

    @Test func letsGoOnLowBatteryAndHeat() {
        #expect(status(battery: .init(percent: 19, isUnplugged: true)) == .lowBattery)
        #expect(status(battery: .init(percent: 19, isUnplugged: false)) == .holding)
        #expect(status(after: .lowBattery, battery: .init(percent: 22, isUnplugged: true)) == .lowBattery)
        #expect(status(after: .lowBattery, battery: .init(percent: 25, isUnplugged: true)) == .holding)
        #expect(status(battery: nil) == .holding)
        #expect(status(thermal: .serious) == .hot)
        #expect(status(after: .failed) == .failed)
    }
}
