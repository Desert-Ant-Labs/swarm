import SwiftUI

/// The workspace's panes, side by side and stacked, with dividers to resize them. Every pane is
/// placed in one flat layer keyed by its id, so splitting or closing one never rebuilds the others.
struct PaneArea: View {
    @Environment(AppModel.self) private var model
    /// A divider being dragged: its split and where it is, saved to the layout when the drag ends.
    @State private var dragging: (split: UUID, fraction: Double)?
    @State private var frames = PaneLayout.Frames()
    /// Where a session dragged over the panes would land.
    @State private var dropTarget: PaneDropTarget?

    /// The panes' own space, which divider drags measure in: the divider moves under the pointer.
    static let space = "panes"

    var body: some View {
        let layout = model.layout
        GeometryReader { geo in
            let frames = layout.frames(in: CGRect(origin: .zero, size: geo.size), dragging: dragging)
            ZStack(alignment: .topLeading) {
                ForEach(layout.panes) { pane in
                    let rect = frames.panes[pane.id] ?? .zero
                    PaneView(pane: pane, focused: pane.id == layout.focused, isSplit: layout.isSplit)
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                }
                ForEach(frames.dividers) { divider in
                    PaneDivider(divider: divider,
                                onDrag: { dragging = (divider.id, $0) },
                                onEnd: { fraction in
                                    model.layout.setFraction(fraction, of: divider.id)
                                    dragging = nil
                                })
                }
                if let dropTarget {
                    DropHighlight(target: dropTarget)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .coordinateSpace(.named(Self.space))
            .animation(Motion.quick, value: dropTarget)
            .onDrop(of: [SessionDrag.type], delegate: PaneDrop(frames: frames, splits: model.panesFit, target: $dropTarget) { id, target in
                withAnimation(Motion.gentle) { model.drop(id, on: target.pane, at: target.edge) }
            })
            .onChange(of: frames, initial: true) { self.frames = $1 }
        }
        // Out of hit testing: it only reads presses from the window, and as a hit target it took
        // right-clicks meant for the conversation.
        .background { PanePresses { point in focus(at: point) }.allowsHitTesting(false) }
        .workspaceTitle(titleID)
        .animation(Motion.gentle, value: layout.panes.map(\.id))
    }

    /// The Mac titles the window after the focused session. On iPad the title would sit over the
    /// panes in the middle of the bar, and each pane's header already names its session.
    private var titleID: String? {
        #if os(iOS)
        model.layout.isSplit ? nil : model.selectedID
        #else
        model.selectedID
        #endif
    }

    /// A click or touch anywhere in a pane focuses it, before the pane itself handles it.
    private func focus(at point: CGPoint) {
        guard model.layout.isSplit,
              let hit = frames.panes.first(where: { $0.value.contains(point) })?.key,
              hit != model.layout.focused else { return }
        model.layout.focus(hit)
    }
}

// MARK: - Layout

extension PaneLayout {
    struct Frames: Equatable {
        var panes: [UUID: CGRect] = [:]
        var dividers: [Divider] = []
    }

    /// A split's divider: the line between its panes, and the room the split has, for dragging.
    struct Divider: Identifiable, Equatable {
        let id: UUID
        let orientation: Orientation
        let line: CGRect
        let bounds: CGRect
        let range: ClosedRange<Double>
    }

    /// The smallest a pane gets while there's room for it.
    static let minPaneWidth: CGFloat = 260
    static let minPaneHeight: CGFloat = 160

    func frames(in rect: CGRect, dragging: (split: UUID, fraction: Double)? = nil) -> Frames {
        var out = Frames()
        place(root, in: rect, dragging: dragging, into: &out)
        return out
    }

    private func place(_ node: Node, in rect: CGRect, dragging: (split: UUID, fraction: Double)?, into out: inout Frames) {
        switch node {
        case .pane(let pane):
            out.panes[pane.id] = rect
        case .split(let split):
            let across = split.orientation == .sideBySide
            let room = (across ? rect.width : rect.height) - Self.dividerWidth
            let firstLeast = Self.minimum(split.first, split.orientation)
            let secondLeast = Self.minimum(split.second, split.orientation)
            // Without room for both, each side gets its share of what they need.
            let range: ClosedRange<Double> = room >= firstLeast + secondLeast
                ? Double(firstLeast / room)...Double(1 - secondLeast / room)
                : { let f = Double(firstLeast / (firstLeast + secondLeast)); return f...f }()
            let wanted = dragging?.split == split.id ? dragging!.fraction : split.fraction
            let first = (room * min(max(wanted, range.lowerBound), range.upperBound)).rounded()
            let a, line, b: CGRect
            if across {
                a = CGRect(x: rect.minX, y: rect.minY, width: first, height: rect.height)
                line = CGRect(x: a.maxX, y: rect.minY, width: Self.dividerWidth, height: rect.height)
                b = CGRect(x: line.maxX, y: rect.minY, width: rect.maxX - line.maxX, height: rect.height)
            } else {
                a = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: first)
                line = CGRect(x: rect.minX, y: a.maxY, width: rect.width, height: Self.dividerWidth)
                b = CGRect(x: rect.minX, y: line.maxY, width: rect.width, height: rect.maxY - line.maxY)
            }
            out.dividers.append(Divider(id: split.id, orientation: split.orientation, line: line, bounds: rect, range: range))
            place(split.first, in: a, dragging: dragging, into: &out)
            place(split.second, in: b, dragging: dragging, into: &out)
        }
    }

    static let dividerWidth: CGFloat = 1

    /// The least room a node needs along `orientation`'s axis: its panes in a row add up, side
    /// by side across it the widest counts.
    static func minimum(_ node: Node, _ orientation: Orientation) -> CGFloat {
        switch node {
        case .pane:
            return orientation == .sideBySide ? minPaneWidth : minPaneHeight
        case .split(let s):
            let a = minimum(s.first, orientation), b = minimum(s.second, orientation)
            return s.orientation == orientation ? a + dividerWidth + b : max(a, b)
        }
    }
}

// MARK: - Divider

/// The line between two panes. Drag it to resize them; double-click or double-tap it to even them out.
private struct PaneDivider: View {
    let divider: PaneLayout.Divider
    let onDrag: (Double) -> Void
    let onEnd: (Double) -> Void

