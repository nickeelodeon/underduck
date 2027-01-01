import AppKit
import AudioEngine
import MixerCore
import ServiceManagement
import SwiftUI

struct Panel: View {
    enum Page: Equatable { case mixer, settings, appearance, callApps, hidden, protection, reset(String, String) }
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
            case (nil, _):
                if model.firstRun {
                    Hello(title: "Welcome to Underduck", text: "If your Mac asks, choose Allow. That lets Underduck change each app’s volume. Nothing is recorded or saved.")
                } else {
                    HStack { ProgressView().controlSize(.small); Text("Checking audio access…") }.padding(6)
                }
            case (.ok?, .mixer): mixer
            case (.ok?, .settings): SettingsPage(model: model, appearance: { page = .appearance }, callApps: { page = .callApps }, navigate: { page = $0 }) { page = .mixer }
            case (.ok?, .appearance): AppearancePage(look: $model.appearance) { page = .settings }
            case (.ok?, .callApps): CallAppsPage(model: model) { page = .settings }
            case (.ok?, .hidden): AppList(model: model, hidden: true) { page = .settings }
            case (.ok?, .protection): AppList(model: model, hidden: false) { page = .settings }
            case (.ok?, .reset(let id, let name)):
                PageTitle("Reset All Volumes", hint: "Cancel", back: { page = .settings })
                if id == model.snap.outputID {
                    Text("Unmute every app and set it to 100% on " + name + "? This includes hidden and closed apps. Your Mac’s volume and other outputs won’t change.")
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Spacer()
                        Button("Cancel") { page = .settings }
                        Button("Reset All", role: .destructive) { model.resetVolumes(on: id); page = .mixer }
                    }
                } else {
                    Text("Output changed. No volumes were reset.")
                    Button("Back to Settings") { page = .settings }
                }
            case (let problem?, _): Problem(model: model, access: problem)
            }
        }
        .font(.system(size: look.font - 1))
        .padding(.horizontal, 14).padding(.vertical, 12).frame(width: look.width)
        .background(MixerBackdrop())
        .environment(\.mixerAppearance, look)
        .environment(\.colorScheme, look.theme == .system ? systemScheme : look.theme == .dark ? .dark : .light)
        .background(Visibility(visible: $visible))
        .background(KeyboardWatcher(active: $keyboard)).environment(\.keyboardInUse, keyboard)
        .onChange(of: visible) { _, shown in if !shown {
            keyboard = false; model.editing = nil
            if case .reset = page { page = .settings }
        } }
        .onChange(of: model.snap.outputID) { _, _ in
            model.editing = nil
            if case .reset = page { page = .settings }
        }
        .onChange(of: page) { _, _ in model.editing = nil }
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
        // Stable sort keeps each group alphabetical.
        let visibleRows = s.rows.filter { s.preferences.visible($0.id, caller: s.callerID) }
        let playing = visibleRows.filter { $0.playing || $0.id == s.callerID || s.controls.pins.contains($0.id) }.sorted {
            s.controls.rank($0.id, caller: s.callerID) < s.controls.rank($1.id, caller: s.callerID)
        }
        let quiet = visibleRows.filter { r in !playing.contains { $0.id == r.id } }

        OutputPicker(model: model, open: $outputsOpen) { page = .settings }
            // The button is in Settings; this keeps its shortcut working here.
            .background { Button("") { NSApp.terminate(nil) }.keyboardShortcut("q").buttonStyle(.plain).opacity(0).allowsHitTesting(false).accessibilityHidden(true) }
        if let o = s.outputProblem { Warning("Couldn’t switch to \(o). Check that it’s connected.") }
        if let c = s.caller { CallBanner(app: c, model: model).padding(.bottom, 4) }
        if s.protecting {
            HStack {
                Label("Headphones disconnected", systemImage: "headphones").font(.callout)
                Spacer()
                Button("Restore") { model.restoreSpeakers() }.accessibilityLabel("Restore selected apps on speakers")
            }
            Text("Selected apps are muted on speakers, except the active caller.").font(.caption).fixedSize(horizontal: false, vertical: true)
            if s.rows.contains(where: { s.protectedMute($0.id) && $0.error != nil }) {
                Warning("Some apps couldn’t be muted. Check your speakers.")
            }
        }
        if let solo = s.controls.solo, let app = s.rows.first(where: { $0.id == solo }) {
            HStack {
                Label("Solo: " + app.name, systemImage: "headphones").lineLimit(1)
                Spacer()
                Button("End Solo") { model.solo(nil) }
            }
        }
        if playing.isEmpty && quiet.isEmpty {
            if !s.preferences.hidden.isEmpty {
                Button("Manage Hidden Apps") { page = .hidden }
            } else { Hello(title: "All quiet", text: "Play something and its app will appear here.") }
        }
        if !playing.isEmpty { VStack(spacing: look.gap) { ForEach(playing) { AppRow(row: $0, model: model, quiet: !$0.playing && $0.id != s.callerID) } }.padding(.bottom, 2) }
        if !quiet.isEmpty {
            // One heading is enough: it says "Nothing is playing" when these are the only apps.
            VStack(alignment: .leading, spacing: look.slider == .slim ? 4 : 8) {
                Text(playing.isEmpty ? "Nothing is playing" : "Not playing").font(.system(size: look.font - 2, weight: .medium))
                    .foregroundStyle(Color.primary.opacity(look.highContrast ? 1 : 0.7))
                    .accessibilityAddTraits(.isHeader)
                VStack(spacing: look.slider == .slim ? 0 : look.gap) { ForEach(quiet) { AppRow(row: $0, model: model, quiet: true) } }
            }
            .padding(.top, playing.isEmpty ? 0 : 8)
        }
    }
}

