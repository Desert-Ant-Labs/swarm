import SwiftUI

/// The plan side of the line under the composer: a ring for the window closest to its cap,
/// and a warning when billed to an API key. Tap for each limit, its reset and context.
struct UsageLine: View {
    let usage: SessionUsage
    var account: AgentAccount? = nil
    @State private var showing = false

    var body: some View {
        HStack(spacing: Space.s) {
            if usage.onAPIKey {
                Label("API key", systemImage: "exclamationmark.triangle.fill")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(Theme.attention)
                    .help("This session bills your Anthropic API key, not your Claude plan. Restart Claude in it to use the plan.")
                    .accessibilityLabel("Billed to an API key, not your Claude plan")
            }
            Button { showing = true } label: {
                UsageRing(percent: usage.tightest?.percent ?? usage.contextPercent ?? 0)
                    .frame(width: 14, height: 14)
                    .padding(Space.xs)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Usage")
            .popover(isPresented: $showing) {
                UsageDetail(usage: usage, account: account)
                    .presentationCompactAdaptation(.popover)
            }
        }
        .font(.system(size: ChatStyle.size(13)))
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.horizontal, Space.s)
    }
}

/// A thin ring filled to the percentage, in the attention color from 80%.
struct UsageRing: View {
    let percent: Int
    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.12), lineWidth: 2)
            Circle()
                .trim(from: 0, to: CGFloat(min(max(percent, 0), 100)) / 100)
                .stroke(percent >= 80 ? Theme.attention : Color.secondary,
                        style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .animation(Motion.gentle, value: percent)
    }
}

private struct UsageDetail: View {
    let usage: SessionUsage
    let account: AgentAccount?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if usage.onAPIKey {
                Label {
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text("Billed to an API key").font(.subheadline.weight(.semibold))
                        Text("This session uses ANTHROPIC_API_KEY, not your Claude plan. Restart Claude in it (claude -c picks the conversation back up) to use the plan.")
                            .font(.footnote).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.attention)
                }
                Divider()
            }
            if let account {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(account.email)
                        .font(.subheadline.weight(.semibold))
                        .textSelection(.enabled).selectableTextTint()
                    let line = [account.plan, account.organization]
                        .compactMap { $0 }.joined(separator: " · ")
                    if !line.isEmpty {
                        Text(line).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Divider()
            }
            Text("Plan usage").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(usage.limits) { limit in
                row(limit.label,
                    detail: limit.resetsAt.map { "Resets \($0.formatted(.dateTime.weekday(.abbreviated).hour().minute()))" },
                    percent: limit.percent)
            }
            if let context = usage.contextPercent {
                Divider()
                row("Context", detail: nil, percent: context)
            }
        }
        .padding(Space.l)
        .frame(width: 300)
    }

    private func row(_ title: String, detail: String?, percent: Int) -> some View {
        VStack(alignment: .leading, spacing: Space.xs + Space.xxs) {
            HStack {
                Text(title)
                Spacer()
                if let detail { Text(detail).foregroundStyle(.secondary) }
                Text("\(percent)%").monospacedDigit()
            }
            .font(.subheadline)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule().fill(percent >= 80 ? Theme.attention : Theme.accent)
                        .frame(width: geo.size.width * CGFloat(min(percent, 100)) / 100)
                }
            }
            .frame(height: 4)
        }
    }
}
