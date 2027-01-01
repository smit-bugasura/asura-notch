import SwiftUI
import AsuraNotchCore

// MARK: - Animations

private let openAnimation = Animation.spring(response: 0.42, dampingFraction: 0.8, blendDuration: 0)
private let closeAnimation = Animation.smooth(duration: 0.3)
private let popAnimation = Animation.spring(response: 0.3, dampingFraction: 0.5)
private let openedSurfaceUnmountDelay: TimeInterval = 0.36

/// When the notch opens, its parts flow in from above, one just after the other.
/// They leave together, and fast, so closing never feels slow.
struct Arrival: ViewModifier {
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
    var model: AppModel
    var lang: LanguageManager { model.lang }

    /// Room for the full Asura above the sessions or the notification card.
    static let asuraStageHeight: CGFloat = 96
    static let sessionHeaderHeight: CGFloat = 56
    /// The line below the sessions that need the user.
    static let partingLineHeight: CGFloat = 13

    /// Set to lay out only this part, so its height is known before it is shown.
    var measured: MeasuredPart?

    enum MeasuredPart {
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
    @State var hasArrived = false
    @State var isDropTargeted = false
    @State private var openedSurfaceMountGeneration: UInt64 = 0

    var isOpened: Bool {
        model.notchStatus == .opened
    }

