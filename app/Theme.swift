import SwiftUI

/// The three styles the app comes in. Each has its own shapes and color palettes.
enum Style: String, CaseIterable, Identifiable {
    case modern, material, original
    var id: String { rawValue }
    var name: String { switch self { case .modern: "Modern"; case .material: "Material You"; case .original: "Original" } }
    var about: String {
        switch self {
        case .modern: "Clean and quiet, on a dark page or a white one like the iTunes of old"
        case .material: "Soft colors and round shapes, like Android"
        case .original: "Winamp on Windows XP: title bars, a glowing display and square buttons. Always dark."
        }
    }
    var palettes: [ColorSet] {
        switch self {
        case .modern: [ColorSet("Classic", 0xFFB045, 0x1B62C8), ColorSet("Rose", 0xFF8FA3, 0xB3264E), ColorSet("Teal", 0x4FD1C5, 0x0B6E69)]
        case .material: [ColorSet("Violet", 0x6750A4), ColorSet("Sage", 0x386A20), ColorSet("Ocean", 0x00639B)]
        case .original: [ColorSet("Blue", 0x19E84F, 0x1F5AD6), ColorSet("Olive", 0xFFC23A, 0x66763C), ColorSet("Silver", 0x6CC8FF, 0x6A708C)]
        }
    }
}

/// Two colors that the rest are mixed from: one for a dark page and one for a bright page. In the original style they're the display and the title bar.
struct ColorSet: Hashable {
    let name: String, dark: Int, light: Int
    init(_ name: String, _ dark: Int, _ light: Int? = nil) { self.name = name; self.dark = dark; self.light = light ?? dark }
}

/// How the app looks: a style on a dark or bright page. Everything on screen asks here.
enum Theme: String, CaseIterable, Identifiable {
    case dark, light, material, materialDark = "material-dark", retro
    init(_ style: Style, bright: Bool) { self = switch style { case .modern: bright ? .light : .dark; case .material: bright ? .material : .materialDark; case .original: .retro } }
    var id: String { rawValue }
    var style: Style { switch self { case .dark, .light: .modern; case .material, .materialDark: .material; case .retro: .original } }
    /// Whether the page is bright, with dark words on it.
    var bright: Bool { self == .light || self == .material }
}

/// Every color of a theme, mixed from the two of its palette. Look.cs mixes them the same way for Windows and Linux.
struct Tones: Equatable {
    var accent, coral, mint, page, raised, onWarm, side, bar, text, quiet, faint, chosen, onChosen, plate, title: Int

    init(_ theme: Theme, _ colors: ColorSet) {
        let seed = theme.bright ? colors.light : colors.dark
        switch theme {
        case .dark:
            page = 0x131217; side = Tones.mix(0x1B1A20, seed, 0.03); bar = side; raised = 0x29272E
            text = 0xF4F3F6; quiet = 0xB4B2BD; faint = 0x918F9B; plate = 0x3A3841
            accent = Tones.readable(seed, on: raised, 5); chosen = Tones.mix(side, accent, 0.26); onChosen = 0xFFFFFF
            coral = 0xFF6B61; mint = 0x6BD9A6
        case .light:
            page = 0xFFFFFF; side = Tones.mix(0xDCDFE4, seed, 0.05); bar = Tones.mix(0xE6E8EB, seed, 0.03); raised = 0xFFFFFF
            text = 0x16181C; quiet = 0x474D57; faint = 0x5F6671; plate = 0xFFFFFF
            accent = Tones.readable(seed, on: side, 4.5); chosen = accent; onChosen = 0xFFFFFF
            coral = 0xC0301C; mint = 0x1A7F45
        case .material:
            page = Tones.mix(0xFFFFFF, seed, 0.03); side = Tones.mix(0xFFFFFF, seed, 0.1); bar = side; raised = Tones.mix(0xFFFFFF, seed, 0.06)
            text = 0x1D1B20; quiet = 0x49454F; faint = 0x625D69; plate = Tones.mix(0xFFFFFF, seed, 0.17)
            accent = Tones.readable(seed, on: side, 4.5); chosen = Tones.mix(0xFFFFFF, seed, 0.27); onChosen = text
            coral = 0xB3261E; mint = 0x146C43
        case .materialDark:
            page = Tones.mix(0x121114, seed, 0.05); side = Tones.mix(0x121114, seed, 0.13); bar = side; raised = Tones.mix(0x18171B, seed, 0.16)
            text = 0xE8E2EB; quiet = 0xCAC4D0; faint = 0xA39DAA; plate = Tones.mix(0x18171B, seed, 0.34)
            accent = Tones.readable(Tones.mix(seed, 0xFFFFFF, 0.5), on: raised, 6); chosen = Tones.mix(0x18171B, seed, 0.55); onChosen = 0xFFFFFF
            while Tones.contrast(chosen, onChosen) < 5 { chosen = Tones.mix(chosen, 0, 0.08) }
            while Tones.contrast(plate, text) < 5 { plate = Tones.mix(plate, 0, 0.08) }
            coral = 0xFFB4AB; mint = 0x8AD8B0
        case .retro:
            let blue = Tones.readable(colors.light, on: 0xFFFFFF, 4.5)
            page = 0x06070B; side = Tones.mix(0x31323F, blue, 0.12); bar = blue; raised = side
            text = 0xF2F5F3; quiet = 0xC9D3CC; faint = 0x9AA59E; plate = 0xC6CAD6
            accent = Tones.readable(colors.dark, on: side, 5); chosen = Tones.mix(blue, 0, 0.1); onChosen = 0xFFFFFF
            coral = 0xFFA07A; mint = 0x19E84F
        }
        title = bar
        onWarm = theme == .retro ? 0xFFFFFF : Tones.contrast(accent, 0xFFFFFF) >= 4.5 ? 0xFFFFFF : 0x131217
    }

