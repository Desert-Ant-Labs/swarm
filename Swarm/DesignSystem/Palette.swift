import Foundation

/// Every color the app draws, as light and dark hex values. `Theme` turns these into SwiftUI
/// colors and nothing else in the app names a hex value, so a new theme is another `Palette`.
struct Palette: Sendable {
    /// One swatch: its light and dark appearance.
    struct Pair: Sendable {
        let light: UInt32
        let dark: UInt32
        init(light: UInt32, dark: UInt32) { self.light = light; self.dark = dark }
        /// The same value in both appearances.
        init(_ both: UInt32) { self.init(light: both, dark: both) }
    }

    // MARK: Surfaces and text

    /// The only hue in the UI.
    var accent: Pair
    /// Text and icons on an accent fill.
    var onAccent: Pair
    /// The send and stop buttons.
    var send: Pair
    /// The app's background.
    var canvas: Pair
    /// A file open to read: a step closer to white than the canvas in light mode, the canvas in dark.
    var document: Pair
    /// Raised surfaces on the canvas: message bubbles, cards, code blocks.
    var surface: Pair
    /// Floating surfaces: menus, popovers, the composer.
    var elevated: Pair
    /// The session list, a step deeper than the canvas.
    var sidebar: Pair
    /// The selected row in the sidebar, a step above it.
    var sidebarSelected: Pair
    /// A group's card in the sidebar: a touch above the sidebar, well under a selected row, so the row still stands out.
    var sidebarGroup: Pair
    /// A group card's edge.
    var sidebarGroupEdge: Double
    /// Selected text.
    var textSelection: Pair
    /// The one warm signal, for agents waiting on you.
    var attention: Pair
    /// Amber, for something filling up, such as a plan window past 80%.
    var warning: Pair
    /// For actions that delete or end something.
    var destructive: Pair
    /// Text and icons on a destructive fill.
    var onDestructive: Pair
    /// Secondary actions that need a fill, like Rename beside End in a swipe.
    var neutral: Pair
    /// Keyboard hint keycaps.
    var keyCap: Pair
    /// Links in Markdown.
    var link: Pair
    /// Behind full-screen images and a host's screen.
    var backdrop: Pair
    /// Marks drawn over images and the backdrop: a pointer, a spinner on a thumbnail.
    var onBackdrop: Pair

    // MARK: Shades of the text color

    /// Opacities of the primary text color, for lines and fills that follow light and dark.
    struct Shades: Sendable {
        /// Strokes round cards, rows and images.
        var hairline: Double
        /// Quiet fills: chips, controls, wells.
        var fill: Double
        /// The empty part of a ring or bar.
        var track: Double
    }
    var shades: Shades

    // MARK: Content

    /// Syntax highlighting.
    struct Code: Sendable {
        var keyword, string, comment, number, type, call, tag, attribute, punctuation: Pair
    }
    var code: Code

    /// Added and removed lines in diffs and patches: the counts and marks, then the fills.
    struct Diff: Sendable {
        var added, removed: Pair
        var addedLine, removedLine, addedWord, removedWord, addedGutter, removedGutter: Pair
    }
    var diff: Diff

    /// The colors a session can be tagged with, by slot.
    struct Tags: Sendable {
        var red, orange, yellow, sage, green, forest, seafoam, sky, blue, navy, purple, silver, gray, graphite: UInt32
    }
    var tags: Tags

    /// Personal data found in an image: amber for addresses, red for money and identity.
    var caution: Pair
    var danger: Pair

    /// The terminal, one palette per appearance.
    struct Terminal: Sendable {
        var background, foreground, selection: UInt32
        var cursor: UInt32
        var cursorAlpha: Double
        /// The 16 ANSI colors.
        var ansi: [UInt32]
    }
    var terminalDark: Terminal
    var terminalLight: Terminal
}

