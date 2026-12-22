import SwiftUI

struct AsuraSettingsPane: View {
    @Bindable var model: AppModel
    @State private var mood: AsuraMood = .hello

    private var lang: LanguageManager { model.lang }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                stage
                if model.asura.isEnabled {
                    moodPicker
                    if model.asura.showsFullBody { artPicker }
                }
                options
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(Color(red: 0.055, green: 0.055, blue: 0.06))
        .navigationTitle(lang.t("settings.tab.asura"))
    }

    // MARK: - Live preview

    private var stage: some View {
        VStack(spacing: 6) {
            V6ClosedPill(
                mode: mood == .ask ? .waiting : (mood.isWorking ? .running : .idle),
                label: nil,
                rightSlot: .count(3),
                layout: .macbook,
                height: 36,
                physicalNotchWidth: 180,
                background: .black,
                asuraMood: model.asura.isEnabled ? mood : nil,
                asuraAnimated: model.asura.isAnimated
            )

            if model.asura.showsStage {
                AsuraView(
                    mood: mood,
                    style: .body,
                    size: 170,
                    art: model.asura.art(for: mood),
                    animated: model.asura.isAnimated
                )
            } else {
                Spacer(minLength: 0)
            }

            Text(mood == .ask ? lang.t("asura.mood.ask", "Claude") : lang.t("asura.mood.\(mood.rawValue)"))
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 270)
        .background(
            RadialGradient(
                colors: [
                    Color(red: 0.95, green: 0.66, blue: 0.36),
                    Color(red: 0.86, green: 0.36, blue: 0.20),
                    Color(red: 0.42, green: 0.09, blue: 0.08),
                ],
                center: .bottom,
                startRadius: 10,
                endRadius: 380
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - Pictures

    private var moodPicker: some View {
        section("asura.settings.moments", note: "asura.settings.moments.note") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 8)], spacing: 8) {
                ForEach(AsuraMood.allCases, id: \.self) { option in
                    Button {
                        mood = option
                    } label: {
                        Text(lang.t("asura.moment.\(option.rawValue)"))
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .foregroundStyle(mood == option ? V6Palette.ink : V6Palette.paper.opacity(0.8))
                            .frame(maxWidth: .infinity, minHeight: 30)
                            .background(Capsule().fill(mood == option ? V6Palette.paper : Color.white.opacity(0.06)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(mood == option ? .isSelected : [])
                }
            }
        }
    }

    private var artPicker: some View {
        section("asura.settings.look", note: "asura.settings.look.note") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 10)], spacing: 10) {
                ForEach(AsuraPreferences.art, id: \.self) { art in
                    let selected = model.asura.art(for: mood) == art
                    Button {
                        model.asura.setArt(art, for: mood)
                    } label: {
                        VStack(spacing: 4) {
                            if let image = AsuraLayerView.image("asura-art-\(art)") {
                                Image(decorative: image, scale: 1)
                                    .resizable()
                                    .interpolation(.high)
                                    .scaledToFit()
                                    .frame(height: 72)
                            }
                            Text(lang.t("asura.art.\(art)"))
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.white.opacity(selected ? 0.95 : 0.6))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.white.opacity(selected ? 0.12 : 0.035))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(
                                    selected ? Color(red: 0.96, green: 0.42, blue: 0.28) : .white.opacity(0.07),
                                    lineWidth: selected ? 2 : 1
                                )
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }

            if !model.asura.customArt.isEmpty {
                Button(lang.t("asura.settings.reset")) { model.asura.customArt = [:] }
                    .controlSize(.small)
            }
        }
    }

    // MARK: - Options

    private var options: some View {
        section("asura.settings.options", note: nil) {
            VStack(spacing: 0) {
                toggleRow("asura.settings.enabled", isOn: $model.asura.isEnabled)
                Divider().opacity(0.4)
                toggleRow("asura.settings.body", isOn: $model.asura.showsFullBody)
                    .disabled(!model.asura.isEnabled)
                Divider().opacity(0.4)
                toggleRow("asura.settings.animated", isOn: $model.asura.isAnimated)
                    .disabled(!model.asura.isEnabled)
                Divider().opacity(0.4)
                HStack {
                    rowText("asura.settings.card")
                    Spacer()
                    Picker("", selection: $model.asura.replyCardSeconds) {
                        ForEach(AsuraPreferences.replyCardChoices, id: \.self) { seconds in
                            Text(lang.t("asura.settings.seconds", seconds)).tag(seconds)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityLabel(lang.t("asura.settings.card"))
                }
                .padding(14)
            }
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.04)))
        }
    }

    private func toggleRow(_ key: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            rowText(key).frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .padding(14)
    }

    private func rowText(_ key: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(lang.t(key))
                .font(.system(size: 13, weight: .semibold))
            Text(lang.t("\(key).note"))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        }
    }

    private func section<Content: View>(
        _ titleKey: String,
        note: String?,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(lang.t(titleKey))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                if let note {
                    Text(lang.t(note))
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
            content()
        }
    }
}