    static func mix(_ a: Int, _ b: Int, _ t: Double) -> Int {
        [16, 8, 0].reduce(0) { n, s in n | Int((Double(a >> s & 255) * (1 - t) + Double(b >> s & 255) * t).rounded()) << s }
    }
    /// How bright a color looks, and how well two of them can be told apart, the way web accessibility measures it. Words need 4.5.
    static func light(_ c: Int) -> Double {
        let p = [16, 8, 0].map { s in let v = Double(c >> s & 255) / 255; return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * p[0] + 0.7152 * p[1] + 0.0722 * p[2]
    }
    static func contrast(_ a: Int, _ b: Int) -> Double { let x = light(a), y = light(b); return (max(x, y) + 0.05) / (min(x, y) + 0.05) }
    /// The color, darker on a bright page or lighter on a dark one until it can be read there. That's what lets people choose any color.
    static func readable(_ c: Int, on back: Int, _ least: Double) -> Int {
        let to = light(back) > 0.18 ? 0 : 0xFFFFFF
        return (0...25).lazy.map { mix(c, to, Double($0) / 25) }.first { contrast($0, back) >= least } ?? to
    }
}

@Observable final class Look: @unchecked Sendable {
    static let shared = Look()
    var theme: Theme { didSet { UserDefaults.standard.set(theme.rawValue, forKey: "theme"); if theme.style != .original { wantsBright = theme.bright }; mixAgain() } }
    /// The palette of each style, by its place in the list. One past the end is the person's own color.
    private(set) var picks: [String: Int]
    private(set) var own: [String: Int]
    private(set) var tones: Tones
    /// The page to go back to after the original style, which is always dark.
    @ObservationIgnored private(set) var wantsBright: Bool

    private init() {
        let t = Theme(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "") ?? .dark
        let p = UserDefaults.standard.dictionary(forKey: "palettes") as? [String: Int] ?? [:], o = UserDefaults.standard.dictionary(forKey: "ownColors") as? [String: Int] ?? [:]
        theme = t; picks = p; own = o; wantsBright = t.bright
        tones = Tones(t, Look.colors(t.style, p, o))
    }
    static let firstOwn = 0xC2562D
    private static func colors(_ s: Style, _ picks: [String: Int], _ own: [String: Int]) -> ColorSet {
        let i = picks[s.id] ?? 0
        return s.palettes.indices.contains(i) ? s.palettes[i] : ColorSet("Your color", own[s.id] ?? firstOwn)
    }
    func palette(_ s: Style) -> Int { min(max(picks[s.id] ?? 0, 0), s.palettes.count) }
    func ownColor(_ s: Style) -> Int { own[s.id] ?? Look.firstOwn }
    func choose(_ s: Style) { theme = Theme(s, bright: wantsBright) }
    func choose(palette i: Int, for s: Style) { picks[s.id] = i; UserDefaults.standard.set(picks, forKey: "palettes"); mixAgain() }
    func choose(color: Int, for s: Style) { own[s.id] = color; UserDefaults.standard.set(own, forKey: "ownColors"); choose(palette: s.palettes.count, for: s) }
    private func mixAgain() { tones = tones(theme) }
    /// The colors a theme would have, for the drawings in Settings.
    func tones(_ t: Theme) -> Tones { Tones(t, Look.colors(t.style, picks, own)) }

