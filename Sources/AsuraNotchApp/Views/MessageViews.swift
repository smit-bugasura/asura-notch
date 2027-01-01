import AsuraNotchCore
import SwiftUI

/// Claude's own list: done, at work on it, still to do.
struct GoalsView: View {
    let goals: [ClaudeLog.Goal]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(goals) { goal in
                HStack(spacing: 11) {
                    Group {
                        switch goal.status {
                        case .done:
                            DoneMark()
                        case .current:
                            Circle().stroke(NotchDesignPalette.Status.running.opacity(0.3), lineWidth: 2)
                                .overlay {
                                    Circle().trim(from: 0, to: 0.28)
                                        .stroke(NotchDesignPalette.Status.running, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                                        .rotationEffect(.degrees(-90))
                                }
                                .padding(1)
                        case .open:
                            Circle().strokeBorder(.white.opacity(0.36), lineWidth: 1.5)
                        }
                    }
                    .frame(width: 18, height: 18)
                    Text(goal.title)
                        .font(.system(size: 13, weight: goal.status == .current ? .semibold : .regular))
                        .foregroundStyle(.white.opacity([.done: 0.42, .current: 1, .open: 0.82][goal.status] ?? 1))
                        .lineLimit(2)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(goal.status == .current ? .isSelected : [])
            }
        }
    }
}

struct DoneMark: View {
    var body: some View {
        Circle().fill(NotchDesignPalette.Status.completed.opacity(0.3))
            .overlay {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundStyle(NotchDesignPalette.Status.completed)
            }
            .frame(width: 18, height: 18)
    }
}

/// Writes to a session, or shows the message that is on its way.
struct MessageBox: View {
    let session: AgentSession
    let model: AppModel
    let onSend: (String) -> Void

    var body: some View {
        let messages = model.extras.messages
        if let message = messages.messages[session.id] {
            VStack(alignment: .trailing, spacing: 10) {
                Text(message.text)
                    .font(.system(size: 13))
                    .foregroundStyle(.white)
                    .lineLimit(6)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(
                        NotchDesignPalette.Status.running.opacity(0.36),
                        in: UnevenRoundedRectangle(
                            topLeadingRadius: 17, bottomLeadingRadius: 17, bottomTrailingRadius: 5, topTrailingRadius: 17, style: .continuous
                        )
                    )
                    .padding(.leading, 60)
                HStack(spacing: 14) {
                    Group {
                        if let error = message.error {
                            Text(error).foregroundStyle(.orange)
                        } else if let date = message.sendsAt {
                            Text(model.lang.t("message.waits", FuseView.time(date))).foregroundStyle(NotchDesignPalette.Status.waitingAggregate)
                        } else {
                            Text(model.lang.t("message.sending")).foregroundStyle(.white.opacity(0.5))
                        }
                    }
                    .lineLimit(2)
                    Spacer(minLength: 8)
                    if message.error != nil {
                        Button(model.lang.t("message.again")) { messages.sendNow(session) }.buttonStyle(QuietButtonStyle(rest: 0.85))
                    }
                    if message.error != nil || message.sendsAt != nil {
                        Button(model.lang.t("message.edit")) { messages.edit(session.id) }.buttonStyle(QuietButtonStyle(rest: 0.6))
                        Button(model.lang.t("message.cancel")) { messages.cancel(session.id) }.buttonStyle(QuietButtonStyle(rest: 0.6))
                    }
                }
                .font(.system(size: 12.5))
                .foregroundStyle(.white)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            let draft = (messages.drafts[session.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let send = { if !draft.isEmpty { onSend(draft) } }
            HStack(spacing: 8) {
                ReplyTextField(
                    placeholder: messages.blockedUntil(session).map { model.lang.t("message.placeholder.waits", FuseView.time($0)) }
                        ?? model.lang.t("completion.replyPlaceholder", session.completionReplyRecipientName),
                    text: Binding(get: { messages.drafts[session.id] ?? "" }, set: { messages.drafts[session.id] = $0 }),
                    onSubmit: send
                )
                .frame(height: 22)
                Button(action: send) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(draft.isEmpty ? .white.opacity(0.4) : .black)
                        .frame(width: 28, height: 28)
                        .background(.white.opacity(draft.isEmpty ? 0.12 : 1), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(draft.isEmpty)
                .accessibilityLabel(model.lang.t("message.send"))
            }
            .padding(.leading, 16)
            .padding(.trailing, 4)
            .frame(height: NotchShape.contentRadius * 2)
            .background(.white.opacity(0.1), in: Capsule(style: .circular))
        }
    }
}

/// Light at the bottom edge of a card: you see the colour before you read a word.
struct EdgeGlow: View {
    let color: Color
    /// Good news goes by itself; a request keeps its light.
    let fades: Bool
    @State private var isLit = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .bottom) {
            // Ends right at the sides, so no edge shows.
            EllipticalGradient(
                colors: [color.opacity(0.48), color.opacity(0.16), color.opacity(0)], center: .bottom, startRadiusFraction: 0, endRadiusFraction: 0.5
            )
            .frame(height: 130)
            LinearGradient(colors: [color.opacity(0), color, color.opacity(0)], startPoint: .leading, endPoint: .trailing)
                .frame(height: 2)
        }
        .padding(.horizontal, 44)
        .opacity(isLit ? 1 : 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.5)) { isLit = true }
            guard fades, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            withAnimation(.easeOut(duration: 0.8)) { isLit = false }
        }
    }
}

