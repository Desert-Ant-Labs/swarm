import SwiftUI

/// Leaves a sheet without saving. An X on iPhone and iPad, as their own apps show it; the word
/// on the Mac, where a sheet's buttons are labeled. The title stays the accessibility label.
struct CancelButton: View {
    var title: LocalizedStringKey = "Cancel"
    let action: () -> Void

    var body: some View {
        Button(title, systemImage: "xmark", role: .cancel, action: action)
            .labelStyle(.sheetAction)
    }
}

/// Finishes a sheet: a checkmark on iPhone and iPad, the word on the Mac. The toolbar styles it,
/// as it does every button in one, by its `.confirmationAction` place.
/// No Return shortcut built in, since a sheet with a text editor needs Return for new lines.
struct ConfirmButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    init(_ title: LocalizedStringKey, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(title, systemImage: "checkmark", action: action)
            .labelStyle(.sheetAction)
    }
}

extension LabelStyle where Self == SheetActionLabelStyle {
    static var sheetAction: SheetActionLabelStyle { SheetActionLabelStyle() }
}

/// The icon on iOS, the title on the Mac.
struct SheetActionLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        #if os(macOS)
        configuration.title
        #else
        configuration.icon
        #endif
    }
}
