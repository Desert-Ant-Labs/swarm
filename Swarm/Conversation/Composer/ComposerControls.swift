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

/// Lets the agent search the web and read pages, or stops it, for an agent with the switch:
/// a chip beside the plus button, like it while web is on and lighter while off; a globe alone
/// where the row is tight.
struct ComposerWebToggle: View {
    let conversation: Conversation
    var compact = false

    var body: some View {
        let on = conversation.webOn == true
        Button {
            Haptics.selection()
            Task { await conversation.setWeb(!on) }
        } label: {
            if compact {
                ComposerCircle(fill: on ? Theme.fill : Theme.fill.opacity(0.45)) {
                    Image(systemName: "globe").font(ChatStyle.font(17, weight: .regular))
                }
            } else {
                Label("Web", systemImage: "globe")
                    .font(ChatStyle.font(14, weight: .medium))
                    .padding(.horizontal, Space.m)
                    .frame(height: ChatStyle.control)
                    .background(on ? Theme.fill : Theme.fill.opacity(0.45), in: Capsule())
                    .contentShape(Capsule())
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(on ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
        .animation(Motion.quick, value: on)
        .contextMenu {
            // An agent that can allow the web for good offers asking or not; the tap only switches.
            if conversation.webAlways != nil {
                Picker("Web", selection: Binding(get: { mode }, set: { choose($0) })) {
                    Label("Off", systemImage: "nosign").tag(WebMode.off)
                    Label("Ask Each Time", systemImage: "hand.raised").tag(WebMode.ask)
                    Label("Always Allow", systemImage: "checkmark.shield").tag(WebMode.always)
                }
                .pickerStyle(.inline)
            }
        }
        .help(help)
        .accessibilityLabel("Web")
        .accessibilityValue(mode == .always ? "Always allowed" : on ? "On" : "Off")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private enum WebMode { case off, ask, always }

    private var mode: WebMode {
        guard conversation.webOn == true else { return .off }
        return conversation.webAlways == true ? .always : .ask
    }

    private var help: String {
        switch mode {
        case .off: "Web off"
        case .ask: "Web on: it can search and read pages, and asks before each request"
        case .always: "Web on: it searches and reads pages without asking"
        }
    }

    private func choose(_ next: WebMode) {
        Haptics.selection()
        Task {
            switch next {
            case .off: await conversation.setWeb(false)
            case .ask: await conversation.setWebAlways(false)
            case .always: await conversation.setWebAlways(true)
            }
        }
    }
}

/// Lets the agent edit files without asking, for an agent with the switch: a chip beside Web,
/// lighter while off and its words amber while on, since edits then go through unasked. Turning it on asks first, for this
/// chat or for the project; a press shows the project's allowlist.
struct ComposerAutoEditToggle: View {
    let conversation: Conversation
    var compact = false
    @State private var confirming = false

    var body: some View {
        let on = conversation.autoEdit == true
        Button {
            Haptics.selection()
            if on { Task { await conversation.setAutoEdit(.off) } } else { confirming = true }
        } label: {
            if compact {
                ComposerCircle(fill: on ? Theme.fill : Theme.fill.opacity(0.45)) {
                    Image(systemName: "pencil.line").font(ChatStyle.font(17, weight: .regular))
                }
            } else {
                Label("Auto-edit", systemImage: "pencil.line")
                    .font(ChatStyle.font(14, weight: .medium))
                    .padding(.horizontal, Space.m)
                    .frame(height: ChatStyle.control)
                    .background(on ? Theme.fill : Theme.fill.opacity(0.45), in: Capsule())
                    .contentShape(Capsule())
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(on ? AnyShapeStyle(Theme.warning) : AnyShapeStyle(.tertiary))
        .animation(Motion.quick, value: on)
        .confirmationDialog("Edit files without asking?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Turn On for This Chat") { Task { await conversation.setAutoEdit(.on) } }
            Button("Turn On for This Project") { Task { await conversation.setAutoEdit(.saveForProject) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(conversation.agent.shortName) edits unlocked files in \(folderName) without asking. Locked lines and Git actions still ask, and every edit saves a backup.")
        }
        .contextMenu {
            if let rules = conversation.allowRules {
                Section(rules == 0 ? "Nothing allowed for the project" : rules == 1 ? "1 rule allowed for the project" : "\(rules) rules allowed for the project") {
                    if rules > 0 {
                        Button("Clear Allowlist", systemImage: "trash", role: .destructive) {
                            Task { await conversation.clearAllowList() }
                        }
                    }
                }
            }
        }
        .help(on ? "Auto-edit on: file edits go through without asking" : "Auto-edit off: each edit asks first")
        .accessibilityLabel("Auto-edit")
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var folderName: String {
        let folder = conversation.workingFolder ?? ""
        let name = (folder as NSString).lastPathComponent
        return name.isEmpty ? "the working folder" : name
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

struct ComposerStopButton: View {
    let stop: () -> Void

    var body: some View {
        Button(action: stop) {
            ComposerCircle(fill: Theme.send) {
                RoundedRectangle.rounded(2.5)
                    .fill(Theme.onAccent)
                    .frame(width: ChatStyle.size(13), height: ChatStyle.size(13))
            }
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.escape, modifiers: [])
        .accessibilityLabel("Stop")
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
