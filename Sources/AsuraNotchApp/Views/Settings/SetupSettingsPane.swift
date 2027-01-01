import AppKit
import AsuraNotchCore
import SwiftUI

struct SetupSettingsPane: View {
    var model: AppModel

    @State private var confirmingUninstallClaudeUsage = false

    private var lang: LanguageManager { model.lang }

    var body: some View {
        Form {
            if !model.hasAnyInstalledAgent {
                emptyStateBanner
            }

            claudeConfigDirectorySection

            Section(lang.t("setup.section.hooks")) {
                AgentHookRow(
                    model: model,
                    name: "Claude Code",
                    installed: model.claudeHooksInstalled,
                    busy: model.isClaudeHookSetupBusy,
                    configLocationURL: model.claudeHookStatus?.settingsURL,
                    uninstallMessage: lang.t("settings.general.uninstallConfirmMessage.claude"),
                    installAction: { model.installClaudeHooks() },
                    uninstallAction: { model.uninstallClaudeHooks() }
                )

                AgentHookRow(
                    model: model,
                    name: "Codex",
                    installed: model.codexHooksInstalled,
                    busy: model.isCodexSetupBusy,
                    configLocationURL: codexHookConfigURL,
                    uninstallMessage: lang.t("settings.general.uninstallConfirmMessage.codex"),
                    installAction: { model.installCodexHooks() },
                    uninstallAction: { model.uninstallCodexHooks() }
                )

                AgentHookRow(
                    model: model,
                    name: "OpenCode",
                    installed: model.openCodePluginInstalled,
                    updateAvailable: !model.openCodePluginCurrent,
                    busy: model.isOpenCodeSetupBusy,
                    requiresBinary: false,
                    configLocationURL: model.openCodePluginStatus?.configURL,
                    uninstallMessage: "This will remove the Asura Notch plugin from ~/.config/opencode/plugins/.",
                    installAction: { model.installOpenCodePlugin() },
                    uninstallAction: { model.uninstallOpenCodePlugin() }
                )

                AgentHookRow(
                    model: model,
                    name: "Qoder",
                    installed: model.qoderHooksInstalled,
                    busy: model.isQoderHookSetupBusy,
                    configLocationURL: model.qoderHookStatus?.settingsURL,
                    uninstallMessage: "This will remove Asura Notch hooks from ~/.qoder/settings.json.",
                    installAction: { model.installQoderHooks() },
                    uninstallAction: { model.uninstallQoderHooks() }
                )

                AgentHookRow(
                    model: model,
                    name: "Qwen Code",
                    installed: model.qwenCodeHooksInstalled,
                    busy: model.isQwenCodeHookSetupBusy,
                    configLocationURL: model.qwenCodeHookStatus?.settingsURL,
                    uninstallMessage: "This will remove Asura Notch hooks from ~/.qwen/settings.json.",
                    installAction: { model.installQwenCodeHooks() },
                    uninstallAction: { model.uninstallQwenCodeHooks() }
                )

                AgentHookRow(
                    model: model,
                    name: "Factory",
                    installed: model.factoryHooksInstalled,
                    busy: model.isFactoryHookSetupBusy,
                    configLocationURL: model.factoryHookStatus?.settingsURL,
                    uninstallMessage: "This will remove Asura Notch hooks from ~/.factory/settings.json.",
                    installAction: { model.installFactoryHooks() },
                    uninstallAction: { model.uninstallFactoryHooks() }
                )

                AgentHookRow(
                    model: model,
                    name: "CodeBuddy",
                    installed: model.codebuddyHooksInstalled,
                    busy: model.isCodebuddyHookSetupBusy,
                    configLocationURL: model.codebuddyHookStatus?.settingsURL,
                    uninstallMessage: "This will remove Asura Notch hooks from ~/.codebuddy/settings.json.",
                    installAction: { model.installCodebuddyHooks() },
                    uninstallAction: { model.uninstallCodebuddyHooks() }
                )

                AgentHookRow(
                    model: model,
                    name: "Cursor",
                    installed: model.cursorHooksInstalled,
                    busy: model.isCursorHookSetupBusy,
                    configLocationURL: model.cursorHookStatus?.hooksURL,
                    uninstallMessage: "This will remove the Asura Notch hooks from ~/.cursor/hooks.json.",
                    installAction: { model.installCursorHooks() },
                    uninstallAction: { model.uninstallCursorHooks() }
                )

                AgentHookRow(
                    model: model,
                    name: "Gemini CLI",
                    installed: model.geminiHooksInstalled,
                    busy: model.isGeminiHookSetupBusy,
                    configLocationURL: geminiHookConfigURL,
                    uninstallMessage: "This will remove Asura Notch hooks from ~/.gemini/settings.json.",
                    installAction: { model.installGeminiHooks() },
                    uninstallAction: { model.uninstallGeminiHooks() }
                )

                AgentHookRow(
                    model: model,
                    name: "Antigravity",
                    installed: model.antigravityHasManagedDefinition,
                    updateAvailable: model.antigravityHookUpdateAvailable,
                    busy: model.isAntigravityHookSetupBusy,
                    configLocationURL: model.antigravityHookStatus?.hooksURL ?? model.antigravityHookConfigURL,
                    uninstallMessage: "This will remove Asura Notch's managed hook from ~/.gemini/config/hooks.json.",
                    installAction: { model.installAntigravityHooks() },
                    uninstallAction: { model.uninstallAntigravityHooks() }
                )
                .onAppear { model.refreshAntigravityHookStatus() }

                AgentHookRow(
                    model: model,
                    name: "Kimi CLI",
                    installed: model.kimiHooksInstalled,
                    busy: model.isKimiHookSetupBusy,
                    configLocationURL: model.kimiHookStatus?.configURL,
                    uninstallMessage: "This will remove Asura Notch hooks from ~/.kimi/config.toml.",
                    installAction: { model.installKimiHooks() },
                    uninstallAction: { model.uninstallKimiHooks() }
                )

                AgentHookRow(
                    model: model,
                    name: "Grok Build",
                    installed: model.grokHooksInstalled,
                    busy: model.isGrokHookSetupBusy,
                    configLocationURL: model.grokHookStatus?.hooksURL,
                    uninstallMessage: "This will remove Asura Notch hooks from ~/.grok/hooks/asura-notch.json.",
                    installAction: { model.installGrokHooks() },
                    uninstallAction: { model.uninstallGrokHooks() }
                )

                AgentHookRow(
                    model: model,
                    name: "ZCode",
                    installed: model.zcodeHooksInstalled,
                    busy: model.isZcodeHookSetupBusy,
                    configLocationURL: model.zcodeHookStatus?.configURL,
                    uninstallMessage: "This will remove Asura Notch hooks from ~/.zcode/cli/config.json.",
                    installAction: { model.installZcodeHooks() },
                    uninstallAction: { model.uninstallZcodeHooks() }
                )

                AgentHookRow(
                    model: model,
                    name: "Pi",
                    installed: model.piExtensionInstalled,
                    busy: model.isPiSetupBusy,
                    requiresBinary: false,
                    configLocationURL: model.piExtensionStatus?.extensionURL,
                    uninstallMessage: "This will remove the Asura Notch extension from ~/.pi/agent/extensions/.",
                    installAction: { model.installPiExtension() },
                    uninstallAction: { model.uninstallPiExtension() }
                )

                AgentHookRow(
                    model: model,
                    name: "Oh My Pi",
                    installed: model.ohMyPiExtensionInstalled,
                    busy: model.isOhMyPiSetupBusy,
                    requiresBinary: false,
                    configLocationURL: model.ohMyPiExtensionStatus?.extensionURL,
                    uninstallMessage: "This will remove the Asura Notch extension from ~/.omp/agent/extensions/.",
                    installAction: { model.installOhMyPiExtension() },
                    uninstallAction: { model.uninstallOhMyPiExtension() }
                )

                AgentHookRow(
                    model: model,
                    name: "Hermes",
                    installed: model.hermesHooksInstalled,
                    busy: model.isHermesHookSetupBusy,
                    configLocationURL: hermesHookConfigURL,
                    uninstallMessage: "This will remove Asura Notch hooks from ~/.hermes/config.yaml.",
                    installAction: { model.installHermesHooks() },
                    uninstallAction: { model.uninstallHermesHooks() }
                )
            }

            Section {
                HStack {
                    Label(lang.t("setup.usageBridge"), systemImage: "chart.bar")
                    Spacer()
                    if model.claudeUsageInstalled {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                            Text(lang.t("setup.usageBridgeReady"))
                                .foregroundStyle(.secondary)
                        }
                        Button(lang.t("settings.general.uninstall")) {
                            confirmingUninstallClaudeUsage = true
                        }
                    } else if model.isClaudeUsageSetupBusy {
                        ProgressView().controlSize(.small)
                    } else {
                        Button(lang.t("settings.general.install")) {
                            model.installClaudeUsageBridge()
                        }
                    }
                }
                .alert(lang.t("settings.general.uninstallConfirmTitle"), isPresented: $confirmingUninstallClaudeUsage) {
                    Button(lang.t("settings.general.uninstallConfirmAction"), role: .destructive) {
                        model.uninstallClaudeUsageBridge()
                    }
                    Button(lang.t("settings.general.cancel"), role: .cancel) {}
                } message: {
                    Text(lang.t("settings.general.uninstallConfirmMessage.claudeUsage"))
                }

                Toggle(lang.t("settings.general.showCodexUsage"), isOn: Binding(
                    get: { model.showCodexUsage },
                    set: { model.showCodexUsage = $0 }
                ))
            } header: {
                HStack(spacing: 4) {
                    Text(lang.t("setup.section.usage"))
                    Text(lang.t("setup.optional"))
                        .foregroundStyle(.tertiary)
                }
            }

            Section(lang.t("setup.section.permissions")) {
                HStack(alignment: .top) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(lang.t("setup.permissionsTitle"))
                            Text(lang.t("setup.permissionsDesc"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "lock.shield")
                    }
                    Spacer()
                }
            }

