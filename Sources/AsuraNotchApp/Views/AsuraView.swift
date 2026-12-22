import AppKit
import SwiftUI

/// The Asura avatar: just the face for the closed notch, the full body with
/// its equipment for the opened one. Movement is Core Animation, so the app
/// itself does no per-frame work.
struct AsuraView: View {
    enum Style { case face, body }

    let mood: AsuraMood
    let style: Style
    let size: CGFloat
    /// Full-body picture; the face style picks its own expressions.
    var art: String?
    var animated = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shownMood: AsuraMood?

    var body: some View {
        let current = shownMood ?? mood
        LayerRepresentable(
            mood: current,
            style: style,
            art: current == mood ? (art ?? mood.defaultArt) : nil,
            animated: animated && !reduceMotion
        )
            .frame(width: size, height: size)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: mood) {
                // Agents hop between tools many times a second; settle before switching equipment.
                if let shownMood, shownMood.isWorking, mood.isWorking, shownMood != mood {
                    guard (try? await Task.sleep(for: .milliseconds(700))) != nil else { return }
                }
                shownMood = mood
            }
    }

    private struct LayerRepresentable: NSViewRepresentable {
        let mood: AsuraMood
        let style: Style
        /// Nil while an earlier mood is still settling: keep its picture.
        let art: String?
        let animated: Bool

        func makeNSView(context: Context) -> AsuraLayerView { AsuraLayerView() }

        func updateNSView(_ nsView: AsuraLayerView, context: Context) {
            nsView.update(mood: mood, style: style, art: art, animated: animated)
        }
    }
}

final class AsuraLayerView: NSView {
    private static var images: [String: CGImage] = [:]

    private let picture = CALayer()
    private var mood: AsuraMood?
    private var style: AsuraView.Style = .face
    private var art = ""
    private var animated = true
    private var frameTask: Task<Void, Never>?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = CALayer()
        layer?.masksToBounds = false
        picture.contentsGravity = .resizeAspect
        picture.minificationFilter = .trilinear
        layer?.addSublayer(picture)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Bundled picture, decoded once.
    static func image(_ name: String) -> CGImage? {
        if let cached = images[name] { return cached }
        guard let url = Bundle.appResources.url(forResource: name, withExtension: "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        images[name] = image
        return image
    }

    /// Pictures shown in turn, with how long each one stays.
    static func faceFrames(for mood: AsuraMood) -> [(name: String, seconds: Double)] {
        switch mood {
        case .hello: return [("asura-face-4", 1.6), ("asura-face-1", 1.4)]
        case .search: return [("asura-face-5", 1.8), ("asura-face-6", 1.4)]
        case .run: return [("asura-face-6", 0)]
        case .ask, .meeting: return [("asura-face-9", 0)]
        case .nap: return [("asura-blink", 0)]
        case .tired: return [("asura-face-5", 0)]
        case .done, .music: return [("asura-face-2", 2.2), ("asura-face-3", 1.4)]
        case .fail: return [("asura-face-7", 0)]
        case .code, .read, .plan, .test, .idle: return [("asura-face-1", 3.4), ("asura-blink", 0.16)]
        }
    }

    func update(mood: AsuraMood, style: AsuraView.Style, art: String?, animated: Bool) {
        let art = art ?? self.art
        // SwiftUI calls this on every redraw; only a real change restarts the motion.
        guard mood != self.mood || style != self.style || art != self.art || animated != self.animated else { return }
        self.art = art
        self.mood = mood
        self.style = style
        self.animated = animated
        restart()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // The body pivots at its feet, the face around its middle.
        picture.anchorPoint = CGPoint(x: 0.5, y: style == .body ? 0.04 : 0.5)
        picture.bounds = bounds
        picture.position = CGPoint(x: bounds.midX, y: bounds.height * picture.anchorPoint.y)
        CATransaction.commit()
        if picture.animationKeys() == nil { restart() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        restart()
    }

    private func restart() {
        frameTask?.cancel()
        frameTask = nil
        picture.removeAllAnimations()
        guard let mood, window != nil, bounds.height > 0 else { return }

        let frames = style == .face ? Self.faceFrames(for: mood) : [("asura-art-\(art)", 0)]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.contents = Self.image(frames[0].name)
        CATransaction.commit()
        guard animated else { return }

        if frames.count > 1 {
            frameTask = Task { [weak self] in
                var index = 0
                while true {
                    guard (try? await Task.sleep(for: .seconds(frames[index].seconds))) != nil, let self else { return }
                    index = (index + 1) % frames.count
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    self.picture.contents = Self.image(frames[index].name)
                    CATransaction.commit()
                }
            }
        }

        var start = CACurrentMediaTime()
        if style == .body {
            // Jump out with a little overshoot, then settle into the loop.
            let pop = CASpringAnimation(keyPath: "transform.scale")
            pop.fromValue = 0.2
            pop.toValue = 1
            pop.stiffness = 210
            pop.damping = 13
            pop.duration = min(pop.settlingDuration, 0.8)
            picture.add(pop, forKey: "pop")
            start += pop.duration
        }

        for (keyPath, values, seconds) in motion(for: mood) {
            let loop = CAKeyframeAnimation(keyPath: keyPath)
            loop.values = values
            loop.duration = seconds
            loop.calculationMode = .cubic
            loop.repeatCount = .infinity
            loop.beginTime = start
            loop.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 24)
            picture.add(loop, forKey: keyPath)
        }
    }

    private func motion(for mood: AsuraMood) -> [(keyPath: String, values: [CGFloat], seconds: Double)] {
        let turn = "transform.rotation.z", lift = "transform.translation.y", stretch = "transform.scale.y"
        let hop = bounds.height * 0.08
        switch mood {
        case .hello: return [(turn, [0, 0.07, 0, -0.07, 0], 1.0)]
        case .code: return [(turn, [-0.025, 0.025, -0.025], 3.0), (lift, [0, hop * 0.2, 0], 0.4)]
        case .read, .plan: return [(turn, [-0.04, 0.04, -0.04], 4.0)]
        case .search: return [(turn, [-0.09, 0.09, -0.09], 3.2)]
        case .run: return [(turn, [0, 0.07, 0.09, -0.09, 0], 0.8)]
        case .test: return [(turn, [-0.045, 0.045, -0.045], 0.9)]
        case .ask: return [(lift, [0, hop, 0, 0], 0.8), (stretch, [0.94, 1.03, 0.94, 1, 0.94], 0.8)]
        case .done: return [(lift, [0, hop, 0], 0.6), (turn, [-0.05, 0.05, -0.05], 1.2)]
        case .meeting: return [(turn, [-0.08, 0.08, -0.08], 0.7)]
        case .music: return [(turn, [-0.09, 0.09, -0.09], 1.1), (lift, [0, hop * 0.5, 0], 0.55)]
        case .nap: return [(stretch, [1, 1.03, 1], 3.6)]
        case .tired: return [(turn, [-0.03, 0.03, -0.03], 4.5)]
        case .fail: return [(turn, [-0.03, 0.03, -0.03], 2.6)]
        // The closed notch rests completely when nothing runs; it only blinks.
        case .idle: return style == .body ? [(stretch, [1, 1.018, 1], 3.0)] : []
        }
    }
}
