import Foundation
import Testing
@testable import OpenIslandApp
import OpenIslandCore

@MainActor
struct AsuraMoodTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    private func session(_ id: String, _ phase: SessionPhase, age: TimeInterval = 0) -> AgentSession {
        AgentSession(id: id, title: id, tool: .claudeCode, phase: phase, summary: "", updatedAt: now.addingTimeInterval(-age))
    }

    @Test(arguments: [
        ("Edit", nil, AsuraMood.code), ("apply_patch", nil, .code), (nil, nil, .code),
        ("Read", nil, .read), ("Grep", nil, .search), ("WebFetch", nil, .search),
        ("Bash", "git status", .run), ("Bash", "swift test --filter A", .test), ("exec_command", "npm run latest", .run),
        ("ExitPlanMode", nil, .plan), ("TodoWrite", nil, .plan),
    ] as [(String?, String?, AsuraMood)])
    func toolPicksTheEquipment(tool: String?, input: String?, expected: AsuraMood) {
        #expect(AsuraMood(toolName: tool, input: input) == expected)
    }

    @Test
    func attentionBeatsWorkAndWorkBeatsFinished() {
        let done = session("a", .completed), running = session("b", .running), waiting = session("c", .waitingForApproval)
        #expect(AsuraMood(sessions: [done, running, waiting], at: now) == .ask)
        #expect(AsuraMood(sessions: [done, running], at: now) == .code)
        #expect(AsuraMood(sessions: [done], at: now) == .done)
        #expect(AsuraMood(sessions: [], at: now) == .idle)
    }

    @Test
    func finishedTurnRestsAfterAWhile() {
        #expect(AsuraMood(sessions: [session("a", .completed, age: 46)], at: now) == .idle)
    }

    @Test
    func failedTurnLooksWorriedUntilTheNextGoodOne() {
        var state = SessionState(sessions: [session("a", .running)])
        state.apply(.sessionCompleted(SessionCompleted(sessionID: "a", summary: "", timestamp: now, isFailure: true)))
        #expect(AsuraMood(sessions: state.sessions, at: now) == .fail)
        state.apply(.sessionCompleted(SessionCompleted(sessionID: "a", summary: "", timestamp: now)))
        #expect(AsuraMood(sessions: state.sessions, at: now) == .done)
    }

    @Test(arguments: AsuraMood.allCases)
    func everyMoodHasItsPictures(mood: AsuraMood) {
        for frame in AsuraLayerView.faceFrames(for: mood) {
            #expect(AsuraLayerView.image(frame.name) != nil, "missing \(frame.name)")
        }
        #expect(AsuraPreferences.art.contains(mood.defaultArt))
    }

    @Test(arguments: AsuraPreferences.art)
    func everyChoiceHasItsPicture(art: String) {
        #expect(AsuraLayerView.image("asura-art-\(art)") != nil)
    }

    @Test
    func chosenPoseIsSavedAndUnknownOnesFallBack() throws {
        var preferences = AsuraPreferences()
        preferences.setArt("item-17", for: .idle)
        let saved = try JSONDecoder().decode(AsuraPreferences.self, from: JSONEncoder().encode(preferences))
        #expect(saved.art(for: .idle) == "item-17")

        preferences.setArt(AsuraMood.idle.defaultArt, for: .idle)
        #expect(preferences.customArt.isEmpty)

        let old = try JSONDecoder().decode(AsuraPreferences.self, from: Data(#"{"customArt":{"code":"gone"}}"#.utf8))
        #expect(old.art(for: .code) == AsuraMood.code.defaultArt)
        #expect(old.isEnabled && old.replyCardSeconds == 30)
    }
}
