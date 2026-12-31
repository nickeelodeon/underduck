import AppKit
import AudioEngine
import MixerCore
import ServiceManagement
import SwiftUI

struct Panel: View {
    enum Page { case mixer, settings, appearance, callApps }
    @ObservedObject var model: Model
    @State var page = Page.mixer
    @State var outputsOpen = false
    @State private var visible = false
    @State private var keyboard = false
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.colorSchemeContrast) private var contrast
    private var look: MixerAppearance {
        var result = model.appearance
        if contrast == .increased { result.highContrast = true }
        return result
    }
    private var needsMeters: Bool {
        visible && look.meters != .hidden && page == .mixer && model.access == .ok && model.snap.rows.contains { $0.playing && !$0.setting.muted }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch (model.access, page) {
            case (nil, _): HStack { ProgressView().controlSize(.small); Text("Checking audio access…") }.padding(6)
            case (.ok?, .mixer): mixer
            case (.ok?, .settings): SettingsPage(model: model, appearance: { page = .appearance }, callApps: { page = .callApps }) { page = .mixer }
            case (.ok?, .appearance): AppearancePage(look: $model.appearance) { page = .settings }
            case (.ok?, .callApps): CallAppsPage(model: model) { page = .settings }
            case (let problem?, _): Problem(model: model, access: problem)
            }
        }
        .font(.system(size: look.font - 1))
        .padding(12).frame(width: look.width)
        .background(MixerBackdrop())
        .environment(\.mixerAppearance, look)
        .environment(\.colorScheme, look.theme == .system ? systemScheme : look.theme == .dark ? .dark : .light)
        .background(Visibility(visible: $visible))
        .background(KeyboardWatcher(active: $keyboard)).environment(\.keyboardInUse, keyboard)
        .onChange(of: visible) { _, shown in if !shown { keyboard = false } }
        .onChange(of: needsMeters) { _, enabled in model.setMetering(enabled) }
        .onDisappear { model.setMetering(false) }
        // These can fix themselves, for example once headphones connect. (Not for denied: checking hides the steps.)
        .onAppear {
            model.setMetering(needsMeters)
            if model.access == .noOutput || model.access == .broken { model.checkPermission() }
        }
    }

    @ViewBuilder private var mixer: some View {
        let s = model.snap
        // The call comes first, then apps by name, so rows don't jump around.
        let playing = s.rows.filter { $0.playing || $0.id == s.callerID }.sorted { a, b in a.id == s.callerID && b.id != s.callerID }
        let quiet = s.rows.filter { r in !playing.contains { $0.id == r.id } }

        OutputPicker(model: model, open: $outputsOpen)
        if let o = s.outputProblem { Warning("Couldn’t switch to \(o). Check that it’s connected.") }
        if let c = s.caller { CallBanner(app: c, model: model).padding(.bottom, look.size == .compact ? 1 : 4) }
        if playing.isEmpty && quiet.isEmpty {
            Text("Play something and its app will appear here.")
                .foregroundStyle(Color.primary.opacity(look.highContrast ? 1 : 0.8)).padding(.horizontal, 4).padding(.vertical, 6)
        }
        if !playing.isEmpty { rows(playing) }
        if !quiet.isEmpty {
            // One heading is enough: it says "Nothing is playing" when these are the only apps.
            VStack(alignment: .leading, spacing: 8) {
                Text(playing.isEmpty ? "Nothing is playing" : "Not playing").fontWeight(.medium)
                    .foregroundStyle(Color.primary.opacity(look.highContrast ? 1 : 0.8)).padding(.horizontal, 4)
                    .accessibilityAddTraits(.isHeader)
                rows(quiet)
            }
            .padding(.top, playing.isEmpty ? 0 : 10)
        }
        HStack {
            Button("Settings") { page = .settings }
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
        }
        .buttonStyle(.plain).foregroundStyle(Color.primary.opacity(look.highContrast ? 1 : 0.8)).padding(.horizontal, 4).padding(.top, 8)
    }
    private func rows(_ list: [MixerRow]) -> some View {
        VStack(spacing: look.size == .compact ? 9 : 12) { ForEach(list) { AppRow(row: $0, model: model) } }
    }
}

