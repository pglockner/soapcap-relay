import AVFoundation
import SoapcapCore
import Speech
import SwiftUI
import XCTest
@testable import SoapcapCapture
@testable import SoapcapUI

/// From the click on Start to the first words that are taken in.
@MainActor final class StartTests: XCTestCase {
    /// A capture that comes up when it is told to, and doesn't hear that it
    /// was given up, as macOS doesn't.
    private final class HeldCapture: Capturing {
        let live = AsyncStream<LiveLine> { $0.finish() }
        var isUp = false
        var calls: [String] = []
        func start(micLabel: String, systemLabel: String, locale: Locale, echoCancellation: Bool) async throws {
            calls.append("start")
            while !isUp { await Task.detached { try? await Task.sleep(for: .milliseconds(5)) }.value }
        }
        func begin() { calls.append("begin") }
        func pause() {}
        func resume() {}
        func stop() async -> [Segment] { calls.append("stop"); return [] }
    }

    private var said: [String] = []
    private var clock = Date(timeIntervalSince1970: 0)

    private func model(_ makeCapture: @escaping () -> Capturing) -> SessionModel {
        SessionModel(pasteboard: .withUniqueName(), makeCapture: makeCapture, now: { self.clock }, settings: SessionSettings(defaults: MemoryDefaults()),
                     deidentifying: FakeDeidentifier(),
                     setup: ModelSetup(download: { _ in }, verify: {}, presence: { .complete }, defaults: MemoryDefaults(), delete: {}),
                     announce: { self.said.append($0) }, checks: { [] })
    }

    private func screen(_ m: SessionModel) -> OffScreen {
        let read = MemoryDefaults()
        read.set(AppVersion.current.marketing, forKey: SessionSettings.Key.betaNoticeSeen)
        return OffScreen(ContentView(path: "/Applications/Soapcap Relay.app").environmentObject(m).defaultAppStorage(read), size: NSSize(width: 640, height: 548))
    }

    func testItSaysToWaitThenToBeginAndThenThatItIsTranscribing() async {
        let capture = HeldCapture()
        let m = model { capture }
        let menu = SessionMenuLabel(m: m), screen = screen(m)
        func shows(_ words: String) -> Bool { screen.words.contains { $0.contains(words) } }
        m.start()
        await screen.settle()
        XCTAssertTrue(shows("Wait to begin…") && shows("Nothing is being captured yet."), "\(screen.words)")
        XCTAssertEqual(menu.words, "Wait…")
        let waiting = ["Pause", "Stop"].map(screen.frame)
        XCTAssertEqual(["Pause", "Stop"].map(screen.isEnabled), [false, false])

        capture.isUp = true
        await waitFor("the start") { m.phase == .recording }
        await screen.settle()
        XCTAssertEqual(capture.calls, ["start", "begin"])
        XCTAssertTrue(shows("You can begin"), "\(screen.words)")
        XCTAssertFalse(shows("Transcribing") || shows("Wait to begin…"), "\(screen.words)")
        XCTAssertEqual(menu.words, "Begin 00:00")
        XCTAssertEqual(["Pause", "Stop"].map(screen.frame), waiting, "the buttons move as it begins")

        clock += 5
        m.tick()
        await screen.settle(0.7)
        XCTAssertTrue(shows("Transcribing"), "\(screen.words)")
        XCTAssertFalse(shows("You can begin"), "\(screen.words)")
        XCTAssertEqual(menu.words, "00:05")
        XCTAssertEqual(["Pause", "Stop"].map(screen.frame), waiting, "the buttons move after it has begun")
        XCTAssertEqual(said, ["Wait to begin", "You can begin"])
    }

    /// Drawn frame by frame by the app, the pulse took a whole core, just when
    /// a slow start needs it. Under Reduce Motion there is none.
    func testThePulseCostsTheAppNothingAndIsLeftOutUnderReduceMotion() async {
        func fading(_ view: NSView) -> Int { (view.layer?.animationKeys()?.contains("pulse") == true ? 1 : 0) + view.subviews.map(fading).reduce(0, +) }
        for still in [false, true] {
            let m = model { HeldCapture() }
            let screen = OffScreen(StartingScreen(waitsFor: .callAudio).environmentObject(m).environment(\._accessibilityReduceMotion, still), size: NSSize(width: 640, height: 548))
            await screen.settle(0.5)
            XCTAssertEqual(fading(screen.view), still ? 0 : 1)
            let before = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
            try? await Task.sleep(for: .seconds(1))
            XCTAssertLessThan(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - before, 300_000_000, "it is busy while it waits")
        }
    }

