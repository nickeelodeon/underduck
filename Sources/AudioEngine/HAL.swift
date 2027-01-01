import AudioToolbox
import CoreAudio
import Foundation
import MixerCore

public struct AudioError: Error, CustomStringConvertible {
    public let what: String, status: OSStatus
    public var description: String {
        let b = withUnsafeBytes(of: status.bigEndian) { Array($0) }
        let code = b.allSatisfy { $0 >= 32 && $0 < 127 } ? "'" + String(decoding: b, as: UTF8.self) + "'" : "\(status)"
        return "\(what) failed (\(code))"
    }
}
func check(_ s: OSStatus, _ what: String) throws { if s != noErr { throw AudioError(what: what, status: s) } }

/// Thin wrappers around Core Audio's property API.
public enum HAL {
    public static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(_ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    static func value<T>(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector, _ initial: T) -> T? {
        var a = address(sel), v = initial, size = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutablePointer(to: &v) { AudioObjectGetPropertyData(id, &a, 0, nil, &size, $0) } == noErr ? v : nil
    }
    static func string(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
        var a = address(sel), v: Unmanaged<CFString>?, size = UInt32(MemoryLayout<CFString?>.size)
        guard withUnsafeMutablePointer(to: &v, { AudioObjectGetPropertyData(id, &a, 0, nil, &size, $0) }) == noErr else { return nil }
        return v?.takeRetainedValue() as String?
    }
    static func ids(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var a = address(sel, scope), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var v = [AudioObjectID](repeating: 0, count: Int(size) / 4)
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr else { return [] }
        return Array(v.prefix(Int(size) / 4))
    }

    public static func timing(_ d: AudioObjectID) -> String {
        func v(_ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> UInt32 {
            var a = address(sel, scope), x: UInt32 = 0, size: UInt32 = 4
            return AudioObjectGetPropertyData(d, &a, 0, nil, &size, &x) == noErr ? x : 0
        }
        let i = kAudioObjectPropertyScopeInput, o = kAudioObjectPropertyScopeOutput
        return "buffer \(v(kAudioDevicePropertyBufferFrameSize, kAudioObjectPropertyScopeGlobal)) safety in/out \(v(kAudioDevicePropertySafetyOffset, i))/\(v(kAudioDevicePropertySafetyOffset, o)) latency in/out \(v(kAudioDevicePropertyLatency, i))/\(v(kAudioDevicePropertyLatency, o))"
    }
    public static func defaultOutput() -> AudioObjectID { value(system, kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0)) ?? 0 }
    public static func devices() -> [AudioObjectID] { ids(system, kAudioHardwarePropertyDevices) }
    public static func uid(_ d: AudioObjectID) -> String? { string(d, kAudioDevicePropertyDeviceUID) }
    public static func name(_ d: AudioObjectID) -> String { string(d, kAudioObjectPropertyName) ?? "Unknown" }
    public static func rate(_ d: AudioObjectID) -> Double { value(d, kAudioDevicePropertyNominalSampleRate, 0.0) ?? 0 }
    public static func transport(_ d: AudioObjectID) -> UInt32 { value(d, kAudioDevicePropertyTransportType, UInt32(0)) ?? 0 }
    /// Outputs a person can choose, leaving out our own private devices.
    public static func outputs() -> [AudioObjectID] {
        devices().filter { d in
            var a = address(kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioObjectPropertyScopeOutput), v: UInt32 = 0, size: UInt32 = 4
            return AudioObjectGetPropertyData(d, &a, 0, nil, &size, &v) == noErr && v == 1 && name(d) != "Underduck"
        }
    }
    static func route(_ d: AudioObjectID, uid: String) -> HeadphoneGuard.Route {
        var a = address(kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput)
        var source: UInt32 = 0, size: UInt32 = 4
        _ = AudioObjectGetPropertyData(d, &a, 0, nil, &size, &source)
        // The analog jack can share a device UID with internal speakers.
        if source == 0x6864706e { return .headphones(uid) } // hdpn
        let terminals = ids(d, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput)
            .compactMap { value($0, kAudioStreamPropertyTerminalType, UInt32(0)) }
        if terminals.contains(kAudioStreamTerminalTypeHeadphones) { return .headphones(uid) }
        let headphones = name(d).localizedCaseInsensitiveContains("headphone") ||
            name(d).localizedCaseInsensitiveContains("AirPods") ||
            uid.localizedCaseInsensitiveContains("headphone")
        switch transport(d) {
        case kAudioDeviceTransportTypeBuiltIn:
            return headphones && source != 0x6973706b ? .headphones(uid) : .speakers
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            return terminals.contains(kAudioStreamTerminalTypeSpeaker) && !headphones ? .other : .headphones(uid)
        default: return headphones ? .headphones(uid) : .other
        }
    }
    public static func isMuted(_ d: AudioObjectID) -> Bool {
        var a = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput), v: UInt32 = 0, size: UInt32 = 4
        return AudioObjectGetPropertyData(d, &a, 0, nil, &size, &v) == noErr && v == 1
    }
    /// The volume the Mac's own volume keys change. Nil when the output has none, like many displays.
    public static func volume(_ d: AudioObjectID) -> Double? {
        var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput), v: Float32 = 0, size: UInt32 = 4
        return AudioObjectGetPropertyData(d, &a, 0, nil, &size, &v) == noErr ? Double(v) : nil
    }
    static func setVolume(_ d: AudioObjectID, _ volume: Double) -> Bool {
        var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput), v = Float32(volume), can: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(d, &a, &can) == noErr, can.boolValue else { return false }
        return AudioObjectSetPropertyData(d, &a, 0, nil, 4, &v) == noErr
    }
    static func unmute(_ d: AudioObjectID) {
        var a = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput), v: UInt32 = 0
        AudioObjectSetPropertyData(d, &a, 0, nil, 4, &v)
    }
    @discardableResult public static func setDefaultOutput(_ d: AudioObjectID) -> Bool {
        var a = address(kAudioHardwarePropertyDefaultOutputDevice), v = d
        return AudioObjectSetPropertyData(system, &a, 0, nil, 4, &v) == noErr
    }
    public static func processes() -> [AudioObjectID] { ids(system, kAudioHardwarePropertyProcessObjectList) }
    public static func pid(_ p: AudioObjectID) -> pid_t { value(p, kAudioProcessPropertyPID, pid_t(-1)) ?? -1 }
    public static func bundleID(_ p: AudioObjectID) -> String { string(p, kAudioProcessPropertyBundleID) ?? "" }
    public static func isInput(_ p: AudioObjectID) -> Bool { value(p, kAudioProcessPropertyIsRunningInput, UInt32(0)) == 1 }
    public static func isOutput(_ p: AudioObjectID) -> Bool { value(p, kAudioProcessPropertyIsRunningOutput, UInt32(0)) == 1 }
    public static func process(pid: pid_t) -> AudioObjectID? {
        processes().first { self.pid($0) == pid }
    }
}

/// Calls back on `queue` when a property changes, until released.
final class Listener {
    private let id: AudioObjectID, queue: DispatchQueue, block: AudioObjectPropertyListenerBlock
    private var addr: AudioObjectPropertyAddress
    init(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector, _ queue: DispatchQueue, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ f: @escaping () -> Void) {
        self.id = id; self.queue = queue; addr = HAL.address(sel, scope); block = { _, _ in f() }
        AudioObjectAddPropertyListenerBlock(id, &addr, queue, block)
    }
    deinit { AudioObjectRemovePropertyListenerBlock(id, &addr, queue, block) }
}
