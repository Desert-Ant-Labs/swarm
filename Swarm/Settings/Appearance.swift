import SwiftUI

/// Light, dark, or the system's, applied at the root of every scene.
enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark

    static let key = DefaultsKey.appearance

    var id: Self { self }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

extension View {
    /// Applies the chosen appearance, including to AppKit views that read the app's appearance.
    func appAppearance() -> some View { modifier(AppearanceRoot()) }
}

/// Not private: a window's saved frame is keyed by its view's type name, and a private
/// type's name carries an address that changes with every build, losing the size.
struct AppearanceRoot: ViewModifier {
    @AppStorage(Appearance.key) private var appearance: Appearance = .system

    func body(content: Content) -> some View {
        content
            .preferredColorScheme(appearance.colorScheme)
            .onChange(of: appearance, initial: true) { _, new in Platform.setAppearance(new.colorScheme) }
    }
}

struct AppearancePicker: View {
    @AppStorage(Appearance.key) private var appearance: Appearance = .system

    var body: some View {
        #if os(iOS)
        LabeledContent("Appearance") { picker.pickerStyle(.segmented).labelsHidden().fixedSize() }
        #else
        picker
        #endif
    }

    private var picker: some View {
        Picker("Appearance", selection: $appearance) {
            ForEach(Appearance.allCases) { Text($0.title).tag($0) }
        }
    }
}
