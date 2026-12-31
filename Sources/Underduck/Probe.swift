import AudioEngine
import CoreAudio
import CRender
import Foundation
import MixerCore

/// Measures the engine against the bugs people report in similar apps. Our own output is captured and muted; the test tone itself may be briefly audible, quietly.
enum Probe {
    static let toneID = "app.underduck.Underduck.tone"
    /// The mixer files helpers under the outermost app, which for our tone source is this app.
    static let toneApp = "app.underduck.Underduck"
    static var lines: [String] = []
    static func log(_ s: String) { lines.append(s) }
    static func db(_ x: Float) -> Float { 20 * log10(max(x, 1e-9)) }

    static func run(report: String) {
        defer { try? lines.joined(separator: "\n").appending("\nEND\n").write(toFile: report, atomically: true, encoding: .utf8) }
        guard Permission.waitFor(50, { Permission.works() ? true : nil }) == true else { log("PERMISSION denied or not answered"); return }
        log("PERMISSION ok; already playing: \(Mixer.playingNow())")
        let def = HAL.defaultOutput()
        var devs = [def]
        if let b = HAL.devices().first(where: { HAL.transport($0) == kAudioDeviceTransportTypeBuiltIn && HAL.uid($0)?.contains("Speaker") == true }), b != def { devs.append(b) }
        let only = CommandLine.arguments.last
        if CommandLine.arguments.contains("soak") { soak(minutes: Double(only ?? "") ?? 120, report: report) } else if only == "recover" { recover(def) } else if only == "start" { startup(def) } else if only == "short" { short(def) } else if only == "restore" { restore(def) } else if only == "call" { calls(def) } else if only == "switch" { switching(def) } else if only == "latency" { for d in devs { latency(d) } } else {
            if only != "lifecycle" { for d in devs { device(d) } }
            lifecycle(def)
            short(def)
        }
    }

    static func tone(_ uid: String, _ secs: Double, _ kind: String, _ pipe: Any? = nil) -> Process {
        let p = Process()
        p.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ToneSource.app/Contents/MacOS/ToneSource")
        p.arguments = [uid, "\(secs)", kind, "0.05"]
        p.standardOutput = pipe
        try? p.run()
        return p
    }
    /// Records [source app, our output] side by side, sample-aligned. Our output is muted while recording.
    final class Monitor {
        let taps: [Tap], dev: TapDevice, rec: OpaquePointer, max: UInt32
        init(source: CATapDescription, me: AudioObjectID, uid: String, seconds: Double, rate: Double) throws {
            max = UInt32(seconds * rate)
            taps = [try Tap(source, mute: .unmuted), try Tap(Tap.of([me]), mute: .muted)]
            dev = try TapDevice(output: uid, taps: taps)
            rec = recorder_create(2, max)
            try dev.attach(recorder_ioproc, UnsafeMutableRawPointer(rec))
        }
        /// Channel 0 = source, 1 = ours.
        func channel(_ c: Int) -> [Float] {
            let n = Int(recorder_frames(rec)), p = recorder_data(rec)!
            return (0..<n).map { p[$0 * 4 + c * 2] }
        }
        /// Waits until this much has been recorded, so events line up with the recording.
        func wait(until t: Double, rate: Double) {
            _ = Permission.waitFor(t + 3) { Double(recorder_frames(rec)) >= t * rate ? true : nil }
        }
        deinit { dev.stop(); recorder_destroy(rec) }
    }
    static func rms(_ x: ArraySlice<Float>) -> Float { x.isEmpty ? 0 : (x.reduce(0) { $0 + $1 * $1 } / Float(x.count)).squareRoot() }
    static func peak(_ x: ArraySlice<Float>) -> Float { x.reduce(0) { max($0, abs($1)) } }
    /// Samples where a pure tone breaks its own recurrence: clicks, gaps and repeats.
    static func glitches(_ x: ArraySlice<Float>, rate: Double) -> Int {
        let a = Array(x), k = Float(2 * cos(2 * Double.pi * 440 / rate)), amp = peak(x)
        guard a.count > 100, amp > 1e-5 else { return -1 }
        var n = 0, i = 2
        while i < a.count { if abs(a[i] - k * a[i - 1] + a[i - 2]) > amp * 0.02 { n += 1; i += 480 } else { i += 1 } }
        return n
    }
    static func onsets(_ x: [Float]) -> [Int] {
        let th = peak(x[...]) * 0.3; var r: [Int] = [], last = -100_000
        guard th > 1e-5 else { return [] }
        for i in x.indices where abs(x[i]) > th { if i - last > 5000 { r.append(i) }; last = i }
        return r
    }

