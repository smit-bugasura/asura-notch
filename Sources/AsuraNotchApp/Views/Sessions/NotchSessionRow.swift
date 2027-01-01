import AsuraNotchCore
import SwiftUI

extension AgentSession {
    /// Row height matching the `NotchSessionRow` layout, plus 2pt between rows.
    @MainActor
    func estimatedNotchRowHeight(at date: Date, in model: AppModel) -> CGFloat {
        let isShort = model.notchIdleSessions == .oneLine && isIdleInNotch(at: date, threshold: model.completedStaleThreshold.seconds)
        return (isShort ? SessionLine<EmptyView>.shortHeight : SessionLine<EmptyView>.height) + 2
    }
}

enum NotchSessionRowPresentation {
    case list
    case notification
}

/// One session in the list, or the body of the card that is about it.
struct NotchSessionRow: View {
    let model: AppModel
    let session: AgentSession
    let referenceDate: Date
    var stateIndicator: NotchSessionStateIndicator = .glyph
    var completedStaleThreshold: TimeInterval = AgentSession.staleCompletedDisplayThreshold
    var isActionable: Bool = false
    var presentation: NotchSessionRowPresentation = .list
    var sideInset: CGFloat = 16
    /// Space around the card in the list.
    var cardInset: CGFloat = 0
    /// The edge of the notch follows, and brings its own margin.
    var isLast = false
    var projectColor: Color?
    /// Only helps when there is more than one agent.
    let showsAgentName: Bool

    @State private var isHighlighted = false
    @State private var replyText: String = ""

    private var lang: LanguageManager { model.lang }
    private var isInteractive: Bool { model.notchStatus == .opened }
    private var canReply: Bool { MessageSender.canMessage(session) && model.asura.features.contains(.messages) }
    private var isReplyExpanded: Bool { presentation == .list && model.expandedReplySessionID == session.id }

    /// Whether the shortcuts answer this session's request, and whether they already work.
    private var hasShortcuts: Bool { model.shortcutTarget?.sessionID == session.id }
    private var isArmed: Bool { model.shortcuts.armed?.sessionID == session.id }

    var body: some View {
        let isIdle = session.isIdleInNotch(at: referenceDate, threshold: completedStaleThreshold)
        let tasks = model.extras.tasks(for: session, now: referenceDate)
        // The notification's own header already names the session.
        let showsLine = presentation == .list || !model.asura.showsStage
        // Lines up with the text beside the project's tile.
        let detailInset = presentation == .list ? sideInset + 44 : sideInset
        VStack(alignment: .leading, spacing: 0) {
            if showsLine { sessionLine(isIdle: isIdle).padding(.horizontal, sideInset) }

            Group {
                if isReplyExpanded, isExpandable { openedDetails }
                if showsActionBody {
                    actionableBody.padding(.bottom, presentation == .notification || isLast ? 0 : 12)
                }
                if !tasks.isEmpty, presentation == .list {
                    BackgroundTasksView(tasks: tasks, extras: model.extras, lang: lang)
                        .contentShape(Rectangle())
                        .onTapGesture {} // A near miss must not trigger the row's jump.
                        .padding(.bottom, 8)
                }
            }
            .padding(.leading, detailInset)
            .padding(.trailing, sideInset)
        }
        // What was typed about one plan must not go out with the next request.
        .onChange(of: session.permissionRequest?.id) { replyText = "" }
        .onChange(of: model.shortcuts.lastPress) { _, press in
            guard session.phase == .waitingForApproval, let press, press.requestID == session.permissionRequest?.id else { return }
            switch press.key {
            case .allow: approve(.allowOnce)
            case .deny: sendBack()
            case .option: break
            }
        }
        .background {
            if presentation == .list {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    // A waiting row holds its request's own box, and an open row its reply's. Neither needs a second one around it.
                    .fill(.white.opacity(isHighlighted && !session.phase.requiresAttention && !isReplyExpanded ? 0.08 : 0))
            }
        }
        .contentShape(Rectangle())
        .padding(.horizontal, cardInset)
        .padding(.bottom, presentation == .list ? 2 : 0)
        .animation(.easeInOut(duration: 0.15), value: isHighlighted)
        .onTapGesture(perform: handlePrimaryTap)
        .onHover { hovering in
            guard isInteractive, presentation == .list else { return }
            isHighlighted = hovering
        }
    }

