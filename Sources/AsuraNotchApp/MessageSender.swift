import AsuraNotchCore
import Darwin
import Foundation

/// Hands the user's words to a chat that has finished its turn.
enum MessageSender {
    enum Route: Equatable, Sendable {
        /// T3 Code's own command delivers to one thread, whatever agent runs in it.
        case t3Code(thread: String)
        /// Typed into the terminal where the agent waits.
        case terminal
        /// The chat is open nowhere, so Claude continues it in the background.
        case resume
        /// Copied, and the chat opens: nothing else gets into this app.
        case paste
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    static func canMessage(_ session: AgentSession) -> Bool {
        guard session.phase == .completed, !session.isRemote, let app = session.jumpTarget?.terminalApp else { return false }
        return app.lowercased() != "unknown"
    }

    /// `isOpen` says whether the agent still runs. Two at once on one chat would split it,
    /// and words typed after an agent has ended would run as a command in the shell.
    static func route(for session: AgentSession, isOpen: Bool) -> Route {
        let target = session.jumpTarget
        if let thread = T3CodeHelpers.threadID(in: target?.terminalSessionID) { return .t3Code(thread: thread) }
        guard isOpen else {
            // The Claude app keeps its own copy of a chat, which would miss what is added from outside.
            return session.tool == .claudeCode && target?.terminalApp != "Claude.app" && target?.workingDirectory != nil ? .resume : .paste
        }
        if target?.tmuxTarget != nil { return .terminal }
        return switch target?.terminalApp.lowercased() {
        case "ghostty" where target?.terminalSessionID != nil: .terminal
        case "iterm" where target?.terminalSessionID != nil || target?.terminalTTY != nil: .terminal
        case "terminal" where target?.terminalTTY != nil: .terminal
        default: .paste
        }
    }

    /// Claude Code notes every chat that is open, with the program that runs it.
    static func isOpenInClaude(_ sessionID: String, directory: URL = ClaudeConfigDirectory.resolved()) throws -> Bool {
        let folder = directory.appending(path: "sessions")
        guard FileManager.default.fileExists(atPath: folder.path) else { return false }
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where file.pathExtension == "json" {
            // Claude may remove or rewrite a file at any moment.
            guard let data = try? Data(contentsOf: file),
                  let record = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  record["sessionId"] as? String == sessionID, let pid = record["pid"] as? Int32 else { continue }
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { continue }
            // macOS gives a number to another program later.
            guard let started = record["startedAt"] as? Double else { return true }
            if abs(started / 1_000 - Double(info.pbi_start_tvsec)) < 120 { return true }
        }
        return false
    }

    /// Returns once the message is delivered; `.resume` returns when Claude's turn is over.
    static func send(_ text: String, to session: AgentSession, by route: Route) async throws {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        switch route {
        case let .t3Code(thread):
            try await run("\(home)/.t3/bin/t3", ["thread", "send", thread, "-"], input: text)
        case .resume:
            var arguments = ["-p", "--resume", session.id]
            if let model = session.claudeMetadata?.model, !model.isEmpty { arguments += ["--model", model] }
            // Claude may do as much as before, and asks for the rest in the notch.
            if let mode = session.claudeMetadata?.permissionMode {
                arguments += ["--permission-mode", mode == .default ? "manual" : mode.rawValue]
            }
            try await run(
                "/bin/zsh", ["-lc", #"PATH="$HOME/.local/bin:$PATH:/opt/homebrew/bin:/usr/local/bin" exec claude "$@""#, "claude"] + arguments,
                input: text, directory: session.jumpTarget?.workingDirectory
            )
        case .terminal:
            guard let target = session.jumpTarget else { return }
            // A terminal takes a new line as the end of the message.
            let line = text.split(whereSeparator: \.isNewline).joined(separator: " ")
            if let pane = target.tmuxTarget {
                let paths = ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/opt/local/bin/tmux", "/usr/bin/tmux"]
                guard let tmux = paths.first(where: FileManager.default.isExecutableFile) else {
                    throw Failure(errorDescription: "tmux was not found.")
                }
                let socket = target.tmuxSocketPath.map { $0.isEmpty ? [] : ["-S", $0] } ?? []
                try await run(tmux, socket + ["send-keys", "-t", pane, "-l", "--", line])
                try await run(tmux, socket + ["send-keys", "-t", pane, "Enter"])
            } else {
                try await run("/usr/bin/osascript", ["-", line, target.terminalSessionID ?? "", target.terminalTTY ?? ""],
                              input: script(for: target.terminalApp))
            }
        case .paste:
            break
        }
    }

    /// The words are an argument and never part of the script.
    private static func script(for app: String) -> String {
        let notFound = #"error "The tab of this chat was not found.""#
        return switch app.lowercased() {
        case "ghostty": """
            on run {message, sessionID, ttyName}
                tell application "Ghostty"
                    repeat with aWindow in windows
                        repeat with aTab in tabs of aWindow
                            repeat with aTerminal in terminals of aTab
                                if (id of aTerminal as text) is sessionID then
                                    input text message to aTerminal
                                    send key "enter" to aTerminal
                                    return
                                end if
                            end repeat
                        end repeat
                    end repeat
                end tell
                \(notFound)
            end run
            """
        case "iterm": """
            on run {message, sessionID, ttyName}
                tell application "iTerm"
                    repeat with aWindow in windows
                        repeat with aTab in tabs of aWindow
                            repeat with aSession in sessions of aTab
                                if (id of aSession as text) is sessionID or (ttyName is not "" and (tty of aSession as text) is ttyName) then
                                    tell aSession
                                        write text message newline NO
                                        delay 0.1
                                        write text ""
                                    end tell
                                    return
                                end if
                            end repeat
                        end repeat
                    end repeat
                end tell
                \(notFound)
            end run
            """
        default: """
            on run {message, sessionID, ttyName}
                tell application "Terminal"
                    repeat with aWindow in windows
                        repeat with aTab in tabs of aWindow
                            if (tty of aTab as text) is ttyName then
                                do script message in aTab
                                delay 0.1
                                do script "" in aTab
                                return
                            end if
                        end repeat
                    end repeat
                end tell
                \(notFound)
            end run
            """
        }
    }

    /// Throws the program's own last words when it fails.
    static func run(_ path: String, _ arguments: [String], input: String = "", directory: String? = nil) async throws {
        let output = FileManager.default.temporaryDirectory.appending(path: "asura-message-\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: output.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: output.path])
        }
        defer { try? FileManager.default.removeItem(at: output) }
        let process = Process(), pipe = Pipe()
        // A file and not a pipe: a long answer would fill a pipe and stop Claude.
        let writer = try FileHandle(forWritingTo: output)
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        process.standardInput = pipe
        process.standardOutput = writer
        process.standardError = writer
        if let directory { process.currentDirectoryURL = URL(filePath: directory) }
        // Writing to a program that has already ended must not end this app.
        _ = fcntl(pipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        let status = try await withCheckedThrowingContinuation { (done: CheckedContinuation<Int32, any Error>) in
            process.terminationHandler = { done.resume(returning: $0.terminationStatus) }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                done.resume(throwing: error)
                return
            }
            // A program that ends without reading says why below.
            try? pipe.fileHandleForWriting.write(contentsOf: Data(input.utf8))
            try? pipe.fileHandleForWriting.close()
        }
        guard status != 0 else { return }
        let words = try String(contentsOf: output, encoding: .utf8).split(whereSeparator: \.isNewline).last.map(String.init)
        throw Failure(errorDescription: words ?? "\(URL(filePath: path).lastPathComponent) ended with error \(status).")
    }
}
