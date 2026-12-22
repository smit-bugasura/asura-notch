import SwiftUI
import AsuraNotchCore

/// v6 Personalization tab.
///
/// Two concerns, one preview:
/// - **Right slot** — what shows on the right of the closed island.
/// - **Center label** — what shows in the middle on external displays.
///
/// Everything else (idle behavior, per-tool agent colors, spinner, custom
/// avatars) was cut in the v6 redesign round.
struct AppearanceSettingsPane: View {
    var model: AppModel
    @Environment(\.appearsActive) private var appearsActive
    @State private var previewMode: UnifiedBars.Mode = .idle
    @State private var previewAutoCycle: Bool = true

    private var lang: LanguageManager { model.lang }
    private var editingProfile: NotchAppearanceDisplayProfile { model.appearanceSettingsProfile }
    private var editingPreferences: NotchAppearancePreferences {
        model.appearancePreferences(for: editingProfile)
    }
    private var previewLayout: V6ClosedLayout {
        editingProfile == .notch ? .macbook : .external
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                displayProfilePart
                notchPersonalizationPart
                sessionListPersonalizationPart
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(Color(red: 0.055, green: 0.055, blue: 0.06))
        .navigationTitle(lang.t("settings.tab.appearance"))
    }

    // MARK: - Display profile

    private var displayProfilePart: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader(
                title: lang.t("settings.appearance.profile.title"),
                note: lang.t("settings.appearance.profile.note")
            )