    /// How far either side of the line a drag can start: little on the Mac, where the pane's
    /// scroll bar sits beside it, more for a finger.
    #if os(macOS)
    private static let grab: CGFloat = 3
    #else
    private static let grab: CGFloat = 6
    #endif

    private var across: Bool { divider.orientation == .sideBySide }

    var body: some View {
        let line = divider.line
        let handle = across ? line.insetBy(dx: -Self.grab, dy: 0) : line.insetBy(dx: 0, dy: -Self.grab)
        ZStack {
            Rectangle().fill(Theme.track)
                .frame(width: line.width, height: line.height)
        }
        .frame(width: handle.width, height: handle.height)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .named(PaneArea.space))
                .onChanged { onDrag(fraction(at: $0.location)) }
                .onEnded { onEnd(fraction(at: $0.location)) }
        )
        .onTapGesture(count: 2) { onEnd(0.5) }
        #if os(macOS)
        .pointerStyle(across ? .columnResize : .rowResize)
        #endif
        .position(x: handle.midX, y: handle.midY)
        .accessibilityElement()
        .accessibilityLabel("Pane divider")
        .accessibilityHint("Drag to resize the panes")
    }

    /// The first pane's share for a point in the panes' space.
    private func fraction(at point: CGPoint) -> Double {
        let bounds = divider.bounds
        let position = across ? point.x : point.y
        let start = across ? bounds.minX : bounds.minY
        let room = (across ? bounds.width : bounds.height) - PaneLayout.dividerWidth
        guard room > 0 else { return 0.5 }
        return min(max(Double((position - start) / room), divider.range.lowerBound), divider.range.upperBound)
    }
}

// MARK: - Pane

/// One pane: its session, or a prompt to pick one, under a header naming it when the window is split.
private struct PaneView: View {
    @Environment(AppModel.self) private var model
    let pane: PaneLayout.Pane
    let focused: Bool
    let isSplit: Bool

