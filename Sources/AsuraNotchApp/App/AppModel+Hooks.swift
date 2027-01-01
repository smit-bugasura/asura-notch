import AsuraNotchCore
import Foundation

/// What the views need to know about the agents' hooks, and the buttons that change them.
extension AppModel {
    var isCodexSetupBusy: Bool { hooks.isCodexSetupBusy }
    var isClaudeHookSetupBusy: Bool { hooks.isClaudeHookSetupBusy }
    var isClaudeUsageSetupBusy: Bool { hooks.isClaudeUsageSetupBusy }
    var codexHookStatus: CodexHookInstallationStatus? { hooks.codexHookStatus }
    var claudeHookStatus: ClaudeHookInstallationStatus? { hooks.claudeHookStatus }
    var claudeUsageSnapshot: ClaudeUsageSnapshot? { hooks.claudeUsageSnapshot }
    var codexUsageSnapshot: CodexUsageSnapshot? { hooks.codexUsageSnapshot }
    var hooksBinaryURL: URL? { hooks.hooksBinaryURL }
    var codexHooksInstalled: Bool { hooks.codexHooksInstalled }
    var claudeHooksInstalled: Bool { hooks.claudeHooksInstalled }
    var qoderHooksInstalled: Bool { hooks.qoderHooksInstalled }
    var qwenCodeHooksInstalled: Bool { hooks.qwenCodeHooksInstalled }
    var factoryHooksInstalled: Bool { hooks.factoryHooksInstalled }
    var codebuddyHooksInstalled: Bool { hooks.codebuddyHooksInstalled }
    var qoderHookStatus: ClaudeHookInstallationStatus? { hooks.qoderHookStatus }
    var qwenCodeHookStatus: ClaudeHookInstallationStatus? { hooks.qwenCodeHookStatus }
    var factoryHookStatus: ClaudeHookInstallationStatus? { hooks.factoryHookStatus }
    var codebuddyHookStatus: ClaudeHookInstallationStatus? { hooks.codebuddyHookStatus }
    var isQoderHookSetupBusy: Bool { hooks.isQoderHookSetupBusy }
    var isQwenCodeHookSetupBusy: Bool { hooks.isQwenCodeHookSetupBusy }
    var isFactoryHookSetupBusy: Bool { hooks.isFactoryHookSetupBusy }
    var isCodebuddyHookSetupBusy: Bool { hooks.isCodebuddyHookSetupBusy }
    var openCodePluginInstalled: Bool { hooks.openCodePluginInstalled }
    var openCodePluginCurrent: Bool { hooks.openCodePluginStatus?.isCurrent == true }
    var claudeUsageInstalled: Bool { hooks.claudeUsageInstalled }
    var openCodePluginStatus: OpenCodePluginInstallationStatus? { hooks.openCodePluginStatus }
    var isOpenCodeSetupBusy: Bool { hooks.isOpenCodeSetupBusy }
    var healthReports: [HookHealthReport] { hooks.healthReports }
    var cursorHooksInstalled: Bool { hooks.cursorHooksInstalled }
    var isCursorHookSetupBusy: Bool { hooks.isCursorHookSetupBusy }
    var cursorHookStatus: CursorHookInstallationStatus? { hooks.cursorHookStatus }
    var geminiHooksInstalled: Bool { hooks.geminiHooksInstalled }
    var isGeminiHookSetupBusy: Bool { hooks.isGeminiHookSetupBusy }
    var hermesHooksInstalled: Bool { hooks.hermesHooksInstalled }
    var isHermesHookSetupBusy: Bool { hooks.isHermesHookSetupBusy }
    var antigravityHooksInstalled: Bool { hooks.antigravityHooksInstalled }
    var antigravityHasManagedDefinition: Bool { hooks.antigravityHasManagedDefinition }
    var antigravityHookUpdateAvailable: Bool { hooks.antigravityHookUpdateAvailable }
    var isAntigravityHookSetupBusy: Bool { hooks.isAntigravityHookSetupBusy }
    var antigravityHookStatus: AntigravityHookInstallationStatus? { hooks.antigravityHookStatus }
    var antigravityHookConfigURL: URL { hooks.antigravityHookConfigURL }
    var kimiHooksInstalled: Bool { hooks.kimiHooksInstalled }
    var isKimiHookSetupBusy: Bool { hooks.isKimiHookSetupBusy }
    var kimiHookStatus: KimiHookInstallationStatus? { hooks.kimiHookStatus }
    var grokHooksInstalled: Bool { hooks.grokHooksInstalled }
    var isGrokHookSetupBusy: Bool { hooks.isGrokHookSetupBusy }
    var grokHookStatus: GrokHookInstallationStatus? { hooks.grokHookStatus }
    var zcodeHooksInstalled: Bool { hooks.zcodeHooksInstalled }
    var isZcodeHookSetupBusy: Bool { hooks.isZcodeHookSetupBusy }
    var zcodeHookStatus: ZCodeHookInstallationStatus? { hooks.zcodeHookStatus }
    var piExtensionInstalled: Bool { hooks.piExtensionInstalled }
    var ohMyPiExtensionInstalled: Bool { hooks.ohMyPiExtensionInstalled }
    var isPiSetupBusy: Bool { hooks.isPiSetupBusy }
    var isOhMyPiSetupBusy: Bool { hooks.isOhMyPiSetupBusy }
    var piExtensionStatus: PiExtensionInstallationStatus? { hooks.piExtensionStatus }
    var ohMyPiExtensionStatus: PiExtensionInstallationStatus? { hooks.ohMyPiExtensionStatus }

