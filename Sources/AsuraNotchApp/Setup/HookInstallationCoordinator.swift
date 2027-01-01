import Foundation
import Observation
import AsuraNotchCore

@MainActor
@Observable
final class HookInstallationCoordinator {
    @ObservationIgnored
    let intentStore: AgentIntentStore

    init(
        intentStore: AgentIntentStore = AgentIntentStore(),
        piExtensionInstallationManager: PiExtensionInstallationManager = PiExtensionInstallationManager(agent: .pi),
        ohMyPiExtensionInstallationManager: PiExtensionInstallationManager = PiExtensionInstallationManager(agent: .ohMyPi)
    ) {
        self.intentStore = intentStore
        self.piExtensionInstallationManager = piExtensionInstallationManager
        self.ohMyPiExtensionInstallationManager = ohMyPiExtensionInstallationManager
    }

    var codexHookStatus: CodexHookInstallationStatus?
    var claudeHookStatus: ClaudeHookInstallationStatus?
    var qoderHookStatus: ClaudeHookInstallationStatus?
    var qwenCodeHookStatus: ClaudeHookInstallationStatus?
    var factoryHookStatus: ClaudeHookInstallationStatus?
    var codebuddyHookStatus: ClaudeHookInstallationStatus?
    var openCodePluginStatus: OpenCodePluginInstallationStatus?
    var cursorHookStatus: CursorHookInstallationStatus?
    var geminiHookStatus: GeminiHookInstallationStatus?
    var antigravityHookStatus: AntigravityHookInstallationStatus?
    var kimiHookStatus: KimiHookInstallationStatus?
    var grokHookStatus: GrokHookInstallationStatus?
    var zcodeHookStatus: ZCodeHookInstallationStatus?
    var hermesHookStatus: HermesHookInstallationStatus?
    var piExtensionStatus: PiExtensionInstallationStatus?
    var ohMyPiExtensionStatus: PiExtensionInstallationStatus?
    var claudeStatusLineStatus: ClaudeStatusLineInstallationStatus?
    var claudeUsageSnapshot: ClaudeUsageSnapshot?
    var codexUsageSnapshot: CodexUsageSnapshot?
    var hooksBinaryURL: URL?
    var isCodexSetupBusy = false
    var isClaudeHookSetupBusy = false
    var isQoderHookSetupBusy = false
    var isQwenCodeHookSetupBusy = false
    var isFactoryHookSetupBusy = false
    var isCodebuddyHookSetupBusy = false
    var isOpenCodeSetupBusy = false
    var isCursorHookSetupBusy = false
    var isGeminiHookSetupBusy = false
    var isAntigravityHookSetupBusy = false
    var isKimiHookSetupBusy = false
    var isGrokHookSetupBusy = false
    var isZcodeHookSetupBusy = false
    var isHermesHookSetupBusy = false
    var isPiSetupBusy = false
    var isOhMyPiSetupBusy = false
    var isClaudeUsageSetupBusy = false

    @ObservationIgnored
    var onUsageRead: (() -> Void)?

    @ObservationIgnored
    var onStatusMessage: ((String) -> Void)?

    @ObservationIgnored
    let codexHookInstallationManager = CodexHookInstallationManager()

    /// Computed so it always reflects the latest `ClaudeConfigDirectory` setting.
    var claudeHookInstallationManager: ClaudeHookInstallationManager {
        ClaudeHookInstallationManager()
    }