/// How the limit was used, and where it goes at this pace.
struct LimitCurve: View {
    static let height: CGFloat = 262

    let fuse: LimitFuse
    let points: [UsageHistory.Point]
    let now: Date
    let lang: LanguageManager

    private static let amber = NotchDesignPalette.Status.waitingAggregate

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(lang.t("fuse.runsOut", FuseView.time(fuse.runsOutAt, from: now)))
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(lang.t("fuse.early", Duration.seconds(fuse.resetsAt.timeIntervalSince(fuse.runsOutAt))
                        .formatted(.units(allowed: [.days, .hours, .minutes], width: .wide, maximumUnitCount: 2))))
                }
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(fuse.name(in: lang))
                    Text(lang.t("fuse.used", Int(fuse.limit.percent.rounded())))
                }
            }
            .font(.system(size: 12.5).monospacedDigit())
            .foregroundStyle(.white.opacity(0.55))
            .lineLimit(1)
            .frame(height: 46)
            .padding(.bottom, 10)

            GeometryReader { geometry in
                let size = geometry.size
                let top: CGFloat = 20, bottom = size.height - 20
                let place = { (date: Date, percent: Double) in
                    CGPoint(x: size.width * fuse.position(of: date), y: bottom - (bottom - top) * min(1, percent / 100))
                }
                let here = place(now, fuse.limit.percent), out = place(fuse.runsOutAt, 100)
                let line = Path { path in
                    path.move(to: place(fuse.startedAt, 0))
                    for point in points where point.date < now { path.addLine(to: place(point.date, point.percent)) }
                    path.addLine(to: here)
                }
                ZStack(alignment: .topLeading) {
                    ForEach([top, bottom], id: \.self) { y in
                        Rectangle().fill(.white.opacity(y == top ? 0.24 : 0.14)).frame(height: 1).offset(y: y)
                    }
                    Path { path in
                        path.addPath(line)
                        path.addLine(to: CGPoint(x: here.x, y: bottom))
                        path.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [Self.amber.opacity(0.32), Self.amber.opacity(0)], startPoint: .top, endPoint: .bottom))
                    line.stroke(Self.amber, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    Path { $0.move(to: here); $0.addLine(to: out) }
                        .stroke(Self.amber, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [0.1, 7]))
                    Path { $0.move(to: out); $0.addLine(to: CGPoint(x: out.x, y: bottom)) }.stroke(Self.amber.opacity(0.35), lineWidth: 1)
                    Circle().fill(Self.amber).frame(width: 10, height: 10)
                        .background { Circle().fill(Self.amber.opacity(0.28)).frame(width: 22, height: 22) }
                        .position(out)
                    Circle().fill(.white).frame(width: 10, height: 10).position(here)
                    Text(lang.t("fuse.limit")).offset(y: 2)
                    Text(lang.t("fuse.now")).fontWeight(.semibold).foregroundStyle(.white)
                        .fixedSize().position(x: max(16, here.x), y: here.y - 17)

                    // The times leave before they touch each other; where it runs out always stays.
                    let isNowClear = here.x > 75 && out.x - here.x > 75
                    Text(FuseView.time(fuse.startedAt, from: now)).offset(y: bottom + 5)
                    if isNowClear { Text(FuseView.time(now, from: now)).fixedSize().position(x: here.x, y: bottom + 12) }
                    if size.width - out.x > 110 {
                        Text(FuseView.time(fuse.resetsAt, from: now)).frame(width: size.width, alignment: .trailing).offset(y: bottom + 5)
                    }
                    Text(FuseView.time(fuse.runsOutAt, from: now)).foregroundStyle(Self.amber)
                        .fixedSize().position(x: min(out.x, size.width - 30), y: bottom + 12)
                }
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(.white.opacity(0.5))
                .lineLimit(1)
            }
        }
        .padding(.bottom, 10)
        .frame(height: Self.height)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
