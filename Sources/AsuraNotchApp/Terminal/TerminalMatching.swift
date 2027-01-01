import AppKit

// How terminal values are written differs between hooks, `ps` and AppleScript.
// These put them in one form before they are compared.

func nonEmptyValue(_ value: String?) -> String? {
    guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
          !trimmed.isEmpty else {
        return nil
    }

    return trimmed
}

func normalizedTerminalName(for value: String?) -> String? {
    value?
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .lowercased()
}

func normalizedPathForMatching(_ value: String?) -> String? {
    nonEmptyValue(value).map {
        URL(fileURLWithPath: $0).standardizedFileURL.path.lowercased()
    }
}

func normalizedTTYForMatching(_ value: String?) -> String? {
    nonEmptyValue(value).map { $0.hasPrefix("/dev/") ? $0 : "/dev/\($0)" }
}

func isAppRunning(bundleIdentifier: String) -> Bool {
    NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty == false
}
