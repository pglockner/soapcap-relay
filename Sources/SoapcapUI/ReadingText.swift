import SwiftUI

/// Text to read: what is to be handed over. It can't be selected, since a
/// copy made with Command-C wouldn't be marked as private. It has the
/// keyboard, so that the arrow and page keys scroll it.
struct ReadingText: View {
    let text: String
    @FocusState private var hasKeyboard: Bool
    @State private var position = ScrollPosition()
    /// The part of the text in view.
    @State private var visible = CGRect.zero

    var body: some View {
        ScrollView { Text(text).frame(maxWidth: .infinity, alignment: .leading).padding(8) }
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGRect.self, of: \.visibleRect) { visible = $1 }
            .focusable(interactions: .edit)
            .focusEffectDisabled()
            .focused($hasKeyboard)
            .onAppear { hasKeyboard = true }
            .onKeyPress(keys: [.upArrow, .downArrow, .pageUp, .pageDown, .space, .home, .end]) { press in
                switch press.key {
                case .upArrow: scroll(by: -40)
                case .downArrow: scroll(by: 40)
                case .pageUp: scroll(by: -visible.height)
                case .home: position.scrollTo(edge: .top)
                case .end: position.scrollTo(edge: .bottom)
                default: scroll(by: visible.height)
                }
                return .handled
            }
            .readingBox()
    }

    private func scroll(by distance: CGFloat) {
        position.scrollTo(y: max(visible.minY + distance, 0))
    }
}

extension View {
    /// The quiet gray box that text to be read sits in.
    func readingBox() -> some View {
        background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
    }
}
