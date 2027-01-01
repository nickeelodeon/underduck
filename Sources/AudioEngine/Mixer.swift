import AppKit
import CoreAudio
import Foundation
import MixerCore

public struct MixerRow: Identifiable, Equatable, Sendable {
    public var id: String, name: String, setting: AppSetting
    public var playing: Bool, processed: Bool, ducked: Bool
    public var error: String?
    public init(id: String, name: String, setting: AppSetting, playing: Bool, processed: Bool, ducked: Bool, error: String? = nil) {
        self.id = id; self.name = name; self.setting = setting
        self.playing = playing; self.processed = processed; self.ducked = ducked; self.error = error
    }
}
public struct OutputDevice: Identifiable, Equatable, Sendable {
    public var id: String, name: String, symbol: String
    public init(id: String, name: String, symbol: String) { self.id = id; self.name = name; self.symbol = symbol }
}
/// An app that can be left at its normal level during calls.
public struct CallChoice: Identifiable, Equatable, Sendable {
    public var id: String, name: String, exempt: Bool
    public init(id: String, name: String, exempt: Bool) { self.id = id; self.name = name; self.exempt = exempt }
}
public struct MixerSnapshot: Equatable, Sendable {
    public var device = "", rows: [MixerRow] = [], caller: String?
    /// The app on the call, and whether the person asked for normal levels during it.
    public var controls = MixerControls()
    public var preferences = AppPreferences()
    public var protecting = false
    public func protectedMute(_ id: String) -> Bool {
        protecting && id != callerID && preferences.protected.contains(id)
    }
    public var callerID: String?, restored = false
    public var outputs: [OutputDevice] = [], outputID = ""
    public var callChoices: [CallChoice] = []
    /// The output we were asked to switch to but couldn't.
    public var outputProblem: String?
    public init(device: String = "", rows: [MixerRow] = [], caller: String? = nil) { self.device = device; self.rows = rows; self.caller = caller }
}

/// Maps helper processes ("Google Chrome Helper") to the app a person would recognise.
enum AppIdentity {
    static let services = [
        "com.apple.WebKit.GPU": "com.apple.Safari",
        "com.apple.avconferenced": "com.apple.FaceTime",
        "com.apple.FaceTime.FTConversationService": "com.apple.FaceTime",
    ]
    static func hasPath(_ pid: pid_t) -> Bool {
        var buf = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buf, 4096) > 0
    }
    static func resolve(pid: pid_t, bundleID: String) -> (id: String, name: String)? {
        if let s = services[bundleID] { return (s, s.components(separatedBy: ".").last!) }
        var buf = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buf, 4096) > 0 else { return nil }
        let path = String(cString: buf)
        // The outermost .app that contains the executable.
        guard let r = path.range(of: ".app/") else { return nil }
        let url = URL(fileURLWithPath: String(path[..<r.lowerBound]) + ".app")
        guard let id = Bundle(url: url)?.bundleIdentifier else { return nil }
        // Background helpers from macOS itself are not apps people adjust.
        if path.hasPrefix("/System/Library/") { return nil }
        let name = url.deletingPathExtension().lastPathComponent
        return (id, id == "us.zoom.xos" ? "Zoom" : name)
    }
}

/// The engine. All state lives on one queue; `onChange` is called on the main queue.
public final class Mixer: @unchecked Sendable {
    private struct App { var name: String; var processes: Set<AudioObjectID> = []; var bundles: Set<String> = []; var input = false, output = false }

    /// How long an app must be quiet before we let go of the output.
    static let idleRelease = 5.0

