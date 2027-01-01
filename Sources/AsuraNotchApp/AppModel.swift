import AppKit
import Foundation
import Observation
import AsuraNotchCore
import SwiftUI

@MainActor
@Observable
final class AppModel {
    private static let soundMutedDefaultsKey = "overlay.sound.muted"
    private static let showDockIconDefaultsKey = "app.showDockIcon"
    private static let hapticFeedbackEnabledDefaultsKey = "app.hapticFeedbackEnabled"
    /// When true, click-outside does not dismiss the notch while any session
    /// is waiting for approval or an answer (#547).
    private static let keepNotchOpenUntilDecisionDefaultsKey = "app.keepNotchOpenUntilDecision"
    private static let notchRightSlotDefaultsKey = "appearance.island.v6.rightSlot"
    private static let notchCenterLabelDefaultsKey = "appearance.island.v6.centerLabel"
    private static let showCodexUsageDefaultsKey = "app.showCodexUsage"
    private static let suppressFrontmostNotificationsDefaultsKey = "app.suppressFrontmostNotifications"
    private static let legacyNotchSessionStateIndicatorDefaultsKey = "appearance.island.v8.stateIndicator"
    private static let legacyNotchSessionGroupDefaultsKey = "appearance.island.v8.sessionGroup"
    private static let legacyNotchSessionSortDefaultsKey = "appearance.island.v8.sessionSort"
    private static let legacyCompletedStaleThresholdDefaultsKey = "appearance.island.v8.completedStaleThreshold"
    private static let appearanceProfileSettingsDefaultsKey = "appearance.island.v8.settingsProfile"

    private static let syntheticClaudeSessionPrefix = "claude-process:"
    private static let jumpOverlayDismissLeadTime: Duration = .milliseconds(20)
    private static let agentsGridObservedSequenceLimit = 512
    static let hoverOpenDelay: TimeInterval = 0.15

    let lang = LanguageManager.shared

    var state = SessionState() {
        didSet {
            _cachedSessionBuckets = nil
            pruneAgentsGridObservationTicketsIfNeeded()
            bridgeServer.updateStateSnapshot(state)
            lid.update()
        }
    }
    @ObservationIgnored private var _cachedSessionBuckets: (primary: [AgentSession], overflow: [AgentSession])?

    /// Monotonic ticket assigned the first time a session ID shows up in the
    /// closed-island's right-slot surfaced set. Drives the grid's display
    /// order: newly-surfaced sessions always land at the end, and a session
    /// that briefly leaves (e.g. attachment flip) keeps its old slot when it
    /// returns. Persists for the process lifetime; session IDs are UUIDs so
    /// accumulation over time is bounded in practice.
    @ObservationIgnored private var _agentsGridObservedSequence: [String: Int] = [:]
    @ObservationIgnored private var _agentsGridNextTicket: Int = 0
    var selectedSessionID: String?
    let hooks = HookInstallationCoordinator()
    let overlay = OverlayUICoordinator()
    let discovery = SessionDiscoveryCoordinator()
    let monitoring = ProcessMonitoringCoordinator()
    let codexAppServer = CodexAppServerCoordinator()

    var notchStatus: NotchStatus {
        get { overlay.notchStatus }
        set { overlay.notchStatus = newValue }
    }
    var notchOpenReason: NotchOpenReason? {
        get { overlay.notchOpenReason }
        set { overlay.notchOpenReason = newValue }
    }
    var notchSurface: NotchSurface {
        get { overlay.notchSurface }
        set { overlay.notchSurface = newValue }
    }
    var isOverlayVisible: Bool { overlay.isOverlayVisible }
    var isOverlayCloseTransitionPending: Bool { overlay.isCloseTransitionPending }
    var isCodexSetupBusy: Bool { hooks.isCodexSetupBusy }
    var isClaudeHookSetupBusy: Bool { hooks.isClaudeHookSetupBusy }
    var isClaudeUsageSetupBusy: Bool { hooks.isClaudeUsageSetupBusy }
    var codexHookStatus: CodexHookInstallationStatus? { hooks.codexHookStatus }
    var claudeHookStatus: ClaudeHookInstallationStatus? { hooks.claudeHookStatus }
    var claudeStatusLineStatus: ClaudeStatusLineInstallationStatus? { hooks.claudeStatusLineStatus }
    var claudeUsageSnapshot: ClaudeUsageSnapshot? { hooks.claudeUsageSnapshot }
    var codexUsageSnapshot: CodexUsageSnapshot? { hooks.codexUsageSnapshot }
    var hooksBinaryURL: URL? { hooks.hooksBinaryURL }
    var codexHooksInstalled: Bool { hooks.codexHooksInstalled }
    var claudeHooksInstalled: Bool { hooks.claudeHooksInstalled }
    var qoderHooksInstalled: Bool { hooks.qoderHooksInstalled }
    var qwenCodeHooksInstalled: Bool { hooks.qwenCodeHooksInstalled }
    var factoryHooksInstalled: Bool { hooks.factoryHooksInstalled }
    var codebuddyHooksInstalled: Bool { hooks.codebuddyHooksInstalled }
    var qoderHookStatus: ClaudeHookInstallationStatus? { hooks.qoderHookStatus }
    var qwenCodeHookStatus: ClaudeHookInstallationStatus? { hooks.qwenCodeHookStatus }
    var factoryHookStatus: ClaudeHookInstallationStatus? { hooks.factoryHookStatus }
    var codebuddyHookStatus: ClaudeHookInstallationStatus? { hooks.codebuddyHookStatus }
    var isQoderHookSetupBusy: Bool { hooks.isQoderHookSetupBusy }
    var isQwenCodeHookSetupBusy: Bool { hooks.isQwenCodeHookSetupBusy }
    var isFactoryHookSetupBusy: Bool { hooks.isFactoryHookSetupBusy }
    var isCodebuddyHookSetupBusy: Bool { hooks.isCodebuddyHookSetupBusy }
    var openCodePluginInstalled: Bool { hooks.openCodePluginInstalled }
    var openCodePluginCurrent: Bool { hooks.openCodePluginStatus?.isCurrent == true }
    var claudeUsageInstalled: Bool { hooks.claudeUsageInstalled }
    var claudeHookStatusTitle: String { hooks.claudeHookStatusTitle }
    var claudeHookStatusSummary: String { hooks.claudeHookStatusSummary }
    var claudeUsageStatusTitle: String { hooks.claudeUsageStatusTitle }
    var claudeUsageStatusSummary: String { hooks.claudeUsageStatusSummary }
    var claudeUsageSummaryText: String? { hooks.claudeUsageSummaryText }
    var codexUsageStatusTitle: String { hooks.codexUsageStatusTitle }
    var codexUsageStatusSummary: String { hooks.codexUsageStatusSummary }
    var codexUsageSummaryText: String? { hooks.codexUsageSummaryText }
    var openCodePluginStatus: OpenCodePluginInstallationStatus? { hooks.openCodePluginStatus }
    var isOpenCodeSetupBusy: Bool { hooks.isOpenCodeSetupBusy }
    var openCodePluginStatusTitle: String { hooks.openCodePluginStatusTitle }
    var openCodePluginStatusSummary: String { hooks.openCodePluginStatusSummary }
    var healthReports: [HookHealthReport] { hooks.healthReports }
    var cursorHooksInstalled: Bool { hooks.cursorHooksInstalled }
    var isCursorHookSetupBusy: Bool { hooks.isCursorHookSetupBusy }
    var cursorHookStatus: CursorHookInstallationStatus? { hooks.cursorHookStatus }
    var cursorHookStatusTitle: String { hooks.cursorHookStatusTitle }
    var cursorHookStatusSummary: String { hooks.cursorHookStatusSummary }
    var geminiHooksInstalled: Bool { hooks.geminiHooksInstalled }
    var isGeminiHookSetupBusy: Bool { hooks.isGeminiHookSetupBusy }
    var geminiHookStatus: GeminiHookInstallationStatus? { hooks.geminiHookStatus }
    var geminiHookStatusTitle: String { hooks.geminiHookStatusTitle }
    var geminiHookStatusSummary: String { hooks.geminiHookStatusSummary }
    var hermesHooksInstalled: Bool { hooks.hermesHooksInstalled }
    var isHermesHookSetupBusy: Bool { hooks.isHermesHookSetupBusy }
    var hermesHookStatus: HermesHookInstallationStatus? { hooks.hermesHookStatus }
    var hermesHookStatusTitle: String { hooks.hermesHookStatusTitle }
    var hermesHookStatusSummary: String { hooks.hermesHookStatusSummary }
    var antigravityHooksInstalled: Bool { hooks.antigravityHooksInstalled }
    var antigravityHasManagedDefinition: Bool { hooks.antigravityHasManagedDefinition }
    var antigravityHookUpdateAvailable: Bool { hooks.antigravityHookUpdateAvailable }
    var isAntigravityHookSetupBusy: Bool { hooks.isAntigravityHookSetupBusy }
    var antigravityHookStatus: AntigravityHookInstallationStatus? { hooks.antigravityHookStatus }
    var antigravityHookStatusTitle: String { hooks.antigravityHookStatusTitle }
    var antigravityHookStatusSummary: String { hooks.antigravityHookStatusSummary }
    var antigravityHookConfigURL: URL { hooks.antigravityHookConfigURL }
    var kimiHooksInstalled: Bool { hooks.kimiHooksInstalled }
    var isKimiHookSetupBusy: Bool { hooks.isKimiHookSetupBusy }
    var kimiHookStatus: KimiHookInstallationStatus? { hooks.kimiHookStatus }
    var kimiHookStatusTitle: String { hooks.kimiHookStatusTitle }
    var kimiHookStatusSummary: String { hooks.kimiHookStatusSummary }
    var grokHooksInstalled: Bool { hooks.grokHooksInstalled }
    var isGrokHookSetupBusy: Bool { hooks.isGrokHookSetupBusy }
    var grokHookStatus: GrokHookInstallationStatus? { hooks.grokHookStatus }
    var grokHookStatusTitle: String { hooks.grokHookStatusTitle }
    var grokHookStatusSummary: String { hooks.grokHookStatusSummary }
    var zcodeHooksInstalled: Bool { hooks.zcodeHooksInstalled }
    var isZcodeHookSetupBusy: Bool { hooks.isZcodeHookSetupBusy }
    var zcodeHookStatus: ZCodeHookInstallationStatus? { hooks.zcodeHookStatus }
    var piExtensionInstalled: Bool { hooks.piExtensionInstalled }
    var ohMyPiExtensionInstalled: Bool { hooks.ohMyPiExtensionInstalled }
    var isPiSetupBusy: Bool { hooks.isPiSetupBusy }
    var isOhMyPiSetupBusy: Bool { hooks.isOhMyPiSetupBusy }
    var piExtensionStatus: PiExtensionInstallationStatus? { hooks.piExtensionStatus }
    var ohMyPiExtensionStatus: PiExtensionInstallationStatus? { hooks.ohMyPiExtensionStatus }
    var codexHookStatusTitle: String { hooks.codexHookStatusTitle }
    var codexHookStatusSummary: String { hooks.codexHookStatusSummary }

