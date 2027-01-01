import AppKit
import AsuraNotchCore
import SwiftUI

/// Timer, next meeting and recap as plain figures beside Asura.
struct NotchStats: View {
    var model: AppModel
    @State private var isFocusHovered = false

    private var extras: NotchExtras { model.extras }
    private var lang: LanguageManager { model.lang }
    /// The narrow panel has room for one figure and the timer's button.
    private var isNarrow: Bool { model.asura.panelWidth == .compact }

    var body: some View {
        let features = model.asura.features
        HStack(spacing: 18) {
            if features.contains(.meeting) { meeting }
            if features.contains(.recap), !(isNarrow && features.contains(.meeting)) { recap }
            if extras.logs.hasTreasure { treasure }
            if features.contains(.focus) { focus }
        }
        .fixedSize()
    }

    private var treasure: some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) { extras.logs.showsTreasure = true }
        } label: {
            HStack(spacing: 8) {
                ZStack(alignment: .bottom) {
                    ForEach(0..<3, id: \.self) { CoinView(width: 15).offset(y: CGFloat(-$0) * 5.6) }
                }
                .frame(width: 16, height: 20, alignment: .bottom)
                if !isNarrow {
                    figure(lang.t("treasure.today")) {
                        Text(TreasureView.dollars((extras.logs.costs.days[ClaudeCosts.key(for: .now)] ?? [:]).values.reduce(0, +)))
                    }
                }
            }
            .frame(minWidth: 30, minHeight: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(QuietButtonStyle(rest: 0.9))
        .help(lang.t("treasure.help"))
        .accessibilityLabel(lang.t("treasure.title"))
    }

    private var focus: some View {
        Button {
            extras.focus == nil ? extras.startFocus() : extras.stopFocus()
        } label: {
            HStack(spacing: 10) {
                if let focus = extras.focus {
                    figure(lang.t(focus.isBreak ? "extras.focus.break" : "extras.focus.running")) {
                        Text(timerInterval: focus.start...focus.end, countsDown: true)
                            .frame(width: 48, alignment: .trailing)
                    }
                } else if !isNarrow {
                    figure(lang.t("extras.focus.running")) { Text(verbatim: "\(model.asura.focusMinutes):00") }
                }
                Image(systemName: extras.focus == nil ? "play.fill" : "stop.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(.white.opacity(isFocusHovered ? 0.24 : 0.12), in: Circle())
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(QuietButtonStyle(rest: 1))
        .onHover { isFocusHovered = $0 }
        .animation(.easeOut(duration: 0.15), value: isFocusHovered)
        .help(lang.t(extras.focus == nil ? "extras.focus.startHelp" : "extras.focus.stopHelp"))
    }

    @ViewBuilder
    private var meeting: some View {
        if !extras.agenda.calendarAccess {
            Button { extras.agenda.requestAccess(to: .event) } label: {
                figure(lang.t("extras.feature.meeting")) { Text(lang.t("extras.allow.calendar")) }
            }
            .buttonStyle(QuietButtonStyle(rest: 0.85))
        } else if let meeting = extras.agenda.meeting {
            let minutes = max(1, Int((meeting.start.timeIntervalSince(extras.agenda.clock) / 60).rounded(.up)))
            figure(
                minutes < 60 ? lang.t("extras.meeting.in", minutes) : meeting.start.formatted(date: .omitted, time: .shortened),
                isUrgent: minutes <= 5
            ) {
                Text(meeting.title).truncationMode(.tail)
            }
            .frame(maxWidth: isNarrow ? 104 : 130, alignment: .trailing)
            .help(meeting.title)
        } else {
            figure(lang.t("extras.feature.meeting")) { Text(verbatim: "–") }
                .help(lang.t("extras.meeting.none"))
        }
    }

    private var recap: some View {
        let today = extras.today
        return figure(lang.t("extras.recap.done", today.finished)) {
            Text(Duration.seconds(today.seconds).formatted(.units(allowed: [.hours, .minutes], width: .narrow)))
        }
        .help(lang.t("extras.recap.help"))
    }

    private func figure<Value: View>(_ caption: String, isUrgent: Bool = false, @ViewBuilder value: () -> Value) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            value()
                .font(.system(size: 15, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.96))
            Text(caption)
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(isUrgent ? NotchDesignPalette.Status.waitingAggregate : .white.opacity(0.5))
        }
        .lineLimit(1)
    }
}

/// The sums beside Asura while his treasure is open, and the way back.
struct TreasureStats: View {
    let model: AppModel
    let now: Date

    var body: some View {
        let lang = model.lang
        let days = TreasureView.lastDays(of: model.extras.logs.costs, now: now).map(\.models)
        let models = days.reduce(into: [String: Double]()) { $0.merge($1, uniquingKeysWith: +) }
        HStack(spacing: 24) {
            figure(lang.t("treasure.today"), TreasureView.dollars(days.last?.values.reduce(0, +) ?? 0))
            figure(lang.t("treasure.month"), TreasureView.dollars(models.values.reduce(0, +)))
            if model.asura.panelWidth != .compact, let most = models.max(by: { $0.value < $1.value })?.key {
                figure(lang.t("treasure.most"), TreasureView.name(of: most))
            }
            Button {
                withAnimation(.easeOut(duration: 0.2)) { model.extras.logs.showsTreasure = false }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(.white.opacity(0.12), in: Circle())
            }
            .buttonStyle(QuietButtonStyle(rest: 0.85))
            .accessibilityLabel(lang.t("treasure.close"))
        }
        .fixedSize()
    }

    private func figure(_ caption: String, _ value: String) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(value).font(.system(size: 16, weight: .semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.96))
            Text(caption).font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
        }
    }
}

