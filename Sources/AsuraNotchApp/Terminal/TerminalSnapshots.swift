import AsuraNotchCore
import Foundation

/// Reads the open tabs of Ghostty, Terminal and iTerm through AppleScript.
extension TerminalSessionAttachmentProbe {
    private static let appleScriptTimeout: TimeInterval = 1

    struct GhosttyTerminalSnapshot: Sendable {
        var sessionID: String
        var workingDirectory: String
        var title: String
    }

    struct TerminalTabSnapshot: Sendable {
        var tty: String
        var customTitle: String
    }

    struct ITermSessionSnapshot: Sendable {
        var sessionID: String
        var tty: String
        var title: String
    }

    enum SnapshotAvailability<Snapshot: Sendable>: Sendable {
        case unavailable(appIsRunning: Bool)
        case available([Snapshot], appIsRunning: Bool)

        var appIsRunning: Bool {
            switch self {
            case let .unavailable(appIsRunning):
                appIsRunning
            case let .available(_, appIsRunning):
                appIsRunning
            }
        }

        var hasExplicitSnapshotData: Bool {
            if case .available = self {
                return true
            }

            return false
        }

        var snapshots: [Snapshot]? {
            if case let .available(snapshots, _) = self {
                return snapshots
            }

            return nil
        }

        var isAuthoritative: Bool {
            if case .available = self {
                return true
            }

            return false
        }
    }

    func ghosttySnapshotAvailability() -> SnapshotAvailability<GhosttyTerminalSnapshot> {
        availability(bundleIdentifier: "com.mitchellh.ghostty", read: Self.ghosttySnapshots)
    }

    func terminalSnapshotAvailability() -> SnapshotAvailability<TerminalTabSnapshot> {
        availability(bundleIdentifier: "com.apple.Terminal", read: Self.terminalSnapshots)
    }

    func itermSnapshotAvailability() -> SnapshotAvailability<ITermSessionSnapshot> {
        availability(bundleIdentifier: "com.googlecode.iterm2", read: Self.itermSnapshots)
    }

    private func availability<Snapshot: Sendable>(
        bundleIdentifier: String,
        read: (TimeInterval) -> [Snapshot]?
    ) -> SnapshotAvailability<Snapshot> {
        guard isAppRunning(bundleIdentifier: bundleIdentifier) else {
            return .available([], appIsRunning: false)
        }

        return read(Self.appleScriptTimeout).map { .available($0, appIsRunning: true) } ?? .unavailable(appIsRunning: true)
    }

    // MARK: - AppleScript

    static func ghosttySnapshots(timeout: TimeInterval) -> [GhosttyTerminalSnapshot]? {
        let script = """
        set fieldSeparator to ASCII character 31
        set recordSeparator to ASCII character 30
        tell application "Ghostty"
            if not (it is running) then return ""
            set outputLines to {}
            repeat with aTerminal in terminals
                set terminalID to ""
                set terminalDirectory to ""
                set terminalTitle to ""
                try
                    set terminalID to (id of aTerminal as text)
                end try
                try
                    set terminalDirectory to (working directory of aTerminal as text)
                end try
                try
                    set terminalTitle to (name of aTerminal as text)
                end try
                set end of outputLines to terminalID & fieldSeparator & terminalDirectory & fieldSeparator & terminalTitle
            end repeat
            set AppleScript's text item delimiters to recordSeparator
            set joinedOutput to outputLines as string
            set AppleScript's text item delimiters to ""
            return joinedOutput
        end tell
        """

        return rows(of: script, fieldCount: 3, timeout: timeout)?.map {
            GhosttyTerminalSnapshot(sessionID: $0[0], workingDirectory: $0[1], title: $0[2])
        }
    }

    static func terminalSnapshots(timeout: TimeInterval) -> [TerminalTabSnapshot]? {
        let script = """
        set fieldSeparator to ASCII character 31
        set recordSeparator to ASCII character 30
        tell application "Terminal"
            if not (it is running) then return ""
            set outputLines to {}
            repeat with aWindow in windows
                repeat with aTab in tabs of aWindow
                    set tabTTY to ""
                    set tabTitle to ""
                    try
                        set tabTTY to (tty of aTab as text)
                    end try
                    try
                        set tabTitle to (custom title of aTab as text)
                    end try
                    set end of outputLines to tabTTY & fieldSeparator & tabTitle
                end repeat
            end repeat
            set AppleScript's text item delimiters to recordSeparator
            set joinedOutput to outputLines as string
            set AppleScript's text item delimiters to ""
            return joinedOutput
        end tell
        """

        return rows(of: script, fieldCount: 2, timeout: timeout)?.map {
            TerminalTabSnapshot(tty: $0[0], customTitle: $0[1])
        }
    }

