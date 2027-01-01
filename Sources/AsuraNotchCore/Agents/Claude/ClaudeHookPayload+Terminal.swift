import Foundation

public extension ClaudeHookPayload {
    func withRuntimeContext(environment: [String: String]) -> ClaudeHookPayload {
        withRuntimeContext(
            environment: environment,
            currentTTYProvider: { HookTerminal.tty() },
            terminalLocatorProvider: { HookTerminal.locate($0) },
            warpPaneResolver: Self.defaultWarpPaneResolver
        )
    }

    /// Default production resolver. Tries the PID-based lookup first
    /// (unambiguous even for sibling tabs sharing a cwd) and falls back
    /// to the cwd-based lookup when PID correlation is unavailable —
    /// either because the hook is running outside a Warp pane (e.g.
    /// invoked by tests) or because Warp's terminal-server child
    /// enumeration is in a transient state.
    static let defaultWarpPaneResolver: @Sendable (String) -> String? = { cwd in
        let reader = WarpSQLiteReader()
        if let context = WarpProcessResolver.resolveCurrentPaneContext(),
           let uuid = reader.lookupPaneUUIDByShellPID(
               context.shellPID,
               terminalServerPID: context.terminalServerPID
           ) {
            return uuid
        }
        return reader.lookupPaneUUID(forCwd: cwd)
    }

    func withRuntimeContext(
        environment: [String: String],
        currentTTYProvider: () -> String?,
        terminalLocatorProvider: (String) -> (sessionID: String?, tty: String?, title: String?),
        warpPaneResolver: (String) -> String? = Self.defaultWarpPaneResolver
    ) -> ClaudeHookPayload {
        var payload = self

        if payload.terminalApp == nil {
            payload.terminalApp = inferTerminalApp(from: environment)
        }

        // Rex sets REX_BLOCK to the pane's block ID, which `rex block focus` accepts.
        if payload.terminalApp == "Rex", payload.terminalSessionID == nil {
            payload.terminalSessionID = environment["REX_BLOCK"]
        }

        // Resolve Warp pane UUID from the live SQLite state.
        if payload.terminalApp == "Warp", payload.warpPaneUUID == nil {
            payload.warpPaneUUID = warpPaneResolver(payload.cwd)
        }

        // For cmux, use CMUX_SURFACE_ID as the terminal session identifier.
        if payload.terminalApp == "cmux" {
            if payload.terminalSessionID == nil {
                payload.terminalSessionID = environment["CMUX_SURFACE_ID"]
            }
        }

        // For Zellij, encode pane ID and session name so the jump service
        // can focus the correct pane via the Zellij CLI.
        if payload.terminalApp?.lowercased() == "zellij" {
            if payload.terminalSessionID == nil {
                let paneID = environment["ZELLIJ_PANE_ID"] ?? ""
                let sessionName = environment["ZELLIJ_SESSION_NAME"] ?? ""
                if !paneID.isEmpty {
                    payload.terminalSessionID = "\(paneID):\(sessionName)"
                }
            }
        }

        if payload.terminalTTY == nil {
            payload.terminalTTY = currentTTYProvider()
        }

        let useLocator: Bool
        if payload.terminalApp?.lowercased().contains("ghostty") == true {
            // Ghostty's AppleScript returns the *focused* terminal which is
            // only reliable when the user just interacted with the terminal.
            // SessionStart and UserPromptSubmit are safe because the user's
            // terminal is guaranteed to be focused at those moments.  Later
            // hooks (tool use, etc.) may fire after the user switched tabs,
            // so clear stale values and skip the locator.
            if payload.hookEventName == .sessionStart || payload.hookEventName == .userPromptSubmit {
                useLocator = true
            } else {
                payload.terminalSessionID = nil
                payload.terminalTitle = nil
                useLocator = false
            }
        } else {
            useLocator = HookTerminal.usesFocusedLocator(payload.terminalApp ?? "")
        }

        if useLocator, let terminalApp = payload.terminalApp {
            let locator = terminalLocatorProvider(terminalApp)
            if payload.terminalSessionID == nil {
                payload.terminalSessionID = locator.sessionID
            }
            if payload.terminalTTY == nil {
                payload.terminalTTY = locator.tty
            }
            if payload.terminalTitle == nil {
                payload.terminalTitle = locator.title
            }
        }

        return payload
    }

