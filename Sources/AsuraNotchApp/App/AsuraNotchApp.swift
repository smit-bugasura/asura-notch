import AppKit
import SwiftUI

@MainActor
final class AsuraNotchAppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        ProcessInfo.processInfo.disableAutomaticTermination(
            "Asura Notch should remain active while monitoring local agent sessions."
        )
        ProcessInfo.processInfo.disableSuddenTermination()
        NSApp.setActivationPolicy(model.showDockIcon ? .regular : .accessory)

        for name in [NSWindow.didBecomeKeyNotification, NSWindow.willCloseNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(settingsWindowChanged), name: name, object: nil)
        }

        DispatchQueue.main.async { [self] in
            model.startIfNeeded()
            model.lid.start { [model] in model.surfacedSessions.contains { $0.phase == .running } }

            // Hide all windows on launch — settings opens on demand only.
            AsuraNotchAppDelegate.hideAllAppWindows()
            model.isSettingsOpen = false
        }
    }

    /// Sees every way to open or close Settings, such as macOS's own Window menu.
    @objc func settingsWindowChanged(_ notification: Notification) {
        guard (notification.object as? NSWindow)?.identifier?.rawValue == "settings" else { return }
        model.isSettingsOpen = notification.name == NSWindow.didBecomeKeyNotification
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private static func hideAllAppWindows() {
        for window in NSApp.windows {
            window.orderOut(nil)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // macOS puts an app back into the Dock when it is opened again.
        NSApp.setActivationPolicy(model.showDockIcon ? .regular : .accessory)
        model.showSettings()
        return false
    }
}

@main
struct AsuraNotchApp: App {
    @NSApplicationDelegateAdaptor(AsuraNotchAppDelegate.self)
    private var appDelegate

    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("Asura Notch Settings", id: "settings") {
            SettingsWindowContent(model: appDelegate.model)
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 960, height: 720)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    openWindow(id: "settings")
                    appDelegate.model.showSettings()
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}

/// Refreshes the `openWindow` registration each time the settings
/// window opens, keeping the closure current after window recreation.
/// The pages exist only while the window is open: SwiftUI keeps updating
/// them in a hidden or closed window, all day long.
private struct SettingsWindowContent: View {
    var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            if model.isSettingsOpen {
                SettingsView(model: model)
            } else {
                Color.clear.frame(minWidth: 760, minHeight: 520)
            }
        }
        .onAppear {
            model.openSettingsWindow = { [openWindow] in
                openWindow(id: "settings")
            }
        }
    }
}
