import Darwin
import Foundation

/// Works out which terminal tab a hook process was started from. Shared by the
/// hook payloads of all agents.
enum HookTerminal {
    /// Apps with no AppleScript call that returns the focused tab.
    private static let appsWithoutLocator: Set<String> = [
        "cmux", "codex.app", "kaku", "rex", "wezterm", "zellij",
        "vs code", "vs code insiders", "cursor", "windsurf", "trae",
        "intellij idea", "webstorm", "pycharm", "goland", "clion",
        "rubymine", "phpstorm", "rider", "rustrover",
    ]

    /// Ghostty is left out on purpose: its answer is only right while the user
    /// is in that tab, so each agent decides per event.
    static func usesFocusedLocator(_ terminalApp: String) -> Bool {
        let lower = terminalApp.lowercased()
        return !lower.contains("ghostty") && !lower.contains("jetbrains") && !appsWithoutLocator.contains(lower)
    }

    /// The controlling terminal of a process, such as `/dev/ttys001`. Defaults
    /// to the agent that started this hook, because the hook's own stdin is a
    /// pipe. Asks the kernel directly, which is much faster than running `ps`.
    static func tty(ofProcess pid: pid_t = getppid()) -> String? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0 else {
            return nil
        }

        let device = info.kp_eproc.e_tdev
        guard device != -1, let name = devname(device, S_IFCHR) else {
            return nil
        }
        let tty = String(cString: name)
        return tty.isEmpty || tty == "??" ? nil : "/dev/\(tty)"
    }

    /// Asks the terminal app for its focused tab. The default limit is long
    /// because macOS may first ask the user for permission to control the app.
    static func locate(
        _ terminalApp: String,
        timeout: TimeInterval = 60
    ) -> (sessionID: String?, tty: String?, title: String?) {
        let normalized = terminalApp.lowercased()
        let app: String
        if normalized.contains("iterm") {
            app = "iTerm"
        } else if normalized.contains("ghostty") {
            app = "Ghostty"
        } else if normalized.contains("terminal") {
            app = "Terminal"
        } else {
            return (nil, nil, nil)
        }

        guard let output = SubprocessRunner.output(
            executablePath: "/usr/bin/osascript",
            arguments: ["-e", locatorScript(for: app)],
            timeout: timeout
        ) else {
            return (nil, nil, nil)
        }

        let values = output
            .components(separatedBy: "\u{1F}")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let second = values.count > 1 ? values[1] : nil
        let third = values.count > 2 ? values[2] : nil
        switch app {
        case "iTerm": return (sessionID: values[0], tty: second, title: third)
        case "Ghostty": return (sessionID: values[0], tty: nil, title: third)
        default: return (sessionID: nil, tty: values[0], title: second)
        }
    }

    static func locatorScript(for terminalApp: String) -> String {
        switch terminalApp {
        case "iTerm":
            """
            tell application "iTerm"
                if not (it is running) then return ""
                tell current session of current window
                    return (id as text) & (ASCII character 31) & (tty as text) & (ASCII character 31) & (name as text)
                end tell
            end tell
            """
        case "Ghostty":
            """
            tell application "Ghostty"
                if not (it is running) then return ""
                tell focused terminal of selected tab of front window
                    return (id as text) & (ASCII character 31) & (working directory as text) & (ASCII character 31) & (name as text)
                end tell
            end tell
            """
        case "Terminal":
            """
            tell application "Terminal"
                if not (it is running) then return ""
                tell selected tab of front window
                    return (tty as text) & (ASCII character 31) & (custom title as text)
                end tell
            end tell
            """
        default:
            ""
        }
    }

    /// Reads the terminal app from the environment, for Grok and Hermes. The
    /// other agents have rules of their own.
    static func app(in environment: [String: String]) -> String? {
        if environment["CMUX_WORKSPACE_ID"] != nil || environment["CMUX_SOCKET_PATH"] != nil {
            return "cmux"
        }
        if environment["ZELLIJ"] != nil {
            return "Zellij"
        }

        if let termProgram = environment["TERM_PROGRAM"]?.lowercased(), !termProgram.isEmpty {
            switch termProgram {
            case "apple_terminal": return "Terminal"
            case "iterm.app", "iterm2": return "iTerm"
            case let value where value.contains("warp"): return "Warp"
            case let value where value.contains("ghostty"): return "Ghostty"
            case "kaku": return "Kaku"
            case "rex": return "Rex"
            case "wezterm": return "WezTerm"
            case "vscode":
                if environment["CURSOR_TRACE_ID"] != nil { return "Cursor" }
                return "VS Code"
            case "vscode-insiders": return "VS Code Insiders"
            case "windsurf": return "Windsurf"
            case "trae": return "Trae"
            default: break
            }
        }

        if environment["ITERM_SESSION_ID"] != nil || environment["LC_TERMINAL"] == "iTerm2" {
            return "iTerm"
        }
        if environment["WARP_IS_LOCAL_SHELL_SESSION"] != nil {
            return "Warp"
        }
        if environment["GHOSTTY_RESOURCES_DIR"] != nil {
            return "Ghostty"
        }

        if let terminalEmulator = environment["TERMINAL_EMULATOR"]?.lowercased(),
           terminalEmulator.contains("jetbrains") {
            if let bundleID = environment["__CFBundleIdentifier"]?.lowercased() {
                if bundleID.contains("webstorm") { return "WebStorm" }
                if bundleID.contains("pycharm") { return "PyCharm" }
                if bundleID.contains("goland") { return "GoLand" }
                if bundleID.contains("clion") { return "CLion" }
                if bundleID.contains("rubymine") { return "RubyMine" }
                if bundleID.contains("phpstorm") { return "PhpStorm" }
                if bundleID.contains("rider") { return "Rider" }
                if bundleID.contains("rustrover") { return "RustRover" }
                if bundleID.contains("intellij") { return "IntelliJ IDEA" }
            }
            return "IntelliJ IDEA"
        }

        return nil
    }
}