    private let q = DispatchQueue(label: "mixer")
    private var apps: [String: App] = [:]
    private var known: [String: (name: String, bundles: Set<String>)] = [:]
    private var identities: [AudioObjectID: (id: String, name: String, bundle: String)?] = [:]
    private var sessions: [String: AppSession] = [:]
    private var meterTaps: [String: MeterTap] = [:]
    private var meterRetries = RetryPlan()
    private var meterTimer: DispatchSourceTimer?
    private var levels: [String: Double] = [:]
    public var onLevels: (([String: Double]) -> Void)?
    private var errors: [String: String] = [:], retries = RetryPlan()
    private var silentSince: [String: TimeInterval] = [:]
    private var fullSince: [String: TimeInterval] = [:]
    private var listeners: [Listener] = [], deviceListener: Listener?, sourceListener: Listener?
    private var processListeners: [AudioObjectID: [Listener]] = [:]
    private var timer: DispatchSourceTimer?
    private var pending = false, lastStallCheck: TimeInterval = 0
    private var device = AudioObjectID(0), deviceUID = "", deviceRate = 0.0
    private var calls = CallDetector(), caller: String?
    private var book: SettingsBook, duck: DuckPolicy, duckLevel: Double
    private var preferences: AppPreferences
    private var protection = HeadphoneGuard()
    private var requestedOutput: (id: String, until: Double)?
    private var controls: MixerControls
    private var outputScroll = VolumeScroll()
    private var last = MixerSnapshot()
    private let defaults: UserDefaults?, only: Set<String>?, filter = SelfFilter(own: Bundle.main.bundleIdentifier)
    public var onChange: ((MixerSnapshot) -> Void)?

    /// For tests: pass `defaults: nil` so nothing is saved, and `only` to leave every other app alone.
    public init(defaults: UserDefaults? = .standard, only: Set<String>? = nil) {
        preferences = defaults?.data(forKey: "appPreferences").flatMap {
            try? JSONDecoder().decode(AppPreferences.self, from: $0)
        } ?? AppPreferences()
        controls = MixerControls(pins: Set(defaults?.stringArray(forKey: "pins") ?? []))
        self.defaults = defaults; self.only = only
        book = (defaults?.data(forKey: "book")).flatMap { try? JSONDecoder().decode(SettingsBook.self, from: $0) } ?? SettingsBook()
        duck = DuckPolicy(enabled: defaults?.object(forKey: "duck") as? Bool ?? true,
                          exempt: Set(defaults?.stringArray(forKey: "callExempt") ?? []))
        duckLevel = defaults?.object(forKey: "duckLevel") as? Double ?? 0.3
        if let k = defaults?.dictionary(forKey: "known") as? [String: [String]] {
            for (id, v) in k where !v.isEmpty { known[id] = (v[0], filter.others(Set(v.dropFirst()))) }
        }
    }
    public func start() {
        q.async { [self] in
            guard timer == nil else { return }
            listeners = [
                // macOS's audio service restarted: everything we made is gone, so start over.
                Listener(HAL.system, kAudioHardwarePropertyServiceRestarted, q) { [weak self] in self?.reset() },
                Listener(HAL.system, kAudioHardwarePropertyProcessObjectList, q) { [weak self] in self?.refresh() },
                Listener(HAL.system, kAudioHardwarePropertyDefaultOutputDevice, q) { [weak self] in self?.refresh() },
            ]
            let t = DispatchSource.makeTimerSource(queue: q)
            t.schedule(deadline: .now(), repeating: 0.5, leeway: .milliseconds(100))
            t.setEventHandler { [weak self] in self?.refresh() }
            t.resume(); timer = t
        }
    }
    /// Call after the Mac wakes. Devices may have changed while it slept, so give failed apps a fresh chance.
    public func wake() { q.async { [self] in guard timer != nil else { return }; errors = [:]; retries.forgetAll(); meterRetries.forgetAll(); refresh() } }
    private func reset() {
        meterTaps = [:]; meterRetries.forgetAll(); levels = [:]
        silentSince = [:]; fullSince = [:]
        sessions = [:]; identities = [:]; processListeners = [:]; deviceListener = nil; sourceListener = nil
        device = 0; deviceUID = ""; deviceRate = 0; errors = [:]; retries.forgetAll()
        refresh()
    }
    /// Stops everything and gives every app its normal sound back.
    public func shutDown() { q.sync { stopMeters(); timer?.cancel(); timer = nil; listeners = []; processListeners = [:]; deviceListener = nil; sourceListener = nil; sessions = [:] } }

