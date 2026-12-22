import AppKit
import CoreGraphics
import Foundation
import AsuraNotchCore
import SwiftUI

enum NotchStatus: Equatable {
    case closed
    case opened
    case popping
}

enum NotchOpenReason: Equatable {
    case click
    case hover
    case notification
    case boot
}

enum TrackedEventIngress {
    case bridge
    case rollout
}

// MARK: - v6 island preferences

/// What the closed island renders in the right slot. Chosen in the
/// Personalization tab; the pill layout only varies by content width.
enum NotchRightSlot: String, CaseIterable, Identifiable, Sendable {
    case count   // "×N" badge
    case agents  // colored dot stack, one per active agent tool
    case none    // pill collapses — useful if you just want the bars

    var id: String { rawValue }
}

/// What the closed island renders in the center label (external displays
/// only — on MacBook the physical notch covers this space so we suppress
/// the label regardless).
enum NotchCenterLabel: String, CaseIterable, Identifiable, Sendable {
    case sessionName  // e.g. "asura-notch"
    case agentAction  // e.g. "Claude · editing"
    case off

    var id: String { rawValue }
}

// MARK: - v8 island preferences

enum NotchAppearanceDisplayProfile: String, CaseIterable, Identifiable, Sendable {
    case notch
    case topBar

    var id: String { rawValue }
}

struct NotchAppearancePreferences: Equatable, Sendable {
    var rightSlot: NotchRightSlot = .count
    var centerLabel: NotchCenterLabel = .agentAction
    var usageDisplay: NotchUsageDisplay = .compact
    var sessionStateIndicator: NotchSessionStateIndicator = .animatedDot
    var sessionGroup: NotchSessionGroup = .none
    var sessionSort: NotchSessionSort = .attention
    var completedStaleThreshold: NotchCompletedStaleThreshold = .fiveMinutes
    var background: NotchBackgroundStyle = .graphite
}

/// Fill color of the island surface (closed pill and opened panel).
/// `black` matches the physical MacBook notch exactly, so the island
/// blends into the hardware cutout instead of reading as dark grey.
enum NotchBackgroundStyle: String, CaseIterable, Identifiable, Sendable {
    case graphite
    case black

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .graphite: V6Palette.ink
        case .black:    Color.black
        }
    }

    /// Hairline drawn around the opened surface. It separates graphite from
    /// the wallpaper, but on pure black it outlines the notch it should hide.
    var openedEdgeStrokeOpacity: Double {
        switch self {
        case .graphite: 0.07
        case .black:    0
        }
    }
}

enum NotchUsageDisplay: String, CaseIterable, Identifiable, Sendable {
    case hidden
    case compact

    var id: String { rawValue }
}

enum NotchSessionStateIndicator: String, CaseIterable, Identifiable, Sendable {
    case animatedDot
    case bar
    case glyph
    case tint

    var id: String { rawValue }

    func timelineInterval(presence: NotchSessionPresence, isActionable: Bool) -> TimeInterval? {
        guard self == .animatedDot else { return nil }
        return presence == .running || isActionable ? 1.0 / 15.0 : nil
    }
}

enum NotchSessionGroup: String, CaseIterable, Identifiable, Sendable {
    case none
    case state
    case agent
    case project

    var id: String { rawValue }
}

enum NotchSessionSort: String, CaseIterable, Identifiable, Sendable {
    case attention
    case lastUpdate

    var id: String { rawValue }
}

enum NotchCompletedStaleThreshold: String, CaseIterable, Identifiable, Sendable {
    case twoMinutes
    case fiveMinutes
    case tenMinutes
    case twentyMinutes
    case never

    var id: String { rawValue }

    var seconds: TimeInterval {
        switch self {
        case .twoMinutes:    return 2 * 60
        case .fiveMinutes:   return 5 * 60
        case .tenMinutes:    return 10 * 60
        case .twentyMinutes: return 20 * 60
        case .never:         return .infinity
        }
    }
}

struct NotchSessionSection: Identifiable {
    let id: String
    let title: String
    let sessions: [AgentSession]
}
