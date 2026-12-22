import AsuraNotchCore
import Foundation
import IOKit.ps
import Observation

/// Lets sessions go on working with the lid closed, as long as that is safe.
@MainActor
@Observable
final class LidAwake {
    static let defaultsKey = "lid.awake"
    /// True while the switch is on, to clean up if app and helper both ended suddenly.
    private static let heldKey = "lid.held"
    /// Work often pauses between two steps, and the user may answer at once.
    static let graceTime: TimeInterval = 3 * 60

    enum Status: String {
        case off, ready, holding, lowBattery, hot, failed
    }

    struct Battery: Equatable {
        var percent: Int
        var isUnplugged: Bool
    }

    var isOn = UserDefaults.standard.bool(forKey: defaultsKey) {
        didSet {
            guard isOn != oldValue else { return }
            UserDefaults.standard.set(isOn, forKey: Self.defaultsKey)
            status = .off
            update()
        }
    }
    private(set) var status = Status.off

    /// Whether a session is at work. Set by `start`.
    @ObservationIgnored private var isWorking: (() -> Bool)?
    @ObservationIgnored private var lastWork: Date?
    @ObservationIgnored private var helper: (process: Process, input: Pipe)?
    @ObservationIgnored private var loop: Task<Void, Never>?

    func start(isWorking: @escaping () -> Bool) {
        self.isWorking = isWorking
        if UserDefaults.standard.bool(forKey: Self.heldKey) {
            LidSleep.setDisabled(false)
            UserDefaults.standard.set(false, forKey: Self.heldKey)
        }
        update()
    }

    static func status(
        after status: Status, isOn: Bool, lastWork: Date?, battery: Battery?, thermal: ProcessInfo.ThermalState, now: Date
    ) -> Status {
        guard isOn else { return .off }
        // The user has to switch it on again, so the fault doesn't stay hidden.
        if status == .failed { return .failed }
        if thermal == .serious || thermal == .critical { return .hot }
        if let battery, battery.isUnplugged, battery.percent < (status == .lowBattery ? 25 : 20) { return .lowBattery }
        guard let lastWork, now.timeIntervalSince(lastWork) < graceTime else { return .ready }
        return .holding
    }

    /// Called on every change of a session, and every 20 seconds while switched on.
    func update() {
        guard let isWorking, isOn || status != .off || helper != nil else { return }
        if isOn, isWorking() { lastWork = .now }
        let next = Self.status(
            after: status, isOn: isOn, lastWork: lastWork, battery: Self.battery(),
            thermal: ProcessInfo.processInfo.thermalState, now: .now
        )
        if next == .holding { hold() } else { release() }
        // `hold` may have failed. Setting an observed value redraws the notch, even when it is the same.
        let shown = next == .holding && helper == nil ? .failed : next
        if status != shown { status = shown }

        if !isOn {
            loop?.cancel()
            loop = nil
        } else if loop == nil {
            loop = Task { [weak self] in
                while true {
                    try? await Task.sleep(for: .seconds(20))
                    guard !Task.isCancelled, let self else { return }
                    self.update()
                }
            }
        }
    }

    private func hold() {
        guard helper == nil else { return }
        let process = Process(), input = Pipe()
        let folder = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers")
        let bundled = folder.appendingPathComponent("AsuraNotchSetup")
        process.executableURL = FileManager.default.isExecutableFile(atPath: bundled.path)
            ? bundled : Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("AsuraNotchSetup")
        process.arguments = [LidSleep.holdCommand]
        process.standardInput = input
        process.terminationHandler = { [weak self] ended in
            Task { @MainActor in
                // Only a helper nobody let go of is still known here.
                guard let self, self.helper?.process === ended else { return }
                self.helper = nil
                LidSleep.setDisabled(false)
                UserDefaults.standard.set(false, forKey: Self.heldKey)
                self.status = .failed
            }
        }
        do {
            try process.run()
            helper = (process, input)
            UserDefaults.standard.set(true, forKey: Self.heldKey)
        } catch {
            NSLog("Asura Notch: could not start the lid helper: \(error.localizedDescription)")
        }
    }

    private func release() {
        guard let input = helper?.input else { return }
        helper = nil
        // The helper sees its input end, restores normal sleep and quits.
        try? input.fileHandleForWriting.close()
        UserDefaults.standard.set(false, forKey: Self.heldKey)
    }

    /// Nil on a Mac without a battery.
    private static func battery() -> Battery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let values = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  values[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let percent = values[kIOPSCurrentCapacityKey] as? Int else { continue }
            return Battery(percent: percent, isUnplugged: values[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue)
        }
        return nil
    }
}
