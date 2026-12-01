import SwiftUI
import Observation

/// How large the conversation's text is: steps around the default, changed with
/// Command-plus, Command-minus and Command-zero. Views that read a `ChatStyle` size redraw when it changes.
@MainActor
@Observable
final class TextZoom {
    static let shared = TextZoom()

    private static let steps: [CGFloat] = [0.8, 0.9, 1, 1.1, 1.2, 1.35, 1.5, 1.7]
    private static let defaultStep = 2

    private(set) var step: Int {
        didSet { UserDefaults.standard.set(step, forKey: DefaultsKey.textZoom) }
    }

    var factor: CGFloat { Self.steps[step] }
    var canZoomIn: Bool { step < Self.steps.count - 1 }
    var canZoomOut: Bool { step > 0 }
    var isDefault: Bool { step == Self.defaultStep }

    private init() {
        let saved = UserDefaults.standard.object(forKey: DefaultsKey.textZoom) as? Int ?? Self.defaultStep
        step = min(max(saved, 0), Self.steps.count - 1)
    }

    func zoomIn() { if canZoomIn { step += 1 } }
    func zoomOut() { if canZoomOut { step -= 1 } }
    func reset() { step = Self.defaultStep }
}

/// Bigger, Smaller and Actual Size in the View menu.
struct TextZoomCommands: Commands {
    var body: some Commands {
        CommandGroup(before: .toolbar) {
            let zoom = TextZoom.shared
            Button("Bigger Text") { zoom.zoomIn() }
                .keyboardShortcut("+", modifiers: .command)
                .disabled(!zoom.canZoomIn)
            Button("Smaller Text") { zoom.zoomOut() }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(!zoom.canZoomOut)
            Button("Actual Size") { zoom.reset() }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(zoom.isDefault)
            Divider()
        }
    }
}
