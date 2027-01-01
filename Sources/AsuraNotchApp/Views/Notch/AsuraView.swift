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
    private static var eyes: [String: [Eye]] = [:]

    private enum Entrance { case drop, hop }

    /// One eye, measured in parts of the picture's width and height from its bottom left.
    struct Eye: Equatable {
        /// The pupil as it was drawn.
        let pupil: CGRect
        /// Its middle when he looks straight ahead, and how far it goes from there.
        let center: CGPoint
        let reach: CGSize
    }

    private let picture = CALayer()
    /// Lie exactly over the picture: the whites of his eyes with the pupils in them, and his closed eyes.
    private let eyeballs = CALayer()
    private let lids = CALayer()
    private var pupils: [(layer: CALayer, eye: Eye)] = []
    /// Where he looks, from -1 to 1 to the right and up. Zero is straight ahead.
    private var gaze = CGPoint.zero
    private var pointer = CGPoint.zero
    private var pointerMovedAt: ContinuousClock.Instant?
    private var nextGlance = ContinuousClock.now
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
    private var gazeTask: Task<Void, Never>?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = CALayer()
        layer?.masksToBounds = false
        let clip = CALayer()
        for part in [picture, eyeballs, clip, lids] {
            part.actions = ["contents": NSNull(), "hidden": NSNull(), "bounds": NSNull(), "position": NSNull(), "anchorPoint": NSNull()]
        }
        for part in [eyeballs, clip] { part.contentsRect = CGRect(x: 0, y: 0, width: 0.5, height: 1) }
        eyeballs.mask = clip // Pupils go no further than the edge of the eye.
        lids.isHidden = true
        picture.addSublayer(eyeballs)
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
                  // The eyes are two pictures side by side.
                  data: nil,
                  width: Int((CGFloat(height) * aspectRatio).rounded()) * (full.width > full.height * 2 ? 2 : 1), height: height,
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

    /// Finds the eyes in a picture with the empty eyeballs on its left half and the pupils on its right.
    static func eyes(in name: String) -> [Eye] {
        if let cached = eyes[name] { return cached }
        // Only measured here, so this large copy is not kept unless it is also on screen.
        let key = "\(name)@240", isShown = images[key] != nil
        defer { if !isShown { images[key] = nil } }
        guard let image = image(name, height: 240), let data = image.dataProvider?.data as Data? else { return [] }
        let width = image.width / 2, height = image.height

        /// The box around everything solid in these columns, from the bottom left.
        func box(_ columns: Range<Int>) -> CGRect {
            var box = CGRect.null
            for x in columns {
                for row in 0..<height where data[row * image.bytesPerRow + x * 4 + 3] > 128 {
                    box = box.union(CGRect(x: x, y: height - 1 - row, width: 1, height: 1))
                }
            }
            return box
        }

        // The nose keeps the two eyes apart, so each one is a run of columns.
        let filled = (0..<width).filter { !box($0..<$0 + 1).isNull }
        let starts = filled.filter { !filled.contains($0 - 1) }
        eyes[name] = starts.compactMap { start in
            let end = (start..<width).first { !filled.contains($0) } ?? width
            let ball = box(start..<end), pupil = box(start + width..<end + width).offsetBy(dx: -CGFloat(width), dy: 0)
            guard !pupil.isNull else { return nil }
            let unit = CGAffineTransform(scaleX: 1 / CGFloat(width), y: 1 / CGFloat(height))
            return Eye(
                pupil: pupil.applying(unit),
                // Drawn a little cross-eyed; most of that goes when he looks ahead.
                center: CGPoint(x: ball.midX + 0.4 * (pupil.midX - ball.midX), y: ball.midY + 0.4 * (pupil.midY - ball.midY)).applying(unit),
                reach: CGSize(width: 0.4 * (ball.width - pupil.width), height: 0.3 * (ball.height - pupil.height)).applying(unit)
            )
        }
        return eyes[name] ?? []
    }

    /// Pictures shown in turn, with how long each one stays.
    static func faceFrames(for mood: AsuraMood) -> [(name: String, seconds: Double)] {
        switch mood {
        case .hello: return [("asura-face-4", 1.6), ("asura-face-1", 1.4)]
        case .ask, .meeting, .nap: return [("asura-face-9", 0)]
        case .tired: return [("asura-face-8", 0)]
        case .done, .music: return [("asura-face-2", 2.2), ("asura-face-3", 1.4)]
        case .fail: return [("asura-face-7", 0)]
        // Friendly while he works; his eyes show that he is busy.
        case .code, .read, .search, .run, .plan, .test, .idle: return [("asura-face-1", 0)]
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
        for part in [eyeballs, eyeballs.mask, lids] { part?.frame = picture.bounds }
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
        let id = name.replacing("asura-art-", with: "").replacing("asura-face-", with: "face-")
        lids.contents = Self.image("asura-lids-\(id)", height: pixelHeight)

        // A few pictures have no such eyes, like the laughing one; they stay as drawn.
        let open = Self.image("asura-eyes-\(id)", height: pixelHeight)
        eyeballs.isHidden = open == nil
        eyeballs.contents = open
        eyeballs.mask?.contents = open
        pupils.forEach { $0.layer.removeFromSuperlayer() }
        pupils = open == nil ? [] : Self.eyes(in: "asura-eyes-\(id)").map { eye in
            let pupil = CALayer()
            pupil.actions = ["contents": NSNull(), "bounds": NSNull()] // Its place may move softly.
            // Whole pixels, with room for the soft edge, keep it as sharp as the rest.
            let size = CGSize(width: picture.bounds.width / bounds.height * CGFloat(pixelHeight), height: CGFloat(pixelHeight))
            let part = eye.pupil.applying(CGAffineTransform(scaleX: size.width, y: size.height)).insetBy(dx: -1.5, dy: -1.5).integral
            pupil.contents = open
            pupil.contentsRect = CGRect(
                x: 0.5 + part.minX / size.width / 2, y: part.minY / size.height,
                width: part.width / size.width / 2, height: part.height / size.height
            )
            let points = bounds.height / size.height
            pupil.bounds = CGRect(x: 0, y: 0, width: part.width * points, height: part.height * points)
            eyeballs.addSublayer(pupil)
            return (pupil, eye)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        placePupils()
        CATransaction.commit()
    }

    // MARK: - Looking around

    private func placePupils() {
        let size = picture.bounds.size
        let pixel = bounds.height / CGFloat(max(pixelHeight, 1))
        for (pupil, eye) in pupils {
            let x = eye.center.x - eye.pupil.midX + gaze.x * eye.reach.width
            let y = eye.center.y - eye.pupil.midY + gaze.y * eye.reach.height
            // Moves by whole pixels from where it was drawn.
            let part = eye.pupil.applying(CGAffineTransform(scaleX: size.width / pixel, y: size.height / pixel)).insetBy(dx: -1.5, dy: -1.5).integral
            pupil.position = CGPoint(
                x: (part.midX + (x * size.width / pixel).rounded()) * pixel,
                y: (part.midY + (y * size.height / pixel).rounded()) * pixel
            )
        }
    }

    private func look(_ gaze: CGPoint) {
        guard gaze != self.gaze else { return }
        self.gaze = gaze
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.13)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        placePupils()
        CATransaction.commit()
    }

    /// Looks where there is something to see, and returns how long to wait before looking again.
    private func lookAround() -> Duration {
        let now = ContinuousClock.now
        // Open and in view, his eyes follow the pointer while it moves.
        let followsPointer = style == .body && window?.occlusionState.contains(.visible) == true
        if followsPointer, let window {
            let location = NSEvent.mouseLocation
            if location != pointer, pointer != .zero { pointerMovedAt = now }
            pointer = location
            if let pointerMovedAt, now - pointerMovedAt < .seconds(2) {
                let eyes = window.convertPoint(toScreen: convert(CGPoint(x: bounds.midX, y: bounds.height * 0.65), to: nil))
                let far = max(hypot(pointer.x - eyes.x, pointer.y - eyes.y), 120)
                look(CGPoint(x: (pointer.x - eyes.x) / far, y: (pointer.y - eyes.y) / far))
                nextGlance = now + .seconds(1)
            }
        }
        if now >= nextGlance {
            let seconds: Double
            switch mood {
            case .code, .read, .plan, .test, .run:
                // Reads along a line of the work in front of him, then looks up for a while.
                if gaze.y < 0, gaze.x < 0.7 {
                    look(CGPoint(x: gaze.x + 0.5, y: gaze.y))
                    seconds = .random(in: 0.35...0.6)
                } else if gaze == .zero {
                    look(CGPoint(x: -0.8, y: -0.5))
                    seconds = 0.5
                } else {
                    look(.zero)
                    seconds = .random(in: 2.5...5)
                }
            case .search:
                look(CGPoint(x: gaze.x > 0 ? -0.95 : 0.95, y: .random(in: -0.5...0.4)))
                seconds = .random(in: 0.7...1.5)
            case .fail:
                look(CGPoint(x: 0, y: gaze == .zero ? -0.8 : 0))
                seconds = .random(in: 2...4)
            case .idle, .tired, .music, .done:
                look(gaze == .zero ? CGPoint(x: [-0.8, 0.8].randomElement()!, y: .random(in: -0.4...0.4)) : .zero)
                seconds = .random(in: 2.5...6)
            case .hello, .ask, .meeting, .nap, nil:
                look(.zero) // Straight at you.
                seconds = 4
            }
            nextGlance = now + .seconds(seconds)
        }
        return followsPointer ? .milliseconds(90) : nextGlance - now
    }

    private func restart() {
        frameTask?.cancel()
        blinkTask?.cancel()
        gazeTask?.cancel()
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
            nextGlance = .now + .seconds(0.4)
            gazeTask = Task { [weak self] in
                while let pause = self?.lookAround(), (try? await Task.sleep(for: pause)) != nil {}
            }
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
            // In the closed notch he cheers three times; then only his face goes on.
            loop.repeatCount = style == .face && mood == .done ? 3 : .infinity
            loop.beginTime = start
            loop.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 24)
            picture.add(loop, forKey: keyPath)
        }
    }

    private func motion(for mood: AsuraMood) -> [(keyPath: String, values: [CGFloat], seconds: Double)] {
        let turn = "transform.rotation.z", lift = "transform.translation.y", stretch = "transform.scale.y"
        let hop = bounds.height * 0.08
        if style == .face {
            // The closed notch is always in view, so his head stays calm unless something needs you.
            switch mood {
            case .code, .read, .search, .run, .plan, .test: return [(turn, [-0.03, 0.03, -0.03], 5.0)]
            // Two hops, then a rest.
            case .ask: return [(lift, [0, hop * 1.3, 0, hop * 0.8, 0, 0, 0, 0, 0, 0, 0], 2.6)]
            default: break
            }
        }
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