    static func device(_ d: AudioObjectID) {
        guard let uid = HAL.uid(d) else { return }
        let rate = HAL.rate(d)
        log("\nDEVICE \(HAL.transport(d) == kAudioDeviceTransportTypeBuiltIn ? "built-in" : "default") rate \(rate)")
        for kind in ["tone", "bursts"] {
            let secs = kind == "tone" ? 9.0 : 5.0
            let p = tone(uid, secs + 3, kind)
            defer { p.terminate(); p.waitUntilExit() }
            guard let src = Permission.waitFor(3, { HAL.process(pid: p.processIdentifier) }), let me = HAL.process(pid: getpid()) else { log("no process object"); return }
            do {
                // Monitor first, so our output is never audible.
                let m = try Monitor(source: Tap.of([src]), me: me, uid: uid, seconds: secs, rate: rate)
                try m.dev.start()
                let s = try AppSession(processes: [src], bundleIDs: [], output: uid, gain: 0.25, live: true)
                _ = Permission.waitFor(secs + 2) { recorder_frames(m.rec) >= m.max ? true : nil }
                let a = m.channel(0), b = m.channel(1), skip = Int(rate * 2)
                guard a.count > skip * 2 else { log("\(kind): only \(a.count) frames"); continue }
                if kind == "tone" {
                    log(String(format: "gain wanted -12.04 dB, got %.2f dB", db(rms(b[skip...])) - db(rms(a[skip...]))))
                    log("glitches in \(Int(secs) - 2)s: source \(glitches(a[skip...], rate: rate)), ours \(glitches(b[skip...], rate: rate))")
                } else {
                    let oa = onsets(Array(a[skip...])), ob = onsets(Array(b[skip...]))
                    let ds = oa.compactMap { o in ob.first { $0 >= o - 50 }.map { Double($0 - o) / rate * 1000 } }.filter { $0 < 450 }.sorted()
                    log("added delay ms: " + ds.map { String(format: "%.1f", $0) }.joined(separator: " "))
                }
                withExtendedLifetime(s) {}
            } catch { log("\(kind): \(error)") }
        }
    }

