import SwiftUI
import AsuraNotchCore

enum NotchDesignPalette {
    enum Status {
        static let waitingAggregate = Color(red: 1, green: 0.62, blue: 0.24)
        static let waitingForApproval = Color(red: 1, green: 0.62, blue: 0.24)
        static let waitingForAnswer = Color(red: 1, green: 0.62, blue: 0.24)
        static let running = Color(red: 0.36, green: 0.62, blue: 1)
        static let completed = Color(red: 0.3, green: 0.82, blue: 0.48)
        static let failed = Color(red: 1, green: 0.44, blue: 0.42)
        static let inactive = V6Palette.paper.opacity(0.38)
        static let idle = V6Palette.paper.opacity(0.35)

        static func tint(for phase: SessionPhase) -> Color {
            switch phase {
            case .waitingForApproval:
                waitingForApproval
            case .waitingForAnswer:
                waitingForAnswer
            case .running:
                running
            case .completed:
                completed
            }
        }

        static func tint(for phase: SessionPhase, presence: NotchSessionPresence) -> Color {
            if phase == .waitingForApproval || phase == .waitingForAnswer {
                return tint(for: phase)
            }

            switch presence {
            case .running:
                return running
            case .active:
                return completed
            case .inactive:
                return inactive
            }
        }
    }
}
