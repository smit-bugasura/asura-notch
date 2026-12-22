import AppKit
import SwiftUI

/// Timer, next meeting, recap, to-dos and music, between Asura and the sessions.
struct IslandExtrasView: View {
    static let chipFeatures: Set<IslandFeature> = [.focus, .meeting, .recap]
    static let cardFeatures: Set<IslandFeature> = [.todo, .music]
    private static let chipHeight: CGFloat = 54
    private static let cardHeight: CGFloat = 124

    /// Fixed for a set of features, so the panel never jumps while it is open.
    static func height(for features: Set<IslandFeature>) -> CGFloat {
        let chips = features.isDisjoint(with: chipFeatures) ? 0 : chipHeight + 8
        let cards = features.isDisjoint(with: cardFeatures) ? 0 : cardHeight + 8
        return chips + cards == 0 ? 0 : chips + cards + 8
    }

    var model: AppModel
    let sideInset: CGFloat

    private var extras: IslandExtras { model.extras }
    private var lang: LanguageManager { model.lang }
    private var features: Set<IslandFeature> { model.asura.features }

    var body: some View {
        if Self.height(for: features) > 0 {
            VStack(spacing: 8) {
                if !features.isDisjoint(with: Self.chipFeatures) {
                    HStack(spacing: 8) {
                        if features.contains(.focus) { focusChip }
                        if features.contains(.meeting) { meetingChip }
                        if features.contains(.recap) { recapChip }
                    }
                    .frame(height: Self.chipHeight)
                }
                if !features.isDisjoint(with: Self.cardFeatures) {
                    HStack(spacing: 8) {
                        if features.contains(.todo) { todoCard }
                        if features.contains(.music) { musicCard }
                    }
                    .frame(height: Self.cardHeight)
                }
            }
            .padding(.vertical, 8)
            .padding(.horizontal, sideInset)
            .frame(height: Self.height(for: features))
        }
    }

    // MARK: - Tiles

    private var focusChip: some View {
        Button {
            extras.focus == nil ? extras.startFocus() : extras.stopFocus()
        } label: {
            if let focus = extras.focus {
                tile(
                    icon: focus.isBreak ? "cup.and.saucer.fill" : "stop.fill",
                    color: focus.isBreak ? .green : .red,
                    caption: lang.t(focus.isBreak ? "extras.focus.break" : "extras.focus.running")
                ) {
                    Text(timerInterval: focus.start...focus.end, countsDown: true).monospacedDigit()
                }
            } else {
                tile(icon: "play.fill", color: .red, caption: lang.t("extras.feature.focus")) {
                    Text(lang.t("extras.settings.minutes", model.asura.focusMinutes))
                }
            }
        }
        .buttonStyle(PressableStyle())
        .help(lang.t(extras.focus == nil ? "extras.focus.startHelp" : "extras.focus.stopHelp"))
    }

    @ViewBuilder
    private var meetingChip: some View {
        if !extras.calendarAccess {
            Button { extras.requestAccess(to: .event) } label: {
                tile(icon: "calendar", color: .blue, caption: lang.t("extras.feature.meeting")) {
                    Text(lang.t("extras.allow.calendar"))
                }
            }
            .buttonStyle(PressableStyle())
        } else if let meeting = extras.meeting {
            let minutes = max(1, Int((meeting.start.timeIntervalSince(extras.clock) / 60).rounded(.up)))
            tile(
                icon: "calendar",
                color: minutes <= 5 ? .orange : .blue,
                caption: minutes < 60
                    ? lang.t("extras.meeting.in", minutes)
                    : meeting.start.formatted(date: .omitted, time: .shortened)
            ) {
                Text(meeting.title)
            }
            .help(meeting.title)
        } else {
            tile(icon: "calendar", color: .blue, caption: lang.t("extras.feature.meeting")) {
                Text(lang.t("extras.meeting.none"))
            }
        }
    }

    private var recapChip: some View {
        let today = extras.today
        return tile(icon: "checkmark", color: .green, caption: lang.t("extras.recap.today")) {
            Text(lang.t(
                "extras.recap.line",
                today.finished,
                Duration.seconds(today.seconds).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
            ))
        }
        .help(lang.t("extras.recap.help"))
    }

