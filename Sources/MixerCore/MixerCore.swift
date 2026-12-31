import Foundation

/// What Core Audio tells us about one app (all its helper processes combined).
public struct AppActivity: Equatable, Sendable {
    public var id: String
    public var input: Bool
    public var output: Bool
    public init(id: String, input: Bool, output: Bool) { self.id = id; self.input = input; self.output = output }
}

/// Decides when a call is on, from which apps are using the mic and speakers.
public struct CallDetector: Sendable {
    public static let callApps: Set<String> = [
        "us.zoom.xos", "com.hnc.Discord", "com.microsoft.teams2", "com.microsoft.teams", "com.tinyspeck.slackmacgap",
        "com.apple.FaceTime", "net.whatsapp.WhatsApp", "ru.keepcoder.Telegram", "org.whispersystems.signal-desktop",
        "com.cisco.webexmeetingsapp", "Cisco-Systems.Spark", "com.skype.skype",
    ]
    public static let browsers: Set<String> = [
        "com.google.Chrome", "com.apple.Safari", "org.mozilla.firefox", "company.thebrowser.Browser",
        "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser.dia",
    ]
    /// Mic use must last this long to count, so a brief mic check doesn't dip the music.
    public var startDelay = 0.4
    /// Keep the call going this long after it looks finished, to ride out reconnects.
    public var endDelay = 2.5

    public private(set) var caller: String?
    private var candidate: (id: String, since: TimeInterval)?
    private var lastSeen: TimeInterval = 0
    public init() {}

    private func starts(_ a: AppActivity) -> Bool {
        if Self.callApps.contains(a.id) { return a.input }
        return Self.browsers.contains(a.id) && a.input && a.output
    }
    private func continues(_ a: AppActivity) -> Bool {
        // Some call apps let go of the mic when you mute yourself, so sound alone keeps a call going.
        // Not for browsers: another tab could be playing video for hours.
        Self.callApps.contains(a.id) ? a.input || a.output : Self.browsers.contains(a.id) && a.input
    }

    /// Returns the app that is on a call, if any.
    @discardableResult
    public mutating func update(_ apps: [AppActivity], now: TimeInterval) -> String? {
        if let c = caller {
            if apps.contains(where: { $0.id == c && continues($0) }) { lastSeen = now; return c }
            if now - lastSeen < endDelay { return c }
            caller = nil
        }
        // Stay with the app we are already timing: the list comes in no particular order.
        guard let a = apps.first(where: { $0.id == candidate?.id && starts($0) }) ?? apps.first(where: starts) else { candidate = nil; return nil }
        if candidate?.id != a.id { candidate = (a.id, now) }
        if now - candidate!.since >= startDelay { caller = a.id; candidate = nil; lastSeen = now }
        return caller
    }
}

/// When to try an app again after its audio failed. Waits longer each time, so a broken device doesn't
/// make the app jump between loud and quiet.
public struct RetryPlan: Sendable {
    public static let longestWait = 60.0
    /// Working for this long means the problem is over.
    public static let healthyAfter = 60.0
    private var failures: [String: (count: Int, at: TimeInterval)] = [:]
    public init() {}

    public mutating func failed(_ id: String, now: TimeInterval) {
        let before = failures[id].map { now - $0.at < Self.wait($0.count) + Self.healthyAfter ? $0.count : 0 } ?? 0
        failures[id] = (before + 1, now)
    }
    public func canTry(_ id: String, now: TimeInterval) -> Bool {
        failures[id].map { now - $0.at >= Self.wait($0.count) } ?? true
    }
    public mutating func forget(_ id: String) { failures[id] = nil }
    public mutating func forgetAll() { failures = [:] }
    static func wait(_ count: Int) -> Double { min(pow(2, Double(min(count, 10))), longestWait) }   // 2, 4, 8 … 60 s
}

public struct AppSetting: Codable, Equatable, Sendable {
    public var volume: Double
    public var muted: Bool
    public init(volume: Double = 1, muted: Bool = false) { self.volume = volume; self.muted = muted }
}

