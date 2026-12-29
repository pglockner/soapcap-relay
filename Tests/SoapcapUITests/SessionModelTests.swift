import SoapcapCapture
import SoapcapCore
import SoapcapDeidentify
import os
import XCTest
@testable import SoapcapUI

@MainActor
final class SessionModelTests: XCTestCase {
    private var dir: URL!
    private var defaults: UserDefaults!
    /// Where the model copies to in these tests. Never the real clipboard:
    /// that is in use by whoever is at the Mac while the tests run.
    private var scratch: NSPasteboard!
    private var settings: SessionSettings!
    private var deidentifier: FakeDeidentifier!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("soapcap-app-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defaults = MemoryDefaults()
        scratch = NSPasteboard.withUniqueName()
        settings = SessionSettings(defaults: defaults)
        deidentifier = FakeDeidentifier()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
        scratch.releaseGlobally()
    }

    /// The checks are stood in for: the real ones look the Mac over, and
    /// write down what they find about the de-identification model.
    private func recording(_ capture: FakeCapture, now: @escaping () -> Date = Date.init,
                           deidentifying: Deidentifying? = nil, setup: ModelSetup? = nil) async -> SessionModel {
        let stoodIn = setup ?? ModelSetup(download: { _ in }, verify: {}, presence: { .complete }, defaults: MemoryDefaults(), delete: {})
        let m = SessionModel(pasteboard: scratch, makeCapture: { capture }, now: now, settings: settings,
                             deidentifying: deidentifying ?? deidentifier, setup: stoodIn, checks: { [] })
        m.start()
        await waitFor("recording") { m.phase == .recording }
        return m
    }

    /// Waits for the transcript to be back, de-identified.
    private func deidentifying(_ m: SessionModel) async {
        await waitFor("the transcript, de-identified") { m.phase == .transcript && m.removal != nil }
    }

    /// From Hand off, straight to the next one, which can't start.
    func testTheBarIsOnRecordAsTheNextSessionStartsOrFailsTo() async throws {
        var captures = [FakeCapture(hello), FakeCapture(startError: CaptureError.microphoneDenied)]
        let setup = ModelSetup(download: { _ in }, verify: {}, presence: { .complete }, defaults: MemoryDefaults(), delete: {})
        let m = SessionModel(pasteboard: scratch, makeCapture: { captures.removeFirst() }, settings: settings, deidentifying: deidentifier, setup: setup, checks: { [] })
        m.start()
        await waitFor("recording") { m.phase == .recording }
        m.stop()
        await deidentifying(m)
        m.go(to: .handoff)
        m.start()
        XCTAssertEqual(m.stage, .record)
        await waitFor("the error") { if case .error = m.phase { true } else { false } }
        XCTAssertEqual(m.stage, .record)
    }

    // MARK: pure logic

    func testAnInProgressLineIsReplacedUntilItIsFinal() {
        let r = Recording(capture: FakeCapture(), mic: "Therapist", system: "Client", now: Date.init)
        r.heard(LiveLine(speaker: "Client", text: "I", isFinal: false))
        r.heard(LiveLine(speaker: "Therapist", text: "mm", isFinal: false))
        r.heard(LiveLine(speaker: "Client", text: "I slept", isFinal: false))
        r.heard(LiveLine(speaker: "Client", text: "I slept well.", isFinal: true))
        r.heard(LiveLine(speaker: "Client", text: "Then", isFinal: false))
        XCTAssertEqual(r.liveLines.map(\.text), ["I slept well.", "mm", "Then"])
    }

    func testTheLiveStripKeepsOnlyTheLastLines() {
        let r = Recording(capture: FakeCapture(), mic: "Therapist", system: "Client", now: Date.init)
        for i in 1...40 { r.heard(LiveLine(speaker: "Client", text: "line \(i)", isFinal: true)) }
        XCTAssertEqual(r.liveLines.count, Recording.liveLimit)
        XCTAssertEqual(r.liveLines.last?.text, "line 40")
    }

    // MARK: session flow

    func testStopRendersBothSidesInOrder() async {
        let capture = FakeCapture(hello)
        let m = await recording(capture)
        m.stop()
        XCTAssertEqual(capture.calls, ["start", "pause"], "it still hears after the click")
        await deidentifying(m)
        XCTAssertEqual(m.transcript, "Therapist: hi [FIRST_NAME_1]\nClient: hello")
        XCTAssertEqual(m.notice, "")
        XCTAssertEqual(capture.calls, ["start", "pause", "stop"])
        XCTAssertEqual(deidentifier.transcripts, 1)
    }