    /// How much delay each way of building the device adds.
    static func latency(_ d: AudioObjectID) {
        guard let uid = HAL.uid(d), let me = HAL.process(pid: getpid()) else { return }
        let rate = HAL.rate(d), builtIn = HAL.transport(d) == kAudioDeviceTransportTypeBuiltIn
        log("\n\(builtIn ? "built-in" : "default"): device itself: \(HAL.timing(d))")
        for (cushion, frames) in [(512, 512), (256, 256), (128, 128), (64, 128)] as [(UInt32, UInt32)] {
            var result = "split cushion \(cushion) frames \(frames):"
            for kind in ["bursts", "tone"] {
                let p = tone(uid, 7, kind)
                defer { p.terminate(); p.waitUntilExit() }
                guard let src = Permission.waitFor(3, { HAL.process(pid: p.processIdentifier) }) else { return }
                do {
                    let m = try Monitor(source: Tap.of([src]), me: me, uid: uid, seconds: kind == "tone" ? 5 : 3, rate: rate)
                    try m.dev.start()
                    let tap = try Tap(Tap.of([src]), mute: .muted), r = render_create(rate, 0.25)!
                    defer { render_destroy(r) }
                    let dev = try SplitDevice(output: uid, tap: tap, render: r, cushion: cushion, frames: frames)
                    try dev.start()
                    _ = Permission.waitFor(6.5) { recorder_frames(m.rec) >= m.max ? true : nil }
                    let skip = Int(rate), a = Array(m.channel(0).dropFirst(skip)), b = Array(m.channel(1).dropFirst(skip))
                    if kind == "bursts" {
                        let oa = onsets(a), ob = onsets(b)
                        let ds = oa.compactMap { o in ob.first { $0 >= o - 50 }.map { Double($0 - o) / rate * 1000 } }.filter { $0 < 450 }
                        result += " delay \(ds.map { String(format: "%.1f", $0) }.joined(separator: " ")) ms"
                    } else {
                        result += String(format: " | gain %.2f dB, glitches source %d ours %d | ", db(rms(b[...])) - db(rms(a[...])), glitches(a[...], rate: rate), glitches(b[...], rate: rate)) + dev.timing
                    }
                    try dev.stop()
                } catch { result += " \(error)" }
            }
            log(result)
        }
    }

    /// Move a playing app to the other output and back, as when AirPods disconnect and return.
    static func switching(_ d: AudioObjectID) {
        guard let uid = HAL.uid(d), let me = HAL.process(pid: getpid()),
              let other = HAL.devices().first(where: { HAL.transport($0) == kAudioDeviceTransportTypeBuiltIn && HAL.uid($0)?.contains("Speaker") == true && $0 != d }).flatMap(HAL.uid)
        else { log("switching: needs a second output"); return }
        let rate = HAL.rate(d), p = tone(uid, 16, "tone")
        defer { p.terminate(); p.waitUntilExit() }
        func ms(_ f: () throws -> Void) rethrows -> Int { let t = Date(); try f(); return Int(Date().timeIntervalSince(t) * 1000) }
        do {
            guard let src = Permission.waitFor(2, { HAL.process(pid: p.processIdentifier) }) else { return }
            let m = try Monitor(source: Tap.of([src]), me: me, uid: uid, seconds: 9, rate: rate)
            try m.dev.start()
            var s: AppSession!
            func now() -> Double { Double(recorder_frames(m.rec)) / rate }
            let began = now()
            let t0 = try ms { s = try AppSession(processes: [src], bundleIDs: [], output: uid, gain: 0.25, live: true) }
            let up = now()
            m.wait(until: up + 1.5, rate: rate)
            let away = now(), t1 = try ms { try s.move(to: other) }
            m.wait(until: now() + 1.5, rate: rate)
            let back = now(), t2 = try ms { try s.move(to: uid) }
            _ = Permission.waitFor(10) { recorder_frames(m.rec) >= m.max ? true : nil }
            let b = m.channel(1), step = Int(rate / 100)
            log(String(format: "switching: took over at %.2f-%.2f s; moved at %.2f and %.2f s; calls took %d, %d, %d ms", began, up, away, back, t0, t1, t2))
            for (name, from) in [("away", away), ("back", back)] {
                let r = stride(from: Int((from - 0.2) * rate), to: min(Int((from + 1.4) * rate), b.count - step), by: step).map { peak(b[$0..<($0 + step)]) }
                log("  \(name): silent for \(r.filter { $0 < 0.004 }.count * 10) ms, peak \(r.max() ?? 0) (should be 0.0125)")
            }
            log("  level every 100 ms: " + stride(from: 0, to: b.count - step * 10, by: step * 10).map { String(format: "%.3f", peak(b[$0..<($0 + step * 10)])) }.joined(separator: " "))
            log("  \(s.path)")
        } catch { log("switching: \(error)") }
    }

