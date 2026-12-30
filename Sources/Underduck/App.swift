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
            s.callerID = call ? "com.hnc.Discord" : nil
            s.outputID = "a"
            s.outputs = [OutputDevice(id: "a", name: "AirPods Pro", symbol: "headphones"), OutputDevice(id: "b", name: "MacBook Pro Speakers", symbol: "laptopcomputer")]
            return s
        }
        let states: [(String, Model, Panel.Page, Bool)] = [
            ("listening", Model(preview: snap(call: false)), .mixer, false), ("outputs", Model(preview: snap(call: false, muted: true)), .mixer, true),
            ("call", Model(preview: snap(call: true)), .mixer, false), ("settings", Model(preview: snap(call: false)), .settings, false),
            ("empty", Model(preview: { var s = snap(call: false); s.rows = []; return s }()), .mixer, false),
            ("denied", Model(preview: MixerSnapshot(), allowed: false), .mixer, false),
        ]
        for (name, scale) in [("menu-1x", 1), ("menu-8x", 8)] {
            let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 18 * scale, pixelsHigh: 18 * scale, bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
            MenuIcon.duck.draw(in: NSRect(x: 0, y: 0, width: 18 * scale, height: 18 * scale))
            NSGraphicsContext.restoreGraphicsState()
            try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
        }
        for dark in [true, false] {
            for (name, m, page, open) in states {
                let v = NSHostingView(rootView: Panel(model: m, page: page, outputsOpen: open).background(Color(nsColor: .windowBackgroundColor)))
                v.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let w = NSWindow(contentRect: NSRect(origin: .zero, size: v.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
                w.appearance = v.appearance
                w.contentView = v
                v.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.2))
                guard let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
                v.cacheDisplay(in: v.bounds, to: r)
                try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(name)-\(dark ? "dark" : "light").png"))
            }
        }
    }
}

@MainActor final class Model: ObservableObject {
    @Published var snap = MixerSnapshot()
    @Published var allowed: Bool?
    @Published var duck = UserDefaults.standard.object(forKey: "duck") as? Bool ?? true { didSet { push() } }
    @Published var level = UserDefaults.standard.object(forKey: "duckLevel") as? Double ?? 0.3 { didSet { push() } }
    private let mixer = Mixer()
    init(preview: MixerSnapshot, allowed: Bool = true) { snap = preview; self.allowed = allowed }
    init() {
        mixer.onChange = { [weak self] s in MainActor.assumeIsolated { self?.snap = s } }
        checkPermission()
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [mixer] _ in mixer.shutDown() }
    }
    func checkPermission() {
        allowed = nil
        Task.detached { [mixer] in
            let ok = Permission.works()
            // Without permission a tap would silence apps, so the mixer only starts once it is proven to work.
            if ok { mixer.start() }
            await MainActor.run { self.allowed = ok }
        }
    }
    func set(_ row: MixerRow, _ f: (inout AppSetting) -> Void) {
        guard let i = snap.rows.firstIndex(where: { $0.id == row.id }) else { return }
        f(&snap.rows[i].setting)
        mixer.set(row.id, snap.rows[i].setting)
    }
    func setOutput(_ id: String) { mixer.setOutput(id) }
    func setRestored(_ on: Bool) { snap.restored = on; mixer.setRestored(on) }
    private func push() { mixer.setDucking(enabled: duck, level: level) }
}

struct UnderduckApp: App {
    @StateObject private var model = Model()
    var body: some Scene {
        MenuBarExtra { Panel(model: model) } label: { Image(nsImage: MenuIcon.duck).accessibilityLabel("Underduck") }
            .menuBarExtraStyle(.window)
    }
}
