import AppKit
import Foundation
import Observation
import AsuraNotchCore

@MainActor
@Observable
final class OverlayUICoordinator {


    var notchStatus: NotchStatus = .closed
    var notchOpenReason: NotchOpenReason?
    var notchSurface: NotchSurface = .sessionList()
    var isOverlayVisible: Bool { notchStatus != .closed }

    var overlayDisplayOptions: [OverlayDisplayOption] = []
    var overlayPlacementDiagnostics: OverlayPlacementDiagnostics?

    var overlayDisplaySelectionID = OverlayDisplayOption.automaticID {
        didSet {
            guard overlayDisplaySelectionID != oldValue else {
                return
            }
            persistOverlayDisplayPreference()
            refreshOverlayPlacement()
        }
    }

    @ObservationIgnored
    weak var appModel: AppModel?

    @ObservationIgnored
    var onStatusMessage: ((String) -> Void)?

    @ObservationIgnored
    var activeNotchCardSessionAccessor: (() -> AgentSession?)?

    @ObservationIgnored
    var isSoundMutedAccessor: (() -> Bool)?

    /// Overrides the global cursor query so pointer-sensitive behavior stays
    /// deterministic when the host machine's real cursor happens to hover the
    /// overlay area (e.g. during unit tests).
    @ObservationIgnored
    var pointerLocationProvider: (() -> NSPoint)?

    @ObservationIgnored
    let overlayPanelController = OverlayPanelController()

    @ObservationIgnored
    private var screenParametersObserver: NSObjectProtocol?

    @ObservationIgnored
    private var overlayDisplaySelectionTitle: String?

    @ObservationIgnored
    private var overlayTransitionGeneration: UInt64 = 0

    @ObservationIgnored
    private var notificationAutoCollapseTask: Task<Void, Never>?

    var hasPendingNotificationAutoCollapse: Bool {
        notificationAutoCollapseTask != nil
    }

    @ObservationIgnored
    private var autoCollapseSurfaceHasBeenEntered = false

    @ObservationIgnored
    private var isPointerInsideNotchSurface = false

    /// Kept for API compatibility; always false now that the window never
    /// resizes and close transitions are pure SwiftUI.
    var isCloseTransitionPending: Bool { false }

    private var activeNotchCardSession: AgentSession? {
        activeNotchCardSessionAccessor?()
    }

    private var isSoundMuted: Bool {
        isSoundMutedAccessor?() ?? false
    }

    private var currentPointerLocation: NSPoint {
        pointerLocationProvider?() ?? NSEvent.mouseLocation
    }

    private var preferredOverlayScreenID: String? {
        overlayDisplaySelectionID == OverlayDisplayOption.automaticID
            ? nil
            : overlayDisplaySelectionID
    }

    // MARK: - Initialization

    func restoreDisplayPreference() {
        let defaults = UserDefaults.standard
        let storedSelectionID = defaults.string(
            forKey: OverlayDisplayPreferencePolicy.preferenceDefaultsKey
        )
        let restoredSelectionID = OverlayDisplayPreferencePolicy.restoredSelectionID(
            from: storedSelectionID
        )

        if storedSelectionID != nil,
           restoredSelectionID == OverlayDisplayOption.automaticID {
            defaults.removeObject(forKey: OverlayDisplayPreferencePolicy.preferenceDefaultsKey)
            defaults.removeObject(forKey: OverlayDisplayPreferencePolicy.preferenceTitleDefaultsKey)
        }

        overlayDisplaySelectionTitle = defaults.string(
            forKey: OverlayDisplayPreferencePolicy.preferenceTitleDefaultsKey
        )
        overlayDisplaySelectionID = restoredSelectionID
    }

