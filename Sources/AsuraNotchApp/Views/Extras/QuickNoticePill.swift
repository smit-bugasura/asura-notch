import SwiftUI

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