    static var now: Theme { shared.theme }
    static var retro: Bool { now == .retro }
    static var light: Bool { now == .light }
    static var material: Bool { now.style == .material }
    static var bright: Bool { now.bright }
}

extension Color {
    static func rgb(_ hex: Int) -> Color { Color(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
    private static var tones: Tones { Look.shared.tones }

    static var amber: Color { rgb(tones.accent) }     // what the eye should go to
    static var coral: Color { rgb(tones.coral) }      // trouble
    static var mint2: Color { rgb(tones.mint) }       // done
    static var ink: Color { rgb(tones.page) }         // the page
    static var raised: Color { rgb(tones.raised) }    // what floats above it
    static var onWarm: Color { rgb(tones.onWarm) }    // words on the main button
    /// Words on the open row of the sidebar, and on the rows that aren't.
    static var onChosen: Color { rgb(tones.onChosen) }
    static var plain: Color { rgb(tones.text) }
    /// A faint layer over the page: white on dark themes, black on bright ones.
    static func veil(_ x: Double) -> Color { Look.bright ? .black.opacity(x) : .white.opacity(x) }
    /// The shadow under covers and cards, softer where the page is bright.
    static func shade(_ x: Double) -> Color { .black.opacity(Look.bright ? x * 0.4 : x) }
}

/// One flat color, where another theme has a gradient.
private func flat(_ hex: Int) -> LinearGradient { LinearGradient(colors: [.rgb(hex), .rgb(hex)], startPoint: .top, endPoint: .bottom) }

/// The main button, the meters and what's picked. In the original style it's the green of the Start button.
var warm: LinearGradient {
    Look.retro ? LinearGradient(stops: [.init(color: .rgb(0x6DBB62), location: 0), .init(color: .rgb(0x35883A), location: 0.3), .init(color: .rgb(0x277A2C), location: 0.75), .init(color: .rgb(0x1D6324), location: 1)], startPoint: .top, endPoint: .bottom) : flat(Look.shared.tones.accent)
}

/// The original style: its title and task bars, its panels, the grey of its buttons, and the light and dark edges that make them stand out.
func titleBar(_ c: Int) -> LinearGradient {
    LinearGradient(stops: [.init(color: .rgb(Tones.mix(c, 0xFFFFFF, 0.25)), location: 0), .init(color: .rgb(c), location: 0.12), .init(color: .rgb(Tones.mix(c, 0, 0.09)), location: 0.55), .init(color: .rgb(Tones.mix(c, 0, 0.03)), location: 0.88), .init(color: .rgb(Tones.mix(c, 0, 0.36)), location: 1)], startPoint: .top, endPoint: .bottom)
}
var luna: LinearGradient { titleBar(Look.shared.tones.title) }
var slate: LinearGradient { let c = Look.shared.tones.side; return LinearGradient(colors: [.rgb(Tones.mix(c, 0xFFFFFF, 0.1)), .rgb(Tones.mix(c, 0, 0.18))], startPoint: .top, endPoint: .bottom) }
private let chrome = LinearGradient(colors: [.rgb(0xE4E7EE), .rgb(0xA9AFBF)], startPoint: .top, endPoint: .bottom)
let bevel = LinearGradient(stops: [.init(color: .white.opacity(0.85), location: 0), .init(color: .white.opacity(0.35), location: 0.45), .init(color: .black.opacity(0.55), location: 0.55), .init(color: .black, location: 1)], startPoint: .top, endPoint: .bottom)
private let sunk = LinearGradient(colors: [.black, .rgb(0x15151F), .rgb(0x77799A)], startPoint: .top, endPoint: .bottom)
/// The open row of the sidebar.
var chosenRow: LinearGradient { let c = Look.shared.tones.chosen; return Look.retro ? LinearGradient(colors: [.rgb(Tones.mix(c, 0xFFFFFF, 0.12)), .rgb(Tones.mix(c, 0, 0.14))], startPoint: .top, endPoint: .bottom) : flat(c) }

extension Font {
    /// Every size in the app comes through here. Words are regular, and bold ones point something out: the open page, an artist's name, or trouble. The original style writes in Tahoma, the typeface of Windows XP.
    static func ui(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        guard Look.retro, design == .default else { return .system(size: size, weight: weight, design: design) }
        return .custom(weight == .bold || weight == .semibold ? "Tahoma-Bold" : "Tahoma", fixedSize: size * 0.96)
    }
}

extension ShapeStyle where Self == Color {
    /// Quieter words. The Mac's own greys are half see-through, too faint on a colored bar.
    static var quiet: Color { .rgb(Look.shared.tones.quiet) }
    static var faint: Color { .rgb(Look.shared.tones.faint) }
}

/// The bar along the top: silver, tinted with the palette, or a title bar in the original style.
struct TopBar: ViewModifier {
    func body(content: Content) -> some View {
        if Look.retro { content.toolbarBackground(luna, for: .windowToolbar).toolbarBackground(.visible, for: .windowToolbar) } else { content.toolbarBackground(barColor, for: .windowToolbar).toolbarBackground(.visible, for: .windowToolbar) }
    }
}

/// The bars along the top and bottom, and the sidebar.
var barColor: Color { .rgb(Look.shared.tones.bar) }
var sideColor: Color { .rgb(Look.shared.tones.side) }

// MARK: Shapes

/// A panel: round corners, rounder in Material You, or square ones in the original style.
struct Box: InsettableShape {
    var radius: CGFloat, inset: CGFloat = 0
    init(_ radius: CGFloat) { self.radius = radius }
    func inset(by n: CGFloat) -> Box { var b = self; b.inset += n; return b }
    func path(in rect: CGRect) -> Path {
        RoundedRectangle(cornerRadius: max(0, (Look.retro ? min(radius, 2) : Look.material && radius < 20 ? radius * 1.6 : radius) - inset), style: .continuous).path(in: rect.insetBy(dx: inset, dy: inset))
    }
}

/// A button or a badge: a capsule, or a square plate in the original style.
struct Pill: InsettableShape {
    var inset: CGFloat = 0
    func inset(by n: CGFloat) -> Pill { Pill(inset: inset + n) }
    func path(in rect: CGRect) -> Path { Look.retro ? Box(2).inset(by: inset).path(in: rect) : Capsule().inset(by: inset).path(in: rect) }
}

/// The page behind everything.
struct Backdrop: View {
    var body: some View {
        if Look.retro {
            Color.ink
                .overlay { Canvas { g, s in for y in stride(from: 0, to: s.height, by: 3) { g.fill(Path(CGRect(x: 0, y: y, width: s.width, height: 1)), with: .color(.white.opacity(0.03))) } } }
        } else { Color.ink }
    }
}

/// The bar along the bottom.
struct BarBack: View {
    var body: some View { if Look.retro { luna } else { barColor } }
}

/// The panel that holds the player's settings.
struct Panel: ViewModifier {
    func body(content: Content) -> some View {
        content.foregroundStyle(Look.retro ? Color.amber : .plain).background {
            if Look.retro { Box(2).fill(Color.black).overlay { Box(2).strokeBorder(sunk, lineWidth: 2) } }
            else if Look.now == .dark { Box(14).fill(Color.veil(0.06)) }
            else { Box(12).fill(Color.raised).overlay { Box(12).strokeBorder(Color.veil(Look.light ? 0.2 : 0.12)) } }
        }
    }
}

/// How far along something is: a smooth bar, or a row of LEDs that go from green to red like a level meter.
struct Meter: View {
    let value: Double
    var body: some View {
        GeometryReader { g in
            if Look.retro {
                let n = max(8, Int(g.size.width / 9)), lit = Int((Double(n) * min(max(value, 0), 1)).rounded(.up))
                HStack(spacing: 2) {
                    ForEach(0..<n, id: \.self) { i in
                        let on = i < lit, at = Double(i) / Double(n)
                        Rectangle().fill((at < 0.7 ? Color.rgb(0x7BE04A) : at < 0.88 ? .rgb(0xFFD23F) : .rgb(0xFF7A4D)).opacity(on ? 1 : 0.13))
                    }
                }
            } else {
                Capsule().fill(Color.veil(0.1)).overlay(alignment: .leading) { Capsule().fill(warm).frame(width: max(6, g.size.width * min(value, 1))).animation(.easeOut(duration: 0.2), value: value) }
            }
        }
        .frame(height: Look.retro ? 9 : 6)
        .accessibilityElement().accessibilityLabel("Progress").accessibilityValue("\(Int(value * 100)) percent")
    }
}

// MARK: Controls

/// The one main button on a page.
struct WarmButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.ui(size: 15, weight: .medium)).foregroundStyle(Color.onWarm)
            .padding(.horizontal, 18).padding(.vertical, 9)
            .background(warm, in: Pill())
            .overlay { if Look.retro { Pill().strokeBorder(bevel, lineWidth: 1.5) } }
            .brightness(configuration.isPressed ? -0.1 : 0)
            .opacity(enabled ? 1 : 0.4)
            .contentShape(Pill())
    }
}