    /// Re-syncs the cached display options and the target panel placement
    /// whenever macOS reports a screen configuration change (hotplug,
    /// arrangement change, sleep/wake). Without this, the picker list keeps
    /// stale entries after disconnect, and a saved preference whose
    /// `CGDirectDisplayID` gets reused for a different physical display can
    /// silently route the island to the wrong screen.
    func startObservingDisplayChanges() {
        guard screenParametersObserver == nil else { return }
        screenParametersObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshOverlayDisplayConfiguration()
            }
        }
    }

    isolated deinit {
        if let observer = screenParametersObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - Overlay transitions

    func toggleOverlay() {
        if notchStatus == .closed {
            notchOpen(reason: .click)
        } else {
            notchClose()
        }
    }

    func notchOpen(reason: NotchOpenReason, surface: NotchSurface = .sessionList()) {
        transitionOverlay(
            to: .opened,
            reason: reason,
            surface: surface,
            interactive: true,
            beforeTransition: nil,
            afterStateChange: { [weak self] in
                guard let self else { return }
                self.autoCollapseSurfaceHasBeenEntered = false
                self.isPointerInsideNotchSurface = false
                self.updateNotificationAutoCollapse()
            },
            onPlacementResolved: { [weak self] in
                guard let self, let overlayPlacementDiagnostics else { return }
                self.onStatusMessage?("Overlay showing on \(overlayPlacementDiagnostics.targetScreenName) as \(overlayPlacementDiagnostics.modeDescription.lowercased()).")
            }
        )
    }

    func notchClose() {
        transitionOverlay(
            to: .closed,
            reason: nil,
            surface: .sessionList(),
            interactive: false,
            beforeTransition: { [weak self] in
                self?.notificationAutoCollapseTask?.cancel()
                self?.notificationAutoCollapseTask = nil
            },
            afterStateChange: { [weak self] in
                self?.autoCollapseSurfaceHasBeenEntered = false
                self?.isPointerInsideNotchSurface = false
                self?.appModel?.measuredNotificationContentHeight = 0
                self?.appModel?.expandedReplySessionID = nil
            }
        )
    }

    /// Coordinates overlay transitions.
    ///
    /// The window stays at a fixed (opened) size at all times.  All visual
    /// transitions — shape morphing, content fade, corner radius — are
    /// driven purely by SwiftUI `.animation()` modifiers reacting to
    /// `notchStatus` changes.  No AppKit animation, no window resize.
    private func transitionOverlay(
        to status: NotchStatus,
        reason: NotchOpenReason?,
        surface: NotchSurface,
        interactive: Bool,
        beforeTransition: (() -> Void)?,
        afterStateChange: (() -> Void)? = nil,
        onPlacementResolved: (() -> Void)? = nil
    ) {
        beforeTransition?()

        overlayTransitionGeneration &+= 1

        // Reset measured notification height when the surface changes so stale
        // measurements from a previous notification don't mis-size the new one.
        if surface != notchSurface {
            appModel?.measuredNotificationContentHeight = 0
        }

        appModel?.extras.surfaceChanged(isClosed: status == .closed)
        notchSurface = surface
        notchOpenReason = reason
        notchStatus = status
        overlayPanelController.setInteractive(interactive)

        if status == .opened, let appModel {
            overlayPlacementDiagnostics = overlayPanelController.show(
                model: appModel,
                preferredScreenID: preferredOverlayScreenID
            )
        }

        afterStateChange?()
        onPlacementResolved?()
    }

    func notchPop() {
        guard notchStatus == .closed else { return }
        notchSurface = .sessionList()
        notchStatus = .popping
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard self?.notchStatus == .popping else { return }
            self?.notchStatus = .closed
        }
    }

    func performBootAnimation() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self else { return }
            self.notchOpen(reason: .boot, surface: .sessionList())
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard self?.notchOpenReason == .boot else { return }
                self?.notchClose()
            }
        }
    }

    func ensureOverlayPanel() {
        guard let appModel else { return }
        overlayPanelController.ensurePanel(model: appModel, preferredScreenID: preferredOverlayScreenID)
    }

    // Legacy compatibility
    func showOverlay() { notchOpen(reason: .click, surface: .sessionList()) }
    func hideOverlay() { notchClose() }

    /// Transition from notification mode (single session) to full session list.
    /// - Parameter clearExpansion: If true, clears the actionable session's expansion
    ///   (used for completion notifications which are informational only).
    func expandNotificationToSessionList(clearExpansion: Bool = false) {
        if clearExpansion {
            notchSurface = .sessionList()
        }
        // When not clearing, keep actionableSessionID so approval/question expansion persists
        notchOpenReason = .click
        notificationAutoCollapseTask?.cancel()
        notificationAutoCollapseTask = nil
        refreshOverlayPlacementIfVisible()
    }

    // MARK: - Display configuration

    func refreshOverlayDisplayConfiguration() {
        let reconciliation = OverlayDisplayPreferencePolicy.reconcile(
            availableOptions: overlayPanelController.availableDisplayOptions(),
            selectionID: overlayDisplaySelectionID,
            rememberedSelectionTitle: overlayDisplaySelectionTitle
        )
        overlayDisplaySelectionID = reconciliation.selectionID
        overlayDisplaySelectionTitle = reconciliation.selectionTitle
        overlayDisplayOptions = reconciliation.displayOptions
        persistOverlayDisplayPreference()

        refreshOverlayPlacement()
    }

    func refreshOverlayPlacement() {
        overlayPlacementDiagnostics = overlayPanelController.reposition(
            preferredScreenID: preferredOverlayScreenID
        )
    }

    func refreshOverlayPlacementIfVisible() {
        refreshOverlayPlacement()
    }

    // MARK: - Pointer tracking

    var shouldAutoCollapseOnMouseLeave: Bool {
        guard notchStatus == .opened, !isWritingMessage else {
            return false
        }

        if notchOpenReason == .hover && !notchSurface.isNotificationCard {
            return true
        }

        return notchOpenReason == .notification
            && notchSurface.autoDismissesWhenPresentedAsNotification(session: activeNotchCardSession)
    }

    /// A message that is not finished keeps the notch open.
    private var isWritingMessage: Bool {
        guard let appModel, let id = notchSurface.sessionID ?? appModel.expandedReplySessionID else { return false }
        return appModel.extras.messages.drafts[id]?.isEmpty == false
    }

    var autoCollapseOnMouseLeaveRequiresPriorSurfaceEntry: Bool {
        guard notchOpenReason == .notification else { return false }
        // If the session was removed from state (e.g. by process monitoring),
        // default to requiring prior surface entry — prevents the notification
        // from closing immediately on pointer exit before the user sees it.
        guard let session = activeNotchCardSession else { return true }
        return notchSurface.autoDismissesWhenPresentedAsNotification(session: session)
    }

    var showsNotificationCard: Bool {
        notchSurface.isNotificationCard
    }

    func notePointerInsideNotchSurface() {
        guard shouldTrackPointerInsideNotchSurface else {
            return
        }

        isPointerInsideNotchSurface = true
        autoCollapseSurfaceHasBeenEntered = true

        if notchOpenReason == .notification {
            notificationAutoCollapseTask?.cancel()
            notificationAutoCollapseTask = nil
        }
    }

    func handlePointerExitedNotchSurface() {
        guard shouldTrackPointerInsideNotchSurface else {
            return
        }

        isPointerInsideNotchSurface = false

        guard shouldAutoCollapseOnMouseLeave else {
            return
        }

        guard !autoCollapseOnMouseLeaveRequiresPriorSurfaceEntry
                || autoCollapseSurfaceHasBeenEntered else {
            return
        }

        notchClose()
    }

    // MARK: - Notification surfaces

    func presentNotificationSurface(_ surface: NotchSurface) {
        guard surface.isNotificationCard else {
            return
        }

        guard !shouldPreserveCurrentNotificationSurface(against: surface) else {
            return
        }

        // During a film only a request may show, and not as a whole card.
        if let film = appModel?.extras.film, film.isOn {
            if let session = appModel?.sessions.first(where: { $0.id == surface.sessionID }), session.phase.requiresAttention {
                film.call(for: session.id)
            }
            return
        }

        appModel?.measuredNotificationContentHeight = 0
        NotificationSoundService.playNotification(isMuted: isSoundMuted)
        notchOpen(reason: .notification, surface: surface)
    }

    func shouldPreserveCurrentNotificationSurface(against candidate: NotchSurface) -> Bool {
        guard candidate.isNotificationCard,
              notchStatus == .opened,
              notchOpenReason == .notification,
              notchSurface.isNotificationCard,
              notchSurface != candidate else {
            return false
        }

        return isPointerInsideCurrentNotificationCard
    }

    func reconcileNotchSurfaceAfterStateChange() {
        // The card already tells what the user did, and then closes by itself.
        guard notchSurface.isNotificationCard, appModel?.extras.confirmation == nil else {
            return
        }

        let session = activeNotchCardSession
        guard notchSurface.matchesCurrentState(of: session) else {
            if notchOpenReason == .notification {
                notchClose()
            } else {
                notchSurface = .sessionList()
            }
            return
        }

        updateNotificationAutoCollapse()
    }

    func dismissNotificationSurfaceIfPresent(for sessionID: String) {
        guard notchSurface.sessionID == sessionID,
              notchOpenReason == .notification else {
            return
        }

        notchClose()
    }

    func dismissOverlayForJump() {
        guard isOverlayVisible else {
            return
        }

        notchClose()
    }

    private func updateNotificationAutoCollapse() {
        notificationAutoCollapseTask?.cancel()
        notificationAutoCollapseTask = nil

        guard notchStatus == .opened,
              notchOpenReason == .notification,
              notchSurface.autoDismissesWhenPresentedAsNotification(session: activeNotchCardSession) else {
            return
        }

        if overlayPanelController.isPointInExpandedArea(currentPointerLocation) {
            notePointerInsideNotchSurface()
            return
        }

        let delay = appModel?.asura.replyCardSeconds ?? AsuraPreferences().replyCardSeconds
        notificationAutoCollapseTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(delay))
            } catch {
                // Task was cancelled (e.g. a new event reset the timer).
                // Do NOT proceed — the replacement task owns the new timer.
                return
            }

            guard let self,
                  self.notchStatus == .opened,
                  self.notchOpenReason == .notification,
                  self.notchSurface.autoDismissesWhenPresentedAsNotification(session: self.activeNotchCardSession) else {
                return
            }

            guard !self.shouldDeferTimedNotificationAutoCollapse else {
                return
            }

            self.notchClose()
        }
    }

    var shouldDeferTimedNotificationAutoCollapse: Bool {
        isPointerInsideNotchSurface || isWritingMessage
            || overlayPanelController.isPointInExpandedArea(currentPointerLocation)
    }

    private var shouldTrackPointerInsideNotchSurface: Bool {
        shouldAutoCollapseOnMouseLeave
            || (notchStatus == .opened && notchOpenReason == .notification && notchSurface.isNotificationCard)
    }

    private var isPointerInsideCurrentNotificationCard: Bool {
        isPointerInsideNotchSurface
            || overlayPanelController.isPointInExpandedArea(currentPointerLocation)
    }

    // MARK: - Persistence

    private func persistOverlayDisplayPreference() {
        let defaults = UserDefaults.standard
        if overlayDisplaySelectionID == OverlayDisplayOption.automaticID {
            overlayDisplaySelectionTitle = nil
            defaults.removeObject(forKey: OverlayDisplayPreferencePolicy.preferenceDefaultsKey)
            defaults.removeObject(forKey: OverlayDisplayPreferencePolicy.preferenceTitleDefaultsKey)
        } else {
            if let selectedOption = overlayDisplayOptions.first(where: {
                $0.id == overlayDisplaySelectionID && $0.isAvailable
            }) {
                overlayDisplaySelectionTitle = selectedOption.title
            }
            defaults.set(
                overlayDisplaySelectionID,
                forKey: OverlayDisplayPreferencePolicy.preferenceDefaultsKey
            )
            if let overlayDisplaySelectionTitle {
                defaults.set(
                    overlayDisplaySelectionTitle,
                    forKey: OverlayDisplayPreferencePolicy.preferenceTitleDefaultsKey
                )
            }
        }
    }
}
