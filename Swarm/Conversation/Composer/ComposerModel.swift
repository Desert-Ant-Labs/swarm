import SwiftUI

/// The composer's draft and what it does with it: slash commands, Claude's suggestion,
/// attachments, the personal-data check, saving the draft and sending.
/// One per composer, so typing redraws only the composer, not the conversation.
@MainActor
@Observable
final class ComposerModel {
    let conversation: Conversation
    var draft = ""
    var focused = false
    let attachments = ComposerAttachments()
    let personalData = PersonalDataChecker()
    let voice = VoiceInput()
    var sendError: String?
    /// The draft is your last message, and sending it takes that message's place.
    private(set) var editing = false
    /// Bumped when a send is held back for what the check found.
    private(set) var nudge = 0
    /// The slash commands or files that match what's typed, found once per change of the draft or
    /// the commands: the body read them five times a keystroke.
    private(set) var suggestions = SuggestionPicker()
    @ObservationIgnored private let mentionFiles = MentionFiles()
    @ObservationIgnored private var finding: Task<Void, Never>?
    /// The last suggestion, until you type, send or the agent starts.
    private var heldSuggestion: String?
    /// Set once the saved draft is read back, so the empty field before that doesn't erase it.
    private var draftRestored = false

    init(conversation: Conversation) {
        self.conversation = conversation
    }

    /// Where the draft is kept per session, across switching and relaunching.
    private var draftKey: String { DefaultsKey.draft(sessionID: conversation.session.id) }
    private var sentKey: String { DefaultsKey.sentDraft(sessionID: conversation.session.id) }
    var isEmpty: Bool { ComposerDraft.isBlank(draft) }
    /// Claude Code's suggested next message, while nothing is typed.
    var suggestion: String? { isEmpty && attachments.uploadedPaths.isEmpty ? offered : nil }
    /// The suggestion on Claude Code's screen, or the last one until you type, send or the agent
    /// starts: Claude Code takes it off its screen, and it went from here as you tapped in.
    private var offered: String? { conversation.suggestion ?? heldSuggestion }
    var placeholder: String { voice.status ?? offered ?? replyPrompt }
    /// With a question open that takes its own answer, what's sent here answers it.
    var replyPrompt: String {
        conversation.prompt?.options.contains(where: \.isFreeText) == true
            ? "Answer \(conversation.agent.shortName) in your own words"
            : "Reply to \(conversation.agent.shortName)"
    }
    var canSend: Bool {
        !attachments.uploading && (!isEmpty || !attachments.uploadedPaths.isEmpty || suggestion != nil)
    }
    /// Leaves your last message as it was.
    func endEditing() {
        editing = false
        draft = ""
    }

    var showsStop: Bool { isEmpty && attachments.isEmpty && conversation.working }

    // MARK: - Draft

    func draftChanged() {
        if !draft.isEmpty { heldSuggestion = nil }
        findSuggestions()
    }

    func suggestionChanged() {
        if let new = conversation.suggestion { heldSuggestion = new }
    }

    func workingChanged() {
        if conversation.working {
            heldSuggestion = nil
            // The turn moved on, so there's no last message to replace.
            editing = false
        }
    }

    func promptChanged() {
        if sendError == AgentSendError.promptOpen.message { sendError = nil }
    }

    func restoreDraft() {
        if draft.isEmpty, let saved = UserDefaults.standard.string(forKey: draftKey) {
            if ComposerDraft.isStale(saved, sent: UserDefaults.standard.string(forKey: sentKey)) {
                UserDefaults.standard.removeObject(forKey: draftKey)
            } else {
                draft = saved
            }
        }
        draftRestored = true
    }

    /// Once typing pauses, not on every key; at once when the field empties.
    func saveDraftSoon() async {
        if !draft.isEmpty {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
        }
        saveDraft()
    }

    func saveDraft() {
        guard draftRestored else { return }
        if draft.isEmpty { UserDefaults.standard.removeObject(forKey: draftKey) }
        else { UserDefaults.standard.set(draft, forKey: draftKey) }
    }