    func testEachLineOfTheTranscriptKeepsTheTimeItBegan() async {
        let capture = FakeCapture([Segment(speaker: "Therapist", start: 4.2, end: 5, id: 1, text: "hi Bob"),
                                   Segment(speaker: "Client", start: 61.9, end: 63, id: 1, text: "hello"),
                                   Segment(speaker: "Client", start: 64, end: 65, id: 2, text: "again")])
        let m = await recording(capture)
        m.stop()
        await waitFor("transcript") { m.phase == .transcript }
        XCTAssertEqual(m.lineTimes, [4, 61])
        // De-identifying changes the words, not which line is which.
        await deidentifying(m)
        XCTAssertEqual(m.transcript, "Therapist: hi [FIRST_NAME_1]\nClient: hello again")
        XCTAssertEqual(m.lineTimes, [4, 61])
        m.newSession()
        XCTAssertEqual(m.lineTimes, [])
    }

    func testLiveLinesReachTheStripWhileRecording() async {
        let capture = FakeCapture(hello)
        let m = await recording(capture)
        capture.hear(LiveLine(speaker: "Client", text: "hello", isFinal: true))
        await waitFor("live line") { m.liveLines.count == 1 }
    }

    func testPauseStopsTheClockAndResumeContinuesTheSameCapture() async {
        var clock = Date(timeIntervalSince1970: 0)
        let capture = FakeCapture(hello)
        let m = await recording(capture, now: { clock })
        clock += 10; m.tick()
        XCTAssertEqual(m.elapsed, 10)
        m.pause()
        XCTAssertEqual(m.phase, .paused)
        clock += 60; m.tick()
        XCTAssertEqual(m.elapsed, 10)
        m.resume()
        XCTAssertEqual(m.phase, .recording)
        clock += 5; m.tick()
        XCTAssertEqual(m.elapsed, 15)
        m.pause()
        m.stop()
        await waitFor("transcript") { m.phase == .transcript }
        XCTAssertEqual(capture.calls, ["start", "pause", "resume", "pause", "stop"])
        // Where each pause fell is kept for the transcript, in the clock's
        // seconds, with how long it lasted: a minute, and no time at all.
        XCTAssertEqual(m.pauses, [SessionPause(at: 10, length: 60), SessionPause(at: 15, length: 0)])
        m.newSession()
        XCTAssertEqual(m.pauses, [])
    }

    func testStoppingWhilePausedFinishes() async {
        let capture = FakeCapture(hello)
        let m = await recording(capture)
        m.pause()
        m.stop()
        await waitFor("transcript") { m.phase == .transcript }
        XCTAssertEqual(capture.calls, ["start", "pause", "stop"])
    }

    func testTheStepsFollowASessionAndTheTranscriptCanBeGoneBackTo() async {
        let m = await recording(FakeCapture(hello))
        XCTAssertEqual(m.stage, .record)
        XCTAssertFalse(m.canGo(to: .transcript))
        XCTAssertFalse(m.canCheck)                  // the checks would take the screen from the session
        m.stop()
        await waitFor("transcript") { m.phase == .transcript }
        XCTAssertEqual(m.stage, .transcript)
        await deidentifying(m)
        XCTAssertTrue(m.canGo(to: .handoff))
        XCTAssertEqual(m.stage, .transcript)

        // The checks, opened from the transcript, come back to it.
        let transcript = m.transcript
        m.diagnose()
        await waitFor("checks") { if case .checks = m.phase { true } else { false } }
        XCTAssertEqual(m.stage, .transcript)
        m.back()
        XCTAssertEqual(m.phase, .transcript)
        XCTAssertEqual(m.transcript, transcript)

        // Record leads to the Ready screen, never back into the session,
        // which is kept among the recent ones.
        let id = try? XCTUnwrap(m.session?.id)
        m.go(to: .record)
        XCTAssertEqual(m.phase, .idle)
        XCTAssertEqual(m.stage, .record)
        XCTAssertEqual(m.notice, "")
        XCTAssertNotNil(id.flatMap { m.recent[$0] })
    }

