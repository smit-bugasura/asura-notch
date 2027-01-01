import SwiftUI
@preconcurrency import MarkdownUI
import AsuraNotchCore

private struct NotificationContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct ContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Auto-height container: renders content directly (auto-sizing).
/// When content exceeds maxHeight, it scrolls and dissolves at the bottom.
struct AutoHeightScrollView<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder let content: () -> Content
    @State private var contentHeight: CGFloat = 0

    private var isScrollable: Bool { contentHeight > maxHeight }

    var body: some View {
        // Always use ScrollView so the content gets unconstrained vertical
        // space for measurement.  Without this, a tight parent window can
        // cap the GeometryReader measurement, making long content appear
        // truncated instead of scrollable.
        let fade: CGFloat = isScrollable ? 24 : 0
        ScrollView(.vertical) {
            content()
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(key: ContentHeightKey.self, value: geo.size.height)
                    }
                )
                .onPreferenceChange(ContentHeightKey.self) { height in
                    if height > 0 { contentHeight = height }
                }
                .padding(.bottom, fade)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(isScrollable ? .automatic : .hidden)
        // Right on the first layout pass, so the notch can be sized before it opens.
        .frame(maxHeight: maxHeight)
        .fixedSize(horizontal: false, vertical: true)
        .mask {
            VStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: fade)
            }
        }
    }
}

// MARK: - Row Height Estimation

extension AgentSession {
    /// Row height matching the `NotchSessionRow` layout, plus 2pt between rows.
    @MainActor
    func estimatedNotchRowHeight(at date: Date, in model: AppModel) -> CGFloat {
        let isShort = model.notchIdleSessions == .oneLine && isIdleInNotch(at: date, threshold: model.completedStaleThreshold.seconds)
        return (isShort ? SessionLine<EmptyView>.shortHeight : SessionLine<EmptyView>.height) + 2
    }
}

// MARK: - Animations

private let openAnimation = Animation.spring(response: 0.42, dampingFraction: 0.8, blendDuration: 0)
private let closeAnimation = Animation.smooth(duration: 0.3)
private let popAnimation = Animation.spring(response: 0.3, dampingFraction: 0.5)
private let openedSurfaceUnmountDelay: TimeInterval = 0.36

/// When the notch opens, its parts flow in from above, one just after the other.
/// They leave together, and fast, so closing never feels slow.
private struct Arrival: ViewModifier {
    let order: Int
    let hasArrived: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .modifier(Flow(progress: hasArrived ? 1 : 0, distance: reduceMotion ? 0 : 18))
            .animation(
                hasArrived
                    ? .spring(response: 0.42, dampingFraction: 0.82).delay(0.05 + 0.03 * Double(min(order, 9)))
                    : .easeIn(duration: 0.12),
                value: hasArrived
            )
    }

    /// One value moves both, so the place and the fade can never drift apart.
    private struct Flow: ViewModifier, Animatable {
        var progress: CGFloat
        let distance: CGFloat

        nonisolated var animatableData: CGFloat {
            get { progress }
            set { progress = newValue }
        }

        func body(content: Content) -> some View {
            content.opacity(progress).offset(y: (progress - 1) * distance)
        }
    }
}

// MARK: - Main island view

struct NotchPanelView: View {
    private static let headerControlButtonSize: CGFloat = 22
    private static let headerControlSpacing: CGFloat = 8
    private static let headerHorizontalPadding: CGFloat = 18
    private static let headerTopPadding: CGFloat = 2
    private static let notchHeaderHorizontalPadding: CGFloat = 30
    private static let notchLaneSafetyInset: CGFloat = 12
    private static let minimumRightUsageLaneWidth: CGFloat = 58

    var model: AppModel
    private var lang: LanguageManager { model.lang }

    /// Room for the full Asura above the sessions or the notification card.
    static let asuraStageHeight: CGFloat = 96
    static let sessionHeaderHeight: CGFloat = 56
    /// The line below the sessions that need the user.
    static let partingLineHeight: CGFloat = 13

    /// Set to lay out only this part, so its height is known before it is shown.
    private var measured: MeasuredPart?

    private enum MeasuredPart {
        case card
        case row(AgentSession)
    }

    init(model: AppModel) {
        self.model = model
    }

    /// The height of the notification card.
    static func cardHeight(model: AppModel, width: CGFloat) -> CGFloat {
        height(of: .card, model: model, width: width)
    }

    /// The height of a session's row in the list, with its request open.
    static func rowHeight(for session: AgentSession, model: AppModel, width: CGFloat) -> CGFloat {
        height(of: .row(session), model: model, width: width)
    }

    private static func height(of part: MeasuredPart, model: AppModel, width: CGFloat) -> CGFloat {
        var view = NotchPanelView(model: model)
        view.measured = part
        // Off screen the scale is 1, and text rounds to other heights than on a Retina display.
        let scale = view.targetOverlayScreen?.backingScaleFactor ?? 2
        let host = NSHostingView(
            rootView: view.frame(width: width).fixedSize(horizontal: false, vertical: true).environment(\.displayScale, scale)
        )
        // Markdown lists settle on their second pass.
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }

    @State private var asuraSaysHello = true
    @State private var asuraClock = Date.now
    @State private var isHovering = false
    @State private var showingQuitConfirmation = false
    @State private var keepsOpenedSurfaceMounted = false
    @State private var hasArrived = false
    @State private var isDropTargeted = false
    @State private var openedSurfaceMountGeneration: UInt64 = 0

    private var isOpened: Bool {
        model.notchStatus == .opened
    }

    private var usesOpenedVisualState: Bool {
        isOpened
    }

    private var shouldRenderOpenedSurface: Bool {
        usesOpenedVisualState || keepsOpenedSurfaceMounted
    }

    private var isPopping: Bool {
        model.notchStatus == .popping
    }

    /// Single animation selection based on the current notch status.
    private var notchTransitionAnimation: Animation {
        switch model.notchStatus {
        case .opened:  return openAnimation
        case .closed:  return closeAnimation
        case .popping: return popAnimation
        }
    }

    private var targetOverlayScreen: NSScreen? {
        if let targetScreenID = model.overlayPlacementDiagnostics?.targetScreenID,
           let screen = NSScreen.screens.first(where: { OverlayDisplayResolver.screenID(for: $0) == targetScreenID }) {
            return screen
        }

        return NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main
    }

    private var usesNotchAwareOpenedHeader: Bool {
        model.overlayPlacementDiagnostics?.mode == .notch
            || targetOverlayScreen?.safeAreaInsets.top ?? 0 > 0
    }

    /// True when the closed island sits on an external (non-notched) display.
    /// The central black rectangle is otherwise aligned with the physical
    /// notch, so center content is only useful here.
    private var isExternalDisplayPlacement: Bool {
        if let mode = model.overlayPlacementDiagnostics?.mode {
            return mode == .topBar
        }
        // Fallback when diagnostics haven't been populated yet.
        return (targetOverlayScreen?.safeAreaInsets.top ?? 0) == 0
    }

    private var openedHeaderButtonsWidth: CGFloat {
        let count: CGFloat = LidSleep.hasLid ? 4 : 3
        return Self.headerControlButtonSize * count + Self.headerControlSpacing * (count - 1)
    }

    private var openedHeaderHorizontalPadding: CGFloat {
        usesNotchAwareOpenedHeader ? Self.notchHeaderHorizontalPadding : Self.headerHorizontalPadding
    }

