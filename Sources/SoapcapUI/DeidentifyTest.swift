import Foundation
import SoapcapDeidentify

/// Trying the de-identification model on a made-up sentence, from Settings
/// or the checks screen. On demand only, and its verdict changes nothing
/// else: de-identifying stays available either way. It goes through the
/// session's own de-identifying, so it uses the model a session would.
@MainActor
final class DeidentifyTest: ObservableObject {
    enum State: Equatable {
        case idle, running, good
        /// The name was left in, or the sentence around it was not kept.
        case missedName
        /// Something else went wrong; why.
        case failed(String)
    }

    /// soapcap's test sentence.
    static let sentence = "My name is Jordan Fitzgerald."

    @Published private(set) var state = State.idle
    /// True while a session is being recorded.
    @Published var isBlocked = false

    private let deidentifying: Deidentifying

    init(deidentifying: Deidentifying) { self.deidentifying = deidentifying }

    var canStart: Bool { state != .running && !isBlocked }
    /// Whether the last test answered Problem.
    var foundProblem: Bool {
        switch state {
        case .missedName, .failed: true
        case .idle, .running, .good: false
        }
    }

    func start() {
        guard canStart else { return }
        state = .running
        Task {
            defer { deidentifying.letGo() }
            do {
                let result = try await deidentifying.deidentify(Self.sentence, kind: .note)
                state = Self.passes(result.text) ? .good : .missedName
            } catch is ModelCheckError {
                // Not a verdict on the model: its files failed their check,
                // and the setup now offers to download them again.
                state = .idle
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }

    /// Both names gone, and the words before them still there.
    static func passes(_ text: String) -> Bool {
        text.contains("My name is ") && !text.contains("Jordan") && !text.contains("Fitzgerald")
    }

    /// For previews.
    func show(_ state: State) { self.state = state }
}