    /// With nowhere to keep it, as here, quitting loses it until it is deleted.
    func testWhatHasNotBeenKeptIsKnownSoThatItCanBeGuarded() async throws {
        let m = await recording(FakeCapture(hello))
        XCTAssertTrue(m.wouldLoseSession)           // what is being heard
        m.stop()
        await waitFor("transcript") { m.phase == .transcript }
        let id = try XCTUnwrap(m.session?.id)
        XCTAssertTrue(m.wouldLoseSession)
        m.newSession()
        XCTAssertTrue(m.wouldLoseSession)           // left, and still in memory only
        m.delete(id)
        XCTAssertFalse(m.wouldLoseSession)
    }

    /// The checks and an earlier recording take their time: Start mustn't be
    /// lost, nor the microphone left on by a start that was given up.
    func testARecordingGivenUpWhileItStartsIsEndedOnceItHas() async {
        /// It starts and stops off the main thread, hence the locks.
        final class SlowCapture: Capturing {
            let live = AsyncStream<LiveLine> { $0.finish() }
            private let may = OSAllocatedUnfairLock(initialState: false), notes = OSAllocatedUnfairLock(initialState: [String]())
            var mayStart: Bool { get { may.withLock { $0 } } set { may.withLock { $0 = newValue } } }
            var calls: [String] { notes.withLock { $0 } }
            private func note(_ call: String) { notes.withLock { $0.append(call) } }
            func start(micLabel: String, systemLabel: String, locale: Locale, echoCancellation: Bool) async throws {
                note("start")
                while !mayStart { try? await Task.sleep(nanoseconds: 5_000_000) }
                note("started")
            }
            func pause() {}
            func resume() {}
            func stop() async -> [Segment] { note("stop"); return [] }
        }
        let capture = SlowCapture()
        let m = SessionModel(pasteboard: scratch, makeCapture: { capture }, settings: settings, deidentifying: deidentifier, checks: { [] })
        m.start()
        await waitFor("the start") { capture.calls == ["start"] }
        m.newSession()
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(capture.calls, ["start"], "it is stopped before it has started, and then runs on")
        capture.mayStart = true
        await waitFor("the end") { capture.calls.contains("stop") }
        XCTAssertEqual(capture.calls, ["start", "started", "stop"])
        XCTAssertEqual(m.phase, .idle)
    }

    /// A word removed after copying is still in the copy on the clipboard.
    func testTheCopyIsForgottenOnceSomethingElseHasBeenCopied() async {
        let m = await recording(FakeCapture(hello))
        m.stop()
        await deidentifying(m)
        m.service = .copyOnly
        m.handOff()
        m.lookAtClipboard()
        XCTAssertNotNil(m.copied, "it is still there")
        scratch.clearContents()
        scratch.setString("a shopping list", forType: .string)
        m.lookAtClipboard()
        XCTAssertNil(m.copied)
    }

    func testDeidentifyRunsOnTheTranscriptAndThenTheNote() async {
        let m = await recording(FakeCapture(hello))
        m.stop()
        XCTAssertNil(m.removal)
        await deidentifying(m)
        XCTAssertEqual(m.transcript, "Therapist: hi [FIRST_NAME_1]\nClient: hello")
        XCTAssertEqual(m.summary, "1 identifying detail replaced (first name). Best effort: read it through before you hand it off.")
        XCTAssertEqual(m.session?.heard, "", "what was heard isn't kept")
        XCTAssertNil(m.blocked)
        XCTAssertEqual(deidentifier.transcripts, 1)
    }

    func testAFailedDeidentifyKeepsTheTextAndWarnsThatItIsNotChecked() async {
        deidentifier.error = DeidentifyError.lineCountChanged
        let m = await recording(FakeCapture(hello))
        await stopped(m)
        XCTAssertEqual(m.transcript, "Therapist: hi Bob\nClient: hello")
        XCTAssertTrue(m.blocked?.why.hasPrefix(notDeidentified) == true)
        XCTAssertTrue(m.blocked?.why.hasSuffix(DeidentifyError.lineCountChanged.localizedDescription) == true)
        XCTAssertEqual(m.blocked?.fix, "Try again")
        XCTAssertNil(m.summary)
        XCTAssertFalse(m.canGo(to: .handoff))
        XCTAssertNil(m.handoffText)
        XCTAssertEqual(deidentifier.transcripts, 1, "a failure isn't tried again by itself")
        deidentifier.error = nil
        m.fixDeidentify()
        await deidentifying(m)
        XCTAssertNil(m.blocked)
        m.newSession()
        XCTAssertNil(m.removal)
    }

