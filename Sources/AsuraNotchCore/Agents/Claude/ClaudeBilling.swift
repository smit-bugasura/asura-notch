import Foundation

/// Whether Claude's work is paid by use (an API key or a cloud provider) or is part of a plan.
///
/// Only whether a key is set matters here. Its value never leaves these functions.
public enum ClaudeBilling {
    /// What a session was started with. These win over a plan, in this order: cloud provider, token, key.
    public static func paysPerUse(environment: [String: String]) -> Bool {
        let providers = ["CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY"]
        return providers.contains { ["1", "true", "yes", "on"].contains(environment[$0]?.lowercased()) }
            || ["ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_API_KEY"].contains { environment[$0]?.isEmpty == false }
    }

    /// What Claude's own files say. Without a clear sign it is not paid by use.
    public static func paysPerUse(
        settings: URL = ClaudeConfigDirectory.resolved().appending(path: "settings.json"),
        claudeFile: URL = ClaudeUsageLoader.claudeFileURL
    ) -> Bool {
        // Claude rewrites these files often. If one can't be read just now, the next look will do.
        let settings = (try? JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? [String: Any]) ?? [:]
        if settings["apiKeyHelper"] is String { return true }
        if let environment = settings["env"] as? [String: Any],
           paysPerUse(environment: environment.mapValues { "\($0)" }) { return true }

        let file = (try? JSONSerialization.jsonObject(with: Data(contentsOf: claudeFile)) as? [String: Any]) ?? [:]
        if let account = file["oauthAccount"] as? [String: Any] {
            // A plan is called "claude_max" or "claude_team"; an account that buys API credits is not.
            if let type = account["organizationType"] as? String { return !type.hasPrefix("claude_") }
            if let billing = account["billingType"] as? String, billing.contains("subscription") { return false }
        }
        let approved = (file["customApiKeyResponses"] as? [String: Any])?["approved"] as? [Any]
        return file["primaryApiKey"] is String || (file["oauthAccount"] == nil && approved?.isEmpty == false)
    }
}