/// Remembers a level for each app on each output device.
public struct SettingsBook: Codable, Equatable, Sendable {
    public private(set) var entries: [String: [String: AppSetting]] = [:]   // device -> app -> setting
    public init() {}
    public subscript(app: String, device: String) -> AppSetting {
        get { entries[device]?[app] ?? AppSetting() }
        set {
            var s = newValue
            s.volume = s.volume.isFinite ? min(max(s.volume, 0), 1) : 1
            entries[device, default: [:]][app] = s == AppSetting() ? nil : s
        }
    }
    public func apps(on device: String) -> [String] { Array((entries[device] ?? [:]).keys) }
}

/// Underduck must never process its own sound: it would mute everything it plays. This can come up when two copies
/// are open, because each sees the other, and taps by bundle ID cover every copy.
public struct SelfFilter: Sendable {
    private let own: String?
    public init(own: String?) { self.own = own }
    public func isSelf(_ bundle: String) -> Bool { own != nil && bundle == own }
    public func others(_ bundles: Set<String>) -> Set<String> { bundles.filter { !isSelf($0) } }
}

public enum GainPolicy {
    /// Slider position to linear gain. Squared, because hearing is roughly logarithmic.
    public static func gain(_ s: AppSetting, ducked: Bool, duckLevel: Double) -> Float {
        if s.muted { return 0 }
        let v = s.volume * (ducked ? min(max(duckLevel, 0), 1) : 1)
        return Float(v * v)
    }
    /// The slider position that matches what is heard right now, for display.
    public static func heard(_ s: AppSetting, ducked: Bool, duckLevel: Double) -> Double {
        Double(gain(s, ducked: ducked, duckLevel: duckLevel)).squareRoot()
    }
    /// At full volume we stay out of the audio path completely: metering can observe it without rerouting playback.
    public static func needsTap(_ gain: Float) -> Bool { gain < 0.9999 }
}

/// Which apps get quieter during a call.
public struct DuckPolicy: Equatable, Sendable {
    public var enabled: Bool
    /// Apps the person wants left at their normal level.
    public var exempt: Set<String>
    public init(enabled: Bool = true, exempt: Set<String> = []) { self.enabled = enabled; self.exempt = exempt }
    public func lowers(_ app: String, caller: String?, restored: Bool) -> Bool {
        enabled && !restored && caller != nil && caller != app && !exempt.contains(app)
    }
}

/// Turns scrolling into volume changes.
public struct VolumeScroll: Sendable {
    /// Within one scroll we count from our own running value: tiny steps would otherwise be lost to rounding,
    /// or to a slightly old level arriving from the audio engine.
    public static let pause = 0.4
    private var running = 0.0, last = -Double.infinity
    public init() {}

    /// Fingers or wheel moving up or right mean louder, whichever way the Mac's scroll direction is set.
    public static func change(x: Double, y: Double, precise: Bool, natural: Bool) -> Double {
        let up = natural ? -y : y, right = natural ? x : -x
        let d = abs(y) >= abs(x) ? up : right
        guard d.isFinite, d != 0 else { return 0 }
        return precise ? min(max(d * 0.0025, -0.1), 0.1) : d > 0 ? 0.05 : -0.05
    }
    public mutating func apply(_ change: Double, to current: Double, now: TimeInterval) -> Double {
        if now - last > Self.pause { running = current }
        last = now
        running = min(max(running + change, 0), 1)
        // Whole percents, so 100% really is 100% and the app plays untouched.
        return (running * 100).rounded() / 100
    }
}

/// Peak meter, -60 dBFS to full scale. Rise immediately and fall by 3 dB per 50 ms tick.
public enum MeterScale {
    public static func level(_ peak: Float, previous: Double) -> Double {
        let measured = peak > 0 && peak.isFinite ? 1 + log10(Double(peak)) / 3 : 0
        return min(1, max(0, measured, previous - 0.05))
    }
}