    func testWithoutTheModelNothingIsDeidentifiedByDefault() async {
        deidentifier.availability = .unready(why: "The model isn't there.", fix: "Download model")
        let m = await recording(FakeCapture(hello))
        await stopped(m)
        XCTAssertNil(m.removal)
        XCTAssertEqual(deidentifier.transcripts, 0)
        XCTAssertEqual(m.blocked?.why, notDeidentified + "The model isn't there.")
        XCTAssertEqual(m.blocked?.fix, "Download model")
    }

    /// The model's files and the app's settings, stood in for, under the
    /// app's own de-identifying: nothing here reads or writes the real ones.
    private final class Files { var presence = ModelFiles.Presence.complete }

    private func installedModel(_ files: Files, installed: Bool, defaults: UserDefaults = MemoryDefaults(),
                                detector: @autoclosure @escaping () -> any PIIDetector = ScriptedDetector(words: ["Bob": "FIRST_NAME"]),
                                delete: @escaping () throws -> Void = {}) -> (ModelSetup, ModelDeidentifying) {
        defaults.set(installed, forKey: SessionSettings.Key.deidentifyModelInstalled)
        let setup = ModelSetup(download: { _ in }, verify: {}, presence: { files.presence }, defaults: defaults, delete: delete)
        return (setup, ModelDeidentifying(detector: detector(), setup: setup))
    }

    /// A detector that can be seen to be let go of.
    private final class LoadedModel: PIIDetector, @unchecked Sendable {
        func spans(in text: String) async throws -> [Span] { text.range(of: "Bob").map { [Span($0, "FIRST_NAME")] } ?? [] }
    }

    func testRemoveDeletesTheModelForgetsItAndLetsTheLoadedOneGo() async throws {
        let files = Files(), defaults = MemoryDefaults()
        var deleted = 0
        weak var first: LoadedModel?
        let (setup, deidentifying) = installedModel(files, installed: true, defaults: defaults, detector: {
            let model = LoadedModel()
            if first == nil { first = model }
            return model
        }(), delete: { deleted += 1; files.presence = .absent })
        let m = await recording(FakeCapture(hello), deidentifying: deidentifying, setup: setup)
        XCTAssertNotNil(first)
        await stopped(m)
        XCTAssertNotNil(m.removal)

        setup.remove()
        m.refreshDeidentify()                       // as the session does when the model's state changes
        XCTAssertEqual(deleted, 1)
        XCTAssertNil(defaults.object(forKey: SessionSettings.Key.deidentifyModelInstalled))
        XCTAssertEqual(setup.state, .missing)
        XCTAssertNil(first)                         // no longer held in memory
        XCTAssertNotNil(m.removal)                  // what was done stays done

        // Removed on purpose, it isn't said to have gone.
        m.newSession()
        m.start()
        await waitFor("recording") { m.phase == .recording }
        await stopped(m)
        XCTAssertEqual(m.blocked?.why, notDeidentified + "The de-identification model isn't on this Mac.")
    }

    func testRemoveNeverTouchesAFolderNamedFromOutside() {
        var deleted = 0
        let defaults = MemoryDefaults()
        let setup = ModelSetup(download: { _ in }, verify: {}, presence: { .complete }, ownCopy: false, defaults: defaults,
                               delete: { deleted += 1 })
        setup.remove()
        XCTAssertEqual(deleted, 0)
        XCTAssertEqual(setup.state, .ready)
    }

    func testAModelThatWasInstalledAndHasGoneSaysSoAsTheSessionStops() async {
        let files = Files()
        let (setup, deidentifying) = installedModel(files, installed: true)
        let m = await recording(FakeCapture(hello), deidentifying: deidentifying, setup: setup)
        files.presence = .absent                    // the folder deleted mid-session
        await stopped(m)
        XCTAssertEqual(m.blocked?.why, notDeidentified + "The de-identification model is no longer on this Mac.")
        XCTAssertEqual(m.blocked?.fix, "Download model")

        // Downloaded again, the waiting transcript is de-identified.
        files.presence = .complete
        m.fixDeidentify()
        await self.deidentifying(m)
        XCTAssertNil(m.blocked)
    }

    func testAModelWithSomeFilesMissingWarnsAsTheSessionStops() async {
        let files = Files()
        files.presence = .partial
        let (setup, deidentifying) = installedModel(files, installed: false)
        let m = await recording(FakeCapture(hello), deidentifying: deidentifying, setup: setup)
        await stopped(m)
        XCTAssertEqual(m.blocked?.why, notDeidentified + "The de-identification model on this Mac failed its check.")
        XCTAssertEqual(m.blocked?.fix, "Download again")
        XCTAssertEqual(m.notice, "")                // the banner says it, once
    }

