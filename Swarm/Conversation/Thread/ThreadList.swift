import SwiftUI
import os

/// The conversation's messages, scrolled and paged. It writes the scroll state it measures into
/// `scroll` and reads none of it but what lays the rows out, so scrolling doesn't redraw them.
/// A plain stack, not a lazy one: exact heights keep the view pinned to the end as messages arrive.
/// On Mac a gradient stands in for the scroll edge effect, which doesn't reach a split view's detail column.
struct ThreadList: View {
    @Environment(AppModel.self) private var model
    let conversation: Conversation
    @Bindable var scroll: ThreadScroll
    let find: ThreadFind
    let media: ThreadMediaSource
    /// The room on each side of the reading column, out to the window's margins.
    @State private var overhang: CGFloat = 0

    var body: some View {
        let blocks = conversation.blocks
        let sent = Self.sentImagePaths(in: conversation)
        let current = find.current
        let found = find.matchSet
        let unreadID = UnreadJumpOverlay.unread(in: conversation, model: model)?.id
        let state = Self.state(of: conversation)
        ScrollView {
            VStack(alignment: .leading, spacing: ChatStyle.space(Space.xl)) {
                if scroll.hasEarlier(conversation) {
                    EarlierHint(conversation: conversation, scroll: scroll)
                } else if let title = conversation.title {
                    Text(title)
                        .font(ChatStyle.font(.footnote, weight: .medium))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, ChatStyle.space(Space.s))
                }
                ForEach(scroll.shown(blocks)) { block in
                    if block.id == unreadID {
                        UnreadLine()
                            .onScrollVisibilityChange(threshold: 0.5) { visible in
                                scroll.unreadVisible = visible
                                if visible { scroll.unreadSeen = true }
                            }
                    }
                    ThreadRow(block: block, conversation: conversation, sent: sent)
                        .environment(\.threadMedia, media)
                        .environment(\.findWord, current == block.id ? find.word : nil)
                        .background { FindHighlight(found: found.contains(block.id), current: current == block.id) }
                        // A sent message arriving replaces its pending copy in the same spot: an
                        // entrance there drew both at once, and the thread jumped a message's height.
                        .transition(conversation.tookPendingPlace.contains(block.id) ? .identity : ConversationView.arrival)
                        .id(block.id)
                }
                ThreadFooter(conversation: conversation, state: state)
            }
            .animation(scroll.animateArrivals && !scroll.prepending ? Motion.quick : nil, value: conversation.items.count)
            .animation(Motion.quick, value: state)
            // Behind the thread, not in it: a hidden view in the stack still took a gap of spacing,
            // and the thread moved a line when it came with the agent starting, and again when it went.
            // ⌘S, or ⇧⌘↩, sends the oldest queued message, whatever the agent's state reads.
            .background {
                if conversation.pending.contains(where: \.queued) {
                    Button("Send Now") { Task { await conversation.sendQueuedNow() } }
                        .keyboardShortcut("s", modifiers: .command)
                        .opacity(0)
                        .accessibilityHidden(true)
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
        .contextMenu { ThreadBackgroundMenu(id: conversation.session.id) }
        #endif
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            let room = max((width - ChatStyle.space(Space.gutter) * 2 - ChatStyle.space(Space.readable)) / 2, 0)
            if abs(room - overhang) >= 1 { overhang = room }
        }
        .scrollPosition($scroll.position)
        .defaultScrollAnchor(.bottom)
        .onScrollPhaseChange { old, phase in
            if phase == .interacting || phase == .tracking || phase == .decelerating { scroll.scrolledByYou = true }
            #if os(iOS)
            // Let go past the pull distance: load what's above, as pull to refresh does, with
            // our own loader in place of the system's spinner.
            if old == .interacting, phase != .interacting, scroll.pulled >= ThreadScroll.pullDistance, scroll.hasEarlier(conversation) {
                Task { await scroll.loadEarlier(conversation) }
            }
            #endif
        }
        #if os(iOS)
        .onScrollGeometryChange(for: CGFloat.self) { geo in
            max(-(geo.contentOffset.y + geo.contentInsets.top), 0)
        } action: { _, pull in
            scroll.pulled = pull
        }
        .simultaneousGesture(TapGesture().onEnded { Keyboard.dismiss() })
        #endif
        // Following the end only while you're at it: scrolled up, new messages grow the thread
        // below what you're reading instead of pushing it up.
        .defaultScrollAnchor(scroll.atBottom ? .bottom : .top, for: .sizeChanges)
        .onScrollGeometryChange(for: Bool.self) { geo in
            geo.visibleRect.maxY >= geo.contentSize.height - 80
        } action: { _, isAtBottom in
            scroll.atBottom = isAtBottom
            scroll.keepTop(isAtBottom ? nil : conversation.blocks)
            // Back at the end, the stretch read above goes again: the stack isn't lazy, so every
            // message laid out once stayed laid out, and each arrival cost more the longer you read.
            if isAtBottom, scroll.shownBlocks > ThreadScroll.blockPage, !scroll.prepending {
                var quiet = Transaction(); quiet.disablesAnimations = true
                withTransaction(quiet) { scroll.shownBlocks = ThreadScroll.blockPage }
            }
        }
        .onChange(of: conversation.items.count) { old, _ in
            guard old == 0 else { return }
            scroll.position.scrollTo(edge: .bottom)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                scroll.animateArrivals = true
            }
        }
        .onChange(of: blocks.count) { old, new in
            // Scrolled up, the oldest shown message stays laid out as new ones come, so the
            // messages above you don't shift.
            if !scroll.atBottom, new > old, old > 0 { scroll.shownBlocks += new - old }
        }
        .onChange(of: conversation.pending.count) { old, new in
            guard new > old else { return }
            // Again once the composer has shrunk back from the sent draft, which moves the bottom.
            Task { @MainActor in
                scroll.scrollToBottom()
                try? await Task.sleep(for: .milliseconds(350))
                scroll.scrollToBottom()
            }
        }
        .onChange(of: conversation.blocksVersion) { if find.shown { find.refresh(in: conversation.blocks) } }
        .task(id: model.jumps[conversation.session.id]) { await jumpToTapped() }
        #if DEBUG && targetEnvironment(simulator)
        .task { await debugScroll() }
        #endif
        .scrollDismissesKeyboard(.interactively)
        .floatingChrome()
        #if os(macOS)
        .scrollTopFade()
        #endif
        .canvasBackground()
    }