/// The rounded bar every row is drawn on. `set` is the chosen level; `now` is what is heard at the moment.
struct Bar: View {
    var now: Double, set: Double?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.mixerAppearance) private var look
    var body: some View {
        let ink = Color.primary
        let traditional = look.slider == .traditional
        let base = scheme == .dark ? Color(white: 0.17) : Color.white
        GeometryReader { g in
            let width = g.size.width
            ZStack(alignment: .leading) {
                base.opacity(look.highContrast ? 1 : 0.91)
                if !traditional {
                    if let set { look.tint.opacity(0.1).frame(width: width * set) }
                    look.tint.opacity(look.highContrast ? 0.38 : 0.28).frame(width: width * now)
                }
                // The fill alone shows the level. High contrast adds a line below, for people who can't see the fill well.
                let inset: CGFloat = traditional ? 14 : 0
                let track = width - 2 * inset
                ZStack(alignment: .leading) {
                    if traditional || look.highContrast {
                        Capsule().fill(ink.opacity(traditional ? 0.35 : 0.08)).frame(height: traditional ? 4 : 3)
                        Capsule().fill(look.tint).frame(width: track * now, height: traditional ? 4 : 3)
                    }
                    if let set {
                        Capsule().fill(ink).frame(width: 3, height: 8).offset(x: min(max((track - 3) * set, 11), track - 14))
                    }
                    if traditional {
                        Circle().fill(base).overlay(Circle().strokeBorder(ink, lineWidth: 1.5))
                            .frame(width: 11, height: 11).offset(x: track * now - 5.5)
                    }
                }
                .frame(width: track, height: traditional ? 4 : 3, alignment: .leading)
                .padding(.horizontal, inset).padding(.bottom, traditional ? 8 : 0)
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .clipShape(.rect(cornerRadius: 12, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(ink.opacity(look.highContrast ? 0.82 : 0.32), lineWidth: look.highContrast ? 1.5 : 0.8) }
    }
}

private struct Warning: View {
    let text: String
    @Environment(\.colorScheme) private var scheme
    init(_ text: String) { self.text = text }
    var body: some View {
        // Plain orange is too faint to read on a light panel.
        Text(text).font(.system(size: 11.5)).foregroundStyle(scheme == .dark ? .orange : Color(red: 0.66, green: 0.29, blue: 0)).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
    }
}

/// Drag anywhere or scroll to set a value. With the keyboard: arrows for 5%, Home and End for 0 and 100%, Space or M to mute.
struct DragToSet: ViewModifier {
    @Environment(\.mixerAppearance) private var look
    let label: String, spoken: String, value: Double, set: (Double) -> Void
    var muted = false, mute: (() -> Void)?
    @State private var scroll = VolumeScroll()
    @FocusState private var focused: Bool
    @Environment(\.keyboardInUse) private var keyboard
    func body(content: Content) -> some View {
        GeometryReader { g in
            content.contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged {
                    let inset: CGFloat = look.slider == .traditional ? 14 : 0
                    set(min(max(($0.location.x - inset) / max(1, g.size.width - 2 * inset), 0), 1))
                })
        }
        .frame(height: look.height)
        .background(ScrollCatcher { change in
            if muted && change < 0 { return }   // turning a muted app down shouldn't bring it back
            set(scroll.apply(change, to: value, now: ProcessInfo.processInfo.systemUptime))
        })
        .focusable(interactions: .edit).focused($focused).focusEffectDisabled()
        .overlay { if focused && keyboard { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2) } }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end], phases: [.down, .repeat]) { k in
            switch k.key {
            case .home: set(0)
            case .end: set(1)
            default: set(min(max(value + (k.key == .rightArrow || k.key == .upArrow ? 0.05 : -0.05), 0), 1))
            }
            return .handled
        }
        .onKeyPress(keys: [.space, "m"], phases: .down) { _ in
            guard let mute else { return .ignored }
            mute(); return .handled
        }
        .accessibilityRepresentation {
            Slider(value: Binding(get: { value }, set: set), in: 0...1) { Text(label) }.accessibilityValue(spoken)
        }
    }
}

private func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }

