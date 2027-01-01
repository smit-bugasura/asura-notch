import SwiftUI

private struct ContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Auto-height container: renders content directly (auto-sizing).
/// When content exceeds maxHeight, it scrolls and dissolves at the bottom.
struct AutoHeightScrollView<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder let content: () -> Content
    @State private var contentHeight: CGFloat = 0

    private var isScrollable: Bool { contentHeight > maxHeight }

    var body: some View {
        // Always use ScrollView so the content gets unconstrained vertical
        // space for measurement.  Without this, a tight parent window can
        // cap the GeometryReader measurement, making long content appear
        // truncated instead of scrollable.
        let fade: CGFloat = isScrollable ? 24 : 0
        ScrollView(.vertical) {
            content()
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(key: ContentHeightKey.self, value: geo.size.height)
                    }
                )
                .onPreferenceChange(ContentHeightKey.self) { height in
                    if height > 0 { contentHeight = height }
                }
                .padding(.bottom, fade)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(isScrollable ? .automatic : .hidden)
        // Right on the first layout pass, so the notch can be sized before it opens.
        .frame(maxHeight: maxHeight)
        .fixedSize(horizontal: false, vertical: true)
        .mask {
            BottomFade(height: fade)
        }
    }
}

/// As a mask: everything shows, but dissolves at the bottom.
struct BottomFade: View {
    let height: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: height)
        }
    }
}

/// The app a session runs in, as the place a click leads to.
struct TerminalBadge: View {
    let name: String

    var body: some View {
        HStack(spacing: 4) {
            Text(name)
            Image(systemName: "arrow.up.forward").font(.system(size: 9, weight: .semibold))
        }
    }
}

struct NotchActionButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary }

    let kind: Kind
    var expands = false
    var height: CGFloat = NotchShape.contentRadius * 2

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let isPrimary = kind == .primary && isEnabled
        return configuration.label
            .font(.system(size: 13, weight: isPrimary ? .semibold : .medium))
            .foregroundStyle(isPrimary ? .black : .white.opacity(isEnabled ? 0.9 : 0.35))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: expands ? .infinity : nil)
            .padding(.horizontal, 14)
            .frame(height: height)
            .background(.white.opacity(isPrimary ? (isHovered ? 0.86 : 1) : isHovered && isEnabled ? 0.18 : 0.1), in: Capsule(style: .circular))
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .onHover { isHovered = $0 }
    }
}
