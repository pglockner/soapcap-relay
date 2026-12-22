import AppKit
import SoapcapCapture
import SoapcapCore
import SoapcapDeidentify
import SoapcapNote
import SwiftUI

@MainActor
final class SessionModel: ObservableObject {
    enum Phase: Equatable {
        case idle, recording, paused, working(String), transcript, note, handoff, error(String), checks([Check])
    }

    /// The three steps of a session, as the bar across the window shows them.
    enum Stage: Int, CaseIterable { case record, transcript, note, handoff }

    nonisolated static let formats = ["soap", "dap", "birp"]
    /// How many lines the recording screen's live strip keeps.
    static let liveLimit = 12

    @Published var phase: Phase = .idle {
        didSet {
            modelTest.isBlocked = phase == .recording || phase == .paused
            deidentifyTest.isBlocked = modelTest.isBlocked
            switch phase {
            case .idle, .recording, .paused: stage = .record
            case .transcript: stage = .transcript
            case .note: stage = .note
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
    /// succeeded. Only then is saving it to a file offered, and a note
    /// drafted from it is de-identified in turn.
    @Published var transcriptIsDeidentified = false
    /// Whether de-identifying the transcript replaced any name.
    @Published var transcriptNamesFound = true
    @Published var note = ""
    /// The transcript once de-identified, and what has been taken out of it
    /// by hand since. Nil until then: there is nothing to hand off.
    @Published var removal: Removal?
    /// The side nothing was heard from, if there was one.
    @Published private(set) var silentSide: SpeakerRole?
    /// Where Copy and open takes the text.
    @Published var service = AIService.chatGPT
    /// Whether the note on hand was de-identified, and that step succeeded.
    @Published var noteIsDeidentified = false
    /// Whether de-identifying was asked for in this session, chosen or by
    /// default. From then on, whatever still has names in it says so.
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
    /// What stands under the transcript and under the note.
    @Published var notes = ScreenNotes()

    /// The transcript or the note: the one on screen, or being worked on.
    private var screen: Stage { stage == .note ? .note : .transcript }

    /// What stands under the transcript or the note, whichever is on screen:
    /// each says only what is so of itself. Under a de-identified transcript,
    /// it also says when no name was found in it. Under one that isn't, with
    /// no banner over it, it says when the model failed its check, which is
    /// why De-identify isn't offered.
    var notice: String {
        guard screen == .transcript else { return notes[.note] }
        return [notes[.transcript],
                noNamesFound ? "No names were found. If anyone was named in this session, the name is still in the transcript: read it through." : "",
                modelIsDamaged && !transcriptIsDeidentified && !deidentifyWanted ? ModelAvailability.damaged.trouble : ""]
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

    /// The banner over the transcript or the note, whichever is on screen.
    var warning: String { warning(on: screen) }

    /// Set while de-identifying was asked for and that text still has names
    /// in it, until it is de-identified or the session ends.
    func warning(on step: Stage) -> String {
        let undone = step == .note ? !note.isEmpty && !noteIsDeidentified : !transcriptIsDeidentified
        guard deidentifyWanted, undone else { return "" }
        return ["Not de-identified. This \(step == .note ? "note" : "transcript") still contains names and other identifying details.",
                modelTrouble.isEmpty ? deidentifyError : modelTrouble].filter { !$0.isEmpty }.joined(separator: "\n")
    }
    @Published var elapsed = 0      // seconds recorded; stands still while paused
    @Published var liveLines: [LiveLine] = []
    @Published var copied = false
    /// The steps the draft in flight has been through, the last of them still
    /// going, and how much the model has written in that one when it says.
    @Published var draftSteps: [String] = []
    @Published var draftTokens: Int?
    /// The format the note on hand was drafted in; the picker may have moved since.
    @Published private(set) var draftedFormat = ""
    /// The note model: whether it is working, and the memory in use meanwhile.
    let draftRun: DraftRun
    /// Trying the note model on the sample session, from Settings or the checks screen.
    let modelTest: ModelTest
    /// Trying the de-identification model on a made-up sentence, from the same places.
    let deidentifyTest: DeidentifyTest

    /// Whether something stands in the way of a session or its note, as of
    /// the last time the checks were gathered: when the app opened, or
    /// whenever Check was last chosen.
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
    private let readMemory: () -> MemoryStatus?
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
    /// Where the draft in flight was asked for, to go back to if it is stopped.
    private var draftedFrom: Stage = .transcript

    /// `pasteboard` is where Keep puts the note. Tests give one of their
    /// own: the real one belongs to whoever is at the Mac.
    init(pasteboard: NSPasteboard = .general,
         makeCapture: @escaping () -> Capturing = { CaptureSession() }, now: @escaping () -> Date = Date.init,
         settings: SessionSettings = SessionSettings(), drafting: Drafting? = nil,
         deidentifying: Deidentifying? = nil, setup: ModelSetup? = nil, launcher: Launcher = Launcher(),
         memory: @escaping () -> MemoryStatus? = MemoryStatus.current,
         fixer: Fixer = Fixer(), checks: (() async -> [Check])? = nil) {
        self.pasteboard = pasteboard
        self.makeCapture = makeCapture
        self.now = now
        self.settings = settings
        draftRun = DraftRun(drafting: drafting ?? ModelDrafting(settings: settings), memory: memory)
        modelTest = ModelTest(run: draftRun, settings: settings)
        self.deidentifying = deidentifying ?? ModelDeidentifying()
        self.setup = setup ?? .shared
        self.launcher = launcher
        deidentifyTest = DeidentifyTest(deidentifying: self.deidentifying)
        readMemory = memory
        checkup = Checkup(gather: checks ?? Checkup.everything(settings: settings, memory: memory), fixer: fixer)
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
    /// transcript on hand in which nothing was de-identified, and
    /// De-identify not chosen.
    private var wishFollowsSetting: Bool { !transcript.isEmpty && !transcriptIsDeidentified && !deidentifyChosen }

    /// Takes on a change to De-identify by default; call whenever the
    /// settings may have changed. While the session has a transcript in
    /// which nothing was de-identified, and De-identify wasn't chosen, the
    /// banner shows or goes as if the session had stopped with the setting
    /// as it is now. Nothing is run: a setting never starts work on a
    /// session's text. A change while de-identifying is taken on after it.
    func deidentifySettingChanged() {
        guard !deidentifyRunning, settings.deidentify != deidentifiesByDefault else { return }
        deidentifiesByDefault = settings.deidentify
        guard wishFollowsSetting else { return }
        deidentifyError = ""
        deidentifyWanted = deidentifiesByDefault && refreshDeidentify() != .notSetUp
    }

    /// Replaces identifying text, or keeps why it couldn't and returns nil:
    /// the session's text is kept, but never shown as if it had been checked.
    private func deidentified(_ text: String, kind: LabeledText.Kind) async -> Deidentified? {
        do { return try await deidentifying.deidentify(text, kind: kind) } catch {
            // A model whose files failed their check is not offered again,
            // and its state, which outlasts this attempt, says why.
            deidentifyError = error is ModelCheckError ? "" : error.localizedDescription
            refreshDeidentify()
            return nil
        }
    }

    func start() {
        guard phase == .idle else { return }
        modelTest.stop()        // a session has the Mac to itself
        notes = ScreenNotes(); copied = false; liveLines = []; stopwatch = Stopwatch(); elapsed = 0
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
        notes[.transcript] = Transcript.oneSidedNotice(segments, mic: labels.mic, system: labels.system) ?? ""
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

    /// Replaces names and other identifying details in whichever of the
    /// transcript and the note still has them, so that the two agree, then
    /// goes back to the screen it was chosen on. Done as the session stops
    /// when Settings says so, and otherwise when chosen from the transcript,
    /// or from a note that still has names in it.
    func deidentify(chosen: Bool = true) {
        let noteUndone = !note.isEmpty && !noteIsDeidentified
        guard phase == .transcript || phase == .note, canDeidentify, !transcriptIsDeidentified || noteUndone else { return }
        let gen = generation, back: Stage = phase == .note ? .note : .transcript
        deidentifyWanted = true
        if chosen { deidentifyChosen = true }
        deidentifyError = ""
        deidentifyRunning = true
        phase = .working(transcriptIsDeidentified ? "De-identifying the note…" : "De-identifying the transcript…")
        Task {
            // A change to the setting meanwhile is taken on once this is done.
            defer { if gen == generation { deidentifyRunning = false; deidentifySettingChanged() } }
            if !transcriptIsDeidentified {
                let d = await deidentified(transcript, kind: .transcript)
                guard gen == generation else { return }
                guard let d else { return show(back) }
                transcript = d.text
                transcriptIsDeidentified = true
                transcriptNamesFound = d.namesFound
                notes.tell("Transcript: \(d.summary)", on: .transcript)
            }
            if !note.isEmpty, !noteIsDeidentified {
                phase = .working("De-identifying the note…")
                let n = await deidentified(note, kind: .note)
                guard gen == generation else { return }
                if let n {
                    // A note kept with its names in it is not the one here now.
                    if n.text != note { note = n.text; copied = false }
                    noteIsDeidentified = true
                    notes.tell("Note: \(n.summary)", on: .note)
                }
            }
            show(back)
        }
    }

    /// The transcript as a text file, for Save transcript. Whether names
    /// were found is passed on here, not left to the file's default.
    var transcriptFile: TranscriptFile {
        TranscriptFile(transcript: transcript, times: lineTimes, pauses: pauses,
                       about: SessionLine.line(minutes: elapsed / 60, type: settings.sessionType),
                       noNamesFound: noNamesFound)
    }

    /// A note for a Mac with too little memory for the chosen model, or nil.
    /// Read afresh each time it is asked.
    var memoryAdvice: String? {
        ModelCatalog.memoryAdvice(for: settings.noteModel, memory: readMemory())
    }

    /// Drafts with the chosen model. Another model than the one loaded is
    /// loaded in its place.
    func draft() {
        guard let noteFormat = NoteFormat(rawValue: format) else { return }
        let gen = generation
        draftedFrom = stage == .note ? .note : .transcript
        stage = .note
        draftSteps = []; draftTokens = nil
        phase = .working("Drafting a \(format.uppercased()) note…")
        Task {
            let drafted: DraftedNote
            do {
                // Nil when the draft was stopped; stopDraft() has the screen.
                guard let done = try await draftRun.draft(format: noteFormat, transcript: transcript, minutes: elapsed / 60,
                                                          systemLabel: labels.system, progress: { progress in
                    Task { @MainActor in self.show(progress, generation: gen) }
                }), gen == generation else { return }
                drafted = done
            } catch {
                if gen == generation { phase = .error("Note drafting failed.\n\n\(error.localizedDescription)") }
                return
            }
            note = drafted.text
            noteIsDeidentified = false
            draftedFormat = noteFormat.rawValue
            var notices = drafted.warnings
            // Not with a model that has gone since: the note's banner says so.
            if transcriptIsDeidentified, refreshDeidentify() == .ready {
                phase = .working("De-identifying the note…")
                let d = await deidentified(note, kind: .note)
                guard gen == generation else { return }
                if let d { note = d.text; noteIsDeidentified = true; notices.append("Note: \(d.summary)") }
            }
            notes[.note] = notices.joined(separator: "\n")
            copied = false
            phase = .note
        }
    }

    /// Gives up on the draft in flight and frees the model's memory, then
    /// goes back to the transcript (or to the note being drafted again).
    /// The screen waits for the model to go, so that another draft can't
    /// start while the first one's model is still shutting down.
    func stopDraft() {
        guard draftRun.isRunning, !modelTest.isRunning else { return }
        generation += 1
        let gen = generation, back = draftedFrom
        let stopping = draftRun.stop()
        phase = .working("Stopping…")
        Task {
            await stopping.value
            if gen == generation { show(back) }
        }
    }

    /// Progress arrives from the drafter's own thread, possibly after the
    /// draft is over; only a draft still in flight may change the screen.
    private func show(_ progress: DraftProgress, generation gen: Int) {
        guard draftRun.isRunning, gen == generation else { return }
        if draftSteps.last != progress.title { draftSteps.append(progress.title) }
        draftTokens = progress.tokens
        phase = .working(progress.title)
    }

    /// Whether there is a note that hasn't been kept. Drafting again would
    /// put another in its place, and no two drafts come out the same.
    var hasUnkeptNote: Bool { !note.isEmpty && !copied }

    /// Whether leaving the session now would lose something: its transcript,
    /// and its note if it has one, until a note has been kept.
    var hasUnkeptWork: Bool { !(transcript.isEmpty && note.isEmpty) && !copied }

    /// Whether the checks can be opened: not while a session is being
    /// transcribed or something is in progress, since they take the screen.
    var canCheck: Bool {
        switch phase {
        case .recording, .paused, .working: false
        default: true
        }
    }

    /// Whether a step in the bar can be clicked: the transcript once there
    /// is a note, and back to the note from there. Recording can't be gone
    /// back to.
    func canGo(to step: Stage) -> Bool {
        switch (step, phase) {
        case (.transcript, .note): true
        case (.note, .transcript): !note.isEmpty
        default: false
        }
    }

    func go(to step: Stage) {
        if canGo(to: step) { show(step) }
    }

    /// Leaves an error or the checks for the session as it stood: its note
    /// or transcript if it has one, or else a fresh start. A draft that
    /// fails must not cost the transcript.
    func back() {
        guard !transcript.isEmpty else { return newSession() }
        show(stage == .note && !note.isEmpty ? .note : .transcript)
    }

    /// Puts the transcript or the note on screen, with what stands under it.
    private func show(_ step: Stage) {
        phase = step == .note ? .note : .transcript
    }

    func keep() {
        let pb = pasteboard
        pb.clearContents()
        pb.setString(note, forType: .string)
        // Convention (nspasteboard.org) asking clipboard managers not to record this.
        pb.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        copied = true
    }

    /// The exact text to hand over, in the chosen format. Nil until the
    /// transcript is de-identified.
    var handoffText: HandoffText? { nil }

    /// Writes the hand-off text to the file the clinician chose: the one way
    /// anything of a session gets onto the disk.
    func save(to url: URL) throws {}

    /// Reports what this app can do: its own permissions and speech
    /// recognition, the note model, and de-identification.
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
        draftRun.stop()
        liveLines = []; transcript = ""; lineTimes = []; pauses = []; note = ""; notes = ScreenNotes(); copied = false
        transcriptIsDeidentified = false; transcriptNamesFound = true; noteIsDeidentified = false; deidentifyWanted = false; deidentifyError = ""
        deidentifyChosen = false; deidentifyRunning = false
        phase = .idle
        refreshDeidentify()
    }
}
