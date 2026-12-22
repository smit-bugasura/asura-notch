import AsuraNotchCore
import SwiftUI

/// The lines a request would add and remove. Long lines wrap instead of being cut,
/// because the user decides from what is shown here.
struct FileChangeView: View {
    let change: FileChange
    let lang: LanguageManager

    private static let addedTint = Color(red: 0.36, green: 0.86, blue: 0.5)
    private static let removedTint = Color(red: 1, green: 0.45, blue: 0.45)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                let path = change.path as NSString
                Image(systemName: "doc.text")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.5))
                Text(path.lastPathComponent)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .layoutPriority(1)
                Text((path.deletingLastPathComponent as NSString).abbreviatingWithTildeInPath)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.4))
                    .truncationMode(.head)
                Spacer(minLength: 8)
                Text("+\(change.addedCount)").foregroundStyle(Self.addedTint)
                Text("−\(change.removedCount)").foregroundStyle(Self.removedTint)
            }
            .font(.system(size: 11.5, weight: .bold, design: .rounded).monospacedDigit())
            .lineLimit(1)
            .help(change.path)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            if change.replacesUnknownFile { note("diff.replacesFile") }

            AutoHeightScrollView(maxHeight: 240) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(change.lines.indices, id: \.self) { row(change.lines[$0]) }
                }
                .padding(.vertical, 4)
            }
            .background(.black.opacity(0.28))

            if change.hiddenCount > 0 { note("diff.hidden", change.hiddenCount) }
        }
        .background(.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.08)))
    }

    private func note(_ key: String, _ arguments: any CVarArg...) -> some View {
        Label(arguments.isEmpty ? lang.t(key) : lang.t(key, change.hiddenCount), systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.orange)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
    }

    @ViewBuilder
    private func row(_ line: DiffLine) -> some View {
        if line.kind == .gap {
            Text("⋯")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white.opacity(0.35))
                .padding(.leading, 11)
                .padding(.vertical, 2)
        } else {
            let tint: Color? = line.kind == .added ? Self.addedTint : (line.kind == .removed ? Self.removedTint : nil)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(line.kind == .added ? "+" : (line.kind == .removed ? "−" : " "))
                    .foregroundStyle(tint ?? .clear)
                    .frame(width: 9)
                Text(line.text.isEmpty ? " " : line.text)
                    .foregroundStyle(tint == nil ? .white.opacity(0.5) : .white.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
            .fontDesign(.monospaced)
            .padding(.horizontal, 11)
            .padding(.vertical, 1.5)
            .background(tint?.opacity(0.15) ?? .clear)
        }
    }
}

/// A button title with its shortcut. The keys light up once they work.
struct KeyedLabel: View {
    let title: String
    let key: String?
    let isArmed: Bool

