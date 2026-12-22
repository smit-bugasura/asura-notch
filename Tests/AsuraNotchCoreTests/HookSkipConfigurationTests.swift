import Testing
@testable import AsuraNotchCore

/// Verifies the per-process hook skip environment contract.
/// 验证单次子进程 hook 跳过环境变量协议。
struct HookSkipConfigurationTests {
    /// Accepts common truthy spellings for the preferred Asura Notch key.
    /// 推荐的新环境变量接受常见真值写法。
    @Test
    func asuraNotchSkipHooksAcceptsTruthyValues() {
        for value in ["1", "true", "TRUE", "yes", "on", " 1 "] {
            #expect(HookSkipConfiguration.shouldSkipHooks(environment: [
                HookSkipConfiguration.asuraNotchSkipKey: value,
            ]))
        }
    }

    /// Keeps compatibility with existing Open Island-based wrappers.
    /// 保留对已有 Open Island wrapper 的兼容。
    @Test
    func legacyOpenIslandSkipAliasIsSupported() {
        #expect(HookSkipConfiguration.shouldSkipHooks(environment: [
            HookSkipConfiguration.legacyOpenIslandSkipKey: "1",
        ]))
    }

    /// Rejects unset or non-truthy values so hooks remain enabled by default.
    /// 未设置或非真值时保持默认启用 hook。
    @Test
    func skipHooksRejectsFalsyOrMissingValues() {
        for value in ["", "0", "false", "no", "off", "random"] {
            #expect(!HookSkipConfiguration.shouldSkipHooks(environment: [
                HookSkipConfiguration.asuraNotchSkipKey: value,
            ]))
        }

        #expect(!HookSkipConfiguration.shouldSkipHooks(environment: [:]))
    }
}
