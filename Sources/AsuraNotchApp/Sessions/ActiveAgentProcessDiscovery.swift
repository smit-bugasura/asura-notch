import Foundation
import AsuraNotchCore

struct ActiveAgentProcessDiscovery {
    struct ProcessSnapshot: Equatable, Sendable {
        var tool: AgentTool
        var sessionID: String?
        var workingDirectory: String?
        var terminalTTY: String?
        var terminalApp: String?
        var transcriptPath: String?
        var tmuxTarget: String?
        var tmuxSocketPath: String?

        init(
            tool: AgentTool,
            sessionID: String?,
            workingDirectory: String?,
            terminalTTY: String?,
            terminalApp: String? = nil,
            transcriptPath: String? = nil,
            tmuxTarget: String? = nil,
            tmuxSocketPath: String? = nil
        ) {
            self.tool = tool
            self.sessionID = sessionID
            self.workingDirectory = workingDirectory
            self.terminalTTY = terminalTTY
            self.terminalApp = terminalApp
            self.transcriptPath = transcriptPath
            self.tmuxTarget = tmuxTarget
            self.tmuxSocketPath = tmuxSocketPath
        }
    }

    struct RunningProcess {
        let pid: String
        let parentPID: String
        let terminalTTY: String?
        let command: String
        /// Lowercased once, because every process is checked against every agent.
        let lowered: String
        let firstToken: String

        init(pid: String, parentPID: String, terminalTTY: String?, command: String) {
            self.pid = pid
            self.parentPID = parentPID
            self.terminalTTY = terminalTTY
            self.command = command
            lowered = command.lowercased()
            firstToken = String(lowered.prefix { $0 != " " })
        }
    }

    typealias CommandRunner = @Sendable (_ executablePath: String, _ arguments: [String]) -> String?

    let commandRunner: CommandRunner

    init(commandRunner: @escaping CommandRunner = { executablePath, arguments in
        SubprocessRunner.output(
            executablePath: executablePath,
            arguments: arguments,
            timeout: executablePath.hasSuffix("/lsof") ? 0.2 : 0.5
        )
    }) {
        self.commandRunner = commandRunner
    }

