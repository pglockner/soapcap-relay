import AppKit
import SoapcapCapture
import SoapcapCore
import SoapcapDeidentify
import SoapcapNote
import SwiftUI

@MainActor
final class SessionModel: ObservableObject {
    enum Phase: Equatable {
        case idle, recording, paused, working(String), transcript, handoff, error(String), checks([Check])
    }

    /// The three steps of a session, as the bar across the window shows them.
    enum Stage: Int, CaseIterable { case record, transcript, handoff }

    nonisolated static let formats = ["soap", "dap", "birp"]
    /// How many lines the recording screen's live strip keeps.
    static let liveLimit = 12

    @Published var phase: Phase = .idle {
        didSet {
            deidentifyTest.isBlocked = phase == .recording || phase == .paused
            switch phase {
            case .idle, .recording, .paused: stage = .record
            case .transcript: stage = .transcript
            case .handoff: stage = .handoff
            case .working, .error, .checks: break       // wherever the session had got to
            }
        }
    }
    @Published var format: String { didSet { settings.format = format } }
    /// The step the session has reached, or has been taken back to. It
    /// follows the screen, and runs ahead of it while a step's work is done.
    @Published private(set) var stage: Stage = .record
    @Published var transcript = ""
    /// When each line of the transcript began, in seconds of the session heard.
    @Published var lineTimes: [Int] = []
    /// Each pause in the session: where it fell and how long it lasted.
    @Published var pauses: [SessionPause] = []
    /// Whether the transcript on hand was de-identified, and that step
    /// succeeded. Only then is saving it to a file offered.
    @Published var transcriptIsDeidentified = false
    /// Whether de-identifying the transcript replaced any name.
    @Published var transcriptNamesFound = true
    /// The transcript once de-identified, and what has been taken out of it
    /// by hand since. Nil until then: there is nothing to hand off.
    @Published var removal: Removal?
    /// The side nothing was heard from, if there was one.
    @Published private(set) var silentSide: SpeakerRole?
    /// Where Copy and open takes the text.
    @Published var service = AIService.chatGPT
    /// Whether de-identifying was asked for in this session, chosen or by
    /// default. From then on, a transcript that still has names in it says so.
    @Published var deidentifyWanted = false
    /// Why the last attempt at de-identifying failed.
    @Published var deidentifyError = ""
    /// Whether De-identify was chosen in this session, rather than done, or
    /// wanted, as it stopped. Only a wish that came from the setting follows it.
    private var deidentifyChosen = false
    /// Whether De-identify by default was on, as last seen.
    private var deidentifiesByDefault: Bool
    /// Whether de-identifying is under way: a change to the setting waits.
    private var deidentifyRunning = false
    /// What stands under the transcript.
    @Published var notes: [String] = []

