import AsuraNotchCore
import SwiftUI

/// Claude's work at API prices: every day is a stack of coins.
struct TreasureView: View {
    static let height: CGFloat = 160
    private static let days = 30
    private static let maxCoins = 13

    let model: AppModel
    let now: Date
    @State private var hoveredDay: Int?

    static func dollars(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")).precision(.fractionLength(value > 0 && value < 10 ? 2 : 0)))
    }

    /// "Opus 5.6" for `claude-opus-5-6`, with or without a date at the end.
    static func name(of model: String) -> String {
        guard let match = model.firstMatch(of: /claude-([a-z]+)-(\d+)(?:-(\d{1,2})(?!\d))?/) else { return model }
        return "\(match.1.capitalized) \(match.2)" + (match.3.map { ".\($0)" } ?? "")
    }

    /// What one coin is worth, so that the highest stack still fits.
    static func coinValue(forHighestDay cost: Double) -> Double {
        [1, 2, 3, 5, 10, 15, 20, 30, 50, 75, 100, 150, 200, 300, 500].first { cost / $0 <= Double(maxCoins) } ?? (cost / Double(maxCoins)).rounded(.up)
    }

    /// The last 30 days, oldest first.
    static func lastDays(of costs: ClaudeCosts, now: Date) -> [(date: Date, models: [String: Double])] {
        (0..<days).reversed().compactMap { ago in
            Calendar.current.date(byAdding: .day, value: -ago, to: now).map { ($0, costs.days[ClaudeCosts.key(for: $0)] ?? [:]) }
        }
    }

    var body: some View {
        let lang = model.lang
        let days = Self.lastDays(of: model.extras.logs.costs, now: now)
        let totals = days.map { $0.models.values.reduce(0, +) }
        let coin = Self.coinValue(forHighestDay: totals.max() ?? 0)
        VStack(spacing: 9) {
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(days.indices, id: \.self) { day in
                    stack(
                        // A little work is still a coin.
                        coins: totals[day] > 0 ? max(1, Int((totals[day] / coin).rounded())) : 0,
                        isToday: day == days.count - 1
                    )
                    .frame(maxWidth: .infinity)
                    .frame(height: 108, alignment: .bottom)
                    .opacity(hoveredDay == nil || hoveredDay == day ? 1 : 0.4)
                    .contentShape(Rectangle())
                    .onHover { isInside in
                        if isInside { hoveredDay = day } else if hoveredDay == day { hoveredDay = nil }
                    }
                    .accessibilityElement()
                    .accessibilityLabel(describe(days[day], total: totals[day]))
                }
            }
            ZStack {
                if let hoveredDay {
                    Text(describe(days[hoveredDay], total: totals[hoveredDay])).foregroundStyle(.white.opacity(0.85))
                } else {
                    HStack {
                        Text(days.first?.date.formatted(.dateTime.month(.abbreviated).day()) ?? "")
                        Spacer()
                        Text(lang.t("treasure.today")).foregroundStyle(.white.opacity(0.85))
                    }
                    Text(totals.contains { $0 > 0 } ? lang.t("treasure.coin", Self.dollars(coin)) : lang.t(
                        model.extras.logs.hasReadCosts ? "treasure.empty" : "treasure.counting"
                    ))
                }
            }
            .font(.system(size: 11.5).monospacedDigit())
            .foregroundStyle(.white.opacity(0.45))
            .lineLimit(1)
            .frame(height: 14)
        }
        .padding(.top, 14)
        .frame(height: Self.height, alignment: .top)
        .animation(.easeOut(duration: 0.15), value: hoveredDay)
    }

    private func describe(_ day: (date: Date, models: [String: Double]), total: Double) -> String {
        let models = day.models.sorted { $0.value > $1.value }.prefix(3).map { "\(Self.name(of: $0.key)) \(Self.dollars($0.value))" }
        return ([day.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()), Self.dollars(total)]
            + (models.count > 1 ? models : models.map { String($0.prefix { $0 != "$" }).trimmingCharacters(in: .whitespaces) }))
            .joined(separator: "  ·  ")
    }

    private func stack(coins: Int, isToday: Bool) -> some View {
        let width: CGFloat = model.asura.panelWidth == .compact ? 13 : 18
        return ZStack(alignment: .bottom) {
            if coins == 0 { Capsule().fill(.white.opacity(0.1)).frame(width: width - 3, height: 2) }
            ForEach(0..<coins, id: \.self) { index in
                CoinView(width: width, isLit: isToday).offset(y: CGFloat(-index) * 7.2)
            }
        }
    }
}

struct CoinView: View {
    var width: CGFloat = 18
    var isLit = false

    var body: some View {
        ZStack(alignment: .bottom) {
            Ellipse().fill(Color(red: 0.62, green: 0.38, blue: 0.06)).frame(width: width, height: width * 0.44)
            Ellipse()
                .fill(LinearGradient(
                    colors: isLit
                        ? [.white, Color(red: 1, green: 0.8, blue: 0.3)]
                        : [Color(red: 1, green: 0.86, blue: 0.42), Color(red: 0.93, green: 0.62, blue: 0.16)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
                .frame(width: width, height: width * 0.39)
                .offset(y: -width * 0.13)
        }
    }
}
