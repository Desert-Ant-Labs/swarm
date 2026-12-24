import SwiftUI
import MarkdownUI

/// A run of tool calls in words ("Ran a command, read a file"), expanding into each step and its output.
struct StepsRow: View {
    let calls: [ToolCall]
    @State private var open = startsOpen
    #if DEBUG
    private static let startsOpen = DebugFlag.demoOpenSteps.isSet
    #else
    private static let startsOpen = false
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.sm)) {
            Button {
                withAnimation(Motion.quick) { open.toggle() }
            } label: {
                HStack(spacing: ChatStyle.space(Space.s)) {
                    Image(systemName: Self.headerSymbol(for: calls))
                        .font(ChatStyle.font(12.5, weight: .regular))
                        .frame(width: ChatStyle.size(Size.stepIcon))
                    Self.headline(calls)
                        .lineLimit(Self.thoughtSentence(calls) == nil || Self.longThought(calls) != nil ? 1 : 2)
                        .fixedSize(horizontal: false, vertical: true)
                    if calls.contains(where: \.isError) {
                        Image(systemName: "exclamationmark.circle")
                            .foregroundStyle(Theme.attention)
                            .accessibilityLabel("A step failed")
                    }
                    Image(systemName: "chevron.right")
                        .font(ChatStyle.font(.caption2, weight: .semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                    Spacer(minLength: 0)
                }
                .font(ChatStyle.font(14))
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                VStack(alignment: .leading, spacing: ChatStyle.space(Space.s)) {
                    // One step's row above already names it, so its output shows without a second header.
                    ForEach(calls, id: \.id) { StepDetail(call: $0, headless: calls.count == 1) }
                }
                .padding(.leading, ChatStyle.space(Space.xl) + ChatStyle.space(Space.xxs))
                .transition(.opacity.combined(with: .offset(y: -4)))
            }
        }
    }

    /// The symbol for the collapsed steps row: a single tool's icon, `brain` for thought-only runs,
    /// or `list.bullet` for several tools.
    nonisolated static func headerSymbol(for calls: [ToolCall]) -> String {
        let actions = calls.filter { $0.category != .thinking }
        if actions.isEmpty { return "brain" }
        return actions.count == 1 ? actions[0].symbol : "list.bullet"
    }

    /// The row's words: what the steps did, a long thought's length in time, or a short
    /// thought's first sentence.
    static func headline(_ calls: [ToolCall]) -> Text {
        if let took = longThought(calls) { return Text("Thought for \(took)") }
        // A short thought reads as its first sentence; its icon says it's a thought.
        guard let sentence = thoughtSentence(calls) else { return Text(describe(calls)) }
        return Text(sentence).italic()
    }

    /// How long a lone thought of several paragraphs took, "3m 29s": its opening sentence
    /// says little of where it went, and opening the row shows it all.
    nonisolated static func longThought(_ calls: [ToolCall]) -> String? {
        guard calls.count == 1, let thought = calls.first, isLong(thought),
              let start = thought.startedAt, let end = thought.finishedAt, end.timeIntervalSince(start) >= 1 else { return nil }
        return TurnActivity.elapsed(end.timeIntervalSince(start))
    }

    nonisolated static func isLong(_ call: ToolCall) -> Bool {
        call.category == .thinking && !call.isRemark
            && (TurnActivity.paragraphs(of: call.detail).count > 2 || call.detail.count > 600)
    }

    /// The first sentence of a run that is one thought with words, to show beside it: from its
    /// first line, without Markdown, up to a list that starts in the line, and without the colon
    /// that led into a list.
    nonisolated static func thoughtSentence(_ calls: [ToolCall]) -> String? {
        guard calls.count == 1, let thought = calls.first, thought.category == .thinking else { return nil }
        var line = ToolCall.thoughtPreview(thought.detail, fallback: "")
        guard !line.isEmpty else { return nil }
        if let list = line.firstMatch(of: #/:\s+(?:[-*•]|\d+[.)])\s/#) { line = String(line[..<list.range.lowerBound]) }
        if let end = TurnActivity.sentenceEnds(in: line).first {
            line = String(line[..<end.lowerBound]) + String(line[end].prefix(1))
        }
        while line.hasSuffix(":") { line.removeLast() }
        return line
    }

    /// The steps of the thread's last row that are settled while the agent works: without the
    /// running step or the newest thought, which the row of what it does now shows instead.
    nonisolated static func settled(_ calls: [ToolCall]) -> [ToolCall] {
        var calls = calls[...]
        if let last = calls.last, last.category != .thinking, last.result == nil { calls = calls.dropLast() }
        while calls.last?.category == .thinking { calls = calls.dropLast() }
        return Array(calls)
    }

    /// One step reads as what it did; several as what each kind did, naming up to two files
    /// or one command, in first-seen order. Thoughts fold in quietly alongside tool calls and
    /// show as "Thought" only when alone.
    nonisolated static func describe(_ calls: [ToolCall]) -> String {
        let actions = calls.filter { $0.category != .thinking }
        if actions.isEmpty {
            let thoughts = calls.filter { !$0.isRemark }.count
            return thoughts <= 1 ? "Thought" : "Thought \(thoughts) times"
        }
        if actions.count == 1 { return done(actions[0]) }
        // A read or edit that failed didn't happen; a command that failed still ran.
        let failed = actions.filter(\.didNothing)
        var order: [ToolCall.Category] = []
        var counts: [ToolCall.Category: Int] = [:]
        var files: [ToolCall.Category: Set<String>] = [:]
        for call in actions where !call.didNothing {
            let c = call.category
            if counts[c] == nil { order.append(c) }
            counts[c, default: 0] += 1
            if c == .read || c == .edit, !call.detail.isEmpty { files[c, default: []].insert(call.detail) }
        }
        var parts = order.map { c -> String in
            let ofKind = actions.filter { $0.category == c && !$0.didNothing }
            if let names = files[c].map({ $0.map { ($0 as NSString).lastPathComponent }.sorted() }), (1...2).contains(names.count),
               Set(names).count == names.count {
                return "\(c == .read ? "read" : "edited") \(names.joined(separator: " and "))"
            }
            if ofKind.count == 1, c == .command || c == .agent || c == .search || c == .web {
                let words = done(ofKind[0])
                return words.prefix(1).lowercased() + words.dropFirst()
            }
            let n = files[c].map { max($0.count, 1) } ?? counts[c] ?? 1
            return phrase(c, n)
        }
        // Left out when a later try at the same file worked.
        for c in [ToolCall.Category.read, .edit] {
            let missed = Set(failed.filter { $0.category == c }.map(\.detail)).subtracting(files[c] ?? [])
            guard !missed.isEmpty else { continue }
            let names = missed.count <= 2 ? missed.map { ($0 as NSString).lastPathComponent }.sorted().joined(separator: " and ") : "\(missed.count) files"
            parts.append("didn't \(c == .read ? "read" : "edit") \(names.isEmpty ? "a file" : names)")
        }
        guard let first = parts.first else { return "" }
        let joined = ([first.prefix(1).uppercased() + first.dropFirst()] + parts.dropFirst()).joined(separator: ", ")
        return joined
    }

    /// A finished step in words: "Ran the tests" for "Run the tests". A step named by its
    /// command line reads as running a command, the line itself being in its detail.
    nonisolated static func done(_ call: ToolCall) -> String {
        let summary = call.summary.trimmingCharacters(in: .whitespaces)
        // A step that never ended, cut off by an interrupt, keeps its name as it was given.
        if call.result == nil, call.category != .thinking { return summary.isEmpty ? "Run a command" : summary }
        if call.didNothing, let words = StepWords.undone(summary) { return words }
        if let words = StepWords.done(summary) { return words }
        if call.category == .command {
            let line = call.detail.split(separator: "\n").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            if summary.isEmpty || summary == line { return "Ran a command" }
        }
        return summary
    }

    nonisolated private static func phrase(_ c: ToolCall.Category, _ n: Int) -> String {
        let one = n == 1
        switch c {
        case .command: return one ? "ran a command" : "ran \(n) commands"
        case .read: return one ? "read a file" : "read \(n) files"
        case .edit: return one ? "edited a file" : "edited \(n) files"
        case .search: return one ? "searched" : "searched \(n) times"
        case .web: return one ? "looked something up" : "looked up \(n) things"
        case .agent: return one ? "ran an agent" : "ran \(n) agents"
        case .plan: return "updated the plan"
        case .thinking: return one ? "thought" : "thought \(n) times"
        case .question: return one ? "asked a question" : "asked \(n) questions"
        case .other: return one ? "used a tool" : "used \(n) tools"
        }
    }
}

extension ToolCall {
    /// A read or an edit that failed or was declined, so the file wasn't read or changed.
    nonisolated var didNothing: Bool { isError && (category == .read || category == .edit) }

    /// What a right-click on the step copies: its command, path, pattern or link, and its output.
    var copyItems: [MenuAction] {
        var items: [MenuAction] = []
        let detail = detail
        if !detail.isEmpty, !detailIsProse {
            switch category {
            case .command:
                items.append(MenuAction("Copy Command", symbol: "terminal") { Pasteboard.string = detail })
            case .read, .edit:
                items.append(MenuAction("Copy Path", symbol: "doc") { Pasteboard.string = detail })
                let name = (detail as NSString).lastPathComponent
                items.append(MenuAction("Copy Name", symbol: "textformat") { Pasteboard.string = name })
            case .search:
                items.append(MenuAction("Copy Pattern", symbol: "magnifyingglass") { Pasteboard.string = detail })
            case .web:
                items.append(MenuAction("Copy Link", symbol: "link") { Pasteboard.string = detail })
            default:
                break
            }
        }
        if category == .thinking, !detail.isEmpty {
            items.append(MenuAction("Copy Thought", symbol: "doc.on.doc") { Pasteboard.string = detail })
        }
        if edits.isEmpty, let result, !result.isEmpty {
            items.append(MenuAction("Copy Output", symbol: "doc.on.doc") { Pasteboard.string = result })
        }
        return items
    }
}

private struct StepDetail: View {
    let call: ToolCall
    var headless = false
    @State private var expanded = false
    @Environment(\.openURL) private var openURL
    private var open: Bool { headless || expanded }

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.s)) {
            if call.category == .thinking, !headless, !folds {
                // In an opened run a short thought reads in full, with no header of its own to open.
                HStack(alignment: .firstTextBaseline, spacing: ChatStyle.space(Space.s)) {
                    Image(systemName: call.symbol)
                        .font(ChatStyle.font(.subheadline))
                        .foregroundStyle(.secondary)
                        .frame(width: ChatStyle.size(Size.stepIcon))
                    StepProse(text: call.detail.isEmpty ? "Thought" : call.detail, quiet: true)
                }
            } else if !headless { header }
            if call.category == .thinking, !headless, !folds {
                EmptyView()
            } else if open {
                output
            } else if let line = preview {
                Text(line)
                    .font(folds ? ChatStyle.font(13) : Theme.mono(ChatStyle.codeSize(11.5)))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.leading, ChatStyle.size(Size.stepIcon) + ChatStyle.space(Space.s))
                    .padding(.top, -ChatStyle.space(Space.xs))
            }
        }
        .menu { call.copyItems }
    }

    /// A thought too long to read in full among the steps: it opens like one.
    private var folds: Bool { StepsRow.isLong(call) }

    /// A command's last line of output, so a closed step still says how it ended, or how a
    /// long thought starts.
    private var preview: String? {
        if folds { return StepsRow.thoughtSentence([call]) }
        guard call.category == .command, call.edits.isEmpty, let result = call.result else { return nil }
        return result.split(separator: "\n").last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { String($0.trimmingCharacters(in: .whitespaces).prefix(200)) }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: ChatStyle.space(Space.s)) {
            Button {
                withAnimation(Motion.quick) { expanded.toggle() }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: ChatStyle.space(Space.s)) {
                    Image(systemName: call.symbol).frame(width: ChatStyle.size(Size.stepIcon))
                    Text(call.category == .thinking ? StepsRow.longThought([call]).map { "Thought for \($0)" } ?? "Thought" : StepsRow.done(call))
                        .lineLimit(open ? nil : 1)
                    if !call.edits.isEmpty {
                        let n = DiffView.counts(call.edits)
                        HStack(spacing: ChatStyle.space(Space.xs)) {
                            if n.added > 0 { Text("+\(n.added)").foregroundStyle(Theme.Diff.added) }
                            if n.removed > 0 { Text("−\(n.removed)").foregroundStyle(Theme.Diff.removed) }
                        }
                        .font(ChatStyle.font(.caption).monospacedDigit())
                    }
                }
                .font(ChatStyle.font(.subheadline))
                .foregroundStyle(call.isError ? Theme.attention : .secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let file = call.file, let url = call.edits.isEmpty || call.didNothing ? FileLinks.url(file) : FileLinks.url(file, step: call.id) {
                Button { openURL(url) } label: {
                    Image(systemName: "arrow.up.forward.square")
                        .font(ChatStyle.font(.subheadline))
                        .foregroundStyle(.tertiary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open \((file as NSString).lastPathComponent) in Files")
                .accessibilityLabel("Open \((file as NSString).lastPathComponent) in Files")
            }
            Spacer(minLength: 0)
        }
    }

    private var output: some View {
                VStack(alignment: .leading, spacing: ChatStyle.space(Space.s)) {
                    if !call.detail.isEmpty {
                        if call.detailIsProse {
                            StepProse(text: call.detail)
                        } else {
                            Text(call.detail).mono(ChatStyle.codeSize(12)).textSelection(.enabled).selectableTextTint()
                        }
                    }
                    if !call.edits.isEmpty {
                        DiffView(changes: call.edits, fileName: (call.detail as NSString).lastPathComponent)
                    } else if let result = call.result, !result.isEmpty {
                        Divider()
                        if call.resultIsProse {
                            StepProse(text: result)
                        } else {
                            Text(result).mono(ChatStyle.codeSize(11.5)).foregroundStyle(.secondary).lineLimit(16).textSelection(.enabled).selectableTextTint()
                        }
                    }
                }
                .padding(ChatStyle.space(Space.m))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.surface, in: RoundedRectangle.rounded(Radius.m))
                .transition(.opacity)
    }
}

/// A step's writing, such as a prompt or an agent's report, as Markdown a size under replies.
private struct StepProse: View {
    let text: String
    /// Among the steps, where only the answer under them should read as the reply.
    var quiet = false

    var body: some View {
        Markdown(MarkdownDepth.bounded(text))
            .markdownTheme(.chat)
            .markdownTextStyle { FontSize(ChatStyle.size(quiet ? 14 : 15)) }
            .opacity(quiet ? 0.65 : 1)
            .textSelection(.enabled).selectableTextTint()
    }
}