            HStack(spacing: 12) {
                displayProfileCard(
                    .topBar,
                    icon: "display",
                    title: lang.t("settings.appearance.profile.external.title"),
                    note: lang.t("settings.appearance.profile.external.note")
                )
                displayProfileCard(
                    .notch,
                    icon: "laptopcomputer",
                    title: lang.t("settings.appearance.profile.macbook.title"),
                    note: lang.t("settings.appearance.profile.macbook.note")
                )
            }
        }
    }

    private func displayProfileCard(
        _ profile: NotchAppearanceDisplayProfile,
        icon: String,
        title: String,
        note: String
    ) -> some View {
        let selected = editingProfile == profile
        return Button {
            model.appearanceSettingsProfile = profile
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(selected ? V6Palette.paper : V6Palette.paper.opacity(0.55))
                    .frame(width: 34)

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(note)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(2)
                }

                Spacer(minLength: 8)

                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(V6Palette.paper.opacity(0.9))
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(selected ? 0.1 : 0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(selected ? 0.85 : 0), lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Notch part

    private var notchPersonalizationPart: some View {
        VStack(alignment: .leading, spacing: 18) {
            partHeader(title: lang.t("settings.appearance.notchPart.title"))
            previewSection
            rightSlotSection
            centerLabelSection
            backgroundSection
        }
    }

    // MARK: - Session list part

    private var sessionListPersonalizationPart: some View {
        VStack(alignment: .leading, spacing: 18) {
            partHeader(title: lang.t("settings.appearance.sessionListPart.title"))
            sessionListPreviewSection
            usageDisplaySection
            stateIndicatorSection
            sessionGroupSection
            sessionSortSection
            staleThresholdSection
        }
    }

    // MARK: - Notch preview

    @ViewBuilder
    private var previewSection: some View {
        sectionHeader(title: lang.t("settings.appearance.preview"), note: nil)

        SettingsPreviewStage(contentTopPadding: 16, contentBottomPadding: 18) {
            VStack(spacing: 14) {
                previewStage
                previewControls
            }
            .padding(.horizontal, 18)
        }
    }

    private var previewStage: some View {
        let physicalNotchW: CGFloat = 180
        let pillHeight: CGFloat = 32

        return ZStack(alignment: .top) {
            if previewLayout == .macbook {
                // Physical hardware notch mock — pinned to the TOP of the
                // frame, same as the real physical cutout would sit at the
                // top of the display.
                V6ClosedPillShape()
                    .fill(Color.black)
                    .frame(width: physicalNotchW, height: pillHeight)
            }

            NotchPreviewPill(
                mode: previewMode,
                label: previewLabel,
                rightSlot: previewRightContent,
                layout: previewLayout,
                physicalNotchWidth: physicalNotchW,
                background: editingPreferences.background.color,
                showsAsura: model.asura.isEnabled
            )
            // Only here: animating the change itself would redraw the whole page.
            .animation(.timingCurve(0.4, 0, 0.2, 1, duration: 0.45), value: previewMode)
        }
        .frame(height: pillHeight)
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private var previewControls: some View {
        HStack(spacing: 10) {
            // Auto-cycle toggle (default on — drives the state chips).
            monoChip(
                title: previewAutoCycle
                    ? lang.t("settings.appearance.state.auto.on")
                    : lang.t("settings.appearance.state.auto.off"),
                selected: previewAutoCycle
            ) {
                previewAutoCycle.toggle()
            }

            // Manual state chips — selecting one turns off auto-cycle.
            ForEach([UnifiedBars.Mode.idle, .running, .waiting], id: \.self) { mode in
                monoChip(title: title(for: mode), selected: !previewAutoCycle && previewMode == mode) {
                    previewAutoCycle = false
                    previewMode = mode
                }
            }

            Spacer(minLength: 0)
        }
        // Rests while another app is in front.
        .task(id: previewAutoCycle && appearsActive) {
            guard previewAutoCycle, appearsActive else { return }
            let order: [UnifiedBars.Mode] = [.idle, .running, .waiting]
            while (try? await Task.sleep(for: .seconds(4))) != nil {
                previewMode = order[((order.firstIndex(of: previewMode) ?? 0) + 1) % order.count]
            }
        }
    }

    // MARK: - Session list preview

    @ViewBuilder
    private var sessionListPreviewSection: some View {
        sectionHeader(title: lang.t("settings.appearance.sessionPreview"), note: nil)

        SettingsPreviewStage(contentTopPadding: 20, contentBottomPadding: 28) {
            SessionListPanelPreview(
                sections: previewSessionSections,
                showsSections: editingPreferences.sessionGroup != .none,
                indicator: editingPreferences.sessionStateIndicator,
                profile: editingProfile,
                background: editingPreferences.background.previewColor,
                lang: lang
            )
            .padding(.horizontal, 18)
        }
        .padding(.top, 8)
    }

    // MARK: - 01 · Right slot

    @ViewBuilder
    private var rightSlotSection: some View {
        sectionHeader(
            title: lang.t("settings.appearance.rightSlot.title"),
            note: lang.t("settings.appearance.rightSlot.note")
        )

        HStack(spacing: 12) {
            rightSlotCard(.sign,   icon: { NotchSignView(sign: previewSign) },
                          title: lang.t("settings.appearance.rightSlot.sign"))
            rightSlotCard(.count,  icon: { CountBadgePreview(count: 3) },
                          title: lang.t("settings.appearance.rightSlot.count"))
            rightSlotCard(.agents, icon: { AgentsMiniGridPreview() },
                          title: lang.t("settings.appearance.rightSlot.agents"))
            rightSlotCard(.usage,  icon: { V6RightSlotView(content: .usage(42)) },
                          title: lang.t("settings.appearance.rightSlot.usage"))
            rightSlotCard(.none,   icon: { Text("—")
                                      .font(.system(size: 14, weight: .semibold).monospacedDigit())
                                      .foregroundStyle(V6Palette.paper.opacity(0.5)) },
                          title: lang.t("settings.appearance.rightSlot.none"))
        }
    }

    private func rightSlotCard<Content: View>(
        _ option: NotchRightSlot,
        @ViewBuilder icon: () -> Content,
        title: String
    ) -> some View {
        optionCard(selected: editingPreferences.rightSlot == option, title: title) {
            model.updateAppearancePreferences(for: editingProfile) { $0.rightSlot = option }
        } icon: {
            icon()
        }
    }

    // MARK: - 02 · Center label

    @ViewBuilder
    private var centerLabelSection: some View {
        sectionHeader(
            title: lang.t("settings.appearance.centerLabel.title"),
            note: lang.t("settings.appearance.centerLabel.note")
        )

        HStack(spacing: 12) {
            centerLabelCard(.agentAction, sample: "Claude · editing")
            centerLabelCard(.sessionName,  sample: "asura-notch")
            centerLabelCard(.off,          sample: "—")
        }
    }

    // MARK: - Background

    @ViewBuilder
    private var backgroundSection: some View {
        sectionHeader(
            title: lang.t("settings.appearance.background.title"),
            note: lang.t("settings.appearance.background.note")
        )

        HStack(spacing: 12) {
            ForEach(NotchBackgroundStyle.available) { option in
                optionCard(
                    selected: editingPreferences.background == option,
                    title: title(for: option)
                ) {
                    model.updateAppearancePreferences(for: editingProfile) { $0.background = option }
                } icon: {
                    V6ClosedPillShape()
                        .fill(option.previewColor)
                        .overlay(V6ClosedPillShape().stroke(Color.white.opacity(option == .glass ? 0.45 : 0.12), lineWidth: 1))
                        .frame(width: 72, height: 22)
                        .frame(width: 112, height: 40, alignment: .top)
                        // A small wallpaper, so Glass can be told apart from black.
                        .background(LinearGradient(colors: [.orange, .pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            }
        }
    }

    private func title(for option: NotchBackgroundStyle) -> String {
        switch option {
        case .graphite: lang.t("settings.appearance.background.graphite")
        case .black:    lang.t("settings.appearance.background.black")
        case .glass:    lang.t("settings.appearance.background.glass")
        }
    }

    private func centerLabelCard(_ option: NotchCenterLabel, sample: String) -> some View {
        let title: String = switch option {
        case .agentAction: lang.t("settings.appearance.centerLabel.agentAction")
        case .sessionName: lang.t("settings.appearance.centerLabel.sessionName")
        case .off:         lang.t("settings.appearance.centerLabel.off")
        }
        return optionCard(selected: editingPreferences.centerLabel == option, title: title) {
            model.updateAppearancePreferences(for: editingProfile) { $0.centerLabel = option }
        } icon: {
            Text(sample)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(V6Palette.paper.opacity(option == .off ? 0.4 : 0.9))
                .lineLimit(1)
        }
    }

    // MARK: - 02 · Usage

    @ViewBuilder
    private var usageDisplaySection: some View {
        sectionHeader(
            title: lang.t("settings.appearance.usageDisplay.title"),
            note: lang.t("settings.appearance.usageDisplay.note")
        )

        HStack(spacing: 12) {
            ForEach(NotchUsageDisplay.allCases) { option in
                optionCard(
                    selected: editingPreferences.usageDisplay == option,
                    title: title(for: option)
                ) {
                    model.updateAppearancePreferences(for: editingProfile) { $0.usageDisplay = option }
                } icon: {
                    UsageDisplayPreview(option: option)
                }
            }
        }
    }

    // MARK: - 03 · Session state

    @ViewBuilder
    private var stateIndicatorSection: some View {
        sectionHeader(
            title: lang.t("settings.appearance.stateIndicator.title"),
            note: lang.t("settings.appearance.stateIndicator.note")
        )

        HStack(spacing: 12) {
            stateIndicatorCard(.animatedDot)
            stateIndicatorCard(.bar)
            stateIndicatorCard(.glyph)
            stateIndicatorCard(.tint)
        }
    }

    private func stateIndicatorCard(_ option: NotchSessionStateIndicator) -> some View {
        optionCard(
            selected: editingPreferences.sessionStateIndicator == option,
            title: title(for: option)
        ) {
            model.updateAppearancePreferences(for: editingProfile) { $0.sessionStateIndicator = option }
        } icon: {
            StateIndicatorPreview(option: option)
        }
    }

    // MARK: - 04 · Session grouping

    @ViewBuilder
    private var sessionGroupSection: some View {
        sectionHeader(
            title: lang.t("settings.appearance.sessionGroup.title"),
            note: lang.t("settings.appearance.sessionGroup.note")
        )

        HStack(spacing: 12) {
            ForEach(NotchSessionGroup.allCases) { option in
                optionCard(
                    selected: editingPreferences.sessionGroup == option,
                    title: title(for: option)
                ) {
                    model.updateAppearancePreferences(for: editingProfile) { $0.sessionGroup = option }
                } icon: {
                    SessionGroupPreview(option: option)
                }
            }
        }
    }

    // MARK: - 05 · Session sorting

    @ViewBuilder
    private var sessionSortSection: some View {
        sectionHeader(
            title: lang.t("settings.appearance.sessionSort.title"),
            note: lang.t("settings.appearance.sessionSort.note")
        )

        HStack(spacing: 12) {
            ForEach(NotchSessionSort.allCases) { option in
                optionCard(
                    selected: editingPreferences.sessionSort == option,
                    title: title(for: option)
                ) {
                    model.updateAppearancePreferences(for: editingProfile) { $0.sessionSort = option }
                } icon: {
                    SessionSortPreview(option: option)
                }
            }
        }
    }

    // MARK: - 06 · Done timeout

    @ViewBuilder
    private var staleThresholdSection: some View {
        sectionHeader(
            title: lang.t("settings.appearance.staleThreshold.title"),
            note: lang.t("settings.appearance.staleThreshold.note")
        )

        Picker("", selection: Binding(
            get: { editingPreferences.completedStaleThreshold },
            set: { value in model.updateAppearancePreferences(for: editingProfile) { $0.completedStaleThreshold = value } }
        )) {
            ForEach(NotchCompletedStaleThreshold.allCases) { Text(title(for: $0)).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    // MARK: - Helpers

    private func partHeader(title: String) -> some View {
        Text(title)
            .font(.system(size: 22, weight: .bold))
            .foregroundStyle(.white)
    }

    private func optionCard<Icon: View>(
        selected: Bool,
        title: String,
        action: @escaping () -> Void,
        @ViewBuilder icon: () -> Icon
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                icon().frame(height: 48)

                Text(title)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .foregroundStyle(.white.opacity(selected ? 1 : 0.7))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(.white.opacity(selected ? 0.1 : 0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(selected ? 0.85 : 0), lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func sectionHeader(title: String, note: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
            if let note {
                Text(note)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.white.opacity(0.55))
            }
        }
    }

    private func monoChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .foregroundStyle(selected ? V6Palette.ink : V6Palette.paper.opacity(0.7))
                .background(
                    Capsule().fill(
                        selected ? V6Palette.paper : Color.white.opacity(0.06)
                    )
                )
        }
        .buttonStyle(.plain)
    }

    private func title(for mode: UnifiedBars.Mode) -> String {
        switch mode {
        case .idle:    lang.t("settings.appearance.state.idle")
        case .running: lang.t("settings.appearance.state.running")
        case .waiting: lang.t("settings.appearance.state.waiting")
        }
    }

    private func title(for option: NotchSessionStateIndicator) -> String {
        switch option {
        case .animatedDot: lang.t("settings.appearance.stateIndicator.animatedDot")
        case .bar:         lang.t("settings.appearance.stateIndicator.bar")
        case .glyph:       lang.t("settings.appearance.stateIndicator.glyph")
        case .tint:        lang.t("settings.appearance.stateIndicator.tint")
        }
    }

    private func title(for option: NotchUsageDisplay) -> String {
        switch option {
        case .hidden:  lang.t("settings.appearance.usageDisplay.hidden")
        case .compact: lang.t("settings.appearance.usageDisplay.compact")
        }
    }

    private func title(for option: NotchSessionGroup) -> String {
        switch option {
        case .none:    lang.t("settings.appearance.sessionGroup.none")
        case .state:   lang.t("settings.appearance.sessionGroup.state")
        case .agent:   lang.t("settings.appearance.sessionGroup.agent")
        case .project: lang.t("settings.appearance.sessionGroup.project")
        }
    }

    private func title(for option: NotchSessionSort) -> String {
        switch option {
        case .attention:  lang.t("settings.appearance.sessionSort.attention")
        case .lastUpdate: lang.t("settings.appearance.sessionSort.lastUpdate")
        }
    }

    private func title(for option: NotchCompletedStaleThreshold) -> String {
        switch option {
        case .twoMinutes:    lang.t("settings.appearance.staleThreshold.twoMinutes")
        case .fiveMinutes:   lang.t("settings.appearance.staleThreshold.fiveMinutes")
        case .tenMinutes:    lang.t("settings.appearance.staleThreshold.tenMinutes")
        case .twentyMinutes: lang.t("settings.appearance.staleThreshold.twentyMinutes")
        case .never:         lang.t("settings.appearance.staleThreshold.never")
        }
    }

    private var previewAgentCells: [AgentGridCell] {
        // Three Claude sessions, with one waiting when the preview mode is
        // `waiting` so the breathing tile is visible in the live preview.
        let claude = Color(hex: AgentTool.claudeCode.brandColorHex) ?? .white
        let waitingIdx = previewMode == .waiting ? 1 : -1
        return (0..<3).map { idx in
            if idx == waitingIdx {
                return .session(color: claude, state: .waiting)
            }
            return .session(color: claude, state: .running)
        }
    }

    private var previewSign: NotchSign {
        switch previewMode {
        case .idle: .done
        case .running: .working(2)
        case .waiting: .needsYou(1)
        }
    }

    private var previewLabel: String? {
        guard previewLayout == .external,
              editingPreferences.centerLabel != .off else { return nil }
        switch (previewMode, editingPreferences.centerLabel) {
        case (.idle, _):               return nil
        case (.waiting, _):            return lang.t("settings.appearance.preview.permissionNeeded")
        case (.running, .agentAction): return lang.t("settings.appearance.preview.agentEditing")
        case (.running, .sessionName): return "asura-notch"
        case (.running, .off):         return nil
        }
    }

    private var previewRightContent: NotchRightSlotContent? {
        switch editingPreferences.rightSlot {
        case .none: return nil
        case .sign: return .sign(previewSign)
        case .count: return .count(3)
        case .agents:
            return .agents(previewAgentCells)
        case .usage: return .usage(42)
        }
    }

    private var previewSessionSections: [AppearanceSessionPreviewSection] {
        let items = sortedPreviewSessionItems

        switch editingPreferences.sessionGroup {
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
                ("answer", lang.t("island.section.needsAnswer"), { $0.phase == .answer }),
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
            let groups = ["Codex", "Claude", "Cursor", "Gemini"]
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
        switch editingPreferences.sessionSort {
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
                id: "approval",
                detail: lang.t("settings.appearance.preview.approveShellCommand"),
                agent: "Codex",
                project: "asura-notch",
                branch: "v8-design",
                prompt: lang.t("settings.appearance.preview.promptImplementPlan"),
                age: "now",
                phase: .approval,
                attentionRank: 0,
                updatedRank: 2
            ),
            .init(
                id: "answer",
                detail: lang.t("settings.appearance.preview.waitingForAnswer"),
                agent: "Claude",
                project: "asura-notch",
                branch: "main",
                prompt: lang.t("settings.appearance.preview.promptChooseNotificationCopy"),
                age: "1m",
                phase: .answer,
                attentionRank: 1,
                updatedRank: 3
            ),
            .init(
                id: "running",
                detail: lang.t("settings.appearance.preview.editingSessionListPreview"),
                agent: "Cursor",
                project: "website",
                branch: "main",
                prompt: lang.t("settings.appearance.preview.promptTightenSettingsUI"),
                age: "2m",
                phase: .running,
                attentionRank: 2,
                updatedRank: 0
            ),
            .init(
                id: "done",
                detail: lang.t("settings.appearance.preview.replyAvailable"),
                agent: "Gemini",
                project: "docs",
                branch: "main",
                prompt: lang.t("settings.appearance.preview.promptSummarizeDesignBundle"),
                age: title(for: editingPreferences.completedStaleThreshold),
                phase: .done,
                attentionRank: 3,
                updatedRank: 1
            ),
            .init(
                id: "idle",
                detail: lang.t("settings.appearance.preview.completedEarlier"),
                agent: "Codex",
                project: "asura-notch",
                branch: nil,
                prompt: nil,
                age: lang.t("island.sessionOverview.idle"),
                phase: .idle,
                attentionRank: 4,
                updatedRank: 4
            ),
        ]
    }
}

// MARK: - Small preview ornaments

private struct AppearanceSessionPreviewSection: Identifiable {
    let id: String
    let title: String
    let items: [AppearanceSessionPreviewItem]
}

private struct AppearanceSessionPreviewItem: Identifiable {
    enum Phase {
        case approval
        case answer
        case running
        case done
        case idle
    }

    let id: String
    let detail: String
    let agent: String
    let project: String
    let branch: String?
    let prompt: String?
    let age: String
    let phase: Phase
    let attentionRank: Int
    let updatedRank: Int
}

private struct SettingsPreviewStage<Content: View>: View {
    var contentTopPadding: CGFloat = 20
    var contentBottomPadding: CGFloat = 24
    let content: Content

    init(
        contentTopPadding: CGFloat = 20,
        contentBottomPadding: CGFloat = 24,
        @ViewBuilder content: () -> Content
    ) {
        self.contentTopPadding = contentTopPadding
        self.contentBottomPadding = contentBottomPadding
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            content
                .padding(.top, contentTopPadding)
                .padding(.bottom, contentBottomPadding)
        }
        .frame(maxWidth: .infinity)
        .background(SettingsPreviewWallpaper())
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(.white.opacity(0.08), lineWidth: 1)
        )
    }
}

private struct SettingsPreviewWallpaper: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 60.0 / 255.0, green: 35.0 / 255.0, blue: 68.0 / 255.0),
                    Color(red: 95.0 / 255.0, green: 46.0 / 255.0, blue: 88.0 / 255.0),
                    Color(red: 168.0 / 255.0, green: 81.0 / 255.0, blue: 122.0 / 255.0),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            LinearGradient(
                colors: [
                    Color.black.opacity(0.10),
                    Color.black.opacity(0.26),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}

private struct SessionListPanelPreview: View {
    let sections: [AppearanceSessionPreviewSection]
    let showsSections: Bool
    let indicator: NotchSessionStateIndicator
    let profile: NotchAppearanceDisplayProfile
    let background: Color
    let lang: LanguageManager

    private var items: [AppearanceSessionPreviewItem] {
        sections.flatMap(\.items)
    }

    private var waitingCount: Int {
        items.filter { $0.phase == .approval || $0.phase == .answer }.count
    }

    private var runningCount: Int {
        items.filter { $0.phase == .running }.count
    }

    private var doneCount: Int {
        items.filter { $0.phase == .done }.count
    }

    private var idleCount: Int {
        items.filter { $0.phase == .idle }.count
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            panel(width: preferredPanelWidth)
            panel(width: 500)
            panel(width: 460)
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private var preferredPanelWidth: CGFloat {
        620
    }

    private func panel(width: CGFloat) -> some View {
        ZStack(alignment: .top) {
            surfaceShape
                .fill(background)
                .shadow(color: .black.opacity(0.36), radius: 22, y: 12)

            VStack(spacing: 0) {
                panelHead
                listBody
                panelFoot
            }
            .clipShape(surfaceShape)
        }
        .frame(width: width)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var surfaceShape: OpenedNotchSurfaceShape {
        OpenedNotchSurfaceShape(topProfile: profile == .notch ? .notch : .topBar)
    }

    private var sideInset: CGFloat {
        profile == .notch ? NotchShape.openedTopRadius + 14 : 14
    }

    private var panelHead: some View {
        HStack {
            SessionCounts(counts: [
                (lang.t("island.sessionOverview.waiting"), waitingCount, NotchDesignPalette.Status.waitingAggregate),
                (lang.t("island.sessionOverview.running"), runningCount, NotchDesignPalette.Status.running),
                (lang.t("island.sessionOverview.done"), doneCount, NotchDesignPalette.Status.completed),
                (lang.t("island.sessionOverview.idle"), idleCount, NotchDesignPalette.Status.idle),
            ])
            Spacer(minLength: 0)
            Image(systemName: "gearshape.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
        }
        .padding(.horizontal, sideInset)
        .frame(height: 46)
    }

    private var listBody: some View {
        VStack(spacing: 0) {
            ForEach(sections) { section in
                if showsSections {
                    sectionHeader(section)
                }

                ForEach(section.items) { item in
                    SessionLine(
                        title: item.prompt ?? item.detail,
                        project: item.project + (item.branch.map { " (\($0))" } ?? ""),
                        detail: item.prompt == nil ? nil : item.detail,
                        projectColor: AsuraPreferences.projectPalette[AsuraPreferences().projectColorIndex(for: item.project)],
                        phase: item.phase == .approval ? .waitingForApproval
                            : (item.phase == .answer ? .waitingForAnswer : (item.phase == .running ? .running : .completed)),
                        isIdle: item.phase == .idle,
                        indicator: indicator
                    ) {
                        Text(item.age).font(.system(size: 12)).foregroundStyle(.white.opacity(0.4))
                    }
                    .padding(.horizontal, 8)
                    .padding(.horizontal, sideInset - 8)
                    .padding(.bottom, 2)
                }
            }
        }
    }

    private func sectionHeader(_ section: AppearanceSessionPreviewSection) -> some View {
        HStack(spacing: 6) {
            Text(section.title).foregroundStyle(.white.opacity(0.55))
            Text("\(section.items.count)").foregroundStyle(.white.opacity(0.32)).monospacedDigit()
            Spacer(minLength: 0)
        }
        .font(.system(size: 11.5, weight: .medium))
        .padding(.horizontal, sideInset)
        .padding(.top, 8)
        .padding(.bottom, 2)
    }

    private var panelFoot: some View {
        Color.clear
            .frame(height: 12)
    }
}

private struct CountBadgePreview: View {
    let count: Int
    var body: some View {
        Text("×\(count)")
            .font(.system(size: 12, weight: .semibold).monospacedDigit())
            .foregroundStyle(V6Palette.paper.opacity(0.72))
    }
}

private struct AgentsMiniGridPreview: View {
    var body: some View {
        let claude = Color(hex: AgentTool.claudeCode.brandColorHex) ?? .white
        HStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(claude)
                    .frame(width: 8, height: 8)
            }
        }
    }
}

private struct StateIndicatorPreview: View {
    let option: NotchSessionStateIndicator

    var body: some View {
        HStack(spacing: 8) {
            indicator
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(V6Palette.paper.opacity(option == .tint ? 0.55 : 0.22))
                .frame(width: 58, height: 6)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(option == .tint ? Color(hex: AgentTool.codex.brandColorHex)?.opacity(0.22) ?? Color.white.opacity(0.08) : Color.clear)
        )
    }

    @ViewBuilder
    private var indicator: some View {
        let color = Color(hex: AgentTool.codex.brandColorHex) ?? V6Palette.paper
        switch option {
        case .animatedDot:
            Circle()
                .fill(color)
                .frame(width: 10, height: 10)
                .shadow(color: color.opacity(0.55), radius: 5)
        case .bar:
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(color)
                .frame(width: 4, height: 28)
        case .glyph:
            Image(systemName: "sparkle")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(color)
        case .tint:
            Circle()
                .fill(V6Palette.paper.opacity(0.72))
                .frame(width: 10, height: 10)
        }
    }
}

private struct UsageDisplayPreview: View {
    let option: NotchUsageDisplay

    var body: some View {
        HStack(spacing: 14) {
            if option == .compact {
                usageChip("Cl", window: "5h", value: 42, color: Color(hex: AgentTool.claudeCode.brandColorHex) ?? .orange)
                usageChip("Cx", window: "7d", value: 13, color: Color(hex: AgentTool.codex.brandColorHex) ?? .blue)
            } else {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(V6Palette.paper.opacity(0.18))
                    .frame(width: 72, height: 5)
            }
        }
    }

    private func usageChip(_ title: String, window: String, value: Int, color: Color) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(V6Palette.paper.opacity(0.66))
            Text(window)
                .font(.system(size: 9, weight: .semibold).monospacedDigit())
                .foregroundStyle(V6Palette.paper.opacity(0.42))
            Text("\(value)%")
                .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                .foregroundStyle(color)
        }
        .fixedSize()
    }
}

private struct SessionGroupPreview: View {
    let option: NotchSessionGroup

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch option {
            case .none:
                previewLine(width: 72, color: V6Palette.paper.opacity(0.42))
                previewLine(width: 54, color: V6Palette.paper.opacity(0.28))
                previewLine(width: 64, color: V6Palette.paper.opacity(0.22))
            case .state:
                groupBlock(width: 52)
                groupBlock(width: 70)
            case .agent:
                agentBlock(color: Color(hex: AgentTool.claudeCode.brandColorHex) ?? .white)
                agentBlock(color: Color(hex: AgentTool.codex.brandColorHex) ?? .white)
            case .project:
                groupBlock(width: 76)
                groupBlock(width: 46)
            }
        }
        .frame(width: 84, alignment: .leading)
    }

    private func previewLine(width: CGFloat, color: Color) -> some View {
        RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(color)
            .frame(width: width, height: 5)
    }

    private func groupBlock(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            previewLine(width: width * 0.48, color: V6Palette.paper.opacity(0.48))
            previewLine(width: width, color: V6Palette.paper.opacity(0.22))
        }
    }

    private func agentBlock(color: Color) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            previewLine(width: 54, color: V6Palette.paper.opacity(0.25))
        }
    }
}

private struct SessionSortPreview: View {
    let option: NotchSessionSort

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(rows.indices, id: \.self) { index in
                HStack(spacing: 6) {
                    Text(rows[index].rank)
                        .font(.system(size: 9, weight: .semibold).monospacedDigit())
                        .foregroundStyle(V6Palette.paper.opacity(0.55))
                        .frame(width: 12, alignment: .leading)
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(rows[index].color)
                        .frame(width: rows[index].width, height: 5)
                }
            }
        }
        .frame(width: 82, alignment: .leading)
    }

    private var rows: [(rank: String, width: CGFloat, color: Color)] {
        switch option {
        case .attention:
            return [
                ("!", 62, Color(hex: AgentTool.claudeCode.brandColorHex) ?? .white),
                ("2", 48, V6Palette.paper.opacity(0.28)),
                ("3", 58, V6Palette.paper.opacity(0.2)),
            ]
        case .lastUpdate:
            return [
                ("1", 64, V6Palette.paper.opacity(0.38)),
                ("2", 56, V6Palette.paper.opacity(0.3)),
                ("3", 42, V6Palette.paper.opacity(0.22)),
            ]
        }
    }
}
