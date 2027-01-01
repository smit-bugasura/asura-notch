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
