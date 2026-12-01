import SwiftUI

/// The conversation's look on top of the shared tokens: large continuous radii, soft shadows, no hard lines.
@MainActor
enum ChatStyle {
    /// Scale for conversation sizes: a size down on the Mac, read at desk distance with a pointer.
    /// Times the text zoom, so reading this in a view's body redraws it when the zoom changes.
    #if os(macOS)
    static var scale: CGFloat { 14.0 / 17.0 * TextZoom.shared.factor }
    #else
    static var scale: CGFloat { TextZoom.shared.factor }
    #endif
    static func size(_ points: CGFloat) -> CGFloat { (points * scale * 2).rounded() / 2 }

    /// Spacing in the conversation, times the text zoom so gaps grow with the text.
    static func space(_ points: CGFloat) -> CGFloat { (points * TextZoom.shared.factor).rounded() }

    /// A size already chosen for this platform, times the text zoom.
    static func zoomed(_ points: CGFloat) -> CGFloat { (points * TextZoom.shared.factor * 2).rounded() / 2 }

    /// A text style at its platform size times the text zoom: system text styles don't
    /// follow the zoom on the Mac, so the conversation uses these instead.
    static func font(_ style: Font.TextStyle, weight: Font.Weight? = nil) -> Font {
        .system(size: zoomed(points(style)), weight: weight ?? (style == .headline ? .semibold : .regular))
    }

    private static func points(_ style: Font.TextStyle) -> CGFloat {
        #if os(macOS)
        switch style {
        case .largeTitle: 26
        case .title: 22
        case .title2: 17
        case .title3: 15
        case .headline, .body: 13
        case .callout: 12
        case .subheadline: 11
        default: 10
        }
        #else
        switch style {
        case .largeTitle: 34
        case .title: 28
        case .title2: 22
        case .title3: 20
        case .headline, .body: 17
        case .callout: 16
        case .subheadline: 15
        case .footnote: 13
        case .caption: 12
        default: 11
        }
        #endif
    }

    /// Reply text size: 17 on a phone, 14 on the Mac, before zoom.
    static var bodySize: CGFloat { size(17) }
    /// Your own messages, a step under replies so the bubble stays compact.
    static var userSize: CGFloat { size(15) }
    /// Round controls in the composer and the scroll-to-bottom button.
    static var control: CGFloat { size(44) }
    static let cardRadius: CGFloat = Radius.field + Space.xs
    static let bubbleRadius: CGFloat = Radius.field

    /// Floating surfaces: white on the light canvas, a step above the canvas in dark.
    static let elevated = Theme.adaptive(light: 0xFFFFFF, dark: 0x1F2227)
    static let controlFill = Color.primary.opacity(0.06)
}

extension View {
    /// A soft, diffuse shadow for floating surfaces, subtler in dark where the lighter fill gives depth.
    func floatingShadow() -> some View { modifier(FloatingShadow()) }
}

private struct FloatingShadow: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content
            .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.08), radius: 20, y: 6)
            .shadow(color: .black.opacity(scheme == .dark ? 0.2 : 0.04), radius: 2, y: 1)
    }
}
