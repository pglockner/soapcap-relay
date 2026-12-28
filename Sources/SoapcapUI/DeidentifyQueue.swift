import Foundation
import SoapcapDeidentify

/// De-identifies sessions in the background, one at a time, in the order they
/// were added. It waits while the model isn't ready, and lets the model go
/// once nothing is left to do.
@MainActor final class DeidentifyQueue {
    /// Whether de-identifying can be done, as of the last look.
    private(set) var availability = ModelAvailability.ready { didSet { if availability != oldValue { changed() } } }
    /// Those still to be done, the one in hand first.
    private(set) var waiting: [UUID] = []
    /// What a session's words are, asked as its turn comes.
    var words: (UUID) -> String? = { _ in nil }
    /// Told how each one ended.
    var done: (UUID, Result<DeidentifiedTranscript, any Error>) -> Void = { _, _ in }
    /// Told when the model came or went.
    var changed: () -> Void = {}

    private let deidentifying: Deidentifying
    private var isBusy = false

    init(_ deidentifying: Deidentifying) { self.deidentifying = deidentifying }

    func add(_ id: UUID) {
        if !waiting.contains(id) { waiting.append(id) }
        look()
    }

    /// What is still being read of it comes to nothing.
    func drop(_ id: UUID) { waiting.removeAll { $0 == id } }

    func dropAll() { waiting = [] }

    /// Looks at the model again, and goes on if it can be used.
    func look() {
        availability = deidentifying.refresh()
        guard !isBusy, availability == .ready, let id = waiting.first else { return }
        guard let text = words(id) else { drop(id); return look() }
        isBusy = true
        Task {
            var result: Result<DeidentifiedTranscript, any Error>
            do { result = .success(try await deidentifying.transcript(text)) } catch { result = .failure(error) }
            isBusy = false
            if case .failure(let error) = result, error is ModelCheckError, deidentifying.refresh() != .ready {
                // The model's files are at fault, and the setup says so. The
                // session keeps its place until there is a model that works.
            } else if waiting.contains(id) {
                drop(id)
                done(id, result)
            }
            look()
            if !isBusy { deidentifying.letGo() }
        }
    }
}