/// The first thing people see, and what is here when no app has played yet.
private struct Hello: View {
    let title: String, text: String
    var body: some View {
        VStack(spacing: 6) {
            Image(nsImage: MenuIcon.duck).resizable().frame(width: 44, height: 44).padding(.bottom, 2).accessibilityHidden(true)
            Text(title).font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text(text).foregroundStyle(Color.primary.opacity(0.8)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity).padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 18)
    }
}

/// The title of a page, which is also the way back.
struct PageTitle<Extra: View>: View {
    let title: String, hint: String, back: () -> Void, extra: Extra
    init(_ title: String, hint: String, back: @escaping () -> Void, @ViewBuilder extra: () -> Extra = { EmptyView() }) {
        self.title = title; self.hint = hint; self.back = back; self.extra = extra()
    }
    var body: some View {
        HStack {
            Button(action: back) {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                    Text(title).font(.system(size: 15, weight: .semibold))
                    Spacer(minLength: 0)
                }.frame(height: 28).contentShape(.rect)
            }.buttonStyle(.plain).keyboardShortcut(.cancelAction).accessibilityLabel(hint)
            extra
        }
    }
}

/// A thin slider. The colour stops at what is heard now, and the knob marks the chosen level.
struct SlimTrack: View {
    static let edge: CGFloat = 6   // half the knob, so it never hangs over the end
    var now: Double, set: Double, tint: Color, knob = true, grown = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.mixerAppearance) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        GeometryReader { g in
            let run = g.size.width - 2 * Self.edge
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                    .overlay { if look.highContrast { Capsule().strokeBorder(Color.primary.opacity(0.8), lineWidth: 1) } }
                if set > now { Rectangle().fill(tint.opacity(0.3)).frame(width: end(set, run)).clipShape(.capsule) }
                Capsule().fill(tint).frame(width: end(now, run))
            }
            .frame(height: 6)
            .overlay(alignment: .leading) {
                Circle().fill(.white)
                    .overlay { Circle().strokeBorder(Color.black.opacity(scheme == .dark ? 0 : look.highContrast ? 0.9 : 0.5), lineWidth: 1) }
                    .shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
                    .frame(width: 12, height: 12).scaleEffect(grown ? 1.25 : 1)
                    .offset(x: run * set)
                    .opacity(knob || look.highContrast ? 1 : 0)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 14)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: grown)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: knob)
    }
    /// At nothing the bar is empty, and at full it reaches the end.
    private func end(_ v: Double, _ run: CGFloat) -> CGFloat { v <= 0 ? 0 : v >= 1 ? run + 2 * Self.edge : Self.edge + run * v }
}

