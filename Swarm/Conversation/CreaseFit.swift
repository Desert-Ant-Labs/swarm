import SwiftUI

/// Where the composer goes on a device folded part way like a book: wholly below the crease
/// when there's room above the keyboard, otherwise wholly above it, never on it.
struct CreaseFit: Equatable {
    var maxHeight: CGFloat?
    var lift: CGFloat = 0
    /// The composer as one row, to fit the strip below the crease.
    var compact = false

    init() {}

    /// The conversation's frame, its bottom safe area (the keyboard's, while it's up) and the crease.
    struct Area: Equatable {
        var frame: CGRect = .zero
        var safeBottom: CGFloat = 0
        var fold: CGRect?
    }

    #if os(iOS)
    static func area(_ proxy: GeometryProxy) -> Area {
        var fold: CGRect?
        if #available(iOS 27.1, *) {
            fold = proxy.reservedRegions(kind: .division)
                .first(where: { $0.isActive && $0.frame.width > $0.frame.height })?.frame
        }
        return Area(frame: proxy.frame(in: .global), safeBottom: proxy.safeAreaInsets.bottom, fold: fold)
    }

    init(_ space: Area) {
        guard let fold = space.fold else { return }
        let bottom = space.frame.height - space.safeBottom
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