struct AppRow: View {
    @Environment(\.mixerAppearance) private var look
    let row: MixerRow
    @ObservedObject var model: Model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let lowered = row.ducked && row.playing
        let now = GainPolicy.heard(row.setting, ducked: lowered, duckLevel: model.level)
        VStack(alignment: .leading, spacing: 3) {
            ZStack(alignment: .leading) {
                ZStack {
                    Bar(now: now, set: lowered || row.setting.muted ? row.setting.volume : nil)
                    HStack(spacing: 8) {
                        Text(row.name).lineLimit(1)
                        Spacer(minLength: 0)
                        if look.meters != .hidden && row.playing && !row.setting.muted && row.error == nil {
                            LiveMeter(id: row.id, meters: model.meters)
                        }
                        Text(row.setting.muted ? "Muted" : percent(now))
                            .font(.system(size: look.font - 1, weight: .semibold)).monospacedDigit()
                            .frame(minWidth: 39, alignment: .trailing)
                    }
                    .font(.system(size: look.font, weight: .medium))
                    .padding(.bottom, look.slider == .traditional ? 11 : 0)
                    .padding(.leading, 50).padding(.trailing, 13)
                }
                .modifier(DragToSet(label: "\(row.name) volume", spoken: spoken(lowered, now), value: row.setting.volume,
                                    set: { v in model.set(row) { $0.volume = v; $0.muted = false } }, muted: row.setting.muted, mute: { model.set(row) { $0.muted.toggle() } }))
                Button { model.set(row) { $0.muted.toggle() } } label: { icon }
                    .buttonStyle(.plain).padding(.leading, 7)
                    .help(row.setting.muted ? "Unmute" : "Mute")
                    .accessibilityLabel(row.setting.muted ? "Unmute \(row.name)" : "Mute \(row.name)")
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: lowered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: row.setting.muted)
            if row.error != nil { Warning("Couldn’t change this app’s volume, so it’s playing normally. Trying again soon.") }
        }
    }
    private func spoken(_ lowered: Bool, _ now: Double) -> String {
        let set = percent(row.setting.volume)
        if row.setting.muted { return "Muted, set to \(set)" }
        return lowered ? "\(set), lowered to \(percent(now)) during the call" : set
    }
    private var icon: some View {
        Group {
            if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: row.id) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: u.path)).resizable()
            } else {
                Image(systemName: "app.fill").resizable().foregroundStyle(.secondary)
            }
        }
        .frame(width: min(34, look.height - (look.slider == .traditional ? 19 : 12)), height: min(34, look.height - (look.slider == .traditional ? 19 : 12)))
        .padding(.bottom, look.slider == .traditional ? 11 : 0)
        .grayscale(row.setting.muted ? 1 : 0).opacity(row.setting.muted ? 0.4 : 1)
        .overlay { if row.setting.muted { Image(systemName: "speaker.slash.fill").font(.system(size: 14, weight: .semibold)) } }
        .contentShape(.rect)
    }
}

/// Follows whether the panel can be seen. macOS keeps a closed menu bar panel alive, animations included.
private struct Visibility: NSViewRepresentable {
    @Binding var visible: Bool
    final class Watcher: NSView {
        var changed: ((Bool) -> Void)?
        private var token: NSObjectProtocol?
        override func viewDidMoveToWindow() {
            token.map(NotificationCenter.default.removeObserver); token = nil
            guard let window else { return }
            token = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.report() }
            }
            // Later, because SwiftUI doesn't allow changes while it is building the view.
            DispatchQueue.main.async { [weak self] in self?.report() }
        }
        private func report() { changed?(window?.occlusionState.contains(.visible) ?? false) }
        deinit { token.map(NotificationCenter.default.removeObserver) }
    }
    func makeNSView(context: Context) -> Watcher { let v = Watcher(); v.changed = { visible = $0 }; return v }
    func updateNSView(_ v: Watcher, context: Context) {}
}

/// The number beside the meter remains the slider setting, not a signal reading.
private struct LiveMeter: View {
    let id: String
    @ObservedObject var meters: MeterLevels

    var body: some View {
        if let level = meters.values[id] {
            MeterStrip(level: level)
        }
    }
}

