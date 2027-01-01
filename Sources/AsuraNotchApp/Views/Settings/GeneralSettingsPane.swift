import AsuraNotchCore
import SwiftUI

struct GeneralSettingsPane: View {
    @Bindable var model: AppModel

    private var lang: LanguageManager { model.lang }

    var body: some View {
        Form {
            Section {
                Toggle(lang.t("settings.general.launchAtLogin"), isOn: $model.launchAtLoginEnabled)
                Toggle(lang.t("settings.general.showDockIcon"), isOn: $model.showDockIcon)
                Picker(selection: $model.overlayDisplaySelectionID) {
                    Text(lang.t("settings.general.automatic")).tag(OverlayDisplayOption.automaticID)
                    ForEach(model.overlayDisplayOptions) { option in
                        Text(option.title)
                            .tag(option.id)
                            .disabled(!option.isAvailable)
                    }
                } label: {
                    Text(lang.t("settings.general.monitor"))
                }
            }

            if LidSleep.hasLid {
                Section {
                    Toggle(isOn: Bindable(model.lid).isOn) {
                        Text(lang.t("lid.title"))
                        Text(lang.t("lid.status.\(model.lid.status.rawValue)"))
                    }
                } footer: {
                    Text(lang.t("lid.note"))
                }
            }

            Section(lang.t("settings.general.behavior")) {
                Toggle(isOn: $model.keepNotchOpenUntilDecision) {
                    Text(lang.t("settings.general.keepOpenUntilDecision"))
                    Text(lang.t("settings.general.keepOpenUntilDecision.note"))
                }
                Toggle(isOn: $model.suppressFrontmostNotifications) {
                    Text(lang.t("settings.general.suppressFrontmostNotifications"))
                    Text(lang.t("settings.general.suppressFrontmostNotifications.note"))
                }
                Toggle(isOn: $model.hapticFeedbackEnabled) {
                    Text(lang.t("settings.general.hapticFeedback"))
                    Text(lang.t("settings.general.hapticFeedback.note"))
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(lang.t("settings.tab.general"))
    }
}