    var body: some View {
        switch measured {
        case .card: openedContent
        case .row(let session): sessionRow(session, referenceDate: .now)
        case nil: panel
        }
    }

    private var panel: some View {
        GeometryReader { geometry in
            ZStack(alignment: .top) {
                Color.clear

                notchContent(availableSize: geometry.size)
                    .frame(maxWidth: .infinity, alignment: .top)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .alert(model.lang.t("island.quit.confirmTitle"), isPresented: $showingQuitConfirmation) {
            Button(model.lang.t("island.quit.confirmAction"), role: .destructive) {
                model.quitApplication()
            }
            Button(model.lang.t("settings.general.cancel"), role: .cancel) {}
        } message: {
            Text(model.lang.t("island.quit.confirmMessage"))
        }
        .onAppear {
            syncOpenedSurfaceMount(with: model.notchStatus, immediate: true)
        }
        .onChange(of: model.notchStatus) { _, status in
            syncOpenedSurfaceMount(with: status)
            if status == .opened { model.extras.panelOpened() }
        }
        .task {
            guard (try? await Task.sleep(for: .seconds(6))) != nil else { return }
            asuraSaysHello = false
        }
        .task(id: model.shortcutTarget) {
            model.shortcuts.disarm()
            guard let target = model.shortcutTarget,
                  (try? await Task.sleep(for: NotchShortcuts.armingDelay)) != nil else { return }
            model.shortcuts.arm(target)
        }
        .task(id: visibleAlert?.id) {
            // Counts only while the banner can be seen.
            guard let alert = visibleAlert, (try? await Task.sleep(for: UsageAlertBanner.duration)) != nil else { return }
            model.extras.alerts.removeAll { $0.id == alert.id }
        }
        .task(id: model.extras.quickNotice?.id) {
            guard model.extras.quickNotice != nil, (try? await Task.sleep(for: QuickNotice.duration)) != nil else { return }
            model.extras.quickNotice = nil
        }
        .task(id: model.surfacedSessions.map(\.updatedAt).max()) {
            model.extras.refreshProjectPictures()
            // Nothing in the model changes when a celebration runs out, so look again then.
            guard (try? await Task.sleep(for: .seconds(AsuraMood.finishedDuration + 1))) != nil else { return }
            asuraClock = .now
        }
    }

    private var visibleAlert: UsageAlert? {
        model.notchStatus == .closed && !model.extras.film.isOn ? model.extras.alerts.first : nil
    }

    /// Limit alerts say more, so they go first.
    private var visibleNotice: QuickNotice? {
        model.notchStatus == .closed && !model.extras.film.isOn && visibleAlert == nil ? model.extras.quickNotice : nil
    }

    private var isHiddenForFilm: Bool { model.extras.film.isOn && !usesOpenedVisualState }

    private var asuraMood: AsuraMood {
        let mood = AsuraMood(sessions: model.surfacedSessions, at: max(asuraClock, .now))
        return asuraSaysHello && mood != .ask ? .hello : model.extras.reaction(to: mood)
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

    @ViewBuilder
    private func notchContent(availableSize: CGSize) -> some View {
        // Window is always at opened size — use opened insets unconditionally.
        let panelShadowHorizontalInset = NotchChromeMetrics.openedShadowHorizontalInset
        let panelShadowBottomInset = NotchChromeMetrics.openedShadowBottomInset
        let layoutWidth = max(0, availableSize.width - (panelShadowHorizontalInset * 2))
        let layoutHeight = max(0, availableSize.height - panelShadowBottomInset)

        let outerHorizontalPadding: CGFloat = 0
        let outerBottomPadding: CGFloat = 0
        let openedWidth = max(0, layoutWidth - outerHorizontalPadding)
        let openedHeight = max(closedNotchHeight, layoutHeight - outerBottomPadding)
        let resolvedClosedPill = closedPill

        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                transitioningSurface(
                    openedWidth: openedWidth,
                    openedHeight: openedHeight,
                    closedPill: resolvedClosedPill
                )
                .opacity(isHiddenForFilm ? 0 : 1)

                // The cut-out is always there, so it grows and shrinks with the surface
                // and nothing ever shows outside of it.
                ZStack(alignment: .top) {
                    if shouldRenderOpenedSurface {
                        openedSurfaceContent(width: openedWidth, height: openedHeight)
                            .onAppear { hasArrived = isOpened }
                            .transition(.identity)
                    }
                }
                .frame(
                    width: usesOpenedVisualState ? openedWidth : resolvedClosedPill.resolvedWidth,
                    height: usesOpenedVisualState ? openedHeight : closedNotchHeight,
                    alignment: .top
                )
                .clipShape(transitionSurfaceShape)
                .allowsHitTesting(usesOpenedVisualState)

                if let alert = visibleAlert {
                    UsageAlertBanner(alert: alert, model: model, notchHeight: closedNotchHeight)
                        .id(alert.id)
                        .transition(.scale(scale: 0.6, anchor: .top).combined(with: .opacity))
                        .allowsHitTesting(false)
                }

                // The face and the sign make room at once, and return when the notch has nearly closed.
                v6ClosedSurface(resolvedClosedPill)
                    .animation(usesOpenedVisualState ? .easeOut(duration: 0.1) : .easeOut(duration: 0.18).delay(0.14)) {
                        $0.opacity(usesOpenedVisualState || isHiddenForFilm ? 0 : 1)
                    }
                    .allowsHitTesting(!usesOpenedVisualState)

                if model.extras.film.isOn {
                    FilmTimeView(model: model, cameraHeight: targetOverlayScreen?.safeAreaInsets.top ?? 0)
                }

                if let notice = visibleNotice {
                    QuickNoticePill(
                        notice: notice, height: closedNotchHeight,
                        cameraWidth: resolvedClosedPill.physicalNotchWidth, background: model.notchBackgroundStyle.color
                    )
                    .id(notice.id)
                    .transition(.scale(scale: 0.7, anchor: .top).combined(with: .opacity))
                    .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .scaleEffect(usesOpenedVisualState ? 1 : (isHovering ? NotchChromeMetrics.closedHoverScale : 1), anchor: .top)
        .padding(.horizontal, panelShadowHorizontalInset)
        .padding(.bottom, panelShadowBottomInset)
        .animation(notchTransitionAnimation, value: model.notchStatus)
        .animation(openAnimation, value: visibleAlert?.id)
        .animation(openAnimation, value: visibleNotice?.id)
        .animation(.easeOut(duration: 0.25), value: model.extras.film.isOn)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.spring(response: 0.38, dampingFraction: 0.8)) {
                isHovering = hovering
            }
        }
        .onTapGesture {
            if model.notchStatus != .opened {
                model.notchOpen(reason: .click)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard model.asura.features.contains(.shelf), urls.contains(where: \.isFileURL) else { return false }
            model.extras.shelf.add(urls)
            return true
        } isTargeted: { isDropTargeted = $0 }
        .onChange(of: FileShelfRow.height(for: model) + ClipboardRow.height(for: model) + FuseView.height(for: model)) { model.refreshOverlayPlacement() }
        .onChange(of: model.extras.logs.showsTreasure) { model.refreshOverlayPlacement() }
    }

    private func syncOpenedSurfaceMount(with status: NotchStatus, immediate: Bool = false) {
        openedSurfaceMountGeneration &+= 1
        let generation = openedSurfaceMountGeneration

        switch status {
        case .opened:
            // Freshly opened, the parts arrive once they are on screen.
            if keepsOpenedSurfaceMounted { hasArrived = true }
            keepsOpenedSurfaceMounted = true
        case .closed, .popping:
            hasArrived = false
            guard !immediate else {
                keepsOpenedSurfaceMounted = false
                return
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + openedSurfaceUnmountDelay) {
                guard openedSurfaceMountGeneration == generation,
                      model.notchStatus != .opened else {
                    return
                }
                keepsOpenedSurfaceMounted = false
            }
        }
    }

    // MARK: - v6 closed surface

    /// Closed island per v6 spec. Renders the flat-top pill with the
    /// UnifiedBars glyph, respecting the user's right-slot / center-label
    /// preferences. AppModel is @Observable so any change to sessions /
    /// preferences re-renders this automatically; UnifiedBars runs its own
    /// TimelineView internally for bar animation.
    private var closedPill: V6ClosedPill {
        let layout: V6ClosedLayout = isExternalDisplayPlacement ? .external : .macbook
        let physicalNotchWidth: CGFloat = targetOverlayScreen?.notchSize.width ?? 180
        return V6ClosedPill(
            mode: model.notchClosedMode,
            label: layout == .external ? model.notchClosedLabel() : nil,
            rightSlot: model.notchClosedRightSlotContent(),
            layout: layout,
            height: closedNotchHeight,
            physicalNotchWidth: layout == .macbook ? physicalNotchWidth : 0,
            minWidth: 70,
            background: model.notchBackgroundStyle.color,
            asuraMood: model.asura.isEnabled ? asuraMood : nil,
            asuraAnimated: model.asura.isAnimated,
            focus: model.extras.focus,
            staysAwake: model.lid.status == .holding
        )
    }

    @ViewBuilder
    private func v6ClosedSurface(_ pill: V6ClosedPill) -> some View {
        pill
        .scaleEffect(isPopping ? 1.04 : 1, anchor: .top)
        .animation(popAnimation, value: isPopping)
    }

    // MARK: - Opened surface

    @ViewBuilder
    private func transitioningSurface(
        openedWidth: CGFloat,
        openedHeight: CGFloat,
        closedPill: V6ClosedPill
    ) -> some View {
        let shape = transitionSurfaceShape
        ZStack {
            // Lifts the open notch off the windows below. Only around it, so Glass stays clear.
            shape.fill(.black)
                .shadow(color: .black.opacity(0.42), radius: 16, y: 8)
                .mask { Surroundings(shape: shape).fill(style: FillStyle(eoFill: true)) }
                .opacity(usesOpenedVisualState ? 1 : 0)

            if model.notchBackgroundStyle == .glass {
                SmokedGlass()
                    .overlay {
                        // Black where the camera housing is, then a shade that keeps small text readable.
                        LinearGradient(
                            stops: [
                                .init(color: .black, location: 0),
                                .init(color: .black, location: closedNotchHeight / max(openedHeight, 1)),
                                .init(color: .black.opacity(0.48), location: min(1, (closedNotchHeight + 90) / max(openedHeight, 1))),
                            ],
                            startPoint: .top, endPoint: .bottom
                        )
                    }
                    .clipShape(shape)
                    .overlay {
                        shape.stroke(
                            LinearGradient(colors: [.clear, .white.opacity(0.1), .white.opacity(0.28)], startPoint: .top, endPoint: .bottom),
                            lineWidth: 1
                        )
                    }
                    .opacity(usesOpenedVisualState ? 1 : 0)
                shape.fill(.black).opacity(usesOpenedVisualState ? 0 : 1)
            } else {
                shape.fill(model.notchBackgroundStyle.color)
            }
        }
            .overlay(alignment: .bottom) {
                if let glow = cardGlow {
                    EdgeGlow(color: glow.color, fades: glow.fades)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .clipShape(shape)
                        .id(glow.id)
                        .transition(.opacity)
                }
            }
            .overlay {
                shape.stroke(
                    Color.white.opacity(usesOpenedVisualState ? model.notchBackgroundStyle.openedEdgeStrokeOpacity : 0),
                    lineWidth: 1
                )
            }
            .frame(
                width: usesOpenedVisualState ? openedWidth : closedPill.resolvedWidth,
                height: usesOpenedVisualState ? openedHeight : closedNotchHeight
            )
            .animation(
                .timingCurve(0.4, 0, 0.2, 1, duration: 0.45),
                value: closedPill.resolvedWidth
            )
    }

    /// Amber while a card asks something, green when its session is done.
    private var cardGlow: (id: String, color: Color, fades: Bool)? {
        guard usesOpenedVisualState, isNotificationMode, model.asura.features.contains(.glow),
              let session = model.activeNotchCardSession else { return nil }
        if let confirmation = model.extras.confirmation {
            return confirmation.kind == .denied ? nil : (confirmation.id.uuidString, NotchDesignPalette.Status.completed, true)
        }
        let id = notificationCardIdentity(for: session)
        if session.phase.requiresAttention { return (id, NotchDesignPalette.Status.waitingAggregate, false) }
        guard session.phase == .completed else { return nil }
        return (id, session.lastTurnFailed ? NotchDesignPalette.Status.failed : NotchDesignPalette.Status.completed, true)
    }

    private var transitionSurfaceShape: OpenedNotchSurfaceShape {
        OpenedNotchSurfaceShape(
            topProfile: usesNotchAwareOpenedHeader ? .notch : .topBar,
            topCornerRadius: usesOpenedVisualState ? NotchShape.openedTopRadius : 0,
            bottomCornerRadius: usesOpenedVisualState ? NotchShape.openedBottomRadius : closedNotchHeight / 2
        )
    }

    @ViewBuilder
    private func openedSurfaceContent(width openedWidth: CGFloat, height openedHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            openedHeaderContent
                .frame(height: closedNotchHeight)
                .modifier(Arrival(order: 2, hasArrived: hasArrived))

            // Not clipped here: Asura drops in from above, past the header.
            openedContent
                .frame(width: openedWidth)
                .frame(maxHeight: max(0, openedHeight - closedNotchHeight), alignment: .top)
        }
        .frame(width: openedWidth, height: openedHeight, alignment: .top)
    }

    // MARK: - Closed state

    private var closedNotchHeight: CGFloat {
        (targetOverlayScreen ?? NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }))?.notchClosedHeight ?? 24
    }