/// A named slider that doesn't belong to an app, drawn in the chosen style.
struct LevelRow: View {
    let title: String, label: String, value: Double, set: (Double) -> Void
    @Environment(\.mixerAppearance) private var look
    @Environment(\.colorScheme) private var scheme
    @State private var over = false
    var body: some View {
        Group {
            if look.slider == .slim {
                VStack(spacing: 3) {
                    words
                    SlimTrack(now: value, set: value, tint: look.tint(dark: scheme == .dark), grown: over)
                }.frame(maxHeight: .infinity)
            } else {
                ZStack { Bar(now: value, set: nil, tint: look.tint(dark: scheme == .dark)); words.padding(.horizontal, 13) }
            }
        }
        .modifier(DragToSet(label: label, spoken: percent(value), value: value, set: set))
        .onHover { over = $0 }
    }
    private var words: some View {
        HStack { Text(title); Spacer(); Text(percent(value)).monospacedDigit() }.font(.system(size: look.font, weight: .medium))
    }
}

/// The rounded bar every row is drawn on. `set` is the chosen level; `now` is what is heard at the moment.
struct Bar: View {
    var now: Double, set: Double?, tint: Color
    @Environment(\.colorScheme) private var scheme
    @Environment(\.mixerAppearance) private var look
    var body: some View {
        let ink = Color.primary
        GeometryReader { g in
            let width = g.size.width
            ZStack(alignment: .leading) {
                (scheme == .dark ? Color(white: 0.17) : Color.white).opacity(look.highContrast ? 1 : 0.91)
                if let set { tint.opacity(0.1).frame(width: width * set) }
                tint.opacity(look.highContrast ? 0.38 : 0.28).frame(width: width * now)
                // The fill alone shows the level. High contrast adds a line below, for people who can't see the fill well.
                ZStack(alignment: .leading) {
                    if look.highContrast {
                        Capsule().fill(ink.opacity(0.08)).frame(height: 3)
                        Capsule().fill(tint).frame(width: width * now, height: 3)
                    }
                    if let set { Capsule().fill(ink).frame(width: 3, height: 8).offset(x: min(max((width - 3) * set, 11), width - 14)) }
                }
                .frame(width: width, height: 3, alignment: .leading)
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .clipShape(.rect(cornerRadius: 12, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(ink.opacity(look.highContrast ? 0.82 : 0.16), lineWidth: look.highContrast ? 1.5 : 0.8) }
    }
}

private struct Warning: View {
    let text: String
    @Environment(\.colorScheme) private var scheme
    init(_ text: String) { self.text = text }
    var body: some View {
        // Plain orange is too faint to read on a light panel.
        Text(text).font(.system(size: 11.5)).foregroundStyle(scheme == .dark ? .orange : Color(red: 0.66, green: 0.29, blue: 0)).fixedSize(horizontal: false, vertical: true)
    }
}

/// Drag anywhere or scroll to set a value. With the keyboard: arrows for 5%, Home and End for 0 and 100%, Space or M to mute.
struct DragToSet: ViewModifier {
    @Environment(\.mixerAppearance) private var look
    let label: String, spoken: String, value: Double, set: (Double) -> Void
    var muted = false, mute: (() -> Void)?
    /// For rows where the slider is only the end part: how far it is from the right, and how long.
    var part: (right: CGFloat, width: CGFloat)?
    @State private var scroll = VolumeScroll()
    @State private var dragStart: (value: Double, fine: Bool)?
    @FocusState private var focused: Bool
    @Environment(\.keyboardInUse) private var keyboard
    func body(content: Content) -> some View {
        GeometryReader { g in
            content.contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged {
                    let track = SliderSpan(row: g.size.width, right: Double(part?.right ?? 0), width: part.map { Double($0.width) }, edge: look.slider == .slim ? SlimTrack.edge : 0)
                    guard let v = track.level(at: $0.location.x, from: $0.startLocation.x) else { return }
                    let start = dragStart ?? (value: value, fine: mute != nil && NSEvent.modifierFlags.contains(.shift))
                    if dragStart == nil { dragStart = start }
                    if start.fine {
                        let next = VolumeEntry.fine(from: start.value, translation: $0.translation.width)
                        if next != value { set(next) }
                    } else { set(v) }
                }.onEnded { _ in dragStart = nil })
                .simultaneousGesture(TapGesture(count: 2).onEnded { if mute != nil { set(1) } })
        }
        .frame(height: part == nil ? look.height : look.small)
        .background(ScrollCatcher { change in
            if muted && change < 0 { return }   // turning a muted app down shouldn't bring it back
            set(scroll.apply(change, to: value, now: ProcessInfo.processInfo.systemUptime))
        })
        .focusable(interactions: .edit).focused($focused).focusEffectDisabled()
        .overlay { if focused && keyboard { RoundedRectangle(cornerRadius: look.slider == .slim ? 7 : 12, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2).padding(look.slider == .slim ? -4 : 0) } }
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
                .accessibilityHint(mute == nil ? "" : "Shift-drag for 1% steps. Double-click for 100%. Right-click for more options.")
        }
    }
}

private func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }

