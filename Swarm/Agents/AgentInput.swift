import Foundation
import Observation
import SwiftUI

/// What input needs of the conversation's screen: the screen as shown, a fresh read of it,
/// and a way to show at once what keys just sent will change.
@MainActor
protocol ScreenShowing: AnyObject {
    var screen: ScreenState { get }
    func readScreen() async
    /// Shows the screen with `change` until the next read shows it as it is.
    func assume(_ change: (inout ScreenState) -> Void)
}

/// The input half of a conversation: messages, answers, menu choices, modes and queue recalls,
/// sent through the agent's pane one at a time, and the messages still on their way.
@MainActor
@Observable
final class AgentInput {
    private enum Timing {
        static let afterCode: Duration = .milliseconds(500)
        /// Between the interrupt and Enter, on the host: the agent needs a moment to put the queue back.
        static let interruptToEnter: Double = 0.7
        /// The longest the queue shows as sending when the agent doesn't take it up.
        static let sendingQueued: Duration = .seconds(10)
        static let afterChoice: Duration = .milliseconds(400)
        static let afterKey: Duration = .milliseconds(300)
        static let afterStep: Duration = .milliseconds(350)
        static let menuKeyPause: Double = 0.1
    }

    /// Messages sent from here that the transcript doesn't show yet.
    private(set) var pending: PendingMessages
    /// An answer to the question card is on its way.
    private(set) var isAnswering = false
    /// Send Now is on its way: the queued messages show as sending until the agent takes them.
    private(set) var sendingQueued = false
    /// A message didn't get through: the send failed, or the agent idles with it unread because
    /// a terminal menu took the keys. Shown as a dot on the terminal button.
    private(set) var blocked = false

    /// The pane keys go to, which the transcript's registry names.
    @ObservationIgnored var pane: PaneInput
    /// The screen input reads and waits on: the conversation, which owns this.
    @ObservationIgnored weak var screen: (any ScreenShowing)?
    @ObservationIgnored private var sendFailed = false
    /// The latest send; each send waits for the one before, so messages go out in order.
    @ObservationIgnored private var lastSend: Task<Void, Never>?
    private let source: any TranscriptSource
    private let agent: any AgentPlugin
    private let reader: TranscriptReader

    init(pane: PaneInput, agent: any AgentPlugin, source: any TranscriptSource, reader: TranscriptReader) {
        self.pane = pane
        self.agent = agent
        self.source = source
        self.reader = reader
        pending = PendingMessages { [source] in source.textForMatching($0) }
    }

    private var shown: ScreenState { screen?.screen ?? ScreenState() }

    private func readScreen() async { await screen?.readScreen() }

    // MARK: - Pending messages

    /// Settles pending messages that arrived in the transcript.
    func settle(_ arrivals: [TranscriptArrival]) {
        for arrival in arrivals where !pending.isEmpty { pending.settle(with: arrival) }
        updateBlocked()
    }

    /// Forgets what was on its way, for a transcript that started over.
    func reset(keepingMessages: Bool) {
        pending.reset(keepingMessages: keepingMessages)
    }

    func updateBlocked() {
        let now = sendFailed || !shown.working && pending.hasStuck(now: .now)
        if now != blocked { blocked = now }
    }

    // MARK: - Sending