    @ViewBuilder
    private var openedHeaderContent: some View {
        if usesNotchAwareOpenedHeader {
            GeometryReader { geometry in
                let providers = openedUsageProviders
                let providerGroups = splitUsageProviders(providers)
                let metrics = openedHeaderMetrics(for: geometry.size.width)

                HStack(spacing: 0) {
                    usageLaneView(providerGroups.left, alignment: .leading)
                        .frame(width: metrics.leftUsageWidth, alignment: .leading)

                    Color.clear
                        .frame(width: metrics.centerGapWidth)

                    HStack(spacing: Self.headerControlSpacing) {
                        if metrics.rightUsageWidth > 0, !providerGroups.right.isEmpty {
                            usageLaneView(providerGroups.right, alignment: .trailing)
                                .frame(width: metrics.rightUsageWidth, alignment: .trailing)
                        }
                        openedHeaderButtons
                    }
                    .frame(width: metrics.rightLaneWidth, alignment: .trailing)
                }
                .padding(.horizontal, openedHeaderHorizontalPadding)
                .padding(.top, Self.headerTopPadding)
            }
        } else {
            HStack(spacing: 12) {
                openedUsageSummary
                    .frame(maxWidth: .infinity, alignment: .leading)

                openedHeaderButtons
            }
            .padding(.leading, openedHeaderHorizontalPadding)
            .padding(.trailing, openedHeaderHorizontalPadding)
            .padding(.top, Self.headerTopPadding)
        }
    }

