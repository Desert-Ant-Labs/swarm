import SwiftUI

/// The conversation's look on top of the shared tokens: large continuous radii, soft shadows, no hard lines.
@MainActor
enum ChatStyle {
    /// One scale for the whole conversation. Sizes are written in iPhone points: on the Mac, read at
    /// desk distance with a pointer, everything is the same proportion a size down (17 becomes 14).
    /// Times the text zoom, so reading a size in a view's body redraws it when the zoom changes.
    #if os(macOS)
    static var scale: CGFloat { 14.0 / 17.0 * TextZoom.shared.factor }
    #else
    static var scale: CGFloat { TextZoom.shared.factor }
    #endif

    /// A text size, or the frame of something sized with text such as an icon or a key, from iPhone points.
    static func size(_ points: CGFloat) -> CGFloat { (points * scale * 2).rounded() / 2 }

    /// Spacing and widths in the conversation, times the text zoom so they grow with the text.
    static func space(_ points: CGFloat) -> CGFloat { (points * TextZoom.shared.factor).rounded() }

    /// Monospaced code, the same size on both platforms (it reads small at the Mac's scale), times the zoom.
    static func codeSize(_ points: CGFloat) -> CGFloat { (points * TextZoom.shared.factor * 2).rounded() / 2 }

    // MARK: Text, in iPhone points
    //
    // Replies 17; what you type 16; your messages and card text 15; steps, summaries and
    // to-dos 14; labels 13; captions 12 and 11. Code goes by `codeSize` instead.

    /// The agent's replies, for the Markdown theme.
    static var bodySize: CGFloat { size(17) }
    /// What you type in the composer, for its text view.
    static var draftSize: CGFloat { size(16) }

    /// The system font at an iPhone point size, on the conversation's scale.
    static func font(_ points: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        .system(size: size(points), weight: weight, design: design)
    }

    /// A text style at its iPhone size, on the conversation's scale. System text styles don't follow
    /// the zoom, and on the Mac aren't the same proportion of the body, so the conversation uses these.
    static func font(_ style: Font.TextStyle, weight: Font.Weight? = nil) -> Font {
        font(points(style), weight: weight ?? (style == .headline ? .semibold : .regular))
    }

    private static func points(_ style: Font.TextStyle) -> CGFloat {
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
    }

    /// Round controls in the composer and the scroll-to-bottom button.
    static var control: CGFloat { size(44) }
    static let cardRadius: CGFloat = Radius.field + Space.xs
    static let bubbleRadius: CGFloat = Radius.field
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