    /// A quote or an image someone chose to reply with, from a message's menu.
    func take(_ material: ReplyMaterial) {
        switch material.kind {
        case .quote(let text):
            draft = ComposerDraft.quoting(text, into: draft)
            focused = true
        case .edit(let text):
            draft = text
            editing = true
            focused = true
        case .draft(let text):
            draft = text
            focused = true
        case .image(let data, let ext, let marksUp):
            let image = PastedImage(data: data, ext: ext, preview: PlatformImage(data: data))
            #if os(iOS)
            if marksUp {
                markUp(image)
                return
            }
            #endif
            add(image)
        }
    }

    func togglePersonalData() {
        if let toggled = personalData.toggle(draft) { draft = toggled }
    }

    // MARK: - Suggestions

    /// The slash commands for a draft that starts with one, or the files for one that ends in an
    /// `@`, in a chat that works in a folder. The files are listed on the host the first time.
    func findSuggestions() {
        finding?.cancel()
        guard let query = FileMention.query(in: draft), let folder = conversation.workingFolder,
              conversation.chatSettings.hasFolder != false else {
            return suggestions.update(SlashCommand.matches(draft, in: conversation.slashCommands).map(ComposerSuggestion.init))
        }
        finding = Task {
            let found = await mentionFiles.suggestions(for: query, in: folder, on: conversation.host)
            if !Task.isCancelled { suggestions.update(found) }
        }
    }

    func complete(_ suggestion: ComposerSuggestion) {
        draft = suggestion.draft
        focused = true
    }

    /// The draft is one of the agent's commands, so Return sends it.
    var returnSends: Bool { ComposerDraft.returnSends(draft, commands: conversation.slashCommands.map(\.name)) }

    /// The arrow keys move through the suggestions, wrapping at the ends. Return sends a command
    /// typed in full, or completes the highlighted one for the next Return to send.
    func commandKey(_ key: ComposerListKey, send: () -> Void) -> Bool {
        if key == .nextMode {
            guard let mode = conversation.chatSettings.shownMode, conversation.chatSettings.mode != nil else { return false }
            let next = Self.mode(after: mode, autoEditAllowed: conversation.chatSettings.writable != false
                                 && conversation.chatSettings.hasFolder != false)
            Task { await conversation.change(.mode(next)) }
            return true
        }
        if key == .pick, returnSends {
            if canSend { send() }
            return true
        }
        guard !suggestions.matches.isEmpty else { return false }
        if key == .pick {
            if let suggestion = suggestions.highlighted { complete(suggestion) }
        } else {
            suggestions.move(key)
        }
        return true
    }

    /// The mode Shift-Tab steps to, as the chat orders them: Plan, Ask, then Auto-edit where the
    /// chat can write.
    nonisolated static func mode(after mode: ChatSettings.Mode, autoEditAllowed: Bool) -> ChatSettings.Mode {
        switch mode {
        case .plan: .ask
        case .ask: autoEditAllowed ? .autoEdit : .plan
        case .autoEdit: .plan
        }
    }

    // MARK: - Attachments

    /// Shows the image at once and uploads it in the background.
    /// With `replacing`, it takes that attachment's place (the same image, marked up).
    func add(_ image: PastedImage, replacing old: ComposerAttachments.Item.ID? = nil) {
        sendError = nil
        attachments.add(.image(image), to: conversation.host, replacing: old) { [weak self] in self?.sendError = $0 }
    }

    /// Attaches the dropped files the agent can't open where they are, and gives back the others,
    /// whose paths go into the draft.
    func attach(files: [URL]) -> [URL] {
        let agent = conversation.agent
        let folder = conversation.chatSettings.hasFolder == false ? nil : conversation.workingFolder
        var asPaths: [URL] = []
        // Once, so a file refused stays named when the next one attaches.
        if !files.isEmpty { sendError = nil }
        for url in files {
            let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            switch FileDrop.of(name: url.lastPathComponent, isFolder: isFolder, isText: LocalUpload.isText(url),
                               onThisMac: conversation.host.isThisMac, takesFiles: agent.fileCommand("") != nil,
                               inFolder: FileDrop.isInside(url.path, folder: folder), agent: agent.shortName) {
            case .path: asPaths.append(url)
            case .attach:
                attachments.add(.file(url), to: conversation.host) { [weak self] in self?.sendError = $0 }
            case .refuse(let why): sendError = why
            }
        }
        return asPaths
    }

