import AppKit
import SwiftUI

/// What all sessions together are doing, as one sign.
enum NotchSign: Hashable {
    case working(Int)
    case needsYou(Int)
    case done
    case failed
    /// Nothing has happened for a while.
    case resting
}

/// The sign on the right of the closed notch: a turning ring while agents work,
/// a solid badge when one needs you, a tick when all of them are done.
struct NotchSignView: View {
    let sign: NotchSign
    /// A cup in the ring, in place of the number: closing the lid won't stop the work.
    var staysAwake = false

    static let size: CGFloat = 20

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            switch sign {
            case let .working(count):
                ZStack {
                    Circle().strokeBorder(.white.opacity(0.15), lineWidth: SignMotion.lineWidth)
                    SignMotion(kind: .turningArc, color: NSColor(NotchDesignPalette.Status.running), isAnimated: !reduceMotion)
                    if staysAwake {
                        Image(systemName: "cup.and.saucer.fill")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.95))
                    } else if count > 1 {
                        number(count).foregroundStyle(.white.opacity(0.95))
                    }
                }
                .transition(change)
            case let .needsYou(count):
                ZStack {
                    SignMotion(kind: .ripple, color: NSColor(NotchDesignPalette.Status.waitingAggregate), isAnimated: !reduceMotion)
                    Circle().fill(NotchDesignPalette.Status.waitingAggregate)
                    if count > 1 {
                        number(count).foregroundStyle(.black.opacity(0.85))
                    } else {
                        Image(systemName: "exclamationmark")
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundStyle(.black.opacity(0.85))
                    }
                }
                .transition(change)
            case .done, .resting:
                DrawnMark(shape: Tick(), tint: sign == .done ? NotchDesignPalette.Status.completed : .white.opacity(0.3), hasRing: sign == .done)
                    .transition(change)
            case .failed:
                DrawnMark(shape: Cross(), tint: Color(red: 1, green: 0.38, blue: 0.34), hasRing: true)
                    .transition(change)
            }
        }
        .frame(width: Self.size, height: Self.size)
        .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.72), value: sign)
    }

    private var change: AnyTransition { .scale(scale: 0.4).combined(with: .opacity) }

    private func number(_ count: Int) -> some View {
        Text(verbatim: count > 9 ? "9+" : "\(count)")
            .font(.system(size: count > 9 ? 8.5 : 10.5, weight: .bold, design: .rounded).monospacedDigit())
            .contentTransition(.numericText())
    }
}

/// Draws itself once with one stroke, like a pen.
private struct DrawnMark<Mark: Shape>: View {
    let shape: Mark
    let tint: Color
    let hasRing: Bool
    @State private var isDrawn = false

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(tint, lineWidth: SignMotion.lineWidth)
                .opacity(hasRing ? 1 : 0)
            shape
                .trim(from: 0, to: isDrawn ? 1 : 0)
                .stroke(tint, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                .padding(hasRing ? 5.6 : 4)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.3).delay(0.12)) { isDrawn = true }
        }
    }
}

private struct Tick: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.55))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.minY + rect.height * 0.88))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.14))
        return path
    }
}

private struct Cross: Shape {
    func path(in rect: CGRect) -> Path {
        let box = rect.insetBy(dx: rect.width * 0.1, dy: rect.height * 0.1)
        var path = Path()
        path.move(to: CGPoint(x: box.minX, y: box.minY))
        path.addLine(to: CGPoint(x: box.maxX, y: box.maxY))
        path.move(to: CGPoint(x: box.maxX, y: box.minY))
        path.addLine(to: CGPoint(x: box.minX, y: box.maxY))
        return path
    }
}

/// The parts that never stop. They move with Core Animation, because an endless
/// SwiftUI animation would redraw the whole window on every screen refresh.
private struct SignMotion: NSViewRepresentable {
    enum Kind { case turningArc, ripple }

    static let lineWidth: CGFloat = 2.25

    let kind: Kind
    let color: NSColor
    let isAnimated: Bool

    func makeNSView(context: Context) -> MotionView { MotionView(kind: kind, color: color, isAnimated: isAnimated) }

    func updateNSView(_ nsView: MotionView, context: Context) {}

    final class MotionView: NSView {
        private let kind: Kind
        private let color: NSColor
        private let isAnimated: Bool
        private let mark = CALayer()

        init(kind: Kind, color: NSColor, isAnimated: Bool) {
            self.kind = kind
            self.color = color
            self.isAnimated = isAnimated
            super.init(frame: .zero)
            wantsLayer = true
            layer = CALayer()
            layer?.masksToBounds = false
            mark.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
            layer?.addSublayer(mark)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func layout() {
            super.layout()
            guard mark.bounds.size != bounds.size, bounds.width > 0 else { return }
            mark.frame = bounds
            switch kind {
            case .turningArc:
                mark.contents = arc(pixels: Int(bounds.width * 3))
            case .ripple:
                mark.cornerRadius = bounds.width / 2
                mark.borderColor = color.cgColor
                mark.borderWidth = 1.5
                mark.opacity = 0
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            mark.removeAllAnimations()
            guard window != nil, isAnimated else { return }
            switch kind {
            case .turningArc:
                let turn = CABasicAnimation(keyPath: "transform.rotation.z")
                turn.fromValue = 0
                turn.toValue = -2 * CGFloat.pi
                turn.duration = 1.6
                turn.repeatCount = .infinity
                turn.isRemovedOnCompletion = false
                turn.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
                mark.add(turn, forKey: "turn")
            case .ripple:
                let grow = CABasicAnimation(keyPath: "transform.scale")
                grow.fromValue = 1
                grow.toValue = 1.75
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0.7
                fade.toValue = 0
                for part in [grow, fade] {
                    part.duration = 1.1
                    part.timingFunction = CAMediaTimingFunction(name: .easeOut)
                }
                let ripple = CAAnimationGroup()
                ripple.animations = [grow, fade]
                ripple.duration = 2.4 // The rest of the time nothing moves.
                ripple.repeatCount = .infinity
                ripple.isRemovedOnCompletion = false
                ripple.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
                mark.add(ripple, forKey: "ripple")
            }
        }

        /// A ring that fades out behind a round head, drawn once.
        private func arc(pixels: Int) -> CGImage? {
            guard let space = CGColorSpace(name: CGColorSpace.sRGB), let solid = color.usingColorSpace(.sRGB)?.cgColor,
                  let clear = solid.copy(alpha: 0),
                  let gradient = CGGradient(colorsSpace: space, colors: [solid, clear, clear] as CFArray, locations: [0, 0.8, 1]),
                  let context = CGContext(
                      data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return nil }
            let scale = CGFloat(pixels) / bounds.width, line = SignMotion.lineWidth * scale
            let center = CGPoint(x: pixels / 2, y: pixels / 2), radius = (CGFloat(pixels) - line) / 2
            context.saveGState()
            context.addEllipse(in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
            context.addEllipse(in: CGRect(x: line, y: line, width: CGFloat(pixels) - 2 * line, height: CGFloat(pixels) - 2 * line))
            context.clip(using: .evenOdd)
            CGContextDrawConicGradient(context, gradient, center, 0)
            context.restoreGState()
            context.setFillColor(solid)
            context.fillEllipse(in: CGRect(x: center.x + radius - line / 2, y: center.y - line / 2, width: line, height: line))
            return context.makeImage()
        }
    }
}