    /// Sends a message or command through the pane. The message shows as pending at once;
    /// sends go one at a time, in order, so quick messages never paste into each other.
    /// `queued` says it waits its turn, for messages put back in the agent's queue: going in
    /// behind one the agent hasn't started on yet, they read the screen as idle and lost their label.
    func send(_ text: String, queued: Bool? = nil) async throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let isCommand = source.isCommand(trimmed)
        // A question with a free-text row is open: the message is the answer, typed into that row
        // and submitted. Typed into the menu as a message, its letters went nowhere.
        if !isCommand, let other = shown.prompt?.options.first(where: \.isFreeText) {
            if await answer(trimmed, in: other, finishingForm: true) { return }
            // Still open and not answered, another answer going out: the message goes back in the field.
            if shown.prompt != nil { throw CancellationError() }
        }
        let echo = PendingMessage(text: trimmed, queued: queued ?? shown.working)
        if !isCommand { withAnimation(Motion.quick) { pending.add(echo) } }
        let previous = lastSend
        let (done, finish) = AsyncStream<Void>.makeStream()
        lastSend = Task { for await _ in done {} }
        defer { finish.finish() }
        await previous?.value
        do {
            try await pane.send(trimmed, isCommand: isCommand)
            sendFailed = false
        } catch {
            pending.remove(echo.id)
            sendFailed = true
            updateBlocked()
            throw error
        }
        if isCommand { await reader.commandSent() }
        await readScreen()
    }

    /// Enters a sign-in code into the agent's waiting field.
    func enterCode(_ code: String) async {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, await runKeys({ try await $0.enterCode(trimmed) }) else { return }
        screen?.assume { $0.signIn = nil }
        try? await Task.sleep(for: Timing.afterCode)
        await readScreen()
    }

    func press(_ key: String) async {
        guard await runKeys({ try await $0.press(key) }) else { return }
        screen?.assume { $0.prompt = nil }
        try? await Task.sleep(for: Timing.afterKey)
        await readScreen()
    }

    func interrupt() async { await press(source.interruptKey) }

    /// Sends one queued message now, the oldest without `message`, and leaves the rest queued.
    /// Interrupting the agent makes it take its whole queue, so with more than one queued, the
    /// queue comes back first, as Delete takes it, then the agent is interrupted, the message
    /// goes in on its own and the rest are queued again, in order.
    func sendQueuedNow(_ message: PendingMessage? = nil) async {
        let queued = pending.all.filter(\.queued)
        guard !sendingQueued, let chosen = message ?? queued.first else { return }
        guard queued.count > 1, source.recallQueue(length: 1) != nil else { return await sendAllQueuedNow() }
        sendingQueued = true
        defer { sendingQueued = false }
        let length = queued.map(\.text.count).reduce(0, +) + max(queued.count - 1, 0) + 2
        var recalled = false
        guard await runKeys({ recalled = try await $0.recallQueue(length: length) }), recalled else { return }
        for m in queued { pending.remove(m.id) }
        guard await runKeys({ try await $0.press([source.interruptKey], pause: 0) }) else { return }
        try? await Task.sleep(for: .seconds(Timing.interruptToEnter))
        await readScreen()
        try? await send(chosen.text)
        for m in queued where m.id != chosen.id { try? await send(m.text, queued: true) }
    }

    /// Interrupts the agent so it takes up the queue, then Enter in case it put the queue back
    /// in its input box.
    /// Both keys go in one command, the pause on the host: two round trips and a wait here
    /// made it feel stuck over a phone link.
    private func sendAllQueuedNow() async {
        guard !sendingQueued else { return }
        sendingQueued = true
        guard await runKeys({ try await $0.press([source.interruptKey, "Enter"], pause: Timing.interruptToEnter) }) else {
            sendingQueued = false
            return
        }
        screen?.assume { $0.prompt = nil }
        await readScreen()
        try? await Task.sleep(for: Timing.sendingQueued)
        sendingQueued = false
    }

    /// Takes queued messages back: one, or all of them. The agent keeps one queue, so taking one
    /// back recalls them all and queues the rest again, in order.
    func deleteQueued(_ message: PendingMessage? = nil) async {
        let queued = pending.all
        let keep = message.map { m in queued.filter { $0.id != m.id } } ?? []
        let length = queued.map(\.text.count).reduce(0, +) + max(queued.count - 1, 0) + 2
        var recalled = false
        guard await runKeys({ recalled = try await $0.recallQueue(length: length) }), recalled else { return }
        pending.removeAll()
        for m in keep { try? await send(m.text, queued: m.queued || shown.working) }
        await readScreen()
    }

    // MARK: - Menus

    /// Picks a menu choice with the keys the plugin gives.
    func choose(_ option: AgentPrompt.Option) async {
        await answering { prompt in
            guard let option = prompt.matching(option) else { return false }
            let keys = agent.keys(choosing: option, in: prompt)
            guard !keys.isEmpty else { return false }
            return await runKeys { try await $0.press(keys, pause: Timing.menuKeyPause) }
        }
    }

    /// Types an answer into the question's free-text row and submits it. False when it didn't
    /// go: the question closed, or another answer is on its way. `finishingForm`, for a message
    /// typed as the answer: when the question is one of several, the form goes in with it.
    @discardableResult
    func answer(_ text: String, in option: AgentPrompt.Option, finishingForm: Bool = false) async -> Bool {
        guard !text.isEmpty else { return false }
        var inForm = false
        let sent = await answering { prompt in
            guard let option = prompt.matching(option) else { return false }
            inForm = prompt.inForm
            // In the field a number key types itself, so it only moves there from another row.
            // With checkboxes a number key ticks its row and stays put, so arrows move there instead.
            let moving = prompt.cursorInField ? []
                : (option.key.isEmpty || prompt.isMultiSelect ? Array(prompt.arrowKeys(to: option).dropLast()) : [option.key])
            // Typing ticks a checkbox field, and Enter on it would untick it: its Submit row, under
            // it, moves on instead.
            let submit = prompt.isMultiSelect ? ["Down", "Enter"] : ["Enter"]
            return await runKeys { try await $0.answer(text, moving: moving, submit: submit) }
        }
        if sent, finishingForm, inForm { await submitForm() }
        return sent
    }

    /// Sends a form after one answer, the others left unanswered, as a message answers the whole
    /// form: Tab steps to the review, whose submit choice sends it.
    private func submitForm() async {
        for _ in 0..<8 {
            guard let prompt = shown.prompt, prompt.inForm else { return }
            if prompt.isReview {
                if let submit = agent.submitChoice(inReview: prompt) { await choose(submit) }
                return
            }
            guard await runKeys({ try await $0.press("Tab") }) else { return }
            try? await Task.sleep(for: Timing.afterChoice)
            await readScreen()
        }
    }

    /// Runs one answer at a time against the screen as it is now, not as last polled: a stale
    /// cursor or a second tap once sent number keys into the free-text field. The card stays,
    /// marked busy, until the screen shows the next question or none.
    @discardableResult
    private func answering(_ send: (AgentPrompt) async -> Bool) async -> Bool {
        guard !isAnswering else { return false }
        isAnswering = true
        defer { isAnswering = false }
        await readScreen()
        guard let prompt = shown.prompt, await send(prompt) else { return false }
        try? await Task.sleep(for: Timing.afterChoice)
        await readScreen()
        return true
    }

    // MARK: - Settings

    /// Steps through the agent's modes until the footer shows `target`, as Shift-Tab does by
    /// hand; gives up after a full cycle when the agent doesn't offer it.
    func setMode(_ target: AgentMode) async {
        guard let key = source.modeKey else { return }
        for _ in 0..<AgentMode.allCases.count {
            if shown.mode == target { return }
            guard await runKeys({ try await $0.press(key) }) else { return }
            try? await Task.sleep(for: Timing.afterStep)
            await readScreen()
        }
    }

    func setModel(_ model: String) async {
        guard let command = source.modelCommand(model) else { return }
        try? await send(command)
    }

    /// Sets the effort by command, or by cycling until the footer shows it.
    func setEffort(_ level: String) async {
        if let command = source.effortCommand(level) {
            try? await send(command)
        } else if let key = source.effortCycleKey {
            for _ in 0..<max(source.effortLevels.count, 1) {
                if shown.effort?.lowercased() == level.lowercased() { return }
                guard await runKeys({ try await $0.press(key) }) else { return }
                try? await Task.sleep(for: Timing.afterStep)
                await readScreen()
            }
        }
    }

    func nextModel() async {
        guard let key = source.nextModelKey else { return }
        await press(key)
    }

    /// Sends keys through the pane; on failure marks the conversation blocked and returns false.
    private func runKeys(_ keys: (PaneInput) async throws -> Void) async -> Bool {
        do {
            try await keys(pane)
            return true
        } catch {
            sendFailed = true
            updateBlocked()
            return false
        }
    }

    #if DEBUG
    /// Shows a message as pending without sending it, for demo mode.
    func demoPending(_ text: String) {
        withAnimation(Motion.quick) { pending.add(PendingMessage(text: text, queued: shown.working)) }
    }
    #endif
}