    /// How soon a waiting capture hears an app that starts playing, for each way of waiting.
    static func startup(_ d: AudioObjectID) {
        guard let uid = HAL.uid(d) else { return }
        let rate = HAL.rate(d)
        for auto in [false, true] {
            for round in 1...3 {
                do {
                    let tap = try Tap(Tap.of([], bundleIDs: [toneID]), mute: .muted)
                    let desc: [String: Any] = ["name": "Underduck", "uid": UUID().uuidString, "private": true, "tapautostart": auto,
                                               "taps": [["uid": tap.description.uuid.uuidString]]]
                    var dev = AudioObjectID(0), proc: AudioDeviceIOProcID?
                    let s0 = AudioHardwareCreateAggregateDevice(desc as CFDictionary, &dev)
                    let r = recorder_create(1, UInt32(rate * 6))!
                    let s1 = AudioDeviceCreateIOProcID(dev, recorder_ioproc, UnsafeMutableRawPointer(r), &proc)
                    defer { AudioDeviceStop(dev, proc); if let proc { AudioDeviceDestroyIOProcID(dev, proc) }; AudioHardwareDestroyAggregateDevice(dev); recorder_destroy(r) }
                    let t0 = Date(); var returned: Double?
                    DispatchQueue.global().async { let s = AudioDeviceStart(dev, proc); returned = Date().timeIntervalSince(t0); if s != noErr { log("start error \(s)") } }
                    Thread.sleep(forTimeInterval: 1)
                    let idle = recorder_frames(r)
                    let p = tone(uid, 1, "tone")
                    var running: Double?, sound: Double?, t1 = Date()
                    let end = Date().addingTimeInterval(2.6)
                    while Date() < end {
                        if running == nil, let o = HAL.process(pid: p.processIdentifier), HAL.isOutput(o) { running = Date().timeIntervalSince(t1) }
                        let n = Int(recorder_frames(r))
                        if sound == nil, n > 0, abs(recorder_data(r)![(n - 1) * 2]) + abs(recorder_data(r)![max(0, n - 20) * 2]) > 0.001 { sound = Date().timeIntervalSince(t1) }
                        usleep(1000)
                    }
                    _ = t1; t1 = Date()
                    let n = Int(recorder_frames(r)), x = (0..<n).map { recorder_data(r)![$0 * 2] }
                    let first = x.firstIndex { abs($0) > 1e-7 }, last = x.lastIndex { abs($0) > 1e-7 }
                    let heard = first.flatMap { f in last.map { Double($0 - f) / rate } } ?? 0
                    // The tone starts at sine phase 0, so the first captured slope tells whether its beginning was caught.
                    let head = first.map { x[$0..<min($0 + 4, n)].map { String(format: "%.4f", $0) }.joined(separator: ",") } ?? "-"
                    log(String(format: "autostart %@ #%d: create %d/%d, start returned %.2fs, idle frames in 1s %d, process running %.3fs, captured sound %.3fs, heard %.3fs, first samples ", "\(auto)", round, s0, s1, returned ?? -1, idle, running ?? -1, sound ?? -1, heard) + head)
                    p.waitUntilExit()
                } catch { log("\(error)") }
            }
        }
    }