    /// Mirrors `AgentIntentStore.firstLaunchCompleted`. Onboarding sets this
    /// to true after the user completes (or explicitly skips) the flow;
    /// legacy migration also flips it for users upgrading with existing
    /// hooks.
    var firstLaunchCompleted: Bool {
        get { hooks.intentStore.firstLaunchCompleted }
        set { hooks.intentStore.firstLaunchCompleted = newValue }
    }

    /// True if at least one managed hook is currently present on disk.
    /// Drives the "configure agents" empty-state prompts in the island and
    /// the settings window.
    var hasAnyInstalledAgent: Bool {
        hooks.claudeHooksInstalled
            || hooks.codexHooksInstalled
            || hooks.cursorHooksInstalled
            || hooks.qoderHooksInstalled
            || hooks.qwenCodeHooksInstalled
            || hooks.factoryHooksInstalled
            || hooks.codebuddyHooksInstalled
            || hooks.openCodePluginInstalled
            || hooks.geminiHooksInstalled
            || hooks.antigravityHooksInstalled
            || hooks.kimiHooksInstalled
            || hooks.grokHooksInstalled
            || hooks.zcodeHooksInstalled
            || hooks.hermesHooksInstalled
            || hooks.piExtensionInstalled
            || hooks.ohMyPiExtensionInstalled
    }
    func refreshCodexHookStatus() { hooks.refreshCodexHookStatus() }
    func refreshClaudeHookStatus() { hooks.refreshClaudeHookStatus() }
    func refreshOpenCodePluginStatus() { hooks.refreshOpenCodePluginStatus() }
    func refreshCursorHookStatus() { hooks.refreshCursorHookStatus() }
    func refreshClaudeUsageState() { hooks.refreshClaudeUsageState() }
    func refreshCodexUsageState() { hooks.refreshCodexUsageState() }
    func installCodexHooks() { hooks.installCodexHooks() }
    func uninstallCodexHooks() { hooks.uninstallCodexHooks() }
    func installClaudeHooks() { hooks.installClaudeHooks() }
    func uninstallClaudeHooks() { hooks.uninstallClaudeHooks() }
    func installQoderHooks() { hooks.installQoderHooks() }
    func uninstallQoderHooks() { hooks.uninstallQoderHooks() }
    func installQwenCodeHooks() { hooks.installQwenCodeHooks() }
    func uninstallQwenCodeHooks() { hooks.uninstallQwenCodeHooks() }
    func installFactoryHooks() { hooks.installFactoryHooks() }
    func uninstallFactoryHooks() { hooks.uninstallFactoryHooks() }
    func installCodebuddyHooks() { hooks.installCodebuddyHooks() }
    func uninstallCodebuddyHooks() { hooks.uninstallCodebuddyHooks() }
    func refreshCCForkHookStatuses() { hooks.refreshCCForkHookStatuses() }
    func installOpenCodePlugin() { hooks.installOpenCodePlugin() }
    func uninstallOpenCodePlugin() { hooks.uninstallOpenCodePlugin() }
    func installCursorHooks() { hooks.installCursorHooks() }
    func uninstallCursorHooks() { hooks.uninstallCursorHooks() }
    func refreshGeminiHookStatus() { hooks.refreshGeminiHookStatus() }
    func installGeminiHooks() { hooks.installGeminiHooks() }
    func uninstallGeminiHooks() { hooks.uninstallGeminiHooks() }
    func refreshAntigravityHookStatus() { hooks.refreshAntigravityHookStatus() }
    func installAntigravityHooks() { hooks.installAntigravityHooks() }
    func uninstallAntigravityHooks() { hooks.uninstallAntigravityHooks() }
    func refreshKimiHookStatus() { hooks.refreshKimiHookStatus() }
    func installKimiHooks() { hooks.installKimiHooks() }
    func uninstallKimiHooks() { hooks.uninstallKimiHooks() }
    func refreshGrokHookStatus() { hooks.refreshGrokHookStatus() }
    func installGrokHooks() { hooks.installGrokHooks() }
    func uninstallGrokHooks() { hooks.uninstallGrokHooks() }
    func refreshZcodeHookStatus() { hooks.refreshZcodeHookStatus() }
    func installZcodeHooks() { hooks.installZcodeHooks() }
    func uninstallZcodeHooks() { hooks.uninstallZcodeHooks() }
    func installHermesHooks() { hooks.installHermesHooks() }
    func uninstallHermesHooks() { hooks.uninstallHermesHooks() }
    func refreshPiExtensionStatuses() { hooks.refreshPiExtensionStatuses() }
    func installPiExtension() { hooks.installPiExtension() }
    func uninstallPiExtension() { hooks.uninstallPiExtension() }
    func installOhMyPiExtension() { hooks.installOhMyPiExtension() }
    func uninstallOhMyPiExtension() { hooks.uninstallOhMyPiExtension() }
    func installClaudeUsageBridge() { hooks.installClaudeUsageBridge() }
    func uninstallClaudeUsageBridge() { hooks.uninstallClaudeUsageBridge() }
    func updateClaudeConfigDirectory(to newDirectory: URL?) { hooks.updateClaudeConfigDirectory(to: newDirectory) }
    func runHealthChecks() { hooks.runHealthChecks() }
    func repairHooks() {
        Task { @MainActor in
            await hooks.repairHooksIfNeeded()
        }
    }
    var isBridgeReady = false
    var lastActionMessage = "Waiting for agent hook events..." {
        didSet {
            guard lastActionMessage != oldValue else {
                return
            }

        }
    }
    var isResolvingInitialLiveSessions: Bool {
        get { monitoring.isResolvingInitialLiveSessions }
        set { monitoring.isResolvingInitialLiveSessions = newValue }
    }
    var overlayDisplayOptions: [OverlayDisplayOption] {
        get { overlay.overlayDisplayOptions }
        set { overlay.overlayDisplayOptions = newValue }
    }
    var overlayPlacementDiagnostics: OverlayPlacementDiagnostics? {
        get { overlay.overlayPlacementDiagnostics }
        set { overlay.overlayPlacementDiagnostics = newValue }
    }
    var showDockIcon: Bool = false {
        didSet {
            guard hasFinishedInit, showDockIcon != oldValue else { return }
            UserDefaults.standard.set(showDockIcon, forKey: Self.showDockIconDefaultsKey)
            NSApp.setActivationPolicy(showDockIcon ? .regular : .accessory)
            if !showDockIcon {
                // macOS does not immediately refresh the Dock when switching to
                // .accessory at runtime. Briefly activating another app forces
                // the Dock to drop the icon.
                NSApp.hide(nil)
                DispatchQueue.main.async {
                    NSApp.unhide(nil)
                }
            }
        }
    }
    var hapticFeedbackEnabled: Bool = false {
        didSet {
            guard hasFinishedInit, hapticFeedbackEnabled != oldValue else { return }
            UserDefaults.standard.set(hapticFeedbackEnabled, forKey: Self.hapticFeedbackEnabledDefaultsKey)
        }
    }
    /// Keep the island open until the user acts on a pending approval /
    /// question surface (Settings → General). Opt-in: permission and
    /// question cards never auto-collapse, so with this on the only way to
    /// get rid of one is to answer it — clicking into the terminal to type
    /// the answer no longer dismisses the card.
    var keepNotchOpenUntilDecision: Bool = false {
        didSet {
            guard hasFinishedInit, keepNotchOpenUntilDecision != oldValue else { return }
            UserDefaults.standard.set(keepNotchOpenUntilDecision, forKey: Self.keepNotchOpenUntilDecisionDefaultsKey)
        }
    }
    let extras = NotchExtras()
    let lid = LidAwake()
    let shortcuts = NotchShortcuts()
    var asura = AsuraPreferences() {
        didSet {
            guard hasFinishedInit, asura != oldValue else { return }
            if asura.features != oldValue.features {
                extras.featuresChanged(added: asura.features.subtracting(oldValue.features))
            }
            do {
                UserDefaults.standard.set(try JSONEncoder().encode(asura), forKey: AsuraPreferences.defaultsKey)
            } catch {
                lastActionMessage = "Could not save the Asura settings: \(error.localizedDescription)"
            }
            refreshOverlayPlacementIfVisible()
        }
    }
    var showCodexUsage: Bool = false {
        didSet {
            guard hasFinishedInit, showCodexUsage != oldValue else { return }
            UserDefaults.standard.set(showCodexUsage, forKey: Self.showCodexUsageDefaultsKey)
        }
    }
    var suppressFrontmostNotifications: Bool = true {
        didSet {
            guard hasFinishedInit, suppressFrontmostNotifications != oldValue else { return }
            UserDefaults.standard.set(suppressFrontmostNotifications, forKey: Self.suppressFrontmostNotificationsDefaultsKey)
        }
    }
    var launchAtLoginEnabled: Bool = false {
        didSet {
            guard !isApplyingLaunchAtLogin, hasFinishedInit, launchAtLoginEnabled != oldValue else { return }
            do {
                try LaunchAtLoginService.shared.setEnabled(launchAtLoginEnabled)
            } catch {
                isApplyingLaunchAtLogin = true
                launchAtLoginEnabled = oldValue
                isApplyingLaunchAtLogin = false
                presentLaunchAtLoginError(error)
            }
        }
    }
    private func presentLaunchAtLoginError(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = lang.t("settings.general.launchAtLogin")
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
    @ObservationIgnored
    private var isApplyingLaunchAtLogin = false
    var isSoundMuted = false {
        didSet {
            guard isSoundMuted != oldValue else {
                return
            }

            UserDefaults.standard.set(isSoundMuted, forKey: Self.soundMutedDefaultsKey)
            lastActionMessage = isSoundMuted
                ? "Notch sound notifications muted."
                : "Notch sound notifications enabled."
        }
    }
    var selectedSoundName: String = NotificationSoundService.defaultSoundName {
        didSet {
            guard selectedSoundName != oldValue else { return }
            NotificationSoundService.selectedSoundName = selectedSoundName
        }
    }
    var overlayDisplaySelectionID: String {
        get { overlay.overlayDisplaySelectionID }
        set { overlay.overlayDisplaySelectionID = newValue }
    }

    // MARK: - Appearance

    var appearanceSettingsProfile: NotchAppearanceDisplayProfile = .topBar {
        didSet {
            guard appearanceSettingsProfile != oldValue else { return }
            UserDefaults.standard.set(appearanceSettingsProfile.rawValue, forKey: Self.appearanceProfileSettingsDefaultsKey)
        }
    }

    private var notchAppearancePreferences = NotchAppearancePreferences() {
        didSet {
            guard notchAppearancePreferences != oldValue else { return }
            persistAppearancePreferences(notchAppearancePreferences, for: .notch)
            if activeAppearanceProfile == .notch { appearancePreferencesDidChange(oldValue: oldValue, newValue: notchAppearancePreferences) }
        }
    }

    private var topBarAppearancePreferences = NotchAppearancePreferences() {
        didSet {
            guard topBarAppearancePreferences != oldValue else { return }
            persistAppearancePreferences(topBarAppearancePreferences, for: .topBar)
            if activeAppearanceProfile == .topBar { appearancePreferencesDidChange(oldValue: oldValue, newValue: topBarAppearancePreferences) }
        }
    }

    /// Runtime profile selected from current overlay placement. External
    /// displays use the top-bar presentation; built-in notch displays keep
    /// notch-aware geometry and their own persisted appearance choices.
    var activeAppearanceProfile: NotchAppearanceDisplayProfile {
        overlayPlacementDiagnostics?.mode == .notch ? .notch : .topBar
    }

    var notchRightSlot: NotchRightSlot {
        get { appearancePreferences(for: activeAppearanceProfile).rightSlot }
        set { updateAppearancePreferences(for: activeAppearanceProfile) { $0.rightSlot = newValue } }
    }

    var notchCenterLabel: NotchCenterLabel {
        get { appearancePreferences(for: activeAppearanceProfile).centerLabel }
        set { updateAppearancePreferences(for: activeAppearanceProfile) { $0.centerLabel = newValue } }
    }

    var notchUsageDisplay: NotchUsageDisplay {
        get { appearancePreferences(for: activeAppearanceProfile).usageDisplay }
        set { updateAppearancePreferences(for: activeAppearanceProfile) { $0.usageDisplay = newValue } }
    }

    var notchSessionStateIndicator: NotchSessionStateIndicator {
        get { appearancePreferences(for: activeAppearanceProfile).sessionStateIndicator }
        set { updateAppearancePreferences(for: activeAppearanceProfile) { $0.sessionStateIndicator = newValue } }
    }

    var notchSessionGroup: NotchSessionGroup {
        get { appearancePreferences(for: activeAppearanceProfile).sessionGroup }
        set { updateAppearancePreferences(for: activeAppearanceProfile) { $0.sessionGroup = newValue } }
    }

    var notchSessionSort: NotchSessionSort {
        get { appearancePreferences(for: activeAppearanceProfile).sessionSort }
        set { updateAppearancePreferences(for: activeAppearanceProfile) { $0.sessionSort = newValue } }
    }

    var completedStaleThreshold: NotchCompletedStaleThreshold {
        get { appearancePreferences(for: activeAppearanceProfile).completedStaleThreshold }
        set { updateAppearancePreferences(for: activeAppearanceProfile) { $0.completedStaleThreshold = newValue } }
    }

    var notchIdleSessions: NotchIdleSessions {
        get { appearancePreferences(for: activeAppearanceProfile).idleSessions }
        set { updateAppearancePreferences(for: activeAppearanceProfile) { $0.idleSessions = newValue } }
    }

    var notchBackgroundStyle: NotchBackgroundStyle {
        get { appearancePreferences(for: activeAppearanceProfile).background }
        set { updateAppearancePreferences(for: activeAppearanceProfile) { $0.background = newValue } }
    }

    @ObservationIgnored
    var openSettingsWindow: (() -> Void)?
    var isSettingsOpen = false

    @ObservationIgnored
    private var hasFinishedInit = false

    func appearancePreferences(for profile: NotchAppearanceDisplayProfile) -> NotchAppearancePreferences {
        switch profile {
        case .notch: notchAppearancePreferences
        case .topBar: topBarAppearancePreferences
        }
    }

    func updateAppearancePreferences(
        for profile: NotchAppearanceDisplayProfile,
        _ update: (inout NotchAppearancePreferences) -> Void
    ) {
        switch profile {
        case .notch:
            update(&notchAppearancePreferences)
        case .topBar:
            update(&topBarAppearancePreferences)
        }
    }

    private func appearancePreferencesDidChange(
        oldValue: NotchAppearancePreferences,
        newValue: NotchAppearancePreferences
    ) {
        if oldValue.sessionGroup != newValue.sessionGroup ||
            oldValue.sessionSort != newValue.sessionSort ||
            oldValue.completedStaleThreshold != newValue.completedStaleThreshold {
            _cachedSessionBuckets = nil
        }
        refreshOverlayPlacementIfVisible()
    }

    private func persistAppearancePreferences(
        _ preferences: NotchAppearancePreferences,
        for profile: NotchAppearanceDisplayProfile
    ) {
        let defaults = UserDefaults.standard
        defaults.set(preferences.rightSlot.rawValue, forKey: Self.appearanceDefaultsKey(profile, "rightSlot"))
        defaults.set(preferences.centerLabel.rawValue, forKey: Self.appearanceDefaultsKey(profile, "centerLabel"))
        defaults.set(preferences.usageDisplay.rawValue, forKey: Self.appearanceDefaultsKey(profile, "usageDisplay"))
        defaults.set(preferences.sessionStateIndicator.rawValue, forKey: Self.appearanceDefaultsKey(profile, "stateIndicator"))
        defaults.set(preferences.sessionGroup.rawValue, forKey: Self.appearanceDefaultsKey(profile, "sessionGroup"))
        defaults.set(preferences.sessionSort.rawValue, forKey: Self.appearanceDefaultsKey(profile, "sessionSort"))
        defaults.set(preferences.completedStaleThreshold.rawValue, forKey: Self.appearanceDefaultsKey(profile, "completedStaleThreshold"))
        defaults.set(preferences.idleSessions.rawValue, forKey: Self.appearanceDefaultsKey(profile, "idleSessions"))
        defaults.set(preferences.background.rawValue, forKey: Self.appearanceDefaultsKey(profile, "background"))
    }

    @ObservationIgnored
    private var bridgeTask: Task<Void, Never>?

    @ObservationIgnored
    private var bridgeReconnectTask: Task<Void, Never>?

    @ObservationIgnored
    private var hasStarted = false

    @ObservationIgnored
    private let bridgeServer = BridgeServer()

    @ObservationIgnored
    private var bridgeClient = LocalBridgeClient()

    @ObservationIgnored
    private let terminalJumpAction: @Sendable (JumpTarget) throws -> String

    @ObservationIgnored
    private let isNotificationSessionAlreadyFrontmost: @Sendable (AgentSession) async -> Bool


    @ObservationIgnored
    private var jumpTask: Task<Void, Never>?

    @ObservationIgnored
    private var notificationPresentationTask: Task<Void, Never>?

    private static func appearanceDefaultsKey(_ profile: NotchAppearanceDisplayProfile, _ name: String) -> String {
        "appearance.island.v8.\(profile.rawValue).\(name)"
    }

    private static func loadAppearancePreferences(for profile: NotchAppearanceDisplayProfile) -> NotchAppearancePreferences {
        let defaults = UserDefaults.standard
        return NotchAppearancePreferences(
            rightSlot: NotchRightSlot(
                rawValue: defaults.string(forKey: appearanceDefaultsKey(profile, "rightSlot"))
                    ?? defaults.string(forKey: notchRightSlotDefaultsKey)
                    ?? ""
            ) ?? .sign,
            centerLabel: NotchCenterLabel(
                rawValue: defaults.string(forKey: appearanceDefaultsKey(profile, "centerLabel"))
                    ?? defaults.string(forKey: notchCenterLabelDefaultsKey)
                    ?? ""
            ) ?? .agentAction,
            usageDisplay: NotchUsageDisplay(
                rawValue: defaults.string(forKey: appearanceDefaultsKey(profile, "usageDisplay"))
                    ?? ""
            ) ?? .compact,
            sessionStateIndicator: NotchSessionStateIndicator(
                rawValue: defaults.string(forKey: appearanceDefaultsKey(profile, "stateIndicator"))
                    ?? defaults.string(forKey: legacyNotchSessionStateIndicatorDefaultsKey)
                    ?? ""
            ) ?? .animatedDot,
            sessionGroup: NotchSessionGroup(
                rawValue: defaults.string(forKey: appearanceDefaultsKey(profile, "sessionGroup"))
                    ?? defaults.string(forKey: legacyNotchSessionGroupDefaultsKey)
                    ?? ""
            ) ?? .none,
            sessionSort: NotchSessionSort(
                rawValue: defaults.string(forKey: appearanceDefaultsKey(profile, "sessionSort"))
                    ?? defaults.string(forKey: legacyNotchSessionSortDefaultsKey)
                    ?? ""
            ) ?? .attention,
            completedStaleThreshold: NotchCompletedStaleThreshold(
                rawValue: defaults.string(forKey: appearanceDefaultsKey(profile, "completedStaleThreshold"))
                    ?? defaults.string(forKey: legacyCompletedStaleThresholdDefaultsKey)
                    ?? ""
            ) ?? .fiveMinutes,
            idleSessions: NotchIdleSessions(
                rawValue: defaults.string(forKey: appearanceDefaultsKey(profile, "idleSessions"))
                    ?? ""
            ) ?? .oneLine,
            background: NotchBackgroundStyle(
                rawValue: defaults.string(forKey: appearanceDefaultsKey(profile, "background"))
                    ?? ""
            ) ?? .graphite
        )
    }

    init(
        terminalJumpAction: @escaping @Sendable (JumpTarget) throws -> String = { target in
            try TerminalJumpService().jump(to: target)
        },
        isNotificationSessionAlreadyFrontmost: @escaping @Sendable (AgentSession) async -> Bool = { session in
            await ForegroundTerminalSessionProbe().matches(session: session)
        }
    ) {
        self.terminalJumpAction = terminalJumpAction
        self.isNotificationSessionAlreadyFrontmost = isNotificationSessionAlreadyFrontmost
        UserDefaults.standard.register(defaults: [
            Self.showDockIconDefaultsKey: false,
            Self.hapticFeedbackEnabledDefaultsKey: false,
            Self.keepNotchOpenUntilDecisionDefaultsKey: false,
            Self.suppressFrontmostNotificationsDefaultsKey: true,
        ])
        isSoundMuted = UserDefaults.standard.bool(forKey: Self.soundMutedDefaultsKey)
        selectedSoundName = NotificationSoundService.selectedSoundName
        showDockIcon = UserDefaults.standard.bool(forKey: Self.showDockIconDefaultsKey)
        hapticFeedbackEnabled = UserDefaults.standard.bool(forKey: Self.hapticFeedbackEnabledDefaultsKey)
        keepNotchOpenUntilDecision = UserDefaults.standard.bool(forKey: Self.keepNotchOpenUntilDecisionDefaultsKey)
        if let data = UserDefaults.standard.data(forKey: AsuraPreferences.defaultsKey) {
            do {
                asura = try JSONDecoder().decode(AsuraPreferences.self, from: data)
            } catch {
                lastActionMessage = "Could not read the Asura settings: \(error.localizedDescription)"
            }
        }
        suppressFrontmostNotifications = UserDefaults.standard.bool(forKey: Self.suppressFrontmostNotificationsDefaultsKey)
        if UserDefaults.standard.object(forKey: Self.showCodexUsageDefaultsKey) != nil {
            showCodexUsage = UserDefaults.standard.bool(forKey: Self.showCodexUsageDefaultsKey)
        } else {
            showCodexUsage = FileManager.default.fileExists(
                atPath: CodexRolloutDiscovery.defaultRootURL.path
            )
        }
        launchAtLoginEnabled = LaunchAtLoginService.shared.isEnabled
        appearanceSettingsProfile = NotchAppearanceDisplayProfile(
            rawValue: UserDefaults.standard.string(forKey: Self.appearanceProfileSettingsDefaultsKey) ?? ""
        ) ?? (NSScreen.screens.contains { $0.safeAreaInsets.top > 0 } ? .notch : .topBar)
        notchAppearancePreferences = Self.loadAppearancePreferences(for: .notch)
        topBarAppearancePreferences = Self.loadAppearancePreferences(for: .topBar)
        overlay.appModel = self
        extras.start(with: self)
        overlay.restoreDisplayPreference()
        overlay.startObservingDisplayChanges()
        overlay.onStatusMessage = { [weak self] message in
            self?.lastActionMessage = message
        }
        overlay.activeNotchCardSessionAccessor = { [weak self] in
            self?.activeNotchCardSession
        }
        overlay.isSoundMutedAccessor = { [weak self] in
            self?.isSoundMuted ?? false
        }

        hooks.onUsageRead = { [weak self] in
            self?.extras.checkLimits()
        }
        hooks.onStatusMessage = { [weak self] message in
            self?.lastActionMessage = message
        }

        discovery.syntheticClaudeSessionPrefix = Self.syntheticClaudeSessionPrefix
        discovery.onStatusMessage = { [weak self] message in
            self?.lastActionMessage = message
        }
        discovery.stateAccessor = { [weak self] in self?.state ?? SessionState() }
        discovery.stateUpdater = { [weak self] in self?.state = $0 }
        discovery.onStateChanged = { [weak self] in
            self?.synchronizeSelection()
            self?.refreshOverlayPlacementIfVisible()
        }
        discovery.onAgentEvent = { [weak self] event in
            self?.applyTrackedEvent(
                event,
                updateLastActionMessage: false,
                ingress: .rollout
            )
        }

        discovery.codexRolloutWatcher.eventHandler = { [weak self] event in
            Task { @MainActor [weak self] in
                self?.applyTrackedEvent(
                    event,
                    updateLastActionMessage: false,
                    ingress: .rollout
                )
            }
        }

        codexAppServer.onEvent = { [weak self] event in
            self?.applyTrackedEvent(event, ingress: .bridge)
        }
        codexAppServer.onStatusMessage = { [weak self] message in
            self?.lastActionMessage = message
        }
        codexAppServer.isSessionTracked = { [weak self] id in
            self?.state.session(id: id) != nil
        }

        monitoring.syntheticClaudeSessionPrefix = Self.syntheticClaudeSessionPrefix
        monitoring.stateAccessor = { [weak self] in self?.state ?? SessionState() }
        monitoring.stateUpdater = { [weak self] in self?.state = $0 }
        monitoring.onSessionsReconciled = { [weak self] in
            self?.synchronizeSelection()
            self?.refreshOverlayPlacementIfVisible()
        }
        monitoring.onPersistenceNeeded = { [weak self] in
            self?.discovery.scheduleCodexSessionPersistence()
            self?.discovery.scheduleClaudeSessionPersistence()
            self?.discovery.scheduleOpenCodeSessionPersistence()
            self?.discovery.scheduleCursorSessionPersistence()
            self?.discovery.schedulePiSessionPersistence()
            self?.discovery.scheduleAntigravitySessionPersistence()
        }
        monitoring.onCodexAppRunningChanged = { [weak self] isRunning in
            guard let self else { return }
            if isRunning {
                self.codexAppServer.ensureConnected()
            } else {
                self.codexAppServer.disconnect()
            }
        }
        monitoring.onCodexAppMaintenanceTick = { [weak self] in
            self?.discovery.maintainCodexAppSessionsIfNeeded()
        }
        refreshOverlayDisplayConfiguration()
        hasFinishedInit = true
    }

    var sessions: [AgentSession] {
        state.sessions
    }

    var allSessions: [AgentSession] {
        state.sessions
    }

    /// Measured by SwiftUI GeometryReader in notification mode. Used by panel controller for sizing.
    /// Uses a tolerance of 2pt to avoid infinite layout loops caused by floating-point jitter
    /// in GeometryReader measurements across consecutive layout passes.
    /// Session whose full last reply is open in the session list.
    var expandedReplySessionID: String? {
        didSet {
            guard expandedReplySessionID != oldValue else { return }
            expandedReplyHeight = 0
            overlay.refreshOverlayPlacementIfVisible()
        }
    }

    /// Measured height of that reply, so the panel can grow to fit it.
    var expandedReplyHeight: CGFloat = 0 {
        didSet {
            if expandedReplyHeight > 0, abs(expandedReplyHeight - oldValue) >= 2 {
                overlay.refreshOverlayPlacementIfVisible()
            }
        }
    }

    var measuredNotificationContentHeight: CGFloat = 0 {
        didSet {
            let delta = abs(measuredNotificationContentHeight - oldValue)
            if delta >= 2, measuredNotificationContentHeight > 0 {
                overlay.refreshOverlayPlacementIfVisible()
            }
        }
    }

    var surfacedSessions: [AgentSession] {
        sessionBuckets.primary
    }

    var recentSessions: [AgentSession] {
        sessionBuckets.overflow
    }

    var notchListSessions: [AgentSession] {
        notchSessionSections.flatMap(\.sessions)
    }

    var notchSessionSections: [NotchSessionSection] {
        let threshold = completedStaleThreshold.seconds
        let missed = extras.focusSummary?.sessionIDs
        let sessions = sortNotchSessions(surfacedSessions).filter {
            // After the focus time only what is new.
            if let missed { return missed.contains($0.id) || $0.phase.requiresAttention }
            return notchIdleSessions != .hidden || !$0.isIdleInNotch(at: .now, threshold: threshold)
        }
        switch notchSessionGroup {
        case .none:
            return [
                NotchSessionSection(
                    id: "all",
                    title: "island.section.sessions",
                    sessions: sessions
                )
            ]
        case .state:
            return stateGroupedSections(for: sessions)
        case .agent:
            return AgentTool.allCases.compactMap { tool in
                let list = sessions.filter { $0.tool == tool }
                guard !list.isEmpty else { return nil }
                return NotchSessionSection(id: "agent-\(tool.rawValue)", title: tool.displayName, sessions: list)
            }
        case .project:
            let names = Set(sessions.map(projectGroupName(for:))).sorted {
                $0.localizedStandardCompare($1) == .orderedAscending
            }
            return names.compactMap { name in
                let list = sessions.filter { projectGroupName(for: $0) == name }
                guard !list.isEmpty else { return nil }
                return NotchSessionSection(id: "project-\(name)", title: name, sessions: list)
            }
        }
    }

    var liveSessionCount: Int {
        surfacedSessions.count
    }

    var liveAttentionCount: Int {
        surfacedSessions.filter { $0.phase.requiresAttention }.count
    }

    var liveRunningCount: Int {
        surfacedSessions.filter { $0.phase == .running }.count
    }

    private func sortNotchSessions(_ sessions: [AgentSession]) -> [AgentSession] {
        switch notchSessionSort {
        case .attention:
            // Who waits for the user, who stopped, what is done, what is at work, and the rest.
            let now = Date.now
            let groups = Dictionary(grouping: sessions) { session in
                if needsUser(session, at: now) { return session.phase.requiresAttention ? 0 : 1 }
                if session.phase == .running { return 3 }
                return session.isIdleInNotch(at: now, threshold: completedStaleThreshold.seconds) ? 4 : 2
            }
            return (0...4).flatMap { groups[$0] ?? [] }
        case .lastUpdate:
            return sessions.sorted { lhs, rhs in
                if lhs.notchActivityDate == rhs.notchActivityDate {
                    return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
                }
                return lhs.notchActivityDate > rhs.notchActivityDate
            }
        }
    }

    /// Waits for an answer, or stopped before it was done.
    func needsUser(_ session: AgentSession, at date: Date) -> Bool {
        session.phase.requiresAttention || (session.phase == .completed && session.lastTurnFailed
            && !session.isIdleInNotch(at: date, threshold: completedStaleThreshold.seconds))
    }

    /// The last session above the line that parts who needs the user from the others.
    var lastSessionNeedingUser: String? {
        guard notchSessionSort == .attention, notchSessionGroup == .none else { return nil }
        let sessions = notchListSessions, now = Date.now
        let count = sessions.prefix { needsUser($0, at: now) }.count
        return count > 0 && count < sessions.count ? sessions[count - 1].id : nil
    }

    private func stateGroupedSections(for sessions: [AgentSession]) -> [NotchSessionSection] {
        let definitions: [(id: String, title: String, include: (AgentSession) -> Bool)] = [
            ("approval", "island.section.needsApproval", { $0.phase == .waitingForApproval }),
            ("answer", "island.section.needsAnswer", { $0.phase == .waitingForAnswer }),
            ("running", "island.section.inProgress", { $0.phase == .running }),
            ("done", "island.section.justDone", { [completedStaleThreshold] session in
                session.phase == .completed
                    && !session.isStaleCompletedForNotch(at: .now, threshold: completedStaleThreshold.seconds)
            }),
            ("idle", "island.section.idle", { [completedStaleThreshold] session in
                session.phase == .completed
                    && session.isStaleCompletedForNotch(at: .now, threshold: completedStaleThreshold.seconds)
            }),
        ]

        return definitions.compactMap { definition in
            let list = sessions.filter(definition.include)
            guard !list.isEmpty else { return nil }
            return NotchSessionSection(id: "state-\(definition.id)", title: definition.title, sessions: list)
        }
    }

    func projectGroupName(for session: AgentSession) -> String {
        if let workspace = session.jumpTarget?.workspaceName.trimmingCharacters(in: .whitespacesAndNewlines),
           !workspace.isEmpty {
            return workspace
        }

        let title = session.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return session.tool.displayName }

        let pieces = title.split(separator: "·", maxSplits: 1).map {
            String($0).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return pieces.last?.isEmpty == false ? pieces.last! : title
    }

    // MARK: - v6 closed-island derivation

    /// The aggregate UnifiedBars state for the closed island. Waiting beats
    /// running; everything else is idle. Completed sessions are absorbed
    /// directly into idle so the pill never stops on a tick glyph.
    var notchClosedMode: UnifiedBars.Mode {
        let sessions = surfacedSessions
        if sessions.contains(where: { $0.phase.requiresAttention }) { return .waiting }
        if sessions.contains(where: { $0.phase == .running })       { return .running }
        return .idle
    }

    /// The spotlight session powering the center label (if any). Attention
    /// sessions first, then the most recent running one, then whatever's
    /// first.
    var notchClosedSpotlight: AgentSession? {
        surfacedSessions.first(where: { $0.phase.requiresAttention })
            ?? surfacedSessions.first(where: { $0.phase == .running })
            ?? surfacedSessions.first
    }

    /// Text to show in the closed island's center label. Respects the
    /// `notchCenterLabel` user preference.
    func notchClosedLabel() -> String? {
        guard notchCenterLabel != .off,
              let session = notchClosedSpotlight else { return nil }

        switch notchCenterLabel {
        case .off:
            return nil
        case .sessionName:
            let workspace = session.jumpTarget?.workspaceName ?? ""
            if !workspace.isEmpty { return workspace }
            return session.title.isEmpty ? session.tool.displayName : session.title
        case .agentAction:
            let action = session.displayCurrentToolName
            if let action, !action.isEmpty {
                return "\(session.tool.displayName) · \(action)"
            }
            return session.tool.displayName
        }
    }

    /// Right-slot payload derived from the user's `notchRightSlot`
    /// preference and current live state. Returns nil when the preference
    /// is `.none` or there's nothing meaningful to show.
    func notchClosedRightSlotContent() -> NotchRightSlotContent? {
        let sessions = surfacedSessions
        switch notchRightSlot {
        case .none:
            return nil
        case .sign:
            if liveAttentionCount > 0 { return .sign(.needsYou(liveAttentionCount)) }
            if liveRunningCount > 0 { return .sign(.working(liveRunningCount)) }
            guard let latest = surfacedSessions.max(by: { $0.updatedAt < $1.updatedAt }) else { return nil }
            guard Date.now.timeIntervalSince(latest.updatedAt) <= AsuraMood.finishedDuration else { return .sign(.resting) }
            return .sign(latest.lastTurnFailed ? .failed : .done)
        case .count:
            let n = sessions.count
            guard n > 0 else { return nil }
            return .count(n)
        case .usage:
            // Nothing to show until an agent has reported its usage once.
            return usageLimits.first.map { .usage(Int($0.currentPercent(at: .now).rounded())) }
        case .agents:
            // Display order = order-of-first-observation-in-the-island. A
            // session that later flips visibility (e.g. attachment churn,
            // completed↔running) keeps its existing slot instead of being
            // reshuffled by session.firstSeenAt, which tracks the historical
            // event time and can be older than visible peers. Bulk-observing
            // N sessions at once (e.g. at app launch) breaks the tie by
            // session.firstSeenAt so historical order is preserved.
            stampAgentsGridObservationTickets(for: sessions)
            let ordered = sessions.sorted { a, b in
                let ta = _agentsGridObservedSequence[a.id] ?? .max
                let tb = _agentsGridObservedSequence[b.id] ?? .max
                if ta != tb { return ta < tb }
                return a.id < b.id
            }
            var cells: [AgentGridCell] = []
            if ordered.count <= 9 {
                cells = ordered.map(Self.agentsGridCell(for:))
            } else {
                cells = ordered.prefix(7).map(Self.agentsGridCell(for:))
                cells.append(.overflow(ordered.count - 7))
            }
            return cells.isEmpty ? nil : .agents(cells)
        }
    }

    /// Every known limit, Claude's 5-hour one first.
    var usageLimits: [UsageLimit] {
        var limits: [UsageLimit] = []
        for (window, label) in [(claudeUsageSnapshot?.fiveHour, "5h"), (claudeUsageSnapshot?.sevenDay, "7d")] {
            guard let window else { continue }
            limits.append(UsageLimit(
                id: "claude-\(label)", agent: "Claude", label: label, percent: window.usedPercentage, resetsAt: window.resetsAt
            ))
        }
        if showCodexUsage, let windows = codexUsageSnapshot?.windows {
            limits += windows.map {
                UsageLimit(id: "codex-\($0.key)", agent: "Codex", label: $0.label, percent: $0.usedPercentage, resetsAt: $0.resetsAt)
            }
        }
        return limits
    }

    /// The request on screen that ⌘Y, ⌘N and ⌘1–4 answer.
    var shortcutTarget: ShortcutTarget? {
        guard asura.features.contains(.shortcuts), notchStatus == .opened else { return nil }
        let card = activeNotchCardSession
        guard let session = card?.phase.requiresAttention == true
            ? card : (notchOpenReason == .notification ? nil : notchListSessions.first { $0.phase.requiresAttention }) else { return nil }
        if session.phase == .waitingForApproval, let request = session.permissionRequest, !request.requiresTerminalApproval {
            return ShortcutTarget(sessionID: session.id, requestID: request.id, optionCount: nil)
        }
        if session.phase == .waitingForAnswer, let prompt = session.questionPrompt, session.tool != .antigravity {
            let count = prompt.questions.first?.options.count ?? prompt.options.count
            return ShortcutTarget(sessionID: session.id, requestID: prompt.id, optionCount: min(4, count))
        }
        return nil
    }

    private func stampAgentsGridObservationTickets(for sessions: [AgentSession]) {
        let newcomers = sessions.filter { _agentsGridObservedSequence[$0.id] == nil }
        guard !newcomers.isEmpty else { return }
        let orderedNewcomers = newcomers.sorted { a, b in
            if a.firstSeenAt != b.firstSeenAt { return a.firstSeenAt < b.firstSeenAt }
            return a.id < b.id
        }
        for session in orderedNewcomers {
            _agentsGridObservedSequence[session.id] = _agentsGridNextTicket
            _agentsGridNextTicket += 1
        }
    }

    private func pruneAgentsGridObservationTicketsIfNeeded() {
        guard _agentsGridObservedSequence.count > Self.agentsGridObservedSequenceLimit else {
            return
        }

        let liveIDs = Set(state.sessions.map(\.id))
        let retainedHistoricalCapacity = max(Self.agentsGridObservedSequenceLimit - liveIDs.count, 0)
        let retainedHistoricalIDs = _agentsGridObservedSequence
            .filter { !liveIDs.contains($0.key) }
            .sorted { $0.value > $1.value }
            .prefix(retainedHistoricalCapacity)
            .map(\.key)
        let retainedIDs = liveIDs.union(retainedHistoricalIDs)
        _agentsGridObservedSequence = _agentsGridObservedSequence.filter {
            retainedIDs.contains($0.key)
        }
    }

    private static func agentsGridCell(for session: AgentSession) -> AgentGridCell {
        let color = Color(hex: session.tool.brandColorHex) ?? .gray
        let state: AgentGridCellState
        if session.phase.requiresAttention {
            state = .waiting
        } else if session.phase == .running {
            state = .running
        } else {
            state = .idle
        }
        return .session(color: color, state: state)
    }

    var shouldShowSessionBootstrapPlaceholder: Bool {
        isResolvingInitialLiveSessions
            && liveSessionCount == 0
            && state.sessions.contains(where: \.isTrackedLiveSession)
    }

    var focusedSession: AgentSession? {
        state.session(id: selectedSessionID) ?? surfacedSessions.first ?? state.activeActionableSession ?? state.sessions.first
    }

    var activeNotchCardSession: AgentSession? {
        guard let sessionID = notchSurface.sessionID else {
            return nil
        }

        return state.session(id: sessionID)
    }

    func startIfNeeded() {
        guard !hasStarted else {
            return
        }
        hasStarted = true

        isResolvingInitialLiveSessions = true

        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            let payload = self.discovery.loadStartupDiscoveryPayload()
            await MainActor.run {
                self.applyStartupDiscoveryPayload(payload)
            }
        }

        // These are already async or lightweight — safe to start immediately.
        hooks.refreshCodexHookStatus()
        hooks.refreshClaudeHookStatus()
        hooks.refreshCCForkHookStatuses()
        hooks.refreshOpenCodePluginStatus()
        hooks.refreshPiExtensionStatuses()
        hooks.refreshCursorHookStatus()
        hooks.refreshGrokHookStatus()
        hooks.refreshClaudeUsageState()
        hooks.startClaudeUsageMonitoringIfNeeded()
        if showCodexUsage {
            hooks.refreshCodexUsageState()
            hooks.startCodexUsageMonitoringIfNeeded()
        }

        refreshOverlayDisplayConfiguration()
        ensureOverlayPanel()
        performBootAnimation()

        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.asura.features.contains(.restart) else { return }
                self.bridgeServer.releasePendingClaudeInteractions()
            }
        }

        do {
            try bridgeServer.start()
            connectBridgeObserver()
        } catch {
            isBridgeReady = false
            lastActionMessage = "Failed to start local bridge: \(error.localizedDescription)"
        }
    }

    // MARK: - Bridge observer connection

    private static let bridgeReconnectDelay: Duration = .seconds(2)
    private static let bridgeMaxReconnectDelay: Duration = .seconds(30)

    private func connectBridgeObserver() {
        bridgeTask?.cancel()
        bridgeReconnectTask?.cancel()

        // Explicitly disconnect the old client so its DispatchSource is
        // cancelled deterministically rather than relying on dealloc timing.
        bridgeClient.disconnect()

        // Create a fresh client for each connection attempt so we don't
        // have to worry about stale file-descriptor state.
        let client = LocalBridgeClient()
        bridgeClient = client

        let stream: AsyncThrowingStream<AgentEvent, Error>
        do {
            stream = try client.connect()
        } catch {
            isBridgeReady = false
            lastActionMessage = "Failed to connect bridge observer: \(error.localizedDescription)"
            scheduleBridgeReconnect()
            return
        }

        // A single task handles both registration and event consumption so
        // there is no untracked task that could race with a reconnect.
        bridgeTask = Task { [weak self] in
            guard let self else { return }

            do {
                try await client.send(.registerClient(role: .observer))
                self.isBridgeReady = true
                self.lastActionMessage = "Bridge ready. Waiting for Claude and Codex hook events."
            } catch {
                guard !Task.isCancelled else { return }
                self.isBridgeReady = false
                self.lastActionMessage = "Failed to register bridge observer: \(error.localizedDescription)"
                self.scheduleBridgeReconnect()
                return
            }

            do {
                for try await event in stream {
                    self.applyTrackedEvent(event)
                }
            } catch {}

            // Stream ended (server closed our connection or transient error).
            // Mark as disconnected and schedule reconnection.
            guard !Task.isCancelled else { return }
            self.isBridgeReady = false
            self.lastActionMessage = "Bridge observer disconnected. Reconnecting…"
            self.scheduleBridgeReconnect()
        }
    }

    private func scheduleBridgeReconnect() {
        bridgeReconnectTask?.cancel()
        bridgeReconnectTask = Task { [weak self] in
            var delay = Self.bridgeReconnectDelay
            while !Task.isCancelled {
                try? await Task.sleep(for: delay)
                guard let self, !Task.isCancelled else { return }
                self.connectBridgeObserver()
                // If we're now connected, stop retrying.
                if self.isBridgeReady { return }
                delay = min(delay * 2, Self.bridgeMaxReconnectDelay)
            }
        }
    }

    func select(sessionID: String) {
        selectedSessionID = sessionID
    }

    // MARK: - Overlay forwarding

    func toggleOverlay() { overlay.toggleOverlay() }
    func notchOpen(reason: NotchOpenReason, surface: NotchSurface = .sessionList()) { overlay.notchOpen(reason: reason, surface: surface) }
    func notchClose() { overlay.notchClose() }

    /// Whether click-outside (and similar accidental dismissals) should be
    /// ignored because a session still needs an approve/deny or answer.
    var shouldBlockDismissWhileAwaitingDecision: Bool {
        guard keepNotchOpenUntilDecision else { return false }
        guard notchStatus == .opened else { return false }
        // Only sessions the island actually shows can pin it open; a hidden
        // subagent waiting on its parent must not block dismissal.
        return surfacedSessions.contains { session in
            session.phase.requiresAttention
        }
    }
    func notchPop() { overlay.notchPop() }
    func performBootAnimation() { overlay.performBootAnimation() }
    func ensureOverlayPanel() { overlay.ensureOverlayPanel() }
    func showOverlay() { overlay.showOverlay() }
    func hideOverlay() { overlay.hideOverlay() }
    func expandNotificationToSessionList(clearExpansion: Bool = false) {
        overlay.expandNotificationToSessionList(clearExpansion: clearExpansion)
    }
    func refreshOverlayDisplayConfiguration() { overlay.refreshOverlayDisplayConfiguration() }
    func refreshOverlayPlacement() { overlay.refreshOverlayPlacement() }
    private func refreshOverlayPlacementIfVisible() { overlay.refreshOverlayPlacementIfVisible() }
    func notePointerInsideNotchSurface() { overlay.notePointerInsideNotchSurface() }
    func handlePointerExitedNotchSurface() { overlay.handlePointerExitedNotchSurface() }
    private func presentNotificationSurface(_ surface: NotchSurface) { overlay.presentNotificationSurface(surface) }
    private func reconcileNotchSurfaceAfterStateChange() { overlay.reconcileNotchSurfaceAfterStateChange() }
    private func dismissNotificationSurfaceIfPresent(for sessionID: String) { overlay.dismissNotificationSurfaceIfPresent(for: sessionID) }
    private func dismissOverlayForJump() { overlay.dismissOverlayForJump() }

    var shouldAutoCollapseOnMouseLeave: Bool { overlay.shouldAutoCollapseOnMouseLeave }
    var autoCollapseOnMouseLeaveRequiresPriorSurfaceEntry: Bool { overlay.autoCollapseOnMouseLeaveRequiresPriorSurfaceEntry }
    var showsNotificationCard: Bool { overlay.showsNotificationCard }
    var shouldDeferTimedNotificationAutoCollapse: Bool { overlay.shouldDeferTimedNotificationAutoCollapse }
    var hasPendingNotificationAutoCollapse: Bool { overlay.hasPendingNotificationAutoCollapse }

    func showSettings() {
        isSettingsOpen = true
        if let opener = openSettingsWindow {
            opener()
        } else {
            // First-launch fallback: SwiftUI's `openWindow` closure is registered
            // by `SettingsWindowContent.onAppear`, which doesn't fire until the
            // settings window renders the first time. Send the standard
            // `showSettingsWindow:` responder action (macOS 13+) so it fires
            // the `CommandGroup(.appSettings)` button that opens the window.
            NSApp.sendAction(NSSelectorFromString("showSettingsWindow:"), to: nil, from: nil)
        }
        if let window = NSApp.windows.first(where: { $0.title == "Asura Notch Settings" }) {
            window.orderFrontRegardless()
            window.makeKey()
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Opens Settings on the Setup tab so the user can install hooks.
    /// Used by every "Set up agents" CTA in the empty-state UI. A
    /// dedicated first-run onboarding window will replace this in a
    /// later PR; until then this is the canonical entry point.
    func showOnboarding() {
        UserDefaults.standard.set(SettingsTab.setup.rawValue, forKey: SettingsTab.defaultsKey)
        showSettings()
    }

    func toggleSoundMuted() {
        isSoundMuted.toggle()
    }

    func jumpToSession(_ session: AgentSession) {
        guard let jumpTarget = session.jumpTarget,
              jumpTarget.terminalApp.lowercased() != "unknown" else {
            lastActionMessage = "Cannot jump: terminal app is unknown."
            return
        }
        jump(to: jumpTarget)
    }

    private func jump(to jumpTarget: JumpTarget?) {
        guard let jumpTarget else {
            lastActionMessage = "No jump target is available yet."
            return
        }

        let shouldDelayForDismissAnimation = isOverlayVisible
        let jumpAction = terminalJumpAction

        dismissOverlayForJump()
        jumpTask?.cancel()
        jumpTask = Task { [weak self] in
            if shouldDelayForDismissAnimation {
                try? await Task.sleep(for: Self.jumpOverlayDismissLeadTime)
            }

            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try jumpAction(jumpTarget)
                }.value

                guard !Task.isCancelled else {
                    return
                }

                self?.lastActionMessage = result
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else {
                    return
                }

                self?.lastActionMessage = "Jump failed: \(error.localizedDescription)"
            }
        }
    }

    func approvePermission(for sessionID: String, approved: Bool) {
        guard let session = state.session(id: sessionID) else {
            return
        }

        let resolution = permissionResolution(for: approved)
        extras.confirm(approved ? .allowed : .denied, for: sessionID, detail: session.currentCommandPreviewText)
        state.resolvePermission(sessionID: session.id, resolution: resolution)
        synchronizeSelection()
        refreshOverlayPlacementIfVisible()

        send(
            .resolvePermission(sessionID: session.id, resolution: resolution),
            userMessage: approved
                ? "Approving permission for \(session.title)."
                : "Denying permission for \(session.title)."
        )
    }

    func approvePermission(for sessionID: String, action: ApprovalAction) {
        guard let session = state.session(id: sessionID) else {
            return
        }

        let resolution: PermissionResolution
        let message: String

        switch action {
        case .deny:
            resolution = .deny(message: "Permission denied in Asura Notch.", interrupt: false)
            message = "Denying permission for \(session.title)."
        case .allowOnce:
            resolution = .allowOnce()
            message = "Approving permission for \(session.title)."
        case let .allowWithUpdates(updates):
            resolution = .allowOnce(updatedPermissions: updates)
            message = "Always allowing for \(session.title)."
        case let .feedback(text):
            resolution = .deny(message: text, interrupt: false)
            message = "Sending your feedback to \(session.title)."
        }

        switch action {
        case .allowOnce, .allowWithUpdates:
            extras.confirm(.allowed, for: sessionID, detail: session.permissionRequest?.plan == nil ? session.currentCommandPreviewText : nil)
        case .deny: extras.confirm(.denied, for: sessionID, detail: session.currentCommandPreviewText)
        case let .feedback(text): extras.confirm(.sent, for: sessionID, detail: text)
        }
        state.resolvePermission(sessionID: session.id, resolution: resolution)
        synchronizeSelection()
        refreshOverlayPlacementIfVisible()

        send(
            .resolvePermission(sessionID: session.id, resolution: resolution),
            userMessage: message
        )
    }

    func dismissSession(_ sessionID: String) {
        let wasAntigravity = state.session(id: sessionID)?.tool == .antigravity
        state.dismissSession(id: sessionID)
        if wasAntigravity {
            discovery.scheduleAntigravitySessionPersistence()
        }
        dismissNotificationSurfaceIfPresent(for: sessionID)
        synchronizeSelection()
    }

    func answerQuestion(for sessionID: String, answer: QuestionPromptResponse) {
        guard let session = state.session(id: sessionID) else {
            return
        }
        if session.tool == .antigravity {
            // Antigravity hooks are fire-and-forget and cannot deliver answers back.
            jumpToSession(session)
            return
        }

        extras.confirm(.answered, for: sessionID)
        state.answerQuestion(sessionID: session.id, response: answer)
        synchronizeSelection()
        refreshOverlayPlacementIfVisible()

        send(
            .answerQuestion(sessionID: session.id, response: answer),
            userMessage: "Sending answer for \(session.title)."
        )
    }

    /// Goes out at once, or when the limit is back.
    func replyToSession(_ session: AgentSession, text: String) {
        let waits = extras.messages.blockedUntil(session) != nil
        extras.messages.submit(text, to: session)
        extras.confirm(waits ? .queued : .sent, for: session.id, detail: text)
    }

    private func send(_ command: BridgeCommand, userMessage: String) {
        lastActionMessage = userMessage

        Task { [weak self] in
            guard let self else {
                return
            }

            do {
                try await self.bridgeClient.send(command)
            } catch {
                self.lastActionMessage = "Failed to send bridge command: \(error.localizedDescription)"
            }
        }
    }

    private func permissionResolution(for approved: Bool) -> PermissionResolution {
        if approved {
            return .allowOnce()
        }

        return .deny(message: "Permission denied in Asura Notch.", interrupt: false)
    }

    func applyTrackedEvent(
        _ event: AgentEvent,
        updateLastActionMessage: Bool = true,
        ingress: TrackedEventIngress = .bridge
    ) {
        if case .sessionHeartbeat = event {
            state.apply(event)
            return
        }

        // Snapshot whether this session was already completed before applying
        // the event. Used to suppress duplicate/stale completion notifications
        // (e.g. rollout watcher re-discovering an old completion on startup,
        // or producing a duplicate sessionCompleted that races with the bridge).
        let wasAlreadyCompleted: Bool = {
            guard case let .sessionCompleted(payload) = event else { return false }
            let previous = state.session(id: payload.sessionID)
            if previous?.tool == .antigravity,
               let completedAt = payload.antigravityMetadata?.turn?.completedAt,
               completedAt != previous?.antigravityMetadata?.turn?.completedAt {
                return false
            }
            return previous?.phase == .completed
        }()

        // Guard: don't let rollout events downgrade a session from completed
        // back to running. The bridge's sessionCompleted is authoritative; the
        // rollout watcher may have read the JSONL before task_complete was
        // flushed, producing a stale activityUpdated(phase: .running).
        if ingress == .rollout,
           case let .activityUpdated(payload) = event,
           payload.phase == .running,
           state.session(id: payload.sessionID)?.phase == .completed {
            return
        }

        state.apply(event)
        extras.track(event, sessions: state.sessions)
        reconcileNotchSurfaceAfterStateChange()
        if ingress == .bridge {
            monitoring.markSessionAttached(for: event)
            monitoring.markSessionProcessAlive(for: event)
        }
        synchronizeSelection()
        discovery.refreshCodexRolloutTracking()
        refreshOverlayPlacementIfVisible()
        discovery.scheduleCodexSessionPersistence()
        discovery.scheduleClaudeSessionPersistence()
        discovery.scheduleOpenCodeSessionPersistence()
        discovery.scheduleCursorSessionPersistence()
        discovery.schedulePiSessionPersistence()
        discovery.scheduleAntigravitySessionPersistence()

        if updateLastActionMessage {
            lastActionMessage = describe(event)
        }

        if let surface = NotchSurface.notificationSurface(for: event) {
            scheduleNotificationSurfacePresentationIfNeeded(
                surface,
                wasAlreadyCompleted: wasAlreadyCompleted,
                ingress: ingress
            )
        }
    }

    static let requestSettlingTime: Duration = .milliseconds(600)

    private func scheduleNotificationSurfacePresentationIfNeeded(
        _ surface: NotchSurface,
        wasAlreadyCompleted: Bool,
        ingress: TrackedEventIngress,
        hasWaited: Bool = false
    ) {
        guard !wasAlreadyCompleted,
              notificationSurfaceIsEligibleForPresentation(surface, ingress: ingress),
              let sessionID = surface.sessionID,
              let session = state.session(id: sessionID),
              // The session that started a helper tells when all the work is done.
              session.phase != .completed || extras.logs.parentSession(of: session) == nil,
              !extras.holdsBack(session) else {
            return
        }

        // T3 Code, the Claude app and others are asked at the same time as Asura, and in
        // auto mode they often answer at once. Only open for a request that still waits.
        if session.phase == .waitingForApproval, !hasWaited {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: Self.requestSettlingTime)
                guard let self, let request = session.permissionRequest,
                      self.state.session(id: sessionID)?.permissionRequest?.id == request.id else { return }
                self.scheduleNotificationSurfacePresentationIfNeeded(
                    surface, wasAlreadyCompleted: false, ingress: ingress, hasWaited: true
                )
            }
            return
        }

        guard suppressFrontmostNotifications else {
            presentNotificationSurface(surface)
            return
        }

        notificationPresentationTask?.cancel()
        notificationPresentationTask = Task { @MainActor [weak self] in
            guard let self else {
                return
            }

            let shouldSuppress = await self.isNotificationSessionAlreadyFrontmost(session)
            guard !Task.isCancelled,
                  !shouldSuppress,
                  self.notificationSurfaceIsEligibleForPresentation(surface, ingress: ingress) else {
                return
            }

            self.presentNotificationSurface(surface)
        }
    }

    private func notificationSurfaceIsEligibleForPresentation(
        _ surface: NotchSurface,
        ingress: TrackedEventIngress
    ) -> Bool {
        guard let sessionID = surface.sessionID,
              let session = state.session(id: sessionID) else {
            return false
        }

        return (ingress == .bridge || !isResolvingInitialLiveSessions)
            && (notchStatus == .closed || notchOpenReason == .notification)
            && !overlay.shouldPreserveCurrentNotificationSurface(against: surface)
            && surface.matchesCurrentState(of: session)
    }

    private func synchronizeSelection() {
        let surfacedIDs = Set(surfacedSessions.map(\.id))

        if let activeAction = state.activeActionableSession {
            selectedSessionID = activeAction.id
            return
        }

        guard let selectedSessionID,
              surfacedIDs.contains(selectedSessionID),
              state.session(id: selectedSessionID) != nil else {
            self.selectedSessionID = surfacedSessions.first?.id ?? state.sessions.first?.id
            return
        }
    }

    /// Applies startup discovery results on the main thread after background I/O completes.
    private func applyStartupDiscoveryPayload(_ payload: SessionDiscoveryCoordinator.StartupDiscoveryPayload) {
        discovery.applyStartupDiscoveryPayload(payload)

        // Apply hooks binary URL and update the installed copy if the app ships a newer version.
        hooks.hooksBinaryURL = payload.hooksBinaryURL
        hooks.updateHooksBinaryIfNeeded()

        // Auto-install missing hooks and usage bridge, then run health checks.
        let hooksBinaryLocated = payload.hooksBinaryURL != nil
        Task { @MainActor [weak self] in
            guard let self else { return }

            // Wait for all status reads to complete before checking install state.
            await self.hooks.refreshAllHookStatusAndWait()

            // Reconcile persisted intent with what is actually on disk. For
            // legacy users this records existing hooks as `.installed` and
            // marks first-launch as complete so onboarding does not appear
            // on upgrade. Must run after status reads and before any
            // install decision.
            self.hooks.migrateIntentStoreIfNeeded()

            // Pi and Oh My Pi load a runtime extension that talks to the
            // bridge socket directly, so they do not depend on the hooks
            // binary and are installed whether or not it was located.
            if self.hooks.shouldAutoInstall(.pi) { self.installPiExtension() }
            if self.hooks.shouldAutoInstall(.ohMyPi) { self.installOhMyPiExtension() }
            if self.hooks.shouldAutoInstall(.openCode) { self.installOpenCodePlugin() }

            // Everything below writes the hooks binary path into agent
            // config, so it only runs once the binary has been located.
            guard hooksBinaryLocated else { return }

            // Install only hooks the user has not explicitly opted out of.
            // `shouldAutoInstall` skips `.uninstalled` agents and agents
            // whose hooks are already present — it is the single checkpoint
            // that fixes #324.
            if self.hooks.shouldAutoInstall(.claudeCode) { self.installClaudeHooks() }
            if self.hooks.shouldAutoInstall(.codex) { self.installCodexHooks() }
            if self.hooks.shouldAutoInstall(.qoder) { self.installQoderHooks() }
            if self.hooks.shouldAutoInstall(.qwenCode) { self.installQwenCodeHooks() }
            if self.hooks.shouldAutoInstall(.factory) { self.installFactoryHooks() }
            if self.hooks.shouldAutoInstall(.codebuddy) { self.installCodebuddyHooks() }
            if self.hooks.shouldAutoInstall(.cursor) { self.installCursorHooks() }
            if self.hooks.shouldAutoInstall(.gemini) { self.installGeminiHooks() }
            if self.hooks.shouldAutoInstall(.antigravity) { self.installAntigravityHooks() }
            if self.hooks.shouldAutoInstall(.kimi) { self.installKimiHooks() }
            if self.hooks.shouldAutoInstall(.grok) { self.installGrokHooks() }
            if self.hooks.shouldAutoInstall(.zcode) { self.installZcodeHooks() }
            if self.hooks.shouldAutoInstall(.hermes) { self.installHermesHooks() }
            if self.hooks.shouldAutoInstall(.claudeUsageBridge) { self.installClaudeUsageBridge() }

            // Run health checks after install to detect stale paths, conflicts, etc.
            try? await Task.sleep(for: .milliseconds(500))
            await self.hooks.repairHooksIfNeeded()
        }

        // Reconcile attachments and start monitoring (requires sessions to be loaded).
        monitoring.reconcileSessionAttachments()
        monitoring.startMonitoringIfNeeded()
    }


    private var sessionBuckets: (primary: [AgentSession], overflow: [AgentSession]) {
        if let cached = _cachedSessionBuckets {
            return cached
        }
        let result = computeSessionBuckets()
        _cachedSessionBuckets = result
        return result
    }

    private func computeSessionBuckets() -> (primary: [AgentSession], overflow: [AgentSession]) {
        let now = Date.now
        let rankedSessions = state.sessions.sorted { lhs, rhs in
            let lhsScore = displayPriority(for: lhs, now: now)
            let rhsScore = displayPriority(for: rhs, now: now)

            if lhsScore == rhsScore {
                if lhs.notchActivityDate == rhs.notchActivityDate {
                    return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
                }

                return lhs.notchActivityDate > rhs.notchActivityDate
            }

            return lhsScore > rhsScore
        }

        var primary: [AgentSession] = []
        var claimedLiveAttachmentKeys: Set<String> = []

        for session in rankedSessions where session.isVisibleInNotch {
            guard !session.isSubagentSession, !isShownAsHelper(session) else { continue }

            if let liveAttachmentKey = monitoring.liveAttachmentKey(for: session) {
                guard claimedLiveAttachmentKeys.insert(liveAttachmentKey).inserted else {
                    continue
                }
            }

            primary.append(session)
        }

        let primaryIDs = Set(primary.map(\.id))
        let overflow = rankedSessions.filter { !primaryIDs.contains($0.id) && !$0.isSubagentSession && !isShownAsHelper($0) }
        return (primary, overflow)
    }

    /// A helper is part of the session that started it, unless it needs the user
    /// or keeps working after that session is done.
    private func isShownAsHelper(_ session: AgentSession) -> Bool {
        guard !session.phase.requiresAttention, let parent = extras.logs.parentSession(of: session) else { return false }
        return session.phase == .completed || parent.phase != .completed
    }

    /// Call when it became known who started a session.
    func helpersChanged() {
        state = state
    }

    private func displayPriority(for session: AgentSession, now: Date) -> Int {
        var score = 0

        let presence = session.notchPresence(at: now)

        if session.isProcessAlive {
            score += presence == .inactive ? 3_000 : 12_000
        } else if session.isDemoSession || session.phase.requiresAttention {
            score += 6_000
        }

        if session.phase.requiresAttention {
            score += 10_000
        }

        // A finished session may still name the tool it used last.
        if session.phase != .completed, session.currentToolName?.isEmpty == false {
            score += 6_000
        }

        if session.jumpTarget != nil {
            score += 4_000
        }

        switch session.phase {
        case .running:
            score += 2_000
        case .waitingForApproval:
            score += 1_500
        case .waitingForAnswer:
            score += 1_200
        case .completed:
            score += 600
        }

        if session.isStaleCompletedForNotch(at: now, threshold: completedStaleThreshold.seconds) {
            score -= 900
        }

        let age = now.timeIntervalSince(session.notchActivityDate)
        switch age {
        case ..<120:
            score += 500
        case ..<900:
            score += 250
        case ..<3_600:
            score += 120
        case ..<21_600:
            score += 40
        default:
            break
        }

        return score
    }

    private func describe(_ event: AgentEvent) -> String {
        switch event {
        case let .sessionStarted(payload):
            return "Session started: \(payload.title)"
        case let .activityUpdated(payload):
            return payload.summary
        case let .permissionRequested(payload):
            return payload.request.summary
        case let .questionAsked(payload):
            return payload.prompt.title
        case let .sessionCompleted(payload):
            return payload.summary
        case let .jumpTargetUpdated(payload):
            return "Jump target updated to \(payload.jumpTarget.terminalApp)."
        case let .sessionMetadataUpdated(payload):
            if let currentTool = payload.codexMetadata.currentTool {
                return "Codex is running \(currentTool)."
            }

            return payload.codexMetadata.lastAssistantMessage ?? "Codex session metadata updated."
        case let .claudeSessionMetadataUpdated(payload):
            if let currentTool = payload.claudeMetadata.currentTool {
                return "Claude is running \(currentTool)."
            }

            return payload.claudeMetadata.lastAssistantMessage ?? "Claude session metadata updated."
        case let .geminiSessionMetadataUpdated(payload):
            return payload.geminiMetadata.lastAssistantMessage ?? "Gemini session metadata updated."
        case let .openCodeSessionMetadataUpdated(payload):
            if let currentTool = payload.openCodeMetadata.currentTool {
                return "OpenCode is running \(currentTool)."
            }

            return payload.openCodeMetadata.lastAssistantMessage ?? "OpenCode session metadata updated."
        case let .cursorSessionMetadataUpdated(payload):
            if let currentTool = payload.cursorMetadata.currentTool {
                return "Cursor is running \(currentTool)."
            }

            return payload.cursorMetadata.lastAssistantMessage ?? "Cursor session metadata updated."
        case let .piSessionMetadataUpdated(payload):
            if let currentTool = payload.piMetadata.currentTool {
                return "\(state.session(id: payload.sessionID)?.tool.displayName ?? "Pi") is running \(currentTool)."
            }
            return payload.piMetadata.lastAssistantMessage ?? "Pi session metadata updated."
        case let .hermesSessionMetadataUpdated(payload):
            return payload.hermesMetadata.lastAssistantMessage ?? "Hermes session metadata updated."
        case let .sessionHeartbeat(payload):
            return "Heartbeat received for session \(payload.sessionID)."
        case let .actionableStateResolved(payload):
            return "Actionable state resolved for session \(payload.sessionID)."
        }
    }

    func quitApplication() {
        NSApplication.shared.terminate(nil)
    }

}

// MARK: - Hex color helpers

extension String {
    var normalizedHexColorString: String {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        guard raw.count == 6, raw.allSatisfy(\.isHexDigit) else { return "#6E9FFF" }
        return "#\(raw.uppercased())"
    }
}

extension Color {
    init?(hex: String) {
        let raw = String(hex.normalizedHexColorString.dropFirst())
        guard let value = Int(raw, radix: 16) else { return nil }
        let red = Double((value >> 16) & 0xFF) / 255
        let green = Double((value >> 8) & 0xFF) / 255
        let blue = Double(value & 0xFF) / 255
        self = Color(red: red, green: green, blue: blue)
    }
}