    /// Scrolls to the message a tapped notification is about, once it's read: the push can
    /// come before the transcript reaches the app. After the first load, which scrolls to the end.
    private func jumpToTapped() async {
        let id = conversation.session.id
        guard let entry = model.jumps[id] else { return }
        for _ in 0..<40 {
            if !conversation.items.isEmpty, let block = ChatBlocks.block(showing: entry, items: conversation.items, blocks: conversation.blocks) {
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled else { return }
                scroll.jump(to: block, in: conversation.blocks, anchor: .top)
                break
            }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
        }
        if model.jumps[id] == entry { model.jumps[id] = nil }
    }

    #if DEBUG && targetEnvironment(simulator)
    private func debugScroll() async {
        if DebugFlag.scrollTop.isSet {
            try? await Task.sleep(for: .seconds(2))
            scroll.position.scrollTo(point: .zero)
        }
        if DebugFlag.loadEarlier.isSet {
            try? await Task.sleep(for: .seconds(2))
            let before = conversation.blocks.count
            await scroll.loadEarlier(conversation)
            Logger.conversation.notice("debug load earlier: blocks \(before) to \(conversation.blocks.count), shown \(scroll.shownBlocks), more \(conversation.hasEarlier)")
        }
    }
    #endif
}

/// A find match's ground behind its message, stronger on the current one.
private struct FindHighlight: View {
    let found: Bool
    let current: Bool

    var body: some View {
        if found {
            RoundedRectangle.rounded(Radius.s)
                .fill(Theme.attention.opacity(current ? 0.16 : 0.06))
                .padding(-Space.s)
        }
    }
}

extension ThreadList {
    /// The agent's state as the conversation shows it, from what it sees on the agent's screen.
    static func state(of conversation: Conversation) -> AgentState {
        conversation.agent.state(status: nil, screen: AgentScreen(working: conversation.working, prompt: conversation.prompt))
    }

    /// Images you sent, by path: an agent reading one doesn't show it a second time.
    static func sentImagePaths(in conversation: Conversation) -> Set<String> {
        let sent = conversation.sentImagePaths
        guard !conversation.pending.isEmpty else { return sent }
        return sent.union(conversation.pending.flatMap { MediaItem.paths(in: $0.text) })
    }
}
