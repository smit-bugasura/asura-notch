import IOKit.ps
import SwiftUI

/// A few words beside the camera that leave by themselves. A new one takes the place of the last.
struct QuickNotice: Equatable, Identifiable {
    static let duration: Duration = .seconds(4)

    let id = UUID()
    let icon: String
    let tint: Color
    let title: String
    let value: String
}

/// As tall as the closed notch, so it never covers what is below.
struct QuickNoticePill: View {
    private static let sideWidth: CGFloat = 132

    let notice: QuickNotice
    let height: CGFloat
    /// Nothing can be seen behind the camera; without one the two sides move together.
    let cameraWidth: CGFloat
    let background: Color

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: notice.icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(notice.tint)
                Text(notice.title).foregroundStyle(.white.opacity(0.92))
            }
            .frame(width: Self.sideWidth, alignment: .leading)
            Color.clear.frame(width: max(cameraWidth, 16))
            Text(notice.value)
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.62))
                .truncationMode(.tail)
                .frame(width: Self.sideWidth, alignment: .trailing)
        }
        .font(.system(size: 12.5, weight: .medium))
        .lineLimit(1)
        .padding(.horizontal, 16)
        .frame(height: height)
        .background(V6ClosedPillShape().fill(background))
        .accessibilityElement(children: .combine)
    }
}

/// Tells when the charger comes or goes and when the battery runs low.
/// macOS reports every change, so nothing runs in between.
@MainActor
final class BatteryWatch {
    enum News: Equatable {
        case pluggedIn, unplugged, low
    }

    private var last: LidAwake.Battery?
    private var source: CFRunLoopSource?
    private let onNews: (News, Int) -> Void

    init(onNews: @escaping (News, Int) -> Void) {
        self.onNews = onNews
        last = LidAwake.battery()
        let context = Unmanaged.passUnretained(self).toOpaque()
        source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let watch = Unmanaged<BatteryWatch>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { watch.changed() }
        }, context)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode) }
    }

    isolated deinit {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode) }
    }

    private func changed() {
        guard let now = LidAwake.battery() else { return }
        defer { last = now }
        if let last, let news = Self.news(from: last, to: now) { onNews(news, now.percent) }
    }

    nonisolated static func news(from old: LidAwake.Battery, to new: LidAwake.Battery) -> News? {
        if old.isUnplugged != new.isUnplugged { return new.isUnplugged ? .unplugged : .pluggedIn }
        guard new.isUnplugged else { return nil }
        return [20, 10].contains { old.percent > $0 && new.percent <= $0 } ? .low : nil
    }
}