    /// A picked image file or photo into the attachments, or a word that it couldn't be read.
    func attach(_ image: PastedImage?) {
        guard let image else {
            sendError = "Couldn't read that image."
            return
        }
        add(image)
        focused = true
    }

    /// What was dropped on the window outside the field.
    func takeDropped() {
        guard !conversation.dropped.isEmpty else { return }
        let dropped = conversation.dropped
        conversation.dropped = []
        take(dropped: dropped)
    }

    /// Dropped images and files into the attachments, or a file's path into the draft.
    func take(dropped providers: [NSItemProvider]) {
        attachments.reading += 1
        Task {
            defer { attachments.reading -= 1 }
            var files: [URL] = [], unread = false
            for provider in providers {
                switch await DroppedItem.read(provider) {
                case .image(let image): add(image)
                case .file(let url): files.append(url)
                case nil: unread = true
                }
            }
            let paths = attach(files: files).map(\.path)
            if !paths.isEmpty { draft = ComposerDraft.adding(paths: paths, to: draft) }
            if unread { sendError = providers.count == 1 ? "Couldn't read that image." : "Couldn't read some of those images." }
            focused = true
        }
    }

    #if os(iOS)
    /// Opens the image in Markup, and attaches the marked-up copy in place of `old`, or as a new one.
    func markUp(_ image: PastedImage, replacing old: ComposerAttachments.Item.ID? = nil) {
        focused = false
        ImageMarkup.edit(image) { [weak self] in self?.add($0, replacing: old) }
    }
    #endif

    // MARK: - Sending

    func interrupt() {
        Haptics.stop()
        Task { await conversation.interrupt() }
    }

    /// Clears the field at once and sends behind it; the message shows in the conversation
    /// while it goes. A failed send puts the text and images back.
    /// With `checking`, checks the draft once more before it goes, unless it was just checked:
    /// a card number, account or ID not yet replaced holds the send back once, and sending again
    /// sends it as written. Names and other yellow finds don't hold it.
    func send(checking: Bool) {
        guard canSend else { return }
        voice.discard()
        guard !checking || personalData.cleared(draft) else {
            Task {
                switch await personalData.check(draft, current: { [weak self] in self?.draft ?? "" }) {
                case .send: sendNow()
                case .hold:
                    nudge += 1
                    Haptics.warning()
                case nil: break
                }
            }
            return
        }
        sendNow()
    }

    private func sendNow() {
        guard canSend else { return }
        let typed = isEmpty && attachments.uploadedPaths.isEmpty ? (suggestion ?? draft) : draft
        let sent = attachments.takeUploaded()
        let commands = sent.compactMap { item in
            item.fileName == nil ? nil : item.path.flatMap(conversation.agent.fileCommand)
        }
        let text = commands.isEmpty
            ? ComposerDraft.message(typed, paths: sent.compactMap(\.path))
            : ComposerDraft.message(typed, paths: sent.filter { $0.fileName == nil }.compactMap(\.path),
                                    names: sent.compactMap(\.fileName))
        Haptics.confirm()
        heldSuggestion = nil
        personalData.reset()
        let edits = editing
        editing = false
        draft = ""
        // Written to disk now: a relaunch right after sending brought the sent text back.
        UserDefaults.standard.removeObject(forKey: draftKey)
        UserDefaults.standard.set(typed, forKey: sentKey)
        UserDefaults.standard.synchronize()
        sendError = nil
        Task {
            do {
                for command in commands { try await conversation.send(command) }
                if edits { try await conversation.resend(text) } else { try await conversation.send(text) }
            } catch {
                editing = edits
                draft = ComposerDraft.restoring(typed, into: draft)
                attachments.putBack(sent)
                sendError = (error as? AgentSendError)?.message ?? "Couldn't send. Your message is back in the field."
            }
        }
    }
}
