import SwiftUI

/// Under the conversation: the agent's open plan, the composer and the usage line,
/// lifted clear of the Duo's crease and the keyboard.
struct ConversationComposerBar: View {
    let conversation: Conversation
    /// Where the composer goes on a folded Duo, so it never sits on the crease.
    let crease: CreaseFit
    /// While it's down, the usage line sits in the home indicator's band.
    var keyboardUp = false
    /// The band above the home indicator, read from the window whenever the bar's width changes
    /// (rotating or unfolding). Never from the bar's own safe area: the padding below moves the bar
    /// into that area, and measuring it there loops layout until the watchdog kills the app.
    @State private var homeIndicator: CGFloat = Self.windowHomeIndicator

    var body: some View {
        let showsStrip = !crease.compact && conversation.showsActivityStrip(at: .now)
        let hasStatusRow = !crease.compact && (conversation.usage != nil || conversation.modelName != nil)
        VStack(spacing: Space.sm) {
            if !crease.compact {
                if !conversation.finishedTasks.isEmpty && !conversation.hasBackgroundWork {
                    // Re-check once a minute while idle so a finished batch fades out after expiry.
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        if conversation.showsActivityStrip(at: context.date) {
                            ActivityStrip(conversation: conversation, keyboardUp: keyboardUp, now: context.date)
                                .transition(.opacity.combined(with: .move(edge: .bottom)))
                        }
                    }
                } else if showsStrip {
                    ActivityStrip(conversation: conversation, keyboardUp: keyboardUp)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            Composer(conversation: conversation)
                .environment(\.composerSingleRow, crease.compact)
            if hasStatusRow {
                HStack(alignment: .center, spacing: Space.s) {
                    Spacer(minLength: 0)
                    if conversation.modelName != nil {
                        AgentSettingsButton(conversation: conversation)
                            .fixedSize()
                    }
                    if let usage = conversation.usage {
                        UsageLine(usage: usage, account: conversation.account, apiKeyNote: conversation.apiKeyNote,
                                  onOpen: conversation.refreshUsage)
                            .fixedSize()
                    }
                }
                .padding(.top, -Space.s)
                .transition(.opacity)
            }
        }
        .frame(maxHeight: crease.maxHeight, alignment: .bottom)
        .padding(.bottom, crease.lift)
        .frame(maxWidth: ChatStyle.space(Space.readable) + Space.xl * 2)
        .padding(.horizontal, Space.m)
        .onGeometryChange(for: CGFloat.self) { _ in Self.windowHomeIndicator } action: { homeIndicator = $0 }
        // Keep the status row just above the home indicator's touch zone when the keyboard is down
        // so its buttons stay tappable without lifting the input box far off the bottom.
        .padding(.bottom, keyboardUp || (conversation.usage == nil && conversation.modelName == nil)
                 ? Space.s : -max(homeIndicator - Space.l, 0))
        .animation(Motion.quick, value: showsStrip)
        .animation(Motion.quick, value: hasStatusRow)
        .animation(Motion.gentle, value: conversation.prompt)
        #if os(macOS)
        .frame(maxWidth: .infinity)
        .background(alignment: .top) {
            LinearGradient(stops: [.init(color: Theme.canvas.opacity(0), location: 0),
                                   .init(color: Theme.canvas, location: 0.5),
                                   .init(color: Theme.canvas, location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .padding(.top, -Space.xl)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
        }
        #endif
    }
}

extension ConversationComposerBar {
    static var windowHomeIndicator: CGFloat {
        #if os(iOS)
        let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
        return windows.first?.safeAreaInsets.bottom ?? 0
        #else
        return 0
        #endif
    }
}

extension View {
    /// The composer's bar: a safe-area bar on iOS so the conversation softens under it,
    /// a plain inset with its own fade on the Mac, whose bar draws a hairline across the window.
    @ViewBuilder func composerBar(@ViewBuilder _ bar: () -> some View) -> some View {
        #if os(macOS)
        safeAreaInset(edge: .bottom, spacing: 0, content: bar)
        #else
        safeAreaBar(edge: .bottom, spacing: 0, content: bar)
        #endif
    }
}
