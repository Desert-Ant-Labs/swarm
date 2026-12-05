import SwiftUI

/// Puts away whichever keyboard is up: the composer's, a terminal's or a search field's.
enum Keyboard {
    @MainActor static func dismiss() {
        #if os(iOS)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
    }

    #if os(iOS)
    /// Puts the keyboard away only when the composer has it, so a field elsewhere keeps its focus.
    @MainActor static func dismissComposer() {
        firstResponder = nil
        UIApplication.shared.sendAction(#selector(UIResponder.swarmNoteFirstResponder), to: nil, from: nil, for: nil)
        if let composer = firstResponder as? ComposerUITextView { composer.resignFirstResponder() }
        firstResponder = nil
    }

    @MainActor fileprivate static weak var firstResponder: UIResponder?
    #endif
}

#if os(iOS)
private extension UIResponder {
    /// Sent to nil, this reaches the first responder, which notes itself.
    @objc func swarmNoteFirstResponder() { Keyboard.firstResponder = self }
}
#endif

extension View {
    /// A tap here puts the composer's keyboard away, as a tap on the thread does.
    func tapDismissesComposerKeyboard() -> some View {
        #if os(iOS)
        simultaneousGesture(TapGesture().onEnded { Keyboard.dismissComposer() })
        #else
        self
        #endif
    }
}
