import MixerCore
import SwiftUI

struct MixerAppearance: Codable, Equatable {
    enum Theme: String, Codable, CaseIterable { case system = "System", light = "Light", dark = "Dark" }
    enum Surface: String, Codable, CaseIterable { case glass = "Liquid Glass", frost = "Frosted", solid = "Solid" }
    /// The raw values are what earlier versions saved, so don't rename them.
    enum Accent: String, Codable, CaseIterable {
        case apps = "App colors", system = "System", graphite = "Graphite", blue = "Underduck Blue", teal = "Teal", green = "Green"
        case yellow = "Yellow", orange = "Orange", red = "Red", pink = "Pink", purple = "Purple", custom = "Custom"
        var name: String { self == .blue ? "Blue" : self == .system ? "Your Mac’s accent" : rawValue }
    }
    enum SliderStyle: String, Codable, CaseIterable { case slim = "Slim", filled = "Filled" }
    enum Meters: String, Codable, CaseIterable { case hidden = "Hidden", dot = "Activity dot", colorful = "Colorful", mono = "Monochrome" }
    enum Size: String, Codable, CaseIterable { case compact = "Compact", standard = "Default", large = "Large" }
    var theme = Theme.system
    var surface = Surface.frost
    var accent = Accent.apps
    var hue = 0.74
    var highContrast = false
    var slider = SliderStyle.slim
    var meters = Meters.hidden
    var size = Size.standard

