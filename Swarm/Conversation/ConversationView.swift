import SwiftUI
import os
import MarkdownUI

/// An agent's session as a conversation: messages, replies, the steps between, and a reply field.
struct ConversationView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.paneIsFocused) private var paneIsFocused
    let conversation: Conversation
    /// Where the composer goes on a folded Duo, so it never sits on the crease.
    @State private var area = CreaseFit.Area()
    /// How many blocks are laid out, counted from the recent end.
    @State private var shownBlocks = Self.blockPage
    /// Blocks laid out at a time: the stack isn't lazy, so a session switch lays out all of them.
    private static let blockPage = 40
    @State private var sendNow: PendingMessage?
    @State private var loadingMore = false
    /// How far the thread is pulled down past its top, to load what's above.
    @State private var pulled: CGFloat = 0
    /// Set once you scroll yourself, so reaching the top asks for more.
    @State private var scrolledByYou = false
    /// Whether the top of the list is on screen, so loading goes on until earlier messages fill it.
    @State private var topVisible = false
    /// Older messages being prepended: they appear without the arrival fade.
    @State private var prepending = false

    @State private var position = ScrollPosition(edge: .bottom)
    /// The room on each side of the reading column, out to the window's margins.
    @State private var overhang: CGFloat = 0
    /// Whether the view is at the bottom, so new messages are followed.
    @State private var atBottom = true
    /// Off for the first load, so history appears at once instead of fading in.
    @State private var animateArrivals = false
    /// Find in the conversation, and whether it's reading further back.
    @State private var find = ThreadFind()
    @State private var searchingEarlier = false
    /// Whether the unread line is on screen, and whether it has been, which retires its jump button.
    @State private var unreadVisible = false
    @State private var unreadSeen = false
    @State private var media: ThreadMediaSource

    init(conversation: Conversation) {
        self.conversation = conversation
        _media = State(initialValue: ThreadMediaSource {
            ThreadMedia.items(in: conversation.blocks, sent: Self.sentImagePaths(in: conversation))
        })
    }

    private var state: AgentState {
        conversation.agent.state(status: nil, screen: AgentScreen(working: conversation.working, prompt: conversation.prompt))
    }

    /// Paths in messages open in the session's file panel after the click, since resizing the window
    /// mid-click loops AppKit layout and aborts; on Mac the link resigns focus first for the same reason.
    #if os(iOS)
    private var crease: CreaseFit { CreaseFit(area) }
    /// The keyboard's safe area is well above the home indicator's.
    private var keyboardUp: Bool { area.safeBottom > ConversationComposerBar.windowHomeIndicator + Space.l }
    #else
    private var crease: CreaseFit { CreaseFit() }
    private var keyboardUp: Bool { false }
    #endif

    var body: some View {
        messages
            .overlay(alignment: .top) {
                if let unread, !unreadVisible, !unreadSeen, !find.shown {
                    UnreadJump(count: unread.count) {
                        unreadSeen = true
                        jump(to: unread.id, anchor: UnitPoint(x: 0.5, y: 0.15))
                    }
                    .padding(.top, Space.s)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(Motion.gentle, value: unread == nil || unreadVisible || unreadSeen)
            .onChange(of: unread?.id) { unreadSeen = false }
            .overlay(alignment: .top) {
                if find.shown {
                    FindOverlay(find: find, conversation: conversation, searchingEarlier: searchingEarlier,
                                onSearched: { if let id = find.matches.last { jump(to: id) } },
                                onStep: { step($0) }, onSearchEarlier: { searchEarlier() },
                                onClose: { withAnimation(Motion.quick) { find.close() } })
                        .padding(.top, Space.s)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            #if os(iOS)
            .sheet(item: Bindable(conversation).sheet) { sheet in
                Group {
                    switch sheet {
                    case .settings: AgentSettingsSheet(conversation: conversation)
                    case .background: BackgroundTasksSheet(conversation: conversation)
                    }
                }
                .leadingSheet()
            }
            #endif
            .onChange(of: model.findInConversation) { if paneIsFocused { withAnimation(Motion.quick) { find.shown = true } } }
            .onChange(of: conversation.blocksVersion) { if find.shown { find.refresh(in: conversation.blocks) } }
            .environment(\.openURL, OpenURLAction { url in
                guard let path = FileLinks.path(of: url) else { return url.isSafeToOpenExternally ? .systemAction : .discarded }
                let folders = [conversation.agentFolder, conversation.session.path].compactMap { $0 }
                Task { @MainActor in
                    #if os(macOS)
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    #endif
                    await model.files.openLink(path, from: folders, for: conversation.session, host: conversation.host)
                }
                return .handled
            })
    }

    /// How a message or card comes in: a fade where it lands. The thread is pinned to its end, so
    /// what's above moves up at once; a row that also slid up moved a second way, and read as a jump.
    static let arrival: AnyTransition = .opacity

    /// A plain stack, not a lazy one: exact heights keep the view pinned to the end as messages arrive.
    /// On Mac a gradient stands in for the scroll edge effect, which doesn't reach a split view's detail column.
    private var messages: some View {
        let blocks = self.blocks
        let sent = Self.sentImagePaths(in: conversation)
        let current = find.current
        let found = find.matchSet
        let unreadID = unread?.id
        return ScrollView {
            VStack(alignment: .leading, spacing: ChatStyle.space(Space.xl)) {
                if hasEarlier(blocks) {
                    earlierHint
                } else if let title = conversation.title {
                    Text(title)
                        .font(ChatStyle.font(.footnote, weight: .medium))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, ChatStyle.space(Space.s))
                }
                ForEach(blocks.suffix(shownBlocks)) { block in
                    if block.id == unreadID {
                        UnreadLine()
                            .onScrollVisibilityChange(threshold: 0.5) { visible in
                                unreadVisible = visible
                                if visible { unreadSeen = true }
                            }
                    }
                    row(block, sent: sent)
                        .environment(\.threadMedia, media)
                        .environment(\.findWord, current == block.id ? find.word : nil)
                        .background { findHighlight(block.id, in: found, current: current) }
                        // A sent message arriving replaces its pending copy in the same spot: an
                        // entrance there drew both at once, and the thread jumped a message's height.
                        .transition(conversation.tookPendingPlace.contains(block.id) ? .identity : Self.arrival)
                        .id(block.id)
                }
                ForEach(conversation.pending) { message in
                    QueuedMessageRow(message: message, conversation: conversation,
                                     working: state == .working, sendNow: $sendNow)
                        .transition(.asymmetric(insertion: Self.arrival, removal: .identity))
                }
                if let signIn = conversation.signIn {
                    SignInCard(signIn: signIn,
                               enterCode: { code in Task { await conversation.enterCode(code) } },
                               run: { command in Task { try? await conversation.send(command) } },
                               openTerminal: { withAnimation(Motion.gentle) { model.chosenModes[conversation.session.id] = .terminal } })
                        .transition(Self.arrival)
                } else if let prompt = conversation.prompt {
                    PromptCard(prompt: prompt, busy: conversation.isAnswering,
                               choose: { option in Task { await conversation.choose(option) } },
                               cancel: { Task { await conversation.press("Escape") } },
                               back: { Task { await conversation.press("Left") } },
                               answer: { option, text in Task { await conversation.answer(text, in: option) } })
                        .transition(Self.arrival)
                } else {
                    WaitingSlot(conversation: conversation)
                }
                // Always laid out, shown or not: coming and going, it moved the whole thread a line,
                // and faded out over the reply that took its place. It leaves at once for that reason.
                let active = state == .working || state == .needsYou
                StatusBadge(state: state == .needsYou ? .needsYou : .working, running: active)
                    .opacity(active ? 1 : 0)
                    .animation(active ? Motion.quick : nil, value: active)
                    .padding(.top, ChatStyle.space(Space.xxs))
                    .accessibilityHidden(!active)
                .id("status")
            }
            .animation(animateArrivals && !prepending ? Motion.quick : nil, value: conversation.items.count)
            .animation(Motion.quick, value: state)
            // Behind the thread, not in it: a hidden view in the stack still took a gap of spacing,
            // and the thread moved a line when it came with the agent starting, and again when it went.
            .background {
                if paneIsFocused, state == .working, conversation.pending.contains(where: \.queued) {
                    Button("Send Now") { Task { await conversation.sendQueuedNow() } }
                        .keyboardShortcut(.return, modifiers: [.command, .shift])
                        .opacity(0)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: ChatStyle.space(Space.readable), alignment: .leading)
            .environment(\.chatOverhang, overhang)
            .padding(.horizontal, ChatStyle.space(Space.gutter))
            .padding(.top, ChatStyle.space(Space.l))
            .padding(.bottom, ChatStyle.space(Space.xl))
            .frame(maxWidth: .infinity)
        }
        #if os(macOS)
        // Right-clicking around the messages, above them too while they don't fill the view:
        // the session's own actions. A message's menu wins over it.
        .contentShape(Rectangle())
        .contextMenu { backgroundMenu }
        #endif
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            let room = max((width - ChatStyle.space(Space.gutter) * 2 - ChatStyle.space(Space.readable)) / 2, 0)
            if abs(room - overhang) >= 1 { overhang = room }
        }
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom)
        .onScrollPhaseChange { old, phase in
            if phase == .interacting || phase == .tracking || phase == .decelerating { scrolledByYou = true }
            #if os(iOS)
            // Let go past the pull distance: load what's above, as pull to refresh does, with
            // our own loader in place of the system's spinner.
            if old == .interacting, phase != .interacting, pulled >= Self.pullDistance, hasEarlier(blocks) {
                Task { await loadEarlier() }
            }
            #endif
        }
        #if os(iOS)
        .onScrollGeometryChange(for: CGFloat.self) { geo in
            max(-(geo.contentOffset.y + geo.contentInsets.top), 0)
        } action: { _, pull in
            pulled = pull
        }
        #endif
        #if os(iOS)
        .simultaneousGesture(TapGesture().onEnded { Keyboard.dismiss() })
        #endif
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .onScrollGeometryChange(for: Bool.self) { geo in
            geo.visibleRect.maxY >= geo.contentSize.height - 80
        } action: { _, isAtBottom in
            atBottom = isAtBottom
        }
        .onChange(of: conversation.items.count) { old, _ in
            if old == 0 {
                position.scrollTo(edge: .bottom)
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(400))
                    animateArrivals = true
                    #if DEBUG && targetEnvironment(simulator)
                    if DebugFlag.scrollTop.isSet {
                        try? await Task.sleep(for: .seconds(2))
                        position.scrollTo(point: .zero)
                    }
                    if DebugFlag.loadEarlier.isSet {
                        try? await Task.sleep(for: .seconds(2))
                        let before = blocks.count
                        await loadEarlier()
                        Logger.conversation.notice("debug load earlier: blocks \(before) to \(blocks.count), shown \(shownBlocks), more \(conversation.hasEarlier)")
                    }
                    #endif
                }
            }
        }
        .onChange(of: conversation.pending.count) { old, new in
            guard new > old else { return }
            // Again once the composer has shrunk back from the sent draft, which moves the bottom.
            Task { @MainActor in
                withAnimation(Motion.gentle) { position.scrollTo(edge: .bottom) }
                try? await Task.sleep(for: .milliseconds(350))
                withAnimation(Motion.gentle) { position.scrollTo(edge: .bottom) }
            }
        }

        .scrollDismissesKeyboard(.interactively)
        .floatingChrome()
        #if os(macOS)
        .scrollTopFade()
        #endif
        .canvasBackground()
        // Always there and faded out, not added and taken away: taken away while the panel or the
        // document animated, the loader sometimes stayed behind, in the middle of the messages.
        .overlay {
            let loads = conversation.loading && conversation.items.isEmpty
            Loading(size: .small, running: loads)
                .opacity(loads ? 1 : 0)
                .animation(Motion.quick, value: loads)
                .allowsHitTesting(false)
                .accessibilityHidden(!loads)
        }
        .overlay {
            if conversation.loading && conversation.items.isEmpty {
                EmptyView()
            } else if conversation.error != nil, conversation.items.isEmpty, conversation.signIn == nil {
                EmptyConversation(reason: conversation.error) {
                    withAnimation(Motion.gentle) { model.chosenModes[conversation.session.id] = .terminal }
                }
                .transition(.opacity)
            } else if conversation.items.isEmpty, conversation.pending.isEmpty, conversation.prompt == nil,
                      conversation.signIn == nil, !conversation.working, !WaitingSlot.shows(conversation, in: model) {
                NewConversation(agent: conversation.agent.shortName)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .bottom) {
            Group {
                if !atBottom && !conversation.items.isEmpty {
                    Button {
                        withAnimation(Motion.gentle) { position.scrollTo(edge: .bottom) }
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(ChatStyle.font(17, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: ChatStyle.control, height: ChatStyle.control)
                            .background(Theme.elevated, in: Circle())
                            .floatingShadow()
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Scroll to Bottom")
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
                }
            }
            .padding(.bottom, ChatStyle.space(Space.m))
            .animation(Motion.quick, value: atBottom)
        }
        .composerBar {
            ConversationComposerBar(conversation: conversation, crease: crease, keyboardUp: keyboardUp)
        }
        .sensoryFeedback(.impact(weight: .light), trigger: conversation.prompt != nil)
        #if os(iOS)
        .onGeometryChange(for: CreaseFit.Area.self) { CreaseFit.area($0) } action: { new in withAnimation(Motion.gentle) { area = new } }
        #endif

        .onAppear {
            Logger.conversation.notice("view shown for \(conversation.session.id, privacy: .public), \(conversation.items.count) items")
            conversation.start()
            if !conversation.items.isEmpty {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(400))
                    animateArrivals = true
                }
            }
        }
        .onDisappear { conversation.stop() }
    }

    /// Images you sent, by path: an agent reading one doesn't show it a second time.
    private static func sentImagePaths(in conversation: Conversation) -> Set<String> {
        let sent = conversation.sentImagePaths
        guard !conversation.pending.isEmpty else { return sent }
        return sent.union(conversation.pending.flatMap { MediaItem.paths(in: $0.text) })
    }

    #if os(macOS)
    @ViewBuilder private var backgroundMenu: some View {
        let id = conversation.session.id
        Button("Show Terminal", systemImage: "apple.terminal") {
            withAnimation(Motion.gentle) { model.toggleMode(for: id) }
        }
        Button("Find", systemImage: "magnifyingglass") { model.findInConversation += 1 }
        if model.panesFit {
            Divider()
            Button("Split Right", systemImage: "rectangle.split.2x1") { withAnimation(Motion.gentle) { model.split(.sideBySide) } }
                .disabled(!model.canSplit)
            Button("Split Down", systemImage: "rectangle.split.1x2") { withAnimation(Motion.gentle) { model.split(.stacked) } }
                .disabled(!model.canSplit)
            if model.layout.isSplit {
                Button("Close Pane", systemImage: "xmark.rectangle") { withAnimation(Motion.gentle) { model.closePane() } }
            }
        }
    }
    #endif

    /// One block of the conversation, with what a long-press offers for it.
    @ViewBuilder private func row(_ block: ChatBlock, sent: Set<String>) -> some View {
        switch block.content {
        case .user(let text, let images):
            UserBubble(text: text, images: images, host: conversation.host)
                .menu { MessageCopy.items(text) + [pinAction(text, id: block.id)] }
        case .assistant(let text):
            AssistantText(text: text, conversation: conversation)
                .menu {
                    MessageCopy.items(text) + [
                        MenuAction("Quote in Reply", symbol: "text.quote") {
                            conversation.replyWith = ReplyMaterial(kind: .quote(text))
                        },
                        pinAction(text, id: block.id),
                    ]
                }
        case .tools(let calls):
            let images = ThreadMedia.tools(calls, sent: sent)
            VStack(alignment: .leading, spacing: ChatStyle.space(Space.s)) {
                StepsRow(calls: calls)
                if !images.isEmpty {
                    ImageStrip(items: images, direction: .received, host: conversation.host,
                               onReply: { conversation.replyWith = ReplyMaterial(kind: .image($0, ext: $1, markUp: $2)) })
                }
            }
        case .answers(let call):
            AnswersRow(questions: call.questions)
                .menu { MessageCopy.items(AnswersRow.text(call.questions)) }
        case .event(let text): EventLine(text: text)
        case .summary(let text):
            SummaryRow(text: text)
                .menu { MessageCopy.items(text) }
        case .skill(let name, let text):
            SummaryRow(text: text, title: "Skill: \(name)", symbol: "book.pages")
                .menu { MessageCopy.items(text) }
        case .report(let text):
            SummaryRow(text: text, title: "Report from an agent", symbol: "person.2")
                .menu { MessageCopy.items(text) }
        }
    }

    // MARK: - Find

    @ViewBuilder private func findHighlight(_ id: String, in matches: Set<String>, current: String?) -> some View {
        if matches.contains(id) {
            RoundedRectangle.rounded(Radius.s)
                .fill(Theme.attention.opacity(id == current ? 0.16 : 0.06))
                .padding(-Space.s)
        }
    }

    private func step(_ by: Int) {
        let matches = find.matches
        guard !matches.isEmpty else { return }
        find.index = (find.index + by + matches.count) % matches.count
        jump(to: matches[find.index])
    }

    /// Lays the block out if it's above what's shown, then scrolls it to the middle.
    private func jump(to id: String, anchor: UnitPoint = .center) {
        let blocks = self.blocks
        if let i = blocks.firstIndex(where: { $0.id == id }), blocks.count - i > shownBlocks {
            shownBlocks = blocks.count - i + Self.blockPage / 4
        }
        Task { @MainActor in
            withAnimation(Motion.gentle) { position.scrollTo(id: id, anchor: anchor) }
        }
    }

    /// Reads earlier parts of the transcript until a new match turns up or it reaches the start.
    private func searchEarlier() {
        guard !searchingEarlier else { return }
        searchingEarlier = true
        Task {
            let before = find.matches.count
            for _ in 0..<12 {
                guard conversation.hasEarlier else { break }
                await conversation.loadEarlier()
                find.refresh(in: conversation.blocks)
                if find.matches.count > before { break }
            }
            let found = find.matches.count - before
            if found > 0 {
                find.index = found - 1
                jump(to: find.matches[find.index])
            }
            searchingEarlier = false
        }
    }

    // MARK: - Earlier messages

    /// Whether there's more above: blocks not laid out yet, or more of the transcript file.
    private func hasEarlier(_ blocks: [ChatBlock]) -> Bool { blocks.count > shownBlocks || conversation.hasEarlier }

    /// The top of the list while there's more above: pull to load on iOS; on the Mac, scroll up or click.
    @ViewBuilder private var earlierHint: some View {
        Group {
            #if os(iOS)
            let reveal = loadingMore ? 1 : min(pulled / Self.pullDistance, 1)
            let shown = (hasEarlier(blocks) || loadingMore) && reveal > 0
            Loading(size: .small, running: shown)
                .opacity(shown ? reveal : 0)
                .scaleEffect(0.6 + 0.4 * reveal)
                // In the space the pull opens above the thread, then in line while it loads.
                .frame(height: loadingMore ? ChatStyle.space(Space.xl) : 1, alignment: .bottom)
                .offset(y: loadingMore ? 0 : -pulled / 2)
                .animation(Motion.quick, value: loadingMore)
            #else
            if loadingMore {
                Loading(size: .small)
            } else {
                Button {
                    scrolledByYou = true
                    Task { await loadEarlier() }
                } label: {
                    Label("Earlier Messages", systemImage: "arrow.clockwise")
                        .font(ChatStyle.font(.footnote))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, ChatStyle.space(Space.m))
                        .padding(.vertical, ChatStyle.space(Space.xs))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Load earlier messages")
            }
            #endif
        }
        .frame(maxWidth: .infinity)
        #if os(macOS)
        .onScrollVisibilityChange(threshold: 0.5) { visible in
            topVisible = visible
            if visible && scrolledByYou { Task { await loadEarlier() } }
        }
        #endif
    }

    /// Lays out or reads the stretch above, keeping the first shown message in place.
    /// Only on request, so loading can't feed itself.
    private func loadEarlier() async {
        guard hasEarlier(blocks), !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        let first = blocks.suffix(shownBlocks).first?.id
        if blocks.count > shownBlocks {
            shownBlocks += Self.blockPage
        } else {
            let before = blocks.count
            prepending = true
            await conversation.loadEarlier()
            shownBlocks += blocks.count - before
        }
        if let first {
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { position.scrollTo(id: first, anchor: .top) }
        }
        try? await Task.sleep(for: .milliseconds(300))
        prepending = false
        #if os(macOS)
        if topVisible, scrolledByYou, hasEarlier(blocks) { await loadEarlier() }
        #endif
    }

    private var blocks: [ChatBlock] { conversation.blocks }

    /// How far to pull down past the top to load earlier messages.
    private static let pullDistance: CGFloat = 70

    /// The first block that arrived since the session was last read, when it opened unread,
    /// and how many messages came from there on.
    private var unread: (id: String, count: Int)? {
        guard let readTo = model.sessions.marks.readUpTo[conversation.session.id] else { return nil }
        return conversation.unread(after: readTo)
    }
}

