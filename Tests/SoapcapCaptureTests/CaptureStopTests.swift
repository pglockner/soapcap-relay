import AVFoundation
import SoapcapCore
import Speech
import XCTest
import os
@testable import SoapcapCapture

/// Stopping always comes to an end, with whatever there is. With macOS's own
/// recognizer: one that was given no sound never says that it is through.
final class CaptureStopTests: XCTestCase {
    /// A side that comes up, or goes down, when macOS gets to it.
    private final class SlowSource: AudioSource, @unchecked Sendable {
        var onProblem: ((String) -> Void)?
        let fed = FedSource()
        private let (gate, opener) = AsyncStream.makeStream(of: Void.self)
        private let stopsNever: Bool
        init(isUp: Bool = true, stopsNever: Bool = false) {
            self.stopsNever = stopsNever
            if isUp { opener.finish() }
        }
        func comeUp() { opener.finish() }
        func start(format: AVAudioFormat, onBuffer: @escaping (AVAudioPCMBuffer) -> Void) async throws {
            await Task.detached { [gate] in for await _ in gate {} }.value
            try await fed.start(format: format, onBuffer: onBuffer)
        }
        func stop() async {
            if stopsNever { await withUnsafeContinuation { (_: UnsafeContinuation<Void, Never>) in } }
            await fed.stop()
        }
    }

    private let english = Locale(identifier: "en-US")

    override func setUp() async throws {
        let installed = await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47) == "en-US" }
        try XCTSkipUnless(SpeechTranscriber.isAvailable && installed, "the en-US speech model isn't on this Mac")
    }

    private func speak(_ words: String, to source: SlowSource) throws {
        let sound = try FedSource.say(words, rate: 16000)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
        for from in stride(from: 0, to: sound.count, by: 1600) {
            source.fed.feed(sound[from..<min(from + 1600, sound.count)], rate: 16000, as: format, heard: nil)
        }
    }

    /// What `stop()` gives, or nil if it takes too long.
    private func stop(_ session: CaptureSession, within limit: Duration = .seconds(5)) async -> [Segment]? {
        let given = OSAllocatedUnfairLock<[Segment]?>(initialState: nil)
        _ = await Patience(limit).outlasts { let all = await session.stop(); given.withLock { $0 = all } }
        return given.withLock { $0 }
    }

    /// Either side, silent from start to end, takes nothing from the other.
    func testASideThatGaveNoSoundDoesNotKeepTheOtherFromBeingTranscribed() async throws {
        for silent in ["Therapist", "Client"] {
            let microphone = SlowSource(), call = SlowSource()
            let session = CaptureSession { _ in (microphone, call) }
            try await session.start(locale: english)
            session.begin()
            try speak("I stopped drinking coffee.", to: silent == "Client" ? microphone : call)
            let segments = await stop(session)
            XCTAssertEqual(segments.map { Transcript.render($0).lowercased().contains("coffee") }, true, "\(silent) silent: \(segments as Any)")
            XCTAssertEqual(session.unfinished, [], "nothing was missed")
        }
    }

    func testPausedOrStoppedBeforeAnythingWasHeardItEndsAtOnce() async throws {
        for pauses in [true, false] {
            let session = CaptureSession { _ in (SlowSource(), SlowSource()) }
            try await session.start(locale: english)
            session.begin()
            if pauses { session.pause() }
            let segments = await stop(session)
            XCTAssertEqual(segments, [])
        }
    }

    /// Canceled while the call's audio is stuck: everything is let go of, that
    /// side too once it comes up, and no recognizer is started for it.
    func testACanceledStartLeavesNothingBehind() async throws {
        weak var microphone: SlowSource?, call: SlowSource?
        let steps = StartTimes()
        do {
            let (mic, stuck) = (SlowSource(), SlowSource(isUp: false))
            (microphone, call) = (mic, stuck)
            let session = CaptureSession { _ in (mic, stuck) }
            let start = Task { try await steps.during { try await session.start(locale: self.english) } }
            for await wait in session.waits where wait == .callAudio { break }
            start.cancel()
            _ = await start.result
        }
        for _ in 0..<200 where microphone != nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(microphone, "the side that was up is never let go of")
        call?.comeUp()
        for _ in 0..<200 where call != nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(call, "the side that came up late is never let go of")
        XCTAssertEqual(StartTimes.last.filter { $0.contains("recognizer started") }.count, 1, "\(StartTimes.last)")
    }

    /// Core Audio is stuck with one side as it stops: that side's words are
    /// kept, as the other's are, and nothing more is taken in meanwhile.
    func testASideThatCannotBeStoppedHoldsUpNothingForLong() async throws {
        let microphone = SlowSource(stopsNever: true), call = SlowSource()
        let session = CaptureSession(patience: .seconds(1)) { _ in (microphone, call) }
        try await session.start(locale: english)
        session.begin()
        try speak("My brother bought seven oranges.", to: microphone)
        try speak("I stopped drinking coffee.", to: call)
        let stopping = Task { await self.stop(session) }
        try await Task.sleep(for: .milliseconds(300))
        try speak("The purple elephant is sleeping.", to: microphone)
        let words = await stopping.value.map { Transcript.render($0).lowercased() }
        XCTAssertTrue(words?.contains("oranges") == true && words?.contains("coffee") == true, words ?? "it never ended")
        XCTAssertFalse(words?.contains("elephant") == true, "it is still heard after Stop")
    }

    /// A recognizer that is far behind is waited for as long as it shows that
    /// it is getting on, which it has to do where nobody speaks, too.
    func testTheRecognizerShowsThatItIsGettingOnThroughSilence() async throws {
        let source = SlowSource(), time = SessionTime()
        time.run()
        let track = Track(source: source, speaker: "Client", transcriber: try await Recognizer.transcriber(locale: english, live: true), time: time) {
            XCTFail("it heard “\($0.text)”")
        }
        try await track.start()
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
        let second = [Float](repeating: 0, count: 16000)
        for _ in 0..<3 {
            let given = ContinuousClock.now
            for _ in 0..<10 { source.fed.feed(second[...], rate: 16000, as: format, heard: nil) }
            for _ in 0..<500 where track.patience.lastSign < given { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertGreaterThan(track.patience.lastSign, given, "it would be given up during a long silence")
        }
        _ = await track.finish()
    }

    /// However long it takes, as long as it is getting on; and not for ever.
    func testPatienceLastsAsLongAsThereAreSigns() async {
        let patience = Patience(.milliseconds(300)), began = ContinuousClock.now
        let slow = await patience.outlasts { for _ in 0..<10 { try? await Task.sleep(for: .milliseconds(100)); patience.sign() } }
        XCTAssertTrue(slow, "work that was getting on was given up")
        XCTAssertGreaterThan(began.duration(to: .now), .seconds(1))
        let stuck = await patience.outlasts { await withUnsafeContinuation { (_: UnsafeContinuation<Void, Never>) in } }
        XCTAssertFalse(stuck)
    }
}
