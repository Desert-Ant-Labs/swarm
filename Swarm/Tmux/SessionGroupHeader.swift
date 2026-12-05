import SwiftUI

/// A group's header as a row of the list: the top of the group's card, and a target to drop a
/// session on to add it to the group.
struct SessionGroupRow: View {
    @Environment(AppModel.self) private var model
    let name: String
    let members: [TmuxSession]
    let collapsed: Bool
    /// The list's row height, so the card behind the header meets the next row.
    let minHeight: CGFloat
    /// A dragged session is over the header.
    @State private var targeted = false

    var body: some View {
        SessionGroupHeader(name: name, members: members, collapsed: collapsed) {
            withAnimation(Motion.gentle) { model.sessions.toggleGroup(name) }
        }
        .padding(.top, Space.xs)
        .padding(.bottom, collapsed ? Space.xs : 0)
        .frame(minHeight: minHeight)
        // Behind the header, not as the row's background: the list redrew that only
        // after the sessions had folded away, square at the bottom until then.
        .background { GroupCardSlice(piece: collapsed ? .whole : .top, insetSides: false) }
        .overlay {
            if targeted {
                RoundedRectangle.rounded(Radius.m + 2)
                    .strokeBorder(Theme.accent, lineWidth: 2)
                    .padding(.vertical, Space.xs)
            }
        }
        .onDrop(of: [SessionDrag.type], isTargeted: $targeted) { providers in
            guard let provider = providers.first else { return false }
            SessionDrag.load(provider) { id in
                withAnimation(Motion.gentle) { model.sessions.addToGroup(id, group: name) }
            }
            return true
        }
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
