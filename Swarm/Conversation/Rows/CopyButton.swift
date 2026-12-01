import SwiftUI

struct CopyButton: View {
    let text: String
    var body: some View {
        Button("Copy", systemImage: "doc.on.doc") { Pasteboard.string = text }
    }
}