/// Find's state, apart from the view: a keystroke changes only the query, which only the find
/// bar reads, and the matches change once the typing pauses.
@MainActor
@Observable
final class ThreadFind {
    var shown = false
    var query = ""
    /// The text the matches are for, as typed.
    private(set) var word: String?
    /// The blocks that contain it, oldest first.
    private(set) var matches: [String] = [] { didSet { matchSet = Set(matches) } }
    private(set) var matchSet: Set<String> = []
    var index = 0

    var current: String? { matches.indices.contains(index) ? matches[index] : nil }

    /// Matches for the query, the newest one current.
    func search(in blocks: [ChatBlock]) {
        let q = query.trimmingCharacters(in: .whitespaces)
        word = q.isEmpty ? nil : q
        matches = Self.matches(of: q, in: blocks)
        index = max(matches.count - 1, 0)
    }

    /// Matches again after the blocks changed, keeping the current one.
    func refresh(in blocks: [ChatBlock]) {
        guard let word else { return }
        let was = current
        let found = Self.matches(of: word, in: blocks)
        guard found != matches else { return }
        matches = found
        index = was.flatMap { found.firstIndex(of: $0) } ?? min(index, max(found.count - 1, 0))
    }

    func close() {
        shown = false
        query = ""
        word = nil
        matches = []
        index = 0
    }

