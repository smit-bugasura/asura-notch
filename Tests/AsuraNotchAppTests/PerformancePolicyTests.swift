import AppKit
import Testing
@testable import AsuraNotchApp

struct PerformancePolicyTests {
    /// An endless SwiftUI animation redraws its whole window on every screen refresh,
    /// even a hidden window. One such animation once used half a CPU core all day.
    @Test
    func endlessMovementUsesCoreAnimation() throws {
        let app = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/AsuraNotchApp").standardized
        let files = try #require(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }
        let swiftFiles = files.filter { $0.pathExtension == "swift" }
        #expect(swiftFiles.count > 20)
        for file in swiftFiles {
            let code = try String(contentsOf: file, encoding: .utf8)
            #expect(!code.contains(".repeatForever") && !code.contains("TimelineView(.animation"), "\(file.lastPathComponent)")
        }
    }

    @MainActor
    @Test
    func settingsPagesExistOnlyWhileTheirWindowIsOpen() {
        let delegate = AsuraNotchAppDelegate()
        let window = NSWindow(), other = NSWindow()
        window.identifier = NSUserInterfaceItemIdentifier("settings")
        #expect(!delegate.model.isSettingsOpen)

        delegate.settingsWindowChanged(Notification(name: NSWindow.didBecomeKeyNotification, object: window))
        #expect(delegate.model.isSettingsOpen)
        delegate.settingsWindowChanged(Notification(name: NSWindow.willCloseNotification, object: other))
        #expect(delegate.model.isSettingsOpen)
        delegate.settingsWindowChanged(Notification(name: NSWindow.willCloseNotification, object: window))
        #expect(!delegate.model.isSettingsOpen)
    }

    @Test
    func activeUnifiedBarsUseCoreAnimationLayerAnimation() {
        #expect(!UnifiedBars.Mode.idle.usesLayerAnimation)
        #expect(UnifiedBars.Mode.running.usesLayerAnimation)
        #expect(UnifiedBars.Mode.waiting.usesLayerAnimation)
    }

    @MainActor
    @Test
    func monitoringPollIntervalBacksOffOutsideStartupResolution() {
        #expect(ProcessMonitoringCoordinator.monitoringPollInterval(
            isResolvingInitialLiveSessions: true,
            hasTrackedLiveSessions: false
        ) == 2)
        #expect(ProcessMonitoringCoordinator.monitoringPollInterval(
            isResolvingInitialLiveSessions: false,
            hasTrackedLiveSessions: true
        ) == 60)
        #expect(ProcessMonitoringCoordinator.monitoringPollInterval(
            isResolvingInitialLiveSessions: false,
            hasTrackedLiveSessions: false
        ) == 300)
    }

    @MainActor
    @Test
    func codexDesktopProbeKeepsShortWakeCadenceWhileFullReconcileBacksOff() {
        #expect(ProcessMonitoringCoordinator.monitoringWakeInterval(
            isResolvingInitialLiveSessions: false,
            hasTrackedLiveSessions: false
        ) == 10)
        #expect(ProcessMonitoringCoordinator.monitoringWakeInterval(
            isResolvingInitialLiveSessions: false,
            hasTrackedLiveSessions: true
        ) == 10)
    }

    @MainActor
    @Test
    func trackedSessionTransitionForcesFullReconcileBeforeIdleDeadline() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000)
        let idleDeadline = now.addingTimeInterval(300)

        #expect(!ProcessMonitoringCoordinator.shouldPerformFullMonitorReconcile(
            now: now,
            nextFullReconcileAt: idleDeadline,
            isResolvingInitialLiveSessions: false,
            hasTrackedLiveSessions: false,
            hadTrackedLiveSessions: false
        ))
        #expect(ProcessMonitoringCoordinator.shouldPerformFullMonitorReconcile(
            now: now,
            nextFullReconcileAt: idleDeadline,
            isResolvingInitialLiveSessions: false,
            hasTrackedLiveSessions: true,
            hadTrackedLiveSessions: false
        ))
    }
}
