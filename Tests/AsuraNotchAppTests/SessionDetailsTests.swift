import AsuraNotchCore
import Foundation
import Testing
@testable import AsuraNotchApp

@MainActor
struct SessionDetailsTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func limit(_ percent: Double, label: String = "5h", resetsIn hours: Double) -> UsageLimit {
        UsageLimit(id: "claude-\(label)", agent: "Claude", label: label, percent: percent, resetsAt: now.addingTimeInterval(hours * 3_600))
    }

    @Test func aFuseBurnsOnlyWhenALimitEndsEarly() throws {
        // Half the time is over and 80% is used: it ends after 3h 7m 30s of 5 hours.
        let fuse = try #require(LimitFuse(limit(80, resetsIn: 2.5), now: now))
        #expect(fuse.runsOutAt.timeIntervalSince(fuse.startedAt) == 3.125 * 3_600)
        #expect(fuse.position(of: now) == 0.5)
        #expect(LimitFuse(limit(50, resetsIn: 2.5), now: now) == nil)
        #expect(LimitFuse(limit(51, resetsIn: 2.5), now: now) == nil, "A close finish is no reason to worry")
        #expect(LimitFuse(limit(30, resetsIn: 4.8), now: now) == nil, "Too early to tell")
        #expect(LimitFuse(limit(100, resetsIn: 2), now: now) == nil)
        #expect(LimitFuse(limit(80, resetsIn: -1), now: now) == nil)
        #expect(LimitFuse(limit(80, label: "7d", resetsIn: 84), now: now) != nil)
    }

    @Test func anEarlyEndIsAnnouncedOncePerPeriod() throws {
        // Saved by a version that did not know the fuse.
        var log = try JSONDecoder().decode(UsageAlertLog.self, from: Data(#"{"entries":{}}"#.utf8))
        #expect(log.check([limit(85, resetsIn: 2.5)], levels: [80], warnsEarly: true, now: now).map(\.kind) == [.runsOut])
        log = try JSONDecoder().decode(UsageAlertLog.self, from: JSONEncoder().encode(log))
        #expect(log.check([limit(88, resetsIn: 2.5)], levels: [80], warnsEarly: true, now: now).isEmpty)
        #expect(log.check([limit(60, resetsIn: 3.5)], levels: [80], warnsEarly: true, now: now).map(\.kind) == [.runsOut])
        #expect(log.check([limit(60, resetsIn: 7)], levels: [80], warnsEarly: false, now: now).isEmpty)
    }

    @Test func stepsOfOneKindBecomeOneStop() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "trail-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: file) }
        let steps: [(tool: String, input: [String: Any], failed: Bool)] = [
            ("Read", ["file_path": "/a/one.ts"], false),
            ("Read", ["file_path": "/a/two.ts"], false),
            ("Edit", ["file_path": "/a/pay.ts"], false),
            ("Bash", ["command": "npm test"], true),
            ("Edit", ["file_path": "/a/pay.ts"], false),
            ("Edit", ["file_path": "/a/pay.ts"], false),
            ("mcp__shop__get_menu", [:], false),
            ("Bash", ["command": "npm test"], false),
        ]
        var lines = ""
        for (index, step) in steps.enumerated() {
            var records: [[String: Any]] = [["type": "assistant", "message": ["content": [
                ["type": "tool_use", "id": "\(index)", "name": step.tool, "input": step.input],
            ]]]]
            if index < steps.count - 1 { // The last one is still running.
                records.append(["type": "user", "message": ["content": [
                    ["type": "tool_result", "tool_use_id": "\(index)", "is_error": step.failed],
                ]]])
            }
            for record in records { lines += String(decoding: try JSONSerialization.data(withJSONObject: record), as: UTF8.self) + "\n" }
        }
        try Data(lines.utf8).write(to: file)
        var log = ClaudeLog(path: file.path)
        try log.update()
        let stops = TrailView.stops(for: log.steps)
        #expect(stops.map(\.kind) == [.read, .edit, .test, .edit, .other])
        #expect(stops.map(\.count) == [2, 1, 1, 2, 1])
        #expect(stops.map(\.hasFailed) == [false, false, true, false, false])
        #expect(stops[3].subjects == ["pay.ts"])
        #expect(stops[4].subjects == ["get menu"])
    }

    @Test func treasureIsOnlyForThoseWhoPayByUse() {
        let model = AppModel(), logs = model.extras.logs
        logs.accountPaysPerUse = false
        var session = AgentSession(id: "a", title: "A", tool: .claudeCode, phase: .running, summary: "", updatedAt: now)
        session.claudeMetadata = ClaudeSessionMetadata(paysPerUse: false)
        model.state = SessionState(sessions: [session])
        #expect(!logs.hasTreasure)
        session.claudeMetadata?.paysPerUse = true
        model.state = SessionState(sessions: [session])
        #expect(logs.hasTreasure)
        model.state = SessionState()
        logs.accountPaysPerUse = true
        #expect(logs.hasTreasure)
    }

    @Test func treasureFitsAnyDay() {
        #expect(TreasureView.coinValue(forHighestDay: 0) == 1)
        #expect(TreasureView.coinValue(forHighestDay: 60) == 5)
        #expect(TreasureView.coinValue(forHighestDay: 351) == 30)
        #expect(TreasureView.coinValue(forHighestDay: 13_000) == 1_000)
        #expect(TreasureView.name(of: "claude-opus-5-6") == "Opus 5.6")
        #expect(TreasureView.name(of: "claude-haiku-4-5-20251001") == "Haiku 4.5")
        #expect(TreasureView.name(of: "claude-sonnet-5") == "Sonnet 5")
        #expect(TreasureView.lastDays(of: ClaudeCosts(), now: now).count == 30)
    }

    @Test func everyFeatureHasItsTexts() {
        for feature in NotchFeature.allCases {
            for key in ["extras.feature.\(feature.rawValue)", "extras.feature.\(feature.rawValue).note"] {
                #expect(LanguageManager.shared.t(key) != key)
            }
        }
        #expect(!AsuraPreferences.defaultFeatures.contains(.film))
    }

    @Test func aHelperIsPartOfTheSessionThatStartedIt() {
        let model = AppModel()
        model.extras.logs.model = model
        func session(_ thread: String, _ phase: SessionPhase) -> AgentSession {
            var session = AgentSession(
                id: thread, title: "Claude", tool: .claudeCode, origin: .live, attachmentState: .attached,
                phase: phase, summary: "", updatedAt: .now,
                jumpTarget: JumpTarget(
                    terminalApp: "T3 Code", workspaceName: "shop", paneTitle: "", workingDirectory: "/tmp/shop",
                    terminalSessionID: "t3code://threads/mac/\(thread)"
                )
            )
            session.isProcessAlive = true
            return session
        }
        model.extras.logs.parents = ["helper": T3CodeHelpers.Parent(threadID: "main", helperName: "Write tests")]

        model.state = SessionState(sessions: [session("main", .running), session("helper", .running)])
        #expect(model.surfacedSessions.map(\.id) == ["main"])
        #expect(model.extras.logs.helpers(of: model.surfacedSessions[0]).map(\.name) == ["Write tests"])

        // It keeps its own row when it needs the user, or works on after the other is done.
        model.state = SessionState(sessions: [session("main", .running), session("helper", .waitingForApproval)])
        #expect(Set(model.surfacedSessions.map(\.id)) == ["main", "helper"])
        model.state = SessionState(sessions: [session("main", .completed), session("helper", .running)])
        #expect(Set(model.surfacedSessions.map(\.id)) == ["main", "helper"])
    }

    @Test func aFilmKeepsEverythingButRequestsAway() {
        let model = AppModel()
        model.extras.film.model = model
        model.state = SessionState(sessions: [AgentSession(
            id: "waiting", title: "Claude", tool: .claudeCode, phase: .waitingForApproval, summary: "", updatedAt: .now
        ), AgentSession(
            id: "done", title: "Claude", tool: .claudeCode, phase: .completed, summary: "", updatedAt: .now
        )])
        let film = model.extras.film
        film.update(isFullScreen: false)
        film.update(isFullScreen: true)
        #expect(film.saysGoodbye)
        model.overlay.presentNotificationSurface(.sessionList(actionableSessionID: "done"))
        #expect(model.notchStatus == .closed)
        model.overlay.presentNotificationSurface(.sessionList(actionableSessionID: "waiting"))
        #expect(model.notchStatus == .closed)
        #expect(film.caller?.id == "waiting")
    }
}