    /// Meter work is separate from snapshots so only the small meter views redraw.
    public func setMetering(_ enabled: Bool) {
        q.async { [self] in
            guard enabled, timer != nil else { stopMeters(); return }
            guard meterTimer == nil else { return }
            for session in sessions.values { _ = session.takePeak() }
            let t = DispatchSource.makeTimerSource(queue: q)
            meterTimer = t
            syncMeters()
            t.schedule(deadline: .now() + .milliseconds(50), repeating: .milliseconds(50), leeway: .milliseconds(5))
            t.setEventHandler { [weak self] in self?.sampleMeters() }
            t.resume()
        }
    }

    private func stopMeters() {
        meterTimer?.cancel()
        meterTimer = nil
        meterTaps.removeAll()
        meterRetries.forgetAll()
        levels.removeAll()
    }

    private func syncMeters() {
        guard meterTimer != nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        meterTaps = meterTaps.filter { id, tap in
            apps[id]?.output == true && apps[id]?.processes == tap.members && sessions[id] == nil
        }
        for (id, app) in apps where app.output && sessions[id] == nil && meterTaps[id] == nil && errors[id] == nil {
            guard meterRetries.canTry(id, now: now) else { continue }
            do {
                meterTaps[id] = try MeterTap(app.processes)
                meterRetries.forget(id)
            } catch {
                meterRetries.failed(id, now: now)
            }
        }
    }

    private func sampleMeters() {
        guard meterTimer != nil else { return }
        var next: [String: Double] = [:]
        for (id, app) in apps where app.output {
            guard let peak = sessions[id]?.takePeak() ?? meterTaps[id]?.takePeak() else { continue }
            next[id] = MeterScale.level(peak, previous: levels[id] ?? 0)
        }
        guard next != levels else { return }
        levels = next
        DispatchQueue.main.async { [weak self, next] in self?.onLevels?(next) }
    }