    private func tile<Value: View>(
        icon: String, color: Color, caption: String, @ViewBuilder value: () -> Value
    ) -> some View {
        HStack(spacing: 10) {
            ColorIcon(systemName: icon, color: color, size: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(caption)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.55))
                value()
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.white.opacity(0.06)))
        .contentShape(Rectangle())
    }

    // MARK: - To-do card

    private var todoCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(lang.t("extras.todo.title"))
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Spacer()
                Button {
                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.reminders") {
                        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                    }
                } label: {
                    Image(systemName: "arrow.up.forward.app")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.5))
                }
                .buttonStyle(.plain)
                .help(lang.t("extras.todo.open"))
                .accessibilityLabel(lang.t("extras.todo.open"))
            }

            if !extras.todoAccess {
                message(lang.t("extras.todo.needsAccess")) {
                    Button(lang.t("extras.allow")) { extras.requestAccess(to: .reminder) }.controlSize(.small)
                }
            } else if extras.todos.isEmpty {
                message(extras.todoError ?? lang.t("extras.todo.empty")) { EmptyView() }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 7) {
                        if let error = extras.todoError {
                            Text(error).font(.system(size: 10.5)).foregroundStyle(.orange)
                        }
                        ForEach(extras.todos) { todo in
                            Button { extras.toggle(todo) } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: todo.isDone ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(todo.isDone ? .green : .orange)
                                    Text(todo.title)
                                        .font(.system(size: 13, weight: .medium))
                                        .strikethrough(todo.isDone)
                                        .foregroundStyle(V6Palette.paper.opacity(todo.isDone ? 0.4 : 0.9))
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    if let due = todo.due, due < .now, !Calendar.current.isDateInToday(due) {
                                        Text(lang.t("extras.todo.late"))
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(.orange)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(.orange.opacity(0.18)))
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(todo.isDone ? .isSelected : [])
                        }
                    }
                }
                .scrollIndicators(.never)
            }
        }
        .modifier(CardStyle())
    }

    // MARK: - Music card

    private var musicCard: some View {
        HStack(spacing: 14) {
            Group {
                if let artwork = extras.artwork {
                    Image(nsImage: artwork).resizable().scaledToFill()
                } else {
                    LinearGradient(
                        colors: extras.nowPlaying?.bundleID == IslandExtras.spotifyBundleID ? [.green, .teal] : [.pink, .orange],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    )
                    .overlay {
                        Image(systemName: "music.note")
                            .font(.system(size: 34, weight: .bold))
                            .foregroundStyle(.white.opacity(0.95))
                    }
                }
            }
            .frame(width: 100, height: 100)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(extras.nowPlaying?.title ?? lang.t("extras.music.none"))
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(extras.musicError ?? extras.nowPlaying?.artist ?? lang.t("extras.music.hint"))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(extras.musicError == nil ? .white.opacity(0.6) : .orange)
                    .lineLimit(extras.musicError == nil ? 1 : 2)
                Spacer(minLength: 0)
                HStack(spacing: 10) {
                    musicButton("backward.fill", "extras.music.previous", command: "previous track")
                    musicButton(
                        extras.nowPlaying?.isPlaying == true ? "pause.fill" : "play.fill",
                        "extras.music.playPause", command: "playpause", isMain: true
                    )
                    musicButton("forward.fill", "extras.music.next", command: "next track")
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.vertical, 3)
        }
        .modifier(CardStyle())
    }

    private func musicButton(_ icon: String, _ key: String, command: String, isMain: Bool = false) -> some View {
        Button { extras.music(command) } label: {
            Image(systemName: icon)
                .font(.system(size: isMain ? 17 : 15, weight: .bold))
                .foregroundStyle(isMain ? .black : .white)
                .frame(width: 36, height: 36)
                .background(Circle().fill(.white.opacity(isMain ? 1 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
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

    private struct CardStyle: ViewModifier {
        func body(content: Content) -> some View {
            content
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.white.opacity(0.06)))
        }
    }
}

private struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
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

/// Asura's face in the closed notch, with the focus ring and project colour.
struct AsuraFaceBadge: View {
    let mood: AsuraMood
    let size: CGFloat
    let animated: Bool
    let projectColor: Color?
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
            .overlay(alignment: .bottomTrailing) {
                if let projectColor {
                    Circle()
                        .fill(projectColor)
                        .stroke(.black, lineWidth: 1.5)
                        .frame(width: 9, height: 9)
                }
            }
    }
}
