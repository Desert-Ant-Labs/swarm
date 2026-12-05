import SwiftUI

/// A row of the sidebar: a session, or the header of a group with its sessions under it.
enum SidebarItem: Identifiable {
    case session(TmuxSession, group: String?)
    case group(String, members: [TmuxSession])

    var id: String {
        switch self {
        case .session(let s, _): s.id
        case .group(let name, _): "group:" + name
        }
    }

    var session: TmuxSession? { if case .session(let s, _) = self { s } else { nil } }
}

extension SessionStore {
    /// The sidebar's rows: each group's header where its first session is in the order, its
    /// sessions gathered under it (none while it's folded), and the rest in their places.
    func sidebarItems(_ sessions: [TmuxSession]) -> [SidebarItem] {
        var items: [SidebarItem] = []
        var placed: Set<String> = []
        for s in sessions {
            guard let group = groups[s.id] else { items.append(.session(s, group: nil)); continue }
            guard placed.insert(group).inserted else { continue }
            let members = sessions.filter { groups[$0.id] == group }
            items.append(.group(group, members: members))
            if !collapsedGroups.contains(group) {
                items += members.map { .session($0, group: group) }
            }
        }
        return items
    }

    /// The sessions in sidebar order, members of folded groups included, for ⌘1-9 and stepping.
    func sidebarOrder(_ sessions: [TmuxSession]) -> [TmuxSession] {
        var out: [TmuxSession] = []
        var placed: Set<String> = []
        for s in sessions {
            guard let group = groups[s.id] else { out.append(s); continue }
            guard placed.insert(group).inserted else { continue }
            out += sessions.filter { groups[$0.id] == group }
        }
        return out
    }

    /// Moves a dragged row to `destination` in `items`: before the next session, and into the
    /// group at that position, or out of any group when the position is outside one.
    func drop(_ items: [SidebarItem], from source: Int, to destination: Int) {
        guard items.indices.contains(source) else { return }
        if case .group(let name, let members) = items[source] {
            dropGroup(name, members: members, items, to: destination)
            return
        }
        guard let moving = items[source].session else { return }
        let others = items.enumerated().filter { $0.offset != source }.map(\.element)
        let at = destination > source ? destination - 1 : destination
        let before = at > 0 ? others[at - 1] : nil
        var group: String?
        switch before {
        case .group(let name, _)? where !collapsedGroups.contains(name): group = name
        case .session(_, let g)?: group = g
        default: group = nil
        }
        var target: String?
        for item in others.dropFirst(at) {
            switch item {
            case .session(let s, _): target = s.id
            case .group(_, let members): target = members.first?.id
            }
            if target != nil { break }
        }
        move(moving.id, before: target)
        setGroup(group, for: moving.id)
    }

    /// A session dropped on a group's header: it joins the group as its last session, so the
    /// group stays where it is.
    func addToGroup(_ id: String, group: String) {
        guard sessions.contains(where: { $0.id == id }), groups[id] != group else { return }
        let members = sessions.filter { groups[$0.id] == group && $0.id != id }
        if let last = members.last, let at = sessions.firstIndex(where: { $0.id == last.id }) {
            let after = sessions[(at + 1)...].first { $0.id != id }
            move(id, before: after?.id)
        }
        setGroup(group, for: id)
    }

    /// A group's header dragged to `destination`: its sessions move there together, in their
    /// order, before the next session outside the group.
    private func dropGroup(_ name: String, members: [TmuxSession], _ items: [SidebarItem], to destination: Int) {
        let ids = Set(members.map(\.id))
        var target: String?
        for item in items.dropFirst(destination) {
            switch item {
            case .session(let s, _) where !ids.contains(s.id): target = s.id
            case .group(let other, let m) where other != name: target = m.first?.id
            default: break
            }
            if target != nil { break }
        }
        for m in members { move(m.id, before: target) }
    }
}

/// A group's header: folds its sessions away and back, with how many there are and,
/// while folded, the most pressing state among them.
struct SessionGroupHeader: View {
    let name: String
    let members: [TmuxSession]
    let collapsed: Bool
    var toggle: () -> Void

    var body: some View {
        HStack(spacing: Space.s) {
                Text(name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text("\(members.count)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer(minLength: Space.s)
                if collapsed, let state = pressing {
                    StatusIndicator(state: state)
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(collapsed ? 0 : 90))
            }
        .padding(.vertical, collapsed ? Space.m + Space.xxs : Space.s)
        .padding(.horizontal, Space.l)
        .contentShape(Rectangle())
        // A tap, not a button, so the list can still drag the header by its title.
        .onTapGesture(perform: toggle)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: collapsed ? "Open" : "Fold", toggle)
        .accessibilityLabel("\(name), \(members.count) sessions, \(collapsed ? "folded" : "open")")
    }

    private var pressing: AgentState? {
        if members.contains(where: { $0.state == .needsYou }) { return .needsYou }
        if members.contains(where: { $0.state == .working }) { return .working }
        return nil
    }
}

/// A group's card, drawn a slice per row: the header takes the rounded top, its sessions the
/// sides, the last session the rounded bottom; folded, the header is the whole card. Each slice
/// is the full card's outline cut to its row, so the rows join into one card.
struct GroupCardSlice: View {
    enum Piece { case top, middle, bottom, whole }
    let piece: Piece
    /// In from the row's sides, for a row background; a row's content is already inset.
    var insetSides = true

    var body: some View {
        GeometryReader { g in
            let reach: CGFloat = 60
            let (y, height): (CGFloat, CGFloat) = switch piece {
            case .whole: (0, g.size.height)
            case .top: (0, g.size.height + reach)
            case .bottom: (-reach, g.size.height + reach)
            case .middle: (-reach, g.size.height + reach * 2)
            }
            let shape = RoundedRectangle.rounded(Radius.m + 2)
            ZStack {
                shape.fill(Theme.sidebarGroup)
                shape.strokeBorder(Theme.sidebarGroupEdge, lineWidth: 0.75)
            }
            .frame(height: height)
            .offset(y: y)
        }
        .clipped()
        .padding(.horizontal, insetSides ? Space.xs : 0)
        .padding(.top, piece == .top || piece == .whole ? Space.xs : 0)
        .padding(.bottom, piece == .bottom || piece == .whole ? Space.xs : 0)
    }
}