    /// Short sounds, like notifications: does every frame the app plays come out of the mixer?
    static func short(_ d: AudioObjectID) {
        guard let uid = HAL.uid(d) else { return }
        let rate = HAL.rate(d), mixer = Mixer(defaults: nil, only: [toneApp])
        log("\nSHORT SOUNDS (0.3 s)")
        mixer.start(); defer { mixer.shutDown() }
        tone(uid, 0.3, "tone").waitUntilExit()
        mixer.set(toneApp, AppSetting(volume: 0.5))
        Thread.sleep(forTimeInterval: 1)
        func measure(_ name: String, _ kind: String) {
            let out = Foundation.Pipe(), before = mixer.loudFrames(toneApp), p = tone(uid, 0.3, kind, out)
            p.waitUntilExit(); Thread.sleep(forTimeInterval: 1)
            let sent = Double(String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            let after = mixer.loudFrames(toneApp)
            func ms(_ n: Double) -> Int { Int((n / rate * 1000).rounded()) }
            log("\(name): app played \(ms(sent)) ms, captured \(ms(Double(after.captured - before.captured))), came out \(ms(Double(after.played - before.played))) | \(mixer.path(toneApp))")
        }
        for i in 1...3 { measure("opened app #\(i)", "tone"); Thread.sleep(forTimeInterval: 5.5) }
        let c0 = mixer.captureCallbacks(toneApp); Thread.sleep(forTimeInterval: 1)
        log("idle: \(mixer.captureCallbacks(toneApp) - c0) capture callbacks per second (0 = asleep, 375 = running)")
        for _ in 0..<2 { measure("open app, 3 sounds after silence", "blips") }
    }

    /// The Restore button: back to the chosen level during a call, down again on request, and reset for the next call.
    static func restore(_ d: AudioObjectID) {
        guard let uid = HAL.uid(d), let me = HAL.process(pid: getpid()) else { return }
        log("outputs offered: \(HAL.outputs().map(HAL.name))")
        let rate = HAL.rate(d), mixer = Mixer(defaults: nil, only: [toneApp])
        mixer.start(); defer { mixer.shutDown() }
        let p = tone(uid, 14, "tone"); defer { p.terminate(); p.waitUntilExit() }
        guard let src = Permission.waitFor(2, { HAL.process(pid: p.processIdentifier) }) else { return }
        mixer.set(toneApp, AppSetting(volume: 0.8))
        Thread.sleep(forTimeInterval: 0.8)
        guard let m = try? Monitor(source: Tap.of([src]), me: me, uid: uid, seconds: 8, rate: rate), (try? m.dev.start()) != nil else { return }
        let steps: [(Double, String, () -> Void)] = [
            (1, "call", { mixer.simulateCall("test.call") }), (2.2, "Restore", { mixer.setRestored(true) }), (3.4, "Lower", { mixer.setRestored(false) }),
            (4.6, "Restore then hang up", { mixer.setRestored(true); mixer.simulateCall(nil) }), (5.8, "next call", { mixer.simulateCall("test.call") }),
        ]
        for s in steps { m.wait(until: s.0, rate: rate); s.2() }
        _ = Permission.waitFor(4) { recorder_frames(m.rec) >= m.max ? true : nil }
        let a = m.channel(0), b = m.channel(1)
        for s in steps { let r = Int((s.0 + 0.7) * rate)..<Int((s.0 + 1.1) * rate); log(String(format: "after \(s.1): %.1f dB", db(rms(b[r])) - db(rms(a[r])))) }
        log("(want -24.8, -3.9, -24.8, -3.9, -24.8)")
    }

    /// Several calls in a row, with the level traced throughout.
    static func calls(_ d: AudioObjectID) {
        guard let uid = HAL.uid(d), let me = HAL.process(pid: getpid()) else { return }
        let rate = HAL.rate(d), mixer = Mixer(defaults: nil, only: [toneApp])
        mixer.start(); defer { mixer.shutDown() }
        for round in 1...3 {
            let p = tone(uid, 14, "tone"); defer { p.terminate(); p.waitUntilExit() }
            guard let src = Permission.waitFor(2, { HAL.process(pid: p.processIdentifier) }) else { return }
            mixer.set(toneApp, AppSetting(volume: 0.8))
            Thread.sleep(forTimeInterval: 0.8)
            guard let m = try? Monitor(source: Tap.of([src]), me: me, uid: uid, seconds: 8, rate: rate), (try? m.dev.start()) != nil else { return }
            var marks: [String] = []
            for k in 0..<4 {
                m.wait(until: Double(k) * 1.8 + 0.6, rate: rate)
                mixer.simulateCall("test.call"); marks.append(String(format: "on %.2f", Double(recorder_frames(m.rec)) / rate))
                m.wait(until: Double(k) * 1.8 + 1.5, rate: rate)
                mixer.simulateCall(nil); marks.append(String(format: "off %.2f", Double(recorder_frames(m.rec)) / rate))
            }
            _ = Permission.waitFor(4) { recorder_frames(m.rec) >= m.max ? true : nil }
            let a = m.channel(0), b = m.channel(1), step = Int(rate / 10)
            log("round \(round): " + marks.joined(separator: ", ") + " | " + mixer.path(toneApp))
            log("  dB per 100 ms: " + stride(from: 0, to: b.count - step, by: step).map { String(format: "%.0f", db(rms(b[$0..<($0 + step)])) - db(rms(a[$0..<($0 + step)]))) }.joined(separator: " "))
        }
    }

    static func usage() -> (mb: Double, cpu: Double) {
        var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4), r = rusage()
        _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
        getrusage(RUSAGE_SELF, &r)
        func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
        return (Double(i.phys_footprint) / 1_048_576, s(r.ru_utime) + s(r.ru_stime))
    }
    /// A long session. Each minute: plain listening (CPU, memory), then 15 s recorded and checked for glitches.
    /// Only runs muted: it stops within half a second if the output changes or is unmuted, so nobody has to hear it.
    /// Every fifth minute the app also quits and reopens, goes quiet, and sits through a call.
    static var tonePID: pid_t = 0
    static func soak(minutes: Double, report: String) {
        let first = HAL.defaultOutput()
        guard HAL.isMuted(first) else { log("SOAK not started: mute the output first"); return }
        let mixer = Mixer(defaults: nil, only: [toneApp]), end = Date().addingTimeInterval(minutes * 60)
        mixer.start(); defer { mixer.shutDown() }
        var uid = "", p: Process?, minute = 0, known = false
        defer { p?.terminate() }
        let guardTimer = DispatchSource.makeTimerSource(queue: .global())
        guardTimer.schedule(deadline: .now(), repeating: 0.5)
        guardTimer.setEventHandler {
            guard HAL.defaultOutput() != first || !HAL.isMuted(first) else { return }
            kill(tonePID, SIGKILL)
            try? (lines + ["STOPPED: the output changed or was unmuted", "END", ""]).joined(separator: "\n").write(toFile: report, atomically: true, encoding: .utf8)
            exit(0)
        }
        guardTimer.resume(); defer { guardTimer.cancel() }
        log("SOAK for \(Int(minutes)) min. Per minute: CPU of one core, memory, glitches (source/ours) in 13 s, level, failures so far, path")
        while Date() < end {
            minute += 1
            let d = HAL.defaultOutput(), now = HAL.uid(d) ?? ""
            if now != uid || p?.isRunning != true {
                if !uid.isEmpty { log("minute \(minute): output changed or app stopped; restarting the app") }
                p?.terminate(); p?.waitUntilExit(); uid = now
                p = tone(uid, 86400, "tone"); tonePID = p?.processIdentifier ?? 0; Thread.sleep(forTimeInterval: 1); mixer.set(toneApp, AppSetting(volume: 0.5)); known = true
            }
            if minute % 5 == 0, known {
                p?.terminate(); p?.waitUntilExit(); Thread.sleep(forTimeInterval: 7)
                p = tone(uid, 86400, "tone"); tonePID = p?.processIdentifier ?? 0; Thread.sleep(forTimeInterval: 2)
                mixer.simulateCall("test.call"); Thread.sleep(forTimeInterval: 3); mixer.simulateCall(nil)
            }
            Thread.sleep(forTimeInterval: 3)
            let a = usage(), t = Date()
            Thread.sleep(forTimeInterval: 25)
            let b = usage(), cpu = (b.cpu - a.cpu) / Date().timeIntervalSince(t) * 100
            var heard = "could not record"
            autoreleasepool {
                let rate = HAL.rate(d)
                if let p, let src = HAL.process(pid: p.processIdentifier), let me = HAL.process(pid: getpid()),
                   let m = try? Monitor(source: Tap.of([src]), me: me, uid: uid, seconds: 15, rate: rate), (try? m.dev.start()) != nil {
                    _ = Permission.waitFor(18) { recorder_frames(m.rec) >= m.max ? true : nil }
                    let x = m.channel(0).dropFirst(Int(rate * 2)), y = m.channel(1).dropFirst(Int(rate * 2))
                    heard = String(format: "glitches %d/%d, level %.2f dB", glitches(x, rate: rate), glitches(y, rate: rate), db(rms(y)) - db(rms(x)))
                }
            }
            let c = mixer.path(toneApp).components(separatedBy: "capture callbacks").last ?? ""
            log(String(format: "%3d: cpu %.1f%%, %.1f MB, ", minute, cpu, b.mb) + heard + ", failures \(mixer.failures), callbacks" + c)
            try? lines.joined(separator: "\n").write(toFile: report + ".progress", atomically: true, encoding: .utf8)
        }
    }