struct MeterStrip: View {
    @Environment(\.mixerAppearance) private var look
    @Environment(\.colorScheme) private var scheme
    let level: Double
    var body: some View {
        Group {
            if look.meters == .dot {
                Circle().fill(level > 0 ? Color.primary : .clear)
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.65)))
                    .frame(width: 8, height: 8)
            } else {
                HStack(spacing: 1) {
                    ForEach(0..<12, id: \.self) { i in
                        let lit = Double(i) < level * 12
                        let active = look.meters == .colorful && !look.highContrast ? color(i) : Color.primary
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(lit ? active : Color.primary.opacity(look.highContrast ? 0.42 : 0.29))
                            .frame(width: 3, height: 11)
                    }
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
    private func color(_ i: Int) -> Color {
        if scheme == .dark { return i == 11 ? .red : i >= 9 ? .orange : .green }
        return i == 11 ? Color(red: 0.78, green: 0.08, blue: 0.1)
            : i >= 9 ? Color(red: 0.66, green: 0.32, blue: 0) : Color(red: 0, green: 0.42, blue: 0.24)
    }
}

private struct OutputPicker: View {
    @ObservedObject var model: Model
    @Binding var open: Bool
    var body: some View {
        let s = model.snap, current = s.outputs.first { $0.id == s.outputID }
        Button { open.toggle() } label: {
            HStack(spacing: 9) {
                Image(systemName: current?.symbol ?? "hifispeaker").frame(width: 20)
                Text(s.device).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Spacer()
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).rotationEffect(.degrees(open ? 180 : 0))
            }
            .padding(.horizontal, 4).padding(.vertical, 5).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Output: \(s.device)").accessibilityHint(open ? "Hides other outputs" : "Shows other outputs")
        if open {
            VStack(spacing: 0) {
                ForEach(s.outputs) { o in
                    Button { model.setOutput(o.id); open = false } label: {
                        HStack(spacing: 9) {
                            Image(systemName: o.symbol).frame(width: 20)
                            Text(o.name).lineLimit(1)
                            Spacer()
                            if o.id == s.outputID { Image(systemName: "checkmark").fontWeight(.semibold) }
                        }
                        .padding(.horizontal, 9).frame(height: 34).contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(o.id == s.outputID ? .isSelected : [])
                }
            }
            .padding(3).background(.primary.opacity(0.09), in: .rect(cornerRadius: 14, style: .continuous))
        }
    }
}

private struct CallBanner: View {
    let app: String
    @ObservedObject var model: Model
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text("On a call in \(app)").fontWeight(.semibold)
                Text(model.duck && !model.snap.restored ? "Other apps are quieter" : "Other apps are at their normal level")
            }
            .accessibilityElement(children: .combine)
            Spacer()
            if model.duck {
                Button { model.setRestored(!model.snap.restored) } label: {
                    Text(model.snap.restored ? "Lower" : "Restore").fontWeight(.semibold)
                        .padding(.horizontal, 10).frame(height: 26).background(.white.opacity(0.2), in: .rect(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.snap.restored ? "Lower other apps again" : "Restore other apps")
            }
        }
        .foregroundStyle(.white).padding(.leading, 13).padding(.trailing, 11).padding(.vertical, 9)
        .background(Color(red: 0.12, green: 0.5, blue: 0.26), in: .rect(cornerRadius: 14, style: .continuous))
    }
}

private struct SettingsPage: View {
    @ObservedObject var model: Model
    let appearance: () -> Void, callApps: () -> Void
    let back: () -> Void
    private var exempt: Int { model.snap.callChoices.filter(\.exempt).count }
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @State private var loginProblem = false

    var body: some View {
        Button(action: back) {
            HStack(spacing: 9) {
                Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                Text("Settings").font(.system(size: 15, weight: .semibold))
                Spacer()
            }
            .padding(.horizontal, 4).padding(.vertical, 5).contentShape(.rect)
        }
        .buttonStyle(.plain).keyboardShortcut(.cancelAction).accessibilityLabel("Back")
        Button(action: appearance) {
            HStack {
                Label("Appearance", systemImage: "paintpalette")
                Spacer()
                Image(systemName: "chevron.right")
            }.padding(.horizontal, 13).frame(height: 42)
                .background(.primary.opacity(0.09), in: .rect(cornerRadius: 14))
        }.buttonStyle(.plain)
        option("Lower other apps during calls", $model.duck)
        if model.duck {
            ZStack {
                Bar(now: model.level, set: nil)
                HStack { Text("Lower them to"); Spacer(); Text(percent(model.level)).monospacedDigit() }
                    .padding(.bottom, model.appearance.slider == .traditional ? 11 : 0)
                    .font(.system(size: 14, weight: .medium)).padding(.horizontal, 13)
            }
            .modifier(DragToSet(label: "Volume of other apps during calls", spoken: percent(model.level), value: model.level) { model.level = $0 })
            Button(action: callApps) {
                HStack {
                    Text("Apps that stay at normal volume")
                    Spacer()
                    Text(exempt == 0 ? "None" : "\(exempt)").monospacedDigit().opacity(0.8)
                    Image(systemName: "chevron.right")
                }.font(.system(size: 14, weight: .medium)).padding(.horizontal, 13).frame(height: 46).contentShape(.rect)
                    .background(.primary.opacity(0.09), in: .rect(cornerRadius: 14, style: .continuous))
            }.buttonStyle(.plain)
        }
        option("Open at login", Binding(get: { atLogin }, set: { on in
            do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; loginProblem = false } catch { loginProblem = true }
            atLogin = SMAppService.mainApp.status == .enabled
            if on && !atLogin { loginProblem = true }   // waiting for approval in System Settings
        }))
        if loginProblem {
            Warning("macOS didn’t allow this. Turn Underduck on under Login Items.")
            Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }.padding(.horizontal, 4)
        }
        UpdateControls(updates: model.updates)
    }
    private func option(_ title: String, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on) { Text(title).font(.system(size: 14, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading) }
            .toggleStyle(.switch).tint(.green)
            .accessibilityElement(children: .combine)
            .padding(.horizontal, 13).frame(height: 46)
            .background(.primary.opacity(0.09), in: .rect(cornerRadius: 14, style: .continuous))
    }
}

