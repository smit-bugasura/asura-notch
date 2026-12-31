import Darwin
import Foundation

/// Names the macOS app hosting a process by walking its parent chain up to the
/// first ancestor whose executable lives inside an `.app` bundle.
public enum HostAppResolver {
    public static func hostAppName(startingAt pid: pid_t = getppid()) -> String? {
        hostAppBundle(startingAt: pid).map(appName(for:))
    }

    /// The app a session belongs to, so an app nobody listed here still gets its own name.
    ///
    /// Without a terminal of its own the agent was started by an app. If that app was
    /// itself opened from a terminal, the terminal's variables leak into the agent, so
    /// the process that really started it wins.
    public static func sessionApp(
        detected: String?, tty: String?, host: @autoclosure () -> String? = hostAppName()
    ) -> String? {
        guard let detected else { return host() }
        let terminals = ["Ghostty", "Terminal", "iTerm", "Warp", "WezTerm", "Kaku"]
        guard tty == nil, terminals.contains(detected), let host = host(),
              !host.lowercased().contains(detected.lowercased()) else { return detected }
        return host
    }

    /// The app a session belongs to and where the session is inside it. Every agent's hook
    /// goes through here, so an app that can open one session by link needs only a case below.
    public static func sessionLocation(
        app detected: String?, sessionID: String?, tty: String?,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        host: @autoclosure () -> String? = hostAppName()
    ) -> (app: String?, sessionID: String?) {
        let app = sessionApp(detected: detected, tty: tty, host: host())
        let link: String?
        switch app {
        // tmux keeps the variables of the tab that started its server, maybe not this one.
        case "Warp" where environment["TMUX"] == nil:
            link = environment["WARP_FOCUS_URL"]
        case "T3 Code":
            let file = homeDirectory.appendingPathComponent(".t3/userdata/environment-id")
            let machine = (try? String(contentsOf: file, encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let machine, !machine.isEmpty, let thread = environment["T3CODE_THREAD_ID"], !thread.isEmpty {
                link = "t3code://threads/\(machine)/\(thread)"
            } else {
                link = nil
            }
        case "Claude.app":
            link = environment["CLAUDE_CODE_HOST_SESSION_ID"].map { "claude://code/continue?session=\($0)" }
        default:
            link = nil
        }
        return (app, link ?? (app == detected ? sessionID : nil))
    }

    public static func hostAppBundleIdentifier(startingAt pid: pid_t = getppid()) -> String? {
        hostAppBundle(startingAt: pid).flatMap { Bundle(url: $0)?.bundleIdentifier }
    }

    private static func hostAppBundle(startingAt pid: pid_t) -> URL? {
        var pid = pid
        for _ in 0..<20 where pid > 1 {
            if let path = executablePath(of: pid),
               let bundleURL = outermostAppBundle(containing: path),
               // Claude Code itself ships as a `claude.app` bundle. It is the
               // agent, not its host, so keep walking up.
               Bundle(url: bundleURL)?.bundleIdentifier != "com.anthropic.claude-code" {
                return bundleURL
            }
            pid = parentPID(of: pid)
        }
        return nil
    }

    /// The outermost bundle wins so Electron/Chromium helpers resolve to their host app.
    /// Require `.app/Contents/` so non-bundle directories named `*.app` do not match, and
    /// skip bundled CLI binaries under `Contents/Resources/` (for example Codex.app's
    /// bundled `codex` CLI) so ancestry lookup continues to the real host terminal.
    static func outermostAppBundle(containing executablePath: String) -> URL? {
        guard let range = executablePath.range(of: ".app/Contents/") else { return nil }
        if executablePath[range.upperBound...].hasPrefix("Resources/") {
            return nil
        }
        return URL(fileURLWithPath: String(executablePath[..<range.lowerBound]) + ".app")
    }

    static func appName(for bundleURL: URL) -> String {
        let info = NSDictionary(contentsOf: bundleURL.appendingPathComponent("Contents/Info.plist"))
        for key in ["CFBundleDisplayName", "CFBundleName"] {
            if let name = (info?[key] as? String)?.trimmingCharacters(in: .whitespaces), !name.isEmpty {
                return name
            }
        }
        return bundleURL.deletingPathExtension().lastPathComponent
    }

    private static func executablePath(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    private static func parentPID(of pid: pid_t) -> pid_t {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return 0 }
        return info.kp_eproc.e_ppid
    }
}
