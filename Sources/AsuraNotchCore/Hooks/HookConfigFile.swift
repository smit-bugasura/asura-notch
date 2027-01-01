import Foundation

/// What every hook installer needs when it edits another tool's config folder.
enum HookConfigFile {
    // MARK: - Files

    /// Copies the file beside itself before it is changed.
    static func backUp(_ url: URL, fileManager: FileManager) throws {
        guard fileManager.fileExists(atPath: url.path) else { return }

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let timestamp = formatter.string(from: .now).replacingOccurrences(of: ":", with: "-")
        let backupURL = url.appendingPathExtension("backup.\(timestamp)")
        if fileManager.fileExists(atPath: backupURL.path) {
            try fileManager.removeItem(at: backupURL)
        }
        try fileManager.copyItem(at: url, to: backupURL)
    }

    static func loadManifest<Manifest: Decodable>(
        _ type: Manifest.Type,
        at url: URL,
        fileManager: FileManager
    ) throws -> Manifest? {
        guard fileManager.fileExists(atPath: url.path) else { return nil }

        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: data)
    }

    static func writeManifest(_ manifest: some Encodable, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(manifest).write(to: url, options: .atomic)
    }

    /// The given helper binary, or else the installed one if it can run.
    static func hooksBinary(explicit: URL?, managed: URL, fileManager: FileManager) -> URL? {
        if let explicit {
            return explicit.standardizedFileURL
        }
        return fileManager.isExecutableFile(atPath: managed.path) ? managed : nil
    }

    // MARK: - JSON

    /// Reads the top-level object. A missing file counts as an empty one.
    static func rootObject(from data: Data?, orThrow notAnObject: any Error) throws -> [String: Any] {
        guard let data else { return [:] }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw notAnObject
        }
        return root
    }

    static func serialize(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    }

    /// One Claude-style group that runs our command.
    static func managedGroup(command: String, matcher: String? = nil, timeout: Int? = nil) -> [String: Any] {
        var hook: [String: Any] = ["type": "command", "command": command]
        if let timeout {
            hook["timeout"] = timeout
        }

        var group: [String: Any] = ["hooks": [hook]]
        if let matcher {
            group["matcher"] = matcher
        }
        return group
    }

    /// Drops the matching hooks, and the groups left without any.
    static func removeHooks(
        from groups: [Any],
        where isManaged: ([String: Any]) -> Bool
    ) -> [[String: Any]] {
        groups.compactMap { item in
            guard var group = item as? [String: Any] else { return nil }

            let hooks = (group["hooks"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }.filter { !isManaged($0) }
            guard !hooks.isEmpty else { return nil }

            group["hooks"] = hooks
            return group
        }
    }

    static func containsHook(in groups: [Any], where matches: ([String: Any]) -> Bool) -> Bool {
        groups.contains { item in
            guard let group = item as? [String: Any], let hooks = group["hooks"] as? [Any] else { return false }
            return hooks.contains { ($0 as? [String: Any]).map(matches) ?? false }
        }
    }

    // MARK: - Shell

    static func shellQuote(_ string: String) -> String {
        "'\(string.replacingOccurrences(of: "'", with: "'\\''"))'"
    }
}
