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
            // A muted caller may still be playing. Keep it through silence, but
            // time a new mic user during that hold so the mix needn't jump back up.
            if let current = apps.first(where: { $0.id == c && continues($0) }) {
                lastSeen = now
                if current.input { candidate = nil; return c }
            }
            if now - lastSeen >= endDelay { caller = nil }
        }
        // Stay with the app we are already timing: the list comes in no particular order.
        guard let a = apps.first(where: { $0.id == candidate?.id && starts($0) }) ?? apps.first(where: starts) else { candidate = nil; return caller }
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
    public mutating func reset(confirmed: String, current: String) {
        guard !confirmed.isEmpty, confirmed == current else { return }
        entries.removeValue(forKey: current)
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

/// A plain colour, with the arithmetic needed to keep a slider readable whatever colour it takes.
public struct Paint: Equatable, Hashable, Sendable {
    public var red, green, blue: Double
    public init(_ red: Double, _ green: Double, _ blue: Double) { self.red = red; self.green = green; self.blue = blue }

    /// Brightness as WCAG defines it.
    public var luminance: Double {
        func f(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * f(red) + 0.7152 * f(green) + 0.0722 * f(blue)
    }
    public func contrast(_ other: Paint) -> Double {
        let a = luminance, b = other.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
    /// The nearest version that stands out from the background: lighter on dark ones, deeper on light ones.
    public func readable(on back: Paint, atLeast ratio: Double) -> Paint {
        let up = back.luminance < 0.18
        for i in 0...50 {
            let k = Double(i) / 50
            func f(_ c: Double) -> Double { up ? c + (1 - c) * k : c * (1 - k) }
            let p = Paint(f(red), f(green), f(blue))
            if p.contrast(back) >= ratio && (p.luminance > back.luminance) == up { return p }
        }
        return up ? Paint(1, 1, 1) : Paint(0, 0, 0)
    }
    /// The colour an icon is known by, or nil if it is black, white or grey. Takes RGBA bytes with alpha premultiplied.
    public static func main(ofIcon rgba: [UInt8]) -> Paint? {
        var weight = [Double](repeating: 0, count: 24), sum = [(Double, Double, Double)](repeating: (0, 0, 0), count: 24), solid = 0.0
        for i in stride(from: 0, to: rgba.count - rgba.count % 4, by: 4) {
            let a = Double(rgba[i + 3]) / 255
            guard a > 0.5 else { continue }
            solid += 1
            let r = min(1, Double(rgba[i]) / 255 / a), g = min(1, Double(rgba[i + 1]) / 255 / a), b = min(1, Double(rgba[i + 2]) / 255 / a)
            let hi = max(r, g, b), d = hi - min(r, g, b)
            guard hi > 0.2, d / hi > 0.3 else { continue }
            let h = hi == r ? ((g - b) / d + 6).truncatingRemainder(dividingBy: 6) : hi == g ? (b - r) / d + 2 : (r - g) / d + 4
            let n = min(23, Int(h * 4)), w = d
            weight[n] += w; sum[n].0 += r * w; sum[n].1 += g * w; sum[n].2 += b * w
        }
        // Neighbouring hues count together, so a gradient isn't outvoted by a flat detail.
        func joined(_ n: Int) -> Double { weight[n] + weight[(n + 1) % 24] + weight[(n + 23) % 24] }
        guard let n = (0..<24).max(by: { joined($0) < joined($1) }), joined(n) > solid * 0.04 else { return nil }
        let near = [n, (n + 1) % 24, (n + 23) % 24]
        var r = 0.0, g = 0.0, b = 0.0
        for i in near { r += sum[i].0; g += sum[i].1; b += sum[i].2 }
        return Paint(r / joined(n), g / joined(n), b / joined(n))
    }
}

/// Where a slider sits in its row, and what a pointer on it means.
public struct SliderSpan: Sendable {
    let start: Double, width: Double, edge: Double
    /// `right` is the space after the slider, and `edge` half its knob. Without a width it fills the row.
    public init(row: Double, right: Double = 0, width: Double? = nil, edge: Double = 0) {
        self.width = width ?? row - right; start = row - right - self.width; self.edge = edge
    }
    /// Nil if the drag began beside the slider: a click on an app's name shouldn't silence it.
    public func level(at x: Double, from first: Double) -> Double? {
        guard first >= start - 8 else { return nil }
        return min(max((x - start - edge) / max(1, width - 2 * edge), 0), 1)
    }
}

/// Pins survive output switches. Solo is a temporary overlay on the saved mix.
public struct MixerControls: Sendable, Equatable {
    public var pins: Set<String>
    public var solo: String?
    public init(pins: Set<String> = []) { self.pins = pins }

    public mutating func reconcile(caller: String?, playing: (String) -> Bool) {
        if let solo, caller != nil || !playing(solo) { self.solo = nil }
    }

    public func silences(_ id: String) -> Bool { solo != nil && solo != id }

    public func rank(_ id: String, caller: String?) -> Int {
        id == caller ? 0 : pins.contains(id) ? 1 : 2
    }
}

public enum VolumeEntry {
    public static func parse(_ text: String) -> Double? {
        guard !text.isEmpty, text.utf8.allSatisfy({ (48...57).contains($0) }),
              let n = Int(text), n <= 100 else { return nil }
        return Double(n) / 100
    }

    /// Six points per step keeps short sliders as precise as full-width ones.
    public static func fine(from start: Double, translation: Double) -> Double {
        let steps = (translation / 6).rounded()
        if steps == 0 { return start }
        return min(100, max(0, (start * 100).rounded() + steps)) / 100
    }
}

public struct AppPreferences: Equatable, Sendable, Codable {
    public var hidden = Set<String>()
    public var protected = Set<String>()
    public init() {}
    public func visible(_ id: String, caller: String?) -> Bool { id == caller || !hidden.contains(id) }
}

/// Only a fallback to internal speakers can trigger protection. Some Bluetooth
/// devices disappear from the output list just after the default output changes.
public struct HeadphoneGuard: Sendable {
    public enum Route: Equatable, Sendable { case headphones(String), speakers, other }
    private var previous: Route = .other
    private var pending: (id: String, until: Double)?
    public private(set) var active = false
    public init() {}
    public mutating func restore() { active = false; pending = nil }
    public mutating func update(_ route: Route, now: Double, deliberate: Bool, connected: (String) -> Bool) {
        defer { previous = route }
        guard route == .speakers, !deliberate else { restore(); return }
        if case let .headphones(id) = previous { pending = (id, now + 2) }
        if let check = pending {
            if now > check.until { pending = nil }
            else if !connected(check.id) { active = true; pending = nil }
        }
    }
    public func mutes(_ id: String, selected: Set<String>, caller: String?) -> Bool {
        active && id != caller && selected.contains(id)
    }
}
