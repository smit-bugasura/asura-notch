import AppKit
import AsuraNotchCore
import Foundation

/// What happens at launch, and the connection to the bridge.
extension AppModel {
    func startIfNeeded() {
        guard !hasStarted else {
            return
        }
        hasStarted = true

        isResolvingInitialLiveSessions = true

        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            let payload = self.discovery.loadStartupDiscoveryPayload()
            await MainActor.run {
                self.applyStartupDiscoveryPayload(payload)
            }
        }

        // These are already async or lightweight — safe to start immediately.
        hooks.refreshCodexHookStatus()
        hooks.refreshClaudeHookStatus()
        hooks.refreshCCForkHookStatuses()
        hooks.refreshOpenCodePluginStatus()
        hooks.refreshPiExtensionStatuses()
        hooks.refreshCursorHookStatus()
        hooks.refreshGrokHookStatus()
        hooks.refreshClaudeUsageState()
        hooks.startClaudeUsageMonitoringIfNeeded()
        if showCodexUsage {
            hooks.startCodexUsageMonitoringIfNeeded()
        }

        overlay.refreshOverlayDisplayConfiguration()
        overlay.ensureOverlayPanel()
        overlay.performBootAnimation()

        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.asura.features.contains(.restart) else { return }
                self.bridgeServer.releasePendingClaudeInteractions()
            }
        }

        do {
            try bridgeServer.start()
            connectBridgeObserver()
        } catch {
            isBridgeReady = false
            lastActionMessage = "Failed to start local bridge: \(error.localizedDescription)"
        }
    }

    /// Applies startup discovery results on the main thread after background I/O completes.
    private func applyStartupDiscoveryPayload(_ payload: SessionDiscoveryCoordinator.StartupDiscoveryPayload) {
        discovery.applyStartupDiscoveryPayload(payload)

        // Apply hooks binary URL and update the installed copy if the app ships a newer version.
        hooks.hooksBinaryURL = payload.hooksBinaryURL
        hooks.updateHooksBinaryIfNeeded()

        // Auto-install missing hooks and usage bridge, then run health checks.
        let hooksBinaryLocated = payload.hooksBinaryURL != nil
        Task { @MainActor [weak self] in
            guard let self else { return }

            // Wait for all status reads to complete before checking install state.
            await self.hooks.refreshAllHookStatusAndWait()

            // Reconcile persisted intent with what is actually on disk. For
            // legacy users this records existing hooks as `.installed` and
            // marks first-launch as complete so onboarding does not appear
            // on upgrade. Must run after status reads and before any
            // install decision.
            self.hooks.migrateIntentStoreIfNeeded()

            // Pi and Oh My Pi load a runtime extension that talks to the
            // bridge socket directly, so they do not depend on the hooks
            // binary and are installed whether or not it was located.
            if self.hooks.shouldAutoInstall(.pi) { self.installPiExtension() }
            if self.hooks.shouldAutoInstall(.ohMyPi) { self.installOhMyPiExtension() }
            if self.hooks.shouldAutoInstall(.openCode) { self.installOpenCodePlugin() }

            // Everything below writes the hooks binary path into agent
            // config, so it only runs once the binary has been located.
            guard hooksBinaryLocated else { return }

            // Install only hooks the user has not explicitly opted out of.
            // `shouldAutoInstall` skips `.uninstalled` agents and agents
            // whose hooks are already present — it is the single checkpoint
            // that fixes #324.
            if self.hooks.shouldAutoInstall(.claudeCode) { self.installClaudeHooks() }
            if self.hooks.shouldAutoInstall(.codex) { self.installCodexHooks() }
            if self.hooks.shouldAutoInstall(.qoder) { self.installQoderHooks() }
            if self.hooks.shouldAutoInstall(.qwenCode) { self.installQwenCodeHooks() }
            if self.hooks.shouldAutoInstall(.factory) { self.installFactoryHooks() }
            if self.hooks.shouldAutoInstall(.codebuddy) { self.installCodebuddyHooks() }
            if self.hooks.shouldAutoInstall(.cursor) { self.installCursorHooks() }
            if self.hooks.shouldAutoInstall(.gemini) { self.installGeminiHooks() }
            if self.hooks.shouldAutoInstall(.antigravity) { self.installAntigravityHooks() }
            if self.hooks.shouldAutoInstall(.kimi) { self.installKimiHooks() }
            if self.hooks.shouldAutoInstall(.grok) { self.installGrokHooks() }
            if self.hooks.shouldAutoInstall(.zcode) { self.installZcodeHooks() }
            if self.hooks.shouldAutoInstall(.hermes) { self.installHermesHooks() }
            if self.hooks.shouldAutoInstall(.claudeUsageBridge) { self.installClaudeUsageBridge() }

            // Run health checks after install to detect stale paths, conflicts, etc.
            try? await Task.sleep(for: .milliseconds(500))
            await self.hooks.repairHooksIfNeeded()
        }

        // Needs the sessions to be loaded. Its first scan runs at once, off the main thread.
        monitoring.startMonitoringIfNeeded()
    }

    // MARK: - Bridge observer connection

    private static let bridgeReconnectDelay: Duration = .seconds(2)
    private static let bridgeMaxReconnectDelay: Duration = .seconds(30)

    private func connectBridgeObserver() {
        bridgeTask?.cancel()
        bridgeReconnectTask?.cancel()

        // Explicitly disconnect the old client so its DispatchSource is
        // cancelled deterministically rather than relying on dealloc timing.
        bridgeClient.disconnect()

        // Create a fresh client for each connection attempt so we don't
        // have to worry about stale file-descriptor state.
        let client = LocalBridgeClient()
        bridgeClient = client

        let stream: AsyncThrowingStream<AgentEvent, Error>
        do {
            stream = try client.connect()
        } catch {
            isBridgeReady = false
            lastActionMessage = "Failed to connect bridge observer: \(error.localizedDescription)"
            scheduleBridgeReconnect()
            return
        }

        // A single task handles both registration and event consumption so
        // there is no untracked task that could race with a reconnect.
        bridgeTask = Task { [weak self] in
            guard let self else { return }

            do {
                try await client.send(.registerClient(role: .observer))
                self.isBridgeReady = true
                self.lastActionMessage = "Bridge ready. Waiting for Claude and Codex hook events."
            } catch {
                guard !Task.isCancelled else { return }
                self.isBridgeReady = false
                self.lastActionMessage = "Failed to register bridge observer: \(error.localizedDescription)"
                self.scheduleBridgeReconnect()
                return
            }

            do {
                for try await event in stream {
                    self.applyTrackedEvent(event)
                }
            } catch {}

            // Stream ended (server closed our connection or transient error).
            // Mark as disconnected and schedule reconnection.
            guard !Task.isCancelled else { return }
            self.isBridgeReady = false
            self.lastActionMessage = "Bridge observer disconnected. Reconnecting…"
            self.scheduleBridgeReconnect()
        }
    }

    private func scheduleBridgeReconnect() {
        bridgeReconnectTask?.cancel()
        bridgeReconnectTask = Task { [weak self] in
            var delay = Self.bridgeReconnectDelay
            while !Task.isCancelled {
                try? await Task.sleep(for: delay)
                guard let self, !Task.isCancelled else { return }
                self.connectBridgeObserver()
                // If we're now connected, stop retrying.
                if self.isBridgeReady { return }
                delay = min(delay * 2, Self.bridgeMaxReconnectDelay)
            }
        }
    }
}