    private static func matches(of q: String, in blocks: [ChatBlock]) -> [String] {
        guard !q.isEmpty else { return [] }
        let lower = q.lowercased()
        return blocks.filter { $0.searchText.contains(lower) }.map(\.id)
    }
}

/// The find bar, a view of its own so typing in it redraws only it.
private struct FindOverlay: View {
    @Bindable var find: ThreadFind
    let conversation: Conversation
    let searchingEarlier: Bool
    let onSearched: () -> Void
    let onStep: (Int) -> Void
    let onSearchEarlier: () -> Void
    let onClose: () -> Void

    var body: some View {
        FindBar(query: $find.query, count: find.matches.count, current: min(find.index, max(find.matches.count - 1, 0)),
                canSearchEarlier: conversation.hasEarlier, searchingEarlier: searchingEarlier,
                onStep: onStep, onSearchEarlier: onSearchEarlier, onClose: onClose)
            // Searched once typing pauses, not on every key.
            .task(id: find.query) {
                guard find.query.trimmingCharacters(in: .whitespaces) != (find.word ?? "") else { return }
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                find.search(in: conversation.blocks)
                onSearched()
            }
    }
}

/// Where the messages that arrived since you last looked begin.
/// Quiet on purpose: a faint line and a small label, there to find your place, not to call for attention.
private struct UnreadLine: View {
    @Environment(\.displayScale) private var scale

