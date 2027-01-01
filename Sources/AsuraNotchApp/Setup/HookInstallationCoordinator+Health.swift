import Foundation
import AsuraNotchCore

extension HookInstallationCoordinator {
    // MARK: - Auto-update hooks binary

    /// Overwrites the installed hooks binary if the app bundle ships a newer version.
    /// Call once at startup after hooksBinaryURL is set.
    func updateHooksBinaryIfNeeded() {
        guard let sourceURL = hooksBinaryURL else { return }

        enqueueAntigravityMutation(setBusy: false) { [weak self] in
            guard let self else { return }
            let manager = self.antigravityHookInstallationManager
            let (commonResult, antigravityResult) = await Task.detached(priority: .utility) {
                let common = Result { try ManagedHooksBinary.updateIfNeeded(from: sourceURL) }
                let antigravity = Result { try manager.updateIfNeeded(hooksBinaryURL: sourceURL) }
                return (common, antigravity)
            }.value

            switch commonResult {
            case .success(true):
                self.onStatusMessage?("Hooks binary updated to match the current app version.")
                self.refreshCodexHookStatus()
                self.refreshClaudeHookStatus()
                self.refreshCursorHookStatus()
                self.refreshAntigravityHookStatus()
            case .success(false):
                break
            case let .failure(error):
                self.onStatusMessage?("Failed to update hooks binary: \(error.localizedDescription)")
            }

            switch antigravityResult {
            case .success(true):
                self.refreshAntigravityHookStatus()
            case .success(false):
                break
            case let .failure(error):
                self.onStatusMessage?("Failed to update Antigravity hooks: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Health check & auto-repair

    /// Runs health checks for Claude, Codex and OpenCode hooks.
    func runHealthChecks() {
        Task { @MainActor [weak self] in
            guard let self else { return }

            let (claudeReport, codexReport, openCodeReport) = await self.readHealthReports()

            if !claudeReport.isHealthy || !codexReport.isHealthy || !openCodeReport.isHealthy {
                let claudeIssueCount = claudeReport.errors.count
                let codexIssueCount = codexReport.errors.count
                let openCodeIssueCount = openCodeReport.errors.count
                self.onStatusMessage?("Hook health check: \(claudeIssueCount) Claude, \(codexIssueCount) Codex, \(openCodeIssueCount) OpenCode issue(s).")
            }
        }
    }

    /// Attempts to auto-repair repairable issues by re-installing hooks, only for
    /// agents the user has turned on.
    /// Returns true if any repairs were attempted.
    @discardableResult
    func repairHooksIfNeeded() async -> Bool {
        var repaired = false

        // Re-run health checks first
        let (claudeReport, codexReport, openCodeReport) = await readHealthReports()

        // Repair Claude hooks if there are repairable issues
        if !claudeReport.repairableIssues.isEmpty, intentStore.intent(for: .claudeCode) == .installed, hooksBinaryURL != nil {
            onStatusMessage?("Repairing Claude hooks: \(claudeReport.repairableIssues.map(\.description).joined(separator: "; "))")
            installClaudeHooks()
            repaired = true
        }

        // Repair Codex hooks if there are repairable issues
        if !codexReport.repairableIssues.isEmpty, intentStore.intent(for: .codex) == .installed, hooksBinaryURL != nil {
            onStatusMessage?("Repairing Codex hooks: \(codexReport.repairableIssues.map(\.description).joined(separator: "; "))")
            installCodexHooks()
            repaired = true
        }

        // Repair OpenCode plugin if there are repairable issues
        if !openCodeReport.repairableIssues.isEmpty, intentStore.intent(for: .openCode) == .installed {
            onStatusMessage?("Repairing OpenCode plugin: \(openCodeReport.repairableIssues.map(\.description).joined(separator: "; "))")
            installOpenCodePlugin()
            repaired = true
        }

        // Refresh health reports after repair
        if repaired {
            try? await Task.sleep(for: .milliseconds(500))
            let (updatedClaude, updatedCodex, updatedOpenCode) = await readHealthReports()

            if updatedClaude.isHealthy && updatedCodex.isHealthy && updatedOpenCode.isHealthy {
                onStatusMessage?("Hook repair completed successfully.")
            } else {
                let remaining = updatedClaude.errors.count + updatedCodex.errors.count + updatedOpenCode.errors.count
                onStatusMessage?("Hook repair finished with \(remaining) remaining issue(s).")
            }
        }

        return repaired
    }

    /// Checks all three integrations in the background and keeps the reports.
    private func readHealthReports() async -> (claude: HookHealthReport, codex: HookHealthReport, openCode: HookHealthReport) {
        let binaryURL = hooksBinaryURL
        let (claude, codex, openCode) = await Task.detached(priority: .utility) {
            let claude = HookHealthCheck.checkClaude(hooksBinaryURL: binaryURL)
            let codex = HookHealthCheck.checkCodex(hooksBinaryURL: binaryURL)
            let openCode = HookHealthCheck.checkOpenCode()
            return (claude, codex, openCode)
        }.value

        claudeHealthReport = claude
        codexHealthReport = codex
        openCodeHealthReport = openCode
        return (claude, codex, openCode)
    }
}
