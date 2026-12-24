import SwiftUI

/// What the search field holds and hasn't been searched for yet. The search
/// waits for a pause in the typing: lighting up a long transcript takes long
/// enough to hold the next letter back.
@MainActor @Observable final class SearchDraft {
    static let pause = Duration.milliseconds(150)

    /// Nil when what the field holds is what is searched for.
    private(set) var text: String?
    @ObservationIgnored private var waiting: Task<Void, Never>?

    /// Keeps `text`, and calls `search` once nothing more has been typed for a
    /// moment.
    func wait(_ text: String, then search: @escaping @MainActor () -> Void) {
        self.text = text
        waiting?.cancel()
        waiting = Task {
            try? await Task.sleep(for: Self.pause)
            if !Task.isCancelled { search() }
        }
    }

    /// Hands over what is waiting, which then isn't waiting any more.
    func take() -> String? {
        defer { text = nil }
        waiting?.cancel()
        return text
    }
}

/// The search field above a transcript. A view of its own, so that a letter
/// typed draws the field and not the transcript with it.
struct SearchField: View {
    /// What is searched for.
    let typed: String
    let draft: SearchDraft
    /// Makes the search that is waiting.
    let search: @MainActor () -> Void

    var body: some View {
        TextField("Find a name or word (⌘F)", text: Binding(
            get: { draft.text ?? typed },
            // A field that writes back what it holds has changed nothing.
            set: { text in if text != draft.text ?? typed { draft.wait(text, then: search) } }))
            .textFieldStyle(.roundedBorder)
            // An unusual name is looked for as typed, not as macOS would have it.
            .autocorrectionDisabled()
            .frame(width: 210)
    }
}
