import SwiftUI
import SwiftTerm

/// Colors and fonts. Every color comes from `palette`: views read `Theme`, never a hex value or a
/// system color, so a new theme is another `Palette`.
enum Theme {
    static let palette = Palette.swarm

    // MARK: Colors

    /// The only hue in the UI: sage in dark mode, brand ink in light, where sage on cream is too faint.
    static let accent = color(palette.accent)
    /// Text on an accent fill.
    static let onAccent = color(palette.onAccent)
    /// The send and stop buttons: cream in dark mode, ink in light.
    static let send = color(palette.send)
    /// The app's background: cream in light mode, the terminal's dark in dark.
    static let canvas = color(palette.canvas)
    /// A file open to read: Markdown, text and code, a step closer to white than the canvas.
    static let document = color(palette.document)
    /// The terminal's background, the same as `canvas`.
    static let terminal = canvas
    /// Raised surfaces on the canvas: message bubbles, cards, code blocks.
    static let surface = color(palette.surface)
    /// Floating surfaces: white on the light canvas, a step above the canvas in dark.
    static let elevated = color(palette.elevated)
    /// The session list, a step deeper than the canvas so it reads as its own layer.
    static let sidebar = color(palette.sidebar)
    /// The selected row in the sidebar, a step above it.
    static let sidebarSelected = color(palette.sidebarSelected)
    /// A group's card in the sidebar, and its edge.
    static let sidebarGroup = color(palette.sidebarGroup)
    static let sidebarGroupEdge = SwiftUI.Color.primary.opacity(palette.sidebarGroupEdge)
    /// Selected text: a soft blue, since the near-black accent selects in dark gray.
    static let textSelection = color(palette.textSelection)
    /// The one warm signal, terracotta, used only for agents waiting on you.
    static let attention = color(palette.attention)
    /// Amber: something filling up, such as a plan window past 80%. Not terracotta, which means
    /// an agent waits on you.
    static let warning = color(palette.warning)
    /// Actions that delete or end something.
    static let destructive = color(palette.destructive)
    static let onDestructive = color(palette.onDestructive)
    /// Secondary actions that need a fill, like Rename beside End in a swipe.
    static let neutral = color(palette.neutral)
    /// Keyboard hint keycaps.
    static let keyCap = color(palette.keyCap)
    /// Links in Markdown.
    static let link = color(palette.link)
    /// Behind full-screen images and a host's screen.
    static let backdrop = color(palette.backdrop)
    /// Marks over images and the backdrop.
    static let onBackdrop = color(palette.onBackdrop)

    /// Strokes round cards, rows and images.
    static let hairline = SwiftUI.Color.primary.opacity(palette.shades.hairline)
    /// Quiet fills: chips, controls, wells.
    static let fill = SwiftUI.Color.primary.opacity(palette.shades.fill)
    /// The empty part of a ring or bar.
    static let track = SwiftUI.Color.primary.opacity(palette.shades.track)

    /// Syntax highlighting.
    enum Code {
        static let keyword = color(palette.code.keyword)
        static let string = color(palette.code.string)
        static let comment = color(palette.code.comment)
        static let number = color(palette.code.number)
        static let type = color(palette.code.type)
        static let call = color(palette.code.call)
        static let tag = color(palette.code.tag)
        static let attribute = color(palette.code.attribute)
        static let punctuation = color(palette.code.punctuation)
    }

    /// Added and removed lines in diffs and patches.
    enum Diff {
        static let added = color(palette.diff.added)
        static let removed = color(palette.diff.removed)
        static let addedLine = color(palette.diff.addedLine)
        static let removedLine = color(palette.diff.removedLine)
        static let addedWord = color(palette.diff.addedWord)
        static let removedWord = color(palette.diff.removedWord)
        static let addedGutter = color(palette.diff.addedGutter)
        static let removedGutter = color(palette.diff.removedGutter)
    }

    /// A swatch that follows light and dark.
    static func color(_ pair: Palette.Pair) -> SwiftUI.Color {
        SwiftUI.Color(platformColor: platformColor(pair))
    }

    static func platformColor(_ pair: Palette.Pair) -> PlatformColor {
        .adaptive(light: pair.light, dark: pair.dark)
    }

    /// A swatch that's the same in light and dark.
    static func color(_ hex: UInt32) -> SwiftUI.Color {
        SwiftUI.Color(platformColor: PlatformColor(hex: hex))
    }

    // MARK: Terminal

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

        init(_ t: Palette.Terminal, minimumContrast: CGFloat) {
            background = PlatformColor(hex: t.background)
            foreground = PlatformColor(hex: t.foreground)
            cursor = PlatformColor(hex: t.cursor, alpha: CGFloat(t.cursorAlpha))
            selection = PlatformColor(hex: t.selection)
            ansi = t.ansi
            self.minimumContrast = minimumContrast
        }

        var swiftTermColors: [SwiftTerm.Color] {
            ansi.map { v in
                SwiftTerm.Color(red8: UInt16((v >> 16) & 0xFF), green8: UInt16((v >> 8) & 0xFF), blue8: UInt16(v & 0xFF))
            }
        }
    }

    static let terminalDark = TerminalPalette(palette.terminalDark, minimumContrast: 1)
    static let terminalLight = TerminalPalette(palette.terminalLight, minimumContrast: 4.5)

    static func terminalPalette(dark: Bool) -> TerminalPalette {
        dark ? terminalDark : terminalLight
    }

    // MARK: Fonts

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
