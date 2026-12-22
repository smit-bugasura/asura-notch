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
    case sign    // one sign for all sessions: working, needs you or done
    case count   // "×N" badge
    case agents  // colored dot stack, one per active agent tool
    case usage   // how much of the 5-hour limit is used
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
    var rightSlot: NotchRightSlot = .sign
    var centerLabel: NotchCenterLabel = .agentAction
    var usageDisplay: NotchUsageDisplay = .compact
    var sessionStateIndicator: NotchSessionStateIndicator = .animatedDot
    var sessionGroup: NotchSessionGroup = .none
    var sessionSort: NotchSessionSort = .attention
    var completedStaleThreshold: NotchCompletedStaleThreshold = .fiveMinutes
    var idleSessions: NotchIdleSessions = .oneLine
    var background: NotchBackgroundStyle = .graphite
}

/// Fill color of the island surface (closed pill and opened panel).
/// `black` matches the physical MacBook notch exactly, so the island
/// blends into the hardware cutout instead of reading as dark grey.
enum NotchBackgroundStyle: String, CaseIterable, Identifiable, Sendable {
    case graphite
    case black
    /// See-through Liquid Glass once the notch opens. Closed, it stays black like the camera housing.
    case glass

    var id: String { rawValue }

    /// Glass needs macOS 26; before that it is black and Settings does not offer it.
    static var available: [NotchBackgroundStyle] {
        if #available(macOS 26, *) { allCases } else { [.graphite, .black] }
    }

    var color: Color {
        switch self {
        case .graphite: V6Palette.ink
        case .black, .glass: Color.black
        }
    }

    /// Stand-in for the small pictures in Settings.
    var previewColor: Color {
        self == .glass ? .black.opacity(0.42) : color
    }

    /// Hairline drawn around the opened surface. It separates graphite from
    /// the wallpaper, but on pure black it outlines the notch it should hide.
    var openedEdgeStrokeOpacity: Double {
        switch self {
        case .graphite: 0.07
        case .black, .glass: 0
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

/// How the list shows sessions that have been quiet for a while.
enum NotchIdleSessions: String, CaseIterable, Identifiable, Sendable {
    case oneLine
    case twoLines
    case hidden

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

extension Color {
    static func usage(_ percent: Double) -> Color {
        switch percent {
        case 90...: .red.opacity(0.95)
        case 70..<90: .orange.opacity(0.95)
        default: .green.opacity(0.95)
        }
    }
}

struct NotchSessionSection: Identifiable {
    let id: String
    let title: String
    let sessions: [AgentSession]
}
