import AsuraNotchCore
import Foundation

/// Jumps to a tmux or Zellij pane through their command line tools.
extension TerminalJumpService {
    // MARK: - Tmux CLI-based jump

    func jumpToTmuxPane(_ target: JumpTarget) -> Bool {
        guard let tmuxTarget = target.tmuxTarget, !tmuxTarget.isEmpty else {
            return false
        }

        guard let tmuxPath = TerminalCommandLineTools.tmuxPath() else {
            return false
        }

        // tmuxTarget is "session:window.pane" (e.g. "oss-contributions:3.0")
        // When running from a macOS GUI app (outside tmux), there is no
        // "current client" — $TMUX is not set. We must explicitly find the
        // client TTY and pass it via -c to switch-client.

        func socketArgs() -> [String] {
            if let socketPath = target.tmuxSocketPath, !socketPath.isEmpty {
                return ["-S", socketPath]
            }
            return []
        }

        // Extract "session:window" and "session" from "session:window.pane"
        let sessionWindow: String
        if let dotIndex = tmuxTarget.lastIndex(of: ".") {
            sessionWindow = String(tmuxTarget[tmuxTarget.startIndex..<dotIndex])
        } else {
            sessionWindow = tmuxTarget
        }

        let sessionName: String
        if let colonIndex = tmuxTarget.firstIndex(of: ":") {
            sessionName = String(tmuxTarget[tmuxTarget.startIndex..<colonIndex])
        } else {
            sessionName = tmuxTarget
        }

        // Find the client TTY (and the session it is already attached to) so we
        // can explicitly target it with switch-client.
        let clientLine = runTmuxCommand(tmuxPath: tmuxPath, socketArgs: socketArgs(),
                                        args: ["list-clients", "-F", "#{client_tty}\t#{client_session}"])?
            .components(separatedBy: "\n").first { !$0.isEmpty }
        let clientFields = clientLine?.components(separatedBy: "\t") ?? []
        let clientTTY = clientFields.first.flatMap { $0.isEmpty ? nil : $0 }
        let clientSession = clientFields.count > 1 ? clientFields[1] : nil

        // Step 1: switch-client — point the client at the target session.
        // Skip it when the client is already attached to that session: a
        // redundant switch-client makes terminals that mirror tmux state
        // (e.g. iTerm2's tmux integration, `tmux -CC`) re-attach and rebuild
        // every native window, which loses window placement/fullscreen.
        // select-window / select-pane below are enough in that case.
        if let clientTTY = clientTTY, clientSession != sessionName {
            _ = runTmuxCommand(tmuxPath: tmuxPath, socketArgs: socketArgs(),
                               args: ["switch-client", "-c", clientTTY, "-t", sessionName])
        }

        // Step 2: select-window — switch to the correct window.
        _ = runTmuxCommand(tmuxPath: tmuxPath, socketArgs: socketArgs(),
                           args: ["select-window", "-t", sessionWindow])

        // Step 3: select-pane — focus the exact pane.
        let spResult = runTmuxCommand(tmuxPath: tmuxPath, socketArgs: socketArgs(),
                                      args: ["select-pane", "-t", tmuxTarget])

        return spResult != nil
    }

    /// Run a tmux command and return its stdout (nil on failure).
    func runTmuxCommand(tmuxPath: String, socketArgs: [String], args: [String]) -> String? {
        guard let result = SubprocessRunner.run(
            executablePath: tmuxPath,
            arguments: socketArgs + args,
            timeout: .infinity
        ), result.exitStatus == 0 else {
            return nil
        }

        return (result.standardOutput ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Zellij CLI-based jump

    /// Parses the encoded `terminalSessionID` (format: `paneId:sessionName`)
    /// and uses `zellij action` to switch to the tab containing that pane.
    func jumpToZellijPane(_ target: JumpTarget) -> Bool {
        guard let encoded = target.terminalSessionID, !encoded.isEmpty else {
            return false
        }

        let parts = encoded.split(separator: ":", maxSplits: 1)
        let paneIDString = String(parts[0])
        let sessionName = parts.count > 1 ? String(parts[1]) : nil

        guard let paneID = Int(paneIDString) else {
            return false
        }

        guard let zellijPath = TerminalCommandLineTools.path(of: "zellij", candidates: [
            NSHomeDirectory() + "/.local/bin/zellij",
            "/usr/local/bin/zellij",
            "/opt/homebrew/bin/zellij",
        ]) else {
            return false
        }

        // Query all panes to find which tab contains our target pane.
        guard let tabPosition = zellijTabPosition(
            zellijPath: zellijPath,
            sessionName: sessionName,
            paneID: paneID
        ) else {
            return false
        }

        // Switch to the tab (1-indexed).
        let sessionArguments = sessionName.map { $0.isEmpty ? [] : ["--session", $0] } ?? []
        guard let goToTab = SubprocessRunner.run(
            executablePath: zellijPath,
            arguments: sessionArguments + ["action", "go-to-tab", "\(tabPosition + 1)"],
            timeout: .infinity
        ) else {
            return false
        }

        // Activate the parent terminal app window.
        if let parentBundleID = Self.zellijParentTerminals.first(where: { appRunningChecker($0) }) {
            try? openAction(["-b", parentBundleID])
        }

        return goToTab.exitStatus == 0
    }

    private struct ZellijPaneInfo: Decodable {
        let id: Int
        let tabPosition: Int?

        enum CodingKeys: String, CodingKey {
            case id
            case tabPosition = "tab_position"
        }
    }

    /// Queries Zellij for pane info and returns the tab position of the given pane.
    private func zellijTabPosition(
        zellijPath: String,
        sessionName: String?,
        paneID: Int
    ) -> Int? {
        let sessionArguments = sessionName.map { $0.isEmpty ? [] : ["--session", $0] } ?? []
        guard let output = SubprocessRunner.output(
            executablePath: zellijPath,
            arguments: sessionArguments + ["action", "list-panes", "--json", "--tab"],
            timeout: .infinity
        ), let panes = try? JSONDecoder().decode([ZellijPaneInfo].self, from: Data(output.utf8)) else {
            return nil
        }

        return panes.first(where: { $0.id == paneID })?.tabPosition
    }
}
