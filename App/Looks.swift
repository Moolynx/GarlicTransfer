import SwiftUI
import UIKit

/// A colour as one number: 0xRRGGBB.
typealias ColourCode = UInt32

extension Color {
    init(code: ColourCode) {
        func part(_ shift: ColourCode) -> Double { Double(code >> shift & 0xFF) / 255 }
        self.init(red: part(16), green: part(8), blue: part(0))
    }

    /// What this colour looks like on a light or a dark page.
    func code(on scheme: ColorScheme) -> ColourCode {
        let shown = UIColor(self).resolvedColor(with: UITraitCollection(userInterfaceStyle: scheme == .light ? .light : .dark))
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        shown.getRed(&red, green: &green, blue: &blue, alpha: nil)
        return [red, green, blue].reduce(0) { $0 << 8 | ColourCode((max(0, min(1, $1)) * 255).rounded()) }
    }

    /// Black or white, whichever is easier to read on this colour.
    func words(on scheme: ColorScheme) -> Color {
        let code = code(on: scheme)
        // How bright a colour looks, the way the web's rules for contrast count it.
        let bright = zip([16, 8, 0] as [ColourCode], [0.2126, 0.7152, 0.0722]).reduce(0.0) { sum, part in
            let value = Double(code >> part.0 & 0xFF) / 255
            return sum + part.1 * (value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4))
        }
        return bright > 0.179 ? .black : .white
    }
}

/// The ready-made themes. Their names are those of the app icons.
enum Theme: String, Codable, CaseIterable {
    case golden, classic, spicy, chill, evil, green, onion, neon

    var name: String {
        switch self {
        case .golden: return "Golden Garlic"
        case .classic: return "Garlic Classic"
        case .spicy: return "Spicy Garlic"
        case .chill: return "Chill Onion"
        case .evil: return "Evil Onion"
        case .green: return "Green Onion"
        case .onion: return "Onion"
        case .neon: return "Neon Green"
        }
    }

    /// The page, the cards on it, and the colour for everything one can tap.
    private var colours: [ColourCode] {
        switch self {
        case .golden: return [0x131417, 0x1B1D21, 0xE6BE63]
        case .classic: return [0x0B0F14, 0x161D27, 0x4A90D9]
        case .spicy: return [0x0A1117, 0x16242E, 0xAD5260]
        case .chill: return [0x101316, 0x1B2328, 0x64D2E0]
        case .evil: return [0x17101E, 0x281B34, 0xC28AFF]
        case .green: return [0x101811, 0x18291D, 0x8ADE72]
        case .onion: return [0xFAFAFA, 0xF0F3F7, 0x246CA8]
        case .neon: return [0x000000, 0x101410, 0x39FF14]
        }
    }

    /// Most themes were made for the dark. On the other side they only bring their accent along.
    private var home: ColorScheme { self == .onion ? .light : .dark }
    func ground(_ scheme: ColorScheme) -> Color {
        scheme == home ? Color(code: colours[0]) : scheme == .light ? Color(uiColor: .systemGroupedBackground) : Color(code: Theme.classic.colours[0])
    }
    func card(_ scheme: ColorScheme) -> Color {
        scheme == home ? Color(code: colours[1]) : scheme == .light ? Color(uiColor: .secondarySystemGroupedBackground) : Color(code: Theme.classic.colours[1])
    }
    var button: Color { Color(code: colours[2]) }
    /// The same colour for words and symbols. Yellow ones cannot be read on white.
    func accent(_ scheme: ColorScheme) -> Color { self == .golden && scheme == .light ? Color(code: 0x8F6300) : button }
}

/// How the app looks: a theme, and one's own colours on top of it.
struct Looks: Codable, Equatable {
    enum Mode: String, Codable, CaseIterable {
        case automatic = "Automatic", light = "Light", dark = "Dark"
        var scheme: ColorScheme? { self == .light ? .light : self == .dark ? .dark : nil }
    }
    enum Part: String, Codable { case accent, button, card, ground }

    var mode = Mode.automatic
    private(set) var theme = Theme.golden
    private var own: [String: ColourCode] = [:]

    var isOwn: Bool { !own.isEmpty }
    var name: String { isOwn ? "Custom Theme" : theme.name }

    mutating func use(_ next: Theme) {
        theme = next
        own = [:]
        // It would not be neon in the light.
        if next == .neon { mode = .dark }
    }
    mutating func use(_ colour: Color, for part: Part, on scheme: ColorScheme) { own[part.rawValue] = colour.code(on: scheme) }
    private func own(_ part: Part) -> Color? { own[part.rawValue].map { Color(code: $0) } }

    func colours(_ scheme: ColorScheme, covers: Bool) -> PadLook {
        let button = own(.button) ?? theme.button
        return PadLook(ground: own(.ground) ?? theme.ground(scheme), raised: own(.card) ?? theme.card(scheme), accent: own(.accent) ?? theme.accent(scheme),
                       button: button, onButton: button.words(on: scheme), covers: covers)
    }

    private static let key = "looks"
    static func load() -> Looks { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Looks.self, from: $0) } ?? Looks() }
    func keep() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key) }
}

/// The filled button of a page. The system would write white on yellow.
struct MainButton: ViewModifier {
    let color: Color
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled

    func body(content: Content) -> some View {
        content.buttonStyle(.borderedProminent).tint(color).foregroundStyle(enabled ? color.words(on: scheme) : Color.secondary)
    }
}

/// Things next to each other, or below each other where there is little room.
struct RoomStack<Content: View>: View {
    let narrow: Bool
    var below: CGFloat?
    var beside: CGFloat?
    @ViewBuilder let content: () -> Content

    var body: some View {
        let layout = narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: below)) : AnyLayout(HStackLayout(spacing: beside))
        layout { content() }
    }
}