    func discover() -> [ProcessSnapshot] {
        let processes = runningProcesses()
        guard !processes.isEmpty else {
            return []
        }

        let processesByPID = Dictionary(uniqueKeysWithValues: processes.map { ($0.pid, $0) })

        var snapshots: [ProcessSnapshot] = []
        var claimedKeys: Set<String> = []

        for process in processes {
            // Most agent detection requires a TTY (terminal-attached process).
            // OpenCode is an exception: it can run inside IDE integrated terminals
            // that don't expose a TTY in `ps` output. Let OpenCode processes
            // through so the liveness fallback can keep their sessions alive.
            // Hermes TUI/gateway processes are also TTY-less, so without this
            // exemption they would be filtered out and their hook-managed
            // sessions could be evicted by the liveness polls.
            // ZCode is an Electron app whose processes never carry a TTY.
            if process.terminalTTY == nil
                && !process.isOpenCode
                && !process.isHermes
                && !process.isZcode
                && process.antigravitySurface == nil {
                continue
            }

            if process.isCodex {
                guard let snapshot = codexSnapshot(for: process, processesByPID: processesByPID) else {
                    continue
                }

                let claimKey = "codex:\(snapshot.sessionID ?? process.pid)"
                guard claimedKeys.insert(claimKey).inserted else {
                    continue
                }

                snapshots.append(snapshot)
                continue
            }

            if process.isClaude {
                guard let snapshot = claudeSnapshot(for: process, processesByPID: processesByPID) else {
                    continue
                }

                let claimKey = "claude:\(snapshot.sessionID ?? snapshot.terminalTTY ?? snapshot.workingDirectory ?? process.pid)"
                guard claimedKeys.insert(claimKey).inserted else {
                    continue
                }

                snapshots.append(snapshot)
                continue
            }

            if process.isCursorAgent {
                guard let snapshot = cursorSnapshot(for: process, processesByPID: processesByPID) else {
                    continue
                }

                let claimKey: String
                if let sessionID = snapshot.sessionID {
                    claimKey = "cursor:\(sessionID)"
                } else {
                    claimKey = [
                        "cursor",
                        snapshot.terminalTTY,
                        snapshot.workingDirectory,
                        process.pid,
                    ]
                    .compactMap { $0 }
                    .joined(separator: ":")
                }
                guard claimedKeys.insert(claimKey).inserted else {
                    continue
                }

                snapshots.append(snapshot)
                continue
            }

            if process.isOpenCode {
                let lsofOutput = lsofOutput(pid: process.pid)
                let cwd = lsofOutput.flatMap(workingDirectory(from:))

                // Deduplicate by TTY and working directory instead of PID.
                // Wrappers like `npm exec` and their child `node` process share the same TTY and CWD.
                // Treat a missing cwd as a wildcard for the TTY to match existing claims, but let concrete cwd overwrite wildcard.
                let ttyId = process.terminalTTY ?? process.pid
                
                if cwd == nil {
                    // Only insert wildcard if no concrete claim exists for this TTY.
                    if claimedKeys.contains(where: { $0.hasPrefix("opencode:\(ttyId):") && $0 != "opencode:\(ttyId):" }) {
                        continue
                    }
                } else {
                    // Concrete CWD: remove any existing wildcard claim for this TTY before claiming.
                    if claimedKeys.remove("opencode:\(ttyId):") != nil {
                        // Also remove the orphaned snapshot that was previously appended.
                        snapshots.removeAll {
                            $0.tool == .openCode && $0.terminalTTY == process.terminalTTY && $0.workingDirectory == nil
                        }
                    }
                }

                let claimKey = "opencode:\(ttyId):\(cwd ?? "")"
                guard claimedKeys.insert(claimKey).inserted else {
                    continue
                }

                var snapshot = ProcessSnapshot(
                    tool: .openCode,
                    sessionID: nil,
                    workingDirectory: cwd,
                    terminalTTY: process.terminalTTY,
                    terminalApp: terminalApp(for: process, processesByPID: processesByPID)
                )

                addTmuxInfo(to: &snapshot, processesByPID: processesByPID)
                snapshots.append(snapshot)
                continue
            }

            // The rest have no session ID here. Their folder and terminal are
            // enough to match them to the sessions their hooks reported.
            let tool: AgentTool
            if process.isGemini {
                tool = .geminiCLI
            } else if process.isKimi {
                tool = .kimiCLI
            } else if let surface = process.antigravitySurface {
                if surface != .cli {
                    snapshots.append(ProcessSnapshot(
                        tool: .antigravity,
                        sessionID: nil,
                        workingDirectory: nil,
                        terminalTTY: nil,
                        terminalApp: surface == .desktop ? AntigravityRuntime.desktopAppName : AntigravityRuntime.ideAppName
                    ))
                    continue
                }
                tool = .antigravity
            } else if process.isGrok {
                tool = .grokBuild
            } else if process.isZcode {
                // Every ZCode session lives in the same Electron process, so
                // per-session liveness is hook-driven (same as Kimi).
                snapshots.append(ProcessSnapshot(
                    tool: .zcode,
                    sessionID: nil,
                    workingDirectory: nil,
                    terminalTTY: nil,
                    terminalApp: terminalApp(for: process, processesByPID: processesByPID)
                ))
                continue
            } else if process.isHermes {
                tool = .hermes
            } else if let piAgent = process.piVariant {
                tool = piAgent.tool
            } else {
                continue
            }

            snapshots.append(ProcessSnapshot(
                tool: tool,
                sessionID: nil,
                workingDirectory: lsofOutput(pid: process.pid).flatMap(workingDirectory(from:)),
                terminalTTY: process.terminalTTY,
                terminalApp: terminalApp(for: process, processesByPID: processesByPID)
            ))
        }

        return snapshots
    }

