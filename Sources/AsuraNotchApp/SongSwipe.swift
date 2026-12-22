import AppKit
import SwiftUI

/// Decides whether two fingers on the trackpad mean "next song" or just scrolling.
struct SongSwipe {
    private static let distance: CGFloat = 60
    /// A slow drag is not a swipe.
    private static let longest: TimeInterval = 0.6

    private var start: TimeInterval?
    private var moved = CGSize.zero

    /// The player's command, once per swipe. `x` is negative when the fingers move left.
    mutating func command(phase: NSEvent.Phase, x: CGFloat, y: CGFloat, at time: TimeInterval) -> String? {
        if phase == .began {
            start = time
            moved = .zero
        }
        guard let start, phase == .began || phase == .changed else {
            // The fingers are gone; what still rolls on doesn't count.
            self.start = nil
            return nil
        }
        moved.width += x
        moved.height += y
        guard time - start <= Self.longest, abs(moved.width) >= Self.distance, abs(moved.width) > abs(moved.height) * 2.5 else { return nil }
        self.start = nil
        return moved.width < 0 ? "next track" : "previous track"
    }
}

/// Listens for swipes over the view it lies behind. SwiftUI has no scroll gesture on macOS 14.
struct SongSwipeArea: NSViewRepresentable {
    let onSwipe: (String) -> Void

    func makeNSView(context: Context) -> SwipeView { SwipeView() }
    func updateNSView(_ view: SwipeView, context: Context) { view.onSwipe = onSwipe }

    final class SwipeView: NSView {
        var onSwipe: ((String) -> Void)?
        private var swipe = SongSwipe()
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                MainActor.assumeIsolated { self?.scrolled(event) }
                return event
            }
        }

        private func scrolled(_ event: NSEvent) {
            guard event.window === window, event.hasPreciseScrollingDeltas,
                  bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
            // Counts how the fingers move, whichever way the user lets content scroll.
            let direction: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
            if let command = swipe.command(
                phase: event.phase, x: event.scrollingDeltaX * direction, y: event.scrollingDeltaY, at: event.timestamp
            ) { onSwipe?(command) }
        }
    }
}
