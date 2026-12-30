import CoreAudio
import CRender
import Testing
@testable import MixerCore

private let zoom = "us.zoom.xos", chrome = "com.google.Chrome"
private func act(_ id: String, _ i: Bool, _ o: Bool) -> AppActivity { AppActivity(id: id, input: i, output: o) }

@Test func callStartsAfterDelayAndEndsAfterHold() {
    var d = CallDetector()
    #expect(d.update([act(zoom, true, true)], now: 0) == nil)
    #expect(d.update([act(zoom, true, true)], now: 0.5) == zoom)
    #expect(d.update([], now: 2) == zoom)
    #expect(d.update([], now: 3.1) == nil)
}
@Test func briefMicUseIsNotACall() {
    var d = CallDetector()
    d.update([act(zoom, true, false)], now: 0)
    d.update([act(zoom, false, false)], now: 0.2)
    #expect(d.update([act(zoom, true, false)], now: 0.5) == nil)
}
@Test func mutingYourselfKeepsTheCall() {
    var d = CallDetector()
    d.update([act(zoom, true, true)], now: 0); d.update([act(zoom, true, true)], now: 1)
    #expect(d.update([act(zoom, false, true)], now: 60) == zoom)
}
@Test func browserVideoIsNotACallAndDoesNotExtendOne() {
    var d = CallDetector()
    d.update([act(chrome, false, true)], now: 0)
    #expect(d.update([act(chrome, false, true)], now: 5) == nil)
    d.update([act(chrome, true, true)], now: 6)
    #expect(d.update([act(chrome, true, true)], now: 7) == chrome)
    #expect(d.update([act(chrome, false, true)], now: 10) == nil)
}
@Test func unknownRecorderIsNotACall() {
    var d = CallDetector()
    d.update([act("com.apple.QuickTimePlayerX", true, true)], now: 0)
    #expect(d.update([act("com.apple.QuickTimePlayerX", true, true)], now: 5) == nil)
}
@Test func settingsArePerDeviceAndClamped() {
    var b = SettingsBook()
    b["a", "airpods"].volume = 0.3
    #expect(b["a", "speakers"].volume == 1)
    b["a", "speakers"].volume = 7
    #expect(b["a", "speakers"].volume == 1)
    #expect(b.apps(on: "speakers").isEmpty)
    b["a", "airpods"].volume = .nan
    #expect(b["a", "airpods"].volume == 1)
}
@Test func heardLevelMatchesWhatPlays() {
    #expect(abs(GainPolicy.heard(AppSetting(volume: 0.8), ducked: true, duckLevel: 0.3) - 0.24) < 0.001)
    #expect(abs(GainPolicy.heard(AppSetting(volume: 0.8), ducked: false, duckLevel: 0.3) - 0.8) < 0.001)
    #expect(GainPolicy.heard(AppSetting(volume: 0.8, muted: true), ducked: false, duckLevel: 0.3) == 0)
}
@Test func gainPolicy() {
    #expect(!GainPolicy.needsTap(GainPolicy.gain(AppSetting(), ducked: false, duckLevel: 0.3)))
    #expect(GainPolicy.gain(AppSetting(volume: 0.5), ducked: false, duckLevel: 0.3) == 0.25)
    #expect(GainPolicy.gain(AppSetting(volume: 1, muted: true), ducked: true, duckLevel: 0.3) == 0)
}

/// Runs the renderer over constant 1.0 input and returns the output samples.
private func run(_ s: OpaquePointer, frames: Int, inCh: UInt32 = 2, outCh: UInt32 = 2) -> [Float] {
    var x = [Float](repeating: 1, count: frames * Int(inCh)), y = [Float](repeating: 9, count: frames * Int(outCh))
    x.withUnsafeMutableBytes { xp in y.withUnsafeMutableBytes { yp in
        var i = AudioBufferList(mNumberBuffers: 1, mBuffers: .init(mNumberChannels: inCh, mDataByteSize: UInt32(xp.count), mData: xp.baseAddress))
        var o = AudioBufferList(mNumberBuffers: 1, mBuffers: .init(mNumberChannels: outCh, mDataByteSize: UInt32(yp.count), mData: yp.baseAddress))
        render_process(s, &i, &o)
    } }
    return y
}
@Test func renderGlidesWithoutJumps() {
    let s = render_create(48000, 1)!; defer { render_destroy(s) }
    render_set_gain(s, 0, 10)
    let y = run(s, frames: 4800)
    let steps = zip(stride(from: 2, to: 9600, by: 2).map { y[$0] }, stride(from: 0, to: 9598, by: 2).map { y[$0] }).map { abs($0 - $1) }
    #expect(steps.max()! < 0.02)
    #expect(y.last! < 0.001)
}
@Test func renderNeverBoosts() {
    let s = render_create(48000, 5)!; defer { render_destroy(s) }
    #expect(run(s, frames: 100).max()! <= 1)
    render_set_gain(s, .infinity, 1)
    _ = run(s, frames: 4800)
    #expect(run(s, frames: 100).max()! <= 1.0001)
}
@Test func renderHandlesMonoAndMultichannelOutputs() {
    let s = render_create(48000, 0.5)!; defer { render_destroy(s) }
    #expect(run(s, frames: 64, outCh: 1).allSatisfy { abs($0 - 0.5) < 1e-4 })
    let y = run(s, frames: 4, outCh: 8)
    #expect(y[0] == 0.5 && y[1] == 0.5 && y[2...7].allSatisfy { $0 == 0 })
}