    /// After a pause those in the room know that it listens.
    func testAPauseEndsYouCanBeginForGood() async {
        let m = model { FakeCapture(hello) }
        m.start()
        await waitFor("the start") { m.canBegin }
        m.pause()
        XCTAssertFalse(m.canBegin)
        m.resume()
        XCTAssertEqual(m.phase, .recording)
        XCTAssertFalse(m.canBegin)
    }

    /// While macOS is stuck with one start, Cancel and the next start work.
    func testCancelBringsTheReadyScreenBackAndTheNextStartDoesNotWaitForTheStuckOne() async {
        let stuck = HeldCapture(), next = HeldCapture()
        next.isUp = true
        var captures = [stuck, next]
        let m = model { captures.removeFirst() }
        m.start()
        await waitFor("the start") { stuck.calls == ["start"] }
        m.cancelStart()
        XCTAssertEqual(m.phase, .idle)
        XCTAssertFalse(m.wouldLoseSession)
        m.start()
        await waitFor("the next start") { m.phase == .recording }
        XCTAssertEqual(next.calls, ["start", "begin"])

        // What was given up comes up after all: it is stopped, never heard,
        // and changes nothing for the one that runs.
        stuck.isUp = true
        await waitFor("the end of the stuck one") { stuck.calls.contains("stop") }
        XCTAssertEqual(stuck.calls, ["start", "stop"])
        XCTAssertEqual(m.phase, .recording)
        XCTAssertEqual(next.calls, ["start", "begin"])

        // Once it runs there is nothing to cancel.
        m.cancelStart()
        XCTAssertEqual(m.phase, .recording)
    }

    /// Escape cancels from the first moment, the button once it can be seen.
    func testEscapeCancelsAtOnceAndTheButtonIsThereOnceTheWaitIsNoticed() async {
        let m = model { HeldCapture() }
        let screen = screen(m)
        m.start()
        await screen.settle()
        XCTAssertFalse(screen.buttons.contains("Cancel"), "an impatient second click could hit it")
        await screen.key("\u{1b}", code: 53)
        XCTAssertEqual(m.phase, .idle)
        m.start()
        await screen.settle(2.3)
        XCTAssertTrue(screen.words.contains { $0.contains("Waiting for") }, "\(screen.words)")
        await screen.press("Cancel")
        XCTAssertEqual(m.phase, .idle)
    }

    /// The model takes a lot of memory, just when macOS has much to do.
    func testTheModelIsNotTriedWhileItSaysToWaitOrFinishes() async {
        let m = model { FakeCapture(hello) }
        m.start()
        XCTAssertEqual(m.phase, .starting)
        XCTAssertFalse(m.deidentifyTest.canStart)
        m.cancelStart()
        XCTAssertTrue(m.deidentifyTest.canStart)
        m.start()
        await waitFor("the start") { m.phase == .recording }
        m.stop()
        XCTAssertEqual(m.phase, .working("Finishing transcription…"))
        XCTAssertFalse(m.deidentifyTest.canStart)
        await waitFor("the transcript") { m.phase == .transcript }
        XCTAssertTrue(m.deidentifyTest.canStart)
    }

    /// The recognizer got stuck with one side. The other's words are there,
    /// and it is said whose may be missing.
    func testASideThatCouldNotBeFinishedIsSaid() async {
        final class HalfCapture: Capturing {
            let live = AsyncStream<LiveLine> { $0.finish() }
            let segments: [Segment], unfinished: [String]
            init(_ segments: [Segment], _ unfinished: [String]) { (self.segments, self.unfinished) = (segments, unfinished) }
            func start(micLabel: String, systemLabel: String, locale: Locale, echoCancellation: Bool) async throws {}
            func pause() {}
            func resume() {}
            func stop() async -> [Segment] { segments }
        }
        func stopped(_ segments: [Segment], _ unfinished: [String]) async -> SessionModel {
            let m = model { HalfCapture(segments, unfinished) }
            m.start()
            await waitFor("the start") { m.phase == .recording }
            m.stop()
            await waitFor("the end") { m.recording == nil }
            return m
        }
        let therapist = Segment(speaker: "Therapist", id: 1, text: "How was the week?")
        var m = await stopped([therapist], ["Client"])
        XCTAssertEqual(m.phase, .transcript)
        XCTAssertTrue(m.transcript.contains("How was the week?"))
        XCTAssertTrue(m.notice.contains("couldn’t finish transcribing the other party’s side (Client)"), m.notice)
        XCTAssertFalse(m.notice.contains("Use Check"), "it blames the call's audio: \(m.notice)")
        XCTAssertEqual(m.silentSide?.isClient, true)
        m = await stopped([therapist, Segment(speaker: "Client", start: 2, id: 1, text: "Rough.")], ["Therapist"])
        XCTAssertTrue(m.notice.contains("couldn’t finish transcribing your side (Therapist)"), m.notice)
        m = await stopped([therapist], ["Therapist", "Client"])
        XCTAssertTrue(m.notice.contains("your side (Therapist) and the other party’s side (Client):"), m.notice)
        m = await stopped([], ["Therapist", "Client"])
        guard case .error(let why) = m.phase else { return XCTFail("\(m.phase)") }
        XCTAssertTrue(why.contains("speech recognition stopped answering"), why)
    }

