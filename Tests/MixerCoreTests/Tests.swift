import CoreAudio
import CRender
import Foundation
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
@Test func twoCallAppsInAnyOrderStillStartACall() {
    var d = CallDetector()
    let a = act(zoom, true, true), b = act("com.hnc.Discord", true, true)
    d.update([a, b], now: 0)
    d.update([b, a], now: 0.3)
    #expect(d.update([a, b], now: 0.5) == zoom)
}
@Test func reconnectingKeepsTheCall() {
    var d = CallDetector()
    d.update([act(zoom, true, true)], now: 0); d.update([act(zoom, true, true)], now: 1)
    #expect(d.update([], now: 3) == zoom)
    #expect(d.update([act(zoom, true, true)], now: 3.2) == zoom)
    #expect(d.update([], now: 5.5) == zoom)                  // the hold counts from when it was last seen
    #expect(d.update([], now: 5.8) == nil)
}
@Test func switchingCallAppsMovesTheCall() {
    var d = CallDetector()
    d.update([act(zoom, true, true)], now: 0); d.update([act(zoom, true, true)], now: 1)
    let other = act("com.apple.FaceTime", true, true)
    #expect(d.update([other], now: 2) == zoom)
    #expect(d.update([other], now: 2.5) == "com.apple.FaceTime")
    #expect(d.update([other], now: 4.1) == "com.apple.FaceTime")
}
@Test func browserNeedsBothMicAndSound() {
    var d = CallDetector()
    d.update([act(chrome, true, false)], now: 0)
    #expect(d.update([act(chrome, true, false)], now: 5) == nil)   // dictating into a page
}
@Test func retriesWaitLongerEachTime() {
    var r = RetryPlan()
    #expect(r.canTry("a", now: 0))
    r.failed("a", now: 0)
    #expect(!r.canTry("a", now: 1.9) && r.canTry("a", now: 2) && r.canTry("b", now: 0))
    r.failed("a", now: 2)
    #expect(!r.canTry("a", now: 5.9) && r.canTry("a", now: 6))
    var t = 6.0
    for _ in 0..<20 { r.failed("a", now: t); t += RetryPlan.longestWait }
    #expect(r.canTry("a", now: t))                           // never gives up
    r.forget("a")
    #expect(r.canTry("a", now: t))
}
@Test func aLongHealthyStretchResetsTheWait() {
    var r = RetryPlan()
    for i in 0..<5 { r.failed("a", now: Double(i)) }
    r.failed("a", now: 1000)
    #expect(r.canTry("a", now: 1002))
}
@Test func settingsSurviveSaving() throws {
    var b = SettingsBook()
    b["a", "airpods"] = AppSetting(volume: 0.3, muted: true)
    let back = try JSONDecoder().decode(SettingsBook.self, from: JSONEncoder().encode(b))
    #expect(back == b && back["a", "airpods"].muted && back.apps(on: "airpods") == ["a"])
}
@Test func resettingAnAppForgetsIt() {
    var b = SettingsBook()
    b["a", "x"].muted = true
    #expect(b.apps(on: "x") == ["a"])
    b["a", "x"] = AppSetting()
    #expect(b.apps(on: "x").isEmpty)
}
@Test func loweringIsNeverLouderThanNormal() {
    for v in stride(from: 0.0, through: 1, by: 0.1) {
        for d in [-1, 0, 0.3, 1, 5] {
            let s = AppSetting(volume: v)
            #expect(GainPolicy.gain(s, ducked: true, duckLevel: d) <= GainPolicy.gain(s, ducked: false, duckLevel: d))
        }
    }
}
@Test func neverProcessesItsOwnSound() {
    let f = SelfFilter(own: "app.underduck.Underduck")
    #expect(f.isSelf("app.underduck.Underduck"))
    #expect(f.others(["app.underduck.Underduck", "app.underduck.Underduck.tone", chrome]) == ["app.underduck.Underduck.tone", chrome])
    #expect(!SelfFilter(own: nil).isSelf(""))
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
@Test func callsLeaveExemptAppsAlone() {
    let p = DuckPolicy(exempt: ["music"])
    #expect(!p.lowers("music", caller: zoom, restored: false))
    #expect(p.lowers(chrome, caller: zoom, restored: false))
    #expect(!p.lowers(zoom, caller: zoom, restored: false))
    #expect(!p.lowers(chrome, caller: zoom, restored: true) && !p.lowers(chrome, caller: nil, restored: false))
    #expect(!DuckPolicy(enabled: false).lowers(chrome, caller: zoom, restored: false))
}
@Test func scrollingUpOrRightIsLouderEitherWayRound() {
    #expect(VolumeScroll.change(x: 0, y: 1, precise: false, natural: false) == 0.05)
    #expect(VolumeScroll.change(x: 0, y: -1, precise: false, natural: true) == 0.05)
    #expect(VolumeScroll.change(x: 10, y: 1, precise: true, natural: true) == 0.025)
    #expect(VolumeScroll.change(x: -10, y: 1, precise: true, natural: false) == 0.025)
    #expect(VolumeScroll.change(x: 0, y: 9999, precise: true, natural: false) == 0.1)
    #expect(VolumeScroll.change(x: 0, y: 0, precise: true, natural: true) == 0 && VolumeScroll.change(x: 0, y: .nan, precise: true, natural: true) == 0)
}
@Test func slowScrollingAddsUpEvenWhenLevelsArriveLate() {
    var s = VolumeScroll(), level = 1.0
    for i in 0..<40 { level = s.apply(-0.0025, to: 1, now: Double(i) * 0.01) }   // the engine still says 100%
    #expect(abs(level - 0.9) < 0.0001)
    #expect(s.apply(0.05, to: 0.5, now: 5) == 0.55)          // a new scroll starts from the current level
    #expect(s.apply(3, to: 0.5, now: 5.1) == 1 && s.apply(-3, to: 0.5, now: 5.2) == 0)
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
    let end = heard.lastIndex { abs($0) > 0.2 }!                 // the test's own sound stops dead here
    let jump = zip(heard, heard.dropFirst()).map { abs($1 - $0) }.prefix(silenceAfter ? end - 2 : .max).max()!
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

/// How long it takes to get back in sync after the output woke up 300 ms late, with steady sound.
@Test(arguments: ["tone", "chord", "noise"]) func pipeCatchesUpQuickly(kind: String) {
    let s = render_create(48000, 1)!, p = pipe_create(s, 128)!
    defer { pipe_destroy(p); render_destroy(s) }
    var ts = AudioTimeStamp(), none = AudioBufferList(mNumberBuffers: 0, mBuffers: .init()), k = 0, heard: [Float] = []
    var random = SystemRandomNumberGenerator()
    func sample(_ i: Int) -> Float {
        let t = Double(i) / 48000 * 2 * .pi
        switch kind {
        case "tone": return Float(0.5 * sin(440 * t))
        case "chord": return Float(0.15 * (sin(220 * t) + sin(277.18 * t) + sin(329.63 * t) + sin(440 * t)))
        default: return Float.random(in: -0.3...0.3, using: &random)
        }
    }
    func io(_ x: inout [Float], _ body: (UnsafeMutablePointer<AudioBufferList>) -> Void) {
        x.withUnsafeMutableBytes { b in
            var a = AudioBufferList(mNumberBuffers: 1, mBuffers: .init(mNumberChannels: 2, mDataByteSize: UInt32(b.count), mData: b.baseAddress)); body(&a)
        }
    }
    func push() {
        var x = (0..<256).map { sample(k + $0 / 2) }; k += 128
        io(&x) { _ = pipe_capture_ioproc(0, &ts, $0, &ts, &none, &ts, UnsafeMutableRawPointer(p)) }
    }
    for _ in 0..<113 { push() }
    var synced: Double?, slowest = 0.0
    for i in 0..<12000 {
        push()
        var y = [Float](repeating: 0, count: 256)
        let t0 = DispatchTime.now().uptimeNanoseconds
        io(&y) { _ = pipe_play_ioproc(0, &ts, &none, &ts, $0, &ts, UnsafeMutableRawPointer(p)) }
        slowest = max(slowest, Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6)
        heard += stride(from: 0, to: 256, by: 2).map { y[$0] }
        if synced == nil, pipe_fill(p) <= 128 + 128 + 480 { synced = Double(i) * 128 / 48000 }
    }
    let jump = zip(heard, heard.dropFirst()).map { abs($1 - $0) }.max()!
    print("CATCHUP \(kind): \(synced ?? -1) s, biggest step \(jump), slowest callback \(slowest) ms")
    #expect(pipe_underruns(p) == 0 && pipe_skips(p) == 0)
    #expect(synced ?? 99 < 2.5)
    if kind != "noise" {                                     // no clicks: never steeper than the sound itself
        let own = (1..<48000).map { abs(sample($0) - sample($0 - 1)) }.max()!
        #expect(jump < own * 1.1)
    }
}

@Test func renderedPeakFollowsGainAndResets() {
    let s = render_create(48000, 0.25)!
    defer { render_destroy(s) }
    _ = run(s, frames: 128)
    #expect(render_peak_and_reset(s) == 0.25)
    #expect(render_peak_and_reset(s) == 0)
    render_set_gain(s, 0, 10)
    _ = run(s, frames: 4800)
    _ = render_peak_and_reset(s)
    _ = run(s, frames: 128)
    #expect(render_peak_and_reset(s) < 0.001)
}

@Test func meterReadsBothChannelsWithoutChangingPlayback() {
    let s = render_create(48000, 1)!
    defer { render_destroy(s) }
    func capture(_ samples: [Float]) {
        var data = samples
        var ts = AudioTimeStamp(), none = AudioBufferList(mNumberBuffers: 0, mBuffers: .init())
        data.withUnsafeMutableBytes { bytes in
            var input = AudioBufferList(mNumberBuffers: 1, mBuffers: .init(mNumberChannels: 2,
                mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress))
            _ = meter_ioproc(0, &ts, &input, &ts, &none, &ts, UnsafeMutableRawPointer(s))
        }
        #expect(data == samples)
    }
    capture([0.1, -0.8, 0.2, 0.3])
    capture([0.4, 0.2])
    #expect(render_peak_and_reset(s) == 0.8)
    capture([0, 0])
    #expect(render_peak_and_reset(s) == 0)
}

@Test func meterScaleRisesImmediatelyAndFadesToSilence() {
    #expect(abs(MeterScale.level(0.1, previous: 0) - 2.0 / 3) < 0.0001)
    #expect(MeterScale.level(2, previous: 0) == 1)
    #expect(MeterScale.level(0, previous: 1) == 0.95)
    #expect(MeterScale.level(0.0001, previous: 0.02) == 0)
    #expect(MeterScale.level(.nan, previous: 0) == 0)
}

@Test func sliderColoursStayReadable() {
    let backs = [Paint(0.22, 0.22, 0.22), Paint(0.87, 0.87, 0.87)]
    for back in backs {
        for ratio in [3, 4.5] {
            for r in stride(from: 0.0, through: 1, by: 0.25) { for g in stride(from: 0.0, through: 1, by: 0.25) { for b in stride(from: 0.0, through: 1, by: 0.25) {
                #expect(Paint(r, g, b).readable(on: back, atLeast: ratio).contrast(back) >= ratio)
            } } }
        }
    }
    let fine = Paint(0.4, 0.8, 1)
    #expect(fine.readable(on: backs[0], atLeast: 3) == fine)   // left alone when it already works
    #expect(abs(Paint(1, 1, 1).contrast(Paint(0, 0, 0)) - 21) < 0.001)
}

@Test func iconColourIsTheOneItIsKnownBy() {
    func icon(_ parts: [([UInt8], Int)]) -> [UInt8] { parts.flatMap { p in (0..<p.1).flatMap { _ in p.0 } } }
    let green: [UInt8] = [30, 215, 96, 255], black: [UInt8] = [0, 0, 0, 255], white: [UInt8] = [255, 255, 255, 255], clear: [UInt8] = [0, 0, 0, 0]
    let p = Paint.main(ofIcon: icon([(black, 60), (green, 30), (clear, 50)]))!
    #expect(abs(p.red - 30 / 255.0) < 0.01 && abs(p.green - 215 / 255.0) < 0.01)
    #expect(Paint.main(ofIcon: icon([(black, 60), (white, 30)])) == nil)
    #expect(Paint.main(ofIcon: icon([(white, 99), (green, 1)])) == nil)   // a speck doesn't count
    #expect(Paint.main(ofIcon: icon([(clear, 40)])) == nil)
    #expect(Paint.main(ofIcon: []) == nil)
    let red = Paint.main(ofIcon: icon([([250, 20, 30, 255], 20), ([250, 30, 20, 255], 20), (green, 25)]))!
    #expect(red.red > 0.9)   // both sides of pure red count as one colour
}

@Test func pointerSetsTheLevelUnderIt() {
    let whole = SliderSpan(row: 252, edge: 6)
    #expect(whole.level(at: 126, from: 126) == 0.5)
    #expect(whole.level(at: 6, from: 6) == 0 && whole.level(at: 246, from: 246) == 1)
    #expect(whole.level(at: -40, from: 100) == 0 && whole.level(at: 900, from: 100) == 1)
    let part = SliderSpan(row: 252, right: 48, width: 92, edge: 6)   // from 112 to 204
    #expect(part.level(at: 158, from: 158) == 0.5)
    #expect(part.level(at: 20, from: 20) == nil)      // on the name
    #expect(part.level(at: 158, from: 20) == nil)     // started on the name
    #expect(part.level(at: 20, from: 158) == 0)       // started on the slider
    #expect(part.level(at: 230, from: 230) == 1)      // on the number
    #expect(SliderSpan(row: 0).level(at: 5, from: 5) == 1)
}

@Test func soloIsTemporaryAndProtectsCalls() {
    var controls = MixerControls()
    controls.solo = chrome
    controls.reconcile(caller: nil) { $0 == chrome }
    #expect(!controls.silences(chrome))
    #expect(controls.silences(zoom))
    controls.reconcile(caller: zoom) { _ in true }
    #expect(controls.solo == nil)
    #expect(!controls.silences(zoom))
    controls.solo = chrome
    controls.reconcile(caller: nil) { _ in false }
    #expect(controls.solo == nil)
}

@Test func pinsFollowTheCallerAndSurviveSolo() {
    var controls = MixerControls(pins: [chrome])
    controls.solo = chrome
    controls.reconcile(caller: zoom) { _ in true }
    #expect(controls.rank(zoom, caller: zoom) < controls.rank(chrome, caller: zoom))
    #expect(controls.rank(chrome, caller: nil) < controls.rank(zoom, caller: nil))
    controls.pins.remove(chrome)
    #expect(controls.rank(chrome, caller: nil) == controls.rank(zoom, caller: nil))
}

@Test func aSilentMicDoesNotHoldOffANewCall() {
    var d = CallDetector()
    let first = act(zoom, true, true), muted = act(zoom, false, true), next = act(chrome, true, true)
    d.update([first], now: 0)
    #expect(d.update([first], now: 1) == zoom)
    #expect(d.update([muted, next], now: 2) == zoom)
    #expect(d.update([muted], now: 2.2) == zoom)
    #expect(d.update([muted, next], now: 3) == zoom)
    #expect(d.update([next, muted], now: 3.5) == chrome)
}

@Test func exactVolumeRequiresAnIntegerPercent() {
    for invalid in ["", "-1", "101", "1.5", "4e1", "8%", " 6", "+5"] {
        #expect(VolumeEntry.parse(invalid) == nil)
    }
    for n in 0...100 { #expect(VolumeEntry.parse(String(n)) == Double(n) / 100) }
}

@Test func shiftDragIsRelativeAndClamped() {
    #expect(VolumeEntry.fine(from: 0.657, translation: 0) == 0.657)
    #expect(VolumeEntry.fine(from: 0.6, translation: 6) == 0.61)
    #expect(VolumeEntry.fine(from: 0.6, translation: -12) == 0.58)
    #expect(VolumeEntry.fine(from: 0.01, translation: -100) == 0)
    #expect(VolumeEntry.fine(from: 0.99, translation: 100) == 1)
}

@Test func resetIsScopedToConfirmedOutputAndIncludesClosedApps() {
    var book = SettingsBook()
    book["hidden", "a"] = AppSetting(volume: 0.5, muted: true)
    book["closed", "a"] = AppSetting(volume: 0.25)
    book["closed", "b"] = AppSetting(volume: 0.75, muted: true)
    let before = book
    book.reset(confirmed: "a", current: "b")
    #expect(book == before)
    book.reset(confirmed: "a", current: "a")
    #expect(book.apps(on: "a").isEmpty)
    #expect(book["hidden", "a"] == AppSetting())
    #expect(book["closed", "b"] == before["closed", "b"])
}

@Test func hidingAndProtectionSurviveRelaunchWithoutHidingTheCaller() throws {
    var prefs = AppPreferences()
    #expect(prefs.protected.isEmpty)
    prefs.hidden.insert(zoom)
    prefs.protected.insert(chrome)
    let saved = try JSONDecoder().decode(AppPreferences.self, from: JSONEncoder().encode(prefs))
    #expect(saved == prefs)
    #expect(!saved.visible(zoom, caller: nil))
    #expect(saved.visible(zoom, caller: zoom))
    prefs.hidden.remove(zoom)
    #expect(prefs.visible(zoom, caller: nil))
}

@Test func headphoneFallbackExemptsCallerAndRestores() {
    var guardState = HeadphoneGuard()
    guardState.update(.speakers, now: 0, deliberate: false) { _ in false }
    #expect(!guardState.active)
    guardState.update(.headphones("jack"), now: 1, deliberate: false) { _ in true }
    guardState.update(.speakers, now: 2, deliberate: false) { _ in false }
    #expect(guardState.mutes(chrome, selected: [chrome], caller: zoom))
    #expect(!guardState.mutes(zoom, selected: [zoom], caller: zoom))
    #expect(!guardState.mutes(chrome, selected: [], caller: nil))
    guardState.restore()
    guardState.update(.speakers, now: 3, deliberate: false) { _ in false }
    #expect(!guardState.active)
}

@Test func bluetoothRemovalMayFollowTheOutputChange() {
    var g = HeadphoneGuard()
    let pods = HeadphoneGuard.Route.headphones("pods")
    g.update(pods, now: 0, deliberate: false) { _ in true }
    g.update(.speakers, now: 1, deliberate: false) { _ in true }
    #expect(!g.active)
    g.update(.speakers, now: 1.5, deliberate: false) { _ in false }
    #expect(g.active)
    g.update(pods, now: 2, deliberate: false) { _ in true }
    #expect(!g.active)
    g.update(.speakers, now: 3, deliberate: true) { _ in false }
    #expect(!g.active)
    g.update(pods, now: 4, deliberate: false) { _ in true }
    g.update(.speakers, now: 5, deliberate: false) { _ in true }
    g.update(.speakers, now: 9, deliberate: false) { _ in false }
    #expect(!g.active)
}
