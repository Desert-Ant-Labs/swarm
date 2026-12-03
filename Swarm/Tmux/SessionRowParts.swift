import SwiftUI

/// The tag dot after a session's name, with a hairline so light colors stay visible on the cream background.
struct NameDot: View {
    let color: Color

    var body: some View {
        Circle()
            .fill(color)
            .overlay { Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5) }
            .frame(width: 8, height: 8)
    }
}

/// A small keycap hint, such as ⌘1 beside a row while ⌘ is held.
struct KeyHint: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .padding(.horizontal, Space.s)
            .padding(.vertical, 2)
            .background {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Theme.keyCap)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
                    .shadow(color: .black.opacity(0.08), radius: 0, y: 1)
            }
            .fixedSize()
            .accessibilityLabel("Command \(text.dropFirst())")
    }
}

struct MetaLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.font(.system(size: 12, weight: .regular)).imageScale(.medium)
            configuration.title
        }
    }
}

/// The selected row's background: a soft rounded card, shadowed only in light mode.
struct RowHighlight: View {
    var selected: Bool
    /// On a group's card: no shadow, so the shadow doesn't darken the card around the row.
    var flat = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        RoundedRectangle(cornerRadius: Radius.m, style: .continuous)
            .fill(selected ? Theme.sidebarSelected : Theme.sidebar.opacity(0))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.m, style: .continuous)
                    .strokeBorder(Theme.sidebarHairline.opacity(selected ? 1 : 0), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(selected && scheme == .light && !flat ? 0.05 : 0), radius: 8, y: 2)
            .padding(.horizontal, Space.xs)
            .padding(.vertical, Space.xxs)
            .animation(Motion.quick, value: selected)
    }
}

extension View {
    /// A row of a `PickStack`: highlighted like `pickableRow`, drawn by the row itself.
    func pickStackRow(_ selected: Bool, action: @escaping () -> Void) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.xxs)
            .contentShape(Rectangle())
            .background(RowHighlight(selected: selected))
            .onTapGesture(perform: action)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(.default, action)
    }

    /// A list row picked by clicking, highlighted like a session in the sidebar rather than
    /// with the system's tinted selection.
    /// A tap on the Mac, where a button in a list row kept one line's height and clipped the rest.
    @ViewBuilder func pickableRow(_ selected: Bool, action: @escaping () -> Void) -> some View {
        #if os(macOS)
        frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .listRowBackground(RowHighlight(selected: selected))
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(.default, action)
        #else
        Button(action: action) {
            frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .listRowBackground(RowHighlight(selected: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
        #endif
    }
}

/// A row's press: a brief dim, no system tint.
struct RowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(Motion.quick, value: configuration.isPressed)
    }
}

/// Selects a row: a button on touch, a tap gesture on the Mac.
struct RowInteraction: ViewModifier {
    /// A tmux session's or a shell's id.
    let id: String
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .onTapGesture { model.selectedID = id }
        #else
        Button {
            model.selectedID = id
            withAnimation(Motion.gentle) { model.isSessionDrawerOpen = false }
        } label: {
            content
        }
        .buttonStyle(RowPressStyle())
        #endif
    }
}
