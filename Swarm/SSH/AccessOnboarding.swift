import SwiftUI

/// Shown before any machine has this device's key: what to do in one sentence, and the two
/// ways to do it. Allowing the device from another device with access is the easy way;
/// adding the key by hand covers the case where no other device is set up yet.
struct AccessOnboarding: View {
    @Environment(AppModel.self) private var model
    @State private var checking = false
    @State private var copied = false
    @State private var byHand = false

    var body: some View {
        EmptyState(title: "Allow this \(DeviceKind.current.name)",
                   message: Self.message,
                   icon: { SymbolTile(symbol: DeviceKind.current.symbol) }) {
            VStack(spacing: Space.m) {
                EmptyStateButton(title: checking ? "Checking…" : "Check Again", symbol: "arrow.clockwise") { checkAgain() }
                    .disabled(checking)
                Button(byHand ? "Hide" : "Add by hand") { withAnimation(Motion.gentle) { byHand.toggle() } }
                    .buttonStyle(.plain)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if byHand { manual.transition(.opacity.combined(with: .move(edge: .top))) }
            }
        }
    }

    private static var message: String {
        DeviceKind.current == .mac
            ? "Run scripts/keys.sh add on this Mac, or allow it from a device with access."
            : "Open Swarm on your Mac and click Allow."
    }

    /// Copy the key, then add it on each machine.
    private var manual: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("Copy the key, then run on your Mac:")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text("scripts/keys.sh add \"<key>\"")
                .mono(12)
                .textSelection(.enabled)
                .padding(.horizontal, Space.s)
                .padding(.vertical, Space.xs)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
            if let line = model.access.publicLine {
                Button {
                    Pasteboard.string = line
                    withAnimation(Motion.quick) { copied = true }
                } label: {
                    Label(copied ? "Copied" : "Copy Key", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
        }
        .frame(maxWidth: 300)
    }

    private func checkAgain() {
        checking = true
        Task {
            await ConnectionPool.shared.dropAll()
            await model.sessions.refresh()
            await model.access.refresh()
            checking = false
        }
    }
}

/// One line in the list when only some machines lack this device's key.
struct AccessNotice: View {
    let hosts: [String]
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Image(systemName: "key")
                .foregroundStyle(Theme.attention)
            Text("Not allowed on \(hosts.joined(separator: ", ")) yet.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let line = model.access.publicLine {
                Menu {
                    Button("Copy Key", systemImage: "doc.on.doc") { Pasteboard.string = line }
                    Button("Check Again", systemImage: "arrow.clockwise") {
                        Task { await ConnectionPool.shared.dropAll(); await model.sessions.refresh() }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").foregroundStyle(.secondary)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
            }
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.s)
    }
}

/// This device's kind, as a name and an SF Symbol.
enum DeviceKind {
    case iPhone, iPad, mac

    static var current: DeviceKind {
        #if os(macOS)
        .mac
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? .iPad : .iPhone
        #endif
    }

    var name: String {
        switch self { case .iPhone: "iPhone"; case .iPad: "iPad"; case .mac: "Mac" }
    }

    var symbol: String {
        switch self { case .iPhone: "iphone"; case .iPad: "ipad"; case .mac: "laptopcomputer" }
    }
}
