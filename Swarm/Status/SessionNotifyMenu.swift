import SwiftUI

/// A session's own notification rule, in its menu: the defaults from Settings, or one of
/// everything, only when it needs you, or nothing.
struct SessionNotifyMenu: View {
    let id: String
    @Bindable private var settings = NotifySettings.shared

    var body: some View {
        let rule = settings.rule(for: id)
        Menu("Notifications", systemImage: rule?.symbol ?? "bell") {
            Button("Default", systemImage: rule == nil ? "checkmark" : "gearshape") { settings.setRule(nil, for: id) }
            Divider()
            ForEach(NotifySettings.SessionRule.allCases) { r in
                Button(r.title, systemImage: rule == r ? "checkmark" : r.symbol) { settings.setRule(r, for: id) }
            }
        }
    }
}
