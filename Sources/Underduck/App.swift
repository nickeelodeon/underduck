import AppKit
import AudioEngine
import MixerCore
import SwiftUI

@main enum Main {
    static func main() {
        if let i = CommandLine.arguments.firstIndex(of: "--probe"), CommandLine.arguments.count > i + 1 {
            Probe.run(report: CommandLine.arguments[i + 1]); exit(0)
        }
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), CommandLine.arguments.count > i + 1 {
            MainActor.assumeIsolated { snapshot(CommandLine.arguments[i + 1]) }; exit(0)
        }
        UnderduckApp.main()
    }
    /// Draws every panel state with sample data to PNGs in a folder, to check the layout.
    @MainActor static func snapshot(_ folder: String) {
        _ = NSApplication.shared
        func row(_ id: String, _ n: String, _ v: Double, _ playing: Bool, muted: Bool = false, ducked: Bool = false) -> MixerRow {
            MixerRow(id: id, name: n, setting: AppSetting(volume: v, muted: muted), playing: playing, processed: false, ducked: ducked)
        }
        func snap(call: Bool, muted: Bool = false) -> MixerSnapshot {
            var s = MixerSnapshot(device: "AirPods Pro", rows: [
                row("com.hnc.Discord", "Discord", 1, call),
                row("com.google.Chrome", "Google Chrome", 0.6, true, muted: muted, ducked: call),
                row("com.spotify.client", "Spotify", 0.8, true, ducked: call),
                row("us.zoom.xos", "zoom.us", 1, false, ducked: call),
            ], caller: call ? "Discord" : nil)
            s.callChoices = s.rows.map { CallChoice(id: $0.id, name: $0.name, exempt: $0.id == "com.spotify.client") }
            s.callerID = call ? "com.hnc.Discord" : nil
            s.outputID = "a"
            s.outputs = [OutputDevice(id: "a", name: "AirPods Pro", symbol: "headphones"), OutputDevice(id: "b", name: "MacBook Pro Speakers", symbol: "laptopcomputer")]
            return s
        }
        let idle = idleCost(snap(call: false))   // first, before the other test windows add work
        // SwiftUI only describes itself to VoiceOver when an assistive app is present, so say one is.
        NSApplication.shared.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        let minimal = Model(preview: snap(call: false))
        minimal.appearance = MixerAppearance(theme: .dark, surface: .solid, accent: .graphite)
        let accessible = Model(preview: snap(call: false))
        accessible.appearance = MixerAppearance(surface: .solid, highContrast: true, slider: .filled, meters: .mono, size: .large)
        let compact = Model(preview: snap(call: true))
        compact.appearance = MixerAppearance(surface: .glass, accent: .custom, slider: .filled, meters: .colorful, size: .compact)
        let guarded = Model(preview: snap(call: false))
        guarded.snap.preferences.hidden = ["us.zoom.xos"]
        guarded.snap.preferences.protected = ["com.spotify.client"]
        guarded.snap.device = "MacBook Pro Speakers"
        guarded.snap.protecting = true
        let editing = Model(preview: snap(call: false, muted: true))
        editing.editing = "com.google.Chrome"
        let states: [(String, Model, Panel.Page, Bool)] = [
            ("editor", editing, .mixer, false), ("fallback", guarded, .mixer, false),
            ("hidden", guarded, .hidden, false), ("protection", guarded, .protection, false),
            ("reset", guarded, .reset("a", "MacBook Pro Speakers"), false),
            ("solo", Model(preview: { var s = snap(call: false); s.controls.pins = ["com.spotify.client", "us.zoom.xos"]; s.controls.solo = "com.spotify.client"; return s }()), .mixer, false),
            ("minimal", minimal, .mixer, false),
            ("accessible", accessible, .mixer, false), ("compact", compact, .mixer, false),
            ("custom", compact, .appearance, false),
            ("appearance", Model(preview: snap(call: false)), .appearance, false),
            ("listening", Model(preview: snap(call: false)), .mixer, false), ("outputs", Model(preview: snap(call: false, muted: true)), .mixer, true),
            ("call", Model(preview: snap(call: true)), .mixer, false), ("settings", Model(preview: snap(call: false)), .settings, false),
            ("call-apps", Model(preview: snap(call: false)), .callApps, false),
            ("quiet", Model(preview: { var s = snap(call: false); for i in s.rows.indices { s.rows[i].playing = false }; return s }()), .mixer, false),
            ("contrast", { let m = Model(preview: snap(call: true)); m.appearance = MixerAppearance(highContrast: true); return m }(), .mixer, false),
            ("welcome", { let m = Model(preview: MixerSnapshot(), access: nil); m.firstRun = true; return m }(), .mixer, false),
            ("filled", { let m = Model(preview: snap(call: true)); m.appearance = MixerAppearance(slider: .filled); return m }(), .mixer, false),
            ("large", { let m = Model(preview: snap(call: false)); m.appearance = MixerAppearance(accent: .pink, meters: .dot, size: .large); return m }(), .mixer, false),
            ("small", { let m = Model(preview: snap(call: true)); m.appearance = MixerAppearance(accent: .orange, size: .compact); return m }(), .mixer, false),
            ("empty", Model(preview: { var s = snap(call: false); s.rows = []; return s }()), .mixer, false),
            ("denied", Model(preview: MixerSnapshot(), access: .denied), .mixer, false),
            ("no-output", Model(preview: MixerSnapshot(), access: .noOutput), .mixer, false),
            ("broken", Model(preview: MixerSnapshot(), access: .broken), .mixer, false),
            ("errors", Model(preview: { var s = snap(call: false); s.rows[1].error = "x"; s.outputProblem = "MacBook Pro Speakers"; return s }()), .mixer, false),
        ]
        for (name, scale) in [("menu-1x", 1), ("menu-8x", 8)] {
            let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 18 * scale, pixelsHigh: 18 * scale, bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
            MenuIcon.duck.draw(in: NSRect(x: 0, y: 0, width: 18 * scale, height: 18 * scale))
            NSGraphicsContext.restoreGraphicsState()
            try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
        }
        var spoken = ["SAVED LOOKS", savedLooks(), "\nKEYBOARD", keyboard(snap(call: false), folder), "\nSCROLLING", scrolling(snap(call: false, muted: true)), "\nCPU, with two apps playing", idle]
        for dark in [true, false] {
            for (name, m, page, open) in states {
                let v = NSHostingView(rootView: Panel(model: m, page: page, outputsOpen: open).background(Color(nsColor: .windowBackgroundColor)))
                v.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let w = NSWindow(contentRect: NSRect(origin: .zero, size: v.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
                w.appearance = v.appearance
                w.contentView = v
                v.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.2))
                if dark { spoken.append("\n\(name)"); describe(v, 1, &spoken) }
                guard let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
                v.cacheDisplay(in: v.bounds, to: r)
                try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(name)-\(dark ? "dark" : "light").png"))
            }
        }
        try? spoken.joined(separator: "\n").write(toFile: "\(folder)/voiceover.txt", atomically: true, encoding: .utf8)
    }
    /// Looks saved by 0.2.5: its defaults move to the new ones, and real choices stay.
    static func savedLooks() -> String {
        let old = [("defaults", "Underduck Blue", "Filled", "Activity dot"), ("choices", "Custom", "Traditional", "Colorful")]
        return old.map { name, accent, slider, meters in
            let json = #"{"theme":"Dark","surface":"Solid","accent":"\#(accent)","hue":0.2,"highContrast":true,"slider":"\#(slider)","meters":"\#(meters)","size":"Large"}"#
            guard let look = try? JSONDecoder().decode(MixerAppearance.self, from: Data(json.utf8)),
                  let again = try? JSONDecoder().decode(MixerAppearance.self, from: JSONEncoder().encode(look)) else { return "  \(name): FAILED" }
            var blue = look; blue.accent = .blue; blue.slider = .filled; blue.meters = .dot
            let kept = (try? JSONDecoder().decode(MixerAppearance.self, from: JSONEncoder().encode(blue))) == blue
            return "  \(name): \(look.theme.rawValue), \(look.surface.rawValue), \(look.accent.rawValue), hue \(look.hue), contrast \(look.highContrast), \(look.slider.rawValue), \(look.meters.rawValue), \(look.size.rawValue). "
                + (again == look && kept ? "New choices stay." : "NEW CHOICES CHANGE")
        }.joined(separator: "\n")
    }
    /// The panel should cost nothing while closed. Shows it for a few seconds in the corner of the screen.
    @MainActor static func idleCost(_ s: MixerSnapshot) -> String {
        let v = NSHostingView(rootView: Panel(model: Model(preview: s)))
        let w = NSWindow(contentRect: NSRect(origin: NSPoint(x: 20, y: 120), size: v.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
        w.contentView = v; w.level = .floating
        // Needs a real event loop: before launch, macOS doesn't pace animations or report what is visible.
        var open = 0.0, closed = 0.0, at = 0.0, seen = false
        NSApp.setActivationPolicy(.accessory)
        let steps: [(Double, () -> Void)] = [
            (0, { w.orderFrontRegardless() }), (1.5, { at = Probe.usage().cpu }), (4.5, { open = (Probe.usage().cpu - at) / 3 * 100; seen = w.occlusionState.contains(.visible); w.orderOut(nil) }),
            (6, { at = Probe.usage().cpu }), (9, {
                closed = (Probe.usage().cpu - at) / 3 * 100
                NSApp.stop(nil)
                NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)
                    .map { NSApp.postEvent($0, atStart: true) }
            }),
        ]
        for (t, f) in steps { DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f) }
        NSApp.run()
        return String(format: "  open %.1f%%, closed %.1f%%", open, closed) + (seen ? "" : " (the screen is off, so open counts as closed)")
    }
    /// Works the panel with key presses alone, in a window of our own.
    @MainActor static func keyboard(_ s: MixerSnapshot, _ folder: String) -> String {
        final class KeyWindow: NSWindow { override var canBecomeKey: Bool { true }; override var isKeyWindow: Bool { true } }
        let m = Model(preview: s), v = NSHostingView(rootView: Panel(model: m))
        let w = KeyWindow(contentRect: NSRect(x: -5000, y: -5000, width: 320, height: v.fittingSize.height), styleMask: .borderless, backing: .buffered, defer: false)
        w.contentView = v; w.orderFrontRegardless()
        func press(_ code: UInt16, _ chars: String) {
            for t in [NSEvent.EventType.keyDown, .keyUp] {
                NSEvent.keyEvent(with: t, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                                 characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code).map {
                                     NSApp.sendEvent($0)   // for what watches the app's events; it has no active window to pass keys on to
                                     w.sendEvent($0)
                                 }
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        func now() -> String { m.snap.rows.map { "\($0.name) \(Int(($0.setting.volume * 100).rounded()))%\($0.setting.muted ? " muted" : "")" }.joined(separator: ", ") }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        var out = ["  start: " + now()]
        // The focus outline should appear with the first key, not when the panel opens, and go away on a click.
        func picture(_ name: String) {
            guard let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: r)
            try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/focus-\(name).png"))
        }
        picture("1-opened")
        func arrow(_ c: Int) -> String { String(UnicodeScalar(c)!) }
        for (name, code, chars) in [("Left", 123, arrow(NSLeftArrowFunctionKey)), ("Tab", 48, "\t"), ("Left", 123, arrow(NSLeftArrowFunctionKey)), ("Up", 126, arrow(NSUpArrowFunctionKey)), ("Home", 115, arrow(NSHomeFunctionKey)),
                                    ("End", 119, arrow(NSEndFunctionKey)), ("Space", 49, " "), ("M", 46, "m"), ("Tab", 48, "\t"), ("Left", 123, arrow(NSLeftArrowFunctionKey))] as [(String, UInt16, String)] {
            press(code, chars); out.append("  \(name): " + now())
        }
        picture("2-key")
        NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 160, y: 4), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1).map { NSApp.sendEvent($0) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        picture("3-click")
        out.append("EXACT ENTRY")
        for style in [MixerAppearance.SliderStyle.slim, .filled] {
            m.appearance.slider = style
            m.snap.rows[1].setting = AppSetting(volume: 0.55, muted: true)
            for (digits, key) in [("101", UInt16(36)), ("24", 53), ("37", 36)] {
                m.editing = "com.google.Chrome"
                RunLoop.main.run(until: Date().addingTimeInterval(0.2))
                if let field = w.firstResponder as? NSTextView {
                    field.selectAll(nil)
                    field.insertText(digits, replacementRange: field.selectedRange())
                    press(key, key == 36 ? "\r" : "\u{1b}")
                    out.append("  \(style) \(digits) \(key == 36 ? "Return" : "Escape"): " + now() + (m.editing == nil ? " closed" : " editing"))
                } else { out.append("  Editor did not receive focus") }
                m.editing = nil
                RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            }
        }
        w.orderOut(nil)
        return out.joined(separator: "\n")
    }
    /// Sends scroll events to a window of our own. The real pointer and the Mac's volume are left alone.
    @MainActor static func scrolling(_ s: MixerSnapshot) -> String {
        /// A made-up event can't carry its place in the window, so say it here.
        final class Scroll: NSEvent {
            var at = NSPoint.zero, lines = 0.0, target: NSWindow?
            override var type: NSEvent.EventType { .scrollWheel }
            override var window: NSWindow? { target }
            override var windowNumber: Int { target?.windowNumber ?? 0 }
            override var locationInWindow: NSPoint { at }
            override var scrollingDeltaX: CGFloat { 0 }
            override var scrollingDeltaY: CGFloat { lines }
            override var hasPreciseScrollingDeltas: Bool { false }
            override var isDirectionInvertedFromDevice: Bool { false }
            override var momentumPhase: NSEvent.Phase { [] }
        }
        let m = Model(preview: s), v = NSHostingView(rootView: Panel(model: m))
        /// Counts scrolls the rows let through. macOS itself can't handle made-up ones.
        final class Sink: NSWindow {
            var passed = 0
            override func sendEvent(_ e: NSEvent) { if e is Scroll { passed += 1 } else { super.sendEvent(e) } }
        }
        let w = Sink(contentRect: NSRect(x: 100, y: 100, width: 320, height: v.fittingSize.height), styleMask: .borderless, backing: .buffered, defer: false)
        w.contentView = v; w.alphaValue = 0; w.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        func catchers(_ v: NSView) -> [NSView] { (v is ScrollCatcher.Catcher ? [v] : []) + v.subviews.flatMap(catchers) }
        let rows = catchers(v).sorted { $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY }
        func now() -> String { m.snap.rows.map { "\($0.name) \(Int(($0.setting.volume * 100).rounded()))%\($0.setting.muted ? " muted" : "")" }.joined(separator: ", ") }
        var out = ["  start (\(rows.count) rows): " + now()]
        func scroll(_ name: String, _ point: NSPoint, _ lines: Double, times: Int = 1) {
            for _ in 0..<times {
                let e = Scroll(); e.at = point; e.lines = lines; e.target = w
                NSApp.sendEvent(e)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            out.append("  \(name): " + now())
        }
        for (i, r) in rows.prefix(2).enumerated() {
            let p = r.convert(NSPoint(x: r.bounds.midX, y: r.bounds.midY), to: nil)
            scroll("row \(i + 1) down 3", p, -1, times: 3); scroll("row \(i + 1) up 1", p, 1)
        }
        scroll("outside the rows", NSPoint(x: 160, y: 2), 1, times: 3)
        out.append("  let through: \(w.passed) of 3 outside, none from the rows")
        w.orderOut(nil)
        return out.joined(separator: "\n")
    }
    /// What VoiceOver finds, in order. SwiftUI's elements only answer when asked by name.
    @MainActor static func describe(_ e: NSObject, _ depth: Int, _ out: inout [String]) {
        func ask(_ name: String) -> Any? { e.responds(to: NSSelectorFromString(name)) ? e.value(forKey: name) : nil }
        let role = ask("accessibilityRole") as? String ?? "?"
        let parts = ["accessibilityLabel", "accessibilityTitle", "accessibilityValueDescription", "accessibilityValue", "accessibilityHelp"]
            .compactMap { ask($0).map { "\($0)" } }.filter { !$0.isEmpty }
        if !parts.isEmpty { out.append(String(repeating: "  ", count: depth) + role + ": " + parts.joined(separator: " | ")) }
        for c in ask("accessibilityChildren") as? [NSObject] ?? [] { describe(c, depth + (parts.isEmpty ? 0 : 1), &out) }
    }
}

