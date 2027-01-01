import AsuraNotchCore
import Foundation

/// Recognises agents and terminals by the command line `ps` shows.
extension ActiveAgentProcessDiscovery.RunningProcess {
    var isCodex: Bool {
        firstToken == "codex"
            || firstToken.hasSuffix("/codex")
            || lowered.contains("/codex/codex")
    }

    /// Matches the official `~/.local/bin/claude` path as well as any absolute path whose
    /// last component is `claude` (e.g. `~/.codefuse/.../claude`).
    var isClaude: Bool {
        if lowered.contains("/.local/bin/claude") {
            return true
        }

        return firstToken == "claude"
            || firstToken.hasSuffix("/claude")
    }

    var isCursorAgent: Bool {
        firstToken == "cursor-agent"
            || firstToken.hasSuffix("/cursor-agent")
    }

    var isOpenCode: Bool {
        // Fast path: explicitly launched as opencode or opencode-ai
        if firstToken == "opencode"
            || firstToken == "opencode-ai"
            || firstToken.hasSuffix("/opencode")
            || firstToken.hasSuffix("/opencode-ai")
        {
            return true
        }

        guard lowered.contains("opencode") else {
            return false
        }

        // Wrappers: npx, npm exec, yarn, pnpm dlx, bunx
        let isPackageRunner = firstToken == "npx" || firstToken.hasSuffix("/npx")
            || firstToken == "pnpx" || firstToken.hasSuffix("/pnpx")
            || firstToken == "bunx" || firstToken.hasSuffix("/bunx")
            || ((firstToken == "npm" || firstToken.hasSuffix("/npm")) && (lowered.contains(" exec ") || lowered.contains(" run ")))
            || ((firstToken == "pnpm" || firstToken.hasSuffix("/pnpm")) && (lowered.contains(" dlx ") || lowered.contains(" exec ") || lowered.contains(" run ")))
            || firstToken == "yarn" || firstToken.hasSuffix("/yarn")

        if isPackageRunner {
            let tokens = lowered.split(separator: " ")
            let packageIndex = tokens.firstIndex { token in
                if token.hasPrefix("@opencode-ai/") {
                    return true
                }
                let baseToken = token.hasPrefix("@") ? String(token) : (token.split(separator: "@").first.map(String.init) ?? String(token))
                return baseToken == "opencode" || baseToken == "opencode-ai"
            }
            
            if let packageIndex = packageIndex {
                let installLike: Set<Substring> = ["install", "i", "add", "remove", "rm", "uninstall", "update", "upgrade", "up", "unlink"]
                let isInstallCommand = tokens[..<packageIndex].contains(where: { installLike.contains($0) })
                if !isInstallCommand {
                    return true
                }
            }
        }

        // Node / Bun executing the specific CLI script
        let isNode = firstToken == "node" || firstToken.hasSuffix("/node") || firstToken == "bun" || firstToken.hasSuffix("/bun")
        if isNode && (
            lowered.contains("/opencode-ai/")
            || lowered.contains("/@opencode-ai/")
            || lowered.contains("/node_modules/opencode/")
            || lowered.contains("/node_modules/opencode-ai/")
            || lowered.contains("/node_modules/@opencode-ai/")
            || lowered.hasSuffix("/.bin/opencode")
            || lowered.contains("/.bin/opencode ")
            || lowered.hasSuffix("/.bin/opencode-ai")
            || lowered.contains("/.bin/opencode-ai ")
            || lowered.hasSuffix("/.bin/@opencode-ai")
            || lowered.contains("/.bin/@opencode-ai ")
        ) {
            return true
        }

        return false
    }

    var isGemini: Bool {
        firstToken == "gemini"
            || firstToken.hasSuffix("/gemini")
            || lowered.contains("/bin/gemini")
            || lowered.contains("/google/gemini-cli")
            || lowered.contains("/@google/gemini-cli")
    }