struct AppRow: View {
    @Environment(\.mixerAppearance) private var look
    @Environment(\.colorScheme) private var scheme
    let row: MixerRow
    @ObservedObject var model: Model
    /// For apps that aren't playing: grey, and in one line if the sliders are slim.
    var quiet = false
    @State private var over = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var pinned: Bool { model.snap.controls.pins.contains(row.id) }
    private var silenced: Bool { (row.playing && model.snap.controls.silences(row.id) || model.snap.protectedMute(row.id)) && row.error == nil }
    private var title: Text { pinned ? Text(Image(systemName: "pin.fill")) + Text(" " + row.name) : Text(row.name) }

    var body: some View {
        let lowered = row.ducked && row.playing
        let now = silenced ? 0 : GainPolicy.heard(row.setting, ducked: lowered, duckLevel: model.level)
        // Colour means sound: it belongs to the apps that are playing.
        let tint = quiet ? Color.primary.opacity(look.highContrast ? 0.8 : 0.5) : look.tint(app: AppIcon.of(row.id)?.paint, dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 3) {
            Group {
                if model.editing == row.id {
                    VolumeEditor(row: row, model: model)
                } else if look.slider == .slim { slim(now, tint, lowered) }
                else { filled(now, tint, lowered) }
            }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: lowered)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: row.setting.muted)
            if row.error != nil { Warning("Couldn’t change this app’s volume, so it’s playing normally. Trying again soon.").padding(.leading, look.slider == .slim ? look.height * 0.75 + 10 : 0) }
        }
        .onHover { over = $0 }
        .contextMenu {
            Button(pinned ? "Unpin" : "Pin to Top", systemImage: pinned ? "pin.slash" : "pin") { model.pin(row.id, !pinned) }
            if model.snap.controls.solo == row.id {
                Button("End Solo") { model.solo(nil) }
            } else {
                Button("Solo", systemImage: "headphones") { model.solo(row.id) }
                    .disabled(model.snap.protectedMute(row.id) || !row.playing || model.snap.caller != nil || row.setting.muted || row.setting.volume == 0)
            }
            Button("Enter Volume…") { model.editing = row.id }
            if !model.snap.preferences.hidden.contains(row.id) {
                Button("Hide App", systemImage: "eye.slash") { model.preference(\.hidden, row.id, true) }
            }
            Button("Reset to 100%") { model.set(row) { $0 = AppSetting() } }
        }

    }
    private func drag(_ lowered: Bool, _ now: Double, _ part: (right: CGFloat, width: CGFloat)? = nil) -> DragToSet {
        DragToSet(label: "\(row.name) volume" + (pinned ? ", pinned" : ""), spoken: spoken(lowered, now), value: row.setting.volume,
                  set: { v in model.set(row) { $0.volume = v; $0.muted = false } }, muted: row.setting.muted, mute: { model.set(row) { $0.muted.toggle() } }, part: part)
    }
    private func slim(_ now: Double, _ tint: Color, _ lowered: Bool) -> some View {
        let side = look.height * 0.75, end: CGFloat = look.size == .large ? 58 : 48, length: CGFloat = look.size == .large ? 116 : 92
        return HStack(spacing: 10) {
            MuteButton(row: row, model: model, size: quiet ? side * 0.66 : side).frame(width: side)
            if quiet {
                HStack(spacing: 0) {
                    title.lineLimit(1).foregroundStyle(Color.primary.opacity(look.highContrast ? 1 : 0.8))
                    Spacer(minLength: 8)
                    SlimTrack(now: now, set: row.setting.volume, tint: tint, knob: over, grown: false).frame(width: length)
                    number(now).foregroundStyle(Color.primary.opacity(look.highContrast ? 1 : 0.7)).frame(width: end, alignment: .trailing)
                }
                .font(.system(size: look.font - 1)).frame(maxHeight: .infinity)
                .modifier(drag(lowered, now, (end, length)))
                .overlay(alignment: .trailing) { editButton(now) }
            } else {
                VStack(spacing: 3) {
                    HStack(spacing: 8) {
                        title.lineLimit(1)
                        Spacer(minLength: 0)
                        meter
                        number(now)
                    }.font(.system(size: look.font, weight: .medium))
                    SlimTrack(now: now, set: row.setting.volume, tint: tint, grown: over)
                }
                .frame(maxHeight: .infinity)
                .modifier(drag(lowered, now))
                .overlay(alignment: .topTrailing) {
                    editButton(now).frame(height: look.height - 17)
                }
            }
        }
    }
    private func filled(_ now: Double, _ tint: Color, _ lowered: Bool) -> some View {
        let side = min(34, look.height - 12)
        return ZStack(alignment: .leading) {
            ZStack {
                Bar(now: now, set: lowered || row.setting.muted ? row.setting.volume : nil, tint: tint)
                HStack(spacing: 8) {
                    title.lineLimit(1)
                    Spacer(minLength: 0)
                    meter
                    number(now).frame(minWidth: 39, alignment: .trailing)
                }
                .font(.system(size: look.font, weight: .medium)).padding(.leading, side + 16).padding(.trailing, 13)
            }
            .modifier(drag(lowered, now))
            .overlay(alignment: .trailing) { editButton(now).padding(.trailing, 13) }
            MuteButton(row: row, model: model, size: side).padding(.leading, 7)
        }
    }
    @ViewBuilder private var meter: some View {
        if !silenced && look.meters != .hidden && row.playing && !row.setting.muted && row.error == nil { LiveMeter(id: row.id, meters: model.meters) }
    }
    // Keep the edit target outside the zero-distance drag so a click cannot change audio.
    private func editButton(_ now: Double) -> some View {
        Button { model.editing = row.id } label: {
            number(now).hidden().frame(minWidth: 36, minHeight: 20, alignment: .trailing).contentShape(.rect)
        }
        .buttonStyle(.plain).font(quiet && look.slider == .slim ? .system(size: look.font - 1) : .system(size: look.font, weight: .medium))
        .accessibilityLabel("Edit " + row.name + " volume").accessibilityValue(percent(row.setting.volume))
        .help("Enter a volume from 0 to 100")
    }
    private func number(_ now: Double) -> some View { Text(row.setting.muted ? "Muted" : percent(now)).monospacedDigit() }
    private func spoken(_ lowered: Bool, _ now: Double) -> String {
        let set = percent(row.setting.volume)
        if silenced && model.snap.protectedMute(row.id) { return "Muted on speakers, set to " + set }
        if silenced { return "Silent during solo, set to " + set }
        if row.setting.muted { return "Muted, set to \(set)" }
        return lowered ? "\(set), lowered to \(percent(now)) during the call" : set
    }
}

