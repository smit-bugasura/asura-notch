import Foundation
import AsuraNotchCore

extension HookInstallationCoordinator {
    // MARK: - Install / uninstall

    func installCodexHooks() {
        change(codexHookInstallationManager, agent: .codex, name: "Codex", status: \.codexHookStatus, busy: \.isCodexSetupBusy, install: true)
    }

    func uninstallCodexHooks() {
        change(codexHookInstallationManager, agent: .codex, name: "Codex", status: \.codexHookStatus, busy: \.isCodexSetupBusy, install: false)
    }

    func installClaudeHooks() {
        change(claudeHookInstallationManager, agent: .claudeCode, name: "Claude", status: \.claudeHookStatus, busy: \.isClaudeHookSetupBusy, install: true)
    }

    func uninstallClaudeHooks() {
        change(claudeHookInstallationManager, agent: .claudeCode, name: "Claude", status: \.claudeHookStatus, busy: \.isClaudeHookSetupBusy, install: false)
    }

    func installQoderHooks() {
        changeCCFork(qoderHookInstallationManager, agent: .qoder, name: "Qoder", status: \.qoderHookStatus, busy: \.isQoderHookSetupBusy, install: true)
    }

    func uninstallQoderHooks() {
        changeCCFork(qoderHookInstallationManager, agent: .qoder, name: "Qoder", status: \.qoderHookStatus, busy: \.isQoderHookSetupBusy, install: false)
    }

    func installQwenCodeHooks() {
        changeCCFork(qwenCodeHookInstallationManager, agent: .qwenCode, name: "Qwen Code", status: \.qwenCodeHookStatus, busy: \.isQwenCodeHookSetupBusy, install: true)
    }

    func uninstallQwenCodeHooks() {
        changeCCFork(qwenCodeHookInstallationManager, agent: .qwenCode, name: "Qwen Code", status: \.qwenCodeHookStatus, busy: \.isQwenCodeHookSetupBusy, install: false)
    }

    func installFactoryHooks() {
        changeCCFork(factoryHookInstallationManager, agent: .factory, name: "Factory", status: \.factoryHookStatus, busy: \.isFactoryHookSetupBusy, install: true)
    }

    func uninstallFactoryHooks() {
        changeCCFork(factoryHookInstallationManager, agent: .factory, name: "Factory", status: \.factoryHookStatus, busy: \.isFactoryHookSetupBusy, install: false)
    }

    func installCodebuddyHooks() {
        changeCCFork(codebuddyHookInstallationManager, agent: .codebuddy, name: "CodeBuddy", status: \.codebuddyHookStatus, busy: \.isCodebuddyHookSetupBusy, install: true)
    }

    func uninstallCodebuddyHooks() {
        changeCCFork(codebuddyHookInstallationManager, agent: .codebuddy, name: "CodeBuddy", status: \.codebuddyHookStatus, busy: \.isCodebuddyHookSetupBusy, install: false)
    }

    func installCursorHooks() {
        change(cursorHookInstallationManager, agent: .cursor, name: "Cursor", status: \.cursorHookStatus, busy: \.isCursorHookSetupBusy, install: true)
    }

    func uninstallCursorHooks() {
        change(cursorHookInstallationManager, agent: .cursor, name: "Cursor", status: \.cursorHookStatus, busy: \.isCursorHookSetupBusy, install: false)
    }

    func installGeminiHooks() {
        change(geminiHookInstallationManager, agent: .gemini, name: "Gemini", status: \.geminiHookStatus, busy: \.isGeminiHookSetupBusy, install: true)
    }

    func uninstallGeminiHooks() {
        change(geminiHookInstallationManager, agent: .gemini, name: "Gemini", status: \.geminiHookStatus, busy: \.isGeminiHookSetupBusy, install: false)
    }

    func installKimiHooks() {
        change(kimiHookInstallationManager, agent: .kimi, name: "Kimi", status: \.kimiHookStatus, busy: \.isKimiHookSetupBusy, install: true)
    }

    func uninstallKimiHooks() {
        change(kimiHookInstallationManager, agent: .kimi, name: "Kimi", status: \.kimiHookStatus, busy: \.isKimiHookSetupBusy, install: false)
    }

    func installGrokHooks() {
        change(grokHookInstallationManager, agent: .grok, name: "Grok", status: \.grokHookStatus, busy: \.isGrokHookSetupBusy, install: true)
    }

    func uninstallGrokHooks() {
        change(grokHookInstallationManager, agent: .grok, name: "Grok", status: \.grokHookStatus, busy: \.isGrokHookSetupBusy, install: false)
    }

    func installZcodeHooks() {
        change(zcodeHookInstallationManager, agent: .zcode, name: "ZCode", status: \.zcodeHookStatus, busy: \.isZcodeHookSetupBusy, install: true)
    }

    func uninstallZcodeHooks() {
        change(zcodeHookInstallationManager, agent: .zcode, name: "ZCode", status: \.zcodeHookStatus, busy: \.isZcodeHookSetupBusy, install: false)
    }