    /// Best-effort detection of the terminal app — or desktop host — a Claude
    /// hook fired from, used to build the session's jump target. Returns `nil`
    /// when no host can be determined (the caller falls back to an "Unknown"
    /// sentinel). Multiplexers and the Claude desktop app are checked before
    /// `TERM_PROGRAM` because those signals are authoritative and don't leak
    /// across apps via macOS GUI environment inheritance.
    private func inferTerminalApp(from environment: [String: String]) -> String? {
        // Multiplexers run inside a host terminal but expose their own pane
        // context. Detect them first so the captured jumpTarget points at
        // the multiplexer pane instead of the outer terminal.
        if environment["CMUX_WORKSPACE_ID"] != nil || environment["CMUX_SOCKET_PATH"] != nil {
            return "cmux"
        }
        if environment["ZELLIJ"] != nil {
            return "Zellij"
        }

        // Claude desktop app — Claude Code launched by Claude.app (its "local
        // agent mode") runs as a TTY-less subprocess, so process discovery
        // never sees it and the hook-managed liveness fallback would evict the
        // session after a couple of polls. Tag it as "Claude.app" so liveness
        // follows the desktop app (NSRunningApplication) instead of a
        // non-existent terminal process.
        //
        // CLAUDE_CODE_ENTRYPOINT is set by Claude Code itself ("claude-desktop"
        // vs "cli"), so it is authoritative; __CFBundleIdentifier is a
        // corroborating fallback. Checked BEFORE TERM_PROGRAM because launching
        // Claude.app from a terminal leaks the parent shell's TERM_PROGRAM into
        // the subprocess env, which would otherwise misclassify the session as
        // the launching terminal (same leak rationale as the TERM_PROGRAM
        // comment below).
        if environment["CLAUDE_CODE_ENTRYPOINT"] == "claude-desktop"
            || environment["__CFBundleIdentifier"]?.lowercased() == "com.anthropic.claudefordesktop" {
            return "Claude.app"
        }

        // Conductor (conductor.build) runs the agent as a TTY-less subprocess,
        // so there is no terminal and TERM_PROGRAM is unset; it stamps its own
        // env identifiers instead. Checked before TERM_PROGRAM like Claude.app.
        if environment["CONDUCTOR_SESSION_ID"]?.isEmpty == false
            || environment["CONDUCTOR_WORKSPACE_ID"]?.isEmpty == false
            || environment["__CFBundleIdentifier"]?.lowercased() == "com.conductor.app" {
            return "Conductor"
        }

        // T3 Code runs the agent as a TTY-less subprocess of its server and
        // stamps its own markers. Checked before TERM_PROGRAM, like Conductor.
        if environment["CLAUDE_CODE_ENTRYPOINT"] == "t3-code"
            || environment["T3CODE_THREAD_ID"]?.isEmpty == false
            || environment["__CFBundleIdentifier"]?.lowercased() == "com.t3tools.t3code" {
            return "T3 Code"
        }

        // TERM_PROGRAM is the only authoritative terminal signal. Each
        // terminal sets it explicitly when it execs the user's shell, so
        // unlike per-app env vars (GHOSTTY_RESOURCES_DIR,
        // WARP_IS_LOCAL_SHELL_SESSION, ITERM_SESSION_ID, ...) it cannot
        // leak across apps via macOS GUI app environment inheritance.
        //
        // Concrete leak this guards against: launching Warp via
        // `open -a Warp` (or any other path) from a Ghostty tab causes
        // Warp's main process — and every shell Warp later spawns — to
        // inherit Ghostty's GHOSTTY_RESOURCES_DIR. The previous
        // env-var-first ordering then tagged those Warp shells as
        // Ghostty, which fed the wrong terminal app to terminalLocator,
        // which queried Ghostty's `focused terminal of selected tab of
        // front window` and stamped a foreign Ghostty pane's
        // sessionID/cwd/title onto the Warp session's jumpTarget. The
        // resulting liveAttachmentKey collided with the real Ghostty
        // owner and the Warp session was deduped out of the island list.
        if let termProgram = environment["TERM_PROGRAM"]?.lowercased(), !termProgram.isEmpty {
            switch termProgram {
            case "apple_terminal":
                return "Terminal"
            case "iterm.app", "iterm2":
                return "iTerm"
            case let value where value.contains("warp"):
                return "Warp"
            case let value where value.contains("ghostty"):
                return "Ghostty"
            case "kaku":
                return "Kaku"
            case "rex":
                return "Rex"
            case "wezterm":
                return "WezTerm"
            case "vscode":
                // Cursor also sets TERM_PROGRAM=vscode; check its unique
                // env var first.
                if environment["CURSOR_TRACE_ID"] != nil {
                    return "Cursor"
                }
                return "VS Code"
            case "vscode-insiders":
                return "VS Code Insiders"
            case "windsurf":
                return "Windsurf"
            case "trae":
                return "Trae"
            case "zed":
                return "Zed"
            default:
                break
            }
        }

        // Fallback for terminals that don't set TERM_PROGRAM (older builds,
        // exotic launchers, etc.). These per-app env vars are vulnerable to
        // the GUI inheritance leak documented above; only consult them when
        // TERM_PROGRAM gave us nothing useful. Within this fallback, check
        // Warp before Ghostty so a leaked GHOSTTY_RESOURCES_DIR cannot win
        // over a real WARP_IS_LOCAL_SHELL_SESSION on the same shell.
        if environment["ITERM_SESSION_ID"] != nil || environment["LC_TERMINAL"] == "iTerm2" {
            return "iTerm"
        }
        if environment["WARP_IS_LOCAL_SHELL_SESSION"] != nil {
            return "Warp"
        }
        if environment["GHOSTTY_RESOURCES_DIR"] != nil {
            return "Ghostty"
        }

        // JetBrains IDEs set TERMINAL_EMULATOR=JetBrains-JediTerm.
        if let terminalEmulator = environment["TERMINAL_EMULATOR"]?.lowercased(),
           terminalEmulator.contains("jetbrains") {
            // Try to identify the specific IDE from __CFBundleIdentifier or IDEA_INITIAL_DIRECTORY.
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
            return "IntelliJ IDEA"  // Fallback for unknown JetBrains IDE
        }

        // Zed (and Zed Preview) when TERM_PROGRAM is missing.
        if let bundleID = environment["__CFBundleIdentifier"]?.lowercased(),
           bundleID == "dev.zed.zed" || bundleID.hasPrefix("dev.zed.zed") {
            return "Zed"
        }

        return nil
    }
}