    public func set(_ app: String, _ s: AppSetting, on output: String? = nil) {
        q.async { [self] in
            if let output, output != deviceUID { return }
            book[app, deviceUID] = s; errors[app] = nil; retries.forget(app); save(); apply()
        }
    }
    public func setPreference(_ key: WritableKeyPath<AppPreferences, Set<String>>, id: String, on: Bool) {
        q.async { [self] in
            if on { preferences[keyPath: key].insert(id) } else { preferences[keyPath: key].remove(id) }
            if preferences.protected.isEmpty { protection = HeadphoneGuard() }
            else { checkDevice() }
            defaults?.set(try? JSONEncoder().encode(preferences), forKey: "appPreferences")
            apply()
        }
    }
    public func restoreSpeakers() { q.async { [self] in protection.restore(); apply() } }
    public func resetVolumes(on confirmed: String) {
        q.async { [self] in
            guard confirmed == deviceUID, HAL.uid(HAL.defaultOutput()) == confirmed else { return }
            book.reset(confirmed: confirmed, current: deviceUID)
            save(); apply()
        }
    }
    public func setPinned(_ id: String, _ pinned: Bool) {
        q.async { [self] in
            if pinned { controls.pins.insert(id) } else { controls.pins.remove(id) }
            defaults?.set(controls.pins.sorted(), forKey: "pins")
            publish()
        }
    }
    public func setSolo(_ id: String?) {
        q.async { [self] in controls.solo = id; apply() }
    }
    public func setDucking(enabled: Bool, level: Double) {
        q.async { [self] in duck.enabled = enabled; duckLevel = level; save(); apply() }
    }
    /// Leave an app at its normal level during calls, or let calls lower it again.
    public func setExempt(_ app: String, _ on: Bool) {
        q.async { [self] in if on { duck.exempt.insert(app) } else { duck.exempt.remove(app) }; save(); apply() }
    }
    /// Changes the Mac's own output volume. Reports the new level on the main queue, or nil if this output has none.
    public func scrollOutput(_ change: Double, done: @escaping @Sendable (Double?) -> Void) {
        q.async { [self] in
            let d = HAL.defaultOutput()
            var result = d == 0 ? nil : HAL.volume(d)
            if let current = result, change > 0 || !HAL.isMuted(d) {
                let next = outputScroll.apply(change, to: current, now: ProcessInfo.processInfo.systemUptime)
                result = HAL.setVolume(d, next) ? next : nil
                if change > 0, result != nil, HAL.isMuted(d) { HAL.unmute(d) }
            } else if result != nil { result = 0 }
            DispatchQueue.main.async { [result] in done(result) }
        }
    }
    /// Bring other apps back up for the rest of this call, or lower them again.
    public func setRestored(_ on: Bool) { q.async { [self] in restored = on && caller != nil; apply() } }
    public func setOutput(_ uid: String) {
        q.async { [self] in
            let d = HAL.outputs().first { HAL.uid($0) == uid }
            let ok = d.map(HAL.setDefaultOutput) ?? false
            if ok && uid != deviceUID { requestedOutput = (uid, ProcessInfo.processInfo.systemUptime + 2) }
            outputProblem = ok ? nil : last.outputs.first { $0.id == uid }?.name ?? "that output"
            refresh()
        }
    }
    public func inspect(_ app: String) -> (tapped: Bool, running: Bool) {
        q.sync { (sessions[app] != nil, sessions[app]?.running ?? false) }
    }
    /// Other apps making sound right now, for test reports.
    public static func playingNow() -> [String] {
        HAL.processes().filter(HAL.isOutput).compactMap { AppIdentity.resolve(pid: HAL.pid($0), bundleID: HAL.bundleID($0))?.name ?? HAL.bundleID($0) }
    }
    public func loudFrames(_ app: String) -> (captured: UInt64, played: UInt64) { q.sync { sessions[app]?.loudFrames ?? (0, 0) } }
    public func captureCallbacks(_ app: String) -> UInt64 { q.sync { sessions[app]?.captureCallbacks ?? 0 } }
    public func freezeForTest(_ app: String) { q.sync { sessions[app]?.freezeForTest() } }
    /// How many times we had to let go of an app because something went wrong.
    public var failures: Int { q.sync { failed } }
    public func path(_ app: String) -> String { q.sync { sessions[app]?.path ?? "none" } }
    public func simulateCall(_ id: String?) { q.async { [self] in caller = id; if id == nil { restored = false }; simulated = id != nil; apply() } }
    private var outputProblem: String?
    private var simulated = false, restored = false, failed = 0

    private func save() {
        guard let defaults else { return }
        defaults.set(try? JSONEncoder().encode(book), forKey: "book")
        defaults.set(duck.enabled, forKey: "duck"); defaults.set(duck.exempt.sorted(), forKey: "callExempt"); defaults.set(duckLevel, forKey: "duckLevel")
        defaults.set(known.mapValues { [$0.name] + $0.bundles.sorted() }, forKey: "known")
    }

