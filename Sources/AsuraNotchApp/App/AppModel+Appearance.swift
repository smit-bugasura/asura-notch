import Foundation

/// How the notch looks, kept apart for a notched display and a top bar.
extension AppModel {
    private static let notchRightSlotDefaultsKey = "appearance.island.v6.rightSlot"
    private static let notchCenterLabelDefaultsKey = "appearance.island.v6.centerLabel"
    private static let legacyNotchSessionStateIndicatorDefaultsKey = "appearance.island.v8.stateIndicator"
    private static let legacyNotchSessionGroupDefaultsKey = "appearance.island.v8.sessionGroup"
    private static let legacyNotchSessionSortDefaultsKey = "appearance.island.v8.sessionSort"
    private static let legacyCompletedStaleThresholdDefaultsKey = "appearance.island.v8.completedStaleThreshold"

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

    func appearancePreferencesDidChange(
        oldValue: NotchAppearancePreferences,
        newValue: NotchAppearancePreferences
    ) {
        if oldValue.sessionGroup != newValue.sessionGroup ||
            oldValue.sessionSort != newValue.sessionSort ||
            oldValue.completedStaleThreshold != newValue.completedStaleThreshold {
            cachedSessionBuckets = nil
        }
        overlay.refreshOverlayPlacementIfVisible()
    }

    func persistAppearancePreferences(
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

    private static func appearanceDefaultsKey(_ profile: NotchAppearanceDisplayProfile, _ name: String) -> String {
        "appearance.island.v8.\(profile.rawValue).\(name)"
    }

    static func loadAppearancePreferences(for profile: NotchAppearanceDisplayProfile) -> NotchAppearancePreferences {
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
}