    /// With the real capture, the report has every step's time, and the steps
    /// of a start that was given up and comes up late stay out of the next's.
    func testTheReportHasHowLongTheLastStartTook() async throws {
        let first = (SpokenSource(), SpokenSource()), second = (SpokenSource(), SpokenSource())
        var sources = [first, second]
        let m = model { let these = sources.removeFirst(); return CaptureSession(sources: { _ in these }) }
        first.0.comeUp()
        m.start()
        await waitFor("the microphone") { m.recording?.waitsFor == .callAudio || m.phase != .starting }
        try XCTSkipUnless(m.phase == .starting, "there is no speech recognition on this Mac")
        m.cancelStart()
        m.start()
        first.1.comeUp()
        second.0.comeUp()
        second.1.comeUp()
        await waitFor("the next start") { m.phase == .recording }
        let line = #/\d+\.\d\d (last session over|speech model there|recognizer started|microphone side up|call side up|begun)(, took \d+\.\d\d)?/#
        let steps = ProblemReport.current.lastStart
        XCTAssertEqual(steps.filter { $0.wholeMatch(of: line) == nil }, [], "there is more in it than durations")
        XCTAssertEqual(steps.count, 7, "\(steps)")
        XCTAssertTrue(ProblemReport.current.body.hasSuffix(" GB\nLast start, in seconds from the click:\n" + steps.joined(separator: "\n")), ProblemReport.current.body)
        m.newSession()
    }

    /// Made-up speech at the microphone while the call side is still coming
    /// up, transcribed for real.
    func testNothingSaidBeforeYouCanBeginIsInTheTranscript() async throws {
        let installed = await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47) == "en-US" }
        try XCTSkipUnless(SpeechTranscriber.isAvailable && installed, "the en-US speech model isn't on this Mac")
        let microphone = SpokenSource(), call = SpokenSource()
        let m = model { CaptureSession(sources: { _ in (microphone, call) }) }
        m.settings.defaults.set("en-US", forKey: SessionSettings.Key.language)
        m.start()
        microphone.comeUp()
        await waitFor("the microphone") { m.recording?.waitsFor == .callAudio }
        try microphone.speak("The purple elephant is sleeping in the garden.")
        XCTAssertEqual(m.phase, .starting)
        call.comeUp()
        await waitFor("both sides") { m.phase == .recording }
        try microphone.speak("My brother bought seven oranges yesterday.")
        try call.speak("The weather in the mountains was beautiful.")
        m.stop()
        await waitFor("the transcript", timeout: 30) { m.phase == .transcript }
        let words = m.transcript.lowercased()
        XCTAssertTrue(words.contains("oranges") && words.contains("mountains"), "what was said after it isn't there: \(words)")
        XCTAssertFalse(words.contains("elephant") || words.contains("garden"), "what was said before it is there: \(words)")
    }
}

/// A side whose words are spoken into a file, which is given as if it were
/// heard right then. It comes up when it is told to.
final class SpokenSource: AudioSource, @unchecked Sendable {
    var onProblem: ((String) -> Void)?
    private let (gate, opener) = AsyncStream.makeStream(of: Void.self)
    private let lock = NSLock()
    private var hear: ((AVAudioPCMBuffer) -> Void)?

    func comeUp() { opener.finish() }

    func start(format: AVAudioFormat, onBuffer: @escaping (AVAudioPCMBuffer) -> Void) async throws {
        for await _ in gate {}
        let converter = BufferConverter(to: format)
        lock.withLock { hear = { buffer in converter.convert(buffer).map(onBuffer) } }
    }

    func stop() async { lock.withLock { hear = nil } }

    func speak(_ words: String) throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "relay-spoken-\(UUID().uuidString).aiff")
        defer { try? FileManager.default.removeItem(at: url) }
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-o", url.path, words]
        try say.run()
        say.waitUntilExit()
        let file = try AVAudioFile(forReading: url)
        while file.framePosition < file.length, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1024) {
            try file.read(into: buffer)
            lock.withLock { hear }?(buffer)
        }
    }
}
