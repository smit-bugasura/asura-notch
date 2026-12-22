import Foundation

/// Choices on the Asura settings page. Stored as one JSON value.
struct AsuraPreferences: Equatable, Codable {
    static let defaultsKey = "asura.preferences"
    static let replyCardChoices = [10, 30, 60, 120]

    /// Every bundled full-body picture, in the order the picker shows them.
    static let art = ["pose-3", "pose-1", "thumbs", "pose-8", "pose-6", "pose-9", "pose-2", "pose-4", "pose-5", "pose-7"]
        + (1...20).map { "item-\($0)" }

    /// Off brings back the original bars.
    var isEnabled = true
    /// Full Asura above the sessions and on cards.
    var showsFullBody = true
    var isAnimated = true
    var replyCardSeconds = 30
    /// Only the poses the user changed, keyed by mood.
    var customArt: [String: String] = [:]

    init() {}

    // Tolerates missing values, so later versions can add options without losing these.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try values.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        showsFullBody = try values.decodeIfPresent(Bool.self, forKey: .showsFullBody) ?? true
        isAnimated = try values.decodeIfPresent(Bool.self, forKey: .isAnimated) ?? true
        replyCardSeconds = try values.decodeIfPresent(Int.self, forKey: .replyCardSeconds) ?? 30
        customArt = try values.decodeIfPresent([String: String].self, forKey: .customArt) ?? [:]
    }

    var showsStage: Bool { isEnabled && showsFullBody }

    func art(for mood: AsuraMood) -> String {
        if let custom = customArt[mood.rawValue], Self.art.contains(custom) { return custom }
        return mood.defaultArt
    }

    mutating func setArt(_ art: String, for mood: AsuraMood) {
        customArt[mood.rawValue] = art == mood.defaultArt ? nil : art
    }
}
