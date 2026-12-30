// Test signal source: ToneSource <deviceUID> <seconds> <tone|bursts|blips> [amplitude]
// "blips" plays three short sounds, 7 seconds apart, stopping the device in between. Prints the frames it played.
import CoreAudio
import CRender
import Foundation

let a = CommandLine.arguments
guard a.count >= 4, let seconds = Double(a[2]) else { exit(64) }
var uid = a[1] as CFString
var device = AudioObjectID(0)
var size = UInt32(MemoryLayout<AudioObjectID>.size)
var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
                                      mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
_ = withUnsafePointer(to: &uid) {
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 8, $0, &size, &device)
}
var rate = 0.0
size = 8
addr.mSelector = kAudioDevicePropertyNominalSampleRate
guard device != 0, AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &rate) == noErr else { exit(1) }
let tone = UnsafeMutablePointer<Tone>.allocate(capacity: 1)
tone.initialize(to: Tone(rate: rate, freq: 440, amp: a.count > 4 ? Double(a[4])! : 0.05, phase: 0, n: 0, bursts: a[3] == "bursts"))
var proc: AudioDeviceIOProcID?
guard AudioDeviceCreateIOProcID(device, tone_ioproc, tone, &proc) == noErr, AudioDeviceStart(device, proc) == noErr else { exit(2) }
Thread.sleep(forTimeInterval: seconds)
AudioDeviceStop(device, proc)
if a[3] == "blips" {
    for _ in 0..<2 {
        Thread.sleep(forTimeInterval: 7)
        AudioDeviceStart(device, proc)
        Thread.sleep(forTimeInterval: seconds)
        AudioDeviceStop(device, proc)
    }
}
print(tone.pointee.n)
