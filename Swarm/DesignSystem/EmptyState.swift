import SwiftUI
import DesertAntUI

/// The view for every empty screen: a glyph tile, a short title, one line of explanation,
/// and at most two actions, placed a little above center.
struct EmptyState<Icon: View, Actions: View>: View {
    var title: String
    var message: String?
    @ViewBuilder var icon: () -> Icon
    @ViewBuilder var actions: () -> Actions

    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            icon()
                .padding(.bottom, Space.m)
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
            if let message {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(Space.xxs)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Space.s)
            }
            actions()
                .padding(.top, Space.xl)
        }
        .frame(maxWidth: 300)
        .padding(.horizontal, Space.xl)
        .opacity(shown ? 1 : 0)
        .offset(y: shown || reduceMotion ? 0 : 6)
        .onAppear { withAnimation(Motion.gentle.delay(0.05)) { shown = true } }
        .padding(.bottom, Space.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }
}

extension EmptyState where Icon == SymbolTile {
    init(_ title: String, symbol: String, message: String? = nil, tint: Color? = nil,
         @ViewBuilder actions: @escaping () -> Actions) {
        self.init(title: title, message: message, icon: { SymbolTile(symbol: symbol, tint: tint) }, actions: actions)
    }
}

extension EmptyState where Icon == SymbolTile, Actions == EmptyView {
    init(_ title: String, symbol: String, message: String? = nil, tint: Color? = nil) {
        self.init(title: title, message: message, icon: { SymbolTile(symbol: symbol, tint: tint) }, actions: { EmptyView() })
    }

    /// Nothing matched a search.
    static func search(_ query: String) -> Self {
        EmptyState("No results for \u{201C}\(query.trimmingCharacters(in: .whitespaces))\u{201D}", symbol: "magnifyingglass")
    }
}

/// The glyph of an empty state in a quiet raised tile.
struct SymbolTile: View {
    var symbol: String
    var tint: Color? = nil
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
            .frame(width: 48, height: 48)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .strokeBorder(Color.primary.opacity(scheme == .dark ? 0.08 : 0.05), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.06), radius: 10, y: 3)
            .accessibilityHidden(true)
    }
}

/// The Desert Ant mark in the same tile, for empty screens where the user starts something.
struct MarkTile: View {
    var body: some View {
        DA.Mark(.isolated)
            .frame(width: 32)
            .foregroundStyle(.primary)
            .frame(width: 48, height: 48)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.05), radius: 10, y: 3)
            .accessibilityHidden(true)
    }
}

/// The primary action of an empty state: one prominent capsule.
struct EmptyStateButton: View {
    var title: String
    var symbol: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, Space.xs)
        }
        .buttonStyle(.glassProminent)
        .tint(Theme.accent)
        .foregroundStyle(Theme.onAccent)
        .controlSize(.large)
    }
}

/// The secondary action: a quiet glass capsule.
struct EmptyStateSecondaryButton: View {
    var title: String
    var symbol: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.medium))
        }
        .buttonStyle(.glass)
        .controlSize(.large)
    }
}

