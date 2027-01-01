import SwiftUI

// MARK: - Settings tabs

enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case asura
    case appearance
    case features
    case sound
    case setup
    case about

    static let defaultsKey = "settings.selectedTab"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .general:    "gearshape.fill"
        case .asura:      "flame.fill"
        case .appearance: "paintbrush.fill"
        case .features:   "square.grid.2x2.fill"
        case .sound:      "speaker.wave.2.fill"
        case .setup:      "arrow.down.circle.fill"
        case .about:      "info.circle.fill"
        }
    }

    var iconColor: Color {
        switch self {
        case .general:    .gray
        case .asura:      .red
        case .appearance: .purple
        case .features:   .orange
        case .sound:      .pink
        case .setup:      .green
        case .about:      .blue
        }
    }
}

// MARK: - Root settings view

struct SettingsView: View {
    var model: AppModel
    // Reopens on the page used last.
    @AppStorage(SettingsTab.defaultsKey) private var selectedTab: SettingsTab = .general

    private var lang: LanguageManager { model.lang }

    var body: some View {
        NavigationSplitView {
            sidebar
                .toolbar(removing: .sidebarToggle)
                .navigationSplitViewColumnWidth(min: 210, ideal: 225, max: 260)
        } detail: {
            detailView
        }
        .frame(minWidth: 760, idealWidth: 960, minHeight: 520, idealHeight: 720)
        .preferredColorScheme(.dark)
    }

    // MARK: Sidebar

    private var sidebar: some View {
        List(SettingsTab.allCases, selection: $selectedTab) { tab in
            Label {
                Text(lang.t("settings.tab.\(tab.rawValue)"))
                    .font(.system(size: 13, weight: .medium))
            } icon: {
                ColorIcon(systemName: tab.icon, color: tab.iconColor)
            }
            .padding(.vertical, 3)
            .tag(tab)
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 10) {
                AsuraView(mood: .hello, style: .face, size: 40, animated: model.asura.isAnimated)
                Text(lang.t("app.name"))
                    .font(.system(size: 16, weight: .bold))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
    }

    // MARK: Detail

    @ViewBuilder
    private var detailView: some View {
        ZStack(alignment: .topTrailing) {
            switch selectedTab {
            case .general:
                GeneralSettingsPane(model: model)
            case .setup:
                SetupSettingsPane(model: model)
            case .appearance:
                AppearanceSettingsPane(model: model)
            case .asura:
                AsuraSettingsPane(model: model)
            case .features:
                FeaturesSettingsPane(model: model)
            case .sound:
                SoundSettingsPane(model: model)
            case .about:
                AboutSettingsPane(model: model)
            }
        }
    }
}
