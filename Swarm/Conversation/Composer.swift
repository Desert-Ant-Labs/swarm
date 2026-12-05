import SwiftUI
import PhotosUI
import Redact

/// The reply card: a growing text field over a row of controls.
/// Owns its draft so typing re-renders only this view, not the conversation.
struct Composer: View {
    let conversation: Conversation

    @State private var draft = ""
    @State private var attachments: [Attachment] = []
    @State private var voice = VoiceInput()
    @State private var sendError: String?
    @State private var hapticTrigger = 0
    @State private var photos: [PhotosPickerItem] = []
    @State private var showsImagePicker = false
    @State private var showsCamera = false
    @State private var focused = false
    @State private var heldSuggestion: String?
    @State private var showsExpandedEditor = false
    @AppStorage(DefaultsKey.checkPersonalData) private var checksPersonalData = true
    /// Personal data in the draft, from the last scan, and the text that scan read.
    @State private var personalData: Redaction?
    @State private var scannedText = ""
    /// The scanned text without its trailing space, kept so a keystroke trims only the draft.
    @State private var scannedBody = ""
    /// The draft before its personal data was replaced, to put back while it's unchanged.
    @State private var replaced: (original: String, redacted: String, found: Redaction)?
    /// The draft a send was held back for, for a red find, so sending it again goes through.
    @State private var heldBack: String?
    @State private var checkingSend = false
    @State private var nudge = 0
    /// The slash command the arrow keys are on.
    @State private var commandIndex = 0

    /// Long enough that the full-height editor helps.
    private var worthExpanding: Bool {
        draft.filter { $0 == "\n" }.count >= 2 || draft.count > 160
    }

    private let control = ChatStyle.control

    /// Where the draft is kept per session, across switching and relaunching.
    private var draftKey: String { DefaultsKey.draft(sessionID: conversation.session.id) }

    /// A pasted or picked image, uploaded to the host when added.
    /// Claude Code reads images from disk, so the message carries their paths.
    struct Attachment: Identifiable, Equatable {
        let id = UUID()
        let image: PastedImage
        var preview: PlatformImage? { image.preview }
        var path: String?
        var failed = false
        var uploading: Bool { path == nil && !failed }