    var body: some View {
        HStack(spacing: ChatStyle.space(Space.s)) {
            line
            Text("New")
                .font(ChatStyle.font(.caption2, weight: .medium))
                .foregroundStyle(.secondary)
            line
        }
        .padding(.vertical, ChatStyle.space(Space.xxs))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("New messages start here")
    }

    /// One pixel, a step firmer than a hairline so it reads as a mark rather than a divider.
    private var line: some View { Color.primary.opacity(0.16).frame(height: 1 / scale) }
}

/// Scrolls up to the unread line while it's out of sight.
private struct UnreadJump: View {
    let count: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(count == 1 ? "1 New Message" : "\(count) New Messages", systemImage: "arrow.up")
                .font(ChatStyle.font(.subheadline, weight: .semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, ChatStyle.space(Space.m))
                .padding(.vertical, ChatStyle.space(Space.s))
                .glassEffect(.regular.interactive(), in: .capsule)
        }
        .buttonStyle(.plain)
        .help("Jump to the first unread message")
    }
}

// MARK: - Rows

extension ConversationView {
    /// Pins or unpins the message, with where it came from.
    func pinAction(_ text: String, id: String) -> MenuAction {
        if model.pins.isPinned(message: id) {
            return MenuAction("Unpin", symbol: "pin.slash") { model.pins.unpin(message: id) }
        }
        return MenuAction("Pin", symbol: "pin") {
            let session = conversation.session
            model.pins.pin(text, source: .init(session: session.name, host: session.host, folder: session.path,
                                               conversation: conversation.conversationID, message: id))
            Haptics.selection()
        }
    }
}

/// The agent's screen when it waits for something the conversation can't show. A view of its
/// own, since it reads the session list: each scan then redraws this, not every message.
private struct WaitingSlot: View {
    @Environment(AppModel.self) private var model
    let conversation: Conversation

    /// Whether the agent waits on something only its terminal shows, so its screen is shown here.
    static func shows(_ conversation: Conversation, in model: AppModel) -> Bool {
        model.session(id: conversation.session.id)?.state == .needsYou && !conversation.screenTail.isEmpty
    }

    var body: some View {
        if Self.shows(conversation, in: model) {
            WaitingCard(agent: conversation.agent.shortName, lines: conversation.screenTail) {
                withAnimation(Motion.gentle) { model.chosenModes[conversation.session.id] = .terminal }
            }
            .transition(Motion.appear)
        }
    }
}
