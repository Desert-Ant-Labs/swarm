import SwiftUI
import SwiftTerm

/// Colors and fonts: the brand palette, GitHub Dark and Light for the terminal, your monospaced font.
enum Theme {
    static let background = PlatformColor(hex: 0x101216)
    static let foreground = PlatformColor(hex: 0x8B949E)
    static let cursor = PlatformColor(hex: 0xC9D1D9)
    static let selection = PlatformColor(hex: 0x3B5070)
    /// The only hue in the UI: sage in dark mode, brand ink in light, where sage on cream is too faint.
    static let accentHex: UInt32 = 0xADB49C
    static let accent = adaptive(light: 0x0E1113, dark: accentHex)
    /// The send and stop buttons: cream in dark mode, ink in light.
    static let send = adaptive(light: 0x0E1113, dark: 0xFBFAF4)
    /// Text on an accent fill.
    static let onAccent = adaptive(light: 0xFBFAF4, dark: 0x0E1113)
    /// The app's background: cream in light mode, the terminal's dark in dark.
    static let canvas = adaptive(light: 0xFBFAF4, dark: 0x101216)
    /// Raised surfaces on the canvas: message bubbles, cards, code blocks.
    static let surface = adaptive(light: 0xF2F1EB, dark: 0x1B1E23)
    /// The session list, a step deeper than the canvas so it reads as its own layer.
    static let sidebar = adaptive(light: 0xF2F1EB, dark: 0x0B0D10)
    /// The selected row in the sidebar, a step above it.
    static let sidebarSelected = adaptive(light: 0xFCFBF7, dark: 0x1D2025)
    /// A hairline round the selected row.
    static let sidebarHairline = SwiftUI.Color.primary.opacity(0.07)
    /// Selected text: a soft blue, since the near-black accent selects in dark gray.
    static let textSelection = adaptive(light: 0x9CC3EE, dark: 0x3D6A9E)
    /// The one warm signal, terracotta, used only for agents waiting on you.
    static let attention = adaptive(light: SharedColors.attentionLight, dark: SharedColors.attentionDark)
    /// Keyboard hint keycaps.
    static let keyCap = adaptive(light: 0xFFFFFF, dark: 0x1D3236)
    /// The terminal's background, the same as `canvas`.
    static let terminal = adaptive(light: 0xFBFAF4, dark: 0x101216)

    /// The terminal's colors for one appearance.
    struct TerminalPalette {
        let background: PlatformColor
        let foreground: PlatformColor
        let cursor: PlatformColor
        let selection: PlatformColor
        let ansi: [UInt32]
        /// Contrast floor for program colors chosen for a dark background: 4.5:1 (WCAG AA) in light mode,
        /// none in dark, where colors stay exactly as sent.
        let minimumContrast: CGFloat

        var swiftTermColors: [SwiftTerm.Color] {
            ansi.map { v in
                SwiftTerm.Color(red8: UInt16((v >> 16) & 0xFF), green8: UInt16((v >> 8) & 0xFF), blue8: UInt16(v & 0xFF))
            }
        }
    }

    static let terminalDark = TerminalPalette(
        background: background, foreground: foreground,
        cursor: PlatformColor.white.withAlphaComponent(0.7), selection: selection,
        ansi: ansi, minimumContrast: 1)

    /// GitHub Light, with cream for paper and ink for text.
    static let terminalLight = TerminalPalette(
        background: PlatformColor(hex: 0xFBFAF4), foreground: PlatformColor(hex: 0x1F2328),
        cursor: PlatformColor(hex: 0x0E1113, alpha: 0.7), selection: PlatformColor(hex: 0xB6D7FF),
        ansi: [0x24292F, 0xCF222E, 0x116329, 0x4D2D00, 0x0969DA, 0x8250DF, 0x1B7C83, 0x6E7781,
               0x57606A, 0xA40E26, 0x1A7F37, 0x633C01, 0x218BFF, 0xA475F9, 0x3192AA, 0x8C959F],
        minimumContrast: 4.5)

    static func terminalPalette(dark: Bool) -> TerminalPalette {
        dark ? terminalDark : terminalLight
    }

    static func adaptive(light: UInt32, dark: UInt32) -> SwiftUI.Color {
        SwiftUI.Color(platformColor: .adaptive(light: light, dark: dark))
    }