    /// Things going wrong: the output disappears, or audio freezes. The app must never crash or stay silent.
    static func recover(_ d: AudioObjectID) {
        guard let uid = HAL.uid(d) else { return }
        log("\nRECOVERY")
        let p = tone(uid, 25, "tone"); defer { p.terminate(); p.waitUntilExit() }
        guard let src = Permission.waitFor(2, { HAL.process(pid: p.processIdentifier) }) else { return }
        var refused = 0
        for i in 0..<200 where (try? AppSession(processes: [src], bundleIDs: [], output: "missing", gain: 0.25, live: i % 2 == 0)) == nil { refused += 1 }
        log("output missing while starting: refused \(refused) of 200, no crash")
        if let s = try? AppSession(processes: [src], bundleIDs: [], output: uid, gain: 0.25, live: true) {
            log("output missing while moving: \((try? s.move(to: "missing")) == nil ? "reported" : "NOT reported")")
        }
        let mixer = Mixer(defaults: nil, only: [toneApp])
        mixer.start(); defer { mixer.shutDown() }
        Thread.sleep(forTimeInterval: 1)
        mixer.set(toneApp, AppSetting(volume: 0.5))
        Thread.sleep(forTimeInterval: 5)
        log("healthy for 5 s: running \(mixer.inspect(toneApp).running), rebuilt \(mixer.failures) times")
        mixer.freezeForTest(toneApp)
        let t = Date()
        let noticed = Permission.waitFor(8) { mixer.failures > 0 ? Date().timeIntervalSince(t) : nil }
        let back = Permission.waitFor(6) { mixer.inspect(toneApp).running ? Date().timeIntervalSince(t) : nil }
        log("audio frozen: noticed after \(noticed.map { String(format: "%.1f s", $0) } ?? "NEVER"), adjusted again after \(noticed == nil ? "-" : back.map { String(format: "%.1f s", $0) } ?? "NEVER")")
    }