    private var openedHeaderButtons: some View {
        HStack(spacing: Self.headerControlSpacing) {
            if LidSleep.hasLid {
                let lid = model.lid
                headerIconButton(
                    systemName: [.lowBattery, .hot, .failed].contains(lid.status)
                        ? "exclamationmark.triangle.fill" : (lid.isOn ? "cup.and.saucer.fill" : "cup.and.saucer"),
                    label: "\(model.lang.t("lid.title")): \(model.lang.t("lid.status.\(lid.status.rawValue)"))",
                    isOn: lid.isOn
                ) {
                    lid.isOn.toggle()
                }
            }

            headerIconButton(
                systemName: model.isSoundMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                label: model.lang.t("settings.sound.mute"),
                isOn: model.isSoundMuted
            ) {
                model.toggleSoundMuted()
            }

            headerIconButton(systemName: "gearshape.fill", label: model.lang.t("island.settings")) {
                model.showSettings()
            }

            headerIconButton(systemName: "power", label: model.lang.t("settings.about.quitApp")) {
                showingQuitConfirmation = true
            }
        }
    }

    private func headerIconButton(
        systemName: String,
        label: String,
        isOn: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isOn ? .orange : .white)
                .frame(width: Self.headerControlButtonSize, height: Self.headerControlButtonSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(QuietButtonStyle(rest: isOn ? 0.92 : 0.5))
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var openedContent: some View {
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
                NotchExtrasView(model: model, sideInset: sessionListSideInset)
                    .modifier(Arrival(order: 3, hasArrived: hasArrived))
                FileShelfRow(model: model, sideInset: sessionListSideInset, isTargeted: isDropTargeted)
                    .modifier(Arrival(order: 3, hasArrived: hasArrived))
                ClipboardRow(model: model, sideInset: sessionListSideInset)
                    .modifier(Arrival(order: 3, hasArrived: hasArrived))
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
    private var isNotificationMode: Bool {
        model.notchOpenReason == .notification && actionableSessionID != nil
    }

    private static let maxSessionListHeight: CGFloat = 560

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
                    NotchExtrasView(model: model, sideInset: sessionListSideInset)
                        .modifier(Arrival(order: 3, hasArrived: hasArrived))
                        .zIndex(-1) // The glow of the music stays behind everything else.
                    FileShelfRow(model: model, sideInset: sessionListSideInset, isTargeted: isDropTargeted)
                        .modifier(Arrival(order: 3, hasArrived: hasArrived))
                    ClipboardRow(model: model, sideInset: sessionListSideInset)
                        .modifier(Arrival(order: 3, hasArrived: hasArrived))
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
                        VStack(spacing: 0) {
                            Rectangle()
                            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: fade)
                        }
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
                                HStack(spacing: 4) {
                                    Text(terminal)
                                    Image(systemName: "arrow.up.forward").font(.system(size: 9, weight: .semibold))
                                }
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
                    isInteractive: model.notchStatus == .opened,
                    presentation: .notification,
                    sideInset: sessionListSideInset,
                    lang: model.lang,
                    onApprove: { model.approvePermission(for: session.id, action: $0) },
                    onAnswer: { model.answerQuestion(for: session.id, answer: $0) },
                    onReply: MessageSender.canMessage(session) && model.asura.features.contains(.messages)
                        ? { model.replyToSession(session, text: $0) } : nil,
                    onJump: { model.jumpToSession(session) }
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

    private func notificationCardIdentity(for session: AgentSession) -> String {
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
        let shownIDs = sections.flatMap(\.sessions).map(\.id)
        ForEach(sections) { section in
            VStack(alignment: .leading, spacing: 0) {
                if model.notchSessionGroup != .none {
                    sessionSectionHeader(section)
                }

                ForEach(section.sessions) { session in
                    sessionRow(session, referenceDate: referenceDate)
                    .modifier(Arrival(order: 4 + (shownIDs.firstIndex(of: session.id) ?? 0), hasArrived: hasArrived))
                    if session.id == model.lastSessionNeedingUser {
                        hairline.frame(height: Self.partingLineHeight)
                    }
                }
            }
        }
    }

    private func sessionRow(_ session: AgentSession, referenceDate: Date) -> some View {
        NotchSessionRow(
            model: model,
            session: session,
            referenceDate: referenceDate,
            stateIndicator: model.notchSessionStateIndicator,
            completedStaleThreshold: model.completedStaleThreshold.seconds,
            isActionable: session.phase.requiresAttention || session.id == actionableSessionID,
            isInteractive: model.notchStatus == .opened,
            sideInset: 8,
            lang: model.lang,
            onApprove: { model.approvePermission(for: session.id, action: $0) },
            onAnswer: { model.answerQuestion(for: session.id, answer: $0) },
            onReply: MessageSender.canMessage(session) && model.asura.features.contains(.messages)
                ? { model.replyToSession(session, text: $0) } : nil,
            onJump: { model.jumpToSession(session) },
            onDismiss: session.isRemote ? { model.dismissSession(session.id) } : nil,
            isReplyExpanded: model.expandedReplySessionID == session.id,
            onToggleReply: {
                model.expandedReplySessionID =
                    model.expandedReplySessionID == session.id ? nil : session.id
            },
            onReplyHeight: { model.expandedReplyHeight = $0 },
            cardInset: sessionListSideInset - 8,
            isLast: session.id == model.notchSessionSections.last?.sessions.last?.id,
            projectColor: model.asura.projectColor(for: model.projectGroupName(for: session))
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

    // MARK: - Helpers

    @ViewBuilder
    private var openedUsageSummary: some View {
        let providers = openedUsageProviders

        if providers.isEmpty == false {
            adaptiveUsageSummaryView(providers)
        } else {
            Color.clear
        }
    }

    /// Renders the usage chips at the richest layout that fits the available
    /// width, shedding detail one step at a time: reset countdowns first, then
    /// the secondary windows, with the provider title abbreviated at each step
    /// before anything is dropped.
    @ViewBuilder
    private func adaptiveUsageSummaryView(
        _ providers: [UsageProviderPresentation]
    ) -> some View {
        // Re-render on a slow cadence so the reset countdowns stay honest
        // while the panel is held open.
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            usageSummaryLadder(providers)
        }
    }

    @ViewBuilder
    private func usageSummaryLadder(
        _ providers: [UsageProviderPresentation]
    ) -> some View {
        ViewThatFits(in: .horizontal) {
            compactUsageSummaryView(providers, layout: .init(usesShortTitle: false, showsAllWindows: true, showsRemaining: true))
            compactUsageSummaryView(providers, layout: .init(usesShortTitle: true, showsAllWindows: true, showsRemaining: true))
            compactUsageSummaryView(providers, layout: .init(usesShortTitle: false, showsAllWindows: true, showsRemaining: false))
            compactUsageSummaryView(providers, layout: .init(usesShortTitle: true, showsAllWindows: true, showsRemaining: false))
            compactUsageSummaryView(providers, layout: .init(usesShortTitle: false, showsAllWindows: false, showsRemaining: false))
            compactUsageSummaryView(providers, layout: .init(usesShortTitle: true, showsAllWindows: false, showsRemaining: false))
        }
    }

    private var openedUsageProviders: [UsageProviderPresentation] {
        guard model.notchUsageDisplay == .compact else {
            return []
        }

        var providers: [UsageProviderPresentation] = []

        if let snapshot = model.claudeUsageSnapshot,
           snapshot.isEmpty == false {
            var windows: [UsageWindowPresentation] = []

            if let fiveHour = snapshot.fiveHour {
                windows.append(
                    UsageWindowPresentation(
                        id: "claude-5h",
                        label: "5h",
                        usedPercentage: fiveHour.usedPercentage,
                        resetsAt: fiveHour.resetsAt
                    )
                )
            }

            if let sevenDay = snapshot.sevenDay {
                windows.append(
                    UsageWindowPresentation(
                        id: "claude-7d",
                        label: "7d",
                        usedPercentage: sevenDay.usedPercentage,
                        resetsAt: sevenDay.resetsAt
                    )
                )
            }

            if windows.isEmpty == false {
                providers.append(
                    UsageProviderPresentation(
                        id: "claude",
                        title: "Claude",
                        windows: windows
                    )
                )
            }
        }

        if model.showCodexUsage,
           let snapshot = model.codexUsageSnapshot,
           snapshot.isEmpty == false {
            let windows = snapshot.windows.map { window in
                UsageWindowPresentation(
                    id: "codex-\(window.key)",
                    label: window.label,
                    usedPercentage: window.usedPercentage,
                    resetsAt: window.resetsAt
                )
            }

            if windows.isEmpty == false {
                providers.append(
                    UsageProviderPresentation(
                        id: "codex",
                        title: "Codex",
                        windows: windows
                    )
                )
            }
        }

        return providers
    }

    private func splitUsageProviders(
        _ providers: [UsageProviderPresentation]
    ) -> (left: [UsageProviderPresentation], right: [UsageProviderPresentation]) {
        switch providers.count {
        case 0:
            return ([], [])
        case 1:
            return ([providers[0]], [])
        case 2:
            return ([providers[0]], [providers[1]])
        default:
            let splitIndex = Int(ceil(Double(providers.count) / 2.0))
            return (
                Array(providers.prefix(splitIndex)),
                Array(providers.dropFirst(splitIndex))
            )
        }
    }

    @ViewBuilder
    private func usageLaneView(
        _ providers: [UsageProviderPresentation],
        alignment: Alignment
    ) -> some View {
        if providers.isEmpty {
            Color.clear
                .frame(maxWidth: .infinity)
        } else {
            adaptiveUsageSummaryView(providers)
                .frame(maxWidth: .infinity, alignment: alignment)
        }
    }

    private func openedHeaderMetrics(for totalWidth: CGFloat) -> OpenedHeaderMetrics {
        let horizontalPadding = openedHeaderHorizontalPadding
        let contentWidth = max(0, totalWidth - (horizontalPadding * 2))
        guard usesNotchAwareOpenedHeader,
              let screen = targetOverlayScreen else {
            let rightLaneWidth = min(contentWidth, openedHeaderButtonsWidth + (contentWidth / 2))
            let leftUsageWidth = max(0, contentWidth - rightLaneWidth)
            return OpenedHeaderMetrics(
                leftUsageWidth: leftUsageWidth,
                centerGapWidth: 0,
                rightUsageWidth: max(0, rightLaneWidth - openedHeaderButtonsWidth - Self.headerControlSpacing),
                rightLaneWidth: rightLaneWidth
            )
        }

        let panelMinX = screen.frame.midX - (totalWidth / 2)
        let panelMaxX = panelMinX + totalWidth
        let contentMinX = panelMinX + horizontalPadding
        let contentMaxX = panelMaxX - horizontalPadding

        let fallbackNotchHalfWidth = screen.notchSize.width / 2
        let notchLeftEdge = screen.frame.midX - fallbackNotchHalfWidth
        let notchRightEdge = screen.frame.midX + fallbackNotchHalfWidth
        let leftVisibleMaxX = screen.auxiliaryTopLeftArea?.maxX ?? notchLeftEdge
        let rightVisibleMinX = screen.auxiliaryTopRightArea?.minX ?? notchRightEdge

        let rawLeftWidth = max(0, min(contentMaxX, leftVisibleMaxX) - contentMinX)
        let rawRightWidth = max(0, contentMaxX - max(contentMinX, rightVisibleMinX))

        let leftUsageWidth = max(0, rawLeftWidth - Self.notchLaneSafetyInset)
        let rightAvailableWidth = max(0, rawRightWidth - Self.notchLaneSafetyInset)
        let proposedRightUsageWidth = max(
            0,
            rightAvailableWidth - openedHeaderButtonsWidth - Self.headerControlSpacing
        )
        let rightUsageWidth = proposedRightUsageWidth >= Self.minimumRightUsageLaneWidth
            ? proposedRightUsageWidth
            : 0
        let rightLaneWidth = min(
            contentWidth,
            openedHeaderButtonsWidth
                + (rightUsageWidth > 0 ? Self.headerControlSpacing + rightUsageWidth : 0)
        )
        let centerGapWidth = max(0, contentWidth - leftUsageWidth - rightLaneWidth)

        return OpenedHeaderMetrics(
            leftUsageWidth: leftUsageWidth,
            centerGapWidth: centerGapWidth,
            rightUsageWidth: rightUsageWidth,
            rightLaneWidth: rightLaneWidth
        )
    }

    private func compactUsageSummaryView(
        _ providers: [UsageProviderPresentation],
        layout: UsageChipLayout
    ) -> some View {
        HStack(spacing: 16) {
            ForEach(providers) { provider in
                compactUsageChip(provider, layout: layout)
            }
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
    }

    private func compactUsageChip(
        _ provider: UsageProviderPresentation,
        layout: UsageChipLayout
    ) -> some View {
        let windows = layout.showsAllWindows
            ? provider.windows
            : (provider.peakWindow.map { [$0] } ?? [])

        return HStack(spacing: 6) {
            Text(layout.usesShortTitle ? provider.shortTitle : provider.title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.74))

            ForEach(windows) { window in
                HStack(spacing: 4) {
                    Text(window.label)
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.42))

                    Text("\(window.roundedUsedPercentage)%")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Color.usage(window.usedPercentage))

                    if layout.showsRemaining,
                       let resetsAt = window.resetsAt,
                       let remaining = remainingDurationString(until: resetsAt) {
                        Text("· \(remaining)")
                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.34))
                    }
                }
            }
        }
        .help(usageHelpText(for: provider))
    }

    private func usageHelpText(for provider: UsageProviderPresentation) -> String {
        provider.windows.map { window in
            var parts = ["\(window.label) \(window.roundedUsedPercentage)%"]
            if let resetsAt = window.resetsAt,
               let remaining = remainingDurationString(until: resetsAt) {
                parts.append(remaining)
            }
            return parts.joined(separator: " ")
        }
        .joined(separator: " · ")
    }

    private func remainingDurationString(until date: Date) -> String? {
        let interval = date.timeIntervalSinceNow
        guard interval > 0 else {
            return nil
        }

        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .abbreviated

        if interval >= 86_400 {
            formatter.allowedUnits = [.day]
            formatter.maximumUnitCount = 1
        } else if interval >= 3_600 {
            formatter.allowedUnits = [.hour, .minute]
            formatter.maximumUnitCount = 2
        } else {
            formatter.allowedUnits = [.minute]
            formatter.maximumUnitCount = 1
        }

        return formatter.string(from: interval)
    }
}