    var body: some View {
        HStack(spacing: 7) {
            Text(title)
            if let key {
                Text(key)
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .opacity(isArmed ? 0.72 : 0.28)
                    .animation(.easeOut(duration: 0.25), value: isArmed)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// Commands an agent left running, under their session.
struct BackgroundTasksView: View {
    let tasks: [BackgroundTask]
    let extras: NotchExtras
    let lang: LanguageManager
    @State private var confirming: String?

    static func height(for count: Int) -> CGFloat {
        count == 0 ? 0 : CGFloat(count) * 34 + 8
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(tasks) { task in
                let isStopping = extras.stoppingTasks.contains(task.id)
                HStack(spacing: 8) {
                    Circle().fill(isStopping ? Color.orange : .green).frame(width: 7, height: 7)
                    Text(task.command.split(separator: "\n").joined(separator: " "))
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .fontDesign(.monospaced)
                        .foregroundStyle(.white.opacity(0.82))
                        .truncationMode(.tail)
                    if let port = task.port {
                        Text(verbatim: ":\(port)")
                            .font(.system(size: 10.5, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.cyan)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(.cyan.opacity(0.14), in: Capsule())
                    }
                    Spacer(minLength: 8)
                    Text(task.started, style: .relative)
                        .font(.system(size: 10.5, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.42))
                        .fixedSize()
                    button(lang.t(task.port == nil ? "tasks.background.log" : "tasks.background.open"), tint: .white) {
                        extras.open(task)
                    }
                    button(
                        lang.t(isStopping ? "tasks.background.stopping" : (confirming == task.id ? "tasks.background.confirm" : "tasks.background.stop")),
                        tint: .red
                    ) {
                        if confirming == task.id {
                            confirming = nil
                            extras.stop(task)
                        } else {
                            confirming = task.id
                        }
                    }
                    .disabled(isStopping)
                }
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .help(task.command)
            }
            if let error = extras.taskError {
                Text(error).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.orange)
            }
        }
        // An unanswered "Stop now?" goes away by itself.
        .task(id: confirming) {
            guard confirming != nil, (try? await Task.sleep(for: .seconds(4))) != nil else { return }
            confirming = nil
        }
    }

    private func button(_ title: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .foregroundStyle(tint.opacity(0.9))
                .fixedSize()
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(tint.opacity(0.14), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Drops out of the closed notch for a moment. It never takes clicks or the keyboard.
struct UsageAlertBanner: View {
    static let width: CGFloat = 400
    static let height: CGFloat = 74
    static let duration: Duration = .seconds(8)

    let alert: UsageAlert
    let model: AppModel
    let notchHeight: CGFloat

    private var tint: Color {
        switch alert.kind {
        case .level: .orange
        case .usedUp: .red
        case .reset: .green
        }
    }

    var body: some View {
        let lang = model.lang
        // Agents say "5h" and "7d"; anything else is shown as it is.
        let limit = ["5h", "7d"].contains(alert.label) ? lang.t("usage.limit.\(alert.label)") : alert.label
        HStack(spacing: 14) {
            if model.asura.isEnabled {
                let mood: AsuraMood = alert.kind == .level ? .tired : (alert.kind == .usedUp ? .fail : .done)
                AsuraView(mood: mood, style: .body, size: 60, art: model.asura.art(for: mood), animated: model.asura.isAnimated)
            } else {
                ColorIcon(systemName: alert.kind == .reset ? "checkmark" : "gauge.with.dots.needle.67percent", color: tint, size: 38)
            }
            VStack(alignment: .leading, spacing: 6) {
                switch alert.kind {
                case .level: Text(lang.t("usage.alert.level", alert.agent, Int(alert.percent.rounded())))
                case .usedUp: Text(lang.t("usage.alert.usedUp", alert.agent))
                case .reset: Text(lang.t("usage.alert.reset", alert.agent))
                }
                Capsule()
                    .fill(.white.opacity(0.14))
                    .frame(height: 5)
                    .overlay(alignment: .leading) {
                        GeometryReader { geometry in
                            Capsule().fill(tint.gradient)
                                .frame(width: geometry.size.width * (alert.kind == .reset ? 1 : min(1, alert.percent / 100)))
                        }
                    }
                HStack(spacing: 4) {
                    Text(limit)
                    if let resetsAt = alert.resetsAt, resetsAt > .now {
                        Text("·")
                        Text(lang.t("usage.alert.resetsIn", Duration.seconds(resetsAt.timeIntervalSinceNow).formatted(
                            .units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 2)
                        )))
                    }
                }
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.55))
            }
            .font(.system(size: 14.5, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .lineLimit(1)
        }
        .padding(.leading, 18)
        .padding(.trailing, 24)
        .frame(width: Self.width, height: Self.height)
        .padding(.top, notchHeight)
        .background(UnevenRoundedRectangle(bottomLeadingRadius: 26, bottomTrailingRadius: 26, style: .continuous).fill(.black))
        .accessibilityElement(children: .combine)
    }
}