    /// Allow and Deny fit into the row when the whole request can be read there.
    /// A longer one is shown in full below, because the user decides from it.
    private var inlineRequest: String? {
        guard presentation == .list, !isReplyExpanded, model.asura.panelWidth != .compact, session.phase == .waitingForApproval,
              let request = session.permissionRequest, !request.requiresTerminalApproval, request.plan == nil, request.change == nil,
              let command = session.currentCommandPreviewText?.trimmedForNotificationCard,
              !command.isEmpty, command.count <= 40, !command.contains(where: \.isNewline) else { return nil }
        return command
    }

    private func sessionLine(isIdle: Bool) -> some View {
        let prompt = session.spotlightHeadlinePromptText
        let helpers = model.extras.logs.helpers(of: session)
        let log = model.extras.logs.chats[session.id]
        let showsPlace = isReplyExpanded && model.asura.features.contains(.branch)
        let permission: String? = switch session.claudeMetadata?.permissionMode {
        case .acceptEdits, .plan, .auto, .bypassPermissions, .dontAsk:
            lang.t("permissionMode.\(session.claudeMetadata?.permissionMode?.rawValue ?? "")")
        case .default, nil: nil
        }
        var place = session.spotlightWorkspaceName
        if let branch = session.spotlightWorktreeBranch, !(showsPlace && log?.branch != nil) { place += " (\(branch))" }
        if session.isRemote { place += " · SSH" }
        if showsAgentName { place += " · \(session.completionReplyRecipientName)" }
        let isShort = isIdle && model.notchIdleSessions == .oneLine
        // A request or an open reply is shown in full right below.
        let memory = model.asura.features.contains(.memory) ? log?.memory : nil
        let isShortenedSoon = (memory ?? 0) >= SessionLogs.shortenedSoon && !isIdle
        let message = model.extras.messages.messages[session.id]
        let hasFailed = session.phase == .completed && session.lastTurnFailed && !isIdle
        let goals = session.phase == .running ? model.extras.logs.goals(of: session) : []
        let request = inlineRequest
        let lead: (text: String, color: Color)? = if session.phase == .waitingForApproval {
            (lang.t("row.needsYes"), NotchDesignPalette.Status.waitingForApproval)
        } else if session.phase == .waitingForAnswer {
            (lang.t("row.answer"), NotchDesignPalette.Status.waitingForAnswer)
        } else if hasFailed {
            (lang.t("row.stopped"), NotchDesignPalette.Status.failed)
        } else if !goals.isEmpty {
            (lang.t("goals.progress", goals.count { $0.status == .done }, goals.count), .white.opacity(0.62))
        } else {
            nil
        }
        let sendsAt = message?.error == nil ? message?.sendsAt : nil
        let detail: String? = if let request {
            request
        } else if showsActionBody {
            nil
        } else if let sendsAt, !isReplyExpanded {
            lang.t("message.waits", FuseView.time(sendsAt))
        } else if isShortenedSoon {
            lang.t("memory.soon")
        } else if !helpers.isEmpty {
            helpers.contains(where: \.isDone)
                ? lang.t("crew.working", helpers.count { !$0.isDone }, helpers.count)
                : lang.t(helpers.count == 1 ? "crew.one" : "crew.all", helpers.count)
        } else if isReplyExpanded {
            nil
        } else {
            session.phase == .completed ? session.lastAssistantMessageText : session.activityText(in: lang)
        }
        let clash = model.extras.sameFileEdits.clashes[session.id]
        let other = clash.flatMap { clash in model.surfacedSessions.first { $0.id == clash.otherSessionID } }
        return SessionLine(
            title: prompt ?? place,
            project: prompt == nil ? session.completionReplyRecipientName : place,
            // One plain line, without Markdown marks.
            detail: request ?? detail?.replacing(#/[`*#]+/#, with: "").split(whereSeparator: \.isWhitespace).joined(separator: " "),
            detailColor: isShortenedSoon || sendsAt != nil ? NotchDesignPalette.Status.waitingAggregate : nil,
            lead: isShort ? nil : lead,
            hasFailed: hasFailed,
            warning: isReplyExpanded ? nil : message?.error ?? clash.map {
                let file = URL(filePath: $0.path).lastPathComponent
                guard let name = other?.spotlightHeadlinePromptText else { return lang.t("sameFile.warning.unnamed", file) }
                return lang.t("sameFile.warning", file, name)
            },
            place: showsPlace ? .init(branch: log?.branch, pullRequest: log?.pullRequest, permission: permission) : nil,
            memory: memory,
            memoryHelp: memory.map { lang.t("memory.help", Int(($0 * 100).rounded())) },
            projectColor: projectColor,
            projectPicture: model.extras.projectPicture(
                for: model.projectGroupName(for: session), in: session.jumpTarget?.workingDirectory
            ),
            phase: session.phase,
            isIdle: isIdle,
            isShort: isShort,
            indicator: stateIndicator,
            isAnimated: isInteractive
        ) {
            HStack(spacing: 10) {
                if request != nil {
                    Button(session.permissionRequest?.secondaryActionTitle ?? lang.t("row.deny")) { approve(.deny) }
                        .buttonStyle(NotchActionButtonStyle(kind: .secondary, height: 28))
                        .help(hasShortcuts ? "⌘N" : "")
                    Button(session.permissionRequest?.primaryActionTitle ?? lang.t("row.allow")) { approve(.allowOnce) }
                        .buttonStyle(NotchActionButtonStyle(kind: .primary, height: 28))
                        .help(hasShortcuts ? "⌘Y" : "")
                } else if hasFailed, !isReplyExpanded {
                    Button(lang.t("row.open")) { model.jumpToSession(session) }.buttonStyle(NotchActionButtonStyle(kind: .secondary, height: 28))
                } else if isHighlighted, let terminal = session.spotlightTerminalBadge {
                    TerminalBadge(name: terminal)
                        .foregroundStyle(.white.opacity(0.7))
                } else {
                    let working = helpers.count { !$0.isDone }
                    if working > 0, !isReplyExpanded, !isShort { CrewFaces(count: working) }
                    if let log, log.addedLines + log.removedLines > 0, !isShort, model.asura.features.contains(.changes) {
                        HStack(spacing: 6) {
                            if log.addedLines > 0 { Text("+\(log.addedLines)").foregroundStyle(NotchDesignPalette.Status.completed) }
                            if log.removedLines > 0 { Text("−\(log.removedLines)").foregroundStyle(NotchDesignPalette.Status.failed) }
                        }
                        .monospacedDigit()
                        .opacity(isIdle ? 0.5 : 0.9)
                        .accessibilityElement()
                        .accessibilityLabel(lang.t("row.changed", log.addedLines, log.removedLines))
                        .help(lang.t("row.changed", log.addedLines, log.removedLines))
                    }
                    // How long it has been at work, or else when it last did something.
                    let start = session.phase == .running ? model.extras.runStarts[session.id] : nil
                    Text(AgentSession.shortAge(of: start ?? session.updatedAt, at: referenceDate, in: lang))
                        .foregroundStyle(start == nil ? .white.opacity(0.4) : NotchDesignPalette.Status.running)
                        .monospacedDigit()
                }
                if isExpandable { replyToggle(isQuiet: isShort) }
                if session.isRemote, presentation == .list {
                    Button { model.dismissSession(session.id) } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(.white)
                    }
                    .buttonStyle(QuietButtonStyle(rest: 0.4))
                }
            }
            .font(.system(size: 12))
        }
    }