    func installHermesHooks() {
        change(hermesHookInstallationManager, agent: .hermes, name: "Hermes", status: \.hermesHookStatus, busy: \.isHermesHookSetupBusy, install: true)
    }

    func uninstallHermesHooks() {
        change(hermesHookInstallationManager, agent: .hermes, name: "Hermes", status: \.hermesHookStatus, busy: \.isHermesHookSetupBusy, install: false)
    }

    /// Installs or removes one agent's hooks, and records what the user chose once that worked.
    private func change<Manager: HookInstalling>(
        _ manager: Manager,
        agent: AgentIdentifier,
        name: String,
        status: ReferenceWritableKeyPath<HookInstallationCoordinator, Manager.Status?>,
        busy: ReferenceWritableKeyPath<HookInstallationCoordinator, Bool>,
        install: Bool
    ) {
        let hooksBinaryURL = self.hooksBinaryURL
        guard !install || hooksBinaryURL != nil else {
            onStatusMessage?("Could not find a local AsuraNotchHooks binary. Build the package first.")
            return
        }

        self[keyPath: busy] = true
        onStatusMessage?(install ? "Installing \(name) hooks." : "Removing \(name) hooks.")

        Task { [weak self] in
            guard let self else { return }

            defer { self[keyPath: busy] = false }

            do {
                let updated = if install, let hooksBinaryURL {
                    try manager.install(hooksBinaryURL: hooksBinaryURL)
                } else {
                    try manager.uninstall()
                }
                self[keyPath: status] = updated
                self.intentStore.setIntent(install ? .installed : .uninstalled, for: agent)
                if !updated.managedHooksPresent {
                    self.onStatusMessage?("\(name) hooks are not installed.")
                } else if agent == .claudeCode, (updated as? ClaudeHookInstallationStatus)?.hasClaudeIslandHooks == true {
                    self.onStatusMessage?("Claude hooks are installed. claude-island hooks are also still present.")
                } else {
                    self.onStatusMessage?("\(name) hooks are installed and ready.")
                }
            } catch {
                self.onStatusMessage?("\(name) hook update failed: \(error.localizedDescription)")
            }
        }
    }

    /// The Claude Code forks also need the helper binary to be found before removing hooks.
    private func changeCCFork(
        _ manager: ClaudeHookInstallationManager,
        agent: AgentIdentifier,
        name: String,
        status: ReferenceWritableKeyPath<HookInstallationCoordinator, ClaudeHookInstallationStatus?>,
        busy: ReferenceWritableKeyPath<HookInstallationCoordinator, Bool>,
        install: Bool
    ) {
        guard hooksBinaryURL != nil else {
            onStatusMessage?("Could not find a local AsuraNotchHooks binary. Build the package first.")
            return
        }
        change(manager, agent: agent, name: name, status: status, busy: busy, install: install)
    }

    // MARK: - Antigravity

    func installAntigravityHooks() {
        guard let hooksBinaryURL else {
            onStatusMessage?("Could not find a local AsuraNotchHooks binary. Build the package first.")
            return
        }

        updateAntigravityHooks(userMessage: "Installing Antigravity hooks.", intent: .installed) { manager in
            try manager.install(hooksBinaryURL: hooksBinaryURL)
        }
    }

    func uninstallAntigravityHooks() {
        updateAntigravityHooks(userMessage: "Removing Antigravity hooks.", intent: .uninstalled) { manager in
            try manager.uninstall()
        }
    }

    private func updateAntigravityHooks(
        userMessage: String,
        intent: AgentHookIntent,
        operation: @escaping @Sendable (AntigravityHookInstallationManager) throws -> AntigravityHookInstallationStatus
    ) {
        guard !isAntigravityHookSetupBusy else { return }
        onStatusMessage?(userMessage)

        enqueueAntigravityMutation(setBusy: true) { [weak self] in
            guard let self else { return }
            let manager = self.antigravityHookInstallationManager
            do {
                let status = try await Task.detached(priority: .utility) {
                    try operation(manager)
                }.value
                self.antigravityHookStatus = status
                self.intentStore.setIntent(intent, for: .antigravity)
                if status.managedHooksPresent {
                    self.onStatusMessage?("Antigravity hooks are installed and ready.")
                } else if status.hasManagedDefinition {
                    self.onStatusMessage?("Antigravity hooks were updated, but the helper binary is missing or outdated.")
                } else {
                    self.onStatusMessage?("Antigravity hooks are not installed.")
                }
            } catch {
                // Keep any write/verification failure visible rather than reporting success.
                self.onStatusMessage?("Antigravity hook update failed: \(error.localizedDescription)")
            }
        }
    }

    /// Serializes all writes to `~/.gemini/config/hooks.json` (both startup
    /// auto-refresh and manual Install/Uninstall actions) so concurrent mutations
    /// cannot race and trigger spurious `configurationChanged` failures.
    func enqueueAntigravityMutation(
        setBusy: Bool,
        operation: @escaping @MainActor () async -> Void
    ) {
        let previous = antigravityMutationTask
        if setBusy {
            isAntigravityHookSetupBusy = true
        }
        antigravityMutationTask = Task { @MainActor [weak self] in
            await previous?.value
            defer {
                if setBusy {
                    self?.isAntigravityHookSetupBusy = false
                }
            }
            await operation()
        }
    }

