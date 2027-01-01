import Foundation
import IOKit.ps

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
