import AsuraNotchCore
import Foundation

/// Finds the command line tools of terminals and multiplexers, and reads the
/// panes of the WezTerm family (WezTerm and Kaku).
enum TerminalCommandLineTools {
    struct WeztermFamilyPane: Decodable, Sendable {
        let paneID: Int
        let title: String
        let cwd: String
        let ttyName: String?

        enum CodingKeys: String, CodingKey {
            case paneID = "pane_id"
            case title
            case cwd
            case ttyName = "tty_name"
        }

        /// `cwd` without the `file://` scheme and percent-encoding.
        var workingDirectory: String {
            if cwd.hasPrefix("file://"), let url = URL(string: cwd) {
                return url.path
            }
            return cwd
        }
    }

    /// The usual places first, then PATH.
    static func path(of name: String, candidates: [String]) -> String? {
        candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
            ?? SubprocessRunner.output(executablePath: "/usr/bin/which", arguments: [name])
    }

    static func tmuxPath() -> String? {
        path(of: "tmux", candidates: [
            "/opt/homebrew/bin/tmux",
            "/usr/local/bin/tmux",
            "/usr/bin/tmux",
        ])
    }

    static func weztermFamilyPath(for bundleIdentifier: String) -> String? {
        let cliName: String
        let appName: String
        switch bundleIdentifier {
        case "fun.tw93.kaku":
            cliName = "kaku"
            appName = "Kaku"
        case "com.github.wez.wezterm":
            cliName = "wezterm"
            appName = "WezTerm"
        default: return nil
        }

        return path(of: cliName, candidates: [
            "/Applications/\(appName).app/Contents/MacOS/\(cliName)",
            NSHomeDirectory() + "/Applications/\(appName).app/Contents/MacOS/\(cliName)",
        ])
    }

    static func weztermFamilyPanes(cliPath: String, timeout: TimeInterval) -> [WeztermFamilyPane]? {
        SubprocessRunner.output(
            executablePath: cliPath,
            arguments: ["cli", "list", "--format", "json"],
            timeout: timeout
        ).flatMap { try? JSONDecoder().decode([WeztermFamilyPane].self, from: Data($0.utf8)) }
    }
}
