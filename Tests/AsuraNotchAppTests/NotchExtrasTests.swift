import Foundation
import Testing
@testable import AsuraNotchApp
import AsuraNotchCore

@MainActor
struct NotchExtrasTests {
    @Test
    func needsYouAlwaysWinsOverReactions() {
        #expect(AsuraMood.ask.reacting(onBreak: true, meetingSoon: true, nearLimit: true, musicPlaying: true) == .ask)
        #expect(AsuraMood.code.reacting(onBreak: true, meetingSoon: true, nearLimit: true, musicPlaying: true) == .nap)
        #expect(AsuraMood.code.reacting(onBreak: false, meetingSoon: true, nearLimit: true, musicPlaying: true) == .meeting)
        #expect(AsuraMood.code.reacting(onBreak: false, meetingSoon: false, nearLimit: true, musicPlaying: true) == .tired)
        #expect(AsuraMood.code.reacting(onBreak: false, meetingSoon: false, nearLimit: false, musicPlaying: true) == .code)
        #expect(AsuraMood.idle.reacting(onBreak: false, meetingSoon: false, nearLimit: false, musicPlaying: true) == .music)
    }

    @Test
    func todoListShowsLateThenTodayThenUndated() {
        let now = Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 4, hour: 12))!
        let items = [
            TodoItem(id: "undated", title: "", due: nil),
            TodoItem(id: "tomorrow", title: "", due: now.addingTimeInterval(86_400)),
            TodoItem(id: "tonight", title: "", due: now.addingTimeInterval(3_600)),
            TodoItem(id: "late", title: "", due: now.addingTimeInterval(-86_400 * 3)),
        ]
        #expect(NotchExtras.today(items, now: now).map(\.id) == ["late", "tonight", "undated"])
    }

    @Test
    func recapCountsFinishedTurnsButNotInterruptedOnes() {
        let extras = NotchExtras(), now = Date.now
        var state = SessionState(sessions: [
            AgentSession(id: "a", title: "a", tool: .codex, phase: .running, summary: "", updatedAt: now),
            AgentSession(id: "b", title: "b", tool: .codex, phase: .running, summary: "", updatedAt: now),
        ])
        extras.track(.sessionHeartbeat(SessionHeartbeat(sessionID: "a", timestamp: now)), sessions: state.sessions, now: now)
        for (id, interrupted) in [("a", false), ("b", true)] {
            let event = AgentEvent.sessionCompleted(SessionCompleted(sessionID: id, summary: "", timestamp: now, isInterrupt: interrupted))
            state.apply(event)
            extras.track(event, sessions: state.sessions, now: now.addingTimeInterval(120))
        }
        #expect(extras.recap.finished == 1)
        #expect(extras.recap.seconds == 120)
    }

    @Test
    func featureChoicesSurviveSavingAndUnknownOnesAreIgnored() throws {
        var preferences = AsuraPreferences()
        preferences.features = [.todo, .music]
        let saved = try JSONDecoder().decode(AsuraPreferences.self, from: JSONEncoder().encode(preferences))
        #expect(saved.features == [.todo, .music])
        let newer = try JSONDecoder().decode(AsuraPreferences.self, from: Data(#"{"features":["focus","teleport"]}"#.utf8))
        #expect(newer.features == [
            .focus, .icons, .diff, .plans, .shortcuts, .restart, .usageAlerts, .crew, .trail, .branch, .memory, .fuse, .treasure,
            .messages, .goals, .callAgain, .confirm, .glow, .quiet,
        ])
    }
}
