import Foundation

/// A command Claude started and left running, such as a dev server.
struct BackgroundTask: Identifiable, Equatable, Sendable {
    /// Also the process group, because Claude gives every command its own.
    let pid: Int32
    /// Tells this process from a later one that got the same number.
    let started: Date
    let sessionID: String
    let command: String
    let outputPath: String
    var port: Int?

    var id: String { "\(pid)-\(started.timeIntervalSince1970)" }
}

/// Finds those commands with `ps` and `lsof`. It only looks at the shells Claude
/// itself started, and reads which ports they listen on without connecting to them.
enum BackgroundTaskFinder {
    static func find() throws -> [BackgroundTask] {
        let processes = try output(of: "/bin/ps", ["-Axwwo", "pid=,pgid=,lstart=,command="])
        let shells = shells(in: processes)
        guard !shells.isEmpty else { return [] }

        let files = try output(of: "/usr/sbin/lsof", [
            "-nP", "-a", "-p", shells.map { String($0.pid) }.joined(separator: ","), "-d", "1", "-Fn",
        ])
        var tasks = tasks(shells: shells, files: files)
        guard !tasks.isEmpty else { return [] }

        let groups = members(of: Set(tasks.map(\.pid)), in: processes)
        let sockets = try output(of: "/usr/sbin/lsof", [
            "-nP", "-a", "-p", groups.keys.map(String.init).joined(separator: ","), "-iTCP", "-sTCP:LISTEN", "-Fn",
        ])
        let ports = names(in: sockets)
        for index in tasks.indices {
            tasks[index].port = groups.filter { $0.value == tasks[index].pid }
                .flatMap { ports[$0.key] ?? [] }
                .compactMap { $0.split(separator: ":").last.flatMap { Int($0) } }
                .min()
        }
        return tasks.sorted { $0.started < $1.started }
    }

    /// Looks again first, so a number that now belongs to another program is never stopped.
    static func stop(_ task: BackgroundTask) async throws {
        for signal in [SIGTERM, SIGKILL] {
            guard try find().contains(where: { $0.id == task.id && $0.command == task.command }) else { return }
            if kill(-task.pid, signal) == -1, errno != ESRCH {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EPERM)
            }
            // Time to shut down cleanly before it is ended.
            try await Task.sleep(for: .seconds(3))
        }
    }

    // MARK: - Reading the output

    typealias Shell = (pid: Int32, started: Date, command: String)

    static func shells(in processes: String) -> [Shell] {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "EEE MMM d HH:mm:ss yyyy"

        return processes.split(separator: "\n").compactMap { line in
            guard line.contains("/shell-snapshots/snapshot-") else { return nil }
            let parts = line.split(maxSplits: 7, whereSeparator: \.isWhitespace)
            guard parts.count == 8, let pid = Int32(parts[0]), parts[0] == parts[1],
                  let started = format.date(from: parts[2...6].joined(separator: " ")),
                  // … && eval 'the command' < /dev/null && pwd -P >| …
                  let start = parts[7].range(of: "&& eval ")?.upperBound else { return nil }
            var command = String(parts[7][start...])
            if let end = command.range(of: " && pwd -P >|", options: .backwards) { command = String(command[..<end.lowerBound]) }
            if command.hasSuffix(" < /dev/null") { command.removeLast(12) }
            if command.count > 1, command.hasPrefix("'"), command.hasSuffix("'") { command = String(command.dropFirst().dropLast()) }
            command = command.replacingOccurrences(of: "'\"'\"'", with: "'").replacingOccurrences(of: "'\\''", with: "'")
            return (pid, started, command)
        }
    }

    /// The file a command prints to sits in a folder named after its session.
    static func tasks(shells: [Shell], files: String) -> [BackgroundTask] {
        let printsTo = names(in: files)
        return shells.compactMap { shell in
            guard let path = printsTo[shell.pid]?.first else { return nil }
            let parts = path.split(separator: "/")
            guard parts.count > 3, parts[parts.count - 2] == "tasks", path.hasSuffix(".output"),
                  UUID(uuidString: String(parts[parts.count - 3])) != nil else { return nil }
            return BackgroundTask(
                pid: shell.pid, started: shell.started, sessionID: String(parts[parts.count - 3]),
                command: shell.command, outputPath: path
            )
        }
    }

    private static func members(of groups: Set<Int32>, in processes: String) -> [Int32: Int32] {
        var members: [Int32: Int32] = [:]
        for line in processes.split(separator: "\n") {
            let parts = line.split(maxSplits: 2, whereSeparator: \.isWhitespace)
            guard parts.count == 3, let pid = Int32(parts[0]), let group = Int32(parts[1]), groups.contains(group) else { continue }
            members[pid] = group
        }
        return members
    }

    /// `lsof -F` prints one field per line: `p` starts a process, `n` is a file or address.
    private static func names(in output: String) -> [Int32: [String]] {
        var names: [Int32: [String]] = [:]
        var pid: Int32?
        for line in output.split(separator: "\n") {
            if line.hasPrefix("p") { pid = Int32(line.dropFirst()) }
            if line.hasPrefix("n"), let pid { names[pid, default: []].append(String(line.dropFirst())) }
        }
        return names
    }

    private static func output(of path: String, _ arguments: [String]) throws -> String {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        // Dates in a fixed language.
        process.environment = ["LC_ALL": "C"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        // lsof also ends with 1 when some process has nothing to show, so its status says little.
        return String(decoding: data, as: UTF8.self)
    }
}