    func testAModelThatFailsItsCheckIsNotOfferedAgain() async {
        let setup = ModelSetup(download: { _ in }, verify: {}, presence: { .complete }, defaults: MemoryDefaults(), delete: {})
        let deidentifying = ModelDeidentifying(detector: ScriptedDetector(error: ModelCheckError.damaged(file: "weights.safetensors")), setup: setup)
        let m = await recording(FakeCapture(hello), deidentifying: deidentifying, setup: setup)
        await stopped(m)
        XCTAssertEqual(setup.state, .damaged(nil))
        XCTAssertEqual(m.blocked?.why, notDeidentified + "The de-identification model on this Mac failed its check.")
        XCTAssertEqual(m.blocked?.fix, "Download again")    // trying again would only fail the same way
    }

    func testAModelStillDownloadingSaysSoAndIsOfferedOnceDone() async {
        // A download held open until the test lets it finish.
        let (finished, finish) = AsyncStream<Void>.makeStream()
        let files = Files()
        files.presence = .absent
        let setup = ModelSetup(download: { _ in for await _ in finished { return } }, verify: {}, presence: { files.presence },
                               defaults: MemoryDefaults(), delete: {})
        let deidentifying = ModelDeidentifying(detector: ScriptedDetector(words: ["Bob": "FIRST_NAME"]), setup: setup)
        setup.install()

        let m = await recording(FakeCapture(hello), deidentifying: deidentifying, setup: setup)
        await stopped(m)
        XCTAssertTrue(m.blocked?.why.contains("is downloading") == true)
        XCTAssertNil(m.blocked?.fix)

        files.presence = .complete
        finish.yield()
        await self.deidentifying(m)                 // nothing more to press
        XCTAssertNil(m.blocked)
    }

    func testADownloadThatFailsSaysWhyAndCanBeTriedAgain() async {
        let setup = ModelSetup(download: { _ in throw URLError(.notConnectedToInternet) },
                               verify: {}, presence: { .absent }, defaults: MemoryDefaults(), delete: {})
        let deidentifying = ModelDeidentifying(detector: ScriptedDetector(words: ["Bob": "FIRST_NAME"]), setup: setup)
        let m = await recording(FakeCapture(hello), deidentifying: deidentifying, setup: setup)
        await stopped(m)
        m.fixDeidentify()
        await waitFor("the download to fail") { m.blocked?.why.contains("couldn't be downloaded") == true }
        XCTAssertEqual(m.blocked?.fix, "Download model")
        XCTAssertEqual(m.transcript, "Therapist: hi Bob\nClient: hello")
    }

    // MARK: what stands under the transcript

    /// Stopped, and back at the transcript with whatever was done as it stopped.
    private func stopped(_ m: SessionModel) async {
        m.stop()
        await waitFor("transcript") { m.phase == .transcript && !m.isRemovingNames }
    }

    private let notDeidentified = "Not de-identified, so it can't be handed off. "

    /// A session of `count` words, speaker labels aside, with one date in it.
    private func spoken(_ count: Int) -> FakeCapture {
        FakeCapture([Segment(speaker: "Therapist", start: 0, end: 1, id: 1, text: "On Tuesday then"),
                     Segment(speaker: "Client", start: 2, end: 3, id: 1, text: (4...count).map { "w\($0)" }.joined(separator: " "))])
    }

    private let noNames = "No names were found. If anyone was named in this session, the name is still in the transcript: read it through."

    /// De-identified as the session stops, by the app's own de-identifying
    /// with a detector that finds only the date.
    private func deidentifiedWithoutNames(_ count: Int) async -> SessionModel {
        let (setup, model) = installedModel(Files(), installed: true, detector: ScriptedDetector(words: ["Tuesday": "DATE"]))
        let m = await recording(spoken(count), deidentifying: model, setup: setup)
        m.stop()
        await deidentifying(m)
        return m
    }

    func testALongTranscriptWithNoNameFoundSaysSo() async {
        let m = await deidentifiedWithoutNames(150)
        XCTAssertEqual(SessionModel.words(m.transcript), 150)
        XCTAssertEqual(m.notice, noNames)
    }

