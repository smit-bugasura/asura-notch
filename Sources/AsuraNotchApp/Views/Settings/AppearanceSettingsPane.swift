import SwiftUI
import AsuraNotchCore

/// How the closed and the open notch look, each with a live picture above its choices.
struct AppearanceSettingsPane: View {
    @Bindable var model: AppModel

    private var lang: LanguageManager { model.lang }
    private var profile: NotchAppearanceDisplayProfile { model.appearanceSettingsProfile }
    private var preferences: NotchAppearancePreferences { model.appearancePreferences(for: profile) }

    var body: some View {
        Form {
            Section {
                Picker(lang.t("settings.appearance.profile.title"), selection: $model.appearanceSettingsProfile) {
                    Text(lang.t("settings.appearance.profile.macbook.title")).tag(NotchAppearanceDisplayProfile.notch)
                    Text(lang.t("settings.appearance.profile.external.title")).tag(NotchAppearanceDisplayProfile.topBar)
                }
                .pickerStyle(.segmented)
            } footer: {
                Text(lang.t("settings.appearance.profile.note"))
            }

            Section(lang.t("settings.appearance.notchPart.title")) {
                ClosedNotchPreview(
                    profile: profile, preferences: preferences, showsAsura: model.asura.isEnabled, lang: lang
                )
                menu("rightSlot", \.rightSlot, of: NotchRightSlot.allCases)
                // The camera housing covers this place on a MacBook.
                if profile == .topBar { menu("centerLabel", \.centerLabel, of: NotchCenterLabel.allCases) }
                backgroundPicker
            }

            Section(lang.t("settings.appearance.sessionListPart.title")) {
                openPreview
                menu("stateIndicator", \.sessionStateIndicator, of: NotchSessionStateIndicator.allCases)
                menu("idle", \.idleSessions, of: NotchIdleSessions.allCases)
                menu("staleThreshold", \.completedStaleThreshold, of: NotchCompletedStaleThreshold.allCases)
                menu("sessionGroup", \.sessionGroup, of: NotchSessionGroup.allCases)
                menu("sessionSort", \.sessionSort, of: NotchSessionSort.allCases)
                menu("usageDisplay", \.usageDisplay, of: NotchUsageDisplay.allCases)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(lang.t("settings.tab.appearance"))
    }

    /// One choice as a row. The texts are named after the choice and its values.
    private func menu<Option: Identifiable & Hashable & RawRepresentable>(
        _ key: String, _ value: WritableKeyPath<NotchAppearancePreferences, Option>, of options: [Option]
    ) -> some View where Option.RawValue == String {
        Picker(selection: Binding(
            get: { preferences[keyPath: value] },
            set: { option in model.updateAppearancePreferences(for: profile) { $0[keyPath: value] = option } }
        )) {
            ForEach(options) { Text(lang.t("settings.appearance.\(key).\($0.rawValue)")).tag($0) }
        } label: {
            Text(lang.t("settings.appearance.\(key).title"))
            Text(lang.t("settings.appearance.\(key).note"))
        }
    }

    private var backgroundPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(lang.t("settings.appearance.background.title"))
                Text(lang.t("settings.appearance.background.note")).font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                ForEach(NotchBackgroundStyle.available) { style in
                    WallpaperChoice(
                        title: lang.t("settings.appearance.background.\(style.rawValue)"),
                        isSelected: preferences.background == style
                    ) {
                        model.updateAppearancePreferences(for: profile) { $0.background = style }
                    } notch: {
                        let shape = UnevenRoundedRectangle(bottomLeadingRadius: 8, bottomTrailingRadius: 8, style: .continuous)
                        shape
                            .fill(style.previewColor)
                            .overlay { if style == .glass { shape.stroke(.white.opacity(0.4), lineWidth: 1) } }
                            .frame(width: 84, height: 46)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: - Open notch

    private var openPreview: some View {
        SessionListPanelPreview(
            sections: previewSessionSections,
            showsSections: preferences.sessionGroup != .none,
            indicator: preferences.sessionStateIndicator,
            idleSessions: preferences.idleSessions,
            profile: profile,
            background: preferences.background.previewColor,
            lang: lang
        )
        .padding(.horizontal, 20)
        .padding(.bottom, 24)
        .background(PreviewWallpaper())
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.vertical, 4)
    }

    private var previewSessionSections: [AppearanceSessionPreviewSection] {
        let items = sortedPreviewSessionItems.filter { preferences.idleSessions != .hidden || $0.phase != .idle }

        switch preferences.sessionGroup {
        case .none:
            return [
                AppearanceSessionPreviewSection(
                    id: "all",
                    title: lang.t("settings.appearance.sessionGroup.none"),
                    items: items
                )
            ]
        case .state:
            let groups: [(String, String, (AppearanceSessionPreviewItem) -> Bool)] = [
                ("approval", lang.t("island.section.needsApproval"), { $0.phase == .approval }),
                ("running", lang.t("island.section.inProgress"), { $0.phase == .running }),
                ("done", lang.t("island.section.justDone"), { $0.phase == .done }),
                ("idle", lang.t("island.section.idle"), { $0.phase == .idle }),
            ]
            return groups.compactMap { id, title, include in
                let groupItems = items.filter(include)
                guard !groupItems.isEmpty else { return nil }
                return AppearanceSessionPreviewSection(id: id, title: title, items: groupItems)
            }
        case .agent:
            let groups = ["Codex", "Claude", "Gemini"]
            return groups.compactMap { agent in
                let groupItems = items.filter { $0.agent == agent }
                guard !groupItems.isEmpty else { return nil }
                return AppearanceSessionPreviewSection(id: agent, title: agent, items: groupItems)
            }
        case .project:
            let groups = ["asura-notch", "website", "docs"]
            return groups.compactMap { project in
                let groupItems = items.filter { $0.project == project }
                guard !groupItems.isEmpty else { return nil }
                return AppearanceSessionPreviewSection(id: project, title: project, items: groupItems)
            }
        }
    }

    private var sortedPreviewSessionItems: [AppearanceSessionPreviewItem] {
        switch preferences.sessionSort {
        case .attention:
            return previewSessionItems.sorted { lhs, rhs in
                if lhs.attentionRank == rhs.attentionRank {
                    return lhs.updatedRank < rhs.updatedRank
                }
                return lhs.attentionRank < rhs.attentionRank
            }
        case .lastUpdate:
            return previewSessionItems.sorted { $0.updatedRank < $1.updatedRank }
        }
    }

    private var previewSessionItems: [AppearanceSessionPreviewItem] {
        [
            .init(
                id: "approval", detail: lang.t("settings.appearance.preview.approveShellCommand"),
                agent: "Codex", project: "asura-notch", prompt: lang.t("settings.appearance.preview.promptImplementPlan"),
                age: lang.t("island.age.now"), phase: .approval, attentionRank: 0, updatedRank: 2
            ),
            .init(
                id: "running", detail: lang.t("settings.appearance.preview.editingSessionListPreview"),
                agent: "Claude", project: "website", prompt: lang.t("settings.appearance.preview.promptTightenSettingsUI"),
                age: "12m", phase: .running, attentionRank: 2, updatedRank: 0
            ),
            .init(
                id: "done", detail: lang.t("settings.appearance.preview.replyAvailable"),
                agent: "Gemini", project: "docs", prompt: lang.t("settings.appearance.preview.promptSummarizeDesignBundle"),
                age: "1m", phase: .done, attentionRank: 3, updatedRank: 1
            ),
            .init(
                id: "idle", detail: lang.t("settings.appearance.preview.completedEarlier"),
                agent: "Claude", project: "asura-notch", prompt: lang.t("settings.appearance.preview.promptChooseNotificationCopy"),
                age: "2h", phase: .idle, attentionRank: 4, updatedRank: 4
            ),
        ]
    }
}

/// The closed notch in one state after the other. On its own, so only this is redrawn when the state changes.
private struct ClosedNotchPreview: View {
    let profile: NotchAppearanceDisplayProfile
    let preferences: NotchAppearancePreferences
    let showsAsura: Bool
    let lang: LanguageManager

    @Environment(\.appearsActive) private var appearsActive
    @State private var previewMode: UnifiedBars.Mode = .running

    var body: some View {
        NotchPreviewPill(
            mode: previewMode,
            label: previewLabel,
            rightSlot: previewRightSlot,
            layout: profile == .notch ? .macbook : .external,
            physicalNotchWidth: 180,
            background: preferences.background.color,
            showsAsura: showsAsura
        )
        // Only here: animating the change itself would redraw the whole page.
        .animation(.timingCurve(0.4, 0, 0.2, 1, duration: 0.45), value: previewMode)
        .frame(height: 84, alignment: .top)
        .background(PreviewWallpaper())
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.vertical, 4)
        // Shows one state after the other, and rests while another app is in front.
        .task(id: appearsActive) {
            guard appearsActive else { return }
            let order: [UnifiedBars.Mode] = [.idle, .running, .waiting]
            while (try? await Task.sleep(for: .seconds(4))) != nil {
                previewMode = order[((order.firstIndex(of: previewMode) ?? 0) + 1) % order.count]
            }
        }
    }

    private var previewLabel: String? {
        switch (previewMode, preferences.centerLabel) {
        case _ where profile == .notch: nil
        case (_, .off), (.idle, _): nil
        case (.waiting, _): lang.t("settings.appearance.preview.permissionNeeded")
        case (.running, .agentAction): lang.t("settings.appearance.preview.agentEditing")
        case (.running, .sessionName): "asura-notch"
        }
    }

    private var previewRightSlot: NotchRightSlotContent? {
        switch preferences.rightSlot {
        case .none: nil
        case .sign: .sign(previewMode == .idle ? .done : (previewMode == .running ? .working(2) : .needsYou(1)))
        case .count: .count(3)
        case .usage: .usage(42)
        case .agents:
            // Three Claude sessions, the second one waiting in turn.
            .agents((0..<3).map {
                .session(
                    color: Color(hex: AgentTool.claudeCode.brandColorHex) ?? .white,
                    state: previewMode == .waiting && $0 == 1 ? .waiting : .running
                )
            })
        }
    }
}

/// A small screen with the notch on it, as one of several choices.
struct WallpaperChoice<Notch: View>: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder let notch: Notch

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                PreviewWallpaper()
                    .frame(height: 84)
                    .overlay(alignment: .top) { notch }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(isSelected ? Color.accentColor : .white.opacity(0.1), lineWidth: isSelected ? 3 : 1)
                    )
                Text(title).fontWeight(isSelected ? .semibold : .regular)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The sand of the app icon: a black notch and a red Asura both stand out on it.
struct PreviewWallpaper: View {
    var body: some View {
        LinearGradient(
            colors: [Color(red: 0.97, green: 0.86, blue: 0.67), Color(red: 0.94, green: 0.72, blue: 0.47)],
            startPoint: .top, endPoint: .bottom
        )
    }
}

private struct AppearanceSessionPreviewSection: Identifiable {
    let id: String
    let title: String
    let items: [AppearanceSessionPreviewItem]
}

private struct AppearanceSessionPreviewItem: Identifiable {
    enum Phase {
        case approval
        case running
        case done
        case idle
    }

