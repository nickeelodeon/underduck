import AppKit
import AudioEngine
import MixerCore
import ServiceManagement
import SwiftUI

struct Panel: View {
    enum Page { case mixer, settings }
    @ObservedObject var model: Model
    @State var page = Page.mixer
    @State var outputsOpen = false
    @State private var visible = false
    private var needsMeters: Bool {
        visible && page == .mixer && model.access == .ok && model.snap.rows.contains { $0.playing && !$0.setting.muted }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch (model.access, page) {
            case (nil, _): HStack { ProgressView().controlSize(.small); Text("Checking audio access…") }.padding(6)
            case (.ok?, .mixer): mixer
            case (.ok?, .settings): SettingsPage(model: model) { page = .mixer }
            case (let problem?, _): Problem(model: model, access: problem)
            }
        }
        .font(.system(size: 13))
        .padding(12).frame(width: 320)
        .background(Visibility(visible: $visible))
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
        if let c = s.caller { CallBanner(app: c, model: model) }
        if playing.isEmpty {
            Text(quiet.isEmpty ? "Play something and its app will appear here." : "Nothing is playing")
                .foregroundStyle(.secondary).padding(.horizontal, 4).padding(.vertical, 6)
        }
        ForEach(playing) { AppRow(row: $0, model: model) }
        if !quiet.isEmpty {
            Text("Not playing").fontWeight(.medium).foregroundStyle(.secondary).padding(.horizontal, 4).padding(.top, 4)
                .accessibilityAddTraits(.isHeader)
            ForEach(quiet) { AppRow(row: $0, model: model) }
        }
        HStack {
            Button("Settings") { page = .settings }
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
        }
        .buttonStyle(.plain).foregroundStyle(.secondary).padding(.horizontal, 4).padding(.top, 4)
    }
}

/// The rounded bar every row is drawn on. `set` is the chosen level; `now` is what is heard at the moment.
private struct Bar: View {
    var now: Double, set: Double?
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Rectangle().fill(.primary.opacity(0.09))
                if let set {
                    Rectangle().fill(scheme == .dark ? .white.opacity(0.07) : .white.opacity(0.35)).frame(width: g.size.width * set)
                }
                Rectangle().fill(scheme == .dark ? .white.opacity(0.24) : .white.opacity(0.95)).frame(width: g.size.width * now)
                if let set {
                    UnevenRoundedRectangle(topLeadingRadius: 1.5, topTrailingRadius: 1.5).fill(.primary.opacity(0.55))
                        .frame(width: 3, height: 9)
                        .offset(x: min(max(g.size.width * set - 3, 14), g.size.width - 17))
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
        }
        .clipShape(.rect(cornerRadius: 14, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5) }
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

/// Drag anywhere to set a value. With the keyboard: arrows for 5%, Home and End for 0 and 100%, Space or M to mute.
private struct DragToSet: ViewModifier {
    let label: String, spoken: String, value: Double, set: (Double) -> Void
    var mute: (() -> Void)?
    @FocusState private var focused: Bool
    func body(content: Content) -> some View {
        GeometryReader { g in
            content.contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged { set(min(max($0.location.x / g.size.width, 0), 1)) })
        }
        .frame(height: 46)
        .focusable(interactions: .edit).focused($focused).focusEffectDisabled()
        .overlay { if focused { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2) } }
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
                        if row.playing && !row.setting.muted && row.error == nil {
                            LiveMeter(id: row.id, meters: model.meters)
                        }
                        Text(row.setting.muted ? "Muted" : percent(now))
                            .font(.system(size: 13, weight: .medium)).monospacedDigit()
                            .frame(minWidth: 39, alignment: .trailing)
                    }
                    .font(.system(size: 14, weight: .medium))
                    .padding(.leading, 50).padding(.trailing, 13)
                }
                .modifier(DragToSet(label: "\(row.name) volume", spoken: spoken(lowered, now), value: row.setting.volume,
                                    set: { v in model.set(row) { $0.volume = v; $0.muted = false } }, mute: { model.set(row) { $0.muted.toggle() } }))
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
        .frame(width: 34, height: 34)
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
            Canvas { context, _ in
                for i in 0..<12 {
                    let lit = Double(i) < level * 12
                    let color: Color = i == 11 ? .red : i >= 9 ? .orange : .green
                    let rect = CGRect(x: i * 4, y: 0, width: 3, height: 11)
                    context.fill(Path(roundedRect: rect, cornerRadius: 1.5),
                                 with: .color(lit ? color : .primary.opacity(0.16)))
                }
            }
            .frame(width: 47, height: 11)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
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
    let back: () -> Void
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
        option("Lower other apps during calls", $model.duck)
        if model.duck {
            ZStack {
                Bar(now: model.level, set: nil)
                HStack { Text("Lower them to"); Spacer(); Text(percent(model.level)).monospacedDigit() }
                    .font(.system(size: 14, weight: .medium)).padding(.horizontal, 13)
            }
            .modifier(DragToSet(label: "Volume of other apps during calls", spoken: percent(model.level), value: model.level) { model.level = $0 })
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
    }
    private func option(_ title: String, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on) { Text(title).font(.system(size: 14, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading) }
            .toggleStyle(.switch).tint(.green)
            .accessibilityElement(children: .combine)
            .padding(.horizontal, 13).frame(height: 46)
            .background(.primary.opacity(0.09), in: .rect(cornerRadius: 14, style: .continuous))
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
