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

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch (model.allowed, page) {
            case (nil, _): HStack { ProgressView().controlSize(.small); Text("Checking audio access…") }.padding(6)
            case (false?, _): Denied(model: model)
            case (_, .mixer): mixer
            case (_, .settings): SettingsPage(model: model) { page = .mixer }
            }
        }
        .font(.system(size: 13))
        .padding(12).frame(width: 320)
    }

    @ViewBuilder private var mixer: some View {
        let s = model.snap
        // The call comes first, then apps by name, so rows don't jump around.
        let playing = s.rows.filter { $0.playing || $0.id == s.callerID }.sorted { a, b in a.id == s.callerID && b.id != s.callerID }
        let quiet = s.rows.filter { r in !playing.contains { $0.id == r.id } }

        OutputPicker(model: model, open: $outputsOpen)
        if let c = s.caller { CallBanner(app: c, model: model) }
        if playing.isEmpty {
            Text(quiet.isEmpty ? "Play something and its app will appear here." : "Nothing is playing")
                .foregroundStyle(.secondary).padding(.horizontal, 4).padding(.vertical, 6)
        }
        ForEach(playing) { AppRow(row: $0, model: model) }
        if !quiet.isEmpty {
            Text("Not playing").fontWeight(.medium).foregroundStyle(.secondary).padding(.horizontal, 4).padding(.top, 4)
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

/// Drag anywhere to set a value; arrow keys and VoiceOver work too.
private struct DragToSet: ViewModifier {
    let label: String, value: Double, set: (Double) -> Void
    @FocusState private var focused: Bool
    func body(content: Content) -> some View {
        GeometryReader { g in
            content.contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged { set(min(max($0.location.x / g.size.width, 0), 1)) })
        }
        .frame(height: 46)
        .focusable(interactions: .edit).focused($focused).focusEffectDisabled()
        .overlay { if focused { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2) } }
        .onKeyPress(keys: [.leftArrow, .rightArrow], phases: [.down, .repeat]) { k in
            set(min(max(value + (k.key == .rightArrow ? 0.05 : -0.05), 0), 1)); return .handled
        }
        .accessibilityRepresentation { Slider(value: Binding(get: { value }, set: set), in: 0...1) { Text(label) } }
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
                        if row.playing && !row.setting.muted { PlayingMark() }
                        Spacer()
                        Text(row.setting.muted ? "Muted" : percent(now)).font(.system(size: 13, weight: .medium)).monospacedDigit()
                    }
                    .font(.system(size: 14, weight: .medium))
                    .padding(.leading, 50).padding(.trailing, 13)
                }
                .modifier(DragToSet(label: "\(row.name) volume", value: row.setting.volume) { v in model.set(row) { $0.volume = v; $0.muted = false } })
                Button { model.set(row) { $0.muted.toggle() } } label: { icon }
                    .buttonStyle(.plain).padding(.leading, 7)
                    .help(row.setting.muted ? "Unmute" : "Mute")
                    .accessibilityLabel(row.setting.muted ? "Unmute \(row.name)" : "Mute \(row.name)")
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: lowered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: row.setting.muted)
            if row.error != nil {
                Text("Couldn’t change this app’s volume. It’s playing normally.").font(.caption).foregroundStyle(.orange).padding(.horizontal, 4)
            }
        }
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

/// Three small bars that move while an app is making sound.
private struct PlayingMark: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: reduceMotion)) { t in
            let x = t.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<3, id: \.self) { i in
                    let wave = reduceMotion ? 0.4 : (sin(x * [5.2, 7.6, 4.3][i] + Double(i) * 1.7) + 1) / 2
                    Capsule().frame(width: 2.5, height: 3 + 8 * wave)
                }
            }
            .frame(height: 11, alignment: .bottom).opacity(0.7)
        }
        .accessibilityHidden(true)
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
            Spacer()
            if model.duck {
                Button { model.setRestored(!model.snap.restored) } label: {
                    Text(model.snap.restored ? "Lower" : "Restore").fontWeight(.semibold)
                        .padding(.horizontal, 10).frame(height: 26).background(.white.opacity(0.2), in: .rect(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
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
            .modifier(DragToSet(label: "Volume of other apps during calls", value: model.level) { model.level = $0 })
        }
        option("Open at login", Binding(get: { atLogin }, set: { on in
            do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; loginProblem = false } catch { loginProblem = true }
            atLogin = SMAppService.mainApp.status == .enabled
        }))
        if loginProblem {
            Text("macOS didn’t allow this. Add the app in System Settings › General › Login Items.")
                .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
        }
    }
    private func option(_ title: String, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on) { Text(title).font(.system(size: 14, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading) }
            .toggleStyle(.switch).tint(.green)
            .padding(.horizontal, 13).frame(height: 46)
            .background(.primary.opacity(0.09), in: .rect(cornerRadius: 14, style: .continuous))
    }
}

private struct Denied: View {
    @ObservedObject var model: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Underduck needs audio access").font(.system(size: 15, weight: .semibold))
            Text("Turn it on in System Settings › Privacy & Security › Screen & System Audio Recording. Nothing is recorded or saved.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Open Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                }.buttonStyle(.borderedProminent)
                Button("Check Again") { model.checkPermission() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(4)
    }
}
