import SwiftUI

/// Left and right arrows step through the images, models and PDFs in the open file's
/// folder. Only while the file has focus, so the chat keeps its own arrows.
struct SiblingFileKeys: ViewModifier {
    let doc: RemoteDocument
    @Environment(\.replacePanelFile) private var swap
    @State private var siblings: [String] = []
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .simultaneousGesture(TapGesture().onEnded { focused = true })
            .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
                guard let swap, let i = siblings.firstIndex(of: doc.path) else { return .ignored }
                let j = press.key == .leftArrow ? i - 1 : i + 1
                guard siblings.indices.contains(j) else { return .handled }
                swap(siblings[j])
                return .handled
            }
            .onAppear { focused = true }
            .task(id: (doc.path as NSString).deletingLastPathComponent) { await load() }
    }

    private func load() async {
        let dir = (doc.path as NSString).deletingLastPathComponent
        guard let entries = try? await RemoteFiles.list(dir.isEmpty ? "/" : dir, on: doc.host) else { return }
        let found = entries.filter { !$0.isDirectory && !$0.isHidden && [.image, .model, .pdf].contains($0.kind) }
            .map(\.path)
        if found != siblings { siblings = found }
    }
}

extension View {
    func siblingKeys(_ doc: RemoteDocument) -> some View { modifier(SiblingFileKeys(doc: doc)) }
}
