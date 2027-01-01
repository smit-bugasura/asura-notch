import Foundation
import AsuraNotchCore

extension HookInstallationCoordinator {
    // MARK: - Refresh

    func refreshCodexHookStatus() {
        Task { [weak self] in
            guard let self else { return }
            self.readHookStatus(self.codexHookInstallationManager, name: "Codex", into: \.codexHookStatus)
        }
    }

    func refreshClaudeHookStatus() {
        Task { [weak self] in
            guard let self else { return }
            self.readHookStatus(self.claudeHookInstallationManager, name: "Claude", into: \.claudeHookStatus)
        }
    }

    func refreshCursorHookStatus() {
        Task { [weak self] in
            guard let self else { return }
            self.readHookStatus(self.cursorHookInstallationManager, name: "Cursor", into: \.cursorHookStatus)
        }
    }

    func refreshGrokHookStatus() {
        Task { [weak self] in
            guard let self else { return }
            self.readHookStatus(self.grokHookInstallationManager, name: "Grok", into: \.grokHookStatus)
        }
    }

    func refreshCCForkHookStatuses() {
        Task { [weak self] in
            guard let self else { return }
            self.readHookStatus(self.qoderHookInstallationManager, name: "Qoder", into: \.qoderHookStatus)
            self.readHookStatus(self.qwenCodeHookInstallationManager, name: "Qwen Code", into: \.qwenCodeHookStatus)
            self.readHookStatus(self.factoryHookInstallationManager, name: "Factory", into: \.factoryHookStatus)
            self.readHookStatus(self.codebuddyHookInstallationManager, name: "CodeBuddy", into: \.codebuddyHookStatus)
        }
    }

    func refreshOpenCodePluginStatus() {
        Task { [weak self] in
            self?.readOpenCodePluginStatus()
        }
    }

    func refreshAntigravityHookStatus() {
        Task { [weak self] in
            guard let self else { return }
            let manager = self.antigravityHookInstallationManager
            let binaryURL = self.hooksBinaryURL
            do {
                let status = try await Task.detached(priority: .utility) {
                    try manager.status(hooksBinaryURL: binaryURL)
                }.value
                self.antigravityHookStatus = status
            } catch {
                self.onStatusMessage?("Failed to read Antigravity hook status: \(error.localizedDescription)")
            }
        }
    }

    func refreshPiExtensionStatuses() {
        Task { [weak self] in
            guard let self else { return }
            self.loadPiExtensionStatuses()
        }
    }

    /// Reads Pi and Oh My Pi installation status independently so one
    /// corrupted manifest cannot block the other agent's status refresh.
    func loadPiExtensionStatuses() {
        do {
            piExtensionStatus = try piExtensionInstallationManager.status()
        } catch {
            onStatusMessage?(
                "Failed to read Pi extension status: \(error.localizedDescription)"
            )
        }

        do {
            ohMyPiExtensionStatus = try ohMyPiExtensionInstallationManager.status()
        } catch {
            onStatusMessage?(
                "Failed to read Oh My Pi extension status: \(error.localizedDescription)"
            )
        }
    }

    /// Reads every status before returning, so startup can decide what to install.
    /// Cursor is not here: startup refreshes it on its own.
    func refreshAllHookStatusAndWait() async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { @MainActor in
                self.readHookStatus(self.claudeHookInstallationManager, name: "Claude", into: \.claudeHookStatus)
            }
            group.addTask { @MainActor in
                self.readHookStatus(self.codexHookInstallationManager, name: "Codex", into: \.codexHookStatus)
            }
            group.addTask { @MainActor in
                self.readOpenCodePluginStatus()
            }
            group.addTask { @MainActor in
                do {
                    let usageState = try Self.readClaudeUsageState(with: self.claudeStatusLineInstallationManager)
                    self.claudeStatusLineStatus = usageState.status
                    self.claudeUsageSnapshot = usageState.snapshot
                } catch {
                    self.onStatusMessage?("Failed to read Claude usage state: \(error.localizedDescription)")
                }
            }
            group.addTask { @MainActor in
                self.readHookStatus(self.qoderHookInstallationManager, name: "Qoder", into: \.qoderHookStatus)
                self.readHookStatus(self.qwenCodeHookInstallationManager, name: "Qwen Code", into: \.qwenCodeHookStatus)
                self.readHookStatus(self.factoryHookInstallationManager, name: "Factory", into: \.factoryHookStatus)
                self.readHookStatus(self.codebuddyHookInstallationManager, name: "CodeBuddy", into: \.codebuddyHookStatus)
            }
            group.addTask { @MainActor in
                self.readHookStatus(self.geminiHookInstallationManager, name: "Gemini", into: \.geminiHookStatus)
            }
            group.addTask { @MainActor in
                self.readHookStatus(self.antigravityHookInstallationManager, name: "Antigravity", into: \.antigravityHookStatus)
            }
            group.addTask { @MainActor in
                self.readHookStatus(self.kimiHookInstallationManager, name: "Kimi", into: \.kimiHookStatus)
            }
            group.addTask { @MainActor in
                self.readHookStatus(self.grokHookInstallationManager, name: "Grok", into: \.grokHookStatus)
            }
            group.addTask { @MainActor in
                self.readHookStatus(self.zcodeHookInstallationManager, name: "ZCode", into: \.zcodeHookStatus)
            }
            group.addTask { @MainActor in
                self.readHookStatus(self.hermesHookInstallationManager, name: "Hermes", into: \.hermesHookStatus)
            }
            group.addTask { @MainActor in
                self.loadPiExtensionStatuses()
            }
        }
    }

    private func readHookStatus<Manager: HookInstalling>(
        _ manager: Manager,
        name: String,
        into status: ReferenceWritableKeyPath<HookInstallationCoordinator, Manager.Status?>
    ) {
        do {
            self[keyPath: status] = try manager.status(hooksBinaryURL: hooksBinaryURL)
        } catch {
            onStatusMessage?("Failed to read \(name) hook status: \(error.localizedDescription)")
        }
    }

    private func readOpenCodePluginStatus() {
        do {
            openCodePluginStatus = try openCodePluginInstallationManager.status(
                expectedPluginData: bundledFile("asura-notch-opencode", withExtension: "js")
            )
        } catch {
            onStatusMessage?("Failed to read OpenCode plugin status: \(error.localizedDescription)")
        }
    }
}
