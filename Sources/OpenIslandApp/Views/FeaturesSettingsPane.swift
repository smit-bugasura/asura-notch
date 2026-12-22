import SwiftUI

struct FeaturesSettingsPane: View {
    @Bindable var model: AppModel

    private var lang: LanguageManager { model.lang }

    var body: some View {
        Form {
            Section {
                Picker(lang.t("extras.settings.width"), selection: $model.asura.panelWidth) {
                    ForEach(IslandPanelWidth.allCases, id: \.self) { width in
                        Text(lang.t("extras.settings.width.\(width.rawValue)")).tag(width)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section {
                ForEach(IslandFeature.allCases, id: \.self) { feature in
                    Toggle(isOn: Binding(
                        get: { model.asura.features.contains(feature) },
                        set: { isOn in
                            if isOn { model.asura.features.insert(feature) } else { model.asura.features.remove(feature) }
                        }
                    )) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(lang.t("extras.feature.\(feature.rawValue)"))
                                Text(lang.t("extras.feature.\(feature.rawValue).note"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: feature.icon).foregroundStyle(.orange)
                        }
                    }
                }
            } footer: {
                Text(lang.t("extras.settings.privacy"))
            }

            if model.asura.features.contains(.focus) {
                Section(lang.t("extras.feature.focus")) {
                    Picker(lang.t("extras.settings.focusLength"), selection: $model.asura.focusMinutes) {
                        ForEach([15, 25, 45, 60], id: \.self) { Text(lang.t("extras.settings.minutes", $0)).tag($0) }
                    }
                    Picker(lang.t("extras.settings.breakLength"), selection: $model.asura.breakMinutes) {
                        ForEach([5, 10, 15], id: \.self) { Text(lang.t("extras.settings.minutes", $0)).tag($0) }
                    }
                }
            }

            if model.asura.features.contains(.outfits) {
                let projects = Set(model.surfacedSessions.map { model.projectGroupName(for: $0) })
                    .union(model.asura.projectColors.keys).sorted()
                Section(lang.t("extras.settings.colors")) {
                    if projects.isEmpty {
                        Text(lang.t("extras.settings.noProjects")).foregroundStyle(.secondary)
                    }
                    ForEach(projects, id: \.self) { project in
                        LabeledContent(project) {
                            HStack(spacing: 7) {
                                ForEach(AsuraPreferences.projectPalette.indices, id: \.self) { index in
                                    let selected = model.asura.projectColorIndex(for: project) == index
                                    Button {
                                        model.asura.projectColors[project] = index
                                    } label: {
                                        Circle()
                                            .fill(AsuraPreferences.projectPalette[index])
                                            .frame(width: 18, height: 18)
                                            .overlay(Circle().stroke(.white, lineWidth: selected ? 2 : 0))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(lang.t("extras.settings.color", index + 1))
                                    .accessibilityAddTraits(selected ? .isSelected : [])
                                }
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(lang.t("settings.tab.features"))
    }
}