/// One rung of the usage-chip detail ladder. `adaptiveUsageSummaryView` walks
/// these from richest to sparsest and renders the first that fits the lane.
private struct UsageChipLayout {
    let usesShortTitle: Bool
    let showsAllWindows: Bool
    let showsRemaining: Bool
}

private struct UsageProviderPresentation: Identifiable {
    let id: String
    let title: String
    let windows: [UsageWindowPresentation]

    var peakWindow: UsageWindowPresentation? {
        windows.max { lhs, rhs in
            lhs.usedPercentage < rhs.usedPercentage
        }
    }

    var shortTitle: String {
        switch id {
        case "claude":
            "Cl"
        case "codex":
            "Cx"
        default:
            String(title.prefix(2))
        }
    }
}

private struct UsageWindowPresentation: Identifiable {
    let id: String
    let label: String
    let usedPercentage: Double
    let resetsAt: Date?

    var roundedUsedPercentage: Int {
        Int(usedPercentage.rounded())
    }
}

private struct OpenedHeaderMetrics {
    let leftUsageWidth: CGFloat
    let centerGapWidth: CGFloat
    let rightUsageWidth: CGFloat
    let rightLaneWidth: CGFloat
}

private enum NotchSessionRowPresentation {
    case list
    case notification
}

/// Everything around a shape, up to where its shadow ends.
private struct Surroundings<Inner: Shape>: Shape {
    var shape: Inner