/// An app's icon. Click to mute; pointing at it says so.
private struct MuteButton: View {
    let row: MixerRow
    @ObservedObject var model: Model
    let size: CGFloat
    @State private var over = false
    var body: some View {
        let muted = row.setting.muted
        Button { model.set(row) { $0.muted.toggle() } } label: {
            Group {
                if let icon = AppIcon.of(row.id) { Image(nsImage: icon.image).resizable() }
                else { Image(systemName: "app.fill").resizable().foregroundStyle(.secondary) }
            }
            .frame(width: size, height: size)
            .grayscale(muted ? 1 : 0).opacity(muted ? 0.35 : over ? 0.4 : 1)
            .overlay { if muted || over { Image(systemName: muted && over ? "speaker.wave.2.fill" : "speaker.slash.fill").font(.system(size: size * 0.42, weight: .semibold)) } }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { over = $0 }
        .help(muted ? "Unmute" : "Mute")
        .accessibilityLabel(muted ? "Unmute \(row.name)" : "Mute \(row.name)")
    }
}

/// Each app's icon and the colour it is known by, worked out once.
@MainActor struct AppIcon {
    let image: NSImage, paint: Paint?
    private static var known: [String: AppIcon] = [:]
    static func of(_ id: String) -> AppIcon? {
        if let k = known[id] { return k }
        guard let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: u.path), n = 32
        var bytes = [UInt8](repeating: 0, count: n * n * 4)
        bytes.withUnsafeMutableBytes { b in
            guard let c = CGContext(data: b.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
            image.draw(in: NSRect(x: 0, y: 0, width: n, height: n))
        }
        let made = AppIcon(image: image, paint: Paint.main(ofIcon: bytes))
        known[id] = made
        return made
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
    let settings: () -> Void
    var body: some View {
        let s = model.snap, current = s.outputs.first { $0.id == s.outputID }
        HStack(spacing: 0) {
            Button { open.toggle() } label: {
                HStack(spacing: 8) {
                    Image(systemName: current?.symbol ?? "hifispeaker").frame(width: 20)
                    Text(s.device).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).opacity(0.7).rotationEffect(.degrees(open ? 180 : 0))
                    Spacer(minLength: 0)
                }
                .frame(height: 28).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Output: \(s.device)").accessibilityHint(open ? "Hides other outputs" : "Shows other outputs")
            Button(action: settings) { Image(systemName: "gearshape").font(.system(size: 14)).opacity(0.8).frame(width: 28, height: 28, alignment: .trailing).contentShape(.rect) }
                .buttonStyle(.plain).keyboardShortcut(",").help("Settings").accessibilityLabel("Settings")
        }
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
            .padding(3).background(.primary.opacity(0.07), in: .rect(cornerRadius: 12, style: .continuous))
        }
    }
}

private struct CallBanner: View {
    let app: String
    @ObservedObject var model: Model
    @Environment(\.colorScheme) private var scheme
    @Environment(\.mixerAppearance) private var look
    private var green: Color { scheme == .dark ? Color(red: 0.3, green: 0.82, blue: 0.47) : Color(red: 0.08, green: 0.46, blue: 0.22) }
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "phone.fill").foregroundStyle(green).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("On a call in \(app)").fontWeight(.semibold)
                Text(model.duck && !model.snap.restored ? "Other apps are quieter" : "Other apps are at their normal level")
            }
            .accessibilityElement(children: .combine)
            Spacer()
            if model.duck {
                Button { model.setRestored(!model.snap.restored) } label: {
                    Text(model.snap.restored ? "Lower" : "Restore").fontWeight(.semibold)
                        .padding(.horizontal, 10).frame(height: 26).background(.primary.opacity(0.1), in: .capsule)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.snap.restored ? "Lower other apps again" : "Restore other apps")
            }
        }
        .padding(.leading, 12).padding(.trailing, 9).padding(.vertical, 8)
        .background(green.opacity(0.14), in: .rect(cornerRadius: 12, style: .continuous))
        .overlay { if look.highContrast { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(green, lineWidth: 1.5) } }
    }
}

