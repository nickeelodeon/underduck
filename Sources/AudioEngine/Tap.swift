import CoreAudio
import CRender
import Foundation

/// A process tap. Taps are private, so macOS removes them (and unmutes the app) if we quit or crash.
public final class Tap {
    public let id: AudioObjectID
    public let description: CATapDescription

    public init(_ d: CATapDescription, mute: CATapMuteBehavior) throws {
        d.uuid = UUID(); d.isPrivate = true; d.muteBehavior = mute
        var t = AudioObjectID(0)
        try check(AudioHardwareCreateProcessTap(d, &t), "Creating the tap")
        id = t; description = d
    }
    deinit { AudioHardwareDestroyProcessTap(id) }

    public static func of(_ processes: [AudioObjectID], bundleIDs: [String] = []) -> CATapDescription {
        let d = CATapDescription(stereoMixdownOfProcesses: processes)
        if #available(macOS 26.0, *), !bundleIDs.isEmpty {
            // Follow the app across relaunches, so it is already tapped before its first sound.
            d.bundleIDs = bundleIDs
            d.isProcessRestoreEnabled = true
        }
        return d
    }
    @discardableResult func update(_ change: (CATapDescription) -> Void) -> Bool {
        change(description)
        var a = HAL.address(kAudioTapPropertyDescription), d: CATapDescription = description
        return withUnsafePointer(to: &d) {
            AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<CATapDescription>.size), $0)
        } == noErr
    }
}

protocol Playback: AnyObject {
    var running: Bool { get }
    func start() throws
    func stop()
}

/// A private aggregate device: one real output plus taps as its input.
public final class TapDevice: Playback {
    let id: AudioObjectID
    private var proc: AudioDeviceIOProcID?
    public private(set) var running = false

    public init(output uid: String, taps: [Tap], drift: Bool = true, frames: UInt32? = nil) throws {
        let desc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Underduck",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: uid,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: uid]],
            kAudioAggregateDeviceTapListKey: taps.map {
                [kAudioSubTapUIDKey: $0.description.uuid.uuidString, kAudioSubTapDriftCompensationKey: drift] as [String: Any]
            },
        ]
        var d = AudioObjectID(0)
        try check(AudioHardwareCreateAggregateDevice(desc as CFDictionary, &d), "Creating the audio device")
        id = d
        if let frames {
            var a = HAL.address(kAudioDevicePropertyBufferFrameSize), f = frames
            AudioObjectSetPropertyData(id, &a, 0, nil, 4, &f)
        }
    }
    /// Buffer and latency figures, for diagnosis.
    public var timing: String { HAL.timing(id) }
    public func attach(_ f: @escaping AudioDeviceIOProc, _ state: UnsafeMutableRawPointer?) throws {
        try check(AudioDeviceCreateIOProcID(id, f, state, &proc), "Attaching to the audio device")
    }
    public func start() throws {
        guard !running else { return }
        try check(AudioDeviceStart(id, proc), "Starting audio")
        running = true
    }
    public func stop() {
        if running { AudioDeviceStop(id, proc); running = false }
    }
    deinit {
        stop()
        if let proc { AudioDeviceDestroyIOProcID(id, proc) }
        AudioHardwareDestroyAggregateDevice(id)
    }
}

/// Capture and playback as separate devices. Avoids the large safety margins macOS adds when a tap and an
/// output share one aggregate device.
///
/// Capture is always armed: macOS keeps it asleep until the app's first sound, then delivers from the very first
/// sample. Only playback is started and stopped, so an idle app doesn't hold on to the output.
public final class SplitDevice: Playback {
    private let capture: AudioObjectID, output: AudioObjectID
    private var inProc: AudioDeviceIOProcID?, outProc: AudioDeviceIOProcID?
    public let pipe: OpaquePointer
    public private(set) var running = false

