import SwiftUI

/// Text to read and to select from: what is to be handed over.
struct ReadingText: View {
    let text: String

    var body: some View {
        ScrollView { Text(text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(8) }
            .readingBox()
    }
}

extension View {
    /// The quiet grey box that text to be read sits in.
    func readingBox() -> some View {
        background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
    }
}