    @ObservationIgnored
    let qoderHookInstallationManager = ClaudeHookInstallationManager(
        claudeDirectory: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".qoder", isDirectory: true),
        hookSource: "qoder"
    )

    @ObservationIgnored
    let qwenCodeHookInstallationManager = ClaudeHookInstallationManager(
        claudeDirectory: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".qwen", isDirectory: true),
        hookSource: "qwen"
    )

    @ObservationIgnored
    let factoryHookInstallationManager = ClaudeHookInstallationManager(
        claudeDirectory: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".factory", isDirectory: true),
        hookSource: "factory"
    )

    @ObservationIgnored
    let codebuddyHookInstallationManager = ClaudeHookInstallationManager(
        claudeDirectory: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codebuddy", isDirectory: true),
        hookSource: "codebuddy"
    )

    @ObservationIgnored
    let openCodePluginInstallationManager = OpenCodePluginInstallationManager()

    @ObservationIgnored
    let cursorHookInstallationManager = CursorHookInstallationManager()

    @ObservationIgnored
    let geminiHookInstallationManager = GeminiHookInstallationManager()

    @ObservationIgnored
    let antigravityHookInstallationManager = AntigravityHookInstallationManager()

    @ObservationIgnored
    var antigravityMutationTask: Task<Void, Never>?

    var antigravityHookConfigURL: URL { antigravityHookInstallationManager.hooksURL }

    @ObservationIgnored
    let kimiHookInstallationManager = KimiHookInstallationManager()

    @ObservationIgnored
    let grokHookInstallationManager = GrokHookInstallationManager()

    @ObservationIgnored
    let zcodeHookInstallationManager = ZCodeHookInstallationManager()
    let hermesHookInstallationManager = HermesHookInstallationManager()
    let piExtensionInstallationManager: PiExtensionInstallationManager

    @ObservationIgnored
    let ohMyPiExtensionInstallationManager: PiExtensionInstallationManager

    /// Computed so it always reflects the latest `ClaudeConfigDirectory` setting.
    var claudeStatusLineInstallationManager: ClaudeStatusLineInstallationManager {
        ClaudeStatusLineInstallationManager()
    }

    @ObservationIgnored
    var claudeUsageMonitorTask: Task<Void, Never>?

    @ObservationIgnored
    var codexUsageMonitorTask: Task<Void, Never>?

    // MARK: - Computed display properties

    var codexHooksInstalled: Bool {
        codexHookStatus?.managedHooksPresent == true
    }

    var claudeHooksInstalled: Bool {
        claudeHookStatus?.managedHooksPresent == true
    }

    var qoderHooksInstalled: Bool {
        qoderHookStatus?.managedHooksPresent == true
    }

    var qwenCodeHooksInstalled: Bool {
        qwenCodeHookStatus?.managedHooksPresent == true
    }

    var factoryHooksInstalled: Bool {
        factoryHookStatus?.managedHooksPresent == true
    }

    var codebuddyHooksInstalled: Bool {
        codebuddyHookStatus?.managedHooksPresent == true
    }

    var openCodePluginInstalled: Bool {
        openCodePluginStatus?.isInstalled == true
    }

    var cursorHooksInstalled: Bool {
        cursorHookStatus?.managedHooksPresent == true
    }

    var geminiHooksInstalled: Bool {
        geminiHookStatus?.managedHooksPresent == true
    }

    var antigravityHooksInstalled: Bool {
        antigravityHookStatus?.managedHooksPresent == true
    }

    var antigravityHasManagedDefinition: Bool {
        antigravityHookStatus?.hasManagedDefinition == true
    }

    var antigravityHookUpdateAvailable: Bool {
        antigravityHookStatus?.updateAvailable == true
    }

    var kimiHooksInstalled: Bool {
        kimiHookStatus?.managedHooksPresent == true
    }

    var grokHooksInstalled: Bool {
        grokHookStatus?.managedHooksPresent == true
    }

    var zcodeHooksInstalled: Bool {
        zcodeHookStatus?.managedHooksPresent == true
    }

    var hermesHooksInstalled: Bool {
        hermesHookStatus?.managedHooksPresent == true
    }

    var piExtensionInstalled: Bool {
        piExtensionStatus?.isInstalled == true
    }

    var ohMyPiExtensionInstalled: Bool {
        ohMyPiExtensionStatus?.isInstalled == true
    }

    var claudeUsageInstalled: Bool {
        claudeStatusLineStatus?.managedStatusLineInstalled == true
    }

    // MARK: - Health reports

    var codexHealthReport: HookHealthReport?
    var claudeHealthReport: HookHealthReport?
    var openCodeHealthReport: HookHealthReport?

    /// Every report produced by the last check, in display order.
    var healthReports: [HookHealthReport] {
        [claudeHealthReport, codexHealthReport, openCodeHealthReport].compactMap(\.self)
    }

    // MARK: - Claude config directory

    /// Updates the custom Claude config directory, cleans up old hooks if present, and refreshes status.
    func updateClaudeConfigDirectory(to newDirectory: URL?) {
        let oldDirectory = ClaudeConfigDirectory.resolved()
        let oldHadHooks = claudeHookStatus?.managedHooksPresent == true

        ClaudeConfigDirectory.customDirectory = newDirectory

        // Refresh status from the new directory
        refreshClaudeHookStatus()
        refreshClaudeUsageState()

        let newPath = ClaudeConfigDirectory.resolved().path
        if oldHadHooks {
            let oldPath = oldDirectory.path
            if oldPath != newPath {
                onStatusMessage?("Claude config directory changed to \(newPath). Hooks in \(oldPath) were not removed — uninstall them manually if no longer needed.")
            }
        } else {
            onStatusMessage?("Claude config directory set to \(newPath).")
        }
    }

    // MARK: - Intent-aware helpers

    /// Reports whether the startup flow should auto-install hooks for the
    /// given agent.
    ///
    /// Post-onboarding, the only case that triggers auto-install is
    /// `.installed && !present` — i.e. the user asked for this hook in the
    /// past but it is currently missing (fresh machine, config wiped,
    /// upgraded binary path, etc). This is a repair, not a surprise
    /// install. `.untouched` and `.uninstalled` both return false;
    /// untouched agents are surfaced to the user via the first-run
    /// onboarding window and the empty-state banner instead.
    func shouldAutoInstall(_ agent: AgentIdentifier) -> Bool {
        guard intentStore.intent(for: agent) == .installed else {
            return false
        }

        switch agent {
        case .claudeCode: return !claudeHooksInstalled
        case .codex: return !codexHooksInstalled
        case .cursor: return !cursorHooksInstalled
        case .qoder: return !qoderHooksInstalled
        case .qwenCode: return !qwenCodeHooksInstalled
        case .factory: return !factoryHooksInstalled
        case .codebuddy: return !codebuddyHooksInstalled
        case .openCode: return openCodePluginStatus?.isCurrent != true
        case .gemini: return !geminiHooksInstalled
        case .antigravity: return !antigravityHasManagedDefinition
        case .kimi: return !kimiHooksInstalled
        case .grok: return !grokHooksInstalled
        case .zcode: return !zcodeHooksInstalled
        case .pi: return !(piExtensionStatus?.isCurrent ?? false)
        case .ohMyPi: return !(ohMyPiExtensionStatus?.isCurrent ?? false)
        case .hermes: return !hermesHooksInstalled
        case .claudeUsageBridge: return !claudeUsageInstalled
        }
    }

    // MARK: - Intent store migration

    /// Reconciles the persisted intent store with the hook status currently
    /// observed on disk. Must be called only after
    /// `refreshAllHookStatusAndWait()` has returned, otherwise every agent
    /// will be recorded as `.untouched` and legacy users will have their
    /// installed hooks silently forgotten.
    func migrateIntentStoreIfNeeded() {
        intentStore.migrateFromLegacyStateIfNeeded { [self] agent in
            switch agent {
            case .claudeCode: return claudeHooksInstalled
            case .codex: return codexHooksInstalled
            case .cursor: return cursorHooksInstalled
            case .qoder: return qoderHooksInstalled
            case .qwenCode: return qwenCodeHooksInstalled
            case .factory: return factoryHooksInstalled
            case .codebuddy: return codebuddyHooksInstalled
            case .openCode: return openCodePluginInstalled
            case .gemini: return geminiHooksInstalled
            case .antigravity: return antigravityHooksInstalled
            case .kimi: return kimiHooksInstalled
            case .grok: return grokHooksInstalled
            case .zcode: return zcodeHooksInstalled
            case .pi: return piExtensionInstalled
            case .ohMyPi: return ohMyPiExtensionInstalled
            case .hermes: return hermesHooksInstalled
            case .claudeUsageBridge: return claudeUsageInstalled
            }
        }
    }
}