extension Palette {
    /// Desert Ant: cream and ink, sage as the one hue, terracotta for attention. The terminal is
    /// GitHub Dark and Light, and code is close to Xcode's default themes.
    static let swarm = Palette(
        accent: Pair(light: 0x0E1113, dark: 0xADB49C),
        onAccent: Pair(light: 0xFBFAF4, dark: 0x0E1113),
        send: Pair(light: 0x0E1113, dark: 0xFBFAF4),
        canvas: Pair(light: 0xFBFAF4, dark: 0x101216),
        document: Pair(light: 0xFEFDFA, dark: 0x101216),
        surface: Pair(light: 0xF2F1EB, dark: 0x1B1E23),
        elevated: Pair(light: 0xFFFFFF, dark: 0x1F2227),
        sidebar: Pair(light: 0xF2F1EB, dark: 0x0B0D10),
        sidebarSelected: Pair(light: 0xFFFEFB, dark: 0x212429),
        sidebarGroup: Pair(light: 0xF8F7F2, dark: 0x16181C),
        sidebarGroupEdge: 0.1,
        // A tint, not the highlight: the system draws selected text on a translucent wash of it,
        // so a pale blue washed out again nearly vanishes.
        textSelection: Pair(light: 0x2F6FD6, dark: 0x5B9CF2),
        attention: Pair(light: SharedColors.attentionLight, dark: SharedColors.attentionDark),
        warning: Pair(light: 0xB86E00, dark: 0xF2A33A),
        destructive: Pair(light: 0xD93025, dark: 0xFF6B60),
        onDestructive: Pair(light: 0xFFFFFF, dark: 0x0E1113),
        neutral: Pair(light: 0x8C8A84, dark: 0x6E6C67),
        keyCap: Pair(light: 0xFFFFFF, dark: 0x1D3236),
        link: Pair(light: 0x1C525D, dark: 0x6CA4F8),
        backdrop: Pair(0x000000),
        onBackdrop: Pair(0xFFFFFF),
        shades: Shades(hairline: 0.08, fill: 0.06, track: 0.12),
        code: Code(
            keyword: Pair(light: 0x9B2393, dark: 0xFC5FA3),
            string: Pair(light: 0xC41A16, dark: 0xFC6A5D),
            comment: Pair(light: 0x6C7986, dark: 0x7F8C98),
            number: Pair(light: 0x1C00CF, dark: 0xD0BF69),
            type: Pair(light: 0x0B4F79, dark: 0x5DD8FF),
            call: Pair(light: 0x326D74, dark: 0x67B7A4),
            tag: Pair(light: 0x0E0EFF, dark: 0x6BDFFF),
            attribute: Pair(light: 0x815F03, dark: 0xD0A8FF),
            punctuation: Pair(light: 0x8A8D90, dark: 0x8A8F96)),
        diff: Diff(
            added: Pair(light: 0xC41A16, dark: 0xFC6A5D),
            removed: Pair(light: 0x1C00CF, dark: 0xD0BF69),
            addedLine: Pair(light: 0xE4EFE6, dark: 0x1F3326),
            removedLine: Pair(light: 0xF6E3DB, dark: 0x3A2420),
            addedWord: Pair(light: 0xBFDDC6, dark: 0x2F5A3B),
            removedWord: Pair(light: 0xEDC3B2, dark: 0x6B3529),
            addedGutter: Pair(light: 0xD6E8DA, dark: 0x1A2C20),
            removedGutter: Pair(light: 0xF0D8CE, dark: 0x33201C)),
        tags: Tags(
            red: 0xD2452F, orange: 0xE38A2C, yellow: 0xD8B032, sage: 0x8EB089, green: 0x5E9A55,
            forest: 0x3F6E4A, seafoam: 0x5A9C94, sky: 0x76A3D3, blue: 0x3B78C2, navy: 0x2F4D80,
            purple: 0x8B62C4, silver: 0xB9B7B0, gray: 0x8C8A84, graphite: 0x5C5B57),
        caution: Pair(light: 0xF29D0B, dark: 0xFFB43A),
        danger: Pair(light: 0xD93025, dark: 0xFF6B60),
        terminalDark: Terminal(
            background: 0x101216, foreground: 0x8B949E, selection: 0x3B5070,
            cursor: 0xFFFFFF, cursorAlpha: 0.7,
            ansi: [0x000000, 0xF78166, 0x56D364, 0xE3B341, 0x6CA4F8, 0xDB61A2, 0x2B7489, 0xFFFFFF,
                   0x4D4D4D, 0xF78166, 0x56D364, 0xE3B341, 0x6CA4F8, 0xDB61A2, 0x2B7489, 0xFFFFFF]),
        terminalLight: Terminal(
            background: 0xFBFAF4, foreground: 0x1F2328, selection: 0xB6D7FF,
            cursor: 0x0E1113, cursorAlpha: 0.7,
            ansi: [0x24292F, 0xCF222E, 0x116329, 0x4D2D00, 0x0969DA, 0x8250DF, 0x1B7C83, 0x6E7781,
                   0x57606A, 0xA40E26, 0x1A7F37, 0x633C01, 0x218BFF, 0xA475F9, 0x3192AA, 0x8C959F]))
}