    /// Matches the `kimi` CLI (Moonshot) entry-point. `kimi-info` / `kimi-mcp` /
    /// `kimi-term` / `kimi-vis` / `kimi-web` are auxiliary subcommands shipped
    /// alongside the main binary and must not be picked up as agent sessions.
    var isKimi: Bool {
        firstToken == "kimi" || firstToken.hasSuffix("/kimi")
    }

    /// Matches the Grok Build / Grok CLI entry-point (`grok` under `~/.grok/bin`
    /// or on PATH). Avoids matching incidental paths that merely contain the
    /// substring "grok".
    var isGrok: Bool {
        firstToken == "grok" || firstToken.hasSuffix("/grok")
    }

    /// Matches Antigravity Desktop App, Antigravity IDE, and Antigravity CLI (`agy`)
    /// executables strictly so unrelated scripts whose arguments mention
    /// `~/.gemini/antigravity/...` or names like `vagy`/`agyx`/`agy.py` do not match.
    var antigravitySurface: AntigravitySurface? {
        if lowered.contains("/antigravity ide.app/contents/macos/")
            && !lowered.contains(" helper") {
            return .ide
        }
        if lowered.contains("/antigravity.app/contents/macos/antigravity")
            && !lowered.contains(" helper") {
            return .desktop
        }

        if firstToken == "agy" || firstToken.hasSuffix("/agy") {
            return .cli
        }
        if (firstToken as NSString).lastPathComponent == "language_server" {
            let tokens = lowered.split(separator: " ").map(String.init)
            for (index, token) in tokens.enumerated() {
                let value: String?
                if token == "--app_data_dir", tokens.indices.contains(index + 1) {
                    value = tokens[index + 1]
                } else if token.hasPrefix("--app_data_dir=") {
                    value = String(token.dropFirst("--app_data_dir=".count))
                } else {
                    value = nil
                }
                switch value {
                case "antigravity-cli": return .cli
                case "antigravity-ide": return .ide
                case "antigravity": return .desktop
                default: break
                }
            }
        }
        return nil
    }

    /// Matches ZCode sessions. ZCode is an Electron desktop app: all sessions
    /// run inside one app process whose command embeds the agent engine at
    /// `…/ZCode.app/Contents/Resources/glm/zcode.cjs`. The Electron helper
    /// processes share the framework naming and are matched by the same
    /// bundle-path substring.
    var isZcode: Bool {
        lowered.contains("/zcode.app/contents/resources/glm/zcode.cjs")
            || (lowered.hasSuffix("/zcode") && lowered.contains("/zcode.app/contents/macos/"))
    }

    /// Matches the Hermes Agent gateway (`python -m tui_gateway.entry`) and the
    /// Hermes TUI process (`node .../ui-tui/dist/entry.js`). Both run TTY-less
    /// under iTerm2/Terminal, and ps/lsof cannot recover Hermes' session ID,
    /// so the snapshot only anchors liveness — session identity comes from
    /// the hook channel.
    var isHermes: Bool {
        let tokens = lowered.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let executable = tokens.first else {
            return false
        }
        let executableName = (executable as NSString).lastPathComponent

        // The gateway runs as `python|python3[.x] -m tui_gateway.entry`; a bare
        // substring match would also admit unrelated commands such as
        // `grep tui_gateway.entry file`, which then keep sessions alive.
        if executableName == "python" || executableName.hasPrefix("python3") {
            for index in tokens.indices.dropLast()
            where tokens[index] == "-m" && tokens[index + 1] == "tui_gateway.entry" {
                return true
            }
            return false
        }

        guard lowered.contains("/ui-tui/dist/entry.js") else {
            return false
        }
        return executableName == "node"
    }

    var piVariant: PiAgentVariant? {
        let binaryName = (firstToken as NSString).lastPathComponent

        if binaryName == "omp"
            || lowered.contains("/@oh-my-pi/pi-coding-agent/")
            || lowered.contains("/node_modules/@oh-my-pi/pi-coding-agent/")
        {
            return .ohMyPi
        }

        if binaryName == "pi"
            || lowered.contains("/@earendil-works/pi-coding-agent/")
            || lowered.contains("/node_modules/@earendil-works/pi-coding-agent/")
        {
            return .pi
        }

        return nil
    }

