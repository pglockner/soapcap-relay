import AppKit
import Combine
import SoapcapCapture
import SoapcapCore
import SoapcapDeidentify
import SoapcapNote
import SwiftUI

/// The screen, and the session on it: the one being heard, or one of the
/// recent ones that is open. Closing a session keeps it; `RecentSessions` has
/// it until it is deleted.
@MainActor
final class SessionModel: ObservableObject {
    enum Phase: Equatable {
        case idle, recent, starting, recording, paused, working(String), transcript, handoff, error(String), checks([Check])

        /// After Stop, until all that was heard is transcribed.
        static let finishing = working("Finishing transcription…")
    }

    /// The three steps of a session, as the bar across the window shows them.
    enum Stage: Int, CaseIterable { case record, transcript, handoff }

    /// The choice that hands over the transcript with no prompt around it.
    nonisolated static let noPrompt = "none"
    /// What can be chosen on Hand off: a note format, or none.
    nonisolated static let formats = NoteFormat.allCases.map(\.rawValue) + [noPrompt]

    @Published var phase: Phase = .idle {
        didSet {
            deidentifyTest.isBlocked = [.starting, .recording, .paused, .finishing].contains(phase)
            switch phase {
            case .idle, .recent, .starting, .recording, .paused: stage = .record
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
    /// The sessions that have stopped.
    let recent: RecentSessions
    /// The session being heard or transcribed.
    @Published private(set) var recording: Recording? {
        didSet { recordingWatch = recording?.objectWillChange.sink { [weak self] in self?.objectWillChange.send() } }
    }
    /// The one that is open, if one is. None is while another is heard.
    var session: KeptSession? { recent.open }
    /// The one stopped since the last Start, which the screens between
    /// sessions say is safe.
    @Published private(set) var lastStopped: UUID?
    /// The open transcript once de-identified, and what is being taken out of
    /// it by hand. Nil until then: there is nothing to hand off. What Undo
    /// needs is here alone, and goes as the session is left.
    @Published var removal: Removal? {
        didSet {
            guard let id = session?.id, let now = removal?.transcript, now != session?.transcript else { return }
            // A copy of the text as it was, before something was taken out or
            // put back, mustn't be left to paste.
            if copied?.session == id { clearClipboard() }
            let isUndo = oldValue.map { (removal?.removedCount ?? 0) < $0.removedCount } ?? false
            recent.change(id, to: now, takingOut: !isUndo)
        }
    }
    /// The open transcript as it stands: de-identified once it has been, and
    /// until then as it was heard.
    var transcript: String { removal?.transcript.text ?? session?.heard ?? "" }
    /// When each line of the transcript began, in seconds of the session heard.
    var lineTimes: [Int] { session?.details.lineTimes ?? [] }
    /// Each pause in the session: where it fell and how long it lasted.
    var pauses: [SessionPause] { recording?.pauses ?? session?.details.pauses ?? [] }
    /// The side nothing was heard from, if there was one.
    var silentSide: SpeakerRole? { session?.details.silentSide }
    /// Seconds heard, of the session being heard or the one that is open.
    var elapsed: Int { recording?.elapsed ?? session?.details.seconds ?? 0 }
    var liveLines: [LiveLine] { recording?.liveLines ?? [] }
    /// Whether the screen still tells those in the room that they can begin.
    var canBegin: Bool { phase == .recording && recording?.isNew == true }
    /// Where Copy and open takes the text.
    @Published var service: AIService { didSet { settings.service = service } }
    /// What Relay last put on the clipboard, while it may still be there.
    @Published private(set) var copied: Copied?
    /// Says that Relay's text has been taken off the clipboard.
    @Published private(set) var cleared = false

    /// Whether the open transcript has been copied or saved as it stands, in
    /// whichever format.
    var isHandedOff: Bool { session?.details.handedOff != nil }

    /// Whether de-identifying can be done, as of the last look.
    var availability: ModelAvailability { recent.availability }

    /// Whether the open transcript still waits for its names to be removed.
    var isRemovingNames: Bool { session.map { recent.state(of: $0) == .removingNames } ?? false }

    /// Why the transcript on hand can't be handed off, and the button that
    /// puts it right if one can. Nil once it has been de-identified.
    var blocked: (why: String, fix: String?)? { session.flatMap(recent.blocked) }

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
        [session?.details.oneSidedNotice ?? "",
         noNamesFound ? "No names were found. If anyone was named in this session, the name is still in the transcript: read it through." : "",
         cleared ? Self.clearedNotice : ""]
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// A copy of the hand-off text, as it was put on the clipboard.
    struct Copied {
        let text: String
        /// The session it is of, and where it was meant for.
        let session: UUID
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
    /// Trying the de-identification model, from Settings or the checks screen.
    let deidentifyTest: DeidentifyTest

    /// Whether something stands in the way of a session, as of the last time
    /// the checks were gathered: when the app opened, or whenever Check was
    /// last chosen.
    @Published var needsAttention = false
    private var hasLookedOver = false
    let settings: SessionSettings
    private let pasteboard: NSPasteboard
    private let makeCapture: () -> Capturing
    private let now: () -> Date
    /// Has VoiceOver say something.
    private let announce: (String) -> Void
    private let checkup: Checkup
    private let deidentifying: Deidentifying
    /// The de-identification model on this Mac, and downloading it.
    let setup: ModelSetup
    private let launcher: Launcher
    /// A recording that was given up and hasn't ended yet. The next one
    /// waits for it: two never listen at once.
    private var ending: Task<Void, Never>?
    /// How many looks at the checks have been begun, to tell which is the latest.
    private var looks = 0
    private var setupWatch: AnyCancellable?, recentWatch: AnyCancellable?, recordingWatch: AnyCancellable?

    /// `pasteboard` is where the hand-off text is copied. Tests give one of
    /// their own: the real one belongs to whoever is at the Mac. `files` is
    /// where sessions are kept. Without any they are in memory only, so that
    /// forgetting to stand in for the real ones reaches nothing.
    init(pasteboard: NSPasteboard = .general,
         makeCapture: @escaping () -> Capturing = { CaptureSession() }, now: @escaping () -> Date = Date.init,
         settings: SessionSettings = SessionSettings(),
         deidentifying: Deidentifying? = nil, setup: ModelSetup? = nil, launcher: Launcher = Launcher(),
         fixer: Fixer = Fixer(), files: SealedFiles? = nil, lookEvery: TimeInterval = 60, announce: @escaping (String) -> Void = SessionModel.voiceOver,
         checks: (() async -> [Check])? = nil) {
        self.pasteboard = pasteboard
        self.makeCapture = makeCapture
        self.now = now
        self.announce = announce
        self.settings = settings
        self.deidentifying = deidentifying ?? ModelDeidentifying()
        self.setup = setup ?? .shared
        self.launcher = launcher
        deidentifyTest = DeidentifyTest(deidentifying: self.deidentifying)
        recent = RecentSessions(files: files, deidentifying: self.deidentifying, settings: settings, now: now, lookEvery: lookEvery)
        checkup = Checkup(gather: checks ?? Checkup.everything(settings: settings, setup: self.setup), fixer: fixer)
        format = settings.format
        service = settings.service
        recentWatch = recent.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        recent.namesAreOut = { [weak self] in self?.namesAreOut(of: $0) }
        recent.wasDeleted = { [weak self] in self?.wasDeleted($0) }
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
    func refreshDeidentify() { recent.lookAtModel() }

    private func namesAreOut(of id: UUID) {
        if session?.id == id { removal = session?.transcript.map(Removal.init) }
    }

    /// The banner's button, for the open one.
    func fixDeidentify() {
        session.map { fix($0.id) }
    }

    /// Has another go at the names of a session, open or not.
    func tryAgain(_ id: UUID) { recent.tryAgain(id) }

    /// The button beside a session whose names are still in it: runs the
    /// model again, or downloads it.
    func fix(_ id: UUID) {
        if availability == .ready { tryAgain(id) } else { setup.install() }
    }

    // MARK: recording

    /// Whether a session can be started: from the Ready screen, or straight
    /// from the last one's transcript or the list of them.
    var canStart: Bool {
        switch phase {
        case .idle, .transcript, .handoff, .recent: true
        default: false
        }
    }

    /// Leaves the transcript that is open, if one is, and listens as soon as
    /// both sides are up. Until then the screen says to wait.
    func start() {
        guard canStart else { return }
        leave()
        stage = .record
        lastStopped = nil
        phase = .starting
        let times = StartTimes()
        announce("Wait to begin")
        let recording = Recording(capture: makeCapture(), mic: settings.micLabel, system: settings.systemLabel, now: now)
        self.recording = recording
        let echoCancellation = settings.echoCancellation, last = ending
        Task {
            await last?.value
            times.mark("last session over")
            recording.waitsFor = .speechModel
            let locale = await settings.transcriptionLocale()
            guard self.recording === recording else { return }
            do {
                try await times.during { try await recording.start(locale: locale, echoCancellation: echoCancellation) }
                guard self.recording === recording else { return }
                // In this order: nothing is taken in before the screen says so.
                phase = .recording
                recording.begin()
                times.mark("begun")
                announce("You can begin")
            } catch where self.recording === recording {
                self.recording = nil
                phase = .error(error.localizedDescription)
            } catch {}
        }
    }

    /// Gives up a session that hasn't begun. The screen is back at once,
    /// whatever macOS is still busy with.
    func cancelStart() {
        guard phase == .starting else { return }
        newSession()
    }

    nonisolated static func voiceOver(_ words: String) {
        var words = AttributedString(words)
        words.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(words).post()
    }

    func tick() { recording?.tick() }

    /// Nothing is heard while paused, and the clock stands still.
    func pause() {
        guard phase == .recording else { return }
        recording?.pause()
        phase = .paused
    }

    func resume() {
        guard phase == .paused else { return }
        recording?.resume()
        phase = .recording
    }

    func stop() {
        guard phase == .recording || phase == .paused, let recording else { return }
        phase = .finishing
        let heard = recording.stop()
        Task {
            let segments = await heard.value
            guard self.recording === recording else { return }
            self.recording = nil
            keep(segments, mic: recording.mic, system: recording.system, unfinished: recording.unfinished,
                 KeptSession.Details(began: recording.began, stopped: recording.stopped, seconds: recording.elapsed, pauses: recording.pauses))
        }
    }

    /// Takes up a session heard some other time, at the point where Stop
    /// hands one over. Only from a fresh start.
    func takeUp(_ segments: [Segment], mic: String, system: String, seconds: Int) {
        guard phase == .idle else { return }
        keep(segments, mic: mic, system: system,
             KeptSession.Details(began: now() - TimeInterval(seconds), stopped: now(), seconds: seconds))
    }

    /// Makes what was heard a session of its own, and opens it. Its names are
    /// removed in the background.
    private func keep(_ segments: [Segment], mic: String, system: String, unfinished: [String] = [], _ details: KeptSession.Details) {
        let turns = Transcript.turns(segments, mic: mic, system: system)
        let heard = Transcript.render(turns)
        guard !heard.isEmpty else {
            phase = .error(!unfinished.isEmpty ? "The session couldn’t be transcribed.\n\nmacOS’s speech recognition stopped answering before it gave any words." :
                "No speech was captured.\n\nUse Check permissions to see whether Relay can use the microphone and hear the call.")
            return
        }
        var details = details
        details.lineTimes = turns.map { Int($0.start) }
        let spoke = Set(turns.map(\.speaker))
        details.silentSide = [system, mic].first { !spoke.contains($0) }.flatMap(SpeakerRole.init)
        details.oneSidedNotice = Transcript.oneSidedNotice(segments, mic: mic, system: system)
            ?? (details.silentSide == nil ? "" : "Heard the other party (\(system)) but nothing from your side (\(mic)). "
                    + "Use Check to see whether Relay can use the microphone.")
        if !unfinished.isEmpty {
            // Instead of the silent side's notice: it isn't the microphone's or the call's fault.
            let sides = unfinished.map { $0 == mic ? "your side (\(mic))" : "the other party’s side (\(system))" }
            details.oneSidedNotice = "Relay couldn’t finish transcribing \(sides.joined(separator: " and ")): macOS’s speech recognition stopped answering. "
                + "Some of what was said there may be missing."
        }
        let session = KeptSession(details: details, heard: heard)
        lastStopped = session.id
        show(session)
    }

    private func show(_ session: KeptSession) {
        recent.add(session)
        bringUp(session.id)
    }

    /// Takes in a transcript that has been de-identified, and opens it.
    func show(_ transcript: DeidentifiedTranscript, seconds: Int = 0, lineTimes: [Int] = [], pauses: [SessionPause] = []) {
        show(KeptSession(details: .init(began: now() - TimeInterval(seconds), stopped: now(), seconds: seconds, lineTimes: lineTimes, pauses: pauses),
                         transcript: transcript))
    }

    // MARK: recent sessions

    /// Whether an earlier transcript can be opened: not while a session is
    /// heard or transcribed, or something else is in progress.
    var canOpen: Bool {
        if case .working = phase { return false }
        return recording == nil
    }

    /// Brings up the list of recent transcripts, keeping what was open.
    func showRecent() {
        guard canOpen else { return }
        leave()
        phase = .recent
        refreshDeidentify()
    }

    /// The model's clock, which the words about when things go are told by.
    var time: Date { now() }

    /// Opens a recent session at its transcript, in place of what is there.
    func open(_ id: UUID) {
        guard canOpen, recent[id] != nil else { return }
        leave()
        bringUp(id)
    }

    private func bringUp(_ id: UUID) {
        recent.open(id)
        removal = session?.transcript.map(Removal.init)
        phase = session == nil ? .idle : .transcript
    }

    /// Closes the open transcript, which stays among the recent ones. What
    /// was copied from it stays on the clipboard.
    private func leave() {
        removal = nil
        cleared = false
        recent.close()
    }

    /// Deletes a session for good. Whoever calls this has asked.
    func delete(_ id: UUID) { recent.delete(id) }

    /// By hand or by a limit: what was copied from it goes too.
    private func wasDeleted(_ id: UUID) {
        if copied?.session == id { clearClipboard() }
        // The open one is only ever deleted by hand.
        guard session == nil, removal != nil || phase == .transcript || phase == .handoff else { return }
        removal = nil
        cleared = false
        phase = .idle
    }

    /// Whether the app going now would lose something: a session still being
    /// heard or transcribed, or one that isn't on the disk.
    var wouldLoseSession: Bool { hasHeard || !recent.unsaved.isEmpty }

    /// Whether there is a recording with something in it to lose. Until it
    /// says "You can begin" nothing is taken in.
    var hasHeard: Bool { recording != nil && phase != .starting }

    /// Whether the checks can be opened: not while a session is being
    /// transcribed or something is in progress, since they take the screen.
    var canCheck: Bool {
        switch phase {
        case .starting, .recording, .paused, .working: false
        default: true
        }
    }

    /// Whether a step in the bar can be clicked: back to the Ready screen
    /// from what a stopped session leads to, and back to the transcript from
    /// Hand off. A recording can't be gone back into.
    func canGo(to step: Stage) -> Bool {
        switch step {
        case .record: phase == .transcript || phase == .handoff || phase == .recent
        case .transcript: phase == .handoff
        case .handoff: phase == .transcript && removal != nil
        }
    }

    func go(to step: Stage) {
        guard canGo(to: step) else { return }
        if step == .record { return newSession() }
        // Nothing stays picked behind the next screen.
        if step == .handoff { removal?.cancel() }
        phase = step == .handoff ? .handoff : .transcript
    }

    /// Leaves an error or the checks for the session as it stood: its
    /// transcript if it has one, or else a fresh start.
    func back() {
        guard session != nil else { return newSession() }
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
    /// anything of a session gets onto the disk to be read.
    func save(to url: URL) throws {
        guard let text = handoffText?.text, let session else { throw CocoaError(.fileWriteUnknown) }
        try Data(text.utf8).write(to: url, options: .atomic)
        recent.wasHandedOff(session.id)
    }

    /// Whether the clinician has still to say that their account with the
    /// chosen service is covered. Copy only goes to no service.
    var mustAskAboutAccount: Bool { service != .copyOnly && !settings.isAccountCovered(service) }

    /// Their answer that it is, which is remembered.
    func accountIsCovered() { settings.accountCovered(service) }

    /// Copies the hand-off text and brings up the chosen service, to paste it
    /// into. Does nothing until the question about the account is answered.
    func handOff() {
        guard !mustAskAboutAccount, let text = handoffText?.text, let session else { return }
        // For this Mac only, so not for Universal Clipboard, and marked so
        // that clipboard managers don't keep it.
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        guard pasteboard.writeObjects([item]) else { return }
        copied = Copied(text: text, session: session.id, to: service, change: pasteboard.changeCount)
        cleared = false
        recent.wasHandedOff(session.id)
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

    /// Back to the Ready screen. A transcript that was open is kept; a
    /// session still being heard is given up.
    func newSession() {
        giveUpRecording()
        leave()
        phase = .idle
        refreshDeidentify()
    }

    private func giveUpRecording() {
        guard let recording else { return }
        self.recording = nil
        let hadBegun = recording.waitsFor == nil
        let last = ending, heard = recording.stop()
        // One that hasn't listened isn't waited for, and never will listen:
        // macOS may stay busy with it, and the next start would hang too.
        guard hadBegun else { return }
        ending = Task {
            await last?.value
            _ = await heard.value
        }
    }

    /// Ends everything for good, as Relay is uninstalled: nothing is written
    /// or asked about after this, whatever was still being done.
    func endEverything() {
        giveUpRecording()
        clearClipboard()
        removal = nil
        recent.end()
        phase = .idle
    }
}
