import SwiftUI
import AsuraNotchCore

/// Per-cell state for the closed-island agents grid. Drives tile rendering:
/// running = full color, idle = dim, waiting = opacity pulse.
enum AgentGridCellState: Equatable {
    case running
    case idle
    case waiting
}

/// One cell in the closed-island agents grid. `.session` carries the agent
/// tool's brand color and its current state. `.overflow` is a single trailing
/// cell shown when there are more sessions than the grid can display.
enum AgentGridCell: Equatable {
    case session(color: Color, state: AgentGridCellState)
    case overflow(Int)
}

/// Concrete payload for the closed island's right slot. The `AppModel`
/// computes one of these from live session state according to the user's
/// `notchRightSlot` preference; the view side is agnostic to which
/// setting produced it.
enum NotchRightSlotContent: Equatable {
    case sign(NotchSign)
    case count(Int)              // "×N" badge
    case agents([AgentGridCell]) // balanced grid, one tile per session
    case usage(Int)              // percent of the 5-hour limit
}

// MARK: - Right-slot renderers

struct V6RightSlotView: View {
    let content: NotchRightSlotContent

    var body: some View {
        switch content {
        case .sign(let sign):
            NotchSignView(sign: sign)
        case .count(let n):
            Text("×\(n)")
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(V6Palette.paper.opacity(0.72))
        case .agents(let cells):
            AgentsGridBody(cells: cells)
        case .usage(let percent):
            VStack(spacing: 3) {
                Text("\(percent)%")
                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                    .foregroundStyle(V6Palette.paper.opacity(0.9))
                Capsule()
                    .fill(.white.opacity(0.18))
                    .frame(width: 24, height: 3)
                    .overlay(alignment: .leading) {
                        Capsule().fill(Color.usage(Double(percent)))
                            .frame(width: 24 * CGFloat(min(100, max(0, percent))) / 100)
                    }
            }
            .lineLimit(1)
            .fixedSize()
        }
    }

    /// Intrinsic width used by the fluid-layout math. Values are slightly
    /// padded beyond the raw text measurement so the pill always reserves
    /// enough room for the `.fixedSize()` content to render on one line,
    /// without HStack compression forcing a wrap.
    static func intrinsicWidth(of content: NotchRightSlotContent) -> CGFloat {
        switch content {
        case .sign:
            return NotchSignView.size
        case .count(let n):
            let digits = Double(max(1, String(n).count))
            // "×" + digits at 11pt mono ≈ 7.2pt/char.
            return CGFloat(14.4 + max(0.0, digits - 1.0) * 7.2)
        case .usage(let percent):
            return percent >= 100 ? 33 : 27
        case .agents(let cells):
            let n = cells.count
            guard n > 0 else { return 0 }
            let rows = balancedRows(n)
            let maxRow = rows.max() ?? 0
            let geom = cellGeometry(rowCount: rows.count)
            return CGFloat(maxRow) * geom.cell + CGFloat(max(0, maxRow - 1)) * geom.gap
        }
    }

    // MARK: Balanced layout algorithm
    //
    // For each n from 1 to 9, we hand-tune the per-row cell counts so the
    // matrix reads as a deliberate shape instead of a wrap-at-4-columns grid.
    // For n >= 10 the AppModel caps the list at 7 sessions + 1 overflow cell,
    // which lays out as [4,4] — so balancedRows(8) is what actually renders
    // for all high-count cases in production.
    static func balancedRows(_ n: Int) -> [Int] {
        switch n {
        case ..<1: return []
        case 1: return [1]
        case 2: return [2]
        case 3: return [3]
        case 4: return [2, 2]
        case 5: return [3, 2]
        case 6: return [3, 3]
        case 7: return [4, 3]
        case 8: return [4, 4]
        case 9: return [3, 3, 3]
        default: return [4, 4]
        }
    }

    /// Cell size shrinks when the matrix has 3 rows so total height still
    /// fits inside the pill's internal vertical budget (~20pt).
    static func cellGeometry(rowCount: Int) -> (cell: CGFloat, gap: CGFloat, radius: CGFloat) {
        if rowCount >= 3 { return (cell: 6, gap: 1.5, radius: 1.0) }
        return (cell: 8, gap: 2, radius: 1.5)
    }

    static func splitIntoRows(_ cells: [AgentGridCell], rowSizes: [Int]) -> [[AgentGridCell]] {
        var out: [[AgentGridCell]] = []
        var idx = 0
        for size in rowSizes {
            let end = min(idx + size, cells.count)
            out.append(Array(cells[idx..<end]))
            idx = end
            if idx >= cells.count { break }
        }
        return out
    }
}