private struct SettingsPage: View {
    @ObservedObject var model: Model
    let appearance: () -> Void, callApps: () -> Void
    let navigate: (Panel.Page) -> Void
    let back: () -> Void
    private var exempt: Int { model.snap.callChoices.filter(\.exempt).count }
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @State private var loginProblem = false
    @Environment(\.mixerAppearance) private var look
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        PageTitle("Settings", hint: "Back", back: back)
        link("Appearance", nil, appearance)
        option("Toggle mixer with ⌥⌘U", Binding(get: { model.shortcutOn }, set: model.setShortcut))
        if model.shortcutProblem { Warning("Couldn’t register ⌥⌘U. Another app may be using it.") }
        option("Open at login", Binding(get: { atLogin }, set: { on in
            do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; loginProblem = false } catch { loginProblem = true }
            atLogin = SMAppService.mainApp.status == .enabled
            if on && !atLogin { loginProblem = true }   // waiting for approval in System Settings
        }))
        if loginProblem {
            Warning("macOS didn’t allow this. Turn Underduck on under Login Items.")
            Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
        }
        Divider().padding(.vertical, 2)
        option("Lower other apps during calls", $model.duck)
        if model.duck {
            LevelRow(title: "Lower them to", label: "Volume of other apps during calls", value: model.level) { model.level = $0 }
            link("Apps that stay at normal volume", exempt == 0 ? "None" : "\(exempt)", callApps)
        }
        Divider().padding(.vertical, 2)
        link("Hidden Apps", String(model.snap.preferences.hidden.count)) { navigate(.hidden) }
        let count = model.snap.preferences.protected.count
        link("Headphone Protection", count == 0 ? "Off" : String(count)) { navigate(.protection) }
        link("Reset All Volumes…", nil) { navigate(.reset(model.snap.outputID, model.snap.device)) }
        Divider().padding(.vertical, 2)
        UpdateControls(updates: model.updates)
        Divider().padding(.vertical, 2)
        Button { NSApp.terminate(nil) } label: {
            HStack { Text("Quit Underduck"); Spacer(); Text("⌘Q").opacity(0.7).accessibilityHidden(true) }.font(.system(size: look.font, weight: .medium)).frame(height: look.small).contentShape(.rect)
        }.buttonStyle(.plain).keyboardShortcut("q")
    }
    private func option(_ title: String, _ on: Binding<Bool>) -> some View {
        SwitchRow(title: title, on: on)
    }
    private func link(_ title: String, _ value: String?, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            HStack {
                Text(title)
                Spacer()
                if let value { Text(value).monospacedDigit().opacity(0.8) }
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).opacity(0.7)
            }.font(.system(size: look.font, weight: .medium)).frame(height: look.small).contentShape(.rect)
        }.buttonStyle(.plain)
    }
}

