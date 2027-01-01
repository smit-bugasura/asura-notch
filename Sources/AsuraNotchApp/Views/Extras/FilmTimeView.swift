import SwiftUI

/// What can be seen of Asura during a film.
struct FilmTimeView: View {
    let model: AppModel
    /// The camera's height; he starts below it.
    let cameraHeight: CGFloat

    private var film: FilmTime { model.extras.film }

    var body: some View {
        let lang = model.lang
        let caller = model.notchStatus == .closed && !film.saysGoodbye ? film.caller : nil
        ZStack(alignment: .top) {
            if film.saysGoodbye, model.notchStatus == .closed {
                HStack(spacing: 12) {
                    if model.asura.isEnabled {
                        AsuraView(mood: .nap, style: .body, size: 58, art: "item-16", animated: model.asura.isAnimated)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lang.t("film.goodbye")).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                        Text(lang.t("film.goodbye.note")).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                    }
                    .fixedSize()
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 9)
                .padding(.top, cameraHeight)
                .background(UnevenRoundedRectangle(bottomLeadingRadius: 22, bottomTrailingRadius: 22, style: .continuous).fill(.black))
                .transition(.move(edge: .top))
            }
            if let caller {
                ZStack(alignment: .top) {
                    if model.asura.isEnabled {
                        AsuraView(mood: .ask, style: .body, size: 104, art: "pose-9", animated: model.asura.isAnimated)
                            .rotationEffect(.degrees(180))
                            .offset(y: -30)
                    }
                    Text(lang.t("film.call", caller.completionReplyRecipientName))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(.black, in: Capsule())
                        .fixedSize()
                        .offset(x: model.asura.isEnabled ? 122 : 0, y: 26)
                }
                .frame(width: FilmTime.callSize.width + 60, height: FilmTime.callSize.height, alignment: .top)
                .transition(.move(edge: .top))
                // He comes out from behind the camera.
                .clipped()
                .padding(.top, cameraHeight)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .animation(.spring(response: 0.5, dampingFraction: 0.72), value: caller?.id)
        .animation(.spring(response: 0.42, dampingFraction: 0.84), value: film.saysGoodbye)
        .allowsHitTesting(false)
    }
}
