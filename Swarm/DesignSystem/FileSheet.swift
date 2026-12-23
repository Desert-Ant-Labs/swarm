import SwiftUI

extension View {
    /// Sizes a sheet that shows a file, a diff or an image to the window it opens over, which it
    /// nearly fills. `maxWidth` keeps lines of text from getting long.
    func fileSheet(maxWidth: CGFloat = .infinity) -> some View { modifier(FileSheet(maxWidth: maxWidth)) }
}

private struct FileSheet: ViewModifier {
    let maxWidth: CGFloat

    #if os(macOS)
    /// The window's size as the sheet opens.
    @State private var window = Self.windowSize

    func body(content: Content) -> some View {
        let size = FileSheetSize.over(window, maxWidth: maxWidth)
        content
            .frame(minWidth: FileSheetSize.min.width, idealWidth: size.width,
                   minHeight: FileSheetSize.min.height, idealHeight: size.height)
            // The Mac opens a sheet at its narrowest otherwise.
            .presentationSizing(.fitted)
    }

    private static var windowSize: CGSize {
        // No window is key or main while another app is in front.
        let window = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.orderedWindows.first { $0.isVisible && $0.canBecomeMain }
        return (window?.sheetParent ?? window)?.contentLayoutRect.size ?? CGSize(width: 1200, height: 800)
    }
    #else
    func body(content: Content) -> some View { content.presentationSizing(.page) }
    #endif
}

enum FileSheetSize {
    static let min = CGSize(width: 560, height: 420)
    /// The window left showing around the sheet, in all: at the top and bottom it includes the
    /// sheet's own title bar, which comes on top of its content.
    static let margins = CGSize(width: 80, height: 128)

    static func over(_ window: CGSize, maxWidth: CGFloat) -> CGSize {
        CGSize(width: Swift.max(min.width, Swift.min(window.width - margins.width, maxWidth)),
               height: Swift.max(min.height, window.height - margins.height))
    }
}
