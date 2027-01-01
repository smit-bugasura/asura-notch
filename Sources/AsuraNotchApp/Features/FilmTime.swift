import AppKit
import AsuraNotchCore
import Observation

/// While an app fills the screen, Asura stays out of sight until a session needs the user.
@MainActor
@Observable
final class FilmTime {
    /// Where a click opens the request, below the top of the screen.
    static let callSize = CGSize(width: 330, height: 84)

    @ObservationIgnored weak var model: AppModel?
    private(set) var isOn = false
    private(set) var saysGoodbye = false
    private var callingSessionID: String?
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    @ObservationIgnored private var goodbye: Task<Void, Never>?

    /// The session that waits for the user, as long as it does.
    var caller: AgentSession? {
        guard isOn, let callingSessionID else { return nil }
        return model?.sessions.first { $0.id == callingSessionID && $0.phase.requiresAttention }
    }

    func featuresChanged() {
        let center = NSWorkspace.shared.notificationCenter
        guard model?.asura.features.contains(.film) == true else {
            observers.forEach { center.removeObserver($0) }
            observers = []
            update(isFullScreen: false)
            return
        }
        guard observers.isEmpty else { return }
        observers = [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification].map {
            center.addObserver(forName: $0, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.check() }
            }
        }
        check()
    }

    func call(for sessionID: String) {
        callingSessionID = sessionID
    }

    /// macOS has no message for another app in full screen. But such an app gets a space
    /// of its own, and only there the desktop has no window.
    private func check() {
        guard let number = model?.overlay.overlayPanelController.screen?
            .deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return }
        let display = CGDisplayBounds(number)
        update(isFullScreen: !windows.contains { window in
            guard let layer = window[kCGWindowLayer as String] as? Int, layer < 0,
                  ["Wallpaper", "Finder"].contains(window[kCGWindowOwnerName as String] as? String),
                  let bounds = (window[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) })
            else { return false }
            return bounds.contains(display)
        })
    }

    func update(isFullScreen: Bool) {
        guard isOn != isFullScreen, let model else { return }
        isOn = isFullScreen
        goodbye?.cancel()
        saysGoodbye = isFullScreen
        let waiting = model.surfacedSessions.first { $0.phase.requiresAttention }
        if isFullScreen {
            callingSessionID = waiting?.id
            goodbye = Task { [weak self] in
                guard (try? await Task.sleep(for: .seconds(2.2))) != nil else { return }
                self?.saysGoodbye = false
            }
        } else {
            let missed = callingSessionID.flatMap { id in model.surfacedSessions.first { $0.id == id && $0.phase.requiresAttention } }
            callingSessionID = nil
            if let missed, model.notchStatus == .closed {
                model.notchOpen(reason: .notification, surface: .sessionList(actionableSessionID: missed.id))
            }
        }
    }
}
