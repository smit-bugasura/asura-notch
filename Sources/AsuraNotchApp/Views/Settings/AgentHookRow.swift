import AppKit
import SwiftUI

/// One agent on the setup page: whether its hooks are installed, and the buttons to change that.
struct AgentHookRow: View {
    let model: AppModel
    let name: String
    let installed: Bool
    var updateAvailable = false
    let busy: Bool
    var requiresBinary = true
    var configLocationURL: URL?
    /// Asked before anything is removed.
    let uninstallMessage: String
    let installAction: () -> Void
    let uninstallAction: () -> Void

    @State private var isConfirming = false

    private var lang: LanguageManager { model.lang }

    var body: some View {
        HStack {
            Label(name, systemImage: "terminal")
            Spacer()
            if installed {
                HStack(spacing: 8) {
                    if let configLocationURL {
                        Button {
                            revealInFinder(configLocationURL)
                        } label: {
                            Image(systemName: "arrow.up.forward.square")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help(lang.t("setup.revealConfigLocation"))
                    }
                    HStack(spacing: 4) {
                        Image(systemName: updateAvailable ? "arrow.triangle.2.circlepath.circle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(updateAvailable ? .orange : .green)
                        Text(updateAvailable ? lang.t("settings.general.updateAvailable") : lang.t("settings.general.activated"))
                            .foregroundStyle(.secondary)
                    }
                    if updateAvailable {
                        Button(lang.t("settings.general.update")) {
                            installAction()
                        }
                        .font(.caption)
                        .disabled(busy || (requiresBinary && model.hooksBinaryURL == nil))
                    }
                    Button(lang.t("settings.general.uninstall")) {
                        isConfirming = true
                    }
                    .foregroundStyle(.red)
                    .font(.caption)
                    .disabled(busy)
                }
            } else if busy {
                ProgressView().controlSize(.small)
            } else {
                Button(lang.t("settings.general.install")) {
                    installAction()
                }
                .disabled(requiresBinary && model.hooksBinaryURL == nil)
            }
        }
        .alert(lang.t("settings.general.uninstallConfirmTitle"), isPresented: $isConfirming) {
            Button(lang.t("settings.general.uninstallConfirmAction"), role: .destructive) { uninstallAction() }
            Button(lang.t("settings.general.cancel"), role: .cancel) {}
        } message: {
            Text(uninstallMessage)
        }
    }

    private func revealInFinder(_ url: URL) {
        let fileManager = FileManager.default
        let standardizedURL = url.standardizedFileURL

        if fileManager.fileExists(atPath: standardizedURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([standardizedURL])
            return
        }

        let directoryURL = standardizedURL.deletingLastPathComponent()
        if fileManager.fileExists(atPath: directoryURL.path) {
            NSWorkspace.shared.open(directoryURL)
        }
    }
}