    static func itermSnapshots(timeout: TimeInterval) -> [ITermSessionSnapshot]? {
        let script = """
        set fieldSeparator to ASCII character 31
        set recordSeparator to ASCII character 30
        tell application "iTerm"
            if not (it is running) then return ""
            set outputLines to {}
            repeat with aWindow in windows
                repeat with aTab in tabs of aWindow
                    repeat with aSession in sessions of aTab
                        set sessionID to ""
                        set sessionTTY to ""
                        set sessionTitle to ""
                        try
                            set sessionID to (id of aSession as text)
                        end try
                        try
                            set sessionTTY to (tty of aSession as text)
                        end try
                        try
                            set sessionTitle to (name of aSession as text)
                        end try
                        set end of outputLines to sessionID & fieldSeparator & sessionTTY & fieldSeparator & sessionTitle
                    end repeat
                end repeat
            end repeat
            set AppleScript's text item delimiters to recordSeparator
            set joinedOutput to outputLines as string
            set AppleScript's text item delimiters to ""
            return joinedOutput
        end tell
        """

        return rows(of: script, fieldCount: 3, timeout: timeout)?.map {
            ITermSessionSnapshot(sessionID: $0[0], tty: $0[1], title: $0[2])
        }
    }

    /// The records a script returns, split into fields. Nil when the script
    /// failed or took too long.
    private static func rows(of script: String, fieldCount: Int, timeout: TimeInterval) -> [[String]]? {
        guard let result = SubprocessRunner.run(
            executablePath: "/usr/bin/osascript",
            arguments: ["-e", script],
            timeout: timeout
        ), !result.timedOut, result.exitStatus == 0 else {
            return nil
        }

        return (result.standardOutput ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "\u{1e}")
            .map { $0.components(separatedBy: "\u{1f}") }
            .filter { $0.count == fieldCount }
    }
}

extension TerminalSessionAttachmentProbe.GhosttyTerminalSnapshot {
    /// The jump target updated to this terminal, or nil when nothing changes.
    func correctedJumpTarget(from existing: JumpTarget?) -> JumpTarget? {
        let hadExistingJumpTarget = existing != nil
        var jumpTarget = existing ?? JumpTarget(
            terminalApp: "Ghostty",
            workspaceName: URL(fileURLWithPath: workingDirectory).lastPathComponent,
            paneTitle: title,
            workingDirectory: workingDirectory,
            terminalSessionID: sessionID
        )

        var changed = !hadExistingJumpTarget

        if normalizedTerminalName(for: jumpTarget.terminalApp) != "ghostty" {
            jumpTarget.terminalApp = "Ghostty"
            changed = true
        }

        if nonEmptyValue(jumpTarget.terminalSessionID) != sessionID {
            jumpTarget.terminalSessionID = sessionID
            changed = true
        }

        if nonEmptyValue(jumpTarget.workingDirectory) != workingDirectory {
            jumpTarget.workingDirectory = workingDirectory
            changed = true
        }

        if let title = nonEmptyValue(title), title != jumpTarget.paneTitle {
            jumpTarget.paneTitle = title
            changed = true
        }

        let workspaceName = URL(fileURLWithPath: workingDirectory).lastPathComponent
        if !workspaceName.isEmpty, workspaceName != jumpTarget.workspaceName {
            jumpTarget.workspaceName = workspaceName
            changed = true
        }

        return changed ? jumpTarget : nil
    }
}

extension TerminalSessionAttachmentProbe.TerminalTabSnapshot {
    /// The jump target updated to this tab, or nil when nothing changes.
    func correctedJumpTarget(from existing: JumpTarget?) -> JumpTarget? {
        guard var jumpTarget = existing else {
            return nil
        }

        var changed = false

        if normalizedTerminalName(for: jumpTarget.terminalApp) != "terminal" {
            jumpTarget.terminalApp = "Terminal"
            changed = true
        }

        if nonEmptyValue(jumpTarget.terminalTTY) != tty {
            jumpTarget.terminalTTY = tty
            changed = true
        }

        if let title = nonEmptyValue(customTitle),
           title != jumpTarget.paneTitle {
            jumpTarget.paneTitle = title
            changed = true
        }

        return changed ? jumpTarget : nil
    }
}
