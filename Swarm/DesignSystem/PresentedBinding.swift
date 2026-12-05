import SwiftUI

extension Binding where Value == Bool {
    /// Whether `item` is set, for an alert or dialog shown while it is; dismissing clears it.
    init<Item: Sendable>(presenting item: Binding<Item?>) {
        self.init(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }
}
