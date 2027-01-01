import AsuraNotchCore
import SwiftUI

/// The steps since the user's last message. Asura stands where the work is now.
struct TrailView: View {
    /// Steps of the same kind in a row are one stop.
    struct Stop: Identifiable, Equatable {
        enum Kind: String {
            case read, search, browse, edit, test, run, helper, other

            var icon: String {
                switch self {
                case .read: "book.fill"
                case .search: "magnifyingglass"
                case .browse: "globe"
                case .edit: "pencil"
                case .test: "checkmark.seal.fill"
                case .run: "terminal.fill"
                case .helper: "person.2.fill"
                case .other: "puzzlepiece.fill"
                }
            }
        }

        let id: String
        let kind: Kind
        let hasFailed: Bool
        var count = 1
        /// The different files or searches, in order.
        var subjects: [String]
    }

    let log: ClaudeLog
    let session: AgentSession
    let model: AppModel
    let now: Date
    @State private var cache = StopCache()

    /// Sorting the steps is slow, so the same steps are sorted once.
    @MainActor
    private final class StopCache {
        private var steps: [ClaudeLog.Step] = []
        private var stops: [Stop] = []

        func stops(for steps: [ClaudeLog.Step]) -> [Stop] {
            if steps != self.steps {
                self.steps = steps
                stops = TrailView.stops(for: steps)
            }
            return stops
        }
    }

    /// Only a new picture is decoded, not the same one on every redraw.
    private struct PromptPicture: View {
        let data: Data

        var body: some View {
            if let picture = NSImage(data: data) {
                Image(nsImage: picture)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 54, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .accessibilityHidden(true)
            }
        }
    }

    private static let red = Color(red: 1, green: 0.42, blue: 0.4)

    static func stops(for steps: [ClaudeLog.Step]) -> [Stop] {
        var stops: [Stop] = []
        for step in steps where !step.isRunning {
            let tool = step.tool.lowercased()
            let kind: Stop.Kind = if ["edit", "write", "multiedit", "notebookedit"].contains(tool) {
                .edit
            } else if ["agent", "task", "workflow"].contains(tool) || tool.contains("delegate") {
                .helper
            } else if ["browser", "chrome", "webfetch", "navigate"].contains(where: tool.contains) {
                .browse
            } else {
                switch AsuraMood(toolName: step.tool, input: step.command) {
                case .read: .read
                case .search: .search
                case .test: .test
                case .run: .run
                default: .other
                }
            }
            // Only the last part of a name like `mcp__server__get_menu` says something.
            let subject = step.subject ?? (kind == .other
                ? tool.split(separator: "__").last.map { String($0).replacing("_", with: " ") } : nil)
            if let last = stops.last, last.kind == kind, !last.hasFailed, !step.hasFailed {
                stops[stops.count - 1].count += 1
                if let subject, !last.subjects.contains(subject) { stops[stops.count - 1].subjects.append(subject) }
            } else {
                stops.append(Stop(id: step.id, kind: kind, hasFailed: step.hasFailed, subjects: subject.map { [$0] } ?? []))
            }
        }
        return stops
    }

    var body: some View {
        let stops = cache.stops(for: log.steps)
        let shown = Array(stops.suffix([.compact: 3, .wide: 5, .extraWide: 6][model.asura.panelWidth] ?? 5))
        // The row's title may already be this message.
        let prompt = session.latestUserPromptText.flatMap { $0 == session.spotlightHeadlinePromptText ? nil : $0 }
        VStack(alignment: .leading, spacing: 12) {
            if prompt != nil || log.promptPicture != nil {
                HStack(spacing: 11) {
                    if let picture = log.promptPicture { PromptPicture(data: picture) }
                    Text(prompt ?? model.lang.t("trail.picture"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.white.opacity(0.62))
                        .lineLimit(2)
                }
            }
            if !shown.isEmpty || session.phase != .completed {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(shown) { stop in
                        stopView(stop, isFirst: stop.id == shown.first?.id, comesFromFar: shown.count < stops.count)
                            .transition(.opacity)
                    }
                    currentView(after: stops)
                }
                .animation(.smooth(duration: 0.35), value: shown.map(\.id))
            }
        }
    }

    private func stopView(_ stop: Stop, isFirst: Bool, comesFromFar: Bool) -> some View {
        let lang = model.lang
        let detail = switch stop.kind {
        case .read, .edit: stop.subjects.count > 1 ? lang.t("trail.files", stop.subjects.count) : stop.subjects.first
        default: stop.count > 1 ? lang.t("trail.times", stop.count) : stop.subjects.first
        }
        return VStack(spacing: 7) {
            Image(systemName: stop.hasFailed ? "xmark" : stop.kind.icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(stop.hasFailed ? Self.red : .white.opacity(0.85))
                .frame(width: 30, height: 30)
                .background(stop.hasFailed ? Self.red.opacity(0.22) : .white.opacity(0.11), in: Circle())
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background {
                    // Leaves a gap around the circle, so it also reads on Glass.
                    HStack(spacing: 38) {
                        line.opacity(isFirst ? (comesFromFar ? 0.5 : 0) : 1)
                        line
                    }
                }
            VStack(spacing: 1) {
                Text(lang.t(stop.hasFailed ? "trail.\(stop.kind.rawValue).failed" : "trail.\(stop.kind.rawValue)"))
                    .foregroundStyle(stop.hasFailed ? Self.red : .white.opacity(0.82))
                Text(detail ?? " ").foregroundStyle(.white.opacity(0.45)).truncationMode(.tail)
            }
            .font(.system(size: 11.5))
            .lineLimit(1)
            .padding(.horizontal, 5)
        }
        .help(stop.subjects.joined(separator: "\n"))
        .accessibilityElement(children: .combine)
    }

    private func currentView(after stops: [Stop]) -> some View {
        let lang = model.lang
        let mood = AsuraMood(session: session, at: session.phase == .completed ? session.updatedAt : now)
        let failedBefore = mood == .test && stops.contains { $0.kind == .test && $0.hasFailed }
        let title = switch mood {
        case .ask, .done, .fail: lang.t("trail.now.\(mood.rawValue)")
        default: lang.t(failedBefore ? "trail.testingAgain" : "asura.mood.\(mood.rawValue)")
        }
        let tint = session.phase == .completed && mood == .fail ? Self.red : NotchDesignPalette.Status.tint(for: session.phase)
        return VStack(spacing: 7) {
            Group {
                if model.asura.isEnabled {
                    AsuraView(mood: mood, style: .body, size: 54, art: model.asura.art(for: mood), animated: model.asura.isAnimated)
                } else {
                    Circle().fill(tint).frame(width: 12, height: 12)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background {
                HStack(spacing: 62) {
                    line.opacity(stops.isEmpty ? 0 : 1)
                    line.opacity(0)
                }
            }
            VStack(spacing: 1) {
                Text(title).foregroundStyle(tint)
                Text(session.phase == .completed
                    ? AgentSession.shortAge(of: session.updatedAt, at: now, in: lang) : lang.t("trail.now"))
                    .foregroundStyle(.white.opacity(0.45))
            }
            .font(.system(size: 11.5))
            .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    private var line: some View {
        Rectangle().fill(.white.opacity(0.16)).frame(height: 1.5)
    }
}
