import Foundation
import Testing
@testable import AsuraNotchApp

struct AlertsAndTasksTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func limit(_ percent: Double, resetsIn: TimeInterval) -> UsageLimit {
        UsageLimit(id: "claude-5h", agent: "Claude", label: "5h", percent: percent, resetsAt: now.addingTimeInterval(resetsIn))
    }

    @Test func eachLevelIsAnnouncedOncePerWindow() throws {
        var log = UsageAlertLog()
        #expect(log.check([limit(70, resetsIn: 3_600)], levels: [80], now: now).isEmpty)
        #expect(log.check([limit(82, resetsIn: 3_600)], levels: [80], now: now).map(\.kind) == [.level])
        // Saved and read back, as after a restart.
        log = try JSONDecoder().decode(UsageAlertLog.self, from: JSONEncoder().encode(log))
        #expect(log.check([limit(90, resetsIn: 3_601)], levels: [80], now: now).isEmpty)
        #expect(log.check([limit(100, resetsIn: 3_600)], levels: [80], now: now).map(\.kind) == [.usedUp])

        // The agent has not run since, so its old number is still there when the limit resets.
        let later = now.addingTimeInterval(3_660)
        #expect(log.check([limit(100, resetsIn: 3_600)], levels: [80], now: later).map(\.kind) == [.reset])
        #expect(log.check([limit(100, resetsIn: 3_600)], levels: [80], now: later).isEmpty)
        #expect(log.check([limit(81, resetsIn: 20_000)], levels: [80], now: later).map(\.kind) == [.level])
    }

    @Test func aResetDuringSleepIsNotNews() {
        var log = UsageAlertLog()
        _ = log.check([limit(85, resetsIn: 60)], levels: [80], now: now)
        #expect(log.check([], levels: [80], now: now.addingTimeInterval(8 * 3_600)).isEmpty)
        #expect(log.entries.isEmpty)
    }

    @Test func findsACommandAndItsSession() throws {
        let session = "ae8245e8-84f4-4751-812c-4ae6b0dd908c"
        let processes = """
          501   501 Tue Dec  2 09:05:06 2026     /bin/zsh -c source /Users/me/.claude/shell-snapshots/snapshot-zsh-a.sh && eval 'npm run dev -- --name '"'"'my app'"'"'' < /dev/null && pwd -P >| /tmp/claude-1-cwd
          502   501 Tue Dec  2 09:05:07 2026     /bin/zsh -c source /Users/me/.claude/shell-snapshots/snapshot-zsh-a.sh && eval 'npm run dev' < /dev/null && pwd -P >| /tmp/claude-1-cwd
          503   503 Tue Dec  2 09:05:07 2026     node server.js
        """
        let shells = BackgroundTaskFinder.shells(in: processes)
        #expect(shells.map(\.pid) == [501])
        #expect(shells.first?.command == "npm run dev -- --name 'my app'")

        let output = "/private/tmp/claude-501/-Users-me-project/\(session)/tasks/b1.output"
        let tasks = BackgroundTaskFinder.tasks(shells: shells, files: "p501\nf1\nn\(output)\n")
        #expect(tasks.map(\.sessionID) == [session])
        #expect(BackgroundTaskFinder.tasks(shells: shells, files: "p501\nf1\nn/dev/ttys001\n").isEmpty)
    }

    /// A real child process: found with its port, then stopped.
    @Test func stopsOnlyTheSameProcess() async throws {
        let session = UUID().uuidString.lowercased()
        let folder = FileManager.default.temporaryDirectory.appending(path: "\(session)/tasks", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let log = folder.appending(path: "x.output")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        // perl makes the shell a process group of its own, as Claude does.
        process.arguments = ["-e", "setpgrp(0,0); exec @ARGV", "/bin/zsh", "-c",
            ": /shell-snapshots/snapshot-x && eval 'nc -l 127.0.0.1 48733' < /dev/null && pwd -P >| /dev/null"]
        process.standardOutput = try FileHandle(forWritingTo: log)
        // Left behind by a crash, it would otherwise hold the test run's output open and `swift test` would never end.
        process.standardError = FileHandle.nullDevice
        try process.run()
        try await Task.sleep(for: .seconds(1))

        let task = try #require(try BackgroundTaskFinder.find().first { $0.sessionID == session })
        #expect(task.port == 48733)
        #expect(task.command == "nc -l 127.0.0.1 48733")

        let impostor = BackgroundTask(
            pid: task.pid, started: task.started.addingTimeInterval(-60), sessionID: session,
            command: task.command, outputPath: task.outputPath
        )
        try await BackgroundTaskFinder.stop(impostor)
        #expect(process.isRunning)
        try await BackgroundTaskFinder.stop(task)
        #expect(!process.isRunning)
        try FileManager.default.removeItem(at: folder.deletingLastPathComponent())
    }

    @Test func newFeaturesStartOnButStayOffOnceSwitchedOff() throws {
        let old = try JSONDecoder().decode(AsuraPreferences.self, from: Data(#"{"features":["focus"]}"#.utf8))
        #expect(old.features == [
            .focus, .icons, .diff, .plans, .shortcuts, .restart, .usageAlerts, .crew, .trail, .branch, .memory, .fuse, .treasure,
            .messages, .goals, .callAgain, .confirm, .glow, .quiet,
        ])
        var changed = old
        changed.features.remove(.shortcuts)
        let saved = try JSONDecoder().decode(AsuraPreferences.self, from: JSONEncoder().encode(changed))
        #expect(saved.features == changed.features)
    }
}
