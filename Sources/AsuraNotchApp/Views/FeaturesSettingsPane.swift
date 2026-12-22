import SwiftUI

struct FeaturesSettingsPane: View {
    @Bindable var model: AppModel

    private var lang: LanguageManager { model.lang }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    ForEach(NotchPanelWidth.allCases, id: \.self) { width in
                        let selected = model.asura.panelWidth == width
                        Button {
                            model.asura.panelWidth = width
                        } label: {
                            VStack(spacing: 8) {
                                // A small screen with the notch opened at this width.
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(LinearGradient(
                                        colors: [Color(red: 0.96, green: 0.55, blue: 0.3), Color(red: 0.55, green: 0.13, blue: 0.2)],
                                        startPoint: .top, endPoint: .bottom
                                    ))
                                    .frame(height: 84)
                                    .overlay(alignment: .top) {
                                        UnevenRoundedRectangle(bottomLeadingRadius: 8, bottomTrailingRadius: 8, style: .continuous)
                                            .fill(.black)
                                            .frame(width: width.points / 9, height: 46)
                                    }
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .stroke(selected ? Color.accentColor : .white.opacity(0.1), lineWidth: selected ? 3 : 1)
                                    )
                                Text(lang.t("extras.settings.width.\(width.rawValue)"))
                                    .fontWeight(selected ? .semibold : .regular)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text(lang.t("extras.settings.width"))
            }

            featureSection(NotchFeature.requestFeatures) {
                Text(lang.t("extras.settings.requests"))
            } footer: {
                if let status = model.shortcuts.error {
                    Text(lang.t("extras.settings.shortcutError", Int(status))).foregroundStyle(.orange)
                }
            }

            featureSection(NotchFeature.allCases.filter { !NotchFeature.requestFeatures.contains($0) }) {
                Text(lang.t("extras.settings.extras"))
            } footer: {
                Text(lang.t("extras.settings.privacy"))
            }

            if model.asura.features.contains(.usageAlerts) {
                Section {
                    ForEach(AsuraPreferences.alertLevelChoices, id: \.self) { level in
                        Toggle(lang.t("extras.settings.alertLevel", level), isOn: Binding(
                            get: { model.asura.alertLevels.contains(level) },
                            set: { isOn in
                                if isOn { model.asura.alertLevels.insert(level) } else { model.asura.alertLevels.remove(level) }
                            }
                        ))
                    }
                    Button(lang.t("extras.settings.alertPreview")) {
                        model.extras.show([UsageAlert(
                            kind: .level, agent: "Claude", label: "5h", percent: 80, resetsAt: .now.addingTimeInterval(72 * 60)
                        )])
                    }
                } header: {
                    Text(lang.t("extras.feature.usageAlerts"))
                } footer: {
                    Text(lang.t("extras.settings.alertNote"))
                }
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

    private func featureSection(
        _ features: [NotchFeature], @ViewBuilder header: () -> some View, @ViewBuilder footer: () -> some View
    ) -> some View {
        Section {
            ForEach(features, id: \.self) { feature in
                Toggle(isOn: Binding(
                    get: { model.asura.features.contains(feature) },
                    set: { isOn in
                        if isOn { model.asura.features.insert(feature) } else { model.asura.features.remove(feature) }
                    }
                )) {
                    HStack(spacing: 12) {
                        ColorIcon(systemName: feature.icon, color: feature.color, size: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(lang.t("extras.feature.\(feature.rawValue)"))
                            Text(lang.t("extras.feature.\(feature.rawValue).note"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 3)
                }
            }
        } header: {
            header()
        } footer: {
            footer()
        }
    }
}
