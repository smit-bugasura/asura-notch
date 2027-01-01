import SwiftUI
import AsuraNotchCore

private struct NotificationContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// What the open notch shows below its header.
extension NotchPanelView {
    var openedContent: some View {
        VStack(spacing: 0) {
            if !model.hasAnyInstalledAgent {
                installHooksHint
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
            }

            if model.extras.logs.showsTreasure, !isNotificationMode {
                treasure
            } else if model.shouldShowSessionBootstrapPlaceholder {
                sessionBootstrapPlaceholder
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
            } else if model.surfacedSessions.isEmpty {
                stage(mood: asuraMood, headline: model.lang.t("island.noTerminals"), project: nil) {
                    Text(model.lang.t(model.recentSessions.isEmpty ? "island.startAgent" : "island.recentSessions"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(2)
                } trailing: {
                    NotchStats(model: model)
                }
                extrasRows(isGlowBehind: false)
            } else {
                sessionList
            }
        }
        // Follows a card that changes while it is open.
        .background(
            GeometryReader { geo in
                Color.clear.preference(key: NotificationContentHeightKey.self, value: geo.size.height)
            }
        )
        .onPreferenceChange(NotificationContentHeightKey.self) { height in
            if height > 0, isNotificationMode, measured == nil {
                model.measuredNotificationContentHeight = height
            }
        }
    }

    /// Music, meetings and more, then the files and the texts that were copied.
    @ViewBuilder
    private func extrasRows(isGlowBehind: Bool) -> some View {
        NotchExtrasView(model: model, sideInset: sessionListSideInset)
            .modifier(Arrival(order: 3, hasArrived: hasArrived))
            .zIndex(isGlowBehind ? -1 : 0) // The glow of the music stays behind everything else.
        FileShelfRow(model: model, sideInset: sessionListSideInset, isTargeted: isDropTargeted)
            .modifier(Arrival(order: 3, hasArrived: hasArrived))
        ClipboardRow(model: model, sideInset: sessionListSideInset)
            .modifier(Arrival(order: 3, hasArrived: hasArrived))
    }

    /// Asura with one line about what is going on. Colour is left to Asura.
    private func stage<Detail: View, Trailing: View>(
        mood: AsuraMood,
        headline: String,
        project: String?,
        @ViewBuilder detail: () -> Detail,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: 14) {
            if model.asura.showsStage {
                // He lands first, on his own; see `AsuraLayerView`.
                AsuraView(
                    mood: mood,
                    style: .body,
                    size: 80,
                    art: model.asura.art(for: mood),
                    animated: model.asura.isAnimated
                )
                .modifier(Arrival(order: 0, hasArrived: model.asura.isAnimated ? isOpened : hasArrived))
            }
            VStack(alignment: .leading, spacing: 4) {
                // The project's name leaves before it shrinks to a few dots.
                ViewThatFits(in: .horizontal) {
                    if let project {
                        HStack(spacing: 8) {
                            Text(headline).foregroundStyle(.white).fixedSize()
                            Text(project)
                                .fontWeight(.regular)
                                .foregroundStyle(.white.opacity(0.45))
                                .truncationMode(.middle)
                                .frame(minWidth: 60, idealWidth: 60, maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    Text(headline).foregroundStyle(.white).minimumScaleFactor(0.8)
                }
                .font(.system(size: 20, weight: .semibold))
                .tracking(-0.3)
                .lineLimit(1)
                detail()
            }
            .modifier(Arrival(order: 1, hasArrived: hasArrived))
            Spacer(minLength: 12)
            trailing().modifier(Arrival(order: 2, hasArrived: hasArrived))
        }
        .padding(.horizontal, sessionListSideInset)
        .frame(height: model.asura.showsStage ? Self.asuraStageHeight : Self.sessionHeaderHeight)
    }

    private var hairline: some View {
        Rectangle().fill(.white.opacity(0.08)).frame(height: 1).padding(.horizontal, sessionListSideInset)
    }

    /// Persistent hint at the top of the expanded island while no agent
    /// hooks are installed. Decoupled from session presence — process
    /// discovery routinely surfaces sessions even on a freshly cleaned
    /// install, so the empty-state branch alone never reaches users who
    /// already run an agent.
    private var installHooksHint: some View {
        Button {
            model.showOnboarding()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                Text(model.lang.t("island.hint.installHooks"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.4))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.07))
            )
        }
        .buttonStyle(.plain)
    }

    private var treasure: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            VStack(spacing: 0) {
                stage(mood: .done, headline: lang.t("treasure.title"), project: nil) {
                    Text(lang.t("treasure.note"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                } trailing: {
                    TreasureStats(model: model, now: context.date)
                }
                hairline
                TreasureView(model: model, now: context.date).padding(.horizontal, sessionListSideInset)
            }
            .padding(.top, 2)
        }
        .transition(.opacity)
    }

    private var sessionBootstrapPlaceholder: some View {
        VStack(spacing: 12) {
            Spacer()
            ProgressView()
                .progressViewStyle(.circular)
                .tint(.white.opacity(0.7))
                .scaleEffect(0.8)
            Text(model.lang.t("island.checkingTerminals"))
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white.opacity(0.58))
            Text(model.lang.t("island.terminalOwnership"))
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.28))
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var actionableSessionID: String? {
        model.notchSurface.sessionID
    }

