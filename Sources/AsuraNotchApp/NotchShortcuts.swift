import AppKit
import Carbon.HIToolbox
import Observation

/// Which request the shortcuts answer right now.
struct ShortcutTarget: Equatable {
    let sessionID: String
    let requestID: UUID
    /// Nil for a request to allow; otherwise how many answers can be picked by number.
    let optionCount: Int?
}

struct ShortcutPress: Equatable {
    enum Key: Equatable {
        case allow, deny, option(Int)
    }

    let id = UUID()
    let requestID: UUID
    let key: Key
}

/// ⌘Y, ⌘N and ⌘1–4 while a request is on screen. The notch does not take the
/// keyboard away from the app in front, so these are system-wide hot keys that
/// exist only for that time. They need no permission.
@MainActor
@Observable
final class NotchShortcuts {
    /// A card can appear while someone is typing, so the keys wait until it was seen.
    static let armingDelay: Duration = .seconds(1)
    private static let signature = OSType(0x4153_5552) // "ASUR"

    private(set) var armed: ShortcutTarget?
    private(set) var lastPress: ShortcutPress?
    var error: OSStatus?

    @ObservationIgnored private var hotKeys: [EventHotKeyRef] = []
    @ObservationIgnored private var handler: EventHandlerRef?

    func arm(_ target: ShortcutTarget) {
        disarm()
        if handler == nil {
            var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
                var id = EventHotKeyID()
                let status = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &id
                )
                guard status == noErr, let context else { return status }
                let shortcuts = Unmanaged<NotchShortcuts>.fromOpaque(context).takeUnretainedValue()
                let number = Int(id.id)
                // Carbon calls back on the main thread.
                MainActor.assumeIsolated { shortcuts.pressed(number) }
                return noErr
            }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
            guard status == noErr else {
                error = status
                return
            }
        }

        var keys: [(code: Int, number: Int)] = [(kVK_ANSI_Y, 101)]
        if let count = target.optionCount {
            keys += zip([kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4], 1...4).prefix(count).map { ($0, $1) }
        } else {
            keys.append((kVK_ANSI_N, 102))
        }
        for key in keys {
            var hotKey: EventHotKeyRef?
            let status = RegisterEventHotKey(
                UInt32(key.code), UInt32(cmdKey), EventHotKeyID(signature: Self.signature, id: UInt32(key.number)),
                GetApplicationEventTarget(), 0, &hotKey
            )
            if let hotKey { hotKeys.append(hotKey) } else { error = status }
        }
        armed = target
    }

    func disarm() {
        for hotKey in hotKeys { UnregisterEventHotKey(hotKey) }
        hotKeys = []
        if armed != nil { armed = nil }
    }

    func pressed(_ number: Int) {
        guard let armed else { return }
        let key: ShortcutPress.Key = switch number {
        case 101: .allow
        case 102: .deny
        default: .option(number - 1)
        }
        lastPress = ShortcutPress(requestID: armed.requestID, key: key)
    }
}
