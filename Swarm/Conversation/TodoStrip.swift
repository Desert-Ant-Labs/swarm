import SwiftUI

/// Claude's plan above the composer: one quiet line that opens into the checklist, gone once all done.
struct TodoStrip: View {
    let todos: [Todo]
    @State private var open = false

    private var done: Int { todos.filter { $0.status == .completed }.count }
    private var current: Todo? { todos.first { $0.status == .inProgress } }

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.s)) {
            Button {
                withAnimation(Motion.quick) { open.toggle() }
            } label: {
                HStack(spacing: ChatStyle.space(Space.s)) {
                    ProgressRing(fraction: todos.isEmpty ? 0 : Double(done) / Double(todos.count))
                        .frame(width: 14, height: 14)
                    Text("\(done) of \(todos.count)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    if let current {
                        Text(current.active ?? current.content)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up")
                        .font(ChatStyle.font(.caption2, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
                .font(.system(size: ChatStyle.bodySize - 3))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Plan, \(done) of \(todos.count) done")

            if open {
                VStack(alignment: .leading, spacing: ChatStyle.space(Space.xs) + ChatStyle.space(Space.xxs)) {
                    ForEach(todos) { todo in
                        HStack(alignment: .firstTextBaseline, spacing: ChatStyle.space(Space.s)) {
                            Image(systemName: todo.status == .completed ? "checkmark.circle.fill"
                                  : todo.status == .inProgress ? "circle.dotted.circle" : "circle")
                                .foregroundStyle(todo.status == .pending ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Theme.accent))
                            Text(todo.content)
                                .strikethrough(todo.status == .completed, color: .secondary)
                                .foregroundStyle(todo.status == .completed ? .secondary : .primary)
                                .fontWeight(todo.status == .inProgress ? .medium : .regular)
                        }
                        .font(.system(size: ChatStyle.bodySize - 2))
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .padding(.horizontal, ChatStyle.space(Space.m))
        .padding(.vertical, ChatStyle.space(Space.sm))
        .background {
            Color.clear.glassEffect(.regular, in: .rect(cornerRadius: ChatStyle.cardRadius - ChatStyle.space(Space.xs), style: .continuous))
        }
    }
}

/// A thin ring filled to how much is done.
private struct ProgressRing: View {
    let fraction: Double
    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.12), lineWidth: 2)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}
