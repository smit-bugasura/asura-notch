import SwiftUI

struct SoundSettingsPane: View {
    var model: AppModel

    private var lang: LanguageManager { model.lang }

    @State private var customSounds = NotificationSoundService.customSounds()
    @State private var isAdding = false
    @State private var problem: String?

    private var availableSounds: [String] {
        customSounds + NotificationSoundService.availableSounds()
    }

    var body: some View {
        Form {
            Section(lang.t("settings.sound.notifications")) {
                Toggle(lang.t("settings.sound.mute"), isOn: Binding(
                    get: { model.isSoundMuted },
                    set: { _ in model.toggleSoundMuted() }
                ))
            }

            Section {
                Button(lang.t("settings.sound.add"), systemImage: "plus") { isAdding = true }
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            } footer: {
                Text(lang.t("settings.sound.add.note", Int(NotificationSoundService.maximumDuration)))
            }

            Section(lang.t("settings.sound.selectSound")) {
                List(availableSounds, id: \.self) { name in
                    Button {
                        model.selectedSoundName = name
                        NotificationSoundService.play(name)
                    } label: {
                        HStack {
                            Text(NotificationSoundService.displayName(name))
                                .foregroundStyle(.primary)
                            Spacer()
                            if customSounds.contains(name) {
                                Button {
                                    do {
                                        try NotificationSoundService.remove(name)
                                        problem = nil
                                        if model.selectedSoundName == name { model.selectedSoundName = NotificationSoundService.defaultSoundName }
                                    } catch {
                                        problem = error.localizedDescription
                                    }
                                    customSounds = NotificationSoundService.customSounds()
                                } label: {
                                    Image(systemName: "trash").foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help(lang.t("settings.sound.remove"))
                                .accessibilityLabel(lang.t("settings.sound.remove"))
                            }
                            if name == model.selectedSoundName {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.blue)
                                    .fontWeight(.semibold)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(lang.t("settings.tab.sound"))
        .fileImporter(isPresented: $isAdding, allowedContentTypes: [.audio]) { result in
            do {
                let name = try NotificationSoundService.add(result.get())
                customSounds = NotificationSoundService.customSounds()
                model.selectedSoundName = name
                NotificationSoundService.play(name)
                problem = nil
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}
