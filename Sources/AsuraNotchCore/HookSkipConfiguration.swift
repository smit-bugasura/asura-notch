import Foundation

/// Centralizes the per-process hook skip environment contract.
/// 集中管理“单次子进程跳过 hook”的环境变量协议。
public enum HookSkipConfiguration {
    /// Preferred Asura Notch environment key for disabling hooks in this process.
    /// Asura Notch 推荐使用的当前进程 hook 跳过开关。
    public static let asuraNotchSkipKey = "ASURA_NOTCH_SKIP_HOOKS"
    /// Compatibility alias used by existing Open Island integrations.
    /// 兼容已有 Open Island 集成使用的旧开关。
    public static let legacyOpenIslandSkipKey = "OPEN_ISLAND_SKIP"

    /// Returns true when the provided environment explicitly requests hook no-op mode.
    /// 当传入环境显式要求跳过 hook 时返回 true。
    public static func shouldSkipHooks(environment: [String: String]) -> Bool {
        isTruthy(environment[asuraNotchSkipKey])
            || isTruthy(environment[legacyOpenIslandSkipKey])
    }

    /// Interprets common shell-friendly truthy values and treats everything else as false.
    /// 只接受常见 shell 友好的真值，其它值都按 false 处理。
    private static func isTruthy(_ value: String?) -> Bool {
        guard let value else { return false }
        switch value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "1", "true", "yes", "on":
            return true
        default:
            return false
        }
    }
}
