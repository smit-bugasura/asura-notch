import SwiftUI

/// Optional features the user can switch on in Settings.
enum NotchFeature: String, CaseIterable, Codable {
    case todo, music, meeting, focus, usage, recap, outfits, icons
    case diff, plans, shortcuts, restart, usageAlerts, tasks, battery, headphones, shelf, clipboard, sameFile
    case crew, trail, branch, memory, fuse, treasure, film
    case messages, goals, changes, callAgain, confirm, glow, quiet

    /// Shown as their own group in Settings.
    static let requestFeatures: [NotchFeature] = [.diff, .plans, .shortcuts, .callAgain, .confirm, .glow, .restart]
    static let sessionFeatures: [NotchFeature] = [.messages, .goals, .changes, .crew, .trail, .branch, .memory, .icons, .outfits, .sameFile, .tasks]
    static let limitFeatures: [NotchFeature] = [.fuse, .treasure, .usageAlerts, .usage]

    /// A Mac without a battery has nothing to tell about it.
    @MainActor
    var isAvailable: Bool { self != .battery || LidAwake.battery() != nil }

    var color: Color {
        switch self {
        case .todo: .orange
        case .music: .pink
        case .meeting: .blue
        case .focus: .red
        case .usage: .yellow
        case .recap: .green
        case .outfits: .purple
        case .icons: .cyan
        case .diff: .green
        case .plans: .indigo
        case .shortcuts: .gray
        case .restart: .teal
        case .usageAlerts: .orange
        case .tasks: .brown
        case .battery: .green
        case .headphones: .blue
        case .shelf: .cyan
        case .clipboard: .indigo
        case .sameFile: .orange
        case .crew: .red
        case .trail: .blue
        case .branch: .green
        case .memory: .purple
        case .fuse: .orange
        case .treasure: .yellow
        case .film: .indigo
        case .messages: .blue
        case .goals: .teal
        case .changes: .green
        case .callAgain: .orange
        case .confirm: .green
        case .glow: .yellow
        case .quiet: .purple
        }
    }

    var icon: String {
        switch self {
        case .todo: "checklist"
        case .music: "music.note"
        case .meeting: "calendar"
        case .focus: "timer"
        case .usage: "gauge.with.dots.needle.67percent"
        case .recap: "chart.bar.fill"
        case .outfits: "paintpalette.fill"
        case .icons: "square.grid.2x2.fill"
        case .diff: "plus.forwardslash.minus"
        case .plans: "list.bullet.clipboard.fill"
        case .shortcuts: "command"
        case .restart: "arrow.clockwise"
        case .usageAlerts: "bell.badge.fill"
        case .tasks: "server.rack"
        case .battery: "battery.100percent.bolt"
        case .headphones: "headphones"
        case .shelf: "tray.full.fill"
        case .clipboard: "doc.on.clipboard"
        case .sameFile: "exclamationmark.triangle.fill"
        case .crew: "person.3.fill"
        case .trail: "point.topleft.down.to.point.bottomright.curvepath.fill"
        case .branch: "arrow.triangle.branch"
        case .memory: "brain"
        case .fuse: "flame.fill"
        case .treasure: "dollarsign.circle.fill"
        case .film: "film.fill"
        case .messages: "arrow.up.message.fill"
        case .goals: "checklist.checked"
        case .changes: "plus.forwardslash.minus"
        case .callAgain: "bell.and.waves.left.and.right.fill"
        case .confirm: "checkmark.circle.fill"
        case .glow: "light.max"
        case .quiet: "moon.fill"
        }
    }
}
