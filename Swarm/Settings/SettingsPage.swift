import SwiftUI

/// The pages of Settings, the same on every device: the Mac's sidebar and the list on
/// iPhone and iPad.
enum SettingsPage: String, CaseIterable, Identifiable, Hashable {
    case general, conversation, notifications, hosts, devices, terminal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .conversation: "Conversation"
        case .notifications: "Notifications"
        case .hosts: "Hosts"
        case .devices: "Devices"
        case .terminal: "Terminal"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .conversation: "bubble.left.and.bubble.right.fill"
        case .notifications: "bell.badge.fill"
        case .hosts: "server.rack"
        case .devices: "key.fill"
        case .terminal: "apple.terminal.fill"
        }
    }

    /// The tile's color, as System Settings colors its own.
    var tint: Color {
        switch self {
        case .general: .gray
        case .conversation: .indigo
        case .notifications: .red
        case .hosts: .blue
        case .devices: .green
        case .terminal: Color(white: 0.2)
        }
    }
}

/// A page's symbol on its colored tile, then its title.
struct SettingsPageLabel: View {
    let page: SettingsPage

    var body: some View {
        Label {
            Text(page.title)
        } icon: {
            Image(systemName: page.symbol)
                .font(.system(size: Self.glyph, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: Self.tile, height: Self.tile)
                .background(page.tint.gradient, in: .rect(cornerRadius: Self.tile * 0.26, style: .continuous))
        }
    }

    #if os(macOS)
    private static let tile: CGFloat = 20
    private static let glyph: CGFloat = 11
    #else
    private static let tile: CGFloat = 29
    private static let glyph: CGFloat = 15
    #endif
}
