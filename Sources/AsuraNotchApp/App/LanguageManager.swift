import Foundation

/// Looks up the app's texts, which live in `en.lproj/Localizable.strings`.
final class LanguageManager: Sendable {
    static let shared = LanguageManager()

    /// Look up a text by key.
    func t(_ key: String) -> String {
        Bundle.appResources.localizedString(forKey: key, value: key, table: nil)
    }

    /// Look up a format string and apply arguments.
    func t(_ key: String, _ args: any CVarArg...) -> String {
        String(format: t(key), arguments: args)
    }
}
