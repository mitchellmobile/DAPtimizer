import SwiftUI

/// How the app looks: its colours and the shapes of its panels, buttons and meters. Everything on screen asks here.
enum Theme: String, CaseIterable, Identifiable {
    case dark, light, material, retro
    var id: String { rawValue }
    var name: String { switch self { case .dark: "Dark"; case .light: "Light"; case .material: "Material You"; case .retro: "Retro" } }
    var about: String {
        switch self {
        case .dark: "Warm colors on near black"
        case .light: "White, silver and blue, like the iTunes of old"
        case .material: "Soft violet, bold words and round shapes, like Android"
        case .retro: "Winamp on Windows XP: blue title bars, a green and black display, and square buttons"
        }
    }
}

@Observable final class Look: @unchecked Sendable {
    static let shared = Look()
    var theme = Theme(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "") ?? .dark { didSet { UserDefaults.standard.set(theme.rawValue, forKey: "theme") } }
    static var now: Theme { shared.theme }
    static var retro: Bool { shared.theme == .retro }
    static var light: Bool { shared.theme == .light }
    static var material: Bool { shared.theme == .material }
    /// Whether the page is bright, with dark words on it.
    static var bright: Bool { light || material }
}

extension Color {
    static func rgb(_ hex: Int) -> Color { Color(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
    private static func pick(_ dark: Int, _ light: Int, _ material: Int, _ retro: Int) -> Color {
        switch Look.now { case .dark: rgb(dark); case .light: rgb(light); case .material: rgb(material); case .retro: rgb(retro) }
    }

    static var amber: Color { pick(0xFFB045, 0x1B62C8, 0x6750A4, 0x19E84F) }   // what the eye should go to
    static var coral: Color { pick(0xFF6B61, 0xC0301C, 0xB3261E, 0xFFA07A) }   // trouble
    static var mint2: Color { pick(0x6BD9A6, 0x1A7F45, 0x146C43, 0x19E84F) }   // done
    static var ink: Color { pick(0x131217, 0xFFFFFF, 0xFEF7FF, 0x06070B) }     // the page
    static var raised: Color { pick(0x29272E, 0xFFFFFF, 0xF7F2FA, 0x33344A) }  // what floats above it
    static var onWarm: Color { pick(0x131217, 0xFFFFFF, 0xFFFFFF, 0xFFFFFF) }  // words on the main button
    /// Words on the open row of the sidebar, and on the rows that aren't.
    static var onChosen: Color { Look.material ? .rgb(0x1D1B20) : .white }
    static var plain: Color { Look.material ? .rgb(0x1D1B20) : Look.light ? .rgb(0x16181C) : .primary }
    /// A faint layer over the page: white on dark themes, black on bright ones.
    static func veil(_ x: Double) -> Color { Look.bright ? .black.opacity(x) : .white.opacity(x) }
    /// The shadow under covers and cards, softer where the page is bright.
    static func shade(_ x: Double) -> Color { .black.opacity(Look.bright ? x * 0.4 : x) }
}

/// One flat color, where another theme has a gradient.
private func flat(_ hex: Int) -> LinearGradient { LinearGradient(colors: [.rgb(hex), .rgb(hex)], startPoint: .top, endPoint: .bottom) }

/// The main button, the meters and what's picked.
var warm: LinearGradient {
    switch Look.now {
    case .dark: flat(0xFFB045)
    case .light: flat(0x2467D0)
    case .material: flat(0x6750A4)
    case .retro: LinearGradient(stops: [.init(color: .rgb(0x6DBB62), location: 0), .init(color: .rgb(0x35883A), location: 0.3), .init(color: .rgb(0x277A2C), location: 0.75), .init(color: .rgb(0x1D6324), location: 1)], startPoint: .top, endPoint: .bottom)
    }
}

/// The retro theme: the blue of the title and task bars, the slate of its panels, the grey of its buttons, and the light and dark edges that make them stand out.
let luna = LinearGradient(stops: [.init(color: .rgb(0x4C8DF5), location: 0), .init(color: .rgb(0x1F5AD6), location: 0.12), .init(color: .rgb(0x1A4FC8), location: 0.55), .init(color: .rgb(0x1C55D0), location: 0.88), .init(color: .rgb(0x103A96), location: 1)], startPoint: .top, endPoint: .bottom)
let slate = LinearGradient(colors: [.rgb(0x41425C), .rgb(0x29293D)], startPoint: .top, endPoint: .bottom)
private let chrome = LinearGradient(colors: [.rgb(0xE4E7EE), .rgb(0xA9AFBF)], startPoint: .top, endPoint: .bottom)
let bevel = LinearGradient(stops: [.init(color: .white.opacity(0.85), location: 0), .init(color: .white.opacity(0.35), location: 0.45), .init(color: .black.opacity(0.55), location: 0.55), .init(color: .black, location: 1)], startPoint: .top, endPoint: .bottom)
private let sunk = LinearGradient(colors: [.black, .rgb(0x15151F), .rgb(0x77799A)], startPoint: .top, endPoint: .bottom)
/// The open row of the sidebar.
var chosenRow: LinearGradient { Look.retro ? LinearGradient(colors: [.rgb(0x2F5FD8), .rgb(0x1B3FB4)], startPoint: .top, endPoint: .bottom) : Look.material ? flat(0xD9C9F5) : warm }

extension Font {
    /// Every size in the app comes through here. The retro theme writes in Tahoma, the typeface of Windows XP, and Material You makes every strong word bold.
    static func ui(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        guard Look.retro, design == .default else { return .system(size: size, weight: Look.material && (weight == .medium || weight == .semibold) ? .bold : weight, design: design) }
        return .custom(weight == .regular || weight == .light ? "Tahoma" : "Tahoma-Bold", fixedSize: size * 0.96)
    }
}

extension ShapeStyle where Self == Color {
    /// Quieter words. The Mac's own greys are half see-through, too faint on the light theme's grey.
    static var quiet: Color { Look.material ? .rgb(0x49454F) : Look.light ? .rgb(0x474D57) : Look.retro ? .rgb(0xC9D3CC) : Color.secondary }
    static var faint: Color { Look.material ? .rgb(0x67626F) : Look.light ? .rgb(0x646B77) : Look.retro ? .rgb(0x9AA59E) : Color(nsColor: .tertiaryLabelColor) }
}

/// The bar along the top: silver in the light theme, pale violet in Material You, a blue title bar in the retro one.
struct TopBar: ViewModifier {
    func body(content: Content) -> some View {
        if Look.bright { content.toolbarBackground(barColor, for: .windowToolbar).toolbarBackground(.visible, for: .windowToolbar) } else if Look.retro { content.toolbarBackground(luna, for: .windowToolbar).toolbarBackground(.visible, for: .windowToolbar) } else { content }
    }
}

/// The bars along the top and bottom, and the sidebar, on a bright page.
var barColor: Color { .rgb(Look.material ? 0xF0E9F7 : 0xE3E6EA) }
var sideColor: Color { .rgb(Look.material ? 0xF0E9F7 : 0xD6DDE6) }

// MARK: Shapes

/// A panel: round corners, rounder in Material You, or square ones in the retro theme.
struct Box: InsettableShape {
    var radius: CGFloat, inset: CGFloat = 0
    init(_ radius: CGFloat) { self.radius = radius }
    func inset(by n: CGFloat) -> Box { var b = self; b.inset += n; return b }
    func path(in rect: CGRect) -> Path {
        RoundedRectangle(cornerRadius: max(0, (Look.retro ? min(radius, 2) : Look.material && radius < 20 ? radius * 1.6 : radius) - inset), style: .continuous).path(in: rect.insetBy(dx: inset, dy: inset))
    }
}

/// A button or a badge: a capsule, or a square plate in the retro theme.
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
    var body: some View { if Look.retro { luna } else if Look.bright { barColor } else { Rectangle().fill(.bar) } }
}

/// The panel that holds the player's settings.
struct Panel: ViewModifier {
    func body(content: Content) -> some View {
        content.foregroundStyle(Look.retro ? Color.amber : .primary).background {
            if Look.retro { Box(2).fill(Color.black).overlay { Box(2).strokeBorder(sunk, lineWidth: 2) } }
            else if Look.light { Box(12).fill(Color.white).overlay { Box(12).strokeBorder(Color.veil(0.2)) } }
            else if Look.material { Box(12).fill(Color.raised).overlay { Box(12).strokeBorder(Color.rgb(0xCAC4D0)) } }
            else { Box(14).fill(Color.veil(0.06)) }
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
            .font(.ui(size: 15, weight: .semibold)).foregroundStyle(Color.onWarm)
            .padding(.horizontal, 18).padding(.vertical, 9)
            .background(warm, in: Pill())
            .overlay { if Look.retro { Pill().strokeBorder(bevel, lineWidth: 1.5) } }
            .brightness(configuration.isPressed ? -0.1 : 0)
            .opacity(enabled ? 1 : 0.4)
            .contentShape(Pill())
    }
}

/// Ordinary buttons: the Mac's own, flat plates on a bright page, or beveled ones in the retro theme.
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
            .font(.ui(size: small ? 13.5 : 15, weight: .medium)).foregroundStyle(Color.rgb(Look.material ? 0x1D1B20 : 0x16181C)).lineLimit(1)
            .padding(.horizontal, big ? 15 : small ? 9 : 12).padding(.vertical, big ? 7 : small ? 3 : 5)
            .background { if Look.material { Pill().fill(Color.rgb(0xE8DEF8)) } else if Look.light { Box(6).fill(Color.white).overlay { Box(6).strokeBorder(Color.black.opacity(0.28)) } } else { Box(6).fill(chrome).overlay { Box(6).strokeBorder(bevel, lineWidth: 1.5) } } }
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
                        .overlay { if configuration.isOn { Rectangle().fill(Color.amber).padding(4).shadow(color: .amber, radius: 3) } }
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
        VStack(alignment: .leading, spacing: 14) {
            Text("Appearance").font(.ui(size: 16, weight: .semibold))
            HStack(alignment: .top, spacing: 14) {
                ForEach(Theme.allCases) { t in
                    let on = Look.now == t
                    Button { Look.shared.theme = t } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Sample(theme: t).frame(height: 104).overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(on ? Color.amber : Color.veil(0.15), lineWidth: on ? 3 : 1) }
                            HStack(spacing: 6) { Image(systemName: on ? "largecircle.fill.circle" : "circle").foregroundStyle(on ? Color.amber : .quiet); Text(t.name).font(.ui(size: 15, weight: .medium)) }
                            Text(t.about).font(.ui(size: 13.5)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                        }.frame(width: 166, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("\(t.name) theme").accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .padding(24).background(Backdrop()).tint(.amber)
        .preferredColorScheme(Look.bright ? .light : .dark)
    }
}

/// A small drawing of the window in a theme, whatever theme is on.
private struct Sample: View {
    let theme: Theme
    var body: some View {
        let light = theme == .light, material = theme == .material, retro = theme == .retro
        let page = Color.rgb(light ? 0xFFFFFF : material ? 0xFEF7FF : retro ? 0x06070B : 0x131217), side = Color.rgb(light ? 0xD6DDE6 : material ? 0xF0E9F7 : retro ? 0x33344A : 0x26242B)
        let accent = Color.rgb(light ? 0x2467D0 : material ? 0x6750A4 : retro ? 0x19E84F : 0xFFB045), line = light || material ? Color.black.opacity(0.25) : .white.opacity(0.3)
        let covers = [0x5B7FA6, 0xA65B6E, 0x5E9C78, 0x8F79B5, 0xB58A4F, 0x4F9AA0].map { Color.rgb($0) }
        VStack(spacing: 0) { if retro { luna.frame(height: 12) }; HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) { ForEach(0..<5, id: \.self) { i in Rectangle().fill(i == 1 ? accent : line).frame(width: i == 1 ? 30 : 24, height: 4) } }
                .padding(8).frame(width: 46, alignment: .topLeading).frame(maxHeight: .infinity, alignment: .top).background(side)
            VStack(spacing: 8) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 3), spacing: 7) {
                    ForEach(0..<6, id: \.self) { i in
                        Group { if retro { Rectangle().fill(covers[i]) } else { RoundedRectangle(cornerRadius: material ? 9 : 5).fill(covers[i]) } }.frame(height: retro ? 24 : 28)
                    }
                }
                HStack(spacing: 2) {
                    if retro { ForEach(0..<9, id: \.self) { Rectangle().fill(Color.rgb($0 < 6 ? 0x7BE04A : 0xFFD23F).opacity($0 < 7 ? 1 : 0.2)).frame(height: 6) } }
                    else { Capsule().fill(line).frame(height: 4) }
                    Group { if retro { Rectangle().fill(Color.rgb(0x35883A)) } else { Capsule().fill(accent) } }.frame(width: 30, height: 11).padding(.leading, 5)
                }
            }.padding(retro ? 7 : 10).frame(maxHeight: .infinity, alignment: .top).background(page)
        } }.clipShape(RoundedRectangle(cornerRadius: 8))
    }
}
