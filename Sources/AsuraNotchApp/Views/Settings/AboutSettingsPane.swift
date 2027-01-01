import AppKit
import SwiftUI

struct AboutSettingsPane: View {
    var model: AppModel

    private var lang: LanguageManager { model.lang }

    var body: some View {
        VStack(spacing: 6) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 128, height: 128)
            Text(lang.t("app.name"))
                .font(.system(size: 28, weight: .bold))
            Text(lang.t("app.description"))
                .foregroundStyle(.secondary)
            if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
                Text(lang.t("settings.about.version", version))
                    .font(.callout)
                    .foregroundStyle(.tertiary)
            }

            VStack(spacing: 6) {
                Text(lang.t("settings.about.source"))
                    .foregroundStyle(.secondary)
                Link("github.com/smit-bugasura/asura-notch", destination: URL(string: "https://github.com/smit-bugasura/asura-notch")!)
                // Markdown: "Open Island" links to the original project.
                Text(LocalizedStringKey(lang.t("settings.about.credit")))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 10)
            }
            .padding(.top, 22)

            Button(lang.t("settings.about.quitApp")) { model.quitApplication() }
                .controlSize(.large)
                .padding(.top, 26)
                .accessibilityIdentifier("settings.about.quitApp")
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(lang.t("settings.tab.about"))
    }
}
