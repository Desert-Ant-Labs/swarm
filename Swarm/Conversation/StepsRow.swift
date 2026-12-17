import SwiftUI
import MarkdownUI

/// A run of tool calls in words ("Ran a command, read a file"), expanding into each step and its output.
struct StepsRow: View {
    let calls: [ToolCall]
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.sm)) {
            Button {
                withAnimation(Motion.quick) { open.toggle() }
            } label: {
                HStack(spacing: ChatStyle.space(Space.s)) {
                    Image(systemName: Self.headerSymbol(for: calls))
                        .font(ChatStyle.font(12.5, weight: .regular))
                        .frame(width: ChatStyle.size(Size.stepIcon))
                    Text(Self.describe(calls))
                        .lineLimit(1)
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

    /// One step reads as its own summary; several as counts by kind, in first-seen order.
    /// Thoughts fold in quietly alongside tool calls and show as "Thought" only when alone.
    nonisolated static func describe(_ calls: [ToolCall]) -> String {
        let actions = calls.filter { $0.category != .thinking }
        if actions.isEmpty {
            return calls.count <= 1 ? "Thought" : "Thought \(calls.count) times"
        }
        if actions.count == 1 { return actions[0].summary }
        var order: [ToolCall.Category] = []
        var counts: [ToolCall.Category: Int] = [:]
        var files: [ToolCall.Category: Set<String>] = [:]
        for call in actions {
            let c = call.category
            if counts[c] == nil { order.append(c) }
            counts[c, default: 0] += 1
            if c == .read || c == .edit, !call.detail.isEmpty { files[c, default: []].insert(call.detail) }
        }
        let parts = order.map { c -> String in
            let n = files[c].map { max($0.count, 1) } ?? counts[c] ?? 1
            return phrase(c, n)
        }
        guard let first = parts.first else { return "" }
        let joined = ([first.prefix(1).uppercased() + first.dropFirst()] + parts.dropFirst()).joined(separator: ", ")
        return joined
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
    private var open: Bool { headless || expanded }

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.s)) {
            if !headless { header }
            if open { output }
        }
        .menu { call.copyItems }
    }

    private var header: some View {
            Button {
                withAnimation(Motion.quick) { expanded.toggle() }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: ChatStyle.space(Space.s)) {
                    Image(systemName: call.symbol).frame(width: ChatStyle.size(Size.stepIcon))
                    Text(call.summary).lineLimit(open ? nil : 1)
                    if !call.edits.isEmpty {
                        let n = DiffView.counts(call.edits)
                        HStack(spacing: ChatStyle.space(Space.xs)) {
                            if n.added > 0 { Text("+\(n.added)").foregroundStyle(Theme.Diff.added) }
                            if n.removed > 0 { Text("−\(n.removed)").foregroundStyle(Theme.Diff.removed) }
                        }
                        .font(ChatStyle.font(.caption).monospacedDigit())
                    }
                    Spacer(minLength: 0)
                }
                .font(ChatStyle.font(.subheadline))
                .foregroundStyle(call.isError ? Theme.attention : .secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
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

    var body: some View {
        Markdown(MarkdownDepth.bounded(text))
            .markdownTheme(.chat)
            .markdownTextStyle { FontSize(ChatStyle.size(15)) }
            .textSelection(.enabled).selectableTextTint()
    }
}
