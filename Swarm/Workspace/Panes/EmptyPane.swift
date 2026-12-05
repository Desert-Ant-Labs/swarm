import SwiftUI

/// A pane with no session yet: the sessions used most recently that no pane shows, as rows to
/// open here, and New Session.
struct EmptyPane: View {
    @Environment(AppModel.self) private var model
    @Environment(\.inSplit) private var inSplit
    let pane: UUID

    /// The groups of the sessions on screen: their other sessions come first, as the likeliest to open beside them.
    private var groups: [String] {
        var seen: [String] = []
        for id in model.layout.sessions {
            if let g = model.sessions.groups[id], !seen.contains(g) { seen.append(g) }
        }
        return seen
    }

    /// Sessions no pane shows, most recently active first. From the sidebar's snapshot, which
    /// changes only when a row would, not the sessions, which change on most scans.
    private var candidates: [Sidebar.Row] {
        let shown = Set(model.layout.sessions)
        let sidebar = model.sessions.sidebar
        return sidebar.order.filter { !shown.contains($0) }.compactMap { sidebar.rows[$0] }
            .sorted { $0.lastActive > $1.lastActive }
    }

    /// The sessions of each group on screen, up to six each, then the most recent others, to
    /// five in all.
    private var sections: [(title: String?, sessions: [Sidebar.Row])] {
        let all = candidates
        var out: [(String?, [Sidebar.Row])] = []
        var used = Set<String>()
        for group in groups {
            let members = Array(all.filter { $0.group == group }.prefix(6))
            if !members.isEmpty {
                out.append((group, members))
                used.formUnion(members.map(\.session.id))
            }
        }
        let rest = all.filter { !used.contains($0.session.id) }.prefix(max(5 - used.count, 0))
        if !rest.isEmpty { out.append((out.isEmpty ? nil : "Recent", Array(rest))) }
        return out
    }

    var body: some View {
        VStack(spacing: Space.l) {
            VStack(spacing: Space.xs) {
                Text(inSplit ? "Open a Session Here" : "Pick a Session")
                    .font(.title3.weight(.semibold))
                Text(model.panesFit ? "Pick one, or drag one here from the list." : "Pick one in the list.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                VStack(alignment: .leading, spacing: Space.xs) {
                    if let title = section.title {
                        Text(title)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.leading, Space.m)
                    }
                    card(section.sessions)
                }
            }
            Button("New Session", systemImage: "plus") {
                model.layout.focus(pane)
                model.showNewSession = true
            }
            .buttonStyle(.plain)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: 380)
        .padding(Space.xl)
        .fillsCanvas()
        #if os(iOS)
        .containerBackground(Theme.canvas, for: .navigation)
        #endif
        .floatingChrome()
    }

    private func card(_ rows: [Sidebar.Row]) -> some View {
        VStack(spacing: 0) {
            ForEach(rows, id: \.session.id) { row in
                Button { open(row.session.id) } label: { PickerRow(session: row.session, lastActive: row.lastActive) }
                    .buttonStyle(RowPressStyle())
                if row.session.id != rows.last?.session.id {
                    Divider().padding(.leading, Space.m + Size.rowIcon + Space.m)
                }
            }
        }
        .padding(.vertical, Space.xs)
        .background(Theme.surface, in: .card)
        .overlay { RoundedRectangle.card.strokeBorder(Theme.hairline, lineWidth: 0.5) }
    }

    private func open(_ id: String) {
        withAnimation(Motion.gentle) { model.layout.show(id, in: pane) }
    }
}

/// One session in an empty pane's list: its agent, name, host and how recent it is.
private struct PickerRow: View {
    let session: TmuxSession
    let lastActive: Date

    var body: some View {
        HStack(spacing: Space.m) {
            Group {
                if let agent = session.agent {
                    agent.mark.view(size: 13)
                } else {
                    Image(systemName: "terminal").font(.system(size: 13))
                }
            }
            .foregroundStyle(.secondary)
            .frame(width: Size.rowIcon, height: Size.rowIcon)
            .background(Theme.fill, in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(session.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text([session.hostLabel, session.agent?.command ?? session.command].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: Space.s)
            if session.state == .working || session.state == .needsYou {
                StatusIndicator(state: session.state)
            } else {
                AgeText(date: lastActive)
            }
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.sm)
        .contentShape(Rectangle())
    }
}