    /// Whether the panel was opened by a notification (show only actionable session + footer).
    var isNotificationMode: Bool {
        model.notchOpenReason == .notification && actionableSessionID != nil
    }

    private var sessionListSideInset: CGFloat {
        // The notch shape curves in by its top radius; the rest is one even 14pt margin.
        (usesNotchAwareOpenedHeader ? NotchShape.openedTopRadius : 0) + NotchShape.contentInset
    }

    private var sessionList: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let referenceDate = context.date

            if isNotificationMode {
                // Notification mode: NO ScrollView — content sizes naturally
                sessionListContent(referenceDate: referenceDate)
                    .padding(.top, 2)
                    .padding(.bottom, NotchShape.contentInset)
                    .onHover { hovering in
                        if hovering {
                            model.notePointerInsideNotchSurface()
                        } else {
                            model.handlePointerExitedNotchSurface()
                        }
                    }
            } else {
                VStack(spacing: 0) {
                    sessionPanelHeader(referenceDate: referenceDate)
                    extrasRows(isGlowBehind: true)
                    if !model.notchListSessions.isEmpty {
                        Group {
                            if let fuse = model.extras.fuse(at: referenceDate) {
                                Button {
                                    withAnimation(.easeOut(duration: 0.2)) { model.extras.showsCurve.toggle() }
                                } label: {
                                    if model.extras.showsCurve {
                                        LimitCurve(fuse: fuse, points: model.extras.usageHistory.points(for: fuse), now: referenceDate, lang: lang)
                                    } else {
                                        FuseView(fuse: fuse, now: referenceDate, lang: lang).contentShape(Rectangle())
                                    }
                                }
                                .buttonStyle(.plain)
                                .help(model.extras.showsCurve ? "" : lang.t("fuse.help"))
                                .padding(.horizontal, sessionListSideInset)
                            } else {
                                hairline
                            }
                        }
                        .modifier(Arrival(order: 3, hasArrived: hasArrived))
                    }

                    // Rows dissolve at the edge of the notch, most of all when there are more below.
                    let fade: CGFloat = model.notchListSessions.count > OverlayPanelController.maxVisibleSessionRows ? 28 : 12
                    ScrollView(.vertical) {
                        sessionRowsContent(referenceDate: referenceDate)
                            .padding(.top, 6)
                            .padding(.bottom, fade)
                    }
                    .scrollIndicators(.hidden)
                    .scrollBounceBehavior(.basedOnSize)
                    .mask {
                        BottomFade(height: fade)
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    /// The one session a notification is about.
    @ViewBuilder
    private func sessionListContent(referenceDate: Date) -> some View {
        if let session = model.activeNotchCardSession, let confirmation = model.extras.confirmation {
            confirmationCard(confirmation, session: session)
        } else if let session = model.activeNotchCardSession {
            // Nobody answered for a while, so this is the second call.
            let since = session.phase.requiresAttention && model.asura.features.contains(.callAgain) ? model.extras.waits[session.id]?.since : nil
            let waited = since.map { Date.now.timeIntervalSince($0) } ?? 0
            let isSecondCall = waited >= NotchExtras.callAgainDelay - 1
            VStack(spacing: 0) {
                if model.asura.showsStage {
                    let mood = AsuraMood(session: session, at: session.phase == .completed ? session.updatedAt : referenceDate)
                    stage(
                        mood: mood,
                        headline: isSecondCall ? lang.t("request.still") : session.permissionRequest?.plan != nil && model.asura.features.contains(.plans)
                            ? lang.t("plan.title", session.completionReplyRecipientName)
                            : lang.t("asura.mood.\(mood.rawValue)", session.completionReplyRecipientName),
                        project: model.projectGroupName(for: session)
                    ) {
                        if isSecondCall {
                            Text(lang.t("request.since", session.completionReplyRecipientName, Int((waited / 60).rounded())))
                                .font(.system(size: 12.5))
                                .foregroundStyle(.white.opacity(0.6))
                                .lineLimit(1)
                        } else if let prompt = session.claudeMetadata?.conversationName ?? session.latestUserPromptText ?? session.spotlightHeadlinePromptText {
                            Text(prompt)
                                .font(.system(size: 12.5))
                                .foregroundStyle(.white.opacity(0.6))
                                .lineLimit(1)
                        }
                    } trailing: {
                        VStack(alignment: .trailing, spacing: 4) {
                            if let terminal = session.spotlightTerminalBadge {
                                TerminalBadge(name: terminal)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.5))
                            }
                            showAllButton(for: session)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { model.jumpToSession(session) }
                } else {
                    showAllButton(for: session)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.horizontal, sessionListSideInset)
                }

                NotchSessionRow(
                    model: model,
                    session: session,
                    referenceDate: referenceDate,
                    isActionable: true,
                    presentation: .notification,
                    sideInset: sessionListSideInset,
                    showsAgentName: Set(model.notchListSessions.map(\.tool)).count > 1
                )
                .id(notificationCardIdentity(for: session))
                .modifier(Arrival(order: 3, hasArrived: hasArrived))
            }
        }
    }

    /// Sits at the top, so the box or the buttons are always the last thing in the notch.
    @ViewBuilder
    private func showAllButton(for session: AgentSession) -> some View {
        if model.allSessions.count > 1 {
            Button {
                model.expandNotificationToSessionList(clearExpansion: session.phase == .completed)
            } label: {
                Text(lang.t("island.showAll", model.allSessions.count))
                    .font(.system(size: 12))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(QuietButtonStyle(rest: 0.5))
        }
    }

    /// What the user just did, in the place of the buttons.
    private func confirmationCard(_ confirmation: Confirmation, session: AgentSession) -> some View {
        let agent = session.completionReplyRecipientName
        return VStack(spacing: 0) {
            stage(
                mood: confirmation.kind == .denied ? .plan : .done,
                headline: lang.t("confirm.\(confirmation.kind.rawValue)"),
                project: model.projectGroupName(for: session)
            ) {
                Group {
                    switch confirmation.kind {
                    case .denied: Text(lang.t("confirm.denied.note", agent))
                    case .queued:
                        Text(model.extras.messages.messages[session.id]?.sendsAt.map { lang.t("confirm.queued.note", FuseView.time($0)) } ?? "")
                    case .allowed, .answered, .sent: Text(lang.t("confirm.carriesOn", agent))
                    }
                }
                .font(.system(size: 12.5))
                .foregroundStyle(.white.opacity(0.6))
                .lineLimit(1)
            } trailing: {
                EmptyView()
            }
            if let detail = confirmation.detail, !detail.isEmpty {
                HStack(spacing: 12) {
                    Text(detail)
                        .font(.system(size: 12, design: [.allowed, .denied].contains(confirmation.kind) ? .monospaced : .default))
                        .foregroundStyle(.white.opacity(0.86))
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if confirmation.kind != .denied { DoneMark() }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: NotchShape.contentRadius, style: .circular))
                .padding(.horizontal, sessionListSideInset)
            }
        }
    }

    func notificationCardIdentity(for session: AgentSession) -> String {
        switch session.phase {
        case .waitingForApproval:
            return "\(session.id)|approval|\(session.permissionRequest?.id.uuidString ?? "none")"
        case .waitingForAnswer:
            return "\(session.id)|question|\(session.questionPrompt?.id.uuidString ?? "none")"
        case .completed:
            return "\(session.id)|completed|\(session.updatedAt.timeIntervalSinceReferenceDate)"
        case .running:
            return "\(session.id)|running"
        }
    }

    @ViewBuilder
    private func sessionRowsContent(referenceDate: Date) -> some View {
        let sections = model.notchSessionSections
        let sessions = sections.flatMap(\.sessions)
        let shownIDs = sessions.map(\.id)
        let showsAgentName = Set(sessions.map(\.tool)).count > 1
        let lastNeedingUser = model.lastSessionNeedingUser
        ForEach(sections) { section in
            VStack(alignment: .leading, spacing: 0) {
                if model.notchSessionGroup != .none {
                    sessionSectionHeader(section)
                }

                ForEach(section.sessions) { session in
                    sessionRow(
                        session, referenceDate: referenceDate, isLast: session.id == shownIDs.last, showsAgentName: showsAgentName
                    )
                    .modifier(Arrival(order: 4 + (shownIDs.firstIndex(of: session.id) ?? 0), hasArrived: hasArrived))
                    if session.id == lastNeedingUser {
                        hairline.frame(height: Self.partingLineHeight)
                    }
                }
            }
        }
    }

    func sessionRow(_ session: AgentSession, referenceDate: Date, isLast: Bool, showsAgentName: Bool) -> some View {
        NotchSessionRow(
            model: model,
            session: session,
            referenceDate: referenceDate,
            stateIndicator: model.notchSessionStateIndicator,
            completedStaleThreshold: model.completedStaleThreshold.seconds,
            isActionable: session.phase.requiresAttention || session.id == actionableSessionID,
            sideInset: 8,
            cardInset: sessionListSideInset - 8,
            isLast: isLast,
            projectColor: model.asura.projectColor(for: model.projectGroupName(for: session)),
            showsAgentName: showsAgentName
        )
    }

    private func sessionPanelHeader(referenceDate: Date) -> some View {
        let mood = asuraMood
        let session = model.notchClosedSpotlight
        // A project belongs to work, not to a greeting or a break.
        let isWork = ![.hello, .idle, .nap, .music, .meeting, .tired].contains(mood)
        let summary = model.extras.focusSummary
        let held = model.extras.focus?.isBreak == false ? model.extras.missed.count : 0
        return stage(
            mood: summary == nil ? mood : .done,
            headline: summary.map { lang.t("focus.summary", $0.minutes) }
                ?? (held > 0 ? (held == 1 ? lang.t("focus.held.one") : lang.t("focus.held", held)) : nil)
                ?? (model.asura.showsStage
                ? lang.t("asura.mood.\(mood.rawValue)", session?.completionReplyRecipientName ?? "")
                : lang.t("island.sessionList.title")),
            project: summary == nil && held == 0 && isWork && model.asura.showsStage ? session.map { model.projectGroupName(for: $0) } : nil
        ) {
            if summary != nil {
                Text(lang.t("focus.summary.note")).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.6))
            } else {
                SessionCounts(counts: sessionCounts(referenceDate: referenceDate))
            }
        } trailing: {
            NotchStats(model: model)
        }
    }