    var animatableData: Inner.AnimatableData {
        get { shape.animatableData }
        set { shape.animatableData = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path(rect.insetBy(
            dx: -NotchChromeMetrics.openedShadowHorizontalInset, dy: -NotchChromeMetrics.openedShadowBottomInset
        ))
        path.addPath(shape.path(in: rect))
        return path
    }
}

private struct NotchSessionRow: View {
    let model: AppModel
    let session: AgentSession
    let referenceDate: Date
    var stateIndicator: NotchSessionStateIndicator = .glyph
    var completedStaleThreshold: TimeInterval = AgentSession.staleCompletedDisplayThreshold
    var isActionable: Bool = false
    var isInteractive: Bool = true
    var presentation: NotchSessionRowPresentation = .list
    var sideInset: CGFloat = 16
    var lang: LanguageManager = .shared
    var onApprove: ((ApprovalAction) -> Void)?
    var onAnswer: ((QuestionPromptResponse) -> Void)?
    var onReply: ((String) -> Void)?
    let onJump: () -> Void
    var onDismiss: (() -> Void)?
    var isReplyExpanded: Bool = false
    var onToggleReply: (() -> Void)?
    var onReplyHeight: ((CGFloat) -> Void)?
    /// Space around the card in the list.
    var cardInset: CGFloat = 0
    /// The edge of the notch follows, and brings its own margin.
    var isLast = false
    var projectColor: Color?

    @State private var isHighlighted = false
    @State private var replyText: String = ""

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
        .onChange(of: model.shortcuts.lastPress) { _, press in
            guard session.phase == .waitingForApproval, let press, press.requestID == session.permissionRequest?.id else { return }
            switch press.key {
            case .allow: onApprove?(.allowOnce)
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
        // The agent's name only helps when there is more than one.
        if Set(model.notchListSessions.map(\.tool)).count > 1 { place += " · \(session.completionReplyRecipientName)" }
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
                    Button(session.permissionRequest?.secondaryActionTitle ?? lang.t("row.deny")) { onApprove?(.deny) }
                        .buttonStyle(NotchActionButtonStyle(kind: .secondary, height: 28))
                        .help(hasShortcuts ? "⌘N" : "")
                    Button(session.permissionRequest?.primaryActionTitle ?? lang.t("row.allow")) { onApprove?(.allowOnce) }
                        .buttonStyle(NotchActionButtonStyle(kind: .primary, height: 28))
                        .help(hasShortcuts ? "⌘Y" : "")
                } else if hasFailed, !isReplyExpanded {
                    Button(lang.t("row.open"), action: onJump).buttonStyle(NotchActionButtonStyle(kind: .secondary, height: 28))
                } else if isHighlighted, let terminal = session.spotlightTerminalBadge {
                    HStack(spacing: 4) {
                        Text(terminal)
                        Image(systemName: "arrow.up.forward").font(.system(size: 9, weight: .semibold))
                    }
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
                if let onDismiss {
                    Button(action: onDismiss) {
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
        onToggleReply != nil && (onReply != nil || inlineRequest != nil || model.extras.messages.messages[session.id] != nil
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
            if let onReply, !showsActionBody {
                MessageBox(session: session, model: model, onSend: onReply)
                    .contentShape(Rectangle())
                    .onTapGesture {} // A near miss must not trigger the row's jump.
            }
        }
        .padding(.top, 4)
        .padding(.bottom, isLast ? 0 : 14)
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear { onReplyHeight?(geo.size.height) }
                    .onChange(of: geo.size.height) { _, height in onReplyHeight?(height) }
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
                Markdown(text)
                    .markdownTheme(.completionCard)
                    .markdownImageProvider(BlockedImageProvider())
                    .markdownInlineImageProvider(BlockedInlineImageProvider())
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
        guard onToggleReply != nil,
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
            || onReply != nil
    }

    // MARK: - Approval action area

    /// Turns a request down, along with anything the user typed about a plan.
    private func sendBack() {
        let text = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        replyText = ""
        onApprove?(text.isEmpty ? .deny : .feedback(text))
    }

    private func planActionBody(_ plan: String) -> some View {
        let hasFeedback = !replyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 12) {
            AutoHeightScrollView(maxHeight: 340) {
                Markdown(plan)
                    .markdownTheme(.completionCard)
                    .markdownImageProvider(BlockedImageProvider())
                    .markdownInlineImageProvider(BlockedInlineImageProvider())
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
                    onApprove?(.allowWithUpdates([.setMode(destination: .session, mode: .acceptEdits)]))
                }
                .buttonStyle(NotchActionButtonStyle(kind: .secondary, expands: true))
                .help(lang.t("plan.approveEdits.help"))
                Button { onApprove?(.allowOnce) } label: {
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
                Button { onApprove?(.deny) } label: {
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
                        onApprove?(.allowWithUpdates([update]))
                    }
                    .buttonStyle(NotchActionButtonStyle(kind: .secondary, expands: true))
                }
                Button { onApprove?(.allowOnce) } label: {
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
                onAnswer: { onAnswer?($0) }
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
                onJump()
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
                    Markdown(completionMessageText)
                        .markdownTheme(.completionCard)
                        .markdownImageProvider(BlockedImageProvider())
                        .markdownInlineImageProvider(BlockedInlineImageProvider())
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            } else {
                completionEmptyState
            }

            if let onReply { MessageBox(session: session, model: model, onSend: onReply) }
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
        onJump()
    }

    /// Quiet, the arrow only shows under the pointer; VoiceOver always finds it.
    private func replyToggle(isQuiet: Bool) -> some View {
        Button {
            guard isInteractive else { return }
            withAnimation(.easeInOut(duration: 0.2)) { onToggleReply?() }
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

private struct StructuredQuestionPromptView: View {
    let prompt: QuestionPrompt?
    var lang: LanguageManager = .shared
    var press: ShortcutPress?
    var showsKeys = false
    var isArmed = false
    let onAnswer: (QuestionPromptResponse) -> Void

    @State private var selections: [String: Set<String>] = [:]
    @State private var freeformTexts: [String: String] = [:]
    @State private var typedReply: String = ""
    @State private var hoveredOptionKey: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsPromptTitle {
                Text(promptTitle)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.96))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if structuredQuestions.isEmpty {
                freeformAnswerBody
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(structuredQuestions, id: \.question) { question in
                        questionRow(question)
                    }
                }

                quickReplyField

                Button { submitAnswer() } label: {
                    KeyedLabel(title: submitButtonTitle, key: showsKeys ? "⌘Y" : nil, isArmed: isArmed && canSubmit)
                }
                .buttonStyle(NotchActionButtonStyle(kind: canSubmit ? .primary : .secondary, expands: true))
                .disabled(!canSubmit)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: press) { _, press in
            guard let press, press.requestID == prompt?.id else { return }
            switch press.key {
            case .allow:
                if canSubmit { submitAnswer() }
            case .deny:
                break
            case let .option(number):
                guard let question = keyedQuestion, question.options.indices.contains(number) else { return }
                let option = question.options[number]
                toggle(option: option.label, for: question)
                // One question with one answer needs no second step.
                if structuredQuestions.count == 1, !question.multiSelect, !option.allowsFreeform {
                    onAnswer(QuestionPromptResponse(rawAnswer: option.label, answers: [question.question: option.label]))
                }
            }
        }
    }

    /// The numbers answer the first question that has no answer yet.
    private var keyedQuestion: QuestionPromptItem? {
        structuredQuestions.first { selectedLabels(for: $0).isEmpty } ?? structuredQuestions.last
    }

    // MARK: - Per-question row

    /// Renders a single question with its header, text, and vertical option list.
    @ViewBuilder
    private func questionRow(_ question: QuestionPromptItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if structuredQuestions.count > 1 {
                Text(question.header)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
            }

            Text(question.question)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(0.96))
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(question.options.enumerated()), id: \.element.id) { index, option in
                    optionRow(option, optionIndex: index, question: question)
                }
            }
        }
    }

