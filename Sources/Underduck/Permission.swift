import AudioEngine
import CoreAudio
import CRender
import Foundation

/// If audio capture is denied, macOS reports success but delivers silence. So test it for real:
/// play a short tone from our own process, muted by its own tap, and see whether the tap hears it.
enum Permission {
    enum Access: Equatable { case ok, denied, noOutput, broken }

    static func works() -> Bool { check() == .ok }
    static func check() -> Access {
        let dev = HAL.defaultOutput()
        guard let uid = HAL.uid(dev) else { return .noOutput }
        let tone = UnsafeMutablePointer<Tone>.allocate(capacity: 1)
        tone.initialize(to: Tone(rate: max(HAL.rate(dev), 8000), freq: 440, amp: 0, phase: 0, n: 0, bursts: false))
        var proc: AudioDeviceIOProcID?
        guard AudioDeviceCreateIOProcID(dev, tone_ioproc, tone, &proc) == noErr else { tone.deallocate(); return .broken }
        defer { AudioDeviceStop(dev, proc); AudioDeviceDestroyIOProcID(dev, proc!); tone.deallocate() }
        guard AudioDeviceStart(dev, proc) == noErr else { return .broken }
        // Silent until the muted tap exists, so nothing is ever audible.
        guard let me = waitFor(2, { HAL.process(pid: getpid()) }),
              let tap = try? Tap(Tap.of([me]), mute: .muted), let d = try? TapDevice(output: uid, taps: [tap]) else { return .broken }
        let r = recorder_create(1, 480_000)!
        defer { d.stop(); recorder_destroy(r) }
        guard (try? d.attach(recorder_ioproc, UnsafeMutableRawPointer(r))) != nil, (try? d.start()) != nil else { return .broken }
        tone.pointee.amp = 0.01
        let heard = waitFor(2.5) { () -> Bool? in
            let n = Int(recorder_frames(r)) * 2, p = recorder_data(r)!
            return (0..<n).contains { abs(p[$0]) > 0.001 } ? true : nil
        }
        return heard == true ? .ok : .denied
    }
    static func waitFor<T>(_ seconds: Double, _ f: () -> T?) -> T? {
        let end = Date().addingTimeInterval(seconds)
        repeat { if let v = f() { return v }; usleep(20_000) } while Date() < end
        return nil
    }
}