    func testAShortTranscriptWithNoNameFoundDoesNot() async {
        let m = await deidentifiedWithoutNames(149)
        XCTAssertEqual(m.notice, "")
    }

    func testATranscriptNotDeidentifiedNeverSaysNoNamesWereFound() async {
        deidentifier.error = DeidentifyError.lineCountChanged
        let m = await recording(spoken(150))
        await stopped(m)
        XCTAssertNil(m.removal)
        XCTAssertFalse(m.noNamesFound)
        XCTAssertFalse(m.notice.contains("No names"), m.notice)
    }

    func testANewSessionForgetsThatTheLastTranscriptCouldBeSaved() async {
        let m = await recording(FakeCapture(hello))
        m.stop()
        await deidentifying(m)
        m.newSession()
        XCTAssertNil(m.removal)
        XCTAssertNil(m.handoffText)
    }

    func testHearingOnlyTheMicrophoneWarns() async {
        let m = await recording(FakeCapture([hello[0]]))
        m.stop()
        await waitFor("transcript") { m.phase == .transcript }
        XCTAssertTrue(m.notice.contains("nothing from the other party"), m.notice)
    }

    func testACaptureThatCannotStartShowsWhy() async {
        let m = SessionModel(pasteboard: scratch, makeCapture: { FakeCapture(startError: CaptureError.microphoneDenied) }, settings: settings, deidentifying: deidentifier)
        m.start()
        await waitFor("error") { if case .error = m.phase { true } else { false } }
        guard case .error(let message) = m.phase else { return }
        XCTAssertTrue(message.contains("Privacy & Security > Microphone"), message)
    }

    func testACaptureThatHeardNothingIsAnError() async {
        let m = await recording(FakeCapture([]))
        m.stop()
        await waitFor("error") { if case .error = m.phase { true } else { false } }
    }

    func testNewSessionDuringARecordingStopsCaptureAndStaysIdle() async {
        let capture = FakeCapture(hello)
        let m = await recording(capture)
        m.newSession()
        await waitFor("capture stopped") { capture.calls.contains("stop") }
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(m.phase, .idle)
        XCTAssertEqual(m.transcript, "")
    }

    func testCheckPermissionsShowsTheGatheredChecks() async {
        let found = [Check("Microphone", .ok, "fine"), Check("Call audio", .failed, "off")]
        let m = SessionModel(pasteboard: scratch, makeCapture: { FakeCapture() }, settings: settings, deidentifying: deidentifier, checks: { found })
        m.diagnose()
        await waitFor("checks") { m.phase == .checks(found) }
        m.newSession()
        XCTAssertEqual(m.phase, .idle)
    }

    /// Gathering the checks takes a moment, and a session begun or taken up
    /// in it would have them put up over it.
    func testNothingBeginsWhileTheChecksAreGathered() async {
        let capture = FakeCapture(hello)
        let found = [Check("Microphone", .ok, "fine")]
        let m = SessionModel(pasteboard: scratch, makeCapture: { capture }, settings: settings, deidentifying: deidentifier,
                             checks: { found })
        m.diagnose()
        XCTAssertEqual(m.phase, .working("Checking…"))
        m.start()
        m.takeUp(hello, mic: "Therapist", system: "Client", seconds: 60)
        await waitFor("checks") { m.phase == .checks(found) }
        XCTAssertEqual(capture.calls, [])
        XCTAssertEqual(m.transcript, "")
    }

    func testALaunchWithoutPermissionsStartsOnTheSetupScreen() async {
        let needed = [Check("Microphone", .warning, "ask")]
        let first = SessionModel(pasteboard: scratch, makeCapture: { FakeCapture() }, settings: settings, deidentifying: deidentifier,
                                 checks: { needed })
        first.setUpIfNeeded()
        await waitFor("setup") { first.phase == .checks(needed) }
        XCTAssertTrue(first.needsAttention)

        // With both permissions given, a failed check of another kind doesn't take
        // the screen: the Ready screen points at it.
        let given = [Check("Microphone", .ok, "fine"), Check("Call audio", .ok, "fine")]
        let later = SessionModel(pasteboard: scratch, makeCapture: { FakeCapture() }, settings: settings, deidentifying: deidentifier,
                                 checks: { given + [Check("Speech recognition", .failed, "not on this Mac")] })
        later.setUpIfNeeded()
        await waitFor("looked over") { later.needsAttention }
        XCTAssertEqual(later.phase, .idle)

        // A warning alone is nothing to stop for.
        let fine = SessionModel(pasteboard: scratch, makeCapture: { FakeCapture() }, settings: settings, deidentifying: deidentifier,
                                checks: { given + [Check("De-identify", .warning, "optional"), Check("Microphone input", .warning, "none connected")] })
        fine.setUpIfNeeded()
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(fine.phase, .idle)
        XCTAssertFalse(fine.needsAttention)
    }