    /// The terminal or editor this process belongs to, if it is one.
    var recognizedTerminalApp: String? {
        if lowered.contains("/codex.app/contents/macos/") {
            return "Codex.app"
        }

        if lowered.contains("/cmux.app/contents/macos/cmux") {
            return "cmux"
        }

        // Rex shells are children of the Rex Server process, not Rex.app.
        if lowered.contains("/rex server.app/contents/macos/rex") {
            return "Rex"
        }

        if lowered.contains("/ghostty.app/contents/macos/ghostty") || lowered.hasSuffix("/ghostty") {
            return "Ghostty"
        }

        if lowered.contains("/terminal.app/contents/macos/terminal") {
            return "Terminal"
        }

        if lowered.contains("/iterm.app/contents/macos/iterm2") {
            return "iTerm"
        }

        if lowered.contains("/kaku.app/contents/macos/kaku-gui") || lowered.hasSuffix("/kaku-gui") {
            return "Kaku"
        }

        if lowered.contains("/wezterm.app/contents/macos/wezterm-gui") || lowered.hasSuffix("/wezterm-gui") {
            return "WezTerm"
        }

        if lowered.contains("/warp.app/") || lowered.hasSuffix("/warp") {
            return "Warp"
        }

        if lowered.hasSuffix("/zellij") {
            return "Zellij"
        }

        // VS Code family — check forks BEFORE plain VS Code so fork apps that
        // retain the upstream "Code Helper" naming inside their Electron
        // framework aren't misidentified as VS Code (#415).
        if lowered.contains("/antigravity ide.app/") {
            return AntigravityRuntime.ideAppName
        }
        if lowered.contains("/antigravity.app/") {
            return AntigravityRuntime.desktopAppName
        }
        if lowered.contains("/cursor.app/") {
            return "Cursor"
        }
        if lowered.contains("/windsurf.app/") {
            return "Windsurf"
        }
        if lowered.contains("/trae.app/") {
            return "Trae"
        }
        // Zed ships as Zed.app / Zed Preview.app; both live under …/Zed*.app/
        if lowered.contains("/zed.app/")
            || lowered.contains("/zed preview.app/")
            || lowered.hasSuffix("/zed") {
            return "Zed"
        }
        // Conductor's agents run under the conductor-runtime sidecar and the
        // Conductor.app bundle, not a terminal.
        if lowered.contains("/conductor.app/contents/macos/")
            || lowered.contains("/com.conductor.app/") {
            return "Conductor"
        }
        // T3 Code also ships as "T3 Code (Beta).app" and "T3 Code (Nightly).app".
        if lowered.range(of: "/t3 code[^/]*\\.app/contents/", options: .regularExpression) != nil {
            return "T3 Code"
        }
        if lowered.contains("/qoder.app/") {
            return "Qoder"
        }
        if lowered.contains("/zcode.app/contents/macos/zcode") {
            return "ZCode"
        }
        if lowered.contains("/codebuddy.app/") {
            return "CodeBuddy"
        }
        if lowered.contains("/visual studio code - insiders.app/") {
            return "VS Code Insiders"
        }
        if lowered.contains("/visual studio code.app/") {
            return "VS Code"
        }

        // JetBrains IDEs
        if lowered.contains("/intellij idea.app/") || lowered.contains("/idea.app/") {
            return "IntelliJ IDEA"
        }
        if lowered.contains("/webstorm.app/") {
            return "WebStorm"
        }
        if lowered.contains("/pycharm.app/") {
            return "PyCharm"
        }
        if lowered.contains("/goland.app/") {
            return "GoLand"
        }
        if lowered.contains("/clion.app/") {
            return "CLion"
        }
        if lowered.contains("/rubymine.app/") {
            return "RubyMine"
        }
        if lowered.contains("/phpstorm.app/") {
            return "PhpStorm"
        }
        if lowered.contains("/rider.app/") {
            return "Rider"
        }
        if lowered.contains("/rustrover.app/") {
            return "RustRover"
        }

        return nil
    }
}
