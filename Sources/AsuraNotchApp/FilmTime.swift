import AppKit
import AsuraNotchCore
import Observation
import SwiftUI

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

/// What can be seen of Asura during a film.
struct FilmTimeView: View {
    let model: AppModel
    /// The camera's height; he starts below it.
    let cameraHeight: CGFloat

    private var film: FilmTime { model.extras.film }

    var body: some View {
        let lang = model.lang
        let caller = model.notchStatus == .closed && !film.saysGoodbye ? film.caller : nil
        ZStack(alignment: .top) {
            if film.saysGoodbye, model.notchStatus == .closed {
                HStack(spacing: 12) {
                    if model.asura.isEnabled {
                        AsuraView(mood: .nap, style: .body, size: 58, art: "item-16", animated: model.asura.isAnimated)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lang.t("film.goodbye")).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                        Text(lang.t("film.goodbye.note")).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                    }
                    .fixedSize()
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 9)
                .padding(.top, cameraHeight)
                .background(UnevenRoundedRectangle(bottomLeadingRadius: 22, bottomTrailingRadius: 22, style: .continuous).fill(.black))
                .transition(.move(edge: .top))
            }
            if let caller {
                ZStack(alignment: .top) {
                    if model.asura.isEnabled {
                        AsuraView(mood: .ask, style: .body, size: 104, art: "pose-9", animated: model.asura.isAnimated)
                            .rotationEffect(.degrees(180))
                            .offset(y: -30)
                    }
                    Text(lang.t("film.call", caller.completionReplyRecipientName))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(.black, in: Capsule())
                        .fixedSize()
                        .offset(x: model.asura.isEnabled ? 122 : 0, y: 26)
                }
                .frame(width: FilmTime.callSize.width + 60, height: FilmTime.callSize.height, alignment: .top)
                .transition(.move(edge: .top))
                // He comes out from behind the camera.
                .clipped()
                .padding(.top, cameraHeight)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .animation(.spring(response: 0.5, dampingFraction: 0.72), value: caller?.id)
        .animation(.spring(response: 0.42, dampingFraction: 0.84), value: film.saysGoodbye)
        .allowsHitTesting(false)
    }
}
