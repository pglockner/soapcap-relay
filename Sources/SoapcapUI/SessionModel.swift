import AppKit
import Combine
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

    /// The choice that hands over the transcript with no prompt around it.
    nonisolated static let noPrompt = "none"
    /// What can be chosen on Hand off: a note format, or none.
    nonisolated static let formats = NoteFormat.allCases.map(\.rawValue) + [noPrompt]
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
    /// What was heard, held only until de-identifying has been over it.
    @Published var heard = ""
    /// The transcript once de-identified, and what has been taken out of it
    /// by hand since. Nil until then: there is nothing to hand off.
    @Published var removal: Removal? {
        // A copy of the text as it was, before something was taken out or put
        // back, mustn't be left to paste.
        didSet {
            if let copied, copied.transcript != removal?.transcript.text { clearClipboard() }
        }
    }
    /// The transcript as it stands: de-identified once it has been, and
    /// until then as it was heard.
    var transcript: String { removal?.transcript.text ?? heard }
    /// When each line of the transcript began, in seconds of the session heard.
    @Published var lineTimes: [Int] = []
    /// Each pause in the session: where it fell and how long it lasted.
    @Published var pauses: [SessionPause] = []
    /// Whether de-identifying can be done, as of the last look.
    @Published private(set) var availability = ModelAvailability.ready
    /// Why the last attempt at de-identifying failed.
    @Published var deidentifyError = ""
    /// The side nothing was heard from, if there was one.
    @Published private(set) var silentSide: SpeakerRole?
    /// Says that one side was never heard, if so.
    @Published var oneSidedNotice = ""
    /// Where Copy and open takes the text.
    @Published var service: AIService { didSet { settings.service = service } }
    /// What Relay last put on the clipboard, while it may still be there.
    @Published private(set) var copied: Copied?
    /// Says that Relay's text has been taken off the clipboard.
    @Published private(set) var cleared = false
    /// The hand-off texts that have been copied or saved.
    @Published private(set) var handedOff: Set<String> = []

    /// Why the transcript on hand can't be handed off, and the button that
    /// puts it right if one can. Nil once it has been de-identified.
    var blocked: (why: String, fix: String?)? {
        guard removal == nil else { return nil }
        let (why, fix) = switch availability {
        case .ready: (deidentifyError, Optional("Try again"))
        case .unready(let why, let fix): (why, fix)
        }
        return ("Not de-identified, so it can't be handed off. \(why)", fix)
    }

    /// What the model replaced and what has been removed since, under a
    /// de-identified transcript.
    var summary: String? {
        guard let removal else { return nil }
        let replaced = removal.transcript.summary, removed = removal.removedCount
        return "\(replaced.prefix(1).uppercased())\(replaced.dropFirst())\(removed > 0 ? ", and \(removed) more by you" : ""). "
            + "Best effort: read it through before you hand it off."
    }

    /// A de-identified transcript long enough that having no names in it is
    /// unlikely, in which none was found: one may have been missed.
    var noNamesFound: Bool {
        guard let transcript = removal?.transcript else { return false }
        return !transcript.namesFound && Self.words(transcript.text) >= Transcript.shortWords
    }

    /// What to take care over, under the transcript.
    var notice: String {
        [oneSidedNotice,
         noNamesFound ? "No names were found. If anyone was named in this session, the name is still in the transcript: read it through." : "",
         cleared ? Self.clearedNotice : ""]
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// A copy of the hand-off text, as it was put on the clipboard.
    struct Copied {
        let text: String
        /// The transcript it holds, and where it was meant for.
        let transcript: String
        let to: AIService
        /// The clipboard's count of changes once it was on it.
        let change: Int
    }

    static let clearedNotice = "Clipboard cleared."

    /// Whether what Relay copied is still on the clipboard. Told by the count
    /// of changes, not by reading it: macOS asks the person before an app
    /// reads what another app put there.
    private var copyIsThere: Bool { copied?.change == pasteboard.changeCount }

    /// Forgets the copy once something else has been copied over it.
    func lookAtClipboard() {
        if copied != nil, !copyIsThere { copied = nil }
    }

    /// The words said, speaker labels aside. Times are kept apart from the
    /// transcript, so none are counted.
    static func words(_ transcript: String) -> Int {
        LabeledText(transcript, kind: .transcript).body.split(whereSeparator: \.isWhitespace).count
    }
    @Published var elapsed = 0      // seconds recorded; stands still while paused
    @Published var liveLines: [LiveLine] = []
    /// Trying the de-identification model, from Settings or the checks screen.
    let deidentifyTest: DeidentifyTest

    /// Whether something stands in the way of a session, as of the last time
    /// the checks were gathered: when the app opened, or whenever Check was
    /// last chosen.
    @Published var needsAttention = false
    private var hasLookedOver = false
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
    /// How many looks at the checks have been begun, to tell which is the latest.
    private var looks = 0
    private var setupWatch: AnyCancellable?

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
        checkup = Checkup(gather: checks ?? Checkup.everything(settings: settings, setup: self.setup), fixer: fixer)
        format = settings.format
        service = settings.service
        refreshDeidentify()
        // Downloaded, removed or found faulty. After the hop, since this
        // fires before the change.
        setupWatch = self.setup.$state.dropFirst().sink { [weak self] _ in
            Task { @MainActor in self?.modelChanged() }
        }
    }

    private func modelChanged() {
        refreshDeidentify()
        // The checks screen shows what was found: it is out of date.
        if case .checks = phase, setup.state == .ready { diagnose() }
    }

    /// Looks at the model again. A transcript that was waiting for it is
    /// de-identified as soon as it can be.
    func refreshDeidentify() {
        availability = deidentifying.refresh()
        if deidentifyError.isEmpty { deidentify() }
    }

    /// Replaces names and other identifying details in the transcript. Run
    /// for every session: as it stops, or once a missing model has arrived.
    /// One that can't be done leaves the transcript as it was heard.
    func deidentify() {
        guard phase == .transcript, removal == nil, availability == .ready else { return }
        let gen = generation, text = heard
        deidentifyError = ""
        phase = .working("De-identifying the transcript…")
        Task {
            do {
                let done = try await deidentifying.transcript(text)
                guard gen == generation else { return }
                removal = Removal(done)
                heard = ""
            } catch {
                guard gen == generation else { return }
                // A model whose files failed their check says so itself.
                if !(error is ModelCheckError) {
                    deidentifyError = "The de-identification model couldn't be run. \(error.localizedDescription)"
                }
                refreshDeidentify()
            }
            phase = .transcript
        }
    }

    /// The banner's button: runs the model again, or downloads it.
    func fixDeidentify() {
        if availability == .ready { deidentify() } else { setup.install() }
    }

    func start() {
        guard phase == .idle else { return }
        liveLines = []; stopwatch = Stopwatch(); elapsed = 0
        phase = .working("Starting…")
        labels = (settings.micLabel, settings.systemLabel)
        let echoCancellation = settings.echoCancellation
        let capture = makeCapture()
        self.capture = capture
        let gen = generation
        Task {
            do {
                try await capture.start(micLabel: labels.mic, systemLabel: labels.system,
                                        locale: await settings.transcriptionLocale(),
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

    /// Takes up a session heard some other time, at the point where Stop
    /// hands one over. Only from a fresh start.
    func takeUp(_ segments: [Segment], mic: String, system: String, seconds: Int) {
        guard phase == .idle else { return }
        labels = (mic, system)
        elapsed = seconds
        finalize(segments)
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
        heard = Transcript.render(turns)
        lineTimes = turns.map { Int($0.start) }
        guard !heard.isEmpty else {
            phase = .error("No speech was captured.\n\nUse Check permissions to see whether Relay can use the microphone and hear the call.")
            return
        }
        let spoke = Set(turns.map(\.speaker))
        silentSide = [labels.system, labels.mic].first { !spoke.contains($0) }.flatMap(SpeakerRole.init)
        oneSidedNotice = Transcript.oneSidedNotice(segments, mic: labels.mic, system: labels.system)
            ?? (silentSide == nil ? "" : "Heard the other party (\(labels.system)) but nothing from your side (\(labels.mic)). "
                    + "Use Check to see whether Relay can use the microphone.")
        phase = .transcript
        refreshDeidentify()
    }

    /// Whether there is a transcript that hasn't been copied or saved as it
    /// stands.
    var hasUnkeptWork: Bool {
        guard let text = handoffText?.text else { return !transcript.isEmpty }
        return !handedOff.contains(text)
    }

    /// Whether the app going now would lose something: that, or a session
    /// still being heard or transcribed.
    var wouldLoseSession: Bool { capture != nil || hasUnkeptWork }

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
        switch step {
        case .record: false
        case .transcript: phase == .handoff
        case .handoff: phase == .transcript && removal != nil
        }
    }

    func go(to step: Stage) {
        guard canGo(to: step) else { return }
        // Nothing stays picked behind the next screen.
        if step == .handoff { removal?.cancel() }
        phase = step == .handoff ? .handoff : .transcript
    }

    /// Leaves an error or the checks for the session as it stood: its
    /// transcript if it has one, or else a fresh start.
    func back() {
        guard !transcript.isEmpty else { return newSession() }
        phase = stage == .handoff ? .handoff : .transcript
        refreshDeidentify()
    }

    /// The exact text to hand over, in the chosen format. Nil until the
    /// transcript is de-identified.
    var handoffText: HandoffText? {
        removal.map { HandoffText(format: NoteFormat(rawValue: format), transcript: $0.transcript,
                                  minutes: elapsed / 60, silent: silentSide) }
    }

    /// Writes the hand-off text to the file the clinician chose: the one way
    /// anything of a session gets onto the disk.
    func save(to url: URL) throws {
        guard let text = handoffText?.text else { throw CocoaError(.fileWriteUnknown) }
        try Data(text.utf8).write(to: url, options: .atomic)
        handedOff.insert(text)
    }

    /// Whether the clinician has still to say that their account with the
    /// chosen service is covered. Copy only goes to no service.
    var mustAskAboutAccount: Bool { service != .copyOnly && !settings.isAccountCovered(service) }

    /// Their answer that it is, which is remembered.
    func accountIsCovered() { settings.accountCovered(service) }

    /// Copies the hand-off text and brings up the chosen service, to paste it
    /// into. Does nothing until the question about the account is answered.
    func handOff() {
        guard !mustAskAboutAccount, let text = handoffText?.text, let removal else { return }
        // For this Mac only, so not for Universal Clipboard, and marked so
        // that clipboard managers don't keep it.
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        guard pasteboard.writeObjects([item]) else { return }
        copied = Copied(text: text, transcript: removal.transcript.text, to: service, change: pasteboard.changeCount)
        cleared = false
        handedOff.insert(text)
        service.open(with: launcher)
    }

    /// Takes Relay's text off the clipboard. Whatever has been copied since
    /// is someone else's, and stays.
    func clearClipboard() {
        if copyIsThere {
            pasteboard.clearContents()
            cleared = true
        }
        copied = nil
    }

    /// Reports what this app can do: its own permissions and speech
    /// recognition, and de-identification. The screen is the checks' from this
    /// call on, so nothing can begin while they are gathered.
    func diagnose() {
        phase = .working("Checking…")
        look()
    }

    /// Looks the Mac over. Only the latest look counts, since what an earlier
    /// one saw may have been put right while it was still looking: one that
    /// has been overtaken comes back nil. It is counted here, in the call, so
    /// that an earlier one coming back from now on is overtaken already.
    /// Whoever began it, the latest is what a screen that says "Checking…"
    /// shows.
    @discardableResult
    private func look() -> Task<[Check]?, Never> {
        looks += 1
        let mine = looks
        return Task {
            let checks = await checkup.gather()
            guard mine == looks else { return nil }
            needsAttention = checks.needAttention
            if phase == .working("Checking…") { phase = .checks(checks) }
            return checks
        }
    }

    typealias Fixer = Checkup.Fixer

    /// Looks the Mac over as the app opens. On a first launch, or after a
    /// permission or the model went, the checks screen is the place to start.
    /// Anything else in the way is left for the Ready screen to point at.
    /// Once only: a window that comes back shows the screen it was on.
    func setUpIfNeeded() {
        guard !hasLookedOver else { return }
        hasLookedOver = true
        let first = look()
        Task {
            if let checks = await first.value, checks.needSetUp, phase == .idle { phase = .checks(checks) }
        }
    }

    /// Does what a button on the checks screen stands for, then checks again
    /// where the answer changes what the screen says.
    func perform(_ action: Check.Fix.Action) {
        if action == .downloadModel { return setup.install() }
        checkup.perform(action) { [weak self] in self?.checkAgain() }
    }

    /// Once something has been done about a check. That may be long after:
    /// macOS takes its time to ask, and so may the person, who may have gone
    /// back and begun. So the checks never come up over a session.
    private func checkAgain() {
        switch phase {
        case .idle, .checks: diagnose()
        default: look()
        }
    }

    func newSession() {
        generation += 1
        timer?.invalidate(); timer = nil
        stopwatch = Stopwatch()
        if let capture { Task { _ = await capture.stop() } }
        capture = nil
        liveLines = []; heard = ""; removal = nil; lineTimes = []; pauses = []
        silentSide = nil; oneSidedNotice = ""; deidentifyError = ""
        clearClipboard()
        cleared = false
        handedOff = []
        phase = .idle
        refreshDeidentify()
    }
}