    /// With a side silent too: the paragraph about it is part of the prompt,
    /// so none of it goes.
    func testNoPromptHandsOverTheTranscriptAloneAndIsRemembered() async {
        let m = await recording(FakeCapture([Segment(speaker: "Therapist", start: 1, end: 2, id: 1, text: "hi Bob")]))
        m.stop()
        await deidentifying(m)
        XCTAssertEqual(m.silentSide, .client)
        m.format = SessionModel.noPrompt
        XCTAssertEqual(m.handoffText?.text, m.transcript)
        XCTAssertEqual(SessionSettings(defaults: defaults).format, SessionModel.noPrompt)
    }

    /// The window asks each time it appears, and one that comes back has to
    /// show the screen it left.
    func testAWindowThatComesBackDoesNotBringUpTheSetupScreenAgain() async {
        let needed = [Check("Microphone", .warning, "ask")]
        let m = SessionModel(pasteboard: scratch, makeCapture: { FakeCapture() }, settings: settings, deidentifying: deidentifier,
                             checks: { needed })
        m.setUpIfNeeded()
        await waitFor("setup") { m.phase == .checks(needed) }
        m.back()
        m.setUpIfNeeded()
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(m.phase, .idle)
    }

    /// macOS quits an app whose only window closes, unless it is told not to.
    func testClosingTheWindowDoesNotQuit() {
        XCTAssertFalse(AppDelegate().applicationShouldTerminateAfterLastWindowClosed(.shared))
    }

    func testWhatNeedsAttentionFollowsTheLastCheck() async {
        var found = [Check("Microphone", .ok, "fine"), Check("Call audio", .failed, "off")]
        let m = SessionModel(pasteboard: scratch, makeCapture: { FakeCapture() }, settings: settings, deidentifying: deidentifier,
                             checks: { found })
        XCTAssertFalse(m.needsAttention)
        m.diagnose()
        await waitFor("checks") { m.phase == .checks(found) }
        XCTAssertTrue(m.needsAttention)
        // Put right, and checked again.
        found = [Check("Microphone", .ok, "fine"), Check("Call audio", .ok, "fine")]
        m.diagnose()
        await waitFor("checks again") { m.phase == .checks(found) }
        XCTAssertFalse(m.needsAttention)
    }

    func testTheSetupButtonsAskMacOSAndOpenTheRightPlace() async {
        final class Seen: @unchecked Sendable { var did: [String] = [] }
        let seen = Seen()
        var fixer = SessionModel.Fixer()
        fixer.open = { seen.did.append("open \($0.absoluteString)") }
        fixer.askForMicrophone = { seen.did.append("ask microphone") }
        fixer.askForCallAudio = { seen.did.append("ask call audio") }
        let after = [Check("Microphone", .ok, "granted")]
        let m = SessionModel(pasteboard: scratch, makeCapture: { FakeCapture() }, settings: settings, deidentifying: deidentifier,
                             fixer: fixer, checks: { after })
        m.perform(.askForMicrophone)
        await waitFor("checked again") { m.phase == .checks(after) }     // the answer shows without another click
        m.newSession()
        m.perform(.askForCallAudio)
        await waitFor("checked once more") { m.phase == .checks(after) }  // and so does this one, with no reopening
        m.perform(.open(URL(string: "https://example.com")!))
        XCTAssertEqual(seen.did, ["ask microphone", "ask call audio", "open https://example.com"])
    }

    /// Both permission questions can be answered within moments of each other,
    /// and the look taken for the first can be the slower to come back.
    func testTheLatestLookAtTheChecksWins() async {
        let before = [Check("Microphone", .ok, "fine"), Check("Call audio", .failed, "off")]
        let after = [Check("Microphone", .ok, "fine"), Check("Call audio", .ok, "fine")]
        var looks: [CheckedContinuation<[Check], Never>] = []
        var fixer = SessionModel.Fixer()
        fixer.askForMicrophone = {}
        fixer.askForCallAudio = {}
        let m = SessionModel(pasteboard: scratch, makeCapture: { FakeCapture() }, settings: settings, deidentifying: deidentifier,
                             fixer: fixer, checks: { await withCheckedContinuation { looks.append($0) } })
        m.perform(.askForMicrophone)
        await waitFor("the first look") { looks.count == 1 }
        m.perform(.askForCallAudio)
        await waitFor("the second look") { looks.count == 2 }
        looks[1].resume(returning: after)
        try? await Task.sleep(nanoseconds: 100_000_000)
        looks[0].resume(returning: before)
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(m.phase, .checks(after))
        XCTAssertFalse(m.needsAttention)
    }