/// Ordinary buttons: the Mac's own, flat plates on a bright page, or beveled ones in the original style.
struct PlainPlate: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        if Look.now != .dark { Button(configuration).buttonStyle(Plate()) } else { Button(configuration).buttonStyle(.automatic) }
    }
}

private struct Plate: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlSize) private var control
    func makeBody(configuration: Configuration) -> some View {
        let big = control == .large || control == .extraLarge, small = control == .small || control == .mini
        configuration.label
            .font(.ui(size: small ? 13.5 : 15)).foregroundStyle(Look.retro ? Color.rgb(0x16181C) : .plain).lineLimit(1)
            .padding(.horizontal, big ? 15 : small ? 9 : 12).padding(.vertical, big ? 7 : small ? 3 : 5)
            .background { if Look.material { Pill().fill(Color.rgb(Look.shared.tones.plate)) } else if Look.light { Box(6).fill(Color.white).overlay { Box(6).strokeBorder(Color.black.opacity(0.28)) } } else { Box(6).fill(chrome).overlay { Box(6).strokeBorder(bevel, lineWidth: 1.5) } } }
            .brightness(configuration.isPressed ? -0.12 : 0).opacity(enabled ? 1 : 0.45).contentShape(Box(6))
    }
}

/// An on and off switch: the Mac's own, or a rocker with a light in it.
struct Flip: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        if Look.retro {
            Button { configuration.isOn.toggle() } label: {
                HStack(spacing: 8) {
                    configuration.label
                    HStack(spacing: 0) {
                        Rectangle().fill(configuration.isOn ? Color.mint2 : .black.opacity(0.55)).frame(width: 5, height: 9).padding(.horizontal, 5).shadow(color: configuration.isOn ? .mint2 : .clear, radius: 4)
                        Text(configuration.isOn ? "ON" : "OFF").font(.ui(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(configuration.isOn ? Color.white : .quiet).frame(width: 23)
                    }
                    .frame(height: 18).padding(.trailing, 3).background(slate, in: Box(5)).overlay { Box(5).strokeBorder(bevel) }
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
        } else { Toggle(configuration).toggleStyle(.switch) }
    }
}

/// A check box: the Mac's own, or a square lamp.
struct Tick: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        if Look.retro {
            HStack(spacing: 7) {
                Button { configuration.isOn.toggle() } label: {
                    Box(4).fill(.black.opacity(0.5)).overlay { Box(4).strokeBorder(.white.opacity(0.35)) }
                        .overlay { if configuration.isMixed { Rectangle().fill(Color.amber).frame(width: 7, height: 2) } else if configuration.isOn { Rectangle().fill(Color.amber).padding(4).shadow(color: .amber, radius: 3) } }
                        .frame(width: 15, height: 15).contentShape(Rectangle())
                }.buttonStyle(.plain)
                configuration.label
            }
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
        } else { Toggle(configuration).toggleStyle(.checkbox) }
    }
}

