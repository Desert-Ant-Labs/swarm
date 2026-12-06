import AppKit

/// A double-click on a window's title bar does what System Settings › Desktop & Dock says: zoom,
/// fill the screen, minimize, or nothing. AppKit does this only where the bare title bar takes the
/// click; in Swarm the chat, the terminal and the lists run up under the see-through toolbar and
/// took it first.
@MainActor
enum TitleBarDoubleClick {
    private static var monitor: Any?

    static func install() {
        guard monitor == nil else { return }
        // Local monitors run on the main thread.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            nonisolated(unsafe) let event = event
            let handled = MainActor.assumeIsolated { handle(event) }
            return handled ? nil : event
        }
    }

    /// Whether the click was a double-click on a title bar, now handled.
    private static func handle(_ event: NSEvent) -> Bool {
        guard event.clickCount == 2, let window = event.window, inTitleBar(event, of: window) else { return false }
        act(on: window)
        return true
    }

    /// Above the content's top edge, and not on a control: a button, a field, a toolbar item.
    private static func inTitleBar(_ event: NSEvent, of window: NSWindow) -> Bool {
        guard window.styleMask.contains(.titled), !window.styleMask.contains(.fullScreen),
              event.locationInWindow.y >= window.contentLayoutRect.maxY,
              let frame = window.contentView?.superview else { return false }
        var view = frame.hitTest(frame.convert(event.locationInWindow, from: nil))
        while let v = view {
            if v is NSControl || v is NSTextView || NSStringFromClass(type(of: v)).contains("ToolbarItemViewer") { return false }
            view = v.superview
        }
        return true
    }

    private static func act(on window: NSWindow) {
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
        case "Minimize":
            if window.styleMask.contains(.miniaturizable) { window.miniaturize(nil) }
        case "None":
            break
        case "Fill":
            if let visible = window.screen?.visibleFrame { window.setFrame(visible, display: true, animate: true) }
        default:
            if window.styleMask.contains(.resizable) { window.zoom(nil) }
        }
    }
}
