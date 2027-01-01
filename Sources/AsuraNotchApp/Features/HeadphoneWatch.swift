import CoreAudio
import Foundation

/// Tells when sound moves to headphones. macOS reports every change, so nothing runs in between.
@MainActor
final class HeadphoneWatch {
    struct Output: Equatable {
        var id: AudioObjectID
        var name: String
        var isHeadphones: Bool
    }

    private var last: AudioObjectID?
    private let onConnect: (String) -> Void

    /// Lives as long as the app: Core Audio can't reliably take a Swift listener back.
    init(onConnect: @escaping (String) -> Void) {
        self.onConnect = onConnect
        last = Self.output()?.id
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        let status = AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.changed() }
        }
        if status != noErr { NSLog("Asura Notch: could not follow the sound output (error \(status))") }
    }

    private func changed() {
        let output = Self.output()
        defer { last = output?.id }
        // macOS reports the same headphones again when their microphone turns on.
        guard let output, output.isHeadphones, output.id != last else { return }
        onConnect(output.name)
    }

    static func icon(for name: String) -> String {
        let name = name.lowercased()
        if name.contains("airpods max") { return "airpodsmax" }
        if name.contains("airpods pro") { return "airpodspro" }
        if name.contains("airpods") { return "airpods" }
        return name.contains("beats") ? "beats.headphones" : "headphones"
    }

    /// Where sound goes right now.
    static func output() -> Output? {
        guard let id: AudioObjectID = value(kAudioHardwarePropertyDefaultOutputDevice, of: AudioObjectID(kAudioObjectSystemObject), empty: 0),
              id != kAudioObjectUnknown,
              let name: CFString = value(kAudioObjectPropertyName, of: id, empty: "" as CFString) else { return nil }
        let transport: UInt32? = value(kAudioDevicePropertyTransportType, of: id, empty: 0)
        // The headphone jack says so itself: 'hdpn'.
        let source: UInt32? = value(kAudioDevicePropertyDataSource, of: id, scope: kAudioObjectPropertyScopeOutput, empty: 0)
        let isWireless = transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
        return Output(id: id, name: name as String, isHeadphones: isWireless || source == 0x6864_706E)
    }

    private static func address(
        _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func value<Value>(
        _ selector: AudioObjectPropertySelector, of object: AudioObjectID,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, empty: Value
    ) -> Value? {
        var address = address(selector, scope: scope), size = UInt32(MemoryLayout<Value>.size), value = empty
        let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) }
        return status == noErr ? value : nil
    }
}
