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
        guard let a = apps.first(where: starts) else { candidate = nil; return nil }
        if candidate?.id != a.id { candidate = (a.id, now) }
        if now - candidate!.since >= startDelay { caller = a.id; candidate = nil; lastSeen = now }
        return caller
    }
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
    /// At full volume we stay out of the audio path completely: no delay, no capture, nothing to break.
    public static func needsTap(_ gain: Float) -> Bool { gain < 0.9999 }
}