    let id: String
    let detail: String
    let agent: String
    let project: String
    let prompt: String
    let age: String
    let phase: Phase
    let attentionRank: Int
    let updatedRank: Int
}

/// The open notch with made-up sessions.
private struct SessionListPanelPreview: View {
    let sections: [AppearanceSessionPreviewSection]
    let showsSections: Bool
    let indicator: NotchSessionStateIndicator
    let idleSessions: NotchIdleSessions
    let profile: NotchAppearanceDisplayProfile
    let background: Color
    let lang: LanguageManager

    var body: some View {
        let shape = OpenedNotchSurfaceShape(topProfile: profile == .notch ? .notch : .topBar)
        let sideInset = (profile == .notch ? NotchShape.openedTopRadius : 0) + 14
        VStack(spacing: 0) {
            HStack {
                SessionCounts(counts: [
                    (lang.t("island.sessionOverview.waiting"), 1, NotchDesignPalette.Status.waitingAggregate),
                    (lang.t("island.sessionOverview.running"), 1, NotchDesignPalette.Status.running),
                    (lang.t("island.sessionOverview.done"), 1, NotchDesignPalette.Status.completed),
                    (lang.t("island.sessionOverview.idle"), 1, NotchDesignPalette.Status.idle),
                ])
                Spacer(minLength: 0)
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .frame(height: 46)

            ForEach(sections) { section in
                if showsSections {
                    HStack(spacing: 6) {
                        Text(section.title).foregroundStyle(.white.opacity(0.55))
                        Text("\(section.items.count)").foregroundStyle(.white.opacity(0.32)).monospacedDigit()
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .padding(.top, 8)
                    .padding(.bottom, 2)
                }
                ForEach(section.items) { item in
                    SessionLine(
                        title: item.prompt,
                        project: item.project,
                        detail: item.detail,
                        projectColor: AsuraPreferences.projectPalette[AsuraPreferences().projectColorIndex(for: item.project)],
                        phase: item.phase == .approval ? .waitingForApproval : (item.phase == .running ? .running : .completed),
                        isIdle: item.phase == .idle,
                        isShort: item.phase == .idle && idleSessions == .oneLine,
                        indicator: indicator
                    ) {
                        Text(item.age)
                            .font(.system(size: 12))
                            .foregroundStyle(item.phase == .running ? NotchDesignPalette.Status.running : .white.opacity(0.4))
                    }
                    .padding(.bottom, 2)
                }
            }
        }
        .padding(.horizontal, sideInset)
        .padding(.bottom, 12)
        .background { shape.fill(background).shadow(color: .black.opacity(0.36), radius: 22, y: 12) }
        .frame(maxWidth: 620)
        .frame(maxWidth: .infinity)
    }
}