    /// True if at least one managed hook is currently present on disk.
    /// Drives the "configure agents" empty-state prompts in the island and
    /// the settings window.
    var hasAnyInstalledAgent: Bool {
        hooks.claudeHooksInstalled
            || hooks.codexHooksInstalled
            || hooks.cursorHooksInstalled
            || hooks.qoderHooksInstalled
            || hooks.qwenCodeHooksInstalled
            || hooks.factoryHooksInstalled
            || hooks.codebuddyHooksInstalled
            || hooks.openCodePluginInstalled
            || hooks.geminiHooksInstalled
            || hooks.antigravityHooksInstalled
            || hooks.kimiHooksInstalled
            || hooks.grokHooksInstalled
            || hooks.zcodeHooksInstalled
            || hooks.hermesHooksInstalled
            || hooks.piExtensionInstalled
            || hooks.ohMyPiExtensionInstalled
    }

    func installCodexHooks() { hooks.installCodexHooks() }
    func uninstallCodexHooks() { hooks.uninstallCodexHooks() }
    func installClaudeHooks() { hooks.installClaudeHooks() }
    func uninstallClaudeHooks() { hooks.uninstallClaudeHooks() }
    func installQoderHooks() { hooks.installQoderHooks() }
    func uninstallQoderHooks() { hooks.uninstallQoderHooks() }
    func installQwenCodeHooks() { hooks.installQwenCodeHooks() }
    func uninstallQwenCodeHooks() { hooks.uninstallQwenCodeHooks() }
    func installFactoryHooks() { hooks.installFactoryHooks() }
    func uninstallFactoryHooks() { hooks.uninstallFactoryHooks() }
    func installCodebuddyHooks() { hooks.installCodebuddyHooks() }
    func uninstallCodebuddyHooks() { hooks.uninstallCodebuddyHooks() }
    func installOpenCodePlugin() { hooks.installOpenCodePlugin() }
    func uninstallOpenCodePlugin() { hooks.uninstallOpenCodePlugin() }
    func installCursorHooks() { hooks.installCursorHooks() }
    func uninstallCursorHooks() { hooks.uninstallCursorHooks() }
    func installGeminiHooks() { hooks.installGeminiHooks() }
    func uninstallGeminiHooks() { hooks.uninstallGeminiHooks() }
    func refreshAntigravityHookStatus() { hooks.refreshAntigravityHookStatus() }
    func installAntigravityHooks() { hooks.installAntigravityHooks() }
    func uninstallAntigravityHooks() { hooks.uninstallAntigravityHooks() }
    func installKimiHooks() { hooks.installKimiHooks() }
    func uninstallKimiHooks() { hooks.uninstallKimiHooks() }
    func installGrokHooks() { hooks.installGrokHooks() }
    func uninstallGrokHooks() { hooks.uninstallGrokHooks() }
    func installZcodeHooks() { hooks.installZcodeHooks() }
    func uninstallZcodeHooks() { hooks.uninstallZcodeHooks() }
    func installHermesHooks() { hooks.installHermesHooks() }
    func uninstallHermesHooks() { hooks.uninstallHermesHooks() }
    func installPiExtension() { hooks.installPiExtension() }
    func uninstallPiExtension() { hooks.uninstallPiExtension() }
    func installOhMyPiExtension() { hooks.installOhMyPiExtension() }
    func uninstallOhMyPiExtension() { hooks.uninstallOhMyPiExtension() }
    func installClaudeUsageBridge() { hooks.installClaudeUsageBridge() }
    func uninstallClaudeUsageBridge() { hooks.uninstallClaudeUsageBridge() }
    func updateClaudeConfigDirectory(to newDirectory: URL?) { hooks.updateClaudeConfigDirectory(to: newDirectory) }
    func runHealthChecks() { hooks.runHealthChecks() }
    func repairHooks() {
        Task { @MainActor in
            await hooks.repairHooksIfNeeded()
        }
    }
}