// MARK: Settings window

struct SettingsPage: View {
    var body: some View {
        let look = Look.shared, style = Look.now.style
        VStack(alignment: .leading, spacing: 18) {
            Text("Appearance").font(.ui(size: 18))
            HStack(alignment: .top, spacing: 16) {
                ForEach(Style.allCases) { s in
                    let on = style == s
                    Button { look.choose(s) } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Sample(theme: Theme(s, bright: look.wantsBright)).frame(height: 116).overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(on ? Color.amber : Color.veil(0.15), lineWidth: on ? 3 : 1) }
                            HStack(spacing: 6) { Image(systemName: on ? "largecircle.fill.circle" : "circle").foregroundStyle(on ? Color.amber : .quiet); Text(s.name).font(.ui(size: 16, weight: on ? .bold : .regular)) }
                            Text(s.about).font(.ui(size: 14)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                        }.frame(width: 200, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("\(s.name) style").accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            Divider()
            if style != .original {
                HStack(spacing: 10) {
                    Text("Page").frame(width: 70, alignment: .leading)
                    Pick(name: "Light", icon: "sun.max", on: Look.bright) { look.theme = Theme(style, bright: true) }
                    Pick(name: "Dark", icon: "moon", on: !Look.bright) { look.theme = Theme(style, bright: false) }
                }
            }
            HStack(spacing: 10) {
                Text("Colors").frame(width: 70, alignment: .leading)
                ForEach(Array(style.palettes.enumerated()), id: \.element) { i, p in
                    Pick(name: p.name, dot: style == .original || Look.bright ? p.light : p.dark, on: look.palette(style) == i) { look.choose(palette: i, for: style) }
                }
                Pick(name: "Your color", dot: look.ownColor(style), on: look.palette(style) == style.palettes.count) { look.choose(palette: style.palettes.count, for: style) }
                if look.palette(style) == style.palettes.count {
                    ColorPicker("Choose your color", selection: Binding(get: { Color.rgb(look.ownColor(style)) }, set: { if let c = $0.hex { look.choose(color: c, for: style) } }), supportsOpacity: false).labelsHidden()
                }
            }
            if Usage.shared.available {
                Divider()
                Toggle(isOn: Binding(get: { Usage.shared.share == true }, set: { Usage.shared.answer($0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Share which features you use")
                        Text(Usage.what).font(.ui(size: 14)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.toggleStyle(Flip()).controlSize(.small)
            }
        }
        .font(.ui(size: 15)).foregroundStyle(Color.plain)
        .padding(24).frame(width: 680, alignment: .leading).background(Backdrop()).tint(.amber)
        .preferredColorScheme(Look.bright ? .light : .dark)
    }
}

private extension Color {
    /// The color as red, green and blue in one number.
    var hex: Int? {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        return [c.redComponent, c.greenComponent, c.blueComponent].reduce(0) { $0 << 8 | Int((min(max($1, 0), 1) * 255).rounded()) }
    }
}

/// One of a few to pick from, with a drawing or a dot of its color.
private struct Pick: View {
    let name: String
    var icon: String?, dot: Int?
    let on: Bool, pick: () -> Void
    var body: some View {
        Button(action: pick) {
            HStack(spacing: 7) {
                if let icon { Image(systemName: icon) }
                if let dot { Circle().fill(Color.rgb(dot)).overlay { Circle().strokeBorder(on ? Color.onChosen : .veil(0.25), lineWidth: on ? 2 : 1) }.frame(width: 16, height: 16) }
                Text(name).fontWeight(on ? .bold : .regular).lineLimit(1).fixedSize()
            }
            .foregroundStyle(on ? Color.onChosen : .plain).padding(.horizontal, 12).padding(.vertical, 7)
            .background { Pill().fill(on ? AnyShapeStyle(chosenRow) : AnyShapeStyle(Color.veil(0.07))) }.contentShape(Pill())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A small drawing of the window in a theme, whatever theme is on.
private struct Sample: View {
    let theme: Theme
    var body: some View {
        let t = Look.shared.tones(theme), material = theme.style == .material, retro = theme == .retro
        let accent = Color.rgb(t.accent), line = theme.bright ? Color.black.opacity(0.25) : .white.opacity(0.3)
        let covers = [0x5B7FA6, 0xA65B6E, 0x5E9C78, 0x8F79B5, 0xB58A4F, 0x4F9AA0].map { Color.rgb($0) }
        VStack(spacing: 0) { if retro { titleBar(t.title).frame(height: 12) }; HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) { ForEach(0..<5, id: \.self) { i in Rectangle().fill(i == 1 ? accent : line).frame(width: i == 1 ? 34 : 27, height: 4) } }
                .padding(9).frame(width: 54, alignment: .topLeading).frame(maxHeight: .infinity, alignment: .top).background(Color.rgb(t.side))
            VStack(spacing: 9) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(0..<6, id: \.self) { i in
                        Group { if retro { Rectangle().fill(covers[i]) } else { RoundedRectangle(cornerRadius: material ? 9 : 5).fill(covers[i]) } }.frame(height: retro ? 27 : 31)
                    }
                }
                HStack(spacing: 2) {
                    if retro { ForEach(0..<9, id: \.self) { Rectangle().fill(accent.opacity($0 < 7 ? 1 : 0.2)).frame(height: 6) } }
                    else { Capsule().fill(line).frame(height: 4) }
                    Group { if retro { Rectangle().fill(Color.rgb(0x35883A)) } else { Capsule().fill(accent) } }.frame(width: 34, height: 12).padding(.leading, 5)
                }
            }.padding(retro ? 8 : 11).frame(maxHeight: .infinity, alignment: .top).background(Color.rgb(t.page))
        } }.clipShape(RoundedRectangle(cornerRadius: 8))
    }
}
