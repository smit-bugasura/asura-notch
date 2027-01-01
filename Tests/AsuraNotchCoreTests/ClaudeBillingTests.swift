import Foundation
import Testing
@testable import AsuraNotchCore

struct ClaudeBillingTests {
    @Test(arguments: [
        ([:], false), (["ANTHROPIC_API_KEY": ""], false), (["CLAUDE_CODE_USE_BEDROCK": "0"], false),
        (["ANTHROPIC_API_KEY": "test"], true), (["ANTHROPIC_AUTH_TOKEN": "test"], true), (["CLAUDE_CODE_USE_VERTEX": "1"], true),
    ] as [([String: String], Bool)])
    func aKeyOrCloudProviderIsPaidByUse(environment: [String: String], expected: Bool) {
        #expect(ClaudeBilling.paysPerUse(environment: environment) == expected)
    }

    @Test(arguments: [
        (#"{}"#, #"{"oauthAccount":{"organizationType":"claude_max","billingType":"stripe_subscription"}}"#, false),
        (#"{}"#, #"{"oauthAccount":{"billingType":"stripe_subscription"}}"#, false),
        (#"{}"#, #"{"oauthAccount":{"organizationType":"api_individual"}}"#, true),
        (#"{}"#, #"{"primaryApiKey":"test"}"#, true),
        (#"{}"#, #"{"customApiKeyResponses":{"approved":["test"],"rejected":[]}}"#, true),
        // An old yes to a key does not mean that it is still used.
        (#"{}"#, #"{"customApiKeyResponses":{"approved":["test"]},"oauthAccount":{"organizationType":"claude_pro"}}"#, false),
        (#"{}"#, #"{}"#, false),
        // A key in the settings wins over the plan.
        (#"{"apiKeyHelper":"/bin/key"}"#, #"{"oauthAccount":{"organizationType":"claude_max"}}"#, true),
        (#"{"env":{"CLAUDE_CODE_USE_BEDROCK":1}}"#, #"{"oauthAccount":{"organizationType":"claude_max"}}"#, true),
    ])
    func claudesFilesTellWhoPays(settings: String, claudeFile: String, expected: Bool) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = (folder.appending(path: "settings.json"), folder.appending(path: ".claude.json"))
        try settings.write(to: files.0, atomically: true, encoding: .utf8)
        #expect(!ClaudeBilling.paysPerUse(settings: files.1, claudeFile: files.1), "Nothing there yet")
        try claudeFile.write(to: files.1, atomically: true, encoding: .utf8)
        #expect(ClaudeBilling.paysPerUse(settings: files.0, claudeFile: files.1) == expected)
    }
}