            HookDiagnosticsSection(model: model)

            RemoteConnectionSection(model: model)

            Section {
                Button(lang.t("setup.installAll")) {
                    if !model.claudeHooksInstalled { model.installClaudeHooks() }
                    if !model.codexHooksInstalled { model.installCodexHooks() }
                    if !model.openCodePluginCurrent { model.installOpenCodePlugin() }
                    if !model.qoderHooksInstalled { model.installQoderHooks() }
                    if !model.qwenCodeHooksInstalled { model.installQwenCodeHooks() }
                    if !model.factoryHooksInstalled { model.installFactoryHooks() }
                    if !model.codebuddyHooksInstalled { model.installCodebuddyHooks() }
                    if !model.cursorHooksInstalled { model.installCursorHooks() }
                    if !model.geminiHooksInstalled { model.installGeminiHooks() }
                    if !model.antigravityHooksInstalled { model.installAntigravityHooks() }
                    if !model.kimiHooksInstalled { model.installKimiHooks() }
                    if !model.grokHooksInstalled { model.installGrokHooks() }
                    if !model.zcodeHooksInstalled { model.installZcodeHooks() }
                    if !model.hermesHooksInstalled { model.installHermesHooks() }
                    if !model.piExtensionInstalled { model.installPiExtension() }
                    if !model.ohMyPiExtensionInstalled { model.installOhMyPiExtension() }
                    if !model.claudeUsageInstalled { model.installClaudeUsageBridge() }
                }
                .disabled(model.hooksBinaryURL == nil || allReady)
                .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(lang.t("settings.tab.setup"))
    }

