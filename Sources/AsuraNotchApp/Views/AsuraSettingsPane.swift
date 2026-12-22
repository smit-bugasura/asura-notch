import SwiftUI

/// Asura himself: how he looks in every moment, and how much of him there is.
struct AsuraSettingsPane: View {
    @Bindable var model: AppModel
    /// The moment on the stage, and whether its looks are open below.
    @State private var mood: AsuraMood = .hello
    @State private var showsLooks = false

    private var lang: LanguageManager { model.lang }

    var body: some View {
        Form {
            Section { stage }

            if model.asura.showsStage {
                Section {
                    if showsLooks {
                        looks
                    } else {
                        moments
                        if !model.asura.customArt.isEmpty {
                            Button(lang.t("asura.settings.reset")) { model.asura.customArt = [:] }
                        }
                    }
                } header: {
                    if showsLooks {
                        HStack(spacing: 10) {
                            Button { showsLooks = false } label: {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 12, weight: .semibold))
                                    .frame(width: 26, height: 26)
                                    .background(.quaternary, in: Circle())
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .keyboardShortcut(.cancelAction)
                            .help(lang.t("asura.settings.moments"))
                            .accessibilityLabel(lang.t("asura.settings.moments"))
                            Text(lang.t("asura.moment.\(mood.rawValue)"))
                        }
                    } else {
                        Text(lang.t("asura.settings.moments"))
                    }
                } footer: {
                    if !showsLooks { Text(lang.t("asura.settings.moments.note")) }
                }
            }

            Section(lang.t("asura.settings.options")) {
                Toggle(isOn: $model.asura.isEnabled) {
                    Text(lang.t("asura.settings.enabled"))
                    Text(lang.t("asura.settings.enabled.note"))
                }
                Toggle(isOn: $model.asura.showsFullBody) {
                    Text(lang.t("asura.settings.body"))
                    Text(lang.t("asura.settings.body.note"))
                }
                .disabled(!model.asura.isEnabled)
                Toggle(isOn: $model.asura.isAnimated) {
                    Text(lang.t("asura.settings.animated"))
                    Text(lang.t("asura.settings.animated.note"))
                }
                .disabled(!model.asura.isEnabled)
                Picker(selection: $model.asura.replyCardSeconds) {
                    ForEach(AsuraPreferences.replyCardChoices, id: \.self) { seconds in
                        Text(lang.t("asura.settings.seconds", seconds)).tag(seconds)
                    }
                } label: {
                    Text(lang.t("asura.settings.card"))
                    Text(lang.t("asura.settings.card.note"))
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(lang.t("settings.tab.asura"))
    }

    /// The closed notch with his face, and all of him below it.
    private var stage: some View {
        VStack(spacing: 4) {
            V6ClosedPill(
                mode: mood == .ask ? .waiting : (mood.isWorking ? .running : .idle),
                label: nil,
                rightSlot: .sign(mood == .ask ? .needsYou(1) : mood.isWorking ? .working(2) : mood == .done ? .done : mood == .fail ? .failed : .resting),
                layout: .macbook,
                height: 36,
                physicalNotchWidth: 180,
                background: .black,
                asuraMood: model.asura.isEnabled ? mood : nil,
                asuraAnimated: model.asura.isAnimated
            )
            if model.asura.showsStage {
                AsuraView(mood: mood, style: .body, size: 170, art: model.asura.art(for: mood), animated: model.asura.isAnimated)
                Text(mood == .ask ? lang.t("asura.mood.ask", "Claude") : lang.t("asura.mood.\(mood.rawValue)"))
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color(red: 0.2, green: 0.09, blue: 0.04))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: model.asura.showsStage ? 254 : 84, alignment: .top)
        .background(PreviewWallpaper())
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.vertical, 4)
    }

    private var moments: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 14) {
            ForEach(AsuraMood.allCases, id: \.self) { moment in
                Button {
                    mood = moment
                    showsLooks = true
                } label: {
                    AsuraPicture(
                        art: model.asura.art(for: moment), title: lang.t("asura.moment.\(moment.rawValue)"),
                        size: 72, isStrong: mood == moment
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 6)
    }

    /// Every look he has. He changes on the stage above while you choose.
    private var looks: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 8), spacing: 4) {
            ForEach(AsuraPreferences.art, id: \.self) { art in
                let isSelected = model.asura.art(for: mood) == art
                Button {
                    model.asura.setArt(art, for: mood)
                } label: {
                    AsuraPicture(art: art, title: lang.t("asura.art.\(art)"), size: 60, isStrong: isSelected)
                        .padding(.vertical, 6)
                        .background(Color.primary.opacity(isSelected ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.vertical, 2)
    }
}

private struct AsuraPicture: View {
    let art: String
    let title: String
    let size: CGFloat
    let isStrong: Bool

    var body: some View {
        VStack(spacing: 5) {
            if let image = AsuraLayerView.image("asura-art-\(art)", height: Int(size * 2)) {
                Image(decorative: image, scale: 2)
            }
            Text(title)
                .font(.system(size: 11.5, weight: isStrong ? .semibold : .regular))
                .foregroundStyle(isStrong ? .primary : .secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }
}
