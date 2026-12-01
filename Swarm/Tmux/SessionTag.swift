import SwiftUI

/// The colors a session can be tagged with: slightly muted hues, shades from green to blue, and three grays.
/// Stored by slot name, so existing tags survive a palette change.
enum SessionTag: String, CaseIterable, Identifiable {
    case red, orange, yellow, sage, green, forest, seafoam, sky, blue, navy, purple, silver, gray, graphite
    var id: String { rawValue }
    var label: String { rawValue.capitalized }

    var color: Color {
        switch self {
        case .red: Color(platformColor: PlatformColor(hex: 0xD2452F))
        case .orange: Color(platformColor: PlatformColor(hex: 0xE38A2C))
        case .yellow: Color(platformColor: PlatformColor(hex: 0xD8B032))
        case .sage: Color(platformColor: PlatformColor(hex: 0x8EB089))
        case .green: Color(platformColor: PlatformColor(hex: 0x5E9A55))
        case .forest: Color(platformColor: PlatformColor(hex: 0x3F6E4A))
        case .seafoam: Color(platformColor: PlatformColor(hex: 0x5A9C94))
        case .sky: Color(platformColor: PlatformColor(hex: 0x76A3D3))
        case .blue: Color(platformColor: PlatformColor(hex: 0x3B78C2))
        case .navy: Color(platformColor: PlatformColor(hex: 0x2F4D80))
        case .purple: Color(platformColor: PlatformColor(hex: 0x8B62C4))
        case .silver: Color(platformColor: PlatformColor(hex: 0xB9B7B0))
        case .gray: Color(platformColor: PlatformColor(hex: 0x8C8A84))
        case .graphite: Color(platformColor: PlatformColor(hex: 0x5C5B57))
        }
    }
}
