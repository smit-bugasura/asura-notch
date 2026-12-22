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

        DispatchQueue.main.async { [self] in
            model.startIfNeeded()

            // Hide all windows on launch — settings opens on demand only.
            AsuraNotchAppDelegate.hideAllAppWindows()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private static func hideAllAppWindows() {
        for window in NSApp.windows {
            // Settings must be closed: SwiftUI doesn't notice a window that is only hidden.
            if window.title == "Asura Notch Settings" { window.close() } else { window.orderOut(nil) }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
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
/// The pages exist only while the window is open: in a closed window
/// SwiftUI would keep updating them all day.
private struct SettingsWindowContent: View {
    var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @State private var isOpen = false

    var body: some View {
        Group {
            if isOpen {
                SettingsView(model: model)
            } else {
                Color.clear.frame(minWidth: 760, minHeight: 520)
            }
        }
        .onAppear {
            isOpen = true
            model.openSettingsWindow = { [openWindow] in
                openWindow(id: "settings")
            }
        }
        .onDisappear { isOpen = false }
    }
}