    // MARK: - Option row (vertical, CLI-style)

    @ViewBuilder
    private func optionRow(
        _ option: QuestionOption,
        optionIndex: Int,
        question: QuestionPromptItem
    ) -> some View {
        let isSelected = selectedLabels(for: question).contains(option.label)
        let key = optionKey(for: question, option: option)
        let isHovered = hoveredOptionKey == key
        let showsFreeform = option.allowsFreeform && isSelected
        VStack(alignment: .leading, spacing: 0) {
            Button {
                toggle(option: option.label, for: question)
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(option.label)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white.opacity(isSelected ? 1 : 0.92))

                        if !option.description.isEmpty {
                            Text(option.description)
                                .font(.system(size: 12))
                                .foregroundStyle(.white.opacity(0.5))
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 0)

                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                    } else if showsKeys, optionIndex < 4, question.question == keyedQuestion?.question {
                        // As in a menu: the key sits at the end of the line.
                        Text("⌘\(optionIndex + 1)")
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(.white.opacity(isArmed ? 0.55 : 0.25))
                    }
                }
                .contentShape(Rectangle())
                .padding(.vertical, 8)
                .padding(.horizontal, 12)
            }
            .buttonStyle(.plain)

            if showsFreeform {
                Divider()
                    .overlay(Color.white.opacity(0.08))
                freeformField(for: option, question: question)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.white.opacity(isSelected ? 0.18 : (isHovered ? 0.11 : 0.06)))
        )
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.12)) {
                hoveredOptionKey = hovering ? key : (hoveredOptionKey == key ? nil : hoveredOptionKey)
            }
        }
    }

    @ViewBuilder
    private func freeformField(for option: QuestionOption, question: QuestionPromptItem) -> some View {
        let key = freeformKey(for: question, option: option)
        ReplyTextField(
            placeholder: lang.t("question.otherPlaceholder"),
            text: Binding(
                get: { freeformTexts[key] ?? "" },
                set: { freeformTexts[key] = $0 }
            ),
            onSubmit: {
                if hasCompleteSelection {
                    onAnswer(QuestionPromptResponse(answers: answerMap))
                }
            }
        )
        .frame(height: 22)
        .padding(.vertical, 6)
        .padding(.horizontal, 10)
    }

    private var freeformAnswerBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            quickReplyField

            Button(lang.t("question.submit")) {
                submitAnswer()
            }
            .buttonStyle(NotchActionButtonStyle(kind: canSubmit ? .primary : .secondary, expands: true))
            .disabled(!canSubmit)
        }
    }

    @ViewBuilder
    private var quickReplyField: some View {
        if showsGlobalReplyField {
            HStack(spacing: 6) {
                ReplyTextField(
                    placeholder: lang.t("question.otherPlaceholder"),
                    text: $typedReply,
                    onSubmit: {
                        if canSubmit {
                            submitAnswer()
                        }
                    }
                )
                .frame(height: 22)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(.white.opacity(0.08), in: Capsule())
        }
    }

    // MARK: - Helpers

    private var structuredQuestions: [QuestionPromptItem] {
        if let questions = prompt?.questions, !questions.isEmpty {
            return questions
        }

        guard let prompt, !prompt.options.isEmpty else {
            return []
        }

        return [
            QuestionPromptItem(
                question: prompt.title,
                header: lang.t("question.answerNeeded"),
                options: prompt.options.map { QuestionOption(label: $0) }
            ),
        ]
    }

    private var promptTitle: String {
        prompt?.title.trimmedForNotificationCard ?? lang.t("question.answerNeeded")
    }

    private var showsPromptTitle: Bool {
        guard !promptTitle.isEmpty else {
            return false
        }

        guard structuredQuestions.count == 1,
              let questionTitle = structuredQuestions.first?.question.trimmedForNotificationCard else {
            return true
        }

        return questionTitle.caseInsensitiveCompare(promptTitle) != .orderedSame
    }

    private var answerMap: [String: String] {
        Dictionary(uniqueKeysWithValues: structuredQuestions.compactMap { question in
            let values = resolvedAnswers(for: question)
            guard !values.isEmpty else {
                return nil
            }
            return (question.question, values.joined(separator: ", "))
        })
    }

    private var trimmedReply: String {
        typedReply.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var showsGlobalReplyField: Bool {
        structuredQuestions.isEmpty || !structuredQuestions.contains { question in
            question.options.contains { $0.allowsFreeform }
        }
    }

    private var primarySelectedAnswer: String? {
        guard structuredQuestions.count == 1,
              let question = structuredQuestions.first else {
            return nil
        }

        let values = resolvedAnswers(for: question)
        guard !values.isEmpty else {
            return nil
        }

        return values.joined(separator: ", ")
    }

    private var canSubmit: Bool {
        !trimmedReply.isEmpty || (!structuredQuestions.isEmpty && hasCompleteSelection)
    }

    private var submitButtonTitle: String {
        if !trimmedReply.isEmpty {
            return lang.t("question.sendReply")
        }

        if let primarySelectedAnswer, !primarySelectedAnswer.isEmpty {
            return lang.t("question.sendAnswer")
        }

        return lang.t("question.submit")
    }

    private func submitAnswer() {
        if !trimmedReply.isEmpty {
            onAnswer(QuestionPromptResponse(answer: trimmedReply))
            return
        }

        onAnswer(
            QuestionPromptResponse(
                rawAnswer: primarySelectedAnswer,
                answers: answerMap
            )
        )
    }

    private var hasCompleteSelection: Bool {
        structuredQuestions.allSatisfy { question in
            let selected = selectedLabels(for: question)
            guard !selected.isEmpty else {
                return false
            }
            // When a freeform option is selected, require non-empty text.
            for option in question.options where option.allowsFreeform && selected.contains(option.label) {
                if trimmedFreeform(for: question, option: option).isEmpty {
                    return false
                }
            }
            return true
        }
    }

    private func selectedLabels(for question: QuestionPromptItem) -> Set<String> {
        selections[question.question] ?? []
    }

    private func resolvedAnswers(for question: QuestionPromptItem) -> [String] {
        let selected = selectedLabels(for: question)
        guard !selected.isEmpty else { return [] }

        let optionOrder = question.options
        var answers: [String] = []
        for option in optionOrder where selected.contains(option.label) {
            if option.allowsFreeform {
                let text = trimmedFreeform(for: question, option: option)
                answers.append(text.isEmpty ? option.label : text)
            } else {
                answers.append(option.label)
            }
        }
        return answers
    }

    private func freeformKey(for question: QuestionPromptItem, option: QuestionOption) -> String {
        "\(question.question)|\(option.label)"
    }

    private func optionKey(for question: QuestionPromptItem, option: QuestionOption) -> String {
        "\(question.question)|\(option.label)"
    }

    private func trimmedFreeform(for question: QuestionPromptItem, option: QuestionOption) -> String {
        (freeformTexts[freeformKey(for: question, option: option)] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func toggle(option: String, for question: QuestionPromptItem) {
        var selected = selections[question.question] ?? []

        if question.multiSelect {
            if selected.contains(option) {
                selected.remove(option)
            } else {
                selected.insert(option)
            }
        } else {
            if selected.contains(option) {
                selected.removeAll()
            } else {
                selected = [option]
            }
        }

        typedReply = ""
        selections[question.question] = selected
    }
}

// MARK: - Reply TextField (NSTextField wrapper for IME-safe Enter handling)

/// NSTextField wrapper that fires `onSubmit` only when the IME composition
/// is finished — pressing Enter during Chinese/Japanese IME composition
/// confirms the candidate instead of submitting.
struct ReplyTextField: NSViewRepresentable {
    var placeholder: String
    @Binding var text: String
    var onSubmit: () -> Void

    private static func styled(_ placeholder: String) -> NSAttributedString {
        NSAttributedString(
            string: placeholder,
            attributes: [.foregroundColor: NSColor.white.withAlphaComponent(0.35), .font: NSFont.systemFont(ofSize: 13)]
        )
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13)
        field.textColor = .white
        field.placeholderAttributedString = Self.styled(placeholder)
        field.delegate = context.coordinator
        field.cell?.lineBreakMode = .byTruncatingTail
        field.cell?.usesSingleLineMode = true
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
        if nsView.placeholderAttributedString?.string != placeholder { nsView.placeholderAttributedString = Self.styled(placeholder) }
        context.coordinator.onSubmit = onSubmit
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, onSubmit: onSubmit)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        var onSubmit: () -> Void

        init(text: Binding<String>, onSubmit: @escaping () -> Void) {
            self.text = text
            self.onSubmit = onSubmit
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            text.wrappedValue = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                // Let AppKit handle Enter during IME composition (e.g. confirming
                // a Chinese/Japanese candidate). Only submit when no marked text.
                guard !textView.hasMarkedText() else { return false }
                onSubmit()
                return true
            }
            return false
        }
    }
}