@MainActor final class MeterLevels: ObservableObject {
    @Published var values: [String: Double] = [:]
}

@MainActor final class Model: ObservableObject {
    @Published var snap = MixerSnapshot()
    @Published var access: Permission.Access?   // nil while checking
    @Published var duck = UserDefaults.standard.object(forKey: "duck") as? Bool ?? true { didSet { push() } }
    @Published var level = UserDefaults.standard.object(forKey: "duckLevel") as? Double ?? 0.3 { didSet { push() } }
    private let mixer = Mixer(), preview: Bool
    @Published var appearance = MixerAppearance() {
        didSet {
            if !preview, let data = try? JSONEncoder().encode(appearance) {
                UserDefaults.standard.set(data, forKey: MixerAppearance.key)
            }
        }
    }
    /// Nothing has been saved yet, so this is the first time it has been opened.
    var firstRun = false
    let updates: Updates
    let meters = MeterLevels()
    private var metering = false
    func setMetering(_ enabled: Bool) {
        guard !preview, enabled != metering else { return }
        metering = enabled
        mixer.setMetering(enabled)
        if !enabled { meters.values = [:] }
    }
    init(preview: MixerSnapshot, access: Permission.Access? = .ok) {
        updates = Updates(preview: true)
        self.preview = true; snap = preview; self.access = access
        for row in preview.rows where row.playing {
            let gain = GainPolicy.gain(row.setting, ducked: row.ducked, duckLevel: level)
            meters.values[row.id] = MeterScale.level(0.48 * gain, previous: 0)
        }
    }
    init() {
        updates = Updates(preview: false)
        preview = false
        appearance = MixerAppearance.load()
        firstRun = UserDefaults.standard.object(forKey: "known") == nil
        mixer.onLevels = { [weak self] values in
            MainActor.assumeIsolated {
                guard let self, self.metering else { return }
                self.meters.values = values
            }
        }
        mixer.onChange = { [weak self] s in MainActor.assumeIsolated { self?.snap = s } }
        checkPermission()
        watchMenuBar()
        if UserDefaults.standard.bool(forKey: "mixerShortcut") { setShortcut(true) }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [mixer] _ in mixer.wake() }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [mixer] _ in mixer.shutDown() }
    }
    func checkPermission() {
        if preview { return }
        access = nil
        Task.detached { [mixer] in
            let result = Permission.check()
            // Without permission a tap would silence apps, so the mixer only starts once it is proven to work.
            if result == .ok { mixer.start() }
            await MainActor.run { self.access = result }
        }
    }
    func set(_ row: MixerRow, _ f: (inout AppSetting) -> Void) {
        guard let i = snap.rows.firstIndex(where: { $0.id == row.id }) else { return }
        f(&snap.rows[i].setting)
        if !preview { mixer.set(row.id, snap.rows[i].setting, on: snap.outputID) }
    }
    private let shortcut = MixerShortcut()
    @Published private(set) var shortcutOn = false
    @Published private(set) var shortcutProblem = false
    func setShortcut(_ on: Bool) {
        guard !preview else { return }
        shortcutProblem = !shortcut.enable(on)
        shortcutOn = on && !shortcutProblem
        UserDefaults.standard.set(shortcutOn, forKey: "mixerShortcut")
    }
    func pin(_ id: String, _ on: Bool) { if !preview { mixer.setPinned(id, on) } }
    func solo(_ id: String?) { if !preview { mixer.setSolo(id) } }
    @Published var editing: String?
    func preference(_ key: WritableKeyPath<AppPreferences, Set<String>>, _ id: String, _ on: Bool) {
        if !preview { mixer.setPreference(key, id: id, on: on) }
        else if on { snap.preferences[keyPath: key].insert(id) }
        else { snap.preferences[keyPath: key].remove(id) }
    }
    func resetVolumes(on id: String) {
        guard id == snap.outputID else { return }
        if !preview { mixer.resetVolumes(on: id) }
        else { for i in snap.rows.indices { snap.rows[i].setting = AppSetting() } }
    }
    func restoreSpeakers() {
        if preview { snap.protecting = false } else { mixer.restoreSpeakers() }
    }
    func setExempt(_ id: String, _ on: Bool) {
        guard let i = snap.callChoices.firstIndex(where: { $0.id == id }) else { return }
        snap.callChoices[i].exempt = on
        if !preview { mixer.setExempt(id, on) }
    }
    /// The Mac's volume, shown beside the duck for a moment after scrolling over it.
    @Published var outputLevel: String?
    private var hideLevel: Task<Void, Never>?, scrollMonitor: Any?
    private func watchMenuBar() {
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
            // The only window we have in the menu bar is the duck's own.
            guard let w = e.window, w.level == .statusBar, w.className.contains("StatusBar") else { return e }
            if let change = VolumeScroll.change(e), change != 0 { MainActor.assumeIsolated { self?.scrollOutput(change) } }
            return nil
        }
    }
    private func scrollOutput(_ change: Double) {
        mixer.scrollOutput(change) { [weak self] level in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.outputLevel = level.map { "\(Int(($0 * 100).rounded()))%" } ?? "No volume control"
                self.hideLevel?.cancel()
                self.hideLevel = Task { try? await Task.sleep(for: .seconds(1.2)); if !Task.isCancelled { self.outputLevel = nil } }
            }
        }
    }
    func setOutput(_ id: String) { mixer.setOutput(id) }
    func setRestored(_ on: Bool) { snap.restored = on; mixer.setRestored(on) }
    private func push() { if !preview { mixer.setDucking(enabled: duck, level: level) } }
}

struct UnderduckApp: App {
    @StateObject private var model = Model()
    var body: some Scene {
        MenuBarExtra { Panel(model: model) } label: {
            HStack { Image(nsImage: MenuIcon.duck).accessibilityLabel("Underduck"); if let level = model.outputLevel { Text(level).monospacedDigit() } }
        }
            .menuBarExtraStyle(.window)
    }
}