/// To-dos and music, between Asura and the sessions.
struct NotchExtrasView: View {
    static let cardFeatures: Set<NotchFeature> = [.todo, .music]

    /// Fixed for a set of features, so the panel never jumps while it is open.
    static func height(for features: Set<NotchFeature>) -> CGFloat {
        features.isDisjoint(with: cardFeatures) ? 0 : 124
    }

    var model: AppModel
    let sideInset: CGFloat

    private var extras: NotchExtras { model.extras }
    private var lang: LanguageManager { model.lang }
    private var features: Set<NotchFeature> { model.asura.features }

    var body: some View {
        if Self.height(for: features) > 0 {
            HStack(alignment: .top, spacing: 20) {
                if features.contains(.todo) { todoCard }
                if features.isSuperset(of: Self.cardFeatures) {
                    Rectangle().fill(.white.opacity(0.08)).frame(width: 1)
                }
                if features.contains(.music) { musicCard }
            }
            .padding(.vertical, 14)
            .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.08)).frame(height: 1) }
            .padding(.horizontal, sideInset)
            .frame(height: Self.height(for: features))
        }
    }

    // MARK: - To-do card

    private var todoCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(lang.t("extras.todo.title"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
                Spacer()
                Button {
                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.reminders") {
                        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                    }
                } label: {
                    Image(systemName: "arrow.up.forward")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .buttonStyle(QuietButtonStyle(rest: 0.5))
                .help(lang.t("extras.todo.open"))
                .accessibilityLabel(lang.t("extras.todo.open"))
            }

            if !extras.agenda.todoAccess {
                message(lang.t("extras.todo.needsAccess")) {
                    Button(lang.t("extras.allow")) { extras.agenda.requestAccess(to: .reminder) }.controlSize(.small)
                }
            } else if extras.agenda.todos.isEmpty {
                message(extras.agenda.todoError ?? lang.t("extras.todo.empty")) { EmptyView() }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 7) {
                        if let error = extras.agenda.todoError {
                            Text(error).font(.system(size: 10.5)).foregroundStyle(.orange)
                        }
                        ForEach(extras.agenda.todos) { todo in
                            Button { extras.agenda.toggle(todo) } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: todo.isDone ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 15))
                                        .foregroundStyle(todo.isDone ? NotchDesignPalette.Status.completed : .white.opacity(0.6))
                                    Text(todo.title)
                                        .font(.system(size: 13))
                                        .strikethrough(todo.isDone)
                                        .foregroundStyle(.white.opacity(todo.isDone ? 0.35 : 0.92))
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    if let due = todo.due, due < .now, !Calendar.current.isDateInToday(due) {
                                        Text(lang.t("extras.todo.late"))
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(NotchDesignPalette.Status.waitingAggregate)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(QuietButtonStyle(rest: 0.85))
                            .accessibilityAddTraits(todo.isDone ? .isSelected : [])
                        }
                    }
                }
                .scrollIndicators(.never)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Music card

    private var musicCard: some View {
        let playerColor: Color = extras.music.nowPlaying?.bundleID == MusicPlayer.spotifyBundleID ? .green : .pink
        return HStack(spacing: 14) {
            Group {
                if let artwork = extras.music.artwork {
                    Image(nsImage: artwork).resizable().scaledToFill()
                } else {
                    Rectangle().fill(.white.opacity(0.08)).overlay {
                        Image(systemName: "music.note")
                            .font(.system(size: 32, weight: .semibold))
                            .foregroundStyle(playerColor)
                    }
                }
            }
            .frame(width: 88, height: 88)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(extras.music.nowPlaying?.title ?? lang.t("extras.music.none"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(extras.music.error ?? extras.music.nowPlaying?.artist ?? lang.t("extras.music.hint"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(extras.music.error == nil ? .white.opacity(0.6) : .orange)
                    .lineLimit(extras.music.error == nil ? 1 : 2)
                Spacer(minLength: 0)
                HStack(spacing: 10) {
                    musicButton("backward.fill", "extras.music.previous", command: "previous track")
                    musicButton(
                        extras.music.nowPlaying?.isPlaying == true ? "pause.fill" : "play.fill",
                        "extras.music.playPause", command: "playpause", isMain: true
                    )
                    musicButton("forward.fill", "extras.music.next", command: "next track")
                }
                .padding(.leading, -7)
            }
            .padding(.vertical, 1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            if model.asura.swipesSongs {
                SongSwipeArea { command in
                    if model.hapticFeedbackEnabled {
                        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    }
                    extras.music.send(command)
                }
            }
        }
        .background(alignment: .topLeading) {
            if model.asura.musicGlows, let track = extras.music.nowPlaying {
                let color = extras.music.artwork == nil ? playerColor : extras.music.artworkColor ?? .white
                // Fades out long before its edge, so it reads as light and not as a box.
                RadialGradient(
                    stops: [(0, 0.38), (0.2, 0.26), (0.4, 0.14), (0.6, 0.06), (0.8, 0.015), (1, 0)].map {
                        Gradient.Stop(color: color.opacity($0.1), location: $0.0)
                    },
                    center: .center, startRadius: 0, endRadius: 210
                )
                .frame(width: 420, height: 420)
                .offset(x: 44 - 210, y: 44 - 210)
                .opacity(track.isPlaying ? 1 : 0.5)
                .animation(.easeInOut(duration: 0.6), value: track.isPlaying)
                .allowsHitTesting(false)
            }
        }
    }

    private func musicButton(_ icon: String, _ key: String, command: String, isMain: Bool = false) -> some View {
        Button { extras.music.send(command) } label: {
            Image(systemName: icon)
                .font(.system(size: isMain ? 22 : 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(QuietButtonStyle(rest: isMain ? 0.92 : 0.65))
        .help(lang.t(key))
        .accessibilityLabel(lang.t(key))
    }

    private func message<Action: View>(_ text: String, @ViewBuilder action: () -> Action) -> some View {
        VStack(spacing: 6) {
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.5))
                .multilineTextAlignment(.center)
            action()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A button without a frame. It lights up under the pointer and gives way when pressed.
struct QuietButtonStyle: ButtonStyle {
    /// How bright it is without the pointer.
    let rest: Double
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.8 : isHovered ? 1 : rest)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.15), value: isHovered)
            .onHover { isHovered = $0 }
    }
}

/// White symbol on a coloured tile, as in System Settings.
struct ColorIcon: View {
    let systemName: String
    let color: Color
    var size: CGFloat = 22

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.52, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(color.gradient))
            .accessibilityHidden(true)
    }
}

/// Asura's face in the closed notch, with the focus ring.
struct AsuraFaceBadge: View {
    let mood: AsuraMood
    let size: CGFloat
    let animated: Bool
    let focus: FocusTimer?

    var body: some View {
        AsuraView(mood: mood, style: .face, size: focus == nil ? size : size - 8, animated: animated)
            .frame(width: size, height: size)
            .overlay {
                if let focus {
                    TimelineView(.periodic(from: focus.start, by: 10)) { context in
                        let left = focus.end.timeIntervalSince(context.date) / focus.end.timeIntervalSince(focus.start)
                        ZStack {
                            Circle().stroke(.white.opacity(0.14), lineWidth: 2)
                            Circle()
                                .trim(from: 0, to: min(max(left, 0), 1))
                                .stroke(focus.isBreak ? Color.green : .orange, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                        }
                        .padding(1)
                    }
                }
            }
    }
}