    private func runningProcesses() -> [RunningProcess] {
        guard let output = commandRunner("/bin/ps", ["-Ao", "pid=,ppid=,tty=,command="]) else {
            return []
        }

        return output
            .split(whereSeparator: \.isNewline)
            .compactMap { line -> RunningProcess? in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    return nil
                }

                let components = trimmed.split(maxSplits: 3, whereSeparator: \.isWhitespace)
                guard components.count == 4 else {
                    return nil
                }

                let pid = String(components[0])
                let parentPID = String(components[1])
                let tty = components[2] == "??" ? nil : normalizedTTYForMatching(String(components[2]))
                let command = String(components[3]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !command.isEmpty else {
                    return nil
                }

                return RunningProcess(pid: pid, parentPID: parentPID, terminalTTY: tty, command: command)
            }
    }

    private func codexSnapshot(
        for process: RunningProcess,
        processesByPID: [String: RunningProcess]
    ) -> ProcessSnapshot? {
        guard let lsofOutput = lsofOutput(pid: process.pid),
              let transcriptPath = bestCodexTranscriptPath(in: lsofOutput),
              let sessionID = firstUUID(in: transcriptPath) else {
            return nil
        }

        var snapshot = ProcessSnapshot(
            tool: .codex,
            sessionID: sessionID,
            workingDirectory: workingDirectory(from: lsofOutput),
            terminalTTY: process.terminalTTY,
            terminalApp: terminalApp(for: process, processesByPID: processesByPID)
        )

        addTmuxInfo(to: &snapshot, processesByPID: processesByPID)

        return snapshot
    }

    private func cursorSnapshot(
        for process: RunningProcess,
        processesByPID: [String: RunningProcess]
    ) -> ProcessSnapshot? {
        let lsofOutput = lsofOutput(pid: process.pid)
        let workingDirectory = lsofOutput.flatMap(workingDirectory(from:))
        let sessionID = lsofOutput.flatMap(cursorConversationID(in:))

        guard workingDirectory != nil || sessionID != nil else {
            return nil
        }

        var snapshot = ProcessSnapshot(
            tool: .cursor,
            sessionID: sessionID,
            workingDirectory: workingDirectory,
            terminalTTY: process.terminalTTY,
            terminalApp: terminalApp(for: process, processesByPID: processesByPID)
        )

        addTmuxInfo(to: &snapshot, processesByPID: processesByPID)

        return snapshot
    }

    private func bestCodexTranscriptPath(in lsofOutput: String) -> String? {
        let paths = allMatchingPaths(in: lsofOutput, containing: "/.codex/sessions/", suffix: ".jsonl")
        guard !paths.isEmpty else {
            return nil
        }

        return paths.max {
            codexRolloutSortKey(for: $0) < codexRolloutSortKey(for: $1)
        }
    }

    private func codexRolloutSortKey(for path: String) -> String {
        URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    }

    private func isClaudeSubagentWorktree(_ path: String) -> Bool {
        path.contains("/.claude/worktrees/agent-")
    }

    private func claudeSnapshot(
        for process: RunningProcess,
        processesByPID: [String: RunningProcess]
    ) -> ProcessSnapshot? {
        let lsofOutput = lsofOutput(pid: process.pid)
        let workingDirectory = lsofOutput.flatMap(workingDirectory(from:))

        // Subagent processes run in .claude/worktrees/agent-*/ directories.
        // They are tracked as metadata on the parent session, not as separate sessions.
        if let cwd = workingDirectory, isClaudeSubagentWorktree(cwd) {
            return nil
        }

        let transcriptPath = lsofOutput.flatMap {
            bestClaudeTranscriptPath(in: $0, workingDirectory: workingDirectory)
        }
        let sessionID = transcriptPath.flatMap(firstUUID(in:))
            ?? claudeSessionID(from: process.command)

        guard workingDirectory != nil || sessionID != nil else {
            return nil
        }

        var snapshot = ProcessSnapshot(
            tool: .claudeCode,
            sessionID: sessionID,
            workingDirectory: workingDirectory,
            terminalTTY: process.terminalTTY,
            terminalApp: terminalApp(for: process, processesByPID: processesByPID),
            transcriptPath: transcriptPath
        )

        addTmuxInfo(to: &snapshot, processesByPID: processesByPID)

        return snapshot
    }