    private func refresh() {
        let list = HAL.processes(), me = getpid()
        for gone in Set(identities.keys).subtracting(list) { identities[gone] = nil; processListeners[gone] = nil }
        for p in list where identities[p] == nil {
            let pid = HAL.pid(p), b = HAL.bundleID(p)
            // Too early or already gone. Look again next time rather than ignoring the app for good.
            guard pid == me || AppIdentity.hasPath(pid) else { continue }
            let who = pid == me || filter.isSelf(b) ? nil : AppIdentity.resolve(pid: pid, bundleID: b)
            identities[p] = .some(who.map { ($0.id, $0.name, b) })
            guard who != nil else { continue }
            processListeners[p] = [kAudioProcessPropertyIsRunningInput, kAudioProcessPropertyIsRunningOutput].map {
                Listener(p, $0, q) { [weak self] in self?.refresh() }
            }
        }
        var next: [String: App] = [:]
        for p in list {
            guard case let .some(.some(who)) = identities[p], only?.contains(who.id) ?? true else { continue }
            var a = next[who.id] ?? App(name: who.name)
            a.processes.insert(p)
            if !who.bundle.isEmpty { a.bundles.insert(who.bundle) }
            a.input = a.input || HAL.isInput(p); a.output = a.output || HAL.isOutput(p)
            next[who.id] = a
        }
        apps = next
        var learned = false
        for (id, a) in apps where !a.bundles.isSubset(of: known[id]?.bundles ?? []) {
            known[id] = (a.name, (known[id]?.bundles ?? []).union(a.bundles)); learned = true
        }
        if learned { save() }
        checkDevice()
        if !simulated {
            let previousCaller = caller
            caller = calls.update(apps.map { AppActivity(id: $0.key, input: $0.value.input, output: $0.value.output) }, now: ProcessInfo.processInfo.systemUptime)
            if caller != previousCaller { restored = false }
        }
        apply()
    }

    private func checkDevice() {
        let d = HAL.defaultOutput()
        guard d != 0, let uid = HAL.uid(d) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if !preferences.protected.isEmpty {
            let intentional = requestedOutput.map { $0.id == uid && now <= $0.until } ?? false
            protection.update(HAL.route(d, uid: uid), now: now, deliberate: intentional) { old in
                old != uid && HAL.outputs().contains { HAL.uid($0) == old }
            }
        }
        if let request = requestedOutput, request.id == uid || request.until < now { requestedOutput = nil }
        let r = HAL.rate(d)
        guard uid != deviceUID || r != deviceRate || d != device else { return }
        if d != device {
            // AirPods drop to a lower sample rate when their mic turns on; follow that too.
            sourceListener = Listener(d, kAudioDevicePropertyDataSource, q, scope: kAudioObjectPropertyScopeOutput) { [weak self] in self?.refresh() }
            deviceListener = Listener(d, kAudioDevicePropertyNominalSampleRate, q) { [weak self] in self?.refresh() }
        }
        meterTaps.removeAll()
        meterRetries.forgetAll()
        device = d; deviceUID = uid; deviceRate = r; outputProblem = nil
        errors = [:]; retries.forgetAll()
        for (id, s) in sessions {
            if protection.mutes(id, selected: preferences.protected, caller: caller) { s.setGain(0, ms: 1) }
            do { try s.move(to: uid) } catch { fail(id, error) }
        }
    }
    /// Never leave an app silent: on any failure, let go so macOS plays it normally.
    private func fail(_ id: String, _ error: Error) {
        sessions[id] = nil; silentSince[id] = nil; fullSince[id] = nil
        errors[id] = "\(error)"; failed += 1
        retries.failed(id, now: ProcessInfo.processInfo.systemUptime)
    }

