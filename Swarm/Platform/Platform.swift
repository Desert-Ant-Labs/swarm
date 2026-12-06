import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

#if os(iOS)
typealias PlatformColor = UIColor
typealias PlatformFont = UIFont
typealias PlatformImage = UIImage
#else
typealias PlatformColor = NSColor
typealias PlatformFont = NSFont
typealias PlatformImage = NSImage
#endif

extension PlatformColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    /// A color that resolves to `light` or `dark` with the appearance.
    static func adaptive(light: UInt32, dark: UInt32) -> PlatformColor {
        #if os(iOS)
        UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) }
        #else
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light)
        }
        #endif
    }
}

extension SwiftUI.Color {
    init(platformColor: PlatformColor) {
        #if os(iOS)
        self.init(uiColor: platformColor)
        #else
        self.init(nsColor: platformColor)
        #endif
    }
}

extension Image {
    init(platformImage: PlatformImage) {
        #if os(iOS)
        self.init(uiImage: platformImage)
        #else
        self.init(nsImage: platformImage)
        #endif
    }
}

enum Platform {
    /// Forces the app-wide appearance, so AppKit views that ask the app rather than their
    /// window follow it, and iOS windows get an override style and the accent.
    @MainActor static func setAppearance(_ scheme: ColorScheme?) {
        #if os(macOS)
        NSApp.appearance = scheme.map { NSAppearance(named: $0 == .dark ? .darkAqua : .aqua) } ?? nil
        #else
        let style: UIUserInterfaceStyle = switch scheme {
        case .dark: .dark
        case .light: .light
        default: .unspecified
        }
        // The accent on the windows too: menus UIKit draws, such as a context menu's, take
        // their icons' color from the window, not from SwiftUI's tint, and were system blue.
        let accent = Theme.platformColor(Theme.palette.accent)
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows {
                window.overrideUserInterfaceStyle = style
                window.tintColor = accent
            }
        }
        #endif
    }

    /// Opens a web link in the system browser.
    @MainActor static func open(_ url: URL) {
        #if os(iOS)
        UIApplication.shared.open(url)
        #else
        NSWorkspace.shared.open(url)
        #endif
    }

    /// The settings page for the microphone permission.
    static var microphoneSettingsURL: URL? {
        #if os(iOS)
        URL(string: UIApplication.openSettingsURLString)
        #else
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
        #endif
    }

    /// When the app leaves the foreground: into the background on iOS, behind another app on the Mac.
    static var leftForeground: Notification.Name {
        #if os(iOS)
        UIApplication.didEnterBackgroundNotification
        #else
        NSApplication.didResignActiveNotification
        #endif
    }

    /// The low-memory notification, nil on the Mac.
    static var memoryWarning: Notification.Name? {
        #if os(iOS)
        UIApplication.didReceiveMemoryWarningNotification
        #else
        nil
        #endif
    }
}

/// Haptic feedback on iOS; no-ops on the Mac.
enum Haptics {
    @MainActor static func selection() {
        #if os(iOS)
        UISelectionFeedbackGenerator().selectionChanged()
        #endif
    }

    @MainActor static func error() {
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        #endif
    }
}

#if os(iOS)
/// The width class right now, read from the window rather than from a view's environment, which
/// can be a step behind while a fold or a resize swaps the layout.
@MainActor enum LiveWidth {
    static var isRegular: Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.traitCollection.horizontalSizeClass == .regular
    }
}
#endif

extension View {
    /// With files or a screen in the side panel, a sheet that doesn't fill the width (iPhone in
    /// landscape, iPad) moves to the leading edge so the panel stays in view (iOS 27).
    func leadingSheet() -> some View { modifier(LeadingSheet()) }
}

private struct LeadingSheet: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window

    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 27, *) {
            content.presentationPlacement(model.sessionWithPanel(window.selectedID) != nil ? .leading : .automatic)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

extension EnvironmentValues {
    /// Whether there's room for side-by-side columns; always true on the Mac.
    var isRegularWidth: Bool {
        #if os(iOS)
        horizontalSizeClass == .regular
        #else
        true
        #endif
    }
}
