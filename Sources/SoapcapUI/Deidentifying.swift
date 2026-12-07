import Foundation
import SoapcapCore
import SoapcapDeidentify
import SoapcapPII

/// What the session needs from de-identifying; `ModelDeidentifying` in the
/// app, a scripted stand-in in tests.
@MainActor protocol Deidentifying: AnyObject {
    /// Whether the model is installed, so de-identifying can be offered.
    var isReady: Bool { get }
    /// Throws rather than hand back text it could not check.
    func deidentify(_ text: String, kind: LabeledText.Kind) async throws -> Deidentified
}

/// De-identifies with the on-device model, loaded on first use and kept.
@MainActor final class ModelDeidentifying: Deidentifying {
    private let detector: any PIIDetector
    /// Told when the model's files fail their check, so Settings and the
    /// checks screen offer to download them again.
    private let setup: ModelSetup

    init(detector: any PIIDetector = OpenMedDetector(), setup: ModelSetup? = nil) {
        self.detector = detector
        self.setup = setup ?? .shared
    }

    var isReady: Bool { ModelFiles.isReady() }

    func deidentify(_ text: String, kind: LabeledText.Kind) async throws -> Deidentified {
        do {
            return try await Deidentifier(detector: detector).deidentify(text, kind: kind)
        } catch let error as ModelCheckError {
            setup.found(error)
            throw error
        }
    }
}

/// Installing the de-identification model, for Settings to show and start.
@MainActor final class ModelSetup: ObservableObject {
    enum State: Equatable {
        case missing, ready
        /// Some of the files are missing, or one isn't the file that was
        /// tested. With why the last download didn't put it right, if one was tried.
        case damaged(String?)
        case working(file: String, fraction: Double)
        case failed(String)
    }

    typealias Download = @Sendable (_ progress: @escaping @Sendable (String, Double) -> Void) async throws -> Void

    static let shared = ModelSetup()

    @Published private(set) var state: State
    private let download: Download
    private let verify: @Sendable () throws -> Void

    /// `isReady` is the quick look the state starts from; `verified()` checks
    /// the files themselves.
    init(download: @escaping Download = { try await ModelInstaller().install(progress: $0) },
         verify: @escaping @Sendable () throws -> Void = { try ModelFiles.verify() },
         isReady: Bool = ModelFiles.isReady()) {
        self.download = download
        self.verify = verify
        state = isReady ? .ready : .missing
    }

    /// Downloads the model, or downloads it again over a damaged one. The
    /// files in place are replaced only once every new one has been checked,
    /// so a failed attempt leaves things as they were.
    func install() {
        if case .working = state { return }
        let wasDamaged = if case .damaged = state { true } else { false }
        state = .working(file: "", fraction: 0)
        Task {
            do {
                try await download { file, fraction in
                    Task { @MainActor in
                        if case .working = self.state { self.state = .working(file: file, fraction: fraction) }
                    }
                }
                state = .ready
            } catch {
                state = wasDamaged ? .damaged(error.localizedDescription) : .failed(error.localizedDescription)
            }
        }
    }

    /// Checks the files against their checksums, away from the main actor,
    /// and takes on what was found.
    @discardableResult func verified() async -> State {
        let verify = verify
        let found: State = await Task.detached {
            do { try verify(); return .ready } catch ModelCheckError.missing { return .missing } catch { return .damaged(nil) }
        }.value
        settle(found)
        return state
    }

    /// The checks screen's line, from the files as they are now.
    func check() async -> Check { Self.check(state: await verified()) }

    /// What a failed check while de-identifying showed about the files.
    func found(_ error: ModelCheckError) { settle(error == .missing ? .missing : .damaged(nil)) }

    /// A download under way decides for itself, and the error of the last
    /// one stays beside the state it left.
    private func settle(_ found: State) {
        switch (state, found) {
        case (.working, _), (.failed, .missing), (.damaged, .damaged): break
        default: state = found
        }
    }

    /// For previews.
    func show(_ state: State) { self.state = state }

    /// The line on the checks screen. A damaged model fails, so the Ready
    /// screen points at it; one not set up is optional.
    static func check(state: State) -> Check {
        switch state {
        case .ready:
            Check("De-identify", .ok, "The model is installed.")
        case .damaged:
            Check("De-identify", .failed, "The model on this Mac failed its check. Download it again in Settings.",
                  fix: Check.Fix(label: "Open Settings", action: .showSettings))
        case .missing, .failed, .working:
            Check("De-identify", .warning, "Optional and not set up. The model is a 130 MB download in Settings.",
                  fix: Check.Fix(label: "Open Settings", action: .showSettings))
        }
    }
}