    static let ansi: [UInt32] = [
        0x000000, 0xF78166, 0x56D364, 0xE3B341, 0x6CA4F8, 0xDB61A2, 0x2B7489, 0xFFFFFF,
        0x4D4D4D, 0xF78166, 0x56D364, 0xE3B341, 0x6CA4F8, 0xDB61A2, 0x2B7489, 0xFFFFFF,
    ]

    static var fontRegular: String { MonoFont.shared.regular ?? "Menlo-Regular" }

    /// The monospaced font for SwiftUI text, with contextual alternates and ligatures off so letters stay on the grid.
    static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        let bold = weight == .bold || weight == .semibold
        #if os(iOS)
        return Font(gridFont(monoUI(size, bold: bold)))
        #else
        return Font(gridFont(monoUI(size, bold: bold)) as CTFont)
        #endif
    }

    /// The font with contextual alternates (feature type 36) and common ligatures (type 1) off, so letters stay on the grid.
    static func gridFont(_ font: PlatformFont) -> PlatformFont {
        #if os(iOS)
        let off: [[UIFontDescriptor.FeatureKey: Int]] = [
            [.type: 36, .selector: 1],
            [.type: 1, .selector: 3],
        ]
        return UIFont(descriptor: font.fontDescriptor.addingAttributes([.featureSettings: off]), size: font.pointSize)
        #else
        let off: [[NSFontDescriptor.FeatureKey: Int]] = [
            [.typeIdentifier: 36, .selectorIdentifier: 1],
            [.typeIdentifier: 1, .selectorIdentifier: 3],
        ]
        return NSFont(descriptor: font.fontDescriptor.addingAttributes([.featureSettings: off]), size: font.pointSize) ?? font
        #endif
    }

    static func monoUI(_ size: CGFloat, bold: Bool = false, italic: Bool = false) -> PlatformFont {
        let name: String
        switch (bold, italic) {
        case (false, false): name = fontRegular
        case (true, false): name = fontBold
        case (false, true): name = fontItalic
        case (true, true): name = fontBoldItalic
        }
        guard MonoFont.shared.regular != nil, let font = PlatformFont(name: name, size: size) else {
            return .monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular)
        }
        return font
    }

    private static var fontBold: String { MonoFont.shared.bold ?? fontRegular }
    private static var fontItalic: String { MonoFont.shared.italic ?? fontRegular }
    private static var fontBoldItalic: String { MonoFont.shared.boldItalic ?? fontBold }
}

/// Your own monospaced font, if the build copied one in (SWARM_FONT, see scripts/fonts.sh):
/// every .ttf and .otf in the app, registered once and sorted into its four styles by their
/// traits. With none, the app uses SF Mono.
final class MonoFont: Sendable {
    static let shared = MonoFont()
    let regular: String?
    let bold: String?
    let italic: String?
    let boldItalic: String?
    /// The family's name, for Settings.
    let family: String

    private init() {
        let urls = ["ttf", "otf"].flatMap { Bundle.main.urls(forResourcesWithExtension: $0, subdirectory: nil) ?? [] }
        var styles: [Int: String] = [:]
        var families: [Int: String] = [:]
        for url in urls {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] else { continue }
            for d in descriptors {
                guard let name = CTFontDescriptorCopyAttribute(d, kCTFontNameAttribute) as? String else { continue }
                let traits = CTFontDescriptorCopyAttribute(d, kCTFontTraitsAttribute) as? [CFString: Any]
                let symbolic = CTFontSymbolicTraits(rawValue: (traits?[kCTFontSymbolicTrait] as? UInt32) ?? 0)
                let style = (symbolic.contains(.traitBold) ? 1 : 0) + (symbolic.contains(.traitItalic) ? 2 : 0)
                if styles[style] == nil {
                    styles[style] = name
                    families[style] = CTFontDescriptorCopyAttribute(d, kCTFontFamilyNameAttribute) as? String
                }
            }
        }
        regular = styles[0]
        bold = styles[1]
        italic = styles[2]
        boldItalic = styles[3]
        family = styles[0] == nil ? "SF Mono" : families[0] ?? "Custom"
    }
}

extension View {
    /// The monospaced font on the character grid; zero kerning stops kern pairs nudging letters out of their columns.
    func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> some View {
        font(Theme.mono(size, weight: weight)).kerning(0)
    }
}

extension View {
    /// Tints selectable text with `Theme.textSelection`; the app's tint is the accent, which
    /// SwiftUI also uses for the selection.
    func selectableTextTint() -> some View { tint(Theme.textSelection) }
}