    var body: some View {
        Group {
            if let id = pane.session {
                WorkspaceView(id: id).id(id)
                    .transition(.opacity)
            } else {
                EmptyPane(pane: pane.id)
                    .transition(.opacity)
            }
        }
        .animation(Motion.quick, value: pane.session)
        .environment(\.paneIsFocused, focused || !isSplit)
        .environment(\.inSplit, isSplit)
        .safeAreaInset(edge: .top, spacing: 0) {
            if isSplit { PaneHeader(pane: pane, focused: focused) }
        }
    }
}

/// The name of the session a pane shows, which pane is focused, and a button to close the pane.
private struct PaneHeader: View {
    @Environment(AppModel.self) private var model
    let pane: PaneLayout.Pane
    let focused: Bool

    var body: some View {
        HStack(spacing: Space.s) {
            Text(title)
                .font(.callout.weight(.semibold))
                .foregroundStyle(focused ? .primary : .secondary)
                .lineLimit(1)
            if let subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: Space.s)
            Button("Close Pane", systemImage: "xmark") {
                withAnimation(Motion.gentle) { model.closePane(pane.id) }
            }
            .labelStyle(.iconOnly)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .buttonStyle(.plain)
            .frame(width: Size.paneHeader, height: Size.paneHeader)
            .contentShape(Rectangle())
            .padding(.trailing, -Space.s)
            .help("Close Pane")
        }
        .padding(.horizontal, Space.m)
        .frame(height: Size.paneHeader)
        .background(background)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(focused ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.hairline))
                .frame(height: focused ? 2 : 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(focused ? .isSelected : [])
    }

    private var terminal: TerminalSession? { pane.session.flatMap { model.terminals.existing($0) } }

    private var title: String {
        guard let id = pane.session else { return "New Pane" }
        return terminal?.sessionName ?? model.sessions.identity(of: id)?.name ?? model.shell(id: id)?.name ?? "Session"
    }

    /// From the session's identity, not the session, so a scan that changes only its screen leaves the header be.
    private var subtitle: String? {
        guard let id = pane.session, let terminal else { return nil }
        return [terminal.host.name, terminal.isShell ? "outside tmux" : model.sessions.identity(of: id)?.branch]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private var background: Color {
        guard let id = pane.session, model.terminals.existing(id) != nil else { return Theme.canvas }
        return model.mode(for: id) == .terminal ? Theme.terminal : Theme.canvas
    }
}

/// A pane with no session yet: the sessions used most recently that no pane shows, as rows to
/// open here, and New Session.
private struct EmptyPane: View {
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

// MARK: - Dropping a session

/// Where a dragged session lands: beside the pane at an edge, or in its place.
struct PaneDropTarget: Equatable {
    let pane: UUID
    /// The side a new pane opens on; nil replaces the pane's session.
    let edge: Edge?
    /// The room it would take, for the highlight.
    let rect: CGRect

    /// How near an edge, as a share of the pane, a drop splits instead of replacing.
    static let edgeZone: CGFloat = 0.25

    /// A lone pane always splits, since showing the session in its place is what a click in the
    /// list does: near the top or bottom it stacks, elsewhere it opens on the nearer side.
    static func at(_ point: CGPoint, in frames: PaneLayout.Frames, splits: Bool) -> PaneDropTarget? {
        guard let (id, r) = frames.panes.first(where: { $0.value.contains(point) }).map({ ($0.key, $0.value) }) else { return nil }
        let dx = (point.x - r.minX) / r.width, dy = (point.y - r.minY) / r.height
        let edges: [(Edge, CGFloat)] = [(.leading, dx), (.trailing, 1 - dx), (.top, dy), (.bottom, 1 - dy)]
        let alone = frames.panes.count == 1
        let nearest: (Edge, CGFloat)? = alone && min(dy, 1 - dy) >= edgeZone
            ? (dx < 0.5 ? .leading : .trailing, 0)
            : edges.min(by: { $0.1 < $1.1 })
        if splits, let (edge, distance) = nearest, alone || distance < edgeZone {
            let across = edge == .leading || edge == .trailing
            let fits = across ? r.width / 2 >= PaneLayout.minPaneWidth : r.height / 2 >= PaneLayout.minPaneHeight
            if fits {
                let half: CGRect = switch edge {
                case .leading: CGRect(x: r.minX, y: r.minY, width: r.width / 2, height: r.height)
                case .trailing: CGRect(x: r.midX, y: r.minY, width: r.width / 2, height: r.height)
                case .top: CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height / 2)
                case .bottom: CGRect(x: r.minX, y: r.midY, width: r.width, height: r.height / 2)
                }
                return PaneDropTarget(pane: id, edge: edge, rect: half)
            }
        }
        return PaneDropTarget(pane: id, edge: nil, rect: r)
    }
}

