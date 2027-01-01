import SwiftUI

/// How wide the notch opens.
enum NotchPanelWidth: String, CaseIterable, Codable {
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
    /// Background tasks start off, because finding them means looking at running programs.
    static let defaultFeatures: Set<NotchFeature> = [
        .focus, .usage, .recap, .outfits, .icons, .diff, .plans, .shortcuts, .restart, .usageAlerts,
        .crew, .trail, .branch, .memory, .fuse, .treasure,
        .messages, .goals, .callAgain, .confirm, .glow, .quiet,
    ]
    var features = defaultFeatures
    /// Every feature this version has. Saved, so a later version can tell a new
    /// feature from one the user switched off.
    private var knownFeatures = Set(NotchFeature.allCases)
    /// Percentages that show an alert. Used up and reset always do.
    static let alertLevelChoices = [50, 80, 90, 95]
    var alertLevels: Set<Int> = [80]
    var panelWidth: NotchPanelWidth = .wide
    var focusMinutes = 25
    var breakMinutes = 5
    /// The music glows in the colour of its cover.
    var musicGlows = true
    /// Two fingers sideways over the music skip a song.
    var swipesSongs = false
    /// Palette positions the user picked; other projects get one from their name.
    var projectColors: [String: Int] = [:]
    var projectPictures: [String: ProjectPicture.Choice] = [:]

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
            let known = try values.decodeIfPresent([String].self, forKey: .knownFeatures)
                ?? ["todo", "music", "meeting", "focus", "usage", "recap", "outfits"]
            features = Set(saved.compactMap(NotchFeature.init))
                .union(Self.defaultFeatures.filter { !known.contains($0.rawValue) })
        }
        alertLevels = try values.decodeIfPresent(Set<Int>.self, forKey: .alertLevels) ?? [80]
        if let saved = try values.decodeIfPresent(String.self, forKey: .panelWidth) {
            panelWidth = NotchPanelWidth(rawValue: saved) ?? .wide
        }
        focusMinutes = try values.decodeIfPresent(Int.self, forKey: .focusMinutes) ?? 25
        breakMinutes = try values.decodeIfPresent(Int.self, forKey: .breakMinutes) ?? 5
        projectColors = try values.decodeIfPresent([String: Int].self, forKey: .projectColors) ?? [:]
        projectPictures = try values.decodeIfPresent([String: ProjectPicture.Choice].self, forKey: .projectPictures) ?? [:]
        musicGlows = try values.decodeIfPresent(Bool.self, forKey: .musicGlows) ?? true
        swipesSongs = try values.decodeIfPresent(Bool.self, forKey: .swipesSongs) ?? false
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