/// Which apps a call leaves alone.
private struct CallAppsPage: View {
    @ObservedObject var model: Model
    let back: () -> Void
    @Environment(\.mixerAppearance) private var look
    var body: some View {
        Button(action: back) {
            HStack(spacing: 9) {
                Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                Text("During calls").font(.system(size: 15, weight: .semibold))
                Spacer()
            }
            .padding(.horizontal, 4).padding(.vertical, 5).contentShape(.rect)
        }
        .buttonStyle(.plain).keyboardShortcut(.cancelAction).accessibilityLabel("Back to Settings")
        Text(model.snap.callChoices.isEmpty ? "Play something and its app will appear here." : "Turn on the apps that should stay at their normal volume.")
            .foregroundStyle(Color.primary.opacity(look.highContrast ? 1 : 0.8)).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
        let list = VStack(spacing: 6) {
            ForEach(model.snap.callChoices) { app in
                Toggle(isOn: Binding(get: { app.exempt }, set: { model.setExempt(app.id, $0) })) {
                    Text(app.name).lineLimit(1).font(.system(size: 14, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch).tint(.green)
                .accessibilityElement(children: .combine)
                .padding(.horizontal, 13).frame(height: 42)
                .background(.primary.opacity(0.09), in: .rect(cornerRadius: 14, style: .continuous))
            }
        }
        if model.snap.callChoices.count > 9 { ScrollView { list }.frame(height: 430) } else { list }
    }
}

/// Shown instead of the mixer when it can't run. Every app plays normally meanwhile.
private struct Problem: View {
    @ObservedObject var model: Model
    let access: Permission.Access
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text(advice).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                if access == .denied {
                    Button("Open Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                    }.buttonStyle(.borderedProminent)
                }
                Button("Check Again") { model.checkPermission() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            UpdateControls(updates: model.updates)
        }
        .padding(4)
    }
    private var title: String {
        switch access {
        case .noOutput: "No speakers or headphones found"
        case .broken: "Mac audio isn’t responding"
        default: "Underduck needs audio access"
        }
    }
    private var advice: String {
        switch access {
        case .noOutput: "Connect something to play sound through, then check again."
        case .broken: "Your apps are playing normally, but Underduck can’t change their volume. Try another output or reconnect your headphones, then check again. If that doesn’t help, restart your Mac."
        default: "Turn it on in System Settings › Privacy & Security › Screen & System Audio Recording. If it’s already on, turn it off and on again. Nothing is recorded or saved."
        }
    }
}
