import Foundation

/// Finds sessions that change the same file while both are at work, so neither undoes the other unnoticed.
struct SameFileEdits: Equatable {
    struct Clash: Equatable {
        var path: String
        var otherSessionID: String
    }

    /// What each session changed since it was last at rest.
    private var files: [String: Set<String>] = [:]
    /// The newest clash of each session.
    private(set) var clashes: [String: Clash] = [:]

    /// Work that is over can't collide any more; picking up a finished session's file is normal.
    mutating func keep(_ working: Set<String>) {
        files = files.filter { working.contains($0.key) }
        clashes = clashes.filter { working.contains($0.key) && working.contains($0.value.otherSessionID) }
    }

    /// The clash this edit starts; nil when there is none or it is already known.
    mutating func edited(_ path: String, by sessionID: String) -> Clash? {
        files[sessionID, default: []].insert(path)
        guard let other = files.keys.sorted().first(where: { $0 != sessionID && files[$0]?.contains(path) == true }) else { return nil }
        let clash = Clash(path: path, otherSessionID: other)
        guard clashes[sessionID] != clash else { return nil }
        clashes[sessionID] = clash
        clashes[other] = Clash(path: path, otherSessionID: sessionID)
        return clash
    }
}