// MARK: - Agents grid body

/// V1a Dense Grid renderer. 2D matrix of 8×8 rounded squares (6×6 when 3 rows),
/// each row horizontally centered around the widest row. Running = full color,
/// idle = 22% alpha, waiting = opacity 0.35 ↔ 1 breathing pulse.
private struct AgentsGridBody: View {
    let cells: [AgentGridCell]

    var body: some View {
        let rowSizes = V6RightSlotView.balancedRows(cells.count)
        let geom = V6RightSlotView.cellGeometry(rowCount: rowSizes.count)
        let rows = V6RightSlotView.splitIntoRows(cells, rowSizes: rowSizes)

        VStack(spacing: geom.gap) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: geom.gap) {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                        AgentsGridTileView(cell: cell, size: geom.cell, radius: geom.radius)
                    }
                }
            }
        }
        .fixedSize()
    }
}

private struct AgentsGridTileView: View {
    let cell: AgentGridCell
    let size: CGFloat
    let radius: CGFloat

    var body: some View {
        switch cell {
        case .session(let color, let state):
            switch state {
            case .running:
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(color)
                    .frame(width: size, height: size)
            case .idle:
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(color.opacity(0.22))
                    .frame(width: size, height: size)
            case .waiting:
                PulsingTile(color: color, radius: radius)
                    .frame(width: size, height: size)
            }
        case .overflow(let n):
            ZStack {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(V6Palette.paper.opacity(0.14))
                Text("+\(n)")
                    .font(.system(size: max(5, size * 0.55), weight: .bold).monospacedDigit())
                    .foregroundStyle(V6Palette.paper)
            }
            .frame(width: size, height: size)
        }
    }
}

/// Pulses with Core Animation: an endless SwiftUI animation would redraw the
/// whole window on every screen refresh.
struct PulsingTile: NSViewRepresentable {
    let color: Color
    let radius: CGFloat

    func makeNSView(context: Context) -> TileView { TileView() }

    func updateNSView(_ nsView: TileView, context: Context) {
        nsView.layer?.backgroundColor = NSColor(color).cgColor
        nsView.layer?.cornerRadius = radius
    }

    final class TileView: NSView {
        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.cornerCurve = .continuous
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 0.35
            pulse.toValue = 1
            pulse.duration = 0.9
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            pulse.isRemovedOnCompletion = false
            pulse.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 24)
            layer?.add(pulse, forKey: "pulse")
        }
    }
}

// MARK: - Center label renderer

struct V6CenterLabelView: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(V6Palette.paper)
    }

    static func intrinsicWidth(of text: String) -> CGFloat {
        CGFloat(Double(text.count) * 7.3 + 10)
    }
}

// MARK: - Closed-pill layouts

/// The canonical v6 closed-island pill rendered inside a fixed-height frame.
/// Pure view — takes all parameters explicitly so it can be reused for the
/// live settings preview and the real island.
struct V6ClosedPill: View {
    var mode: UnifiedBars.Mode
    var label: String?          // suppressed automatically in MacBook layout
    var rightSlot: NotchRightSlotContent?
    var layout: V6ClosedLayout
    var height: CGFloat = 32

    /// MacBook mode only — width of the physical notch cutout to wrap.
    var physicalNotchWidth: CGFloat = 0

    /// External mode only — minimum pill width (locked). Defaults to the
    /// width that fits just the glyph.
    var minWidth: CGFloat = 70

    /// Notch surface fill — see `NotchBackgroundStyle`.
    var background: Color = V6Palette.ink

    /// Drives the Asura face that sits where the bars glyph used to be.
    /// Nil keeps the bars.
    var asuraMood: AsuraMood?
    var asuraAnimated = true
    var focus: FocusTimer?
    /// Shows a small cup beside the sign: closing the lid won't stop the work.
    var staysAwake = false

    var body: some View {
        switch layout {
        case .external: externalBody
        case .macbook:  macbookBody
        }
    }

    // Horizontal edge padding is identical left/right — canonical v6 pill
    // has r = h/2 semicircular bottoms, so edge inset = r keeps content
    // clear of the curve.
    private var pad: CGFloat { height / 2 }

    // Minimum breathing room between the center label (or glyph, when no
    // label) and the right-slot content so they never touch at small widths.
    private static let innerGap: CGFloat = 6

    /// Room on each side of the camera housing.
    private static let wingWidth: CGFloat = 44