    private var shouldRenderOpenedSurface: Bool {
        isOpened || keepsOpenedSurfaceMounted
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

    /// False on an external display. There the middle of the closed notch is free,
    /// because no camera sits in it.
    var usesNotchAwareOpenedHeader: Bool {
        if let mode = model.overlayPlacementDiagnostics?.mode {
            return mode == .notch
        }
        // Not placed yet.
        return targetOverlayScreen?.safeAreaInsets.top ?? 0 > 0
    }

    var body: some View {
        switch measured {
        case .card: openedContent
        case .row(let session):
            let sessions = model.notchListSessions
            sessionRow(
                session, referenceDate: .now, isLast: session.id == sessions.last?.id,
                showsAgentName: Set(sessions.map(\.tool)).count > 1
            )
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

    private var isHiddenForFilm: Bool { model.extras.film.isOn && !isOpened }

    var asuraMood: AsuraMood {
        let mood = AsuraMood(sessions: model.surfacedSessions, at: max(asuraClock, .now))
        return asuraSaysHello && mood != .ask ? .hello : model.extras.reaction(to: mood)
    }

    @ViewBuilder
    private func notchContent(availableSize: CGSize) -> some View {
        // Window is always at opened size — use opened insets unconditionally.
        let panelShadowHorizontalInset = NotchChromeMetrics.openedShadowHorizontalInset
        let panelShadowBottomInset = NotchChromeMetrics.openedShadowBottomInset
        let openedWidth = max(0, availableSize.width - (panelShadowHorizontalInset * 2))
        let layoutHeight = max(0, availableSize.height - panelShadowBottomInset)

        // Looking up the screen is slow, so it happens once for everything here.
        let screen = targetOverlayScreen
        let closedHeight = screen?.notchClosedHeight ?? 24
        let openedHeight = max(closedHeight, layoutHeight)
        let resolvedClosedPill = closedPill(on: screen, height: closedHeight)
        let shape = OpenedNotchSurfaceShape(
            topProfile: usesNotchAwareOpenedHeader ? .notch : .topBar,
            topCornerRadius: isOpened ? NotchShape.openedTopRadius : 0,
            bottomCornerRadius: isOpened ? NotchShape.openedBottomRadius : closedHeight / 2
        )

        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                transitioningSurface(
                    shape: shape,
                    closedHeight: closedHeight,
                    openedWidth: openedWidth,
                    openedHeight: openedHeight,
                    closedPill: resolvedClosedPill
                )
                .opacity(isHiddenForFilm ? 0 : 1)

                // The cut-out is always there, so it grows and shrinks with the surface
                // and nothing ever shows outside of it.
                ZStack(alignment: .top) {
                    if shouldRenderOpenedSurface {
                        openedSurfaceContent(width: openedWidth, height: openedHeight, closedHeight: closedHeight, screen: screen)
                            .onAppear { hasArrived = isOpened }
                            .transition(.identity)
                    }
                }
                .frame(
                    width: isOpened ? openedWidth : resolvedClosedPill.resolvedWidth,
                    height: isOpened ? openedHeight : closedHeight,
                    alignment: .top
                )
                .clipShape(shape)
                .allowsHitTesting(isOpened)

                if let alert = visibleAlert {
                    UsageAlertBanner(alert: alert, model: model, notchHeight: closedHeight)
                        .id(alert.id)
                        .transition(.scale(scale: 0.6, anchor: .top).combined(with: .opacity))
                        .allowsHitTesting(false)
                }

                // The face and the sign make room at once, and return when the notch has nearly closed.
                v6ClosedSurface(resolvedClosedPill)
                    .animation(isOpened ? .easeOut(duration: 0.1) : .easeOut(duration: 0.18).delay(0.14)) {
                        $0.opacity(isOpened || isHiddenForFilm ? 0 : 1)
                    }
                    .allowsHitTesting(!isOpened)

                if model.extras.film.isOn {
                    FilmTimeView(model: model, cameraHeight: screen?.safeAreaInsets.top ?? 0)
                }

                if let notice = visibleNotice {
                    QuickNoticePill(
                        notice: notice, height: closedHeight,
                        cameraWidth: resolvedClosedPill.physicalNotchWidth, background: model.notchBackgroundStyle.color
                    )
                    .id(notice.id)
                    .transition(.scale(scale: 0.7, anchor: .top).combined(with: .opacity))
                    .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .scaleEffect(isOpened ? 1 : (isHovering ? NotchChromeMetrics.closedHoverScale : 1), anchor: .top)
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
    private func closedPill(on screen: NSScreen?, height: CGFloat) -> V6ClosedPill {
        let layout: V6ClosedLayout = usesNotchAwareOpenedHeader ? .macbook : .external
        let physicalNotchWidth: CGFloat = screen?.notchSize.width ?? 180
        return V6ClosedPill(
            mode: model.notchClosedMode,
            label: layout == .external ? model.notchClosedLabel() : nil,
            rightSlot: model.notchClosedRightSlotContent(),
            layout: layout,
            height: height,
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
        shape: OpenedNotchSurfaceShape,
        closedHeight: CGFloat,
        openedWidth: CGFloat,
        openedHeight: CGFloat,
        closedPill: V6ClosedPill
    ) -> some View {
        ZStack {
            // Lifts the open notch off the windows below. Only around it, so Glass stays clear.
            shape.fill(.black)
                .shadow(color: .black.opacity(0.42), radius: 16, y: 8)
                .mask { Surroundings(shape: shape).fill(style: FillStyle(eoFill: true)) }
                .opacity(isOpened ? 1 : 0)

            if model.notchBackgroundStyle == .glass {
                SmokedGlass()
                    .overlay {
                        // Black where the camera housing is, then a shade that keeps small text readable.
                        LinearGradient(
                            stops: [
                                .init(color: .black, location: 0),
                                .init(color: .black, location: closedHeight / max(openedHeight, 1)),
                                .init(color: .black.opacity(0.48), location: min(1, (closedHeight + 90) / max(openedHeight, 1))),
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
                    .opacity(isOpened ? 1 : 0)
                shape.fill(.black).opacity(isOpened ? 0 : 1)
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
                    Color.white.opacity(isOpened ? model.notchBackgroundStyle.openedEdgeStrokeOpacity : 0),
                    lineWidth: 1
                )
            }
            .frame(
                width: isOpened ? openedWidth : closedPill.resolvedWidth,
                height: isOpened ? openedHeight : closedHeight
            )
            .animation(
                .timingCurve(0.4, 0, 0.2, 1, duration: 0.45),
                value: closedPill.resolvedWidth
            )
    }

    /// Amber while a card asks something, green when its session is done.
    private var cardGlow: (id: String, color: Color, fades: Bool)? {
        guard isOpened, isNotificationMode, model.asura.features.contains(.glow),
              let session = model.activeNotchCardSession else { return nil }
        if let confirmation = model.extras.confirmation {
            return confirmation.kind == .denied ? nil : (confirmation.id.uuidString, NotchDesignPalette.Status.completed, true)
        }
        let id = notificationCardIdentity(for: session)
        if session.phase.requiresAttention { return (id, NotchDesignPalette.Status.waitingAggregate, false) }
        guard session.phase == .completed else { return nil }
        return (id, session.lastTurnFailed ? NotchDesignPalette.Status.failed : NotchDesignPalette.Status.completed, true)
    }

    private func openedSurfaceContent(width openedWidth: CGFloat, height openedHeight: CGFloat, closedHeight: CGFloat, screen: NSScreen?) -> some View {
        VStack(spacing: 0) {
            NotchOpenedHeader(
                model: model, screen: screen, isNotchAware: usesNotchAwareOpenedHeader, showsQuitConfirmation: $showingQuitConfirmation
            )
                .frame(height: closedHeight)
                .modifier(Arrival(order: 2, hasArrived: hasArrived))

            // Not clipped here: Asura drops in from above, past the header.
            openedContent
                .frame(width: openedWidth)
                .frame(maxHeight: max(0, openedHeight - closedHeight), alignment: .top)
        }
        .frame(width: openedWidth, height: openedHeight, alignment: .top)
    }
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
