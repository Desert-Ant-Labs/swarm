import SwiftUI
import AppKit
import SwiftTerm

/// Hosts a session's long-lived TerminalView, moved between containers and never recreated so scrollback survives.
struct TerminalHostView: NSViewRepresentable {
    let terminal: TerminalSession

    func makeNSView(context: Context) -> TerminalContainer {
        let container = TerminalContainer()
        container.host(terminal.view)
        DispatchQueue.main.async {
            terminal.applyColors()
            container.window?.makeFirstResponder(terminal.view)
        }
        return container
    }

    func updateNSView(_ container: TerminalContainer, context: Context) {
        container.host(terminal.view)
    }

    static func dismantleNSView(_ container: TerminalContainer, coordinator: ()) {
        container.detachIfHosting()
    }
}

final class TerminalContainer: NSView {
    private weak var hosted: TerminalView?

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func updateLayer() {
        layer?.backgroundColor = NSColor(Theme.terminal).cgColor
    }

    override var wantsUpdateLayer: Bool { true }

    /// Sizes the terminal to whole rows pinned to the bottom, with Ghostty's padding,
    /// so any spare fraction of a row ends up at the top.
    override func layout() {
        super.layout()
        guard let view = hosted else { return }
        let area = NSRect(x: 8, y: 8, width: max(0, bounds.width - 16), height: max(0, bounds.height - 10))
        let cell = view.caretFrame.height
        let height = cell > 1 ? floor(area.height / cell) * cell : area.height
        let frame = NSRect(x: area.minX, y: area.maxY - height, width: area.width, height: height)
        if view.frame != frame { view.frame = frame }
    }

    func host(_ view: TerminalView) {
        for sub in subviews where sub !== view {
            sub.removeFromSuperview()
        }
        guard hosted !== view || view.superview !== self else { return }
        view.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = true
        addSubview(view)
        hosted = view
        needsLayout = true
    }

    func detachIfHosting() {
        if let hosted, hosted.superview === self {
            hosted.removeFromSuperview()
        }
        hosted = nil
    }

}
