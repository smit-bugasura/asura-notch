import AsuraNotchCore
import SwiftUI

/// Every helper of a session is a small Asura doing its own job.
struct CrewView: View {
    static let maxShown = 6

    let helpers: [AgentHelper]
    let model: AppModel
    let now: Date

    var body: some View {
        let columns = model.asura.panelWidth == .compact ? 2 : 3
        let shown = Array(helpers.prefix(Self.maxShown))
        VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                ForEach(Array(stride(from: 0, to: shown.count, by: columns)), id: \.self) { start in
                    GridRow {
                        ForEach(0..<columns, id: \.self) { column in
                            if shown.indices.contains(start + column) {
                                helperView(shown[start + column])
                            } else {
                                Color.clear.frame(maxWidth: .infinity).frame(height: 1)
                            }
                        }
                    }
                }
            }
            if helpers.count > shown.count {
                Text(model.lang.t("crew.more", helpers.count - shown.count))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.45))
            }
        }
    }

    private func helperView(_ helper: AgentHelper) -> some View {
        let lang = model.lang
        let mood: AsuraMood = helper.isDone ? .done : AsuraMood(toolName: helper.tool, input: helper.command)
        return HStack(spacing: 9) {
            if model.asura.isEnabled {
                AsuraView(mood: mood, style: .body, size: 48, art: model.asura.art(for: mood), animated: model.asura.isAnimated)
            } else {
                Circle()
                    .fill(helper.isDone ? NotchDesignPalette.Status.completed : NotchDesignPalette.Status.running)
                    .frame(width: 7, height: 7)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(helper.name.isEmpty ? lang.t("crew.helper") : helper.name)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(0.86))
                if helper.isDone {
                    Text(lang.t("crew.done")).foregroundStyle(NotchDesignPalette.Status.completed)
                } else {
                    let work = lang.t(helper.tool == nil ? "crew.starting" : "asura.mood.\(mood.rawValue)")
                    Text([work, helper.startedAt.map { AgentSession.shortAge(of: $0, at: now, in: lang) }].compactMap { $0 }.joined(separator: " · "))
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
            .font(.system(size: 11.5))
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(helper.name)
        .accessibilityElement(children: .combine)
    }
}

/// The helpers at work, as faces on a folded row.
struct CrewFaces: View {
    let count: Int
    @Environment(\.displayScale) private var scale

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(["asura-face-2", "asura-face-1", "asura-face-3", "asura-face-4"].prefix(count)), id: \.self) { name in
                if let face = AsuraLayerView.image(name, height: Int(21 * scale)) {
                    Image(decorative: face, scale: scale)
                }
            }
            if count > 4 { Text(verbatim: "+\(count - 4)").foregroundStyle(.white.opacity(0.5)) }
        }
    }
}