    public init(output uid: String, tap: Tap, render: OpaquePointer, cushion: UInt32, frames: UInt32?) throws {
        guard let o = HAL.devices().first(where: { HAL.uid($0) == uid }) else { throw AudioError(what: "Finding the output", status: kAudioHardwareBadDeviceError) }
        let desc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Underduck", kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: tap.description.uuid.uuidString]],
        ]
        var d = AudioObjectID(0)
        try check(AudioHardwareCreateAggregateDevice(desc as CFDictionary, &d), "Creating the capture device")
        capture = d; output = o
        // No resampling here, so both sides must run at the same rate.
        guard HAL.rate(d) == HAL.rate(o) else {
            AudioHardwareDestroyAggregateDevice(d)
            throw AudioError(what: "Matching sample rates", status: kAudioDeviceUnsupportedFormatError)
        }
        pipe = pipe_create(render, cushion)
        if let frames {
            var a = HAL.address(kAudioDevicePropertyBufferFrameSize), f = frames
            // Buffer size is per process, so other apps are unaffected.
            AudioObjectSetPropertyData(d, &a, 0, nil, 4, &f); AudioObjectSetPropertyData(o, &a, 0, nil, 4, &f)
        }
        try check(AudioDeviceCreateIOProcID(d, pipe_capture_ioproc, UnsafeMutableRawPointer(pipe), &inProc), "Attaching capture")
        try check(AudioDeviceCreateIOProcID(o, pipe_play_ioproc, UnsafeMutableRawPointer(pipe), &outProc), "Attaching playback")
        try check(AudioDeviceStart(d, inProc), "Arming capture")
    }
    public func start() throws {
        guard !running else { return }
        try check(AudioDeviceStart(output, outProc), "Starting playback")
        running = true
    }
    /// Lets go of the output and arms capture for the next sound.
    public func stop() {
        guard running else { return }
        AudioDeviceStop(output, outProc); running = false
        AudioDeviceStop(capture, inProc)
        pipe_reset(pipe)
        AudioDeviceStart(capture, inProc)
    }
    public var timing: String { "capture [\(HAL.timing(capture)) rate \(HAL.rate(capture))] fill \(pipe_fill(pipe)) capture callbacks \(pipe_captured(pipe)) underruns \(pipe_underruns(pipe)) skips \(pipe_skips(pipe))" }
    deinit {
        if running { AudioDeviceStop(output, outProc) }
        AudioDeviceStop(capture, inProc)
        if let inProc { AudioDeviceDestroyIOProcID(capture, inProc) }
        if let outProc { AudioDeviceDestroyIOProcID(output, outProc) }
        AudioHardwareDestroyAggregateDevice(capture)
        pipe_destroy(pipe)
    }
}

/// Takes over one app's sound and plays it back quieter.
public final class AppSession {
    public let tap: Tap
    public private(set) var members: Set<AudioObjectID>
    private let render: OpaquePointer
    private var device: Playback?
    public private(set) var gain: Float
    private var lastCallbacks: UInt64 = 0, lastCaptured: UInt64 = 0
    private var stalledChecks = 0

    /// `live`: the app is audible right now, so hand over without a gap.
    public init(processes: [AudioObjectID], bundleIDs: [String], output: String, gain: Float, live: Bool) throws {
        members = Set(processes)
        self.gain = gain
        let id = HAL.devices().first { HAL.uid($0) == output }
        // Not live: mute outright, so nothing gets out at full volume before we are up and running.
        tap = try Tap(Tap.of(processes, bundleIDs: bundleIDs), mute: live ? .mutedWhenTapped : .muted)
        render = render_create(id.map(HAL.rate) ?? 48000, live ? 1 : gain)
        do { device = try Self.makeDevice(tap, output, render) } catch { render_destroy(render); throw error }
        if live {
            try start()
            render_set_gain(render, gain, 40)
            tap.update { $0.muteBehavior = .muted }
        }
    }
    private static func makeDevice(_ tap: Tap, _ output: String, _ render: OpaquePointer) throws -> Playback {
        // 128 + 128 frames measured about 52 ms on both AirPods and built-in speakers, against 205 ms / 66 ms combined.
        if let d = try? SplitDevice(output: output, tap: tap, render: render, cushion: 128, frames: 128) { return d }
        // Different sample rates (e.g. AirPods in call mode): let macOS convert, at the cost of more delay.
        let d = try TapDevice(output: output, taps: [tap])
        try d.attach(render_ioproc, UnsafeMutableRawPointer(render))
        return d
    }
    deinit { device = nil; render_destroy(render) }

    public var running: Bool { device?.running ?? false }
    /// Frames of actual sound captured and played so far.
    public var loudFrames: (captured: UInt64, played: UInt64) {
        (device as? SplitDevice).map { (pipe_loud_captured($0.pipe), pipe_loud_played($0.pipe)) } ?? (0, 0)
    }
    public var captureCallbacks: UInt64 { (device as? SplitDevice).map { pipe_captured($0.pipe) } ?? 0 }
    public var path: String { (device as? SplitDevice).map { "split, \($0.timing)" } ?? "combined" }
    public func start() throws { try device?.start(); stalledChecks = 0 }
    public func stop() { device?.stop() }
    public func setGain(_ g: Float, ms: Float) {
        guard g != gain else { return }
        gain = g
        render_set_gain(render, g, ms)
    }
    public func setMembers(_ p: Set<AudioObjectID>, bundleIDs: [String]) {
        guard p != members else { return }
        members = p
        tap.update {
            $0.__processes = p.map { NSNumber(value: $0) }
            if #available(macOS 26.0, *) { $0.bundleIDs = bundleIDs }
        }
    }
    /// Move to another output. The app stays muted throughout, so nothing leaks.
    public func move(to output: String) throws {
        let wasRunning = running
        device = nil
        device = try Self.makeDevice(tap, output, render)
        if wasRunning { try start() }
    }
    /// True when audio should be flowing but the device has stopped asking for it. Call about once a second.
    public func isStalled() -> Bool {
        let n = render_callbacks(render), split = device as? SplitDevice, c = split.map { pipe_captured($0.pipe) } ?? 0
        defer { lastCallbacks = n; lastCaptured = c }
        stalledChecks = running && (n == lastCallbacks || (split != nil && c == lastCaptured)) ? stalledChecks + 1 : 0
        return stalledChecks >= 2
    }
}
