import AppKit
import AsuraNotchCore
import SwiftUI

/// One session on two lines: its task, then what is going on.
/// The notch and its preview in Settings both draw it.
struct SessionLine<Trailing: View>: View {
    let title: String
    let project: String
    let detail: String?
    var detailColor: Color?
    /// Takes the place of the detail.
    var warning: String?
    /// Where the work happens, on a row that is open.
    var place: Place?
    /// How full the chat's memory is, from 0 to 1.
    var memory: Double?
    let projectColor: Color?
    var projectPicture: ProjectPicture?
    let phase: SessionPhase
    var isIdle = false
    /// One line instead of two.
    var isShort = false
    var indicator: NotchSessionStateIndicator = .glyph
    var isAnimated = false
    @ViewBuilder let trailing: Trailing

    struct Place {
        let branch: String?
        let pullRequest: ClaudeLog.PullRequest?
        /// How much Claude may do without asking.
        let permission: String?
    }

    static var height: CGFloat { 52 }
    static var shortHeight: CGFloat { 34 }

    private var tint: Color { NotchDesignPalette.Status.tint(for: phase) }

    var body: some View {
        HStack(spacing: 12) {
            // The same width either way, so all titles line up.
            tile.frame(width: 32)
            Group {
                if isShort {
                    let shortTitle = Text(title).font(.system(size: 13)).foregroundStyle(.white.opacity(0.7))
                    // The project's name leaves before the title is cut; its icon stays.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            shortTitle.fixedSize()
                            Text(project).font(.system(size: 12)).foregroundStyle(.white.opacity(0.36)).fixedSize()
                        }
                        shortTitle
                    }
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(indicator == .tint && !isIdle ? tint : .white.opacity(isIdle ? 0.62 : 0.96))
                        HStack(spacing: 7) {
                            Text(project)
                                .foregroundStyle(.white.opacity(isIdle ? 0.4 : 0.62))
                                .layoutPriority(1)
                            if let branch = place?.branch {
                                Text("\(Image(systemName: "arrow.triangle.branch")) \(branch)")
                                    .foregroundStyle(.white.opacity(0.5))
                                    .truncationMode(.middle)
                            }
                            if let pullRequest = place?.pullRequest {
                                Link(destination: pullRequest.url) {
                                    Text("#\(String(pullRequest.number)) \(Image(systemName: "arrow.up.forward"))")
                                        .foregroundStyle(NotchDesignPalette.Status.running)
                                }
                                .help(pullRequest.url.absoluteString)
                                .layoutPriority(1)
                            }
                            if let permission = place?.permission {
                                Text(permission).foregroundStyle(.white.opacity(0.5))
                            }
                            if let warning {
                                Text("\(Image(systemName: "exclamationmark.triangle.fill")) \(warning)").foregroundStyle(.orange)
                            } else if let detail {
                                Text(detail).foregroundStyle(detailColor ?? .white.opacity(isIdle ? 0.36 : 0.5))
                            }
                        }
                        .font(.system(size: 12))
                    }
                }
            }
            .lineLimit(1)
            Spacer(minLength: 12)
            trailing
        }
        .frame(height: isShort ? Self.shortHeight : Self.height)
        .overlay(alignment: .leading) {
            if indicator == .bar {
                Capsule().fill(tint.opacity(isIdle ? 0.3 : 1)).frame(width: 3, height: isShort ? 16 : 26).offset(x: -8)
            }
        }
    }

    /// The project, with the state on the corner like a presence badge.
    private var tile: some View {
        let hasBadge = !isIdle && (indicator == .glyph || indicator == .animatedDot)
        let badgeSize: CGFloat = indicator == .glyph ? 14 : 9
        return ProjectTile(project: project, color: projectColor, picture: projectPicture, isIdle: isIdle, size: isShort ? 20 : 32)
            .overlay(alignment: .bottomTrailing) {
                if hasBadge {
                    // Cuts a gap around the badge, so it also reads on Glass.
                    Circle().frame(width: badgeSize + 4, height: badgeSize + 4).offset(x: 5, y: 5).blendMode(.destinationOut)
                }
            }
            .compositingGroup()
            .overlay {
                if let memory, !isShort {
                    let isNearlyFull = memory >= SessionLogs.nearlyFull
                    let ring = RoundedRectangle(cornerRadius: 12, style: .continuous)
                    ZStack {
                        ring.stroke(.white.opacity(0.15), lineWidth: 2)
                        AroundTile(radius: 12)
                            .trim(from: 0, to: memory)
                            .stroke(
                                isNearlyFull ? NotchDesignPalette.Status.waitingAggregate : .white.opacity(0.62),
                                style: StrokeStyle(lineWidth: 2, lineCap: .round)
                            )
                            .animation(.smooth, value: memory)
                    }
                    .frame(width: 39, height: 39)
                    .opacity(isIdle ? 0.5 : 1)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if hasBadge { badge.frame(width: badgeSize, height: badgeSize).offset(x: 3, y: 3) }
            }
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
        } else if isAnimated, phase == .running || phase.requiresAttention {
            PulsingTile(color: tint, radius: 4.5)
        } else {
            Circle().fill(tint)
        }
    }
}

/// A rounded square whose line starts at the top in the middle, like a clock.
private struct AroundTile: Shape {
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let corners = [
            CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.minY),
        ]
        let top = CGPoint(x: rect.midX, y: rect.minY)
        return Path { path in
            path.move(to: top)
            for index in corners.indices {
                path.addArc(tangent1End: corners[index], tangent2End: index < 3 ? corners[index + 1] : top, radius: radius)
            }
            path.addLine(to: top)
        }
    }
}

/// A project's own icon, or else its initial on a tile in its colour.
struct ProjectTile: View {
    let project: String
    let color: Color?
    var picture: ProjectPicture?
    var isIdle = false
    var size: CGFloat = 32

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
        Group {
            if let picture {
                shape
                    .fill(.white.opacity(picture.isDark && !picture.coversTile ? 0.92 : 0.1))
                    .overlay {
                        Image(decorative: picture.image, scale: 1)
                            .resizable()
                            .interpolation(.high)
                            // A little larger than the tile, so no soft edge of the icon shows.
                            .padding(picture.coversTile ? -size * 0.02 : size * 0.16)
                    }
            } else {
                shape
                    .fill(LinearGradient(
                        colors: [0.62, 0.36].map((color ?? .white).opacity), startPoint: .top, endPoint: .bottom
                    ))
                    .overlay {
                        Text(project.first { $0.isLetter || $0.isNumber }.map { String($0).uppercased() } ?? "·")
                            .font(.system(size: size * 0.47, weight: .semibold))
                            .foregroundStyle(.white)
                    }
            }
        }
        .clipShape(shape)
        // Keeps the shape of icons that are black at the edge.
        .overlay { shape.strokeBorder(.white.opacity(0.12), lineWidth: 0.5) }
        .opacity(isIdle ? 0.5 : 1)
        .frame(width: size, height: size)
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