    private func sessionCounts(referenceDate: Date) -> [(title: String, count: Int, tint: Color)] {
        let sessions = model.surfacedSessions
        let threshold = model.completedStaleThreshold.seconds
        let completed = sessions.filter { $0.phase == .completed }
        let idle = completed.filter { $0.isIdleInNotch(at: referenceDate, threshold: threshold) }.count
        return [
            (lang.t("island.sessionOverview.waiting"), sessions.filter(\.phase.requiresAttention).count, NotchDesignPalette.Status.waitingAggregate),
            (lang.t("island.sessionOverview.running"), sessions.filter { $0.phase == .running }.count, NotchDesignPalette.Status.running),
            (lang.t("island.sessionOverview.done"), completed.count - idle, NotchDesignPalette.Status.completed),
            (lang.t("island.sessionOverview.idle"), idle, NotchDesignPalette.Status.idle),
        ]
    }

    private func sessionSectionHeader(_ section: NotchSessionSection) -> some View {
        HStack(spacing: 6) {
            Text(sessionSectionTitle(for: section)).foregroundStyle(.white.opacity(0.55))
            Text("\(section.sessions.count)").foregroundStyle(.white.opacity(0.32)).monospacedDigit()
            Spacer(minLength: 0)
        }
        .font(.system(size: 11.5, weight: .medium))
        .padding(.horizontal, sessionListSideInset)
        .padding(.top, 8)
        .padding(.bottom, 2)
    }

    private func sessionSectionTitle(for section: NotchSessionSection) -> String {
        if section.title.hasPrefix("island.") {
            return lang.t(section.title)
        }
        return section.title
    }
}
