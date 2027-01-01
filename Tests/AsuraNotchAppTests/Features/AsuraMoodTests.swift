import Foundation
import Testing
@testable import AsuraNotchApp
import AsuraNotchCore

@MainActor
struct AsuraMoodTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    private func session(_ id: String, _ phase: SessionPhase, age: TimeInterval = 0) -> AgentSession {
        AgentSession(id: id, title: id, tool: .claudeCode, phase: phase, summary: "", updatedAt: now.addingTimeInterval(-age))
    }

    @Test(arguments: [
        ("Edit", nil, AsuraMood.code), ("apply_patch", nil, .code), (nil, nil, .code),
        ("Read", nil, .read), ("Grep", nil, .search), ("WebFetch", nil, .search),
        ("Bash", "git status", .run), ("Bash", "cat Tests/A.swift src/test.py", .run), ("Bash", "scripts/test.sh", .test), ("Bash", "swift test --filter A", .test), ("exec_command", "npm run latest", .run),
        ("ExitPlanMode", nil, .plan), ("TodoWrite", nil, .plan), ("mcp__Claude_Browser__computer", nil, .search),
    ] as [(String?, String?, AsuraMood)])
    func toolPicksTheEquipment(tool: String?, input: String?, expected: AsuraMood) {
        #expect(AsuraMood(toolName: tool, input: input) == expected)
    }

    @Test(arguments: [
        ("Bash", "cd /a && swift test", "Run all tests", "Run all tests"),
        ("Bash", "git status", nil, "git status"),
        ("Edit", "/a/src/Login.tsx", "Login.tsx", "Editing Login.tsx"),
        ("write_stdin", "yes", nil, "yes"),
        ("read_file", "/a/hooks.md", nil, "Reading hooks.md"),
        ("Grep", "func save", nil, "Searching for func save"),
        ("WebFetch", "What changed?", "example.com", "Reading example.com"),
        ("TodoWrite", #"{"todos":[]}"#, nil, "Planning"),
        ("Skill", "docs", nil, "Skill docs"),
        ("mcp__Claude_Browser__computer", #"{"action":"screenshot"}"#, nil, "Using the browser"),
        ("mcp__files__publish_files", #"{"files":[]}"#, nil, "Publish Files"),
    ] as [(String, String, String?, String)])
    func activityReadsLikeASentence(tool: String, input: String, summary: String?, expected: String) {
        var running = session("a", .running)
        running.claudeMetadata = ClaudeSessionMetadata(currentTool: tool, currentToolInputPreview: input, currentToolSummary: summary)
        let lang = LanguageManager()
        #expect(running.activityText(in: lang) == expected)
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
            #expect(AsuraLayerView.image(frame.name, height: 68) != nil, "missing \(frame.name)")
        }
        #expect(AsuraPreferences.art.contains(mood.defaultArt))
    }

    @Test(arguments: AsuraPreferences.art)
    func everyChoiceHasItsPicture(art: String) {
        #expect(AsuraLayerView.image("asura-art-\(art)", height: 160) != nil)
    }

    /// Stars, glasses and half-closed eyes stay as drawn; every other picture looks around.
    @Test(arguments: AsuraPreferences.art + ["face-1", "face-4", "face-7", "face-9"])
    func openEyesCanLookAround(picture: String) {
        guard AsuraLayerView.image("asura-eyes-\(picture)", height: 68) != nil else {
            #expect(["pose-4", "pose-5", "pose-6", "pose-7", "pose-8", "item-1", "item-3", "item-4", "item-6"].contains(picture))
            return
        }
        let eyes = AsuraLayerView.eyes(in: "asura-eyes-\(picture)")
        #expect(eyes.count == (["pose-3", "face-4"].contains(picture) ? 1 : 2)) // These two wink.
        #expect(eyes.allSatisfy { $0.reach.width > 0.01 && $0.reach.height > 0.005 })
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