    var resolvedWidth: CGFloat {
        switch layout {
        case .external:
            let glyphWidth: CGFloat = asuraMood == nil ? 24 : height
            let labelWidth = label.map { V6CenterLabelView.intrinsicWidth(of: $0) } ?? 0
            let rightWidth = rightSlot.map { V6RightSlotView.intrinsicWidth(of: $0) } ?? 0
            let labelBlock = label == nil ? 0 : 6 + labelWidth
            let rightBlock = rightSlot == nil ? 0 : Self.innerGap + rightWidth
            return max(minWidth, pad * 2 + glyphWidth + labelBlock + rightBlock + (staysAwake ? 14 : 0))
        case .macbook:
            return Self.wingWidth + physicalNotchWidth + Self.wingWidth
        }
    }

    private var cup: some View {
        Image(systemName: "cup.and.saucer.fill")
            .font(.system(size: 8, weight: .medium))
            .foregroundStyle(.white.opacity(0.6))
            .frame(width: 10)
    }

    // MARK: External (fluid)

    private var externalBody: some View {
        // Asura's face is wider than the bars.
        let glyphWidth: CGFloat = asuraMood == nil ? 24 : height

        return ZStack {
            V6ClosedPillShape()
                .fill(background)

            HStack(spacing: 0) {
                Group {
                    if let asuraMood {
                        AsuraFaceBadge(mood: asuraMood, size: height - 2, animated: asuraAnimated, focus: focus)
                    } else {
                        UnifiedBars(mode: mode, size: 24)
                    }
                }
                .frame(width: glyphWidth, height: 24)

                if let label {
                    V6CenterLabelView(text: label)
                        .padding(.leading, 6)
                        .transition(.opacity.combined(with: .move(edge: .leading)))
                }

                Spacer(minLength: Self.innerGap)

                if staysAwake { cup.padding(.trailing, 4) }
                if let rightSlot {
                    V6RightSlotView(content: rightSlot)
                        .transition(.opacity.combined(with: .move(edge: .trailing)))
                }
            }
            .padding(.horizontal, pad)
        }
        .frame(width: resolvedWidth, height: height)
        .animation(
            .timingCurve(0.4, 0, 0.2, 1, duration: 0.45),
            value: AnyHashable([
                AnyHashable(label ?? ""),
                AnyHashable(rightSlot.map(RightSlotKey.init) ?? .none),
                AnyHashable(mode),
            ])
        )
    }

    // MARK: MacBook (outer width locked)

    private var macbookBody: some View {
        return ZStack {
            V6ClosedPillShape()
                .fill(background)

            // Both sides sit in the middle of their wing beside the camera housing.
            HStack(spacing: 0) {
                Group {
                    if let asuraMood {
                        AsuraFaceBadge(mood: asuraMood, size: 32, animated: asuraAnimated, focus: focus)
                    } else {
                        UnifiedBars(mode: mode, size: 24)
                    }
                }
                .frame(width: Self.wingWidth)

                Spacer(minLength: 0)

                HStack(spacing: 4) {
                    if staysAwake { cup }
                    if let rightSlot { V6RightSlotView(content: rightSlot) }
                }
                .frame(width: Self.wingWidth)
            }
        }
        .frame(width: resolvedWidth, height: height)
    }
}

enum V6ClosedLayout: Equatable {
    case external
    case macbook
}

private enum RightSlotKey: Hashable {
    case sign
    case count(Int)
    case agents(Int)
    case usage(Int)

    init(_ content: NotchRightSlotContent) {
        switch content {
        case .sign:            self = .sign
        case .count(let n):    self = .count(n)
        case .agents(let cs):  self = .agents(cs.count)
        case .usage(let p):    self = .usage(p)
        }
    }
}

// MARK: - Settings-tab live preview

/// Fixed-width pill that mimics the real island inside the settings-tab
/// preview stage. Parameters match what the tab exposes.
struct NotchPreviewPill: View {
    let mode: UnifiedBars.Mode
    let label: String?
    let rightSlot: NotchRightSlotContent?
    let layout: V6ClosedLayout
    let physicalNotchWidth: CGFloat
    var background: Color = V6Palette.ink
    var showsAsura = false

    var body: some View {
        V6ClosedPill(
            mode: mode,
            label: label,
            rightSlot: rightSlot,
            layout: layout,
            physicalNotchWidth: physicalNotchWidth,
            background: background,
            asuraMood: showsAsura ? (mode == .waiting ? .ask : (mode == .running ? .code : .idle)) : nil
        )
        .frame(maxWidth: .infinity, alignment: .center)
    }
}