/// Pushes a ramp through the pipe so lost, repeated or reordered frames show up.
@Test func pipeKeepsOrderAndRecoversFromRunningDry() {
    let s = render_create(48000, 1)!, p = pipe_create(s, 128)!
    defer { pipe_destroy(p); render_destroy(s) }
    var ts = AudioTimeStamp(), next: Float = 1, heard: [Float] = []
    func io(_ frames: Int, _ body: (UnsafeMutablePointer<AudioBufferList>, UnsafeMutablePointer<AudioBufferList>) -> Void, _ x: inout [Float]) {
        x.withUnsafeMutableBytes { b in
            var a = AudioBufferList(mNumberBuffers: 1, mBuffers: .init(mNumberChannels: 2, mDataByteSize: UInt32(b.count), mData: b.baseAddress))
            var e = AudioBufferList(mNumberBuffers: 0, mBuffers: .init())
            body(&a, &e)
        }
    }
    func push(_ n: Int) {
        var x = (0..<n * 2).map { Float($0 / 2) + next }; next += Float(n)
        io(n, { a, e in _ = pipe_capture_ioproc(0, &ts, a, &ts, e, &ts, UnsafeMutableRawPointer(p)) }, &x)
    }
    func pull(_ n: Int) {
        var y = [Float](repeating: -1, count: n * 2)
        io(n, { a, e in _ = pipe_play_ioproc(0, &ts, e, &ts, a, &ts, UnsafeMutableRawPointer(p)) }, &y)
        heard += stride(from: 0, to: n * 2, by: 2).map { y[$0] }
    }
    for _ in 0..<400 { push(128); pull(128) }               // wraps the ring
    let clean = heard.filter { $0 != 0 }
    #expect(clean.count > 50_000)
    #expect(zip(clean, clean.dropFirst()).allSatisfy { $1 == $0 + 1 })
    #expect(pipe_underruns(p) == 0)
    pull(128); pull(128); pull(128)                          // capture stalls
    #expect(pipe_underruns(p) == 1)
    heard = []
    for _ in 0..<50 { push(128); pull(128) }
    let after = heard.filter { $0 != 0 }
    #expect(after.count > 5000 && zip(after, after.dropFirst()).allSatisfy { $1 == $0 + 1 })
}

/// A slow output must not cost any sound: play the backlog from its start, then catch up smoothly.
@Test(arguments: [false, true]) func pipePlaysBacklogAndCatchesUp(silenceAfter: Bool) {
    let s = render_create(48000, 1)!, p = pipe_create(s, 128)!
    defer { pipe_destroy(p); render_destroy(s) }
    var ts = AudioTimeStamp(), k = 0, heard: [Float] = []
    let w = 2 * Double.pi * 440 / 48000
    func io(_ x: inout [Float], _ body: (UnsafeMutablePointer<AudioBufferList>) -> Void) {
        x.withUnsafeMutableBytes { b in
            var a = AudioBufferList(mNumberBuffers: 1, mBuffers: .init(mNumberChannels: 2, mDataByteSize: UInt32(b.count), mData: b.baseAddress)); body(&a)
        }
    }
    var none = AudioBufferList(mNumberBuffers: 0, mBuffers: .init())
    func push() {
        var x = (0..<256).map { i in silenceAfter && k + i / 2 > 14400 ? 0 : Float(cos(w * Double(k + i / 2))) }; k += 128
        io(&x) { _ = pipe_capture_ioproc(0, &ts, $0, &ts, &none, &ts, UnsafeMutableRawPointer(p)) }
    }
    func pull() {
        var y = [Float](repeating: 0, count: 256)
        io(&y) { _ = pipe_play_ioproc(0, &ts, &none, &ts, $0, &ts, UnsafeMutableRawPointer(p)) }
        heard += stride(from: 0, to: 256, by: 2).map { y[$0] }
    }
    for _ in 0..<75 { push() }                               // 200 ms before the output wakes up
    for _ in 0..<(silenceAfter ? 400 : 6000) { push(); pull() }
    #expect(pipe_underruns(p) == 0 && pipe_skips(p) == 0)
    #expect(abs(heard[0] - 1) < 0.01)                        // the very first sample is there
    #expect(pipe_fill(p) <= 128 + 128 + 480)
    let jump = zip(heard, heard.dropFirst()).map { abs($1 - $0) }.prefix(silenceAfter ? 14000 : .max).max()!
    #expect(jump < Float(w) * 1.05)                          // no clicks
    if silenceAfter { #expect(pipe_loud_played(p) == pipe_loud_captured(p)) }
}

/// Capture may run while an app is silent. That silence must not delay or drop the first real sound.
@Test func pipeIgnoresSilenceBeforeTheFirstSound() {
    let s = render_create(48000, 1)!, p = pipe_create(s, 128)!
    defer { pipe_destroy(p); render_destroy(s) }
    var ts = AudioTimeStamp(), none = AudioBufferList(mNumberBuffers: 0, mBuffers: .init())
    func push(_ v: Float) {
        var x = [Float](repeating: v, count: 256)
        x.withUnsafeMutableBytes { b in
            var a = AudioBufferList(mNumberBuffers: 1, mBuffers: .init(mNumberChannels: 2, mDataByteSize: UInt32(b.count), mData: b.baseAddress))
            _ = pipe_capture_ioproc(0, &ts, &a, &ts, &none, &ts, UnsafeMutableRawPointer(p))
        }
    }
    for _ in 0..<2000 { push(0) }
    #expect(pipe_fill(p) == 0)
    push(0.5); push(0)
    #expect(pipe_fill(p) == 256)
    #expect(pipe_loud_captured(p) == 128)
}
