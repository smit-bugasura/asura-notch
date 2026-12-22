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
    /// Every picture is a little wider than high, so wide arms never make Asura smaller.
    static let aspectRatio: CGFloat = 1.1
    private static var images: [String: CGImage] = [:]

    private enum Entrance { case drop, hop }

    private let picture = CALayer()
    /// The same picture's closed eyes, lying exactly over it.
    private let lids = CALayer()
    private var mood: AsuraMood?
    private var style: AsuraView.Style = .face
    private var art = ""
    private var animated = true
    /// How the picture comes in next; it only moves on the spot when there is nothing new.
    private var entrance: Entrance? = .drop
    private var needsRestart = true
    private var pixelHeight = 0
    private var frameTask: Task<Void, Never>?
    private var blinkTask: Task<Void, Never>?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = CALayer()
        layer?.masksToBounds = false
        for part in [picture, lids] {
            part.actions = ["contents": NSNull(), "hidden": NSNull(), "bounds": NSNull(), "position": NSNull(), "anchorPoint": NSNull()]
        }
        lids.isHidden = true
        picture.addSublayer(lids)
        layer?.addSublayer(picture)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Bundled picture, drawn once at exactly the size it is shown, so it stays sharp.
    static func image(_ name: String, height: Int) -> CGImage? {
        let key = "\(name)@\(height)"
        if let cached = images[key] { return cached }
        guard let url = Bundle.appResources.url(forResource: name, withExtension: "heic"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let full = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: Int((CGFloat(height) * aspectRatio).rounded()), height: height,
                  bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              ) else {
            return nil
        }
        context.interpolationQuality = .high
        context.draw(full, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
        images[key] = context.makeImage()
        return images[key]
    }

    /// Pictures shown in turn, with how long each one stays.
    static func faceFrames(for mood: AsuraMood) -> [(name: String, seconds: Double)] {
        switch mood {
        case .hello: return [("asura-face-4", 1.6), ("asura-face-1", 1.4)]
        case .search: return [("asura-face-5", 1.8), ("asura-face-6", 1.4)]
        case .run: return [("asura-face-6", 0)]
        case .ask, .meeting, .nap: return [("asura-face-9", 0)]
        case .tired: return [("asura-face-5", 0)]
        case .done, .music: return [("asura-face-2", 2.2), ("asura-face-3", 1.4)]
        case .fail: return [("asura-face-7", 0)]
        case .code, .read, .plan, .test, .idle: return [("asura-face-1", 0)]
        }
    }

    func update(mood: AsuraMood, style: AsuraView.Style, art: String?, animated: Bool) {
        let art = art ?? self.art
        // SwiftUI calls this on every redraw; only a real change restarts the motion.
        guard mood != self.mood || style != self.style || art != self.art || animated != self.animated else { return }
        if self.mood != nil, entrance == nil { entrance = .hop }
        self.art = art
        self.mood = mood
        self.style = style
        self.animated = animated
        needsRestart = true
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let scale = window?.backingScaleFactor ?? 2
        let width = (bounds.height * Self.aspectRatio * scale).rounded() / scale
        // The body pivots at its feet, the face around its middle.
        picture.anchorPoint = CGPoint(x: 0.5, y: style == .body ? 0.01 : 0.5)
        picture.bounds = CGRect(x: 0, y: 0, width: width, height: bounds.height)
        picture.position = CGPoint(
            // Starts on a whole pixel: half ones blur the edges.
            x: ((bounds.midX - width / 2) * scale).rounded() / scale + width / 2,
            y: bounds.height * picture.anchorPoint.y
        )
        lids.frame = picture.bounds
        let pixels = Int((bounds.height * scale).rounded())
        if needsRestart || pixels != pixelHeight {
            pixelHeight = pixels
            needsRestart = false
            restart()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsRestart = true // Leaving a window ends all layer animations.
        needsLayout = true
        if window == nil { restart() } // Ends the blinking.
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
    }

    private func show(_ name: String) {
        picture.contents = Self.image(name, height: pixelHeight)
        let closed = name.replacing("asura-art-", with: "asura-lids-").replacing("asura-face-", with: "asura-lids-face-")
        lids.contents = Self.image(closed, height: pixelHeight)
    }

    private func restart() {
        frameTask?.cancel()
        blinkTask?.cancel()
        picture.removeAllAnimations()
        guard let mood, window != nil, pixelHeight > 0 else { return }

        let frames = style == .face ? Self.faceFrames(for: mood) : [("asura-art-\(art)", 0)]
        show(frames[0].name)
        lids.isHidden = mood != .nap
        guard animated else { return }

        if frames.count > 1 {
            frameTask = Task { [weak self] in
                var index = 0
                while true {
                    guard (try? await Task.sleep(for: .seconds(frames[index].seconds))) != nil, let self else { return }
                    index = (index + 1) % frames.count
                    self.show(frames[index].name)
                }
            }
        }

        if mood != .nap {
            blinkTask = Task { [weak self] in
                do {
                    while let lids = self?.lids {
                        // Uneven pauses, and now and then twice in a row, as real eyes do.
                        try await Task.sleep(for: .seconds(Double.random(in: 2.4...6)))
                        for _ in 0..<(Int.random(in: 0..<6) == 0 ? 2 : 1) {
                            lids.isHidden = false
                            try await Task.sleep(for: .milliseconds(120))
                            lids.isHidden = true
                            try await Task.sleep(for: .milliseconds(120))
                        }
                    }
                } catch {
                    // Cancelled: `restart` has already set the eyes.
                }
            }
        }

        var start = CACurrentMediaTime()
        if let entrance, style == .body || mood == .ask || mood == .done || mood == .fail {
            // He drops out of the notch when it opens, and hops into every later pose.
            let drops = style == .body && entrance == .drop
            let seconds = drops ? 0.62 : 0.4
            if drops { start += 0.08 } // First the notch needs to be open where he lands.
            let arrival: [(keyPath: String, values: [CGFloat], times: [NSNumber])] = drops
                ? [
                    ("transform.translation.y", [bounds.height * 1.5, 0, bounds.height * 0.06, 0, 0], [0, 0.42, 0.6, 0.76, 1]),
                    ("transform.scale.y", [1.06, 1.06, 0.84, 1.05, 0.98, 1], [0, 0.4, 0.5, 0.68, 0.86, 1]),
                    ("transform.scale.x", [0.95, 0.95, 1.1, 0.97, 1.01, 1], [0, 0.4, 0.5, 0.68, 0.86, 1]),
                ]
                : [
                    ("transform.scale.y", [0.84, 1.07, 0.98, 1], [0, 0.45, 0.75, 1]),
                    ("transform.scale.x", [1.08, 0.96, 1.01, 1], [0, 0.45, 0.75, 1]),
                ]
            for (keyPath, values, times) in arrival {
                let move = CAKeyframeAnimation(keyPath: keyPath)
                move.values = values
                move.keyTimes = times
                move.duration = seconds
                move.beginTime = start
                move.fillMode = .backwards
                move.timingFunctions = times.dropFirst().enumerated().map { index, _ in
                    CAMediaTimingFunction(name: drops && index == 0 ? .easeIn : .easeInEaseOut)
                }
                picture.add(move, forKey: "arrival.\(keyPath)")
            }
            start += seconds
        }
        entrance = nil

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