private extension String {
    var trimmedForNotificationCard: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Compact button style

private struct NotchActionButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary }

    let kind: Kind
    var expands = false
    var height: CGFloat = NotchShape.contentRadius * 2

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let isPrimary = kind == .primary && isEnabled
        return configuration.label
            .font(.system(size: 13, weight: isPrimary ? .semibold : .medium))
            .foregroundStyle(isPrimary ? .black : .white.opacity(isEnabled ? 0.9 : 0.35))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: expands ? .infinity : nil)
            .padding(.horizontal, 14)
            .frame(height: height)
            .background(.white.opacity(isPrimary ? (isHovered ? 0.86 : 1) : isHovered && isEnabled ? 0.18 : 0.1), in: Capsule(style: .circular))
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .onHover { isHovered = $0 }
    }
}

// MARK: - Menu bar content (unchanged)

// MARK: - MarkdownUI Theme

extension MarkdownUI.Theme {
    @MainActor static let completionCard = Theme()
        .text {
            ForegroundColor(.white.opacity(0.88))
            FontSize(13.5)
        }
        .link {
            ForegroundColor(Color(red: 0.45, green: 0.7, blue: 1))
        }
        .paragraph { configuration in
            configuration.label
                .relativeLineSpacing(.em(0.18))
                .markdownMargin(top: 0, bottom: 10)
        }
        .strong {
            FontWeight(.bold)
        }
        .code {
            FontFamilyVariant(.monospaced)
            FontSize(12.5)
            ForegroundColor(.white.opacity(0.88))
        }
        .codeBlock { configuration in
            configuration.label
                .markdownTextStyle {
                    FontFamilyVariant(.monospaced)
                    FontSize(12.5)
                    ForegroundColor(.white.opacity(0.88))
                }
                .padding(10)
                .background(Color.white.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .heading1 { configuration in
            configuration.label
                .markdownTextStyle {
                    FontSize(16)
                    FontWeight(.bold)
                    ForegroundColor(.white.opacity(0.88))
                }
                .markdownMargin(top: 8, bottom: 4)
        }
        .heading2 { configuration in
            configuration.label
                .markdownTextStyle {
                    FontSize(15)
                    FontWeight(.bold)
                    ForegroundColor(.white.opacity(0.88))
                }
                .markdownMargin(top: 8, bottom: 4)
        }
        .heading3 { configuration in
            configuration.label
                .markdownTextStyle {
                    FontSize(14)
                    FontWeight(.semibold)
                    ForegroundColor(.white.opacity(0.88))
                }
                .markdownMargin(top: 6, bottom: 2)
        }
        .blockquote { configuration in
            configuration.label
                .markdownTextStyle {
                    ForegroundColor(.white.opacity(0.6))
                    FontSize(13.5)
                }
                .padding(.leading, 12)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(Color.white.opacity(0.2))
                        .frame(width: 3)
                }
        }
        .listItem { configuration in
            configuration.label
                .markdownMargin(top: 4, bottom: 4)
        }
        .table { configuration in
            configuration.label
                .fixedSize(horizontal: false, vertical: true)
                .markdownTableBorderStyle(.init(.allBorders, color: .white.opacity(0.15), strokeStyle: .init(lineWidth: 1)))
                .markdownTableBackgroundStyle(
                    .alternatingRows(Color.white.opacity(0.04), Color.white.opacity(0.08))
                )
                .markdownMargin(top: 4, bottom: 8)
        }
        .tableCell { configuration in
            configuration.label
                .markdownTextStyle {
                    if configuration.row == 0 {
                        FontWeight(.semibold)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 6)
                .padding(.horizontal, 12)
                .relativeLineSpacing(.em(0.25))
        }
}