    @ViewBuilder
    private var claudeConfigDirectorySection: some View {
        Section {
            HStack {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lang.t("setup.claudeConfigDir.title"))
                        Text(ClaudeConfigDirectory.resolved().path)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                } icon: {
                    Image(systemName: "folder")
                }
                Spacer()
                if ClaudeConfigDirectory.customDirectory != nil {
                    Button(lang.t("setup.claudeConfigDir.reset")) {
                        model.updateClaudeConfigDirectory(to: nil)
                    }
                    .font(.caption)
                }
                Button(lang.t("setup.claudeConfigDir.choose")) {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.canCreateDirectories = true
                    panel.showsHiddenFiles = true
                    panel.prompt = lang.t("setup.claudeConfigDir.choose")
                    if panel.runModal() == .OK, let url = panel.url {
                        model.updateClaudeConfigDirectory(to: url)
                    }
                }
            }
        } header: {
            HStack(spacing: 4) {
                Text(lang.t("setup.claudeConfigDir.section"))
                Text(lang.t("setup.optional"))
                    .foregroundStyle(.tertiary)
            }
        } footer: {
            Text(lang.t("setup.claudeConfigDir.footer"))
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    private var allReady: Bool {
        model.claudeHooksInstalled && model.codexHooksInstalled && model.openCodePluginCurrent
            && model.qoderHooksInstalled && model.qwenCodeHooksInstalled && model.factoryHooksInstalled && model.codebuddyHooksInstalled
            && model.cursorHooksInstalled && model.geminiHooksInstalled && model.antigravityHooksInstalled && model.kimiHooksInstalled
            && model.grokHooksInstalled && model.zcodeHooksInstalled
            && model.hermesHooksInstalled
            && model.piExtensionInstalled && model.ohMyPiExtensionInstalled && model.claudeUsageInstalled
    }

    @ViewBuilder
    private var emptyStateBanner: some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.tint)
                    .frame(width: 28)

                VStack(alignment: .leading, spacing: 4) {
                    Text(lang.t("setup.banner.noHooks.title"))
                        .font(.system(size: 13, weight: .semibold))
                    Text(lang.t("setup.banner.noHooks.message"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()
            }
            .padding(.vertical, 4)
        }
    }

    private var codexHookConfigURL: URL? {
        if let hooksURL = model.codexHookStatus?.hooksURL, FileManager.default.fileExists(atPath: hooksURL.path) {
            return hooksURL
        }
        return model.codexHookStatus?.configURL ?? model.codexHookStatus?.hooksURL
    }

    private var geminiHookConfigURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/settings.json")
    }

    private var hermesHookConfigURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".hermes/config.yaml")
    }
}
