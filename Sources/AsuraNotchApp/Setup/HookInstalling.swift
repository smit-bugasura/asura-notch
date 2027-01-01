import Foundation
import AsuraNotchCore

/// What the hook managers have in common, so the coordinator can treat them alike.
/// OpenCode, Pi and the usage bridge need their own steps and are not here.
protocol HookInstalling: Sendable {
    associatedtype Status: ManagedHookStatus

    func status(hooksBinaryURL: URL?) throws -> Status
    func install(hooksBinaryURL: URL) throws -> Status
    func uninstall() throws -> Status
}

protocol ManagedHookStatus: Sendable {
    var managedHooksPresent: Bool { get }
}

extension AntigravityHookInstallationStatus: ManagedHookStatus {}
extension ClaudeHookInstallationStatus: ManagedHookStatus {}
extension CodexHookInstallationStatus: ManagedHookStatus {}
extension CursorHookInstallationStatus: ManagedHookStatus {}
extension GeminiHookInstallationStatus: ManagedHookStatus {}
extension GrokHookInstallationStatus: ManagedHookStatus {}
extension HermesHookInstallationStatus: ManagedHookStatus {}
extension KimiHookInstallationStatus: ManagedHookStatus {}
extension ZCodeHookInstallationStatus: ManagedHookStatus {}

extension AntigravityHookInstallationManager: HookInstalling {}
extension ClaudeHookInstallationManager: HookInstalling {}
extension CodexHookInstallationManager: HookInstalling {}
extension CursorHookInstallationManager: HookInstalling {}
extension GeminiHookInstallationManager: HookInstalling {}
extension GrokHookInstallationManager: HookInstalling {}
extension HermesHookInstallationManager: HookInstalling {}
extension KimiHookInstallationManager: HookInstalling {}
extension ZCodeHookInstallationManager: HookInstalling {}
