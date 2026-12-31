import SwiftUI

struct MixerAppearance: Codable, Equatable {
    enum Theme: String, Codable, CaseIterable { case system = "System", light = "Light", dark = "Dark" }
    enum Surface: String, Codable, CaseIterable { case glass = "Liquid Glass", frost = "Frosted", solid = "Solid" }
    enum Accent: String, Codable, CaseIterable { case blue = "Underduck Blue", system = "System", custom = "Custom" }
    enum SliderStyle: String, Codable, CaseIterable { case filled = "Filled", traditional = "Traditional" }
    enum Meters: String, Codable, CaseIterable { case dot = "Activity dot", colorful = "Colorful", mono = "Monochrome", hidden = "Hidden" }
    enum Size: String, Codable, CaseIterable { case compact = "Compact", standard = "Default", large = "Large" }
    var theme = Theme.system
    var surface = Surface.frost
    var accent = Accent.blue
    var hue = 0.74
    var highContrast = false
    var slider = SliderStyle.filled
    var meters = Meters.dot
    var size = Size.standard

    var tint: Color {
        switch accent {
        case .blue: Color(red: 0.08, green: 0.43, blue: 0.98)
        case .system: Color(nsColor: .controlAccentColor)
        case .custom: Color(hue: hue, saturation: 0.83, brightness: 0.88)
        }
    }
    var width: CGFloat { size == .large ? 384 : size == .compact ? 304 : 320 }
    var height: CGFloat { size == .large ? 56 : size == .compact ? 38 : 46 }
    var font: CGFloat { size == .large ? 17 : size == .compact ? 13 : 14 }

    static let key = "mixerAppearance.v1"
    static func load() -> Self {
        guard let data = UserDefaults.standard.data(forKey: key),
              let result = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return result
    }
}

private struct AppearanceKey: EnvironmentKey {
    static let defaultValue = MixerAppearance()
}
extension EnvironmentValues {
    var mixerAppearance: MixerAppearance {
        get { self[AppearanceKey.self] }
        set { self[AppearanceKey.self] = newValue }
    }
}

struct MixerBackdrop: View {
    @Environment(\.mixerAppearance) var look
    @Environment(\.accessibilityReduceTransparency) var reduce
    @Environment(\.colorScheme) var scheme
    var body: some View {
        let base = scheme == .dark ? Color(white: 0.115) : Color(white: 0.97)
        if reduce || look.highContrast || look.surface == .solid {
            base
        } else if look.surface == .frost {
            base.opacity(0.72).background(.regularMaterial)
        } else {
            // Keep the host menu's native translucency on each macOS version.
            base.opacity(0.15)
        }
    }
}

struct AppearancePage: View {
    @Binding var look: MixerAppearance
    let back: () -> Void
    @Environment(\.accessibilityReduceTransparency) var reduce
    @Environment(\.colorSchemeContrast) var contrast
    @State private var volume = 0.54

    var body: some View {
        HStack {
            Button(action: back) { Label("Appearance", systemImage: "chevron.left").font(.headline) }
                .buttonStyle(.plain).keyboardShortcut(.cancelAction).accessibilityLabel("Back to Settings")
            Spacer()
            Button("Reset") { look = MixerAppearance() }.help("Restore default appearance")
                .accessibilityLabel("Restore default appearance")
        }.padding(.bottom, 4)
        ZStack {
            Bar(now: volume, set: nil)
            HStack(spacing: 8) {
                Image(nsImage: MenuIcon.duck).frame(width: 24)
                Text("Preview")
                Spacer()
                if look.meters != .hidden { MeterStrip(level: volume) }
                Text(volume, format: .percent.precision(.fractionLength(0))).monospacedDigit().frame(minWidth: 43)
            }.padding(.bottom, look.slider == .traditional ? 11 : 0).padding(.horizontal, 12).font(.system(size: look.font, weight: .medium))
        }
        .modifier(DragToSet(label: "Preview volume", spoken: volume.formatted(.percent), value: volume) { volume = $0 })
        Divider()
        choice("Theme", $look.theme)
        choice("Background", $look.surface)
        choice("Accent", $look.accent)
        if look.accent == .custom {
            HStack {
                Circle().fill(look.tint).frame(width: 18, height: 18)
                Slider(value: $look.hue, in: 0...1) { Text("Hue") }.tint(look.tint)
            }
        }
        choice("Slider", $look.slider)
        choice("Audio meters", $look.meters)
        choice("Interface size", $look.size)
        Divider()
        Toggle(isOn: contrast == .increased ? .constant(true) : $look.highContrast) {
            Text("High contrast").frame(maxWidth: .infinity, alignment: .leading)
        }.toggleStyle(.switch)
            .disabled(contrast == .increased)
        if contrast == .increased || reduce || look.highContrast {
            Text(contrast == .increased ? "macOS Increase Contrast is on." : "Transparency is off for readability.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func choice<T: RawRepresentable & CaseIterable & Hashable>(_ label: String, _ value: Binding<T>) -> some View where T.RawValue == String {
        HStack {
            Text(label)
            Spacer()
            Picker(label, selection: value) {
                ForEach(Array(T.allCases), id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().frame(width: 151, alignment: .trailing)
        }.frame(minHeight: 26)
    }
}
