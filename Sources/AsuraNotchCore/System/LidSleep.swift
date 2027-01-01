import CoreGraphics
import Foundation
import IOKit
import IOKit.pwr_mgt

/// The Mac's own switch for "closing the lid means sleep".
/// It belongs to the whole Mac and outlives whoever set it, so only `holdUntilInputEnds()` turns it on.
public enum LidSleep {
    /// The command of `AsuraNotchSetup` that runs `holdUntilInputEnds()`.
    public static let holdCommand = "holdLid"

    /// False on Macs without a lid. This never changes, so it is asked once.
    public static let hasLid = lidIsClosed != nil

    private static var lidIsClosed: Bool? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, kAppleClamshellStateKey as CFString, nil, 0)?.takeRetainedValue() as? Bool
    }

    @discardableResult
    public static func setDisabled(_ disabled: Bool) -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return false }
        defer { IOServiceClose(connection) }
        var input: UInt64 = disabled ? 1 : 0
        return IOConnectCallScalarMethod(connection, UInt32(kPMSetClamshellSleepState), &input, 1, nil, nil) == KERN_SUCCESS
    }

    /// Keeps the Mac awake with its lid closed until standard input ends. That happens when the app
    /// lets go and also when it crashes, so normal sleep always comes back.
    public static func holdUntilInputEnds() -> Never {
        // macOS drops this one by itself when the process ends.
        var assertion = IOPMAssertionID(0)
        guard IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "Asura Notch: a session is working" as CFString, &assertion
        ) == kIOReturnSuccess else { exit(1) }

        let input = DispatchSource.makeReadSource(fileDescriptor: STDIN_FILENO, queue: .main)
        input.setEventHandler {
            var byte: UInt8 = 0
            if read(STDIN_FILENO, &byte, 1) <= 0 { exit(setDisabled(false) ? 0 : 1) }
        }
        let signals = [SIGTERM, SIGINT, SIGHUP].map { number in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { exit(setDisabled(false) ? 0 : 1) }
            return source
        }
        guard setDisabled(true) else { exit(1) }

        var wasClosed = lidIsClosed ?? false
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 2, repeating: 2, leeway: .milliseconds(500))
        timer.setEventHandler {
            let isClosed = lidIsClosed ?? false
            defer { wasClosed = isClosed }
            guard isClosed, !wasClosed else { return }
            // Nobody sees the built-in screen now. This also locks the Mac, if the user has set that.
            var displays = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
            CGGetOnlineDisplayList(16, &displays, &count)
            guard !displays.prefix(Int(count)).contains(where: { CGDisplayIsBuiltin($0) == 0 }) else { return }
            _ = try? Process.run(URL(fileURLWithPath: "/usr/bin/pmset"), arguments: ["displaysleepnow"])
        }
        input.activate()
        timer.activate()
        signals.forEach { $0.activate() }
        dispatchMain()
    }
}
