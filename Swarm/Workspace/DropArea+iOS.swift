import SwiftUI
import UIKit

extension View {
    /// Takes images dropped anywhere on the view. A UIKit layer over it, since SwiftUI's `onDrop`
    /// never hears of a drag over a list, which turns it down itself, nor of one that moves on to
    /// a text field.
    func takesDrops(isEnabled: Bool = true, targeted: @escaping (Bool) -> Void = { _ in },
                    take: @escaping ([NSItemProvider]) -> Void) -> some View {
        overlay { if isEnabled { DropArea(targeted: targeted, take: take).ignoresSafeArea() } }
    }
}

private struct DropArea: UIViewRepresentable {
    let targeted: (Bool) -> Void
    let take: ([NSItemProvider]) -> Void

    func makeUIView(context: Context) -> DropAreaView { DropAreaView() }

    func updateUIView(_ view: DropAreaView, context: Context) {
        view.targeted = targeted
        view.take = take
    }
}

/// Clear to touches, and to any drag without an image, such as a session moved in the list.
private final class DropAreaView: UIView, UIDropInteractionDelegate {
    var targeted: (Bool) -> Void = { _ in }
    var take: ([NSItemProvider]) -> Void = { _ in }
    /// The drag this turned down, let through to what's underneath until it ends.
    private weak var passed: (any UIDropSession)?

    init() {
        super.init(frame: .zero)
        backgroundColor = .clear
        isAccessibilityElement = false
        addInteraction(UIDropInteraction(delegate: self))
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Drags have no public event type, so it's whatever isn't one of the known kinds.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let event, passed == nil else { return nil }
        switch event.type {
        case .touches, .motion, .remoteControl, .presses, .scroll, .hover, .transform: return nil
        default: return bounds.contains(point) ? self : nil
        }
    }

    private func images(in session: any UIDropSession) -> [NSItemProvider] {
        session.items.map(\.itemProvider).filter { DroppedItem.imageType(of: $0) != nil }
    }

    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: any UIDropSession) -> Bool {
        let takes = !images(in: session).isEmpty
        if !takes { passed = session }
        return takes
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnter session: any UIDropSession) { targeted(true) }
    func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: any UIDropSession) { targeted(false) }
    func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnd session: any UIDropSession) { targeted(false) }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: any UIDropSession) -> UIDropProposal {
        UIDropProposal(operation: .copy)
    }

    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: any UIDropSession) {
        targeted(false)
        take(images(in: session))
    }
}
