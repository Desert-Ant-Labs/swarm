import SwiftUI
import PhotosUI

/// A round control in the composer's row: a symbol on a filled circle, the size of a toolbar button.
struct ComposerCircle<Content: View>: View {
    var fill: Color = Theme.fill
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            Circle().fill(fill)
            content()
        }
        .frame(width: ChatStyle.control, height: ChatStyle.control)
        .contentShape(Circle())
    }
}

struct ComposerSendButton: View {
    let canSend: Bool
    let send: () -> Void

    var body: some View {
        Button(action: send) {
            ComposerCircle(fill: canSend ? Theme.send : Theme.fill) {
                Image(systemName: "arrow.up")
                    .font(ChatStyle.font(18, weight: .semibold))
                    .foregroundStyle(canSend ? Theme.onAccent : Color.secondary.opacity(0.55))
            }
        }
        .buttonStyle(.plain)
        .disabled(!canSend)
        // Only the focused pane's: with every pane's button holding Command-Return, another
        // pane often took the key, and sent there when it had a draft or a suggestion.
        .keyboardShortcut(KeyboardShortcut(.return, modifiers: .command))
        .accessibilityLabel("Send")
        .transition(.opacity)
    }
}

/// Stops the agent. Once tapped it dims until the agent has stopped, and still takes a tap.
struct ComposerStopButton: View {
    let stopping: Bool
    let stop: () -> Void

    var body: some View {
        Button(action: stop) {
            ComposerCircle(fill: Theme.send) {
                RoundedRectangle.rounded(2.5)
                    .fill(Theme.onAccent)
                    .frame(width: ChatStyle.size(13), height: ChatStyle.size(13))
            }
            .opacity(stopping ? 0.4 : 1)
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.escape, modifiers: [])
        .accessibilityLabel(stopping ? "Stopping" : "Stop")
        .animation(Motion.quick, value: stopping)
        .transition(.opacity)
    }
}

/// The corner button that opens the draft in the full-height editor.
struct ComposerExpandButton: View {
    let expand: () -> Void

    var body: some View {
        Button(action: expand) {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(ChatStyle.font(12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: ChatStyle.size(30), height: ChatStyle.size(30))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(Space.xs)
        .accessibilityLabel("Expand")
        .transition(.opacity)
    }
}

/// Attach an image: on iOS a menu of the photo library and the camera, on the Mac the file picker.
struct AttachMenu<Label: View>: View {
    let uploading: Bool
    @Binding var showsImagePicker: Bool
    @Binding var showsCamera: Bool
    /// Runs before a picker opens: on iOS the keyboard covers the picker's Add button.
    let beforePicking: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        #if os(iOS)
        Menu {
            Button("Choose Photos", systemImage: "photo.on.rectangle") { beforePicking(); showsImagePicker = true }
            if CameraPicker.available {
                Button("Take Photo", systemImage: "camera") { beforePicking(); showsCamera = true }
            }
        } label: {
            label()
        }
        .menuIndicator(.hidden)
        .menuOrder(.fixed)
        .foregroundStyle(.primary)
        .disabled(uploading)
        .accessibilityLabel("Attach Image")
        #else
        Button { showsImagePicker = true } label: { label() }
            .foregroundStyle(.primary)
            .disabled(uploading)
            .accessibilityLabel("Attach Image")
        #endif
    }
}

/// The image pickers, presented from the composer or, while it's up, the expanded editor.
struct ComposerPickers: ViewModifier {
    let active: Bool
    @Binding var showsImagePicker: Bool
    @Binding var showsCamera: Bool
    @Binding var photos: [PhotosPickerItem]
    /// Image files picked on the Mac.
    let pickedFiles: ([URL]) -> Void
    /// A photo taken with the camera on iOS.
    let tookPhoto: (PastedImage) -> Void

    func body(content: Content) -> some View {
        #if os(macOS)
        content.fileImporter(isPresented: active ? $showsImagePicker : .constant(false),
                             allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            pickedFiles(urls)
        }
        #else
        content
            .photosPicker(isPresented: active ? $showsImagePicker : .constant(false), selection: $photos,
                          maxSelectionCount: 10, selectionBehavior: .ordered, matching: .images)
            .fullScreenCover(isPresented: active ? $showsCamera : .constant(false)) {
                CameraPicker(onPhoto: tookPhoto)
                    .ignoresSafeArea()
            }
        #endif
    }
}
