import SwiftUI

/// Where the composer goes on a device folded part way like a book: wholly below the crease
/// when there's room above the keyboard, otherwise wholly above it, never on it.
struct CreaseFit: Equatable {
    var maxHeight: CGFloat?
    var lift: CGFloat = 0
    /// The composer as one row, to fit the strip below the crease.
    var compact = false

    init() {}

    #if os(iOS)
    init(_ proxy: GeometryProxy) {
        guard #available(iOS 27.1, *),
              let fold = proxy.reservedRegions(kind: .division)
                .first(where: { $0.isActive && $0.frame.width > $0.frame.height })?.frame
        else { return }
        let bottom = proxy.size.height - proxy.safeAreaInsets.bottom
        guard fold.minY < bottom, fold.maxY > 0 else { return }
        let below = bottom - fold.maxY - Space.s
        if below >= 60 {
            maxHeight = below
            compact = true
        } else {
            lift = bottom - fold.minY + Space.s
        }
    }
    #endif
}