    /// One already on its way back when the checks are asked for is overtaken
    /// too: it mustn't be what "Checking…" turns into.
    func testALookThatComesBackAsTheChecksAreAskedForDoesNotCount() async {
        let before = [Check("Microphone", .ok, "fine"), Check("Call audio", .failed, "off")]
        let after = [Check("Microphone", .ok, "fine"), Check("Call audio", .ok, "fine")]
        var looks: [CheckedContinuation<[Check], Never>] = []
        let m = SessionModel(pasteboard: scratch, makeCapture: { FakeCapture() }, settings: settings, deidentifying: deidentifier,
                             checks: { await withCheckedContinuation { looks.append($0) } })
        m.setUpIfNeeded()
        await waitFor("the first look") { looks.count == 1 }
        looks[0].resume(returning: before)
        m.diagnose()        // before the first has had its turn
        await waitFor("the second look") { looks.count == 2 }
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(m.phase, .working("Checking…"))
        looks[1].resume(returning: after)
        await waitFor("checks") { m.phase == .checks(after) }
        XCTAssertFalse(m.needsAttention)
    }

    func testTheDeidentifyCheckFollowsTheModelFiles() {
        XCTAssertEqual(ModelSetup.check(state: .ready).status, .ok)
        // Without it nothing can be handed off, so the setup screen asks.
        for state in [ModelSetup.State.missing, .damaged(nil), .failed("No network.")] {
            let check = ModelSetup.check(state: state)
            XCTAssertEqual(check.status, .failed)
            XCTAssertEqual(check.fix?.action, .downloadModel)
            XCTAssertTrue([check].needSetUp)
        }
        XCTAssertFalse([ModelSetup.check(state: .working(file: "", fraction: 0))].needSetUp)
    }

    // MARK: settings

    func testSettingsDefaultToSoapcapsLabelsAndTheMacsLanguage() {
        XCTAssertEqual(settings.micLabel, "Therapist")
        XCTAssertEqual(settings.systemLabel, "Client")
        XCTAssertEqual(settings.locale.identifier, Locale.current.identifier)
        XCTAssertEqual(settings.format, "soap")
    }

    func testBlankOrColonLabelsFallBackToTheDefaults() {
        settings.defaults.set("   ", forKey: SessionSettings.Key.micLabel)
        settings.defaults.set("Cli: ent", forKey: SessionSettings.Key.systemLabel)
        XCTAssertEqual(settings.micLabel, "Therapist")
        XCTAssertEqual(settings.systemLabel, "Client")
    }

    func testChosenLabelsAndLanguageReachCaptureTheTranscriptAndTheNote() async {
        settings.defaults.set("Clinician", forKey: SessionSettings.Key.micLabel)
        settings.defaults.set("Patient", forKey: SessionSettings.Key.systemLabel)
        settings.defaults.set("en-GB", forKey: SessionSettings.Key.language)
        let capture = FakeCapture([Segment(speaker: "Clinician", start: 0, text: "hello"),
                                   Segment(speaker: "Patient", start: 1, text: "hi")])
        let m = await recording(capture)
        XCTAssertEqual(capture.started.mic, "Clinician")
        XCTAssertEqual(capture.started.system, "Patient")
        XCTAssertEqual(capture.started.locale, "en-GB")
        m.stop()
        await waitFor("transcript") { m.phase == .transcript }
        XCTAssertEqual(m.transcript, "Clinician: hello\nPatient: hi")
    }

    func testTheFormatIsRememberedForTheNextLaunch() {
        let first = SessionModel(pasteboard: scratch, makeCapture: { FakeCapture() }, settings: settings, deidentifying: deidentifier)
        first.format = "dap"
        let second = SessionModel(pasteboard: scratch, makeCapture: { FakeCapture() }, settings: settings, deidentifying: deidentifier)
        XCTAssertEqual(second.format, "dap")
    }

}
