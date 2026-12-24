import SwiftUI
import os

/// An agent's session as a conversation: messages, replies, the steps between, and a reply field.
/// Holds only what its parts share; each part reads just its own slice of `scroll` and `find`,
/// so scrolling, pulling or typing in the find bar never redraws the messages.
struct ConversationView: View {
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    let conversation: Conversation
    private struct LayoutState: Equatable {
        var crease = CreaseFit()
        var keyboardUp = false
    }

    /// Where the composer goes on a folded Duo, and whether the keyboard is up.
    @State private var layout = LayoutState()
    @State private var hasMeasuredLayout = false
    @State private var scroll = ThreadScroll()
    @State private var find = ThreadFind()
    @State private var selection = ThreadSelection()
    @State private var completionHaptic = CompletionHaptic()
    /// This view, to the conversation it follows.
    @State private var watcher = UUID()
    @State private var media: ThreadMediaSource

    init(conversation: Conversation) {
        self.conversation = conversation
        _media = State(initialValue: ThreadMediaSource {
            ThreadMedia.items(in: conversation.blocks, sent: ThreadList.sentImagePaths(in: conversation))
        })
    }

    /// How a message or card comes in: a fade where it lands. The thread is pinned to its end, so
    /// what's above moves up at once; a row that also slid up moved a second way, and read as a jump.
    static let arrival: AnyTransition = .opacity

    var body: some View {
        ThreadList(conversation: conversation, scroll: scroll, find: find, selection: selection, media: media)
            .overlay { ThreadLoading(conversation: conversation) }
            .overlay { ThreadEmptyState(conversation: conversation) }
            .overlay(alignment: .bottom) { ScrollToBottomButton(conversation: conversation, scroll: scroll) }
            .overlay { DropHint() }
            .composerBar {
                if selection.isActive {
                    ThreadSelectionBar(conversation: conversation, selection: selection, crease: layout.crease)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                } else {
                    ConversationComposerBar(conversation: conversation, crease: layout.crease, keyboardUp: layout.keyboardUp)
                }
            }
            .onChange(of: conversation.working, initial: true) { _, isWorking in
                if let interrupted = conversation.lastInterruptedAt, Date.now.timeIntervalSince(interrupted) < 3 {
                    completionHaptic.suppress(for: 3)
                }
                if completionHaptic.update(working: isWorking, hasPrompt: conversation.prompt != nil, isActive: model.isActive) {
                    Haptics.success()
                }
            }
            .onChange(of: conversation.prompt != nil) { wasShown, isShown in
                if !wasShown && isShown && model.isActive {
                    Haptics.attention()
                }
            }
            #if os(iOS)
            .onGeometryChange(for: LayoutState.self) { proxy in
                let area = CreaseFit.area(proxy)
                return LayoutState(crease: CreaseFit(area),
                                   keyboardUp: area.safeBottom > ConversationComposerBar.windowHomeIndicator + Space.l)
            } action: { new in
                // Apply the first layout synchronously (and let UIKit drive keyboard transitions)
                // so the composer never drifts down from a stale position on open or foreground.
                let creaseChanged = hasMeasuredLayout && layout.crease != new.crease
                hasMeasuredLayout = true
                if creaseChanged {
                    withAnimation(Motion.gentle) { layout = new }
                } else {
                    layout = new
                }
            }
            #endif
            .onAppear {
                Logger.conversation.notice("view shown for \(conversation.session.id, privacy: .public), \(conversation.items.count) items")
                conversation.start(for: watcher)
                if !conversation.items.isEmpty { scroll.animateArrivalsSoon() }
            }
            .onDisappear { conversation.stop(for: watcher) }
            #if DEBUG
            .background {
                if let path = DebugFlag.openImage.value, let data = FileManager.default.contents(atPath: path) {
                    ImageStrip(items: [MediaItem(id: path, direction: .sent, source: .inline(data))], direction: .sent, host: conversation.host).opacity(0)
                }
            }
            .task {
                if DebugFlag.demoDrop.isSet { window.dropOverWindow = true }
                guard let sheet = DebugFlag.demoChatSheet.value.flatMap(ConversationSheet.init) else { return }
                try? await Task.sleep(for: .seconds(2))
                conversation.sheet = sheet
            }
            #endif
            .overlay(alignment: .top) { UnreadJumpOverlay(conversation: conversation, scroll: scroll, find: find) }
            .overlay(alignment: .top) { ThreadFindOverlay(find: find, conversation: conversation, scroll: scroll) }
            .sheet(item: Bindable(conversation).sheet) { sheet in
                Group {
                    switch sheet {
                    case .settings:
                        if conversation.hasChatSettings {
                            ChatSettingsSheet(conversation: conversation)
                        } else if conversation.catalog != nil {
                            ModelSheet(conversation: conversation)
                        } else {
                            // On the Mac these are a popover on the button under the composer.
                            #if os(iOS)
                            AgentSettingsSheet(conversation: conversation)
                            #endif
                        }
                    case .pastChats: PastChatsSheet(conversation: conversation)
                    case .schedules: SchedulesSheet(conversation: conversation)
                    }
                }
                .leadingSheet()
            }
            #if os(iOS)
            .sheet(item: Bindable(selection).textToSelect) { message in
                SelectTextSheet(message: message)
                    .leadingSheet()
            }
            #endif
            .onChange(of: window.findInConversation) { withAnimation(Motion.quick) { find.shown = true } }
            // The agent moved to another folder, such as by `/dir`: an open files panel goes along.
            .onChange(of: conversation.agentFolder) { old, new in
                let id = conversation.session.id
                guard old != nil, let new, conversation.workingFolder != nil, model.files.isOpen(id) else { return }
                model.files.browseFiles(for: id, from: new)
            }
            .onChange(of: window.selectInConversation) {
                Keyboard.dismiss()
                Haptics.soft()
                withAnimation(Motion.quick) { selection.begin() }
            }
            // Paths in messages open in the session's file panel after the click, since resizing the window
            // mid-click loops AppKit layout and aborts; on Mac the link resigns focus first for the same reason.
            .environment(\.openURL, OpenURLAction { url in
                guard let path = FileLinks.path(of: url) else { return url.isSafeToOpenExternally ? .systemAction : .discarded }
                let folders = [conversation.agentFolder, conversation.session.path].compactMap { $0 }
                let step = FileLinks.step(of: url).flatMap(conversation.step)
                Task { @MainActor in
                    #if os(macOS)
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    #endif
                    await model.files.openLink(path, from: folders, for: conversation.session, host: conversation.host)
                    // Not when the file is gone, and the panel shows another.
                    if let step, let doc = model.files.topDocuments[conversation.session.id], doc.name == (path as NSString).lastPathComponent {
                        await doc.pointOut(step.edits, by: conversation.agent.shortName)
                    }
                }
                return .handled
            })
    }
}