    private func apply() {
        guard !deviceUID.isEmpty else { return }
        let now = ProcessInfo.processInfo.systemUptime
        controls.reconcile(caller: caller) { id in
            let setting = book[id, deviceUID]
            return apps[id]?.output == true && !setting.muted && setting.volume > 0
        }
        if let solo = controls.solo, protection.mutes(solo, selected: preferences.protected, caller: caller) {
            controls.solo = nil
        }
        let checkStall = now - lastStallCheck >= 1
        if checkStall { lastStallCheck = now }
        // Apps with a saved level are covered before they make a sound, even if not open yet (macOS 26+).
        var ids = Set(apps.keys).union(sessions.keys)
        if #available(macOS 26.0, *) { ids.formUnion(book.apps(on: deviceUID).filter { known[$0] != nil }) }

        if #available(macOS 26.0, *), protection.active {
            ids.formUnion(preferences.protected.filter { known[$0]?.bundles.isEmpty == false })
        }
        for id in ids where sessions[id] != nil || retries.canTry(id, now: now) {
            let a = apps[id], bundles = (known[id]?.bundles ?? []).union(a?.bundles ?? []).sorted()
            let ducked = isDucked(id)
            let playing = a?.output ?? false
            // Don't create taps for dormant apps just because someone else is soloed.
            let guarded = protection.mutes(id, selected: preferences.protected, caller: caller)
            let silenced = guarded || controls.silences(id) && (playing || sessions[id] != nil)
            let gain: Float = silenced ? 0 : GainPolicy.gain(book[id, deviceUID], ducked: ducked, duckLevel: duckLevel)
            do {
                if GainPolicy.needsTap(gain) {
                    meterTaps[id] = nil
                    fullSince[id] = nil
                    if let s = sessions[id] {
                        s.setGain(gain, ms: guarded ? 1 : ducked ? 250 : 40)
                    } else {
                        if a == nil, bundles.isEmpty { continue }
                        sessions[id] = try AppSession(processes: Array(a?.processes ?? []), bundleIDs: bundles, output: deviceUID, gain: gain, live: playing)
                    }
                } else if let s = sessions[id] {
                    // Back to full volume: glide up, then hand the app back to macOS.
                    s.setGain(1, ms: 400)
                    let since = fullSince[id] ?? now
                    fullSince[id] = since
                    if now - since > 1 || !playing { sessions[id] = nil; fullSince[id] = nil; silentSince[id] = nil }
                }
                if errors[id] != nil { errors[id] = nil }   // it worked this time
                guard let s = sessions[id] else { continue }
                if let a { s.setMembers(a.processes, bundleIDs: bundles) }
                if playing {
                    silentSince[id] = nil
                    try s.start()
                } else if s.running {
                    // Release the output soon after the app goes quiet, so AirPods can switch and the Mac can sleep.
                    let since = silentSince[id] ?? now
                    silentSince[id] = since
                    if now - since > Self.idleRelease { silentSince[id] = nil; try s.stop() }
                }
                if checkStall, s.isStalled() { throw AudioError(what: "Audio stalled; playback", status: kAudioHardwareNotRunningError) }
            } catch { fail(id, error) }
        }
        syncMeters()
        publish()
    }
    private func isDucked(_ id: String) -> Bool { duck.lowers(id, caller: caller, restored: restored) }

    private static func symbol(_ d: AudioObjectID) -> String {
        switch HAL.transport(d) {
        case kAudioDeviceTransportTypeBuiltIn: return HAL.name(d).contains("Headphone") ? "headphones" : "laptopcomputer"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "headphones"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "display"
        case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
        default: return "hifispeaker"
        }
    }
    private func publish() {
        let ids = Set(apps.filter { $0.value.output || $0.value.input }.keys).union(book.apps(on: deviceUID).filter { known[$0] != nil })
            .union(controls.pins)
            .union(last.rows.map(\.id).filter { apps[$0] != nil })
        let rows = ids.map { id in
            MixerRow(id: id, name: apps[id]?.name ?? known[id]?.name ?? id, setting: book[id, deviceUID], playing: apps[id]?.output ?? false,
                     processed: sessions[id]?.running ?? false, ducked: isDucked(id), error: errors[id])
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        var s = MixerSnapshot(device: HAL.name(device), rows: rows, caller: caller.map { apps[$0]?.name ?? known[$0]?.name ?? $0 })
        s.preferences = preferences
        s.protecting = protection.active
        s.controls = controls
        s.callerID = caller; s.restored = restored; s.outputID = deviceUID; s.outputProblem = outputProblem
        s.callChoices = ids.union(duck.exempt).union(preferences.hidden).union(preferences.protected).map { CallChoice(id: $0, name: apps[$0]?.name ?? known[$0]?.name ?? $0, exempt: duck.exempt.contains($0)) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        s.outputs = HAL.outputs().compactMap { d in HAL.uid(d).map { OutputDevice(id: $0, name: HAL.name(d), symbol: Self.symbol(d)) } }
        guard s != last else { return }
        last = s
        DispatchQueue.main.async { [weak self] in self?.onChange?(s) }
    }
}