    init(theme: Theme = .system, surface: Surface = .frost, accent: Accent = .apps, highContrast: Bool = false,
         slider: SliderStyle = .slim, meters: Meters = .hidden, size: Size = .standard) {
        self.theme = theme; self.surface = surface; self.accent = accent; self.highContrast = highContrast
        self.slider = slider; self.meters = meters; self.size = size
    }
    private enum Key: String, CodingKey { case theme, surface, accent, hue, highContrast, slider, meters, size, look }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(3, forKey: .look)
        try c.encode(theme, forKey: .theme); try c.encode(surface, forKey: .surface); try c.encode(accent, forKey: .accent)
        try c.encode(hue, forKey: .hue); try c.encode(highContrast, forKey: .highContrast); try c.encode(slider, forKey: .slider)
        try c.encode(meters, forKey: .meters); try c.encode(size, forKey: .size)
    }
    /// Anything missing or unknown falls back to its default, without losing the other choices.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        func get<T: Decodable>(_ k: Key, _ d: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? d }
        self.init(theme: get(.theme, .system), surface: get(.surface, .frost), accent: get(.accent, .apps), highContrast: get(.highContrast, false),
                  slider: get(.slider, .slim), meters: get(.meters, .hidden), size: get(.size, .standard))
        hue = get(.hue, 0.74)
        // Up to 0.2.5 every choice was saved together, so the old defaults don't tell us what was picked. Those move to the new look.
        if get(.look, 0) < 3 {
            if accent == .blue { accent = .apps }
            if slider == .filled { slider = .slim }
            if meters == .dot { meters = .hidden }
        }
    }

    static let blue = Paint(0.18, 0.49, 1)
    /// The chosen colour before it is adjusted to the background. Nil means the text colour.
    func paint(app: Paint?) -> Paint? {
        switch accent {
        case .apps: app
        case .system: NSColor.controlAccentColor.usingColorSpace(.sRGB).map { Paint($0.redComponent, $0.greenComponent, $0.blueComponent) }
        case .graphite: nil
        case .blue: Self.blue
        case .teal: Paint(0.13, 0.72, 0.76)
        case .green: Paint(0.2, 0.76, 0.4)
        case .yellow: Paint(0.98, 0.78, 0.14)
        case .orange: Paint(1, 0.58, 0.25)
        case .red: Paint(0.96, 0.29, 0.29)
        case .pink: Paint(0.98, 0.38, 0.62)
        case .purple: Paint(0.62, 0.42, 0.96)
        case .custom: NSColor(hue: hue, saturation: 0.75, brightness: 0.92, alpha: 1).usingColorSpace(.sRGB).map { Paint($0.redComponent, $0.greenComponent, $0.blueComponent) }
        }
    }
    /// What an empty slider looks like, near enough, for working out contrast.
    private static func track(_ dark: Bool) -> Paint { dark ? Paint(0.22, 0.22, 0.22) : Paint(0.87, 0.87, 0.87) }
    /// On light panels, 3:1 would turn yellow and orange brown. The outlined knob and the number show the level there, so
    /// the colour only has to be easy to see. High contrast asks for more.
    func tint(app: Paint? = Self.blue, dark: Bool) -> Color {
        guard let p = paint(app: app)?.readable(on: Self.track(dark), atLeast: highContrast ? 4.5 : dark ? 3 : 1.9) else { return .primary.opacity(0.85) }
        return Color(red: p.red, green: p.green, blue: p.blue)
    }
    var width: CGFloat { size == .large ? 384 : size == .compact ? 304 : 320 }
    var height: CGFloat { slider == .slim ? (size == .large ? 50 : size == .compact ? 34 : 40) : size == .large ? 56 : size == .compact ? 38 : 46 }
    /// Apps that aren't playing, and plain rows in Settings.
    var small: CGFloat { size == .large ? 38 : size == .compact ? 26 : 30 }
    var gap: CGFloat { size == .large ? 16 : size == .compact ? 8 : 12 }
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
    @Environment(\.colorScheme) var scheme
    @State private var volume = 0.54

    var body: some View {
        PageTitle("Appearance", hint: "Back to Settings", back: back) {
            Button("Reset") { look = MixerAppearance() }.buttonStyle(.plain).foregroundStyle(Color.primary.opacity(0.8))
                .help("Restore default appearance").accessibilityLabel("Restore default appearance")
        }
        LevelRow(title: "Preview", label: "Preview volume", value: volume) { volume = $0 }.padding(.bottom, 6)
        HStack {
            Text("Color")
            Spacer()
            Text(look.accent.name).foregroundStyle(Color.primary.opacity(0.8))
        }.frame(minHeight: 22)
        HStack(spacing: 0) {
            ForEach(Array(MixerAppearance.Accent.allCases.enumerated()), id: \.element) { i, a in
                if i > 0 { Spacer(minLength: 0) }
                swatch(a)
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Color")
        if look.accent == .custom {
            Slider(value: $look.hue, in: 0...1) { Text("Hue") }.labelsHidden().tint(look.tint(dark: scheme == .dark))
        }
        if look.accent == .apps {
            Text("Each slider matches its app’s icon.").foregroundStyle(Color.primary.opacity(0.8)).font(.system(size: look.font - 2))
        }
        Divider().padding(.vertical, 2)
        choice("Theme", $look.theme)
        choice("Background", $look.surface)
        choice("Slider", $look.slider)
        choice("Audio meters", $look.meters)
        choice("Interface size", $look.size)
        Divider().padding(.vertical, 2)
        Toggle(isOn: contrast == .increased ? .constant(true) : $look.highContrast) {
            Text("High contrast").frame(maxWidth: .infinity, alignment: .leading)
        }.toggleStyle(.switch).tint(look.tint(dark: scheme == .dark))
            .disabled(contrast == .increased)
        if contrast == .increased || reduce || look.highContrast {
            Text(contrast == .increased ? "macOS Increase Contrast is on." : "Transparency is off for readability.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func swatch(_ a: MixerAppearance.Accent) -> some View {
        var one = look; one.accent = a
        let on = look.accent == a
        let rainbow: [Color] = [.red, .orange, .yellow, .green, .teal, .blue, .purple, .pink, .red]
        return Button { look.accent = a } label: {
            ZStack {
                if a == .custom {
                    Circle().fill(AngularGradient(colors: rainbow, center: .center))
                } else if a == .apps {
                    // Four colours: one for each app.
                    let four = [MixerAppearance.Accent.green, .purple, .orange, .blue].map { c -> Color in one.accent = c; return one.tint(dark: scheme == .dark) }
                    Circle().fill(AngularGradient(stops: four.enumerated().flatMap { i, c in
                        [Gradient.Stop(color: c, location: Double(i) / 4), Gradient.Stop(color: c, location: Double(i + 1) / 4)]
                    }, center: .center))
                } else {
                    Circle().fill(one.tint(dark: scheme == .dark))
                }
            }
            .frame(width: 15, height: 15)
            .padding(3).overlay { if on { Circle().strokeBorder(Color.primary, lineWidth: 1.5) } }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).help(a.name).accessibilityLabel(a.name).accessibilityAddTraits(on ? .isSelected : [])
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