    /// What stands under the transcript. Under a de-identified one, it also
    /// says when no name was found in it. Under one that isn't, with no
    /// banner over it, it says when the model failed its check, which is why
    /// De-identify isn't offered.
    var notice: String {
        (notes + [noNamesFound ? "No names were found. If anyone was named in this session, the name is still in the transcript: read it through." : "",
                  modelIsDamaged && !transcriptIsDeidentified && !deidentifyWanted ? ModelAvailability.damaged.trouble : ""])
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// A de-identified transcript long enough that having no names in it is
    /// unlikely, in which none was found: one may have been missed.
    var noNamesFound: Bool {
        transcriptIsDeidentified && !transcriptNamesFound && Self.words(transcript) >= Transcript.shortWords
    }

    /// The words said, speaker labels aside. Times are kept apart from the
    /// transcript, so none are counted.
    static func words(_ transcript: String) -> Int {
        LabeledText(transcript, kind: .transcript).body.split(whereSeparator: \.isWhitespace).count
    }

    /// The banner over the transcript. Set while de-identifying was asked
    /// for and it still has names in it, until it is de-identified or the
    /// session ends.
    var warning: String {
        guard deidentifyWanted, !transcriptIsDeidentified else { return "" }
        return ["Not de-identified. This transcript still contains names and other identifying details.",
                modelTrouble.isEmpty ? deidentifyError : modelTrouble].filter { !$0.isEmpty }.joined(separator: "\n")
    }
    @Published var elapsed = 0      // seconds recorded; stands still while paused
    @Published var liveLines: [LiveLine] = []
    /// Trying the de-identification model, from Settings or the checks screen.
    let deidentifyTest: DeidentifyTest

    /// Whether something stands in the way of a session, as of the last time
    /// the checks were gathered: when the app opened, or whenever Check was
    /// last chosen.
    @Published var needsAttention = false
    /// Whether the de-identification model can be used, so De-identify is offered.
    @Published private(set) var canDeidentify = false
    /// Why a model that was set up here can't be used now, as of the last
    /// look: the banner says so for as long as it lasts.
    @Published var modelTrouble = ""
    /// Whether the model failed its check, as of the last look.
    @Published var modelIsDamaged = false
    let settings: SessionSettings
    /// The labels this session was recorded with; Settings may change mid-session.
    private var labels = (mic: "", system: "")
    private let pasteboard: NSPasteboard
    private let makeCapture: () -> Capturing
    private let now: () -> Date
    private let checkup: Checkup
    private let deidentifying: Deidentifying
    /// The de-identification model on this Mac, and downloading it.
    let setup: ModelSetup
    private let launcher: Launcher
    private var capture: Capturing?
    private var stopwatch = Stopwatch()
    /// Ticks `elapsed` on while the session is heard.
    private var timer: Timer?
    /// Bumped by newSession() so work that finishes afterwards is ignored.
    private var generation = 0

    /// `pasteboard` is where the hand-off text is copied. Tests give one of
    /// their own: the real one belongs to whoever is at the Mac.
    init(pasteboard: NSPasteboard = .general,
         makeCapture: @escaping () -> Capturing = { CaptureSession() }, now: @escaping () -> Date = Date.init,
         settings: SessionSettings = SessionSettings(),
         deidentifying: Deidentifying? = nil, setup: ModelSetup? = nil, launcher: Launcher = Launcher(),
         fixer: Fixer = Fixer(), checks: (() async -> [Check])? = nil) {
        self.pasteboard = pasteboard
        self.makeCapture = makeCapture
        self.now = now
        self.settings = settings
        self.deidentifying = deidentifying ?? ModelDeidentifying()
        self.setup = setup ?? .shared
        self.launcher = launcher
        deidentifyTest = DeidentifyTest(deidentifying: self.deidentifying)
        checkup = Checkup(gather: checks ?? Checkup.everything(settings: settings), fixer: fixer)
        format = settings.format
        deidentifiesByDefault = settings.deidentify
        refreshDeidentify()
    }

    /// Looks at the model again: call when it may have been installed,
    /// removed or found faulty since the last look. One that reads as never
    /// set up, as when a first download fails, raises no banner as a session
    /// stops: one the setting raised goes.
    @discardableResult func refreshDeidentify() -> ModelAvailability {
        let availability = deidentifying.refresh()
        canDeidentify = availability == .ready
        modelTrouble = availability.trouble
        modelIsDamaged = availability == .damaged
        if availability == .notSetUp, !deidentifyRunning, wishFollowsSetting { deidentifyWanted = false; deidentifyError = "" }
        return availability
    }

    /// Whether the wish to de-identify, if any, came from the setting: a
    /// transcript on hand that isn't de-identified, and De-identify not chosen.
    private var wishFollowsSetting: Bool { !transcript.isEmpty && !transcriptIsDeidentified && !deidentifyChosen }

    /// Takes on a change to De-identify by default; call whenever the
    /// settings may have changed. While the session has a transcript that
    /// isn't de-identified, and De-identify wasn't chosen, the banner shows
    /// or goes as if the session had stopped with the setting as it is now.
    /// Nothing is run: a setting never starts work on a session's text. A
    /// change while de-identifying is taken on after it.
    func deidentifySettingChanged() {
        guard !deidentifyRunning, settings.deidentify != deidentifiesByDefault else { return }
        deidentifiesByDefault = settings.deidentify
        guard wishFollowsSetting else { return }
        deidentifyError = ""
        deidentifyWanted = deidentifiesByDefault && refreshDeidentify() != .notSetUp
    }

    /// Replaces identifying text, or keeps why it couldn't and returns nil:
    /// the session's text is kept, but never shown as if it had been checked.
    private func deidentified(_ text: String) async -> Deidentified? {
        do { return try await deidentifying.deidentify(text, kind: .transcript) } catch {
            // A model whose files failed their check is not offered again,
            // and its state, which outlasts this attempt, says why.
            deidentifyError = error is ModelCheckError ? "" : error.localizedDescription
            refreshDeidentify()
            return nil
        }
    }

    func start() {
        guard phase == .idle else { return }
        notes = []; liveLines = []; stopwatch = Stopwatch(); elapsed = 0
        phase = .working("Starting…")
        labels = (settings.micLabel, settings.systemLabel)
        let locale = settings.locale, echoCancellation = settings.echoCancellation
        let capture = makeCapture()
        self.capture = capture
        let gen = generation
        Task {
            do {
                try await capture.start(micLabel: labels.mic, systemLabel: labels.system, locale: locale,
                                        echoCancellation: echoCancellation)
            } catch {
                guard gen == generation else { return }
                self.capture = nil
                phase = .error(error.localizedDescription); return
            }
            guard gen == generation else { _ = await capture.stop(); return }
            run()
            for await line in capture.live where gen == generation { heard(line) }
        }
    }

    private func run() {
        stopwatch.run(at: now())
        phase = .recording
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func halt() {
        timer?.invalidate(); timer = nil
        elapsed = stopwatch.halt(at: now())
    }

    func tick() {
        elapsed = stopwatch.seconds(at: now())
    }

    /// Nothing is heard while paused, and the clock stands still.
    func pause() {
        guard phase == .recording else { return }
        capture?.pause()
        timer?.invalidate(); timer = nil
        elapsed = stopwatch.pause(at: now())
        pauses.append(SessionPause(at: elapsed))
        phase = .paused
    }

    func resume() {
        guard phase == .paused else { return }
        endPause()
        capture?.resume()
        run()
    }

    /// Notes how long the pause in hand lasted, as it ends. The session's
    /// clock stood still meanwhile, so this is the only record of it.
    private func endPause() {
        guard let length = stopwatch.endPause(at: now()), !pauses.isEmpty else { return }
        pauses[pauses.count - 1].length = length
    }

    func stop() {
        guard phase == .recording || phase == .paused, let capture else { return }
        endPause()
        halt()
        phase = .working("Finishing transcription…")
        let gen = generation
        Task {
            let segments = await capture.stop()
            guard gen == generation else { return }
            self.capture = nil
            finalize(segments)
        }
    }

    /// Folds a line into the live strip: a speaker's in-progress line is
    /// replaced by each newer one until it is final.
    func heard(_ line: LiveLine) {
        if let i = liveLines.lastIndex(where: { $0.speaker == line.speaker && !$0.isFinal }) {
            liveLines[i] = line
        } else {
            liveLines.append(line)
        }
        if liveLines.count > Self.liveLimit { liveLines.removeFirst(liveLines.count - Self.liveLimit) }
    }

    private func finalize(_ segments: [Segment]) {
        let turns = Transcript.turns(segments, mic: labels.mic, system: labels.system)
        transcript = Transcript.render(turns)
        lineTimes = turns.map { Int($0.start) }
        guard !transcript.isEmpty else {
            phase = .error("No speech was captured.\n\nUse Check permissions to see whether Soapcap can use the microphone and hear the call.")
            return
        }
        notes = Transcript.oneSidedNotice(segments, mic: labels.mic, system: labels.system).map { [$0] } ?? []
        phase = .transcript
        let availability = refreshDeidentify()
        deidentifiesByDefault = settings.deidentify
        guard deidentifiesByDefault else { return }
        switch availability {
        case .ready: deidentify(chosen: false)
        case .damaged, .unusable: deidentifyWanted = true         // the banner says why
        case .notSetUp: break
        }
    }

    /// Replaces names and other identifying details in the transcript. Done
    /// as the session stops when Settings says so, and otherwise when chosen.
    func deidentify(chosen: Bool = true) {
        guard phase == .transcript, canDeidentify, !transcriptIsDeidentified else { return }
        let gen = generation
        deidentifyWanted = true
        if chosen { deidentifyChosen = true }
        deidentifyError = ""
        deidentifyRunning = true
        phase = .working("De-identifying the transcript…")
        Task {
            // A change to the setting meanwhile is taken on once this is done.
            defer { if gen == generation { deidentifyRunning = false; deidentifySettingChanged() } }
            let done = await deidentified(transcript)
            guard gen == generation else { return }
            if let done {
                transcript = done.text
                transcriptIsDeidentified = true
                transcriptNamesFound = done.namesFound
                notes.append("Transcript: \(done.summary)")
            }
            phase = .transcript
        }
    }

    /// The transcript as a text file, for Save transcript. Whether names
    /// were found is passed on here, not left to the file's default.
    var transcriptFile: TranscriptFile {
        TranscriptFile(transcript: transcript, times: lineTimes, pauses: pauses,
                       about: SessionLine.line(minutes: elapsed / 60),
                       noNamesFound: noNamesFound)
    }

    /// Whether leaving the session now would lose something: its transcript.
    var hasUnkeptWork: Bool { !transcript.isEmpty }

    /// Whether the checks can be opened: not while a session is being
    /// transcribed or something is in progress, since they take the screen.
    var canCheck: Bool {
        switch phase {
        case .recording, .paused, .working: false
        default: true
        }
    }

    /// Whether a step in the bar can be clicked: back to the transcript from
    /// Hand off. Recording can't be gone back to.
    func canGo(to step: Stage) -> Bool {
        step == .transcript && phase == .handoff
    }

    func go(to step: Stage) {
        if canGo(to: step) { phase = .transcript }
    }

    /// Leaves an error or the checks for the session as it stood: its
    /// transcript if it has one, or else a fresh start.
    func back() {
        guard !transcript.isEmpty else { return newSession() }
        phase = stage == .handoff ? .handoff : .transcript
    }

    /// The exact text to hand over, in the chosen format. Nil until the
    /// transcript is de-identified.
    var handoffText: HandoffText? { nil }

    /// Writes the hand-off text to the file the clinician chose: the one way
    /// anything of a session gets onto the disk.
    func save(to url: URL) throws {}

    /// Reports what this app can do: its own permissions and speech
    /// recognition, and de-identification.
    func diagnose() {
        let gen = generation
        Task {
            phase = .working("Checking…")
            let checks = await checkup.gather()
            needsAttention = checks.needAttention
            if gen == generation { phase = .checks(checks) }
        }
    }

    typealias Fixer = Checkup.Fixer

    /// Looks the Mac over as the app opens. On a first launch, or after a
    /// permission was taken away, the checks screen is the place to start.
    /// Anything else in the way is left for the Ready screen to point at.
    func setUpIfNeeded() {
        Task {
            let checks = await checkup.gather()
            needsAttention = checks.needAttention
            if checks.lackPermission, phase == .idle { phase = .checks(checks) }
        }
    }

    /// Does what a button on the checks screen stands for, then checks again
    /// where the answer changes what the screen says.
    func perform(_ action: Check.Fix.Action) {
        checkup.perform(action) { [weak self] in self?.diagnose() }
    }

    func newSession() {
        generation += 1
        timer?.invalidate(); timer = nil
        stopwatch = Stopwatch()
        if let capture { Task { _ = await capture.stop() } }
        capture = nil
        liveLines = []; transcript = ""; lineTimes = []; pauses = []; notes = []
        transcriptIsDeidentified = false; transcriptNamesFound = true; deidentifyWanted = false; deidentifyError = ""
        deidentifyChosen = false; deidentifyRunning = false
        phase = .idle
        refreshDeidentify()
    }
}
