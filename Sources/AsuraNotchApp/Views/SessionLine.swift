import AppKit
import AsuraNotchCore
import SwiftUI

/// One session on two lines: its task, then what is going on.
/// The notch and its preview in Settings both draw it.
struct SessionLine<Trailing: View>: View {
    let title: String
    let project: String
    let detail: String?
    let projectColor: Color?
    let phase: SessionPhase
    var isIdle = false
    var indicator: NotchSessionStateIndicator = .glyph
    var isAnimated = false
    @ViewBuilder let trailing: Trailing

    private var tint: Color { NotchDesignPalette.Status.tint(for: phase) }

    var body: some View {
        HStack(spacing: 12) {
            tile
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(indicator == .tint && !isIdle ? tint : .white.opacity(isIdle ? 0.62 : 0.96))
                HStack(spacing: 7) {
                    Text(project)
                        .foregroundStyle(.white.opacity(isIdle ? 0.4 : 0.62))
                        .layoutPriority(1)
                    if let detail {
                        Text(detail).foregroundStyle(.white.opacity(isIdle ? 0.36 : 0.5))
                    }
                }
                .font(.system(size: 12))
            }
            .lineLimit(1)
            Spacer(minLength: 12)
            trailing
        }
        .frame(height: 52)
        .overlay(alignment: .leading) {
            if indicator == .bar {
                Capsule().fill(tint.opacity(isIdle ? 0.3 : 1)).frame(width: 3, height: 26).offset(x: -8)
            }
        }
    }

    /// The project's initial in its colour, with the state on the corner like a presence badge.
    private var tile: some View {
        let hasBadge = !isIdle && (indicator == .glyph || indicator == .animatedDot)
        let badgeSize: CGFloat = indicator == .glyph ? 14 : 9
        return RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill((projectColor ?? .white).opacity(isIdle ? 0.12 : 0.26))
            .overlay {
                Text(project.first { $0.isLetter || $0.isNumber }.map { String($0).uppercased() } ?? "·")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle((projectColor ?? .white).opacity(isIdle ? 0.55 : 0.95))
            }
            .overlay(alignment: .bottomTrailing) {
                if hasBadge {
                    // Cuts a gap around the badge, so it also reads on Glass.
                    Circle().frame(width: badgeSize + 4, height: badgeSize + 4).offset(x: 5, y: 5).blendMode(.destinationOut)
                }
            }
            .compositingGroup()
            .overlay(alignment: .bottomTrailing) {
                if hasBadge { badge.frame(width: badgeSize, height: badgeSize).offset(x: 3, y: 3) }
            }
            .frame(width: 32, height: 32)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var badge: some View {
        if indicator == .glyph {
            Circle().fill(tint).overlay {
                Image(systemName: phase == .running ? "ellipsis" : (phase == .completed ? "checkmark" : (phase == .waitingForAnswer ? "questionmark" : "exclamationmark")))
                    .font(.system(size: 8, weight: .heavy))
                    .foregroundStyle(.black.opacity(0.85))
            }
        } else if isAnimated, let interval = indicator.timelineInterval(presence: phase == .running ? .running : .active, isActionable: phase.requiresAttention) {
            TimelineView(.periodic(from: .now, by: interval)) { context in
                let pulse = (sin(context.date.timeIntervalSinceReferenceDate * 3.2) + 1) / 2
                Circle().fill(tint).opacity(0.55 + pulse * 0.45)
            }
        } else {
            Circle().fill(tint)
        }
    }
}

/// How many sessions wait, run or are done, as plain text.
struct SessionCounts: View {
    let counts: [(title: String, count: Int, tint: Color)]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            line(showsTitles: true)
            line(showsTitles: false)
        }
        .font(.system(size: 12.5).monospacedDigit())
        .foregroundStyle(.white.opacity(0.6))
        .lineLimit(1)
    }

    private func line(showsTitles: Bool) -> some View {
        HStack(spacing: 12) {
            ForEach(counts.indices.filter { counts[$0].count > 0 }, id: \.self) { index in
                HStack(spacing: 5) {
                    Circle().fill(counts[index].tint).frame(width: 6, height: 6)
                    Text(showsTitles ? "\(counts[index].count) \(counts[index].title)" : "\(counts[index].count)")
                }
                .help(counts[index].title)
            }
        }
    }
}

/// The blurred, darkened wallpaper that macOS uses for its own dark panels.
struct SmokedGlass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: .vibrantDark)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