private struct SwitchRow: View {
    let title: String, on: Binding<Bool>
    @Environment(\.mixerAppearance) private var look
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Toggle(isOn: on) { Text(title).lineLimit(1).font(.system(size: look.font, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading) }
            .toggleStyle(.switch).tint(look.tint(dark: scheme == .dark))
            .accessibilityElement(children: .combine).frame(height: look.small)
    }
}

/// Which apps a call leaves alone.
private struct CallAppsPage: View {
    @ObservedObject var model: Model
    let back: () -> Void
    @Environment(\.mixerAppearance) private var look
    var body: some View {
        PageTitle("During calls", hint: "Back to Settings", back: back)
        Text(model.snap.callChoices.isEmpty ? "Play something and its app will appear here." : "Turn on the apps that should stay at their normal volume.")
            .foregroundStyle(Color.primary.opacity(look.highContrast ? 1 : 0.8)).fixedSize(horizontal: false, vertical: true)
        let list = VStack(spacing: 6) {
            ForEach(model.snap.callChoices) { app in
                SwitchRow(title: app.name, on: Binding(get: { app.exempt }, set: { model.setExempt(app.id, $0) }))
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
            Image(nsImage: MenuIcon.duck).resizable().frame(width: 32, height: 32).accessibilityHidden(true)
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

private struct VolumeEditor: View {
    let row: MixerRow
    @ObservedObject var model: Model
    @State private var text = ""
    @FocusState private var focused: Bool
    @Environment(\.mixerAppearance) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Text(row.name).lineLimit(1)
                Spacer(minLength: 0)
                TextField("0–100", text: $text)
                    .accessibilityLabel("Saved volume for " + row.name + " in percent")
                    .accessibilityHint("Enter a whole number from 0 to 100. Return applies and unmutes. Escape cancels.")
                    .focused($focused).frame(width: 48)
                    .onSubmit { apply() }.onExitCommand { model.editing = nil }
                Text("%")
                Button("Cancel") { model.editing = nil }
                Button("Set") { apply() }.disabled(VolumeEntry.parse(text) == nil)
            }
            if VolumeEntry.parse(text) == nil { Warning("Enter a whole number from 0 to 100.") }
        }
        .frame(minHeight: look.height)
        .onAppear { text = String(Int((row.setting.volume * 100).rounded())); focused = true }
        .onDisappear { if model.editing == row.id { model.editing = nil } }
    }
    private func apply() {
        guard let level = VolumeEntry.parse(text) else { focused = true; return }
        model.set(row) { $0 = AppSetting(volume: level) }
        model.editing = nil
    }
}

private struct AppList: View {
    @ObservedObject var model: Model
    let hidden: Bool
    let back: () -> Void
    var body: some View {
        let prefs = model.snap.preferences
        let apps = model.snap.callChoices.filter { !hidden || prefs.hidden.contains($0.id) }
        PageTitle(hidden ? "Hidden Apps" : "Headphone Protection", hint: "Back to Settings", back: back)
        if hidden {
            Text(apps.isEmpty ? "Right-click an app and choose Hide App to keep it out of the mixer." : "Hidden apps keep their levels and pins. Active callers still appear.")
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text("Choose apps to mute on built-in speakers if headphones disconnect. The active caller is exempt. You may hear a brief sound before the mute takes effect.")
                .fixedSize(horizontal: false, vertical: true)
            if apps.isEmpty { Text("Play something to add an app here.") }
        }
        let list = VStack(spacing: 6) {
            ForEach(apps) { app in
                if hidden {
                    HStack {
                        Text(app.name).lineLimit(1)
                        Spacer()
                        Button("Show") { model.preference(\.hidden, app.id, false) }
                            .accessibilityLabel("Show " + app.name)
                    }
                } else {
                    SwitchRow(title: app.name, on: Binding(get: { prefs.protected.contains(app.id) },
                                                          set: { model.preference(\.protected, app.id, $0) }))
                }
            }
        }
        if apps.count > 8 { ScrollView { list }.frame(height: 320) } else { list }
    }
}
