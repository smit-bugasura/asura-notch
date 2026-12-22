import AppKit
import SwiftUI

/// Timer, next meeting, recap, to-dos and music, between Asura and the sessions.
struct IslandExtrasView: View {
    static let chipFeatures: Set<IslandFeature> = [.focus, .meeting, .recap]
    static let cardFeatures: Set<IslandFeature> = [.todo, .music]
    private static let chipHeight: CGFloat = 32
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

    // MARK: - Chips

    private var focusChip: some View {
        Button {
            extras.focus == nil ? extras.startFocus() : extras.stopFocus()
        } label: {
            chip(icon: extras.focus == nil ? "play.fill" : (extras.focus?.isBreak == true ? "cup.and.saucer.fill" : "stop.fill"), tint: .orange) {
                if let focus = extras.focus {
                    HStack(spacing: 4) {
                        Text(lang.t(focus.isBreak ? "extras.focus.break" : "extras.focus.running"))
                        Text(timerInterval: focus.start...focus.end, countsDown: true).monospacedDigit()
                    }
                } else {
                    Text(lang.t("extras.focus.start", model.asura.focusMinutes))
                }
            }
        }
        .buttonStyle(.plain)
        .help(lang.t(extras.focus == nil ? "extras.focus.startHelp" : "extras.focus.stopHelp"))
    }

    @ViewBuilder
    private var meetingChip: some View {
        if !extras.calendarAccess {
            Button { extras.requestAccess(to: .event) } label: {
                chip(icon: "calendar", tint: .blue) { Text(lang.t("extras.allow.calendar")) }
            }
            .buttonStyle(.plain)
        } else if let meeting = extras.meeting {
            let minutes = max(1, Int((meeting.start.timeIntervalSince(extras.clock) / 60).rounded(.up)))
            chip(icon: "calendar", tint: .blue) {
                Text(minutes < 60
                    ? lang.t("extras.meeting.in", meeting.title, minutes)
                    : "\(meeting.title) · \(meeting.start.formatted(date: .omitted, time: .shortened))")
            }
            .help(meeting.title)
        } else {
            chip(icon: "calendar", tint: .blue) { Text(lang.t("extras.meeting.none")) }
        }
    }

    private var recapChip: some View {
        let today = extras.today
        return chip(icon: "checkmark.seal.fill", tint: .green) {
            Text(lang.t(
                "extras.recap.line",
                today.finished,
                Duration.seconds(today.seconds).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
            ))
        }
        .help(lang.t("extras.recap.help"))
    }

    private func chip<Label: View>(icon: String, tint: Color, @ViewBuilder label: () -> Label) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(tint)
            label()
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .foregroundStyle(V6Palette.paper.opacity(0.85))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Capsule().fill(.white.opacity(0.06)))
        .contentShape(Capsule())
    }

    // MARK: - To-do card

    private var todoCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(lang.t("extras.todo.title"))
                    .font(.system(size: 12, weight: .bold, design: .rounded))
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
                                        .font(.system(size: 13))
                                        .foregroundStyle(todo.isDone ? .green : .white.opacity(0.45))
                                    Text(todo.title)
                                        .font(.system(size: 12, weight: .medium))
                                        .strikethrough(todo.isDone)
                                        .foregroundStyle(V6Palette.paper.opacity(todo.isDone ? 0.4 : 0.9))
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    if let due = todo.due, due < .now, !Calendar.current.isDateInToday(due) {
                                        Text(lang.t("extras.todo.late"))
                                            .font(.system(size: 9.5, weight: .bold))
                                            .foregroundStyle(.orange)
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
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Image(systemName: "music.note")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(LinearGradient(
                                colors: extras.nowPlaying?.bundleID == IslandExtras.spotifyBundleID ? [.green, .teal] : [.pink, .orange],
                                startPoint: .topLeading, endPoint: .bottomTrailing
                            ))
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text(extras.nowPlaying?.title ?? lang.t("extras.music.none"))
                        .font(.system(size: 12.5, weight: .bold, design: .rounded))
                        .foregroundStyle(V6Palette.paper)
                    Text(extras.nowPlaying?.artist ?? lang.t("extras.music.hint"))
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.5))
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            if let error = extras.musicError {
                Text(error).font(.system(size: 10)).foregroundStyle(.orange).lineLimit(2)
            }
            Spacer(minLength: 0)
            HStack(spacing: 26) {
                musicButton("backward.fill", "extras.music.previous", command: "previous track")
                musicButton(
                    extras.nowPlaying?.isPlaying == true ? "pause.fill" : "play.fill",
                    "extras.music.playPause", command: "playpause"
                )
                musicButton("forward.fill", "extras.music.next", command: "next track")
            }
            .frame(maxWidth: .infinity)
        }
        .modifier(CardStyle())
    }

    private func musicButton(_ icon: String, _ key: String, command: String) -> some View {
        Button { extras.music(command) } label: {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(V6Palette.paper)
                .frame(width: 28, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
                .padding(11)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(.white.opacity(0.055)))
        }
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
