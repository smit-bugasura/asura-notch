import AsuraNotchCore
import Foundation

/// Finds the tmux pane an agent runs in and the terminal that shows it.
extension ActiveAgentProcessDiscovery {
    /// An agent inside tmux descends from the tmux server and not from a
    /// terminal, so ask tmux when no terminal was recognised.
    func addTmuxInfo(to snapshot: inout ProcessSnapshot, processesByPID: [String: RunningProcess]) {
        guard snapshot.terminalApp == nil,
              let agentTTY = snapshot.terminalTTY,
              let info = resolveTmuxInfo(agentTTY: agentTTY, processesByPID: processesByPID) else {
            return
        }

        snapshot.terminalApp = info.hostTerminalApp
        snapshot.tmuxTarget = info.target
        snapshot.tmuxSocketPath = info.socketPath
    }

    private func resolveTmuxInfo(
        agentTTY: String,
        processesByPID: [String: RunningProcess]
    ) -> (target: String, hostTerminalApp: String, socketPath: String?)? {
        guard let tmuxPath = TerminalCommandLineTools.tmuxPath() else {
            return nil
        }

        // Find tmux-server process to extract socket path if custom
        var socketPath: String? = nil
        for process in processesByPID.values {
            if isTmuxServerProcess(command: process.command) {
                // Extract socket path from tmux-server command line
                let parts = process.command.split(separator: " ").map(String.init)
                for (index, part) in parts.enumerated() {
                    if (part == "-S" || part == "-L"), parts.indices.contains(index + 1) {
                        socketPath = String(parts[index + 1])
                        break
                    }
                }
                break
            }
        }

        // Query tmux list-panes to find the pane matching our TTY
        guard let tmuxTarget = queryTmuxTarget(agentTTY: agentTTY, tmuxPath: tmuxPath, socketPath: socketPath) else {
            return nil
        }

        // Find the terminal app hosting the tmux client connected to this pane
        let sessionName = tmuxTarget.split(separator: ":").first.map(String.init)
        guard let hostTerminalApp = findTmuxClientTerminal(tmuxPath: tmuxPath, socketPath: socketPath, processesByPID: processesByPID, sessionName: sessionName) else {
            return nil
        }

        return (tmuxTarget, hostTerminalApp, socketPath)
    }

    private func queryTmuxTarget(agentTTY: String, tmuxPath: String, socketPath: String?) -> String? {
        var args: [String] = ["list-panes", "-a", "-F", "#{pane_tty}\t#{session_name}:#{window_index}.#{pane_index}"]

        if let socketPath = socketPath {
            args = ["-S", socketPath] + args
        }

        guard let output = commandRunner(tmuxPath, args) else {
            return nil
        }

        for line in output.split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
            guard parts.count == 2 else {
                continue
            }

            let ptrTTY = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let target = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)

            if ptrTTY == agentTTY {
                return target
            }
        }

        return nil
    }

    private func findTmuxClientTerminal(
        tmuxPath: String,
        socketPath: String?,
        processesByPID: [String: RunningProcess],
        sessionName: String? = nil
    ) -> String? {
        // When we know the session, filter clients to that session — there may
        // be multiple tmux clients from different host terminals attached to
        // different sessions, and picking the wrong one resolves the wrong
        // terminal app.
        var args: [String] = ["list-clients", "-F", "#{client_tty}"]
        if let sessionName {
            args = ["list-clients", "-t", sessionName, "-F", "#{client_tty}"]
        }

        if let socketPath {
            args = ["-S", socketPath] + args
        }

        guard let output = commandRunner(tmuxPath, args) else {
            return nil
        }

        for clientTTYLine in output.split(separator: "\n") {
            let clientTTY = clientTTYLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clientTTY.isEmpty else {
                continue
            }

            // Find the process whose TTY matches this client TTY, then walk its parents
            for process in processesByPID.values {
                if process.terminalTTY == clientTTY {
                    if let terminalApp = terminalApp(for: process, processesByPID: processesByPID) {
                        return terminalApp
                    }
                }
            }
        }

        return nil
    }

    private func isTmuxServerProcess(command: String) -> Bool {
        let lowered = command.lowercased()
        return lowered.contains("tmux") && lowered.contains("new-session")
            || lowered.hasSuffix("tmux-server")
            || lowered.contains("tmux") && lowered.contains("server")
    }
}
