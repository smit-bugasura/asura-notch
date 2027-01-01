import Foundation

/// Text on one line for a row in the notch, cut to `limit` characters.
/// Nil when there is nothing to show.
func clipped(_ value: String?, limit: Int = 110) -> String? {
    guard let value else {
        return nil
    }

    let collapsed = value
        .replacingOccurrences(of: "\n", with: " ")
        .replacingOccurrences(of: "\t", with: " ")
        .split(separator: " ", omittingEmptySubsequences: true)
        .joined(separator: " ")

    guard !collapsed.isEmpty else {
        return nil
    }

    guard collapsed.count > limit else {
        return collapsed
    }

    let endIndex = collapsed.index(collapsed.startIndex, offsetBy: limit - 1)
    return "\(collapsed[..<endIndex])…"
}