private struct PaneDrop: DropDelegate {
    let frames: PaneLayout.Frames
    /// The window has room for panes, so edges split.
    let splits: Bool
    @Binding var target: PaneDropTarget?
    let perform: @MainActor @Sendable (String, PaneDropTarget) -> Void

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [SessionDrag.type]) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let next = PaneDropTarget.at(info.location, in: frames, splits: splits)
        if next != target { target = next }
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) { target = nil }

    func performDrop(info: DropInfo) -> Bool {
        let landing = PaneDropTarget.at(info.location, in: frames, splits: splits)
        target = nil
        guard let landing, let provider = info.itemProviders(for: [SessionDrag.type]).first else { return false }
        SessionDrag.load(provider) { id in perform(id, landing) }
        return true
    }
}

/// Shows where a dragged session will go: the half it splits off, or the whole pane it replaces.
private struct DropHighlight: View {
    let target: PaneDropTarget

    var body: some View {
        let rect = target.rect.insetBy(dx: Space.s, dy: Space.s)
        RoundedRectangle.rounded(Radius.m)
            .fill(Theme.accent.opacity(0.10))
            .overlay { RoundedRectangle.rounded(Radius.m).strokeBorder(Theme.accent.opacity(0.6), lineWidth: 2) }
            .overlay {
                Label(target.edge == nil ? "Open Here" : "Split", systemImage: symbol)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, Space.m)
                    .padding(.vertical, Space.s)
                    .glassEffect(.regular, in: .capsule)
            }
            .frame(width: max(rect.width, 0), height: max(rect.height, 0))
            .position(x: rect.midX, y: rect.midY)
            .allowsHitTesting(false)
            .transition(.opacity)
    }

    private var symbol: String {
        switch target.edge {
        case .leading?, .trailing?: "rectangle.split.2x1"
        case .top?, .bottom?: "rectangle.split.1x2"
        case nil: "arrow.down.to.line"
        }
    }
}

// MARK: - Opening in a split

/// Opens a session in a new pane beside or below the focused one, from its row's menu. Shown when
/// the window has room for panes and no pane shows the session yet.
struct OpenInSplitButtons: View {
    @Environment(AppModel.self) private var model
    let id: String

    var body: some View {
        if model.panesFit, model.layout.pane(showing: id) == nil {
            Button("Open on the Right", systemImage: "rectangle.split.2x1") { open(.sideBySide) }
                .disabled(!model.canSplit)
            Button("Open Below", systemImage: "rectangle.split.1x2") { open(.stacked) }
                .disabled(!model.canSplit)
            Divider()
        }
    }

    private func open(_ orientation: PaneLayout.Orientation) {
        withAnimation(Motion.gentle) { model.split(orientation, showing: id) }
    }
}

// MARK: - Title and environment

extension View {
    /// The window's title and subtitle: the focused session's name, its host and branch.
    func workspaceTitle(_ id: String?) -> some View { modifier(WorkspaceTitle(id: id)) }
}

private struct WorkspaceTitle: ViewModifier {
    @Environment(AppModel.self) private var model
    let id: String?

    func body(content: Content) -> some View {
        let terminal = id.flatMap { model.terminals.existing($0) }
        content
            .navigationTitle(terminal?.sessionName ?? "")
            .navigationSubtitle([terminal?.host.name, terminal?.isShell == true ? "outside tmux" : id.flatMap { model.session(id: $0)?.branch }]
                .compactMap { $0 }.joined(separator: " · "))
    }
}

extension EnvironmentValues {
    /// This pane leads the window: the toolbar and app-wide commands like Find act on it.
    @Entry var paneIsFocused = true
    /// The window shows more than one pane.
    @Entry var inSplit = false
}
