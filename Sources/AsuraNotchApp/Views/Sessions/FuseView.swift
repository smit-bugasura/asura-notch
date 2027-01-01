import SwiftUI

/// The line under Asura, burning down when a limit ends before it resets.
/// From left to right it is the limit's whole period.
struct FuseView: View {
    static func height(for model: AppModel) -> CGFloat {
        model.extras.fuse() == nil ? 0 : model.extras.showsCurve ? LimitCurve.height : 40
    }

    /// When something happens, with the day if that is not today.
    static func time(_ date: Date, from now: Date = .now) -> String {
        Calendar.current.isDate(date, inSameDayAs: now)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }

    let fuse: LimitFuse
    let now: Date
    let lang: LanguageManager

    var body: some View {
        VStack(spacing: 6) {
            FuseLine(fuse: fuse, now: now)
            GeometryReader { geometry in
                let out = lang.t("fuse.runsOut", Self.time(fuse.runsOutAt, from: now))
                let ends = HStack {
                    Text(fuse.name(in: lang)).foregroundStyle(.white.opacity(0.55))
                    Spacer()
                    Text(lang.t("fuse.resets", Self.time(fuse.resetsAt, from: now))).foregroundStyle(.white.opacity(0.45))
                }
                // Stays clear of the words at both ends.
                let x = min(max(geometry.size.width * fuse.position(of: fuse.runsOutAt), 190), geometry.size.width - 185)
                ZStack(alignment: .leading) {
                    ends
                    Text(out)
                        .fontWeight(.semibold)
                        .foregroundStyle(NotchDesignPalette.Status.waitingAggregate)
                        .fixedSize()
                        .frame(width: 1)
                        .offset(x: x)
                }
            }
            .frame(height: 14)
            .font(.system(size: 11.5).monospacedDigit())
            .lineLimit(1)
        }
        .frame(height: 40, alignment: .top)
        .accessibilityElement(children: .combine)
    }
}

struct FuseLine: View {
    let fuse: LimitFuse
    let now: Date
    var sparkScale: CGFloat = 1

    private static let gold = Color(red: 1, green: 0.8, blue: 0.3)
    private static let amber = Color(red: 1, green: 0.62, blue: 0.24)

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let start = width * fuse.position(of: now), end = max(start, width * fuse.position(of: fuse.runsOutAt))
            ZStack(alignment: .leading) {
                Path { path in
                    path.move(to: CGPoint(x: 0, y: 4))
                    path.addLine(to: CGPoint(x: width, y: 4))
                }
                .stroke(.white.opacity(0.2), style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
                Capsule()
                    .fill(LinearGradient(colors: [Self.gold, Self.amber], startPoint: .leading, endPoint: .trailing))
                    .frame(width: end - start, height: 3)
                    .offset(x: start)
                Circle().fill(Self.amber).frame(width: 7, height: 7).offset(x: end - 3.5)
                spark.offset(x: start)
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }

    private var spark: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(
                    colors: [Self.amber.opacity(0.75), Self.amber.opacity(0)], center: .center, startRadius: 0, endRadius: 15 * sparkScale
                ))
                .frame(width: 30 * sparkScale, height: 30 * sparkScale)
            ForEach(0..<8, id: \.self) { ray in
                Capsule()
                    .fill(ray.isMultiple(of: 2) ? .white : Self.gold)
                    .frame(width: 1.3 * sparkScale, height: (ray.isMultiple(of: 2) ? 6 : 4) * sparkScale)
                    .offset(y: -6.5 * sparkScale)
                    .rotationEffect(.degrees(Double(ray) * 45 + 12))
            }
            Circle().fill(.white).frame(width: 5.5 * sparkScale, height: 5.5 * sparkScale)
        }
        .frame(width: 1, height: 8)
    }
}