    // MARK: - OpenCode, Pi and Oh My Pi

    func installOpenCodePlugin() {
        guard let pluginData = bundledFile("asura-notch-opencode", withExtension: "js") else {
            onStatusMessage?("Could not find the bundled OpenCode plugin resource.")
            return
        }

        isOpenCodeSetupBusy = true
        onStatusMessage?("Installing OpenCode plugin.")

        Task { [weak self] in
            guard let self else { return }

            defer { self.isOpenCodeSetupBusy = false }

            do {
                let status = try self.openCodePluginInstallationManager.install(pluginSourceData: pluginData)
                self.openCodePluginStatus = status
                self.intentStore.setIntent(.installed, for: .openCode)
                if status.isInstalled {
                    self.onStatusMessage?("OpenCode plugin is installed. Restart OpenCode to activate.")
                } else {
                    self.onStatusMessage?("OpenCode plugin installation incomplete.")
                }
            } catch {
                self.onStatusMessage?("OpenCode plugin install failed: \(error.localizedDescription)")
            }
        }
    }

    func uninstallOpenCodePlugin() {
        isOpenCodeSetupBusy = true
        onStatusMessage?("Removing OpenCode plugin.")

        Task { [weak self] in
            guard let self else { return }

            defer { self.isOpenCodeSetupBusy = false }

            do {
                let status = try self.openCodePluginInstallationManager.uninstall()
                self.openCodePluginStatus = status
                self.intentStore.setIntent(.uninstalled, for: .openCode)
                self.onStatusMessage?("OpenCode plugin removed.")
            } catch {
                self.onStatusMessage?("OpenCode plugin removal failed: \(error.localizedDescription)")
            }
        }
    }

    func installPiExtension() {
        updatePiExtension(
            manager: piExtensionInstallationManager,
            agent: .pi,
            name: "Pi",
            status: \.piExtensionStatus,
            busy: \.isPiSetupBusy,
            install: true
        )
    }

    func uninstallPiExtension() {
        updatePiExtension(
            manager: piExtensionInstallationManager,
            agent: .pi,
            name: "Pi",
            status: \.piExtensionStatus,
            busy: \.isPiSetupBusy,
            install: false
        )
    }

    func installOhMyPiExtension() {
        updatePiExtension(
            manager: ohMyPiExtensionInstallationManager,
            agent: .ohMyPi,
            name: "Oh My Pi",
            status: \.ohMyPiExtensionStatus,
            busy: \.isOhMyPiSetupBusy,
            install: true
        )
    }

    func uninstallOhMyPiExtension() {
        updatePiExtension(
            manager: ohMyPiExtensionInstallationManager,
            agent: .ohMyPi,
            name: "Oh My Pi",
            status: \.ohMyPiExtensionStatus,
            busy: \.isOhMyPiSetupBusy,
            install: false
        )
    }

    private func updatePiExtension(
        manager: PiExtensionInstallationManager,
        agent: AgentIdentifier,
        name: String,
        status: ReferenceWritableKeyPath<HookInstallationCoordinator, PiExtensionInstallationStatus?>,
        busy: ReferenceWritableKeyPath<HookInstallationCoordinator, Bool>,
        install: Bool
    ) {
        let sourceData: Data?
        if install {
            sourceData = bundledFile("asura-notch-pi", withExtension: "ts")
            guard sourceData != nil else {
                onStatusMessage?("Could not find the bundled Pi extension resource.")
                return
            }
        } else {
            sourceData = nil
        }

        self[keyPath: busy] = true
        onStatusMessage?(install ? "Installing \(name) extension." : "Removing \(name) extension.")
        Task { [weak self] in
            guard let self else { return }
            defer { self[keyPath: busy] = false }
            do {
                let updated = if let sourceData {
                    try manager.install(extensionSourceData: sourceData)
                } else {
                    try manager.uninstall()
                }
                self[keyPath: status] = updated
                self.intentStore.setIntent(install ? .installed : .uninstalled, for: agent)
                self.onStatusMessage?(
                    updated.isInstalled
                        ? "\(name) extension is installed. Restart \(name) or run /reload to activate."
                        : "\(name) extension removed."
                )
            } catch {
                self.onStatusMessage?("\(name) extension update failed: \(error.localizedDescription)")
            }
        }
    }

    /// A file shipped with the app. Xcode builds keep it in the main bundle.
    func bundledFile(_ name: String, withExtension fileExtension: String) -> Data? {
        let url = Bundle.appResources.url(forResource: name, withExtension: fileExtension)
            ?? Bundle.main.url(forResource: name, withExtension: fileExtension)
        return url.flatMap { try? Data(contentsOf: $0) }
    }
}
