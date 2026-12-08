import Foundation
import SoapcapCore
import SoapcapDeidentify
import SoapcapPII

/// Whether de-identifying can be offered now, and if not, whether there is
/// anything to say about it.
enum ModelAvailability: Equatable {
    case ready
    /// Never set up on this Mac, or removed: nothing to say.
    case notSetUp
    /// On this Mac, and failed its check: some of its files are missing,
    /// or one isn't the file that was tested.
    case damaged
    /// Set up here once and gone, or still downloading: why, for the banner.
    case unusable(String)

    /// Why, or nothing.
    var trouble: String {
        switch self {
        case .damaged: ModelCheckError.damaged(file: "").localizedDescription
        case .unusable(let why): why
        case .ready, .notSetUp: ""
        }
    }
}

/// What the session needs from de-identifying; `ModelDeidentifying` in the
/// app, a scripted stand-in in tests.
@MainActor protocol Deidentifying: AnyObject {
    /// Looks at the model again, quickly: whether de-identifying can be
    /// offered, and if not, why.
    func refresh() -> ModelAvailability
    /// Throws rather than hand back text it could not check.
    func deidentify(_ text: String, kind: LabeledText.Kind) async throws -> Deidentified
}

/// De-identifies with the on-device model, loaded on first use and kept
/// while it can be used.
@MainActor final class ModelDeidentifying: Deidentifying {
    private let makeDetector: () -> any PIIDetector
    private var detector: any PIIDetector
    /// Told when the model's files fail their check, so Settings and the
    /// checks screen offer to download them again.
    private let setup: ModelSetup

    init(detector: @autoclosure @escaping () -> any PIIDetector = OpenMedDetector(), setup: ModelSetup? = nil) {
        makeDetector = detector
        self.detector = detector()
        self.setup = setup ?? .shared
    }

    func refresh() -> ModelAvailability {
        setup.look()
        let availability = Self.availability(setup.state, wasInstalled: setup.wasInstalled)
        // A model removed, gone or faulty isn't kept in memory: the next
        // one is loaded afresh from the files then in place.
        if availability != .ready { detector = makeDetector() }
        return availability
    }

    /// A model that fails its check says so whenever it is wanted. One that
    /// is missing says so only if it was installed: otherwise, by default,
    /// everyone who never downloaded it would be told. One downloading says
    /// so: once it is done, De-identify is offered, and nothing runs by itself.
    static func availability(_ state: ModelSetup.State, wasInstalled: Bool) -> ModelAvailability {
        switch state {
        case .ready: .ready
        case .damaged: .damaged
        case .missing, .failed:
            wasInstalled ? .unusable("The de-identification model is no longer on this Mac. In Settings, download it again, or turn off De-identify by default.")
                : .notSetUp
        case .working: .unusable("The de-identification model is still downloading. When it is done, choose De-identify.")
        }
    }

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

    static let shared = ModelSetup(defaults: .standard, delete: { try FileManager.default.removeItem(at: ModelFiles.ownDirectory) })

    @Published private(set) var state: State
    /// Whether the model was ever downloaded or found working on this Mac,
    /// so that its going missing is worth saying. Kept in the settings, so
    /// Uninstall forgets it.
    @Published private(set) var wasInstalled: Bool
    /// False when SOAPCAP_DEIDENTIFY_MODEL names the folder: that model is
    /// used, but never counted as installed.
    let ownCopy: Bool
    private let download: Download
    private let verify: @Sendable () throws -> Void
    private let presence: () -> ModelFiles.Presence
    private let defaults: UserDefaults
    private let delete: () throws -> Void

    /// `presence` is the quick look the state starts from; `verified()`
    /// checks the files themselves. `defaults` holds whether the model was
    /// installed, and `delete` removes it: the app's own settings and
    /// folder, or stand-ins in tests and previews, so neither has a default.
    init(download: @escaping Download = { try await ModelInstaller().install(progress: $0) },
         verify: @escaping @Sendable () throws -> Void = { try ModelFiles.verify() },
         presence: @escaping () -> ModelFiles.Presence = { ModelFiles.presence() },
         ownCopy: Bool = !ModelFiles.isOverridden, defaults: UserDefaults, delete: @escaping () throws -> Void) {
        self.download = download
        self.verify = verify
        self.presence = presence
        self.ownCopy = ownCopy
        self.defaults = defaults
        self.delete = delete
        wasInstalled = defaults.object(forKey: SessionSettings.Key.deidentifyModelInstalled) as? Bool ?? false
        state = Self.state(presence())
    }

    /// What the files in place say without being checked.
    private static func state(_ presence: ModelFiles.Presence) -> State {
        switch presence {
        case .absent: .missing
        case .partial: .damaged(nil)
        case .complete: .ready
        }
    }

    /// Remembers that the model was on this Mac and working.
    private func noteInstalled() {
        guard ownCopy else { return }
        defaults.set(true, forKey: SessionSettings.Key.deidentifyModelInstalled)
        wasInstalled = true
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
                noteInstalled()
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
        if found == .ready { noteInstalled() }
        settle(found)
        return state
    }

    /// Deletes the model and forgets that it was installed: removed on
    /// purpose, it is not missed. Only the app's own copy, never a folder
    /// SOAPCAP_DEIDENTIFY_MODEL names, and not while it is downloading.
    func remove() {
        guard ownCopy else { return }
        if case .working = state { return }
        try? delete()
        defaults.removeObject(forKey: SessionSettings.Key.deidentifyModelInstalled)
        wasInstalled = false
        look()
    }

    /// Looks at the files again without checking them, as a session stops:
    /// a model whose files have gone since reads missing, or damaged if
    /// some are left.
    func look() {
        let now = Self.state(presence())
        if case .damaged = state, now == .ready { return }      // there, but it failed its check
        settle(now)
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
        // Only a change is published: the window looks again at each one.
        default: if state != found { state = found }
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
