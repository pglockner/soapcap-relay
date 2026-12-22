import SoapcapCapture
import SoapcapCore
import SoapcapDeidentify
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
        // De-identifying as a session stops has tests of its own; elsewhere
        // it waits to be chosen.
        settings.deidentify = false
        deidentifier = FakeDeidentifier()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
        scratch.releaseGlobally()
    }

    /// The checks are stood in for: the real ones look the Mac over, and
    /// write down what they find about the de-identification model.
    private func recording(_ capture: FakeCapture, now: @escaping () -> Date = Date.init,
                           deidentifying: Deidentifying? = nil) async -> SessionModel {
        let m = SessionModel(pasteboard: scratch, makeCapture: { capture }, now: now, settings: settings,
                             deidentifying: deidentifying ?? deidentifier, checks: { [] })
        m.start()
        await waitFor("recording") { m.phase == .recording }
        return m
    }

    /// Chooses De-identify on the transcript and waits for it to be back.
    private func deidentifying(_ m: SessionModel) async {
        m.deidentify()
        await waitFor("the transcript, de-identified") { m.phase == .transcript }
    }

    // MARK: pure logic

    func testDeidentifyIsOfferedOnceTheModelIsInstalled() {
        deidentifier.availability = .notSetUp
        let m = SessionModel(pasteboard: scratch, makeCapture: { FakeCapture() }, settings: settings, deidentifying: deidentifier)
        XCTAssertFalse(m.canDeidentify)
        deidentifier.availability = .ready
        m.refreshDeidentify()
        XCTAssertTrue(m.canDeidentify)
    }

    func testAnInProgressLineIsReplacedUntilItIsFinal() {
        let m = SessionModel(pasteboard: scratch, makeCapture: { FakeCapture() }, settings: settings, deidentifying: deidentifier)
        m.heard(LiveLine(speaker: "Client", text: "I", isFinal: false))
        m.heard(LiveLine(speaker: "Therapist", text: "mm", isFinal: false))
        m.heard(LiveLine(speaker: "Client", text: "I slept", isFinal: false))
        m.heard(LiveLine(speaker: "Client", text: "I slept well.", isFinal: true))
        m.heard(LiveLine(speaker: "Client", text: "Then", isFinal: false))
        XCTAssertEqual(m.liveLines.map(\.text), ["I slept well.", "mm", "Then"])
    }

    func testTheLiveStripKeepsOnlyTheLastLines() {
        let m = SessionModel(pasteboard: scratch, makeCapture: { FakeCapture() }, settings: settings, deidentifying: deidentifier)
        for i in 1...40 { m.heard(LiveLine(speaker: "Client", text: "line \(i)", isFinal: true)) }
        XCTAssertEqual(m.liveLines.count, SessionModel.liveLimit)
        XCTAssertEqual(m.liveLines.last?.text, "line 40")
    }

    // MARK: session flow

    func testStopRendersBothSidesInOrder() async {
        let capture = FakeCapture(hello)
        let m = await recording(capture)
        m.stop()
        await waitFor("transcript") { m.phase == .transcript }
        XCTAssertEqual(m.transcript, "Therapist: hi Bob\nClient: hello")
        XCTAssertEqual(m.notice, "")
        XCTAssertEqual(capture.calls, ["start", "stop"])
        XCTAssertEqual(deidentifier.kinds, [], "de-identifying waits to be asked")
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
        XCTAssertFalse(m.canGo(to: .handoff))       // not from the bar
        await deidentifying(m)
        XCTAssertEqual(m.stage, .transcript)
        XCTAssertEqual(m.notice, "Transcript: 1 identifying detail replaced (first name)")

        // The checks, opened from the transcript, come back to it.
        let transcript = m.transcript
        m.diagnose()
        await waitFor("checks") { if case .checks = m.phase { true } else { false } }
        XCTAssertEqual(m.stage, .transcript)
        m.back()
        XCTAssertEqual(m.phase, .transcript)
        XCTAssertEqual(m.transcript, transcript)

        m.go(to: .record)                           // a session can't be gone back into
        XCTAssertEqual(m.phase, .transcript)
        m.newSession()
        XCTAssertEqual(m.stage, .record)
        XCTAssertEqual(m.notice, "")
    }

    func testWhatHasNotBeenKeptIsKnownSoThatItCanBeGuarded() async {
        let m = await recording(FakeCapture(hello))
        XCTAssertFalse(m.hasUnkeptWork)             // nothing to lose yet
        m.stop()
        await waitFor("transcript") { m.phase == .transcript }
        XCTAssertTrue(m.hasUnkeptWork)              // leaving now would lose the transcript
        m.newSession()
        XCTAssertFalse(m.hasUnkeptWork)
    }

    func testDeidentifyRunsOnTheTranscriptAndThenTheNote() async {
        let m = await recording(FakeCapture(hello))
        m.stop()
        await waitFor("transcript") { m.phase == .transcript }
        XCTAssertFalse(m.transcriptIsDeidentified)
        m.deidentify()
        XCTAssertEqual(m.phase, .working("De-identifying the transcript…"))
        await waitFor("the transcript, de-identified") { m.phase == .transcript }
        XCTAssertEqual(m.transcript, "Therapist: hi [FIRST_NAME_1]\nClient: hello")
        XCTAssertEqual(m.notice, "Transcript: 1 identifying detail replaced (first name)")
        // Only now can the transcript be saved, and the file says what it is.
        XCTAssertTrue(m.transcriptIsDeidentified)
        XCTAssertEqual(m.transcriptFile.text, """
            Transcript, under 1 minute, telehealth
            De-identified by Soapcap Relay, which is best effort: read it through before sharing it.

            [00:00]
            Therapist: hi [FIRST_NAME_1]

            Client: hello

            """)
        XCTAssertEqual(deidentifier.kinds, [.transcript])
        XCTAssertEqual(m.warning, "")
    }

    func testAFailedDeidentifyKeepsTheTextAndWarnsThatItIsNotChecked() async {
        deidentifier.error = DeidentifyError.lineCountChanged
        let m = await recording(FakeCapture(hello))
        m.stop()
        await waitFor("transcript") { m.phase == .transcript }
        await deidentifying(m)
        XCTAssertEqual(m.transcript, "Therapist: hi Bob\nClient: hello")
        XCTAssertTrue(m.warning.hasPrefix("Not de-identified. This transcript still contains"), m.warning)
        XCTAssertFalse(m.notice.contains("replaced"))
        // A transcript that still has its names in it is not offered for
        // saving, and De-identify can be chosen again.
        XCTAssertFalse(m.transcriptIsDeidentified)
        deidentifier.error = nil
        await deidentifying(m)
        XCTAssertEqual(m.warning, "")
        XCTAssertTrue(m.transcriptIsDeidentified)
        m.newSession()
        XCTAssertEqual(m.warning, "")
    }

    func testWithoutDeidentifyNothingIsRedacted() async {
        let m = await recording(FakeCapture(hello))
        m.stop()
        await waitFor("transcript") { m.phase == .transcript }
        XCTAssertFalse(m.transcriptIsDeidentified)
        XCTAssertTrue(m.transcript.contains("Bob"))
        XCTAssertEqual(deidentifier.kinds, [])
    }

    func testByDefaultTheTranscriptIsDeidentifiedAsTheSessionStops() async {
        XCTAssertTrue(SessionSettings(defaults: MemoryDefaults()).deidentify)
        settings.deidentify = true
        let m = await recording(FakeCapture(hello))
        m.stop()
        await waitFor("the transcript, de-identified") { m.phase == .transcript && m.transcriptIsDeidentified }
        XCTAssertEqual(m.transcript, "Therapist: hi [FIRST_NAME_1]\nClient: hello")
        XCTAssertEqual(deidentifier.kinds, [.transcript])
    }

    func testWithoutTheModelNothingIsDeidentifiedByDefault() async {
        settings.deidentify = true
        deidentifier.availability = .notSetUp
        let m = await recording(FakeCapture(hello))
        m.stop()
        await waitFor("transcript") { m.phase == .transcript }
        XCTAssertFalse(m.transcriptIsDeidentified)
        XCTAssertEqual(deidentifier.kinds, [])
        // Never installed: nothing to warn about.
        XCTAssertEqual(m.warning, "")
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
        settings.deidentify = true
        let files = Files(), defaults = MemoryDefaults()
        var deleted = 0
        weak var first: LoadedModel?
        let (setup, deidentifying) = installedModel(files, installed: true, defaults: defaults, detector: {
            let model = LoadedModel()
            if first == nil { first = model }
            return model
        }(), delete: { deleted += 1; files.presence = .absent })
        let m = await recording(FakeCapture(hello), deidentifying: deidentifying)
        XCTAssertNotNil(first)
        m.stop()
        await waitFor("the transcript, de-identified") { m.phase == .transcript && m.transcriptIsDeidentified }

        setup.remove()
        m.refreshDeidentify()                       // as the window does when the model's state changes
        XCTAssertEqual(deleted, 1)
        XCTAssertNil(defaults.object(forKey: SessionSettings.Key.deidentifyModelInstalled))
        XCTAssertEqual(setup.state, .missing)
        XCTAssertNil(first)                         // no longer held in memory
        XCTAssertFalse(m.canDeidentify)

        // Removed on purpose, it is not missed when the next session stops.
        m.newSession()
        m.start()
        await waitFor("recording") { m.phase == .recording }
        m.stop()
        await waitFor("transcript") { m.phase == .transcript }
        XCTAssertEqual(m.warning, "")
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
        settings.deidentify = true
        let files = Files()
        let (setup, deidentifying) = installedModel(files, installed: true)
        let m = await recording(FakeCapture(hello), deidentifying: deidentifying)
        XCTAssertTrue(m.canDeidentify)
        files.presence = .absent                    // the folder deleted mid-session
        m.stop()
        await waitFor("transcript") { m.phase == .transcript }
        XCTAssertFalse(m.canDeidentify)
        XCTAssertEqual(m.warning, """
            Not de-identified. This transcript still contains names and other identifying details.
            The de-identification model is no longer on this Mac. In Settings, download it again, or turn off De-identify by default.
            """)

        // Downloaded again, the reason goes, and De-identify clears the banner.
        files.presence = .complete
        setup.install()
        await waitFor("the model") { setup.state == .ready }
        m.refreshDeidentify()                       // as the window does when the model's state changes
        XCTAssertEqual(m.warning, "Not de-identified. This transcript still contains names and other identifying details.")
        m.deidentify()
        await waitFor("the transcript, de-identified") { m.phase == .transcript && m.warning.isEmpty }
        XCTAssertEqual(m.warning, "")
        XCTAssertTrue(m.transcriptIsDeidentified)
    }

    func testAModelThatWasNeverInstalledOrIsNotWantedSaysNothing() async {
        settings.deidentify = true
        let files = Files()
        files.presence = .absent
        let m = await recording(FakeCapture(hello), deidentifying: installedModel(files, installed: false).1)
        m.stop()
        await waitFor("transcript") { m.phase == .transcript }
        XCTAssertEqual(m.warning, "")
        XCTAssertEqual(m.notice, "")

        settings.deidentify = false
        let off = await recording(FakeCapture(hello), deidentifying: installedModel(files, installed: true).1)
        off.stop()
        await waitFor("transcript") { off.phase == .transcript }
        XCTAssertEqual(off.warning, "")
        XCTAssertEqual(off.notice, "")
    }

    func testAModelWithSomeFilesMissingWarnsAsTheSessionStops() async {
        settings.deidentify = true
        let files = Files()
        files.presence = .partial
        let m = await recording(FakeCapture(hello), deidentifying: installedModel(files, installed: false).1)
        XCTAssertFalse(m.canDeidentify)
        m.stop()
        await waitFor("transcript") { m.phase == .transcript }
        XCTAssertTrue(m.warning.hasSuffix(ModelCheckError.damaged(file: "").localizedDescription), m.warning)
        XCTAssertEqual(m.notice, "")                // the banner says it, once
    }

    func testAModelThatFailsItsCheckIsNotOfferedAgain() async {
        settings.deidentify = true
        let defaults = MemoryDefaults()
        let setup = ModelSetup(download: { _ in }, verify: {}, presence: { .complete }, defaults: defaults, delete: {})
        let deidentifying = ModelDeidentifying(detector: ScriptedDetector(error: ModelCheckError.damaged(file: "weights.safetensors")), setup: setup)
        let m = await recording(FakeCapture(hello), deidentifying: deidentifying)
        m.stop()
        await waitFor("the transcript, not de-identified") { m.phase == .transcript && !m.warning.isEmpty }
        XCTAssertEqual(setup.state, .damaged(nil))
        XCTAssertFalse(m.canDeidentify)             // pressing it would only fail the same way
        XCTAssertEqual(m.warning, """
            Not de-identified. This transcript still contains names and other identifying details.
            \(ModelCheckError.damaged(file: "").localizedDescription)
            """)
    }

    func testWithTheSettingOffADamagedModelSaysWhyDeidentifyIsNotOffered() async {
        let files = Files()
        files.presence = .partial
        let partial = await recording(FakeCapture(hello), deidentifying: installedModel(files, installed: true).1)
        partial.stop()
        await waitFor("transcript") { partial.phase == .transcript }
        XCTAssertEqual(partial.warning, "")
        XCTAssertFalse(partial.canDeidentify)
        XCTAssertEqual(partial.notice, ModelCheckError.damaged(file: "").localizedDescription)

        // Every file there, and one found changed.
        files.presence = .complete
        let (setup, deidentifying) = installedModel(files, installed: true)
        setup.found(.damaged(file: "weights.safetensors"))
        let changed = await recording(FakeCapture(hello), deidentifying: deidentifying)
        changed.stop()
        await waitFor("transcript") { changed.phase == .transcript }
        XCTAssertEqual(changed.warning, "")
        XCTAssertEqual(changed.notice, ModelCheckError.damaged(file: "").localizedDescription)
    }

    func testAModelStillDownloadingSaysSoAndIsOfferedOnceDone() async {
        let downloading = "The de-identification model is still downloading. When it is done, choose De-identify."
        for installed in [false, true] {
            XCTAssertEqual(ModelDeidentifying.availability(.working(file: "", fraction: 0), wasInstalled: installed), .unusable(downloading))
        }
        // A download held open until the test lets it finish.
        let (finished, finish) = AsyncStream<Void>.makeStream()
        let files = Files()
        files.presence = .absent
        let setup = ModelSetup(download: { _ in for await _ in finished { return } }, verify: {}, presence: { files.presence },
                               defaults: MemoryDefaults(), delete: {})
        let deidentifying = ModelDeidentifying(detector: ScriptedDetector(words: ["Bob": "FIRST_NAME"]), setup: setup)
        setup.install()

        let off = await recording(FakeCapture(hello), deidentifying: deidentifying)
        await stopped(off)
        XCTAssertEqual(off.warning, "")
        XCTAssertEqual(off.notice, "")

        settings.deidentify = true
        let m = await recording(FakeCapture(hello), deidentifying: deidentifying)
        await stopped(m)
        XCTAssertEqual(m.warning, notDeidentified + "\n" + downloading)
        XCTAssertFalse(m.canDeidentify)

        files.presence = .complete
        finish.yield()
        await waitFor("the model") { setup.state == .ready }
        m.refreshDeidentify()                       // as the window does when the model's state changes
        XCTAssertEqual(m.warning, notDeidentified)
        XCTAssertTrue(m.canDeidentify)
        XCTAssertFalse(m.transcriptIsDeidentified)  // nothing ran by itself
    }

    func testAFirstDownloadThatFailsTakesDownTheBannerItsSessionRaised() async {
        settings.deidentify = true
        let (failing, fail) = AsyncStream<Void>.makeStream()
        let setup = ModelSetup(download: { _ in for await _ in failing { break }; throw URLError(.notConnectedToInternet) },
                               verify: {}, presence: { .absent }, defaults: MemoryDefaults(), delete: {})
        let deidentifying = ModelDeidentifying(detector: ScriptedDetector(words: ["Bob": "FIRST_NAME"]), setup: setup)
        setup.install()
        let m = await recording(FakeCapture(hello), deidentifying: deidentifying)
        await stopped(m)
        XCTAssertTrue(m.warning.hasPrefix(notDeidentified), m.warning)

        fail.yield()
        await waitFor("the download to fail") { if case .failed = setup.state { true } else { false } }
        m.refreshDeidentify()                       // as the window does when the model's state changes
        // As if it had stopped with the model never set up.
        XCTAssertEqual(m.warning, "")
        XCTAssertEqual(m.notice, "")
        XCTAssertFalse(m.canDeidentify)
    }

    func testABannerTheUserCausedStaysWhenTheModelReadsAsNeverSetUp() async {
        deidentifier.error = DeidentifyError.lineCountChanged
        let m = await recording(FakeCapture(hello))
        await stopped(m)
        await deidentifying(m)
        deidentifier.availability = .notSetUp       // removed since
        m.refreshDeidentify()
        XCTAssertTrue(m.warning.hasPrefix(notDeidentified), m.warning)
    }

    // MARK: De-identify by default, changed mid-session

    /// Stopped, and back at the transcript with whatever was done as it stopped.
    private func stopped(_ m: SessionModel) async {
        m.stop()
        await waitFor("transcript") { m.phase == .transcript }
    }

    private func turnDeidentify(_ on: Bool, _ m: SessionModel) {
        settings.deidentify = on
        m.deidentifySettingChanged()                // as the window does when a setting changes
    }

    private let notDeidentified = "Not de-identified. This transcript still contains names and other identifying details."

    func testTurningTheSettingOffTakesDownTheBannerItRaised() async {
        settings.deidentify = true
        let files = Files()
        let m = await recording(FakeCapture(hello), deidentifying: installedModel(files, installed: true).1)
        files.presence = .absent
        await stopped(m)
        XCTAssertTrue(m.warning.hasPrefix(notDeidentified), m.warning)
        turnDeidentify(false, m)
        // As if it had stopped with the setting off: a model that has gone
        // leaves nothing to offer or say.
        XCTAssertEqual(m.warning, "")
        XCTAssertEqual(m.notice, "")
        XCTAssertFalse(m.canDeidentify)
        turnDeidentify(true, m)
        XCTAssertEqual(m.warning, notDeidentified
                       + "\nThe de-identification model is no longer on this Mac. In Settings, download it again, or turn off De-identify by default.")
    }

    func testAfterAFailureAtStopTurningTheSettingOffOffersDeidentify() async {
        settings.deidentify = true
        deidentifier.error = DeidentifyError.lineCountChanged
        let m = await recording(FakeCapture(hello))
        await stopped(m)
        XCTAssertTrue(m.warning.hasSuffix(DeidentifyError.lineCountChanged.localizedDescription), m.warning)
        turnDeidentify(false, m)
        XCTAssertEqual(m.warning, "")
        XCTAssertTrue(m.canDeidentify)
        XCTAssertEqual(deidentifier.kinds, [.transcript])   // tried once, as it stopped
    }

    func testTurningTheSettingOnShowsTheBannerAndRunsNothing() async {
        let m = await recording(FakeCapture(hello))
        await stopped(m)
        XCTAssertEqual(m.warning, "")
        turnDeidentify(true, m)
        XCTAssertEqual(m.warning, notDeidentified)
        XCTAssertEqual(m.phase, .transcript)
        XCTAssertTrue(m.canDeidentify)
        XCTAssertEqual(deidentifier.kinds, [])
        turnDeidentify(false, m)
        XCTAssertEqual(m.warning, "")

        // Never set up: as stopping would, it says nothing.
        deidentifier.availability = .notSetUp
        let never = await recording(FakeCapture(hello))
        await stopped(never)
        turnDeidentify(true, never)
        XCTAssertEqual(never.warning, "")
    }

    func testAnotherSettingChangingLeavesTheSessionAsItIs() async {
        settings.deidentify = true
        deidentifier.availability = .notSetUp
        let m = await recording(FakeCapture(hello))
        await stopped(m)
        deidentifier.availability = .ready          // downloaded since
        m.refreshDeidentify()
        m.deidentifySettingChanged()                // told of a change, to another setting
        XCTAssertEqual(m.warning, "")
        XCTAssertTrue(m.canDeidentify)
    }

    func testABannerTheSettingDidNotRaiseStays() async {
        // De-identify chosen, and failed.
        deidentifier.error = DeidentifyError.lineCountChanged
        let chosen = await recording(FakeCapture(hello))
        await stopped(chosen)
        await deidentifying(chosen)
        XCTAssertTrue(chosen.warning.hasPrefix(notDeidentified), chosen.warning)
        turnDeidentify(true, chosen)
        turnDeidentify(false, chosen)
        XCTAssertTrue(chosen.warning.hasPrefix(notDeidentified), chosen.warning)
    }

    func testAChangeWhileDeidentifyingIsTakenOnAfterIt() async {
        // Failed: the banner the setting raised goes once it is done.
        settings.deidentify = true
        deidentifier.holds = true
        deidentifier.error = DeidentifyError.lineCountChanged
        let failed = await recording(FakeCapture(hello))
        failed.stop()
        await waitFor("de-identifying") { deidentifier.held != nil }
        turnDeidentify(false, failed)
        XCTAssertEqual(failed.phase, .working("De-identifying the transcript…"))
        deidentifier.release()
        await waitFor("transcript") { failed.phase == .transcript }
        XCTAssertEqual(failed.warning, "")
        XCTAssertTrue(failed.canDeidentify)

        // Done: nothing is left to warn about.
        settings.deidentify = true
        deidentifier.holds = true
        deidentifier.error = nil
        let done = await recording(FakeCapture(hello))
        done.stop()
        await waitFor("de-identifying") { deidentifier.held != nil }
        turnDeidentify(false, done)
        deidentifier.release()
        await waitFor("the transcript, de-identified") { done.phase == .transcript && done.transcriptIsDeidentified }
        XCTAssertEqual(done.warning, "")
    }

    /// A session of `count` words, speaker labels aside, with one date in it.
    private func spoken(_ count: Int) -> FakeCapture {
        FakeCapture([Segment(speaker: "Therapist", start: 0, end: 1, id: 1, text: "On Tuesday then"),
                     Segment(speaker: "Client", start: 2, end: 3, id: 1, text: (4...count).map { "w\($0)" }.joined(separator: " "))])
    }

    private let noNames = "No names were found. If anyone was named in this session, the name is still in the transcript: read it through."

    /// De-identified as the session stops, by the app's own de-identifying
    /// with a detector that finds only the date.
    private func deidentifiedWithoutNames(_ count: Int) async -> SessionModel {
        settings.deidentify = true
        let m = await recording(spoken(count), deidentifying: installedModel(Files(), installed: true, detector: ScriptedDetector(words: ["Tuesday": "DATE"])).1)
        m.stop()
        await waitFor("the transcript, de-identified") { m.phase == .transcript && m.transcriptIsDeidentified }
        return m
    }

    func testALongTranscriptWithNoNameFoundSaysSoAndSoDoesItsFile() async {
        let m = await deidentifiedWithoutNames(150)
        XCTAssertEqual(SessionModel.words(m.transcript), 150)
        XCTAssertEqual(m.notice, "Transcript: 1 identifying detail replaced (date)\n" + noNames)
        XCTAssertEqual(m.transcriptFile.text.split(separator: "\n")[1],
                       "De-identified by Soapcap Relay, which found no names in it: read it through before sharing it.")
    }

    func testAShortTranscriptWithNoNameFoundDoesNot() async {
        let m = await deidentifiedWithoutNames(149)
        XCTAssertEqual(m.notice, "Transcript: 1 identifying detail replaced (date)")
        XCTAssertEqual(m.transcriptFile.text.split(separator: "\n")[1],
                       "De-identified by Soapcap Relay, which is best effort: read it through before sharing it.")
    }

    func testATranscriptNotDeidentifiedNeverSaysNoNamesWereFound() async {
        settings.deidentify = true
        deidentifier.error = DeidentifyError.lineCountChanged
        let m = await recording(spoken(150))
        m.stop()
        await waitFor("the transcript, not de-identified") { m.phase == .transcript && !m.warning.isEmpty }
        XCTAssertFalse(m.noNamesFound)
        XCTAssertFalse(m.notice.contains("No names"), m.notice)
    }

    func testANewSessionForgetsThatTheLastTranscriptCouldBeSaved() async {
        let m = await recording(FakeCapture(hello))
        m.stop()
        await waitFor("transcript") { m.phase == .transcript }
        await deidentifying(m)
        XCTAssertTrue(m.transcriptIsDeidentified)
        m.newSession()
        XCTAssertFalse(m.transcriptIsDeidentified)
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

    func testTheDeidentifyCheckFollowsTheModelFiles() {
        XCTAssertEqual(ModelSetup.check(state: .ready).status, .ok)
        XCTAssertEqual(ModelSetup.check(state: .missing).status, .warning)
        XCTAssertTrue(ModelSetup.check(state: .missing).detail.contains("Settings"))
        // Not set up is optional; damaged is not, so the Ready screen points at it.
        XCTAssertFalse([ModelSetup.check(state: .missing)].needAttention)
        let damaged = ModelSetup.check(state: .damaged(nil))
        XCTAssertTrue([damaged].needAttention)
        XCTAssertEqual(damaged.fix?.action, .showSettings)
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
        settings.defaults.set("Dr Lee", forKey: SessionSettings.Key.micLabel)
        settings.defaults.set("Patient", forKey: SessionSettings.Key.systemLabel)
        settings.defaults.set("en-GB", forKey: SessionSettings.Key.language)
        let capture = FakeCapture([Segment(speaker: "Dr Lee", start: 0, text: "hello"),
                                   Segment(speaker: "Patient", start: 1, text: "hi")])
        let m = await recording(capture)
        XCTAssertEqual(capture.started.mic, "Dr Lee")
        XCTAssertEqual(capture.started.system, "Patient")
        XCTAssertEqual(capture.started.locale, "en-GB")
        m.stop()
        await waitFor("transcript") { m.phase == .transcript }
        XCTAssertEqual(m.transcript, "Dr Lee: hello\nPatient: hi")
    }

    func testTheFormatIsRememberedForTheNextLaunch() {
        let first = SessionModel(pasteboard: scratch, makeCapture: { FakeCapture() }, settings: settings, deidentifying: deidentifier)
        first.format = "dap"
        let second = SessionModel(pasteboard: scratch, makeCapture: { FakeCapture() }, settings: settings, deidentifying: deidentifier)
        XCTAssertEqual(second.format, "dap")
    }

}