    /// The whole mixer: launch, idle release, recording side effects.
    static func lifecycle(_ d: AudioObjectID) {
        guard let uid = HAL.uid(d) else { return }
        let rate = HAL.rate(d)
        log("\nLIFECYCLE on default output")
        let mixer = Mixer(defaults: nil, only: [toneApp])
        mixer.start()
        defer { mixer.shutDown() }
        // Meet the app once, so the mixer knows it.
        var p = tone(uid, 1.5, "tone"); p.waitUntilExit()
        mixer.set(toneApp, AppSetting(volume: 0.5))
        Thread.sleep(forTimeInterval: 1.2)
        log("tapped before launch: \(mixer.inspect(toneApp).tapped)")
        do {
            guard let me = Permission.waitFor(2, { HAL.process(pid: getpid()) }) else { return }
            let src = Tap.of([], bundleIDs: [toneID])
            let m = try Monitor(source: src, me: me, uid: uid, seconds: 5, rate: rate)
            try m.dev.start()
            p = tone(uid, 3, "tone")
            _ = Permission.waitFor(7) { recorder_frames(m.rec) >= m.max ? true : nil }
            let a = m.channel(0), b = m.channel(1)
            let oa = onsets(a).first, ob = onsets(b).first
            log("relaunch: source peak \(peak(a[...])), our peak \(peak(b[...])) (should be 0.0125)")
            if let oa, let ob { log(String(format: "relaunch: our sound starts %.0f ms after the app's", Double(ob - oa) / rate * 1000)) }
            p.waitUntilExit()
        } catch { log("relaunch: \(error)") }
        Thread.sleep(forTimeInterval: 6)
        let i = mixer.inspect(toneApp)
        log("after app goes quiet: tapped \(i.tapped), output in use \(i.running)")

        // A call starts at 1.5 s and ends at 3 s.
        do {
            guard let me = HAL.process(pid: getpid()) else { return }
            mixer.set(toneApp, AppSetting(volume: 0.8))
            p = tone(uid, 9, "tone")
            _ = Permission.waitFor(2) { HAL.process(pid: p.processIdentifier) }
            Thread.sleep(forTimeInterval: 0.8)
            let m = try Monitor(source: Tap.of([HAL.process(pid: p.processIdentifier) ?? me]), me: me, uid: uid, seconds: 5, rate: rate)
            try m.dev.start()
            m.wait(until: 1.5, rate: rate); mixer.simulateCall("test.call")
            m.wait(until: 3, rate: rate); mixer.simulateCall(nil)
            _ = Permission.waitFor(4) { recorder_frames(m.rec) >= m.max ? true : nil }
            let a = m.channel(0), b = m.channel(1)
            func at(_ t: Double) -> String { let r = Int(t * rate)..<Int((t + 0.3) * rate); return String(format: "%.1f dB", db(rms(b[r])) - db(rms(a[r]))) }
            log("call: before \(at(1)), during \(at(2.5)), after \(at(4.6)) (want -3.9, -24.8, -3.9); glitches \(glitches(b[Int(rate * 2.4)..<Int(rate * 2.9)], rate: rate))")
            p.terminate(); p.waitUntilExit()
        } catch { log("call: \(error)") }
        // This test drives its own session, so the mixer must let go of the tone first.
        mixer.set(toneApp, AppSetting()); Thread.sleep(forTimeInterval: 1.5)
        switching(d)
        // Do other recorders hear an app we have muted? (Echo in Discord sharing and OBS.)
        mixer.set(toneApp, AppSetting(volume: 0.5, muted: true))
        do {
            guard let me = HAL.process(pid: getpid()) else { return }
            p = tone(uid, 4, "tone")
            Thread.sleep(forTimeInterval: 1)
            let m = try Monitor(source: CATapDescription(stereoGlobalTapButExcludeProcesses: [me]), me: me, uid: uid, seconds: 2, rate: rate)
            try m.dev.start()
            _ = Permission.waitFor(4) { recorder_frames(m.rec) >= m.max ? true : nil }
            // Correlate at 440 Hz so other sound playing on the Mac doesn't count.
            let x = m.channel(0); var c = 0.0, s = 0.0
            for (n, v) in x.enumerated() { let w = 2 * Double.pi * 440 * Double(n) / rate; c += Double(v) * cos(w); s += Double(v) * sin(w) }
            log(String(format: "system-wide recording hears a muted app at %.4f (app plays 0.05)", 2 * (c * c + s * s).squareRoot() / Double(max(x.count, 1))))
            p.terminate(); p.waitUntilExit()
        } catch { log("recording: \(error)") }
        // Back to full volume: we should get out of the way.
        p = tone(uid, 0.1, "tone"); p.waitUntilExit()
        mixer.set(toneApp, AppSetting())
        Thread.sleep(forTimeInterval: 1.5)
        log("back at 100%: tapped \(mixer.inspect(toneApp).tapped)")
    }
}
