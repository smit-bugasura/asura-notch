import SwiftUI

/// How wide the notch opens.
enum IslandPanelWidth: String, CaseIterable, Codable {
    case compact, wide, extraWide

    var points: CGFloat {
        switch self {
        case .compact: 540
        case .wide: 780
        case .extraWide: 960
        }
    }
}

/// Choices on the Asura and Features settings pages. Stored as one JSON value.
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

    /// To-dos, meetings and music start off, because macOS asks for permission first.
    var features: Set<IslandFeature> = [.focus, .usage, .recap, .outfits]
    var panelWidth: IslandPanelWidth = .wide
    var focusMinutes = 25
    var breakMinutes = 5
    /// Palette positions the user picked; other projects get one from their name.
    var projectColors: [String: Int] = [:]

    static let projectPalette: [Color] = [.blue, .green, .yellow, .pink, .purple, .cyan, .mint, .white]

    func projectColorIndex(for project: String) -> Int {
        if let index = projectColors[project], Self.projectPalette.indices.contains(index) { return index }
        return Int(project.utf8.reduce(UInt32(5381)) { $0 &* 33 &+ UInt32($1) } % UInt32(Self.projectPalette.count))
    }

    func projectColor(for project: String) -> Color? {
        features.contains(.outfits) ? Self.projectPalette[projectColorIndex(for: project)] : nil
    }

    init() {}

    // Tolerates missing values, so later versions can add options without losing these.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try values.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        showsFullBody = try values.decodeIfPresent(Bool.self, forKey: .showsFullBody) ?? true
        isAnimated = try values.decodeIfPresent(Bool.self, forKey: .isAnimated) ?? true
        replyCardSeconds = try values.decodeIfPresent(Int.self, forKey: .replyCardSeconds) ?? 30
        customArt = try values.decodeIfPresent([String: String].self, forKey: .customArt) ?? [:]
        if let saved = try values.decodeIfPresent([String].self, forKey: .features) {
            features = Set(saved.compactMap(IslandFeature.init))
        }
        if let saved = try values.decodeIfPresent(String.self, forKey: .panelWidth) {
            panelWidth = IslandPanelWidth(rawValue: saved) ?? .wide
        }
        focusMinutes = try values.decodeIfPresent(Int.self, forKey: .focusMinutes) ?? 25
        breakMinutes = try values.decodeIfPresent(Int.self, forKey: .breakMinutes) ?? 5
        projectColors = try values.decodeIfPresent([String: Int].self, forKey: .projectColors) ?? [:]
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