        static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.path == b.path && a.failed == b.failed }
    }

    private var isEmpty: Bool { draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var uploading: Bool { attachments.contains(where: \.uploading) }
    private var uploadedPaths: [String] { attachments.compactMap(\.path) }
    /// Claude Code's suggested next message, while nothing is typed.
    private var suggestion: String? { isEmpty && uploadedPaths.isEmpty ? offered : nil }
    /// The suggestion on Claude Code's screen, or the last one until you type, send or the agent
    /// starts: Claude Code takes it off its screen, and it went from here as you tapped in.
    private var offered: String? { conversation.suggestion ?? heldSuggestion }
    private var placeholder: String { voice.status ?? offered ?? replyPrompt }
    /// With a question open that takes its own answer, what's sent here answers it.
    private var replyPrompt: String {
        conversation.prompt?.options.contains(where: \.isFreeText) == true
            ? "Answer \(conversation.agent.shortName) in your own words"
            : "Reply to \(conversation.agent.shortName)"
    }
    private var canSend: Bool { !uploading && (!isEmpty || !uploadedPaths.isEmpty || suggestion != nil) }
    /// The slash commands that match what's typed, found once per change of the draft or the
    /// commands: the body read them five times a keystroke.
    @State private var commandMatches: [SlashCommand] = []

    private func matchCommands() {
        let found = SlashCommand.matches(draft, in: conversation.slashCommands)
        guard found != commandMatches else { return }
        if found.map(\.name) != commandMatches.map(\.name) { commandIndex = 0 }
        commandMatches = found
    }

    /// Set once the saved draft is read back, so the empty field before that doesn't erase it.
    @State private var draftRestored = false

    private func saveDraft() {
        guard draftRestored else { return }
        if draft.isEmpty { UserDefaults.standard.removeObject(forKey: draftKey) }
        else { UserDefaults.standard.set(draft, forKey: draftKey) }
    }

    private func complete(_ command: SlashCommand) {
        draft = "/\(command.name) "
        focused = true
    }

    /// The command Tab or Return completes to: the one the arrow keys are on.
    private var highlightedCommand: SlashCommand? {
        let matches = commandMatches
        return matches.isEmpty ? nil : matches[min(commandIndex, matches.count - 1)]
    }

    /// The arrow keys move through the commands, wrapping at the ends; Return takes one.
    private func commandKey(_ key: ComposerListKey) -> Bool {
        let count = commandMatches.count
        guard count > 0 else { return false }
        switch key {
        case .up: commandIndex = (min(commandIndex, count - 1) + count - 1) % count
        case .down: commandIndex = (min(commandIndex, count - 1) + 1) % count
        case .pick: if let highlightedCommand { complete(highlightedCommand) }
        }
        return true
    }

    private var commandList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(commandMatches) { command in
                let highlighted = command.id == highlightedCommand?.id
                Button { complete(command) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                        Text("/" + command.name)
                            .font(ChatStyle.font(15, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .layoutPriority(1)
                        Text(command.detail)
                            .font(ChatStyle.font(14))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, Space.s)
                    .background(highlighted ? Theme.fill : .clear, in: .rounded(Radius.s))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var showsStop: Bool { isEmpty && attachments.isEmpty && conversation.working }

    /// One row (attach, text, mic, send) for the strip between a half-folded Duo's crease and the keyboard.
    @Environment(\.composerSingleRow) private var compact
    @Environment(\.paneIsFocused) private var paneIsFocused

    /// Return makes a new line; the button or Command-Return sends.
    private var field: some View {
        ComposerTextView(text: $draft, focused: $focused, placeholder: placeholder,
                         font: .systemFont(ofSize: ChatStyle.draftSize),
                         onPasteImage: { image in add(image) },
                         onSubmit: { if canSend { send() } },
                         suggestion: suggestion,
                         completion: highlightedCommand.map { "/\($0.name) " },
                         onListKey: commandKey,
                         marks: personalDataMarks,
                         markColor: personalDataColor)
            .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var isReplaced: Bool { replaced.map { $0.redacted == draft } ?? false }

    @ViewBuilder private var personalDataButton: some View {
        if checksPersonalData, let found = isReplaced ? replaced?.found : personalData {
            PersonalDataButton(found: found, redacted: isReplaced, size: control, nudge: nudge, toggle: togglePersonalData)
        }
    }

    /// Placeholders into the draft for what was found, or the original back.
    private func togglePersonalData() {
        withAnimation(Motion.quick) {
            if let replaced, isReplaced {
                draft = replaced.original
                self.replaced = nil
            } else if let personalData {
                let redacted = PersonalData.redacted(personalData, scanned: scannedText, in: draft)
                guard redacted != draft else { return }
                replaced = (draft, redacted, personalData)
                draft = redacted
            }
        }
    }

    /// The found items, marked in the field and moved along as the draft changes until the next scan.
    private var personalDataMarks: [NSRange] {
        guard checksPersonalData, !isReplaced, let personalData else { return [] }
        return PersonalData.ranges(personalData, scanned: scannedText, in: draft).map(\.range)
    }

    private var personalDataColor: PlatformColor {
        personalData.map(PersonalData.isSensitive) == true ? PersonalData.dangerColor : PersonalData.cautionColor
    }

    private var dictation: some View {
        DictationButton(text: $draft, voice: voice, size: control)
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
            .background(Theme.fill, in: Circle())
    }

    /// The glass is the card's background, not a container: content inside glass is drawn vibrant,
    /// which washed typed text out on the Mac in light mode.
    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            if let sendError {
                Text(sendError)
                    .font(ChatStyle.font(.footnote))
                    .foregroundStyle(Theme.attention)
                    .padding(.horizontal, Space.sm)
                    .padding(.top, Space.xs)
                    .transition(.opacity)
            }

            if !commandMatches.isEmpty {
                commandList
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            if !attachments.isEmpty {
                attachmentStrip
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            if compact {
                HStack(alignment: .bottom, spacing: Space.s) {
                    attachButton
                    field
                        .padding(.vertical, Space.s)
                        .frame(minHeight: control)
                    personalDataButton
                    dictation
                    if showsStop { stopButton } else { sendButton }
                }
            } else {
                field
                    .padding(.horizontal, Space.sm)
                    .padding(.top, Space.sm)
                    .padding(.bottom, Space.xs)

                HStack(spacing: Space.s) {
                    attachButton
                    Spacer(minLength: 0)
                    personalDataButton
                    dictation
                    if showsStop { stopButton } else { sendButton }
                }
                .frame(height: control)
            }
        }
        .padding(Space.s)
        .overlay(alignment: .topTrailing) {
            if worthExpanding {
                Button { showsExpandedEditor = true } label: {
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
        .animation(Motion.quick, value: worthExpanding)
        .animation(Motion.quick, value: personalData?.redactedText)
        // A short pause after typing first, so the model runs once per pause, not once per key.
        .task(id: checksPersonalData ? draft : "") {
            if let replaced, replaced.redacted != draft { self.replaced = nil }
            guard checksPersonalData, !isEmpty else { personalData = nil; return }
            guard !isReplaced, PersonalData.body(of: draft) != scannedBody else { return }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let text = draft
            let found = await PersonalData.scan(text)
            guard !Task.isCancelled else { return }
            personalData = found
            scannedText = text
            scannedBody = PersonalData.body(of: text)
        }
        .animation(Motion.quick, value: commandMatches)
        .onChange(of: conversation.slashCommands) { matchCommands() }
        .onAppear {
            if draft.isEmpty, let saved = UserDefaults.standard.string(forKey: draftKey) { draft = saved }
            draftRestored = true
            #if DEBUG
            if var text = DebugFlag.draft.value {
                let expand = text.hasPrefix("expand:")
                if expand { text.removeFirst("expand:".count) }
                draft = text.replacingOccurrences(of: "\\n", with: "\n")
                Task {
                    try? await Task.sleep(for: .seconds(1))
                    if expand { showsExpandedEditor = true; return }
                    focused = true
                    guard DebugFlag.hideKeyboard.isSet else { return }
                    try? await Task.sleep(for: .seconds(3))
                    focused = false
                }
            }
            #endif
        }
        .onChange(of: draft.hasPrefix("/")) { _, typing in
            if typing { conversation.refreshCommands() }
        }
        .onChange(of: conversation.replyWith?.id) { _, _ in
            guard let material = conversation.replyWith else { return }
            conversation.replyWith = nil
            take(material)
        }
        .onChange(of: draft, initial: true) { _, text in
            if !text.isEmpty { heldSuggestion = nil }
            matchCommands()
        }
        // Saved once typing pauses, not on every key; at once when the field empties or goes.
        .task(id: draft) {
            if !draft.isEmpty {
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
            }
            saveDraft()
        }
        .onDisappear { saveDraft() }
        .onChange(of: conversation.suggestion, initial: true) { _, new in
            if let new { heldSuggestion = new }
        }
        .onChange(of: conversation.working) { _, working in
            if working { heldSuggestion = nil }
        }
        .background {
            Color.clear
                .glassEffect(.regular.interactive(), in: .rounded(ChatStyle.cardRadius))
        }
        .sheet(isPresented: $showsExpandedEditor) {
            ExpandedEditor(draft: $draft, placeholder: replyPrompt, canSend: canSend,
                           onPasteImage: { add($0) },
                           onSend: { send(); showsExpandedEditor = false },
                           attach: { attachToolbarButton },
                           attachments: { if !attachments.isEmpty { attachmentStrip } })
                .modifier(Pickers { pickers($0, active: true) })
                .leadingSheet()
        }
        .modifier(Pickers { pickers($0, active: !showsExpandedEditor) })
        .animation(Motion.quick, value: showsStop)
        .animation(Motion.quick, value: sendError)
        .animation(Motion.quick, value: attachments)
        .sensoryFeedback(.impact(weight: .light), trigger: hapticTrigger)
        .sensoryFeedback(.warning, trigger: nudge)
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            photos = []
            Task { for item in items { await attach(item) } }
        }
    }

    // MARK: - Attachments

    private var attachmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Space.s) {
                ForEach(attachments) { item in
                    ZStack(alignment: .topTrailing) {
                        Group {
                            if let preview = item.preview {
                                Image(platformImage: preview).resizable().scaledToFill()
                            } else {
                                Image(systemName: "photo").foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: 60, height: 60)
                        .background(Theme.fill)
                        .clipShape(RoundedRectangle.rounded(Radius.thumbnail))
                        #if os(iOS)
                        .contentShape(RoundedRectangle.rounded(Radius.thumbnail))
                        .onTapGesture {
                            focused = false
                            ImageMarkup.edit(item.image) { add($0, replacing: item.id) }
                        }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityLabel("Mark Up Image")
                        #endif
                        .overlay {
                            if item.uploading {
                                RoundedRectangle.rounded(Radius.thumbnail)
                                    .fill(Theme.backdrop.opacity(0.25))
                                ProgressView().controlSize(.small).tint(Theme.onBackdrop)
                            } else if item.failed {
                                RoundedRectangle.rounded(Radius.thumbnail)
                                    .fill(Theme.backdrop.opacity(0.35))
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.onBackdrop)
                            }
                        }

                        Button {
                            attachments.removeAll { $0.id == item.id }
                        } label: {
                            Image(systemName: "xmark")
                                .font(ChatStyle.font(10, weight: .bold))
                                .frame(width: ChatStyle.size(20), height: ChatStyle.size(20))
                                .background(.regularMaterial, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .offset(x: 6, y: -6)
                        .accessibilityLabel("Remove image")
                    }
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
            .padding(.top, Space.s)
            .padding(.horizontal, Space.sm)
        }
    }

    private func take(_ material: ReplyMaterial) {
        switch material.kind {
        case .quote(let text):
            let quote = text.trimmingCharacters(in: .whitespacesAndNewlines)
                .components(separatedBy: "\n").map { "> " + $0 }.joined(separator: "\n")
            draft = (draft.isEmpty ? "" : draft.trimmingCharacters(in: .newlines) + "\n\n") + quote + "\n\n"
            focused = true
        case .image(let data, let ext, let markUp):
            let image = PastedImage(data: data, ext: ext, preview: PlatformImage(data: data))
            #if os(iOS)
            if markUp {
                focused = false
                ImageMarkup.edit(image) { add($0) }
                return
            }
            #endif
            add(image)
        }
    }

    /// Shows the image at once and uploads it in the background.
    /// With `replacing`, it takes that attachment's place (the same image, marked up).
    private func add(_ image: PastedImage, replacing old: Attachment.ID? = nil) {
        let item = Attachment(image: image)
        if let old, let i = attachments.firstIndex(where: { $0.id == old }) {
            attachments[i] = item
        } else {
            attachments.append(item)
        }
        sendError = nil
        Task {
            do {
                let path = try await RemoteFiles.upload(image.data, ext: image.ext, on: conversation.host)
                RemoteImageLoader.remember(image.data, at: path, on: conversation.host)
                if let i = attachments.firstIndex(where: { $0.id == item.id }) { attachments[i].path = path }
            } catch {
                if let i = attachments.firstIndex(where: { $0.id == item.id }) { attachments[i].failed = true }
                sendError = "Couldn't upload the image."
            }
        }
    }

    // MARK: - Controls

    private var attachButton: some View { attachControl { attachLabel }.buttonStyle(.plain) }

    /// Attach as a plain toolbar button, for the expanded editor.
    private var attachToolbarButton: some View {
        attachControl {
            Label("Attach Image", systemImage: uploading ? "ellipsis" : "plus")
        }
    }

    private func attachControl(@ViewBuilder label: () -> some View) -> some View {
        #if os(iOS)
        Menu {
            Button("Choose Photos", systemImage: "photo.on.rectangle") { pick { showsImagePicker = true } }
            if CameraPicker.available {
                Button("Take Photo", systemImage: "camera") { pick { showsCamera = true } }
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

    /// The image pickers, presented from the composer or, while it's up, the expanded editor.
    private func pickers(_ view: some View, active: Bool) -> some View {
        #if os(macOS)
        view.fileImporter(isPresented: active ? $showsImagePicker : .constant(false),
                          allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            for url in urls { attach(file: url) }
        }
        #else
        view
            .photosPicker(isPresented: active ? $showsImagePicker : .constant(false), selection: $photos,
                          maxSelectionCount: 10, selectionBehavior: .ordered, matching: .images)
            .fullScreenCover(isPresented: active ? $showsCamera : .constant(false)) {
                CameraPicker { photo in
                    add(photo)
                    focused = !showsExpandedEditor
                }
                .ignoresSafeArea()
            }
        #endif
    }

    #if os(iOS)
    /// Dismisses the keyboard first, since it covers the picker's Add button.
    private func pick(_ open: () -> Void) {
        focused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        open()
    }
    #endif

    private var attachLabel: some View {
        ZStack {
            Circle().fill(Theme.fill)
            if uploading {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "plus").font(ChatStyle.font(19, weight: .regular))
            }
        }
        .frame(width: control, height: control)
        .contentShape(Circle())
    }

    private var sendButton: some View {
        Button(action: send) {
            ZStack {
                Circle().fill(canSend ? Theme.send : Theme.fill)
                Image(systemName: "arrow.up")
                    .font(ChatStyle.font(18, weight: .semibold))
                    .foregroundStyle(canSend ? Theme.onAccent : Color.secondary.opacity(0.55))
            }
            .frame(width: control, height: control)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!canSend)
        // Only the focused pane's: with every pane's button holding Command-Return, another
        // pane often took the key, and sent there when it had a draft or a suggestion.
        .keyboardShortcut(paneIsFocused ? KeyboardShortcut(.return, modifiers: .command) : nil)
        .accessibilityLabel("Send")
        .transition(.opacity)
    }

    private var stopButton: some View {
        Button {
            hapticTrigger += 1
            Task { await conversation.interrupt() }
        } label: {
            ZStack {
                Circle().fill(Theme.send)
                RoundedRectangle.rounded(2.5)
                    .fill(Theme.onAccent)
                    .frame(width: ChatStyle.size(13), height: ChatStyle.size(13))
            }
            .frame(width: control, height: control)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.escape, modifiers: [])
        .accessibilityLabel("Stop")
        .transition(.opacity)
    }

    // MARK: - Sending

    /// Clears the field at once and sends behind it; the message shows in the conversation
    /// while it goes. A failed send puts the text and images back.
    /// Checks the draft once more before it goes, unless it was just checked: a card number,
    /// account or ID not yet replaced holds the send back once, and sending again sends it as
    /// written. Names and other yellow finds don't hold it.
    private func send() {
        guard canSend else { return }
        voice.discard()
        guard !checksPersonalData || isEmpty || isReplaced || heldBack == draft else {
            Task { await checkThenSend() }
            return
        }
        sendNow()
    }

    private func checkThenSend() async {
        guard !checkingSend else { return }
        checkingSend = true
        defer { checkingSend = false }
        let text = draft
        if PersonalData.body(of: text) != scannedBody {
            guard let found = await PersonalData.scan(text, within: .seconds(1)) else {
                if draft == text { sendNow() }
                return
            }
            guard draft == text else { return }
            personalData = found
            scannedText = text
            scannedBody = PersonalData.body(of: text)
        }
        if let personalData, PersonalData.ranges(personalData, scanned: scannedText, in: text)
            .contains(where: { PersonalData.sensitive.contains($0.item.label) }) {
            heldBack = text
            nudge += 1
            return
        }
        sendNow()
    }

    private func sendNow() {
        guard canSend else { return }
        let typed = isEmpty && uploadedPaths.isEmpty ? (suggestion ?? draft) : draft
        let sent = attachments.filter { $0.path != nil }
        let sentIDs = Set(sent.map(\.id))
        let text = ([typed.trimmingCharacters(in: .whitespacesAndNewlines)] + uploadedPaths)
            .filter { !$0.isEmpty }.joined(separator: " ")
        hapticTrigger += 1
        heldSuggestion = nil
        replaced = nil
        personalData = nil
        heldBack = nil
        draft = ""
        // Written to disk now: a relaunch right after sending brought the sent text back.
        UserDefaults.standard.removeObject(forKey: draftKey)
        UserDefaults.standard.synchronize()
        attachments.removeAll { sentIDs.contains($0.id) }
        sendError = nil
        Task {
            do {
                try await conversation.send(text)
            } catch {
                draft = draft.isEmpty ? typed : typed + " " + draft
                attachments.insert(contentsOf: sent.filter { s in !attachments.contains { $0.id == s.id } }, at: 0)
                sendError = "Couldn't send. Your message is back in the field."
            }
        }
    }

    #if os(macOS)
    private func attach(file url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let preview = PlatformImage(data: data) else {
            sendError = "Couldn't read that image."
            return
        }
        add(PastedImage(data: data, ext: url.pathExtension.isEmpty ? "png" : url.pathExtension.lowercased(), preview: preview))
        focused = true
    }
    #endif

    private func attach(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self) else {
            sendError = "Couldn't read that image."
            return
        }
        let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
        add(PastedImage(data: data, ext: ext, preview: PlatformImage(data: data)))
        focused = true
    }
}

/// The draft at full height for long messages, with its images, a button to fold it back, and Send.
private struct ExpandedEditor<Attach: View, Attachments: View>: View {
    @Binding var draft: String
    let placeholder: String
    let canSend: Bool
    let onPasteImage: (PastedImage) -> Void
    let onSend: () -> Void
    @ViewBuilder let attach: () -> Attach
    @ViewBuilder let attachments: () -> Attachments
    @Environment(\.dismiss) private var dismiss
    @State private var focused = true

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                attachments()
                ComposerTextView(text: $draft, focused: $focused, placeholder: placeholder,
                                 font: .systemFont(ofSize: ChatStyle.draftSize),
                                 fillsHeight: true, onPasteImage: onPasteImage,
                                 onSubmit: { if canSend { onSend(); dismiss() } })
                    .padding(.horizontal, Space.gutter)
                    .padding(.top, Space.m)
            }
            .canvasBackground()
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Collapse", systemImage: "arrow.down.right.and.arrow.up.left") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    attach()
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send", systemImage: "arrow.up", action: onSend)
                        .primaryAction()
                        .disabled(!canSend)
                        .keyboardShortcut(.return, modifiers: .command)
                }
            }
        }
        #if os(iOS)
        .presentationDetents([.large])
        #else
        .frame(minWidth: 560, minHeight: 420)
        #endif
    }
}

/// Applies the composer's pickers to a view.
private struct Pickers<Result: View>: ViewModifier {
    let apply: (AnyView) -> Result
    init(_ apply: @escaping (AnyView) -> Result) { self.apply = apply }
    func body(content: Content) -> some View { apply(AnyView(content)) }
}

extension EnvironmentValues {
    /// Lays the composer out as one row, for a tight strip.
    @Entry var composerSingleRow = false
}

/// A key the composer's text field passes to the slash-command list while it shows.
enum ComposerListKey { case up, down, pick }
