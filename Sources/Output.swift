import AppKit
import CoreAudio

/// The Mac's sound outputs. Switching moves all sound, like the Sound menu does.
/// Apple reserves system-wide AirPlay discovery for its own apps, so a receiver is listed only once macOS has connected to it.
enum Output {
    struct Device: Equatable { let id: AudioObjectID; let name: String }

    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private static func address(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        .init(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private static func number(_ o: AudioObjectID, _ s: AudioObjectPropertySelector,
                               _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> UInt32 {
        var a = address(s, scope), v: UInt32 = 0, n = UInt32(4)
        return AudioObjectGetPropertyData(o, &a, 0, nil, &n, &v) == noErr ? v : 0
    }

    static var current: AudioObjectID { number(system, kAudioHardwarePropertyDefaultOutputDevice) }

    static var devices: [Device] {
        var a = address(kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal), n: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &n) == noErr, n > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(n) / 4)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &n, &ids) == noErr else { return [] }
        return ids.prefix(Int(n) / 4).compactMap { id in
            guard number(id, kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioObjectPropertyScopeOutput) != 0,
                  number(id, kAudioDevicePropertyIsHidden) == 0 else { return nil }
            var a = address(kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal)
            var name: Unmanaged<CFString>?, n = UInt32(MemoryLayout<CFString?>.size)
            guard AudioObjectGetPropertyData(id, &a, 0, nil, &n, &name) == noErr, let name else { return nil }
            return Device(id: id, name: name.takeRetainedValue() as String)
        }
    }

    @discardableResult static func select(_ id: AudioObjectID) -> Bool {
        var a = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal), v = id
        return AudioObjectSetPropertyData(system, &a, 0, nil, 4, &v) == noErr
    }

    static func openSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension")!)
    }
}