    private var trail: ClaudeLog? {
        guard model.asura.features.contains(.trail), let log = model.extras.logs.chats[session.id],
              !log.steps.isEmpty || log.promptPicture != nil else { return nil }
        return log
    }

    private var isExpandable: Bool {
        presentation == .list && (canReply || inlineRequest != nil || model.extras.messages.messages[session.id] != nil
            || !model.extras.logs.goals(of: session).isEmpty || fullReplyText != nil || trail != nil || !model.extras.logs.helpers(of: session).isEmpty)
    }

    /// Claude's list, the way so far, who helps, the last reply, and room to answer it.
    private var openedDetails: some View {
        let helpers = model.extras.logs.helpers(of: session)
        let goals = model.extras.logs.goals(of: session)
        return VStack(alignment: .leading, spacing: 16) {
            if !goals.isEmpty { GoalsView(goals: goals) }
            if let trail { TrailView(log: trail, session: session, model: model, now: referenceDate) }
            if !helpers.isEmpty { CrewView(helpers: helpers, model: model, now: referenceDate) }
            if let fullReplyText { fullReply(fullReplyText) }
            if canReply, !showsActionBody {
                MessageBox(session: session, model: model)
                    .contentShape(Rectangle())
                    .onTapGesture {} // A near miss must not trigger the row's jump.
            }
        }
        .padding(.top, 4)
        .padding(.bottom, isLast ? 0 : 14)
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear { model.expandedReplyHeight = geo.size.height }
                    .onChange(of: geo.size.height) { _, height in model.expandedReplyHeight = height }
            }
        )
    }

    private func fullReply(_ text: String) -> some View {
        AutoHeightScrollView(maxHeight: trail == nil ? 320 : 240) {
            VStack(alignment: .leading, spacing: 8) {
                // The trail starts with it.
                if trail == nil, let prompt = session.latestUserPromptText, prompt != session.spotlightHeadlinePromptText {
                    Text(prompt)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(3)
                }
                CardMarkdown(text: text)
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(.vertical, 4)
        }
        .contentShape(Rectangle())
        .onTapGesture {} // Reading the reply must not trigger the row's jump.
    }

    @ViewBuilder
    private var actionableBody: some View {
        switch session.phase {
        case .waitingForApproval:
            approvalActionBody
        case .waitingForAnswer:
            questionActionBody
        case .completed:
            completionActionBody
        case .running:
            EmptyView()
        }
    }

    /// Full last reply for the list's arrow. Nil when there is no reply, or
    /// when the row already shows it as a completion card.
    private var fullReplyText: String? {
        guard presentation == .list,
              !(session.phase == .completed && showsActionBody),
              let text = session.lastAssistantMessageText?.trimmedForNotificationCard,
              !text.isEmpty else {
            return nil
        }
        return text
    }

    private var showsActionBody: Bool {
        (session.phase.requiresAttention && inlineRequest == nil) || (session.phase == .completed && isActionable && completionHasExpandedBody)
    }

    private var completionHasExpandedBody: Bool {
        !completionMessageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || canReply
    }

    // MARK: - Approval action area

    private func approve(_ action: ApprovalAction) {
        model.approvePermission(for: session.id, action: action)
    }

    /// Turns a request down, along with anything the user typed about a plan.
    private func sendBack() {
        let text = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        replyText = ""
        approve(text.isEmpty ? .deny : .feedback(text))
    }

    private func planActionBody(_ plan: String) -> some View {
        let hasFeedback = !replyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 12) {
            AutoHeightScrollView(maxHeight: 340) {
                CardMarkdown(text: plan)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.vertical, 2)
            }

            ReplyTextField(placeholder: lang.t("plan.feedback"), text: $replyText) {
                if hasFeedback { sendBack() }
            }
            .frame(height: 22)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(.white.opacity(0.08), in: Capsule())

            HStack(spacing: 8) {
                Button { sendBack() } label: {
                    KeyedLabel(title: lang.t(hasFeedback ? "plan.send" : "plan.keepPlanning"), key: hasShortcuts ? "⌘N" : nil, isArmed: isArmed)
                }
                .buttonStyle(NotchActionButtonStyle(kind: hasFeedback ? .primary : .secondary, expands: true))
                Button(lang.t("plan.approveEdits")) {
                    approve(.allowWithUpdates([.setMode(destination: .session, mode: .acceptEdits)]))
                }
                .buttonStyle(NotchActionButtonStyle(kind: .secondary, expands: true))
                .help(lang.t("plan.approveEdits.help"))
                Button { approve(.allowOnce) } label: {
                    KeyedLabel(title: lang.t("plan.approve"), key: hasShortcuts ? "⌘Y" : nil, isArmed: isArmed)
                }
                .buttonStyle(NotchActionButtonStyle(kind: hasFeedback ? .secondary : .primary, expands: true))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {} // Reading the plan must not trigger the row's jump.
    }

    @ViewBuilder
    private var approvalActionBody: some View {
        if let plan = session.permissionRequest?.plan, model.asura.features.contains(.plans) {
            planActionBody(plan)
        } else {
            toolApprovalBody
        }
    }

    private var toolApprovalBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let change = session.permissionRequest?.change, model.asura.features.contains(.diff) {
                FileChangeView(change: change, lang: lang)
                    .contentShape(Rectangle())
                    .onTapGesture {} // Reading the change must not trigger the row's jump.
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(session.permissionRequest?.toolName ?? lang.t("approval.toolPermissionRequested"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.92))
                            .layoutPriority(1)
                        if let path = session.permissionRequest?.affectedPath.trimmedForNotificationCard, !path.isEmpty {
                            Text((path as NSString).abbreviatingWithTildeInPath)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.white.opacity(0.42))
                                .lineLimit(1)
                                .truncationMode(.head)
                                .help(path)
                        }
                    }
                    Text(commandPreviewText)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.86))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            HStack(spacing: 8) {
                Button { approve(.deny) } label: {
                    KeyedLabel(
                        title: session.permissionRequest?.secondaryActionTitle ?? lang.t("approval.deny"),
                        key: hasShortcuts ? "⌘N" : nil, isArmed: isArmed
                    )
                }
                    .buttonStyle(NotchActionButtonStyle(kind: .secondary, expands: true))
                if let toolName = session.permissionRequest?.toolName {
                    Button(lang.t("approval.alwaysAllow", toolName)) {
                        let rule = ClaudePermissionRuleValue(toolName: toolName)
                        let update = ClaudePermissionUpdate.addRules(
                            destination: .session,
                            rules: [rule],
                            behavior: .allow
                        )
                        approve(.allowWithUpdates([update]))
                    }
                    .buttonStyle(NotchActionButtonStyle(kind: .secondary, expands: true))
                }
                Button { approve(.allowOnce) } label: {
                    KeyedLabel(
                        title: session.permissionRequest?.primaryActionTitle ?? lang.t("approval.allowOnce"),
                        key: hasShortcuts ? "⌘Y" : nil, isArmed: isArmed
                    )
                }
                    .buttonStyle(NotchActionButtonStyle(kind: .primary, expands: true))
            }
        }
    }

    // MARK: - Question action area

    @ViewBuilder
    private var questionActionBody: some View {
        if session.tool == .antigravity {
            readOnlyQuestionActionBody
        } else {
            StructuredQuestionPromptView(
                prompt: session.questionPrompt,
                lang: lang,
                press: model.shortcuts.lastPress,
                showsKeys: hasShortcuts,
                isArmed: isArmed,
                onAnswer: { model.answerQuestion(for: session.id, answer: $0) }
            )
        }
    }

    private var readOnlyQuestionActionBody: some View {
        let title = session.questionPrompt?.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let heading = (title?.isEmpty == false ? title : nil) ?? session.summary
        let extraQuestions = (session.questionPrompt?.questions ?? [])
            .map { $0.question.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != heading }
        let targetApp = session.jumpTarget?.terminalApp ?? AntigravityRuntime.desktopAppName

        return VStack(alignment: .leading, spacing: 8) {
            Text(heading)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(NotchDesignPalette.Status.waitingForAnswer)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(extraQuestions, id: \.self) { question in
                Text(question)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(V6Palette.paper.opacity(0.78))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button(lang.t("question.openInApp", targetApp)) {
                model.jumpToSession(session)
            }
            .buttonStyle(NotchActionButtonStyle(kind: .primary, expands: true))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Completion action area

    private var completionActionBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !completionMessageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                AutoHeightScrollView(maxHeight: 160) {
                    CardMarkdown(text: completionMessageText)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            } else {
                completionEmptyState
            }

            if canReply { MessageBox(session: session, model: model) }
        }
    }

    private var completionEmptyState: some View {
        Text(lang.t("completion.done"))
            .font(.system(size: 13.5))
            .foregroundStyle(.white.opacity(0.6))
    }

    // MARK: - Actionable helpers

    private var completionMessageText: String {
        if let text = session.completionAssistantMessageText?.trimmedForNotificationCard, !text.isEmpty {
            return text
        }
        let summary = session.summary.trimmedForNotificationCard
        return summary == SessionPhase.completed.displayName ? "" : summary
    }

    private var commandPreviewText: String {
        let preview = session.currentCommandPreviewText?.trimmedForNotificationCard
        if let preview, !preview.isEmpty {
            return "$ \(preview)"
        }
        return session.permissionRequest?.summary.trimmedForNotificationCard ?? session.summary.trimmedForNotificationCard
    }

    private func handlePrimaryTap() {
        guard isInteractive else { return }
        model.jumpToSession(session)
    }

    /// Quiet, the arrow only shows under the pointer; VoiceOver always finds it.
    private func replyToggle(isQuiet: Bool) -> some View {
        Button {
            guard isInteractive else { return }
            withAnimation(.easeInOut(duration: 0.2)) { model.expandedReplySessionID = isReplyExpanded ? nil : session.id }
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(isReplyExpanded || isHighlighted ? 0.8 : isQuiet ? 0 : 0.34))
                .rotationEffect(.degrees(isReplyExpanded ? 180 : 0))
                .frame(width: 24, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isReplyExpanded ? "Collapse session detail" : "Expand session detail")
    }
}

extension String {
    var trimmedForNotificationCard: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