    private func bestClaudeTranscriptPath(in lsofOutput: String, workingDirectory: String?) -> String? {
        let paths = allMatchingPaths(in: lsofOutput, containing: "/.claude/projects/", suffix: ".jsonl")
        guard !paths.isEmpty else {
            return nil
        }

        if paths.count == 1 {
            return paths[0]
        }

        if let cwd = workingDirectory {
            let encodedCWD = cwd.replacingOccurrences(of: "/", with: "-")
            if let preferred = paths.first(where: { $0.contains(encodedCWD) }) {
                return preferred
            }
        }

        return paths.first
    }

    private func allMatchingPaths(in lsofOutput: String, containing fragment: String, suffix: String) -> [String] {
        var results: [String] = []
        for line in lsofOutput.split(whereSeparator: \.isNewline) {
            guard line.first == "n" else {
                continue
            }

            let value = String(line.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            guard value.contains(fragment), value.hasSuffix(suffix) else {
                continue
            }

            results.append(value)
        }

        return results
    }

    private func cursorConversationID(in lsofOutput: String) -> String? {
        for line in lsofOutput.split(whereSeparator: \.isNewline) {
            guard line.first == "n" else {
                continue
            }

            let value = String(line.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            guard value.contains("/.cursor/chats/"),
                  value.contains("/store.db"),
                  let conversationID = firstUUID(in: value) else {
                continue
            }

            return conversationID
        }

        return nil
    }

    func terminalApp(
        for process: RunningProcess,
        processesByPID: [String: RunningProcess]
    ) -> String? {
        var currentParentPID = process.parentPID
        var visited: Set<String> = []

        while !currentParentPID.isEmpty,
              currentParentPID != "0",
              currentParentPID != "1",
              visited.insert(currentParentPID).inserted,
              let parent = processesByPID[currentParentPID] {
            if let terminalApp = parent.recognizedTerminalApp {
                return terminalApp
            }

            currentParentPID = parent.parentPID
        }

        return nil
    }

    /// `-nP` keeps lsof from looking up host and port names, which can take seconds.
    private func lsofOutput(pid: String) -> String? {
        commandRunner("/usr/sbin/lsof", ["-a", "-p", pid, "-nP", "-Fn"])
    }

    private func workingDirectory(from lsofOutput: String) -> String? {
        let lines = lsofOutput.split(whereSeparator: \.isNewline).map(String.init)
        for index in lines.indices {
            guard lines[index] == "fcwd",
                  lines.indices.contains(index + 1) else {
                continue
            }

            let nextLine = lines[index + 1]
            guard nextLine.first == "n" else {
                continue
            }

            let value = String(nextLine.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            let decoded = HexEscapedUTF8.decodeIfNeeded(value)
            if decoded.hasPrefix("/") {
                return decoded
            }
        }

        return nil
    }

    private func firstUUID(in text: String) -> String? {
        let pattern = #"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return nil
        }

        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              let matchRange = Range(match.range, in: text) else {
            return nil
        }

        return String(text[matchRange]).lowercased()
    }

    private func claudeSessionID(from command: String) -> String? {
        let tokens = command.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else {
            return nil
        }

        for index in tokens.indices {
            let token = tokens[index]

            if token == "--resume" || token == "-r" || token == "--session-id" {
                let nextIndex = tokens.index(after: index)
                guard tokens.indices.contains(nextIndex) else {
                    continue
                }

                if let sessionID = firstUUID(in: tokens[nextIndex]) {
                    return sessionID
                }
            }

            if token.hasPrefix("--resume=") || token.hasPrefix("--session-id=") {
                let value = String(token.split(separator: "=", maxSplits: 1).last ?? "")
                if let sessionID = firstUUID(in: value) {
                    return sessionID
                }
            }
        }

        return nil
    }
}
