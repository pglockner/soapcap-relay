import AVFoundation
import os
import SoapcapCore
import Speech
import XCTest
@testable import SoapcapCapture

/// Both sides by one clock: what is missing from one, or stamped wrongly,
/// puts none of its lines in another place.
final class SessionTimeTests: XCTestCase {
    /// The Mac's clock, set by the test. It doesn't begin at zero.
    private final class Clock: Sendable {
        private let time = OSAllocatedUnfairLock(initialState: 1000.0)
        var now: Double { get { time.withLock { $0 } } set { time.withLock { $0 = newValue } } }
        var session: SessionTime { SessionTime { self.now } }
    }

    // MARK: the arithmetic

    func testSoundFromBeforeTheSessionOrFromAPauseIsLeftOutHoweverLateItComes() throws {
        let clock = Clock(), session = clock.session
        XCTAssertNil(session.place(heard: 1000, length: 0.1))
        session.run()
        XCTAssertNil(session.place(heard: 999.99, length: 0.1), "it was heard before the session began")
        clock.now = 1010
        XCTAssertEqual(try XCTUnwrap(session.place(heard: 1009, length: 0.1)).start, 9, accuracy: 0.001)
        session.rest()
        XCTAssertNil(session.place(heard: 1009.5, length: 0.1))
        clock.now = 1070
        session.run()
        clock.now = 1072
        XCTAssertNil(session.place(heard: 1069, length: 0.1), "it was heard during the pause, and only comes now")
        XCTAssertEqual(try XCTUnwrap(session.place(heard: 1071, length: 0.1)).start, 11, accuracy: 0.001, "the pause isn't counted")
    }

    func testAStampThatIsMissingOrCannotBeRightGivesWayToTheTimeOfArrival() throws {
        let clock = Clock(), session = clock.session
        session.run()
        clock.now = 1020
        for heard in [nil, 0, 900, 5000] as [Double?] {
            let place = try XCTUnwrap(session.place(heard: heard, length: 0.1), "a stamp of \(heard ?? -1) loses the sound")
            XCTAssertEqual(place.start, 19.9, accuracy: 0.001)
            XCTAssertFalse(place.isSure)
        }
    }

    func testTimeStandsStillForAStampThatJumpsBackAndIsRightAgainAfterIt() {
        var times = SoundTimes()
        // A tenth of a second at a time; the one at 5 s is stamped 3 s early.
        for i in 0..<100 { times.add(length: 0.1, start: i == 50 ? 2 : Double(i) / 10, isSure: true) }
        let placed = stride(from: 0, to: 10, by: 0.05).map { times.place($0).time }
        XCTAssertEqual(placed, placed.sorted(), "its words change places")
        XCTAssertEqual(times.place(4.5).time, 4.5, accuracy: 0.01)
        XCTAssertEqual(times.place(5.5).time, 5.5, accuracy: 0.01)
    }

    /// Two devices never run at quite the same speed. An hour and a half in,
    /// at 100 parts in a million, the count would be half a second off.
    func testADeviceThatRunsFastOrSlowKeepsToTheClock() {
        for speed in [0.9999, 1.0001] {
            var times = SoundTimes()
            var given = 0.0
            while given < 5400 { times.add(length: 0.1, start: given * speed, isSure: true); given += 0.1 }
            let end = times.place(5399)
            XCTAssertEqual(end.time, 5399 * speed, accuracy: 0.06)
            XCTAssertTrue(end.isSure, "keeping to the clock counts as a gap")
        }
    }

    /// Only what is sure is good enough to tell an echo by.
    func testAroundAGapAndWithoutAStampNothingIsSure() {
        var times = SoundTimes()
        for i in 0..<50 { times.add(length: 0.1, start: Double(i) / 10, isSure: true) }
        for i in 0..<50 { times.add(length: 0.1, start: 11 + Double(i) / 10, isSure: true) }
        for i in 0..<20 { times.add(length: 0.1, start: 16 + Double(i) / 10, isSure: false) }
        XCTAssertEqual([4, 4.8, 5.2, 6, 11].map { times.place($0).isSure }, [true, false, false, true, false])
        XCTAssertEqual(times.place(5.2).time, 11.2, accuracy: 0.001)
        XCTAssertEqual(times.place(11).time, 17, accuracy: 0.001)
    }

    /// So the echo filter leaves alone what can't be placed.
    func testAWordTheClockIsNotSureOfHasNoTime() throws {
        var text = AttributedString()
        for (i, word) in ["Never", "mind", "that."].enumerated() {
            var one = AttributedString(word + " ")
            one.audioTimeRange = CMTimeRange(start: CMTime(seconds: Double(i), preferredTimescale: 1000), duration: CMTime(seconds: 0.5, preferredTimescale: 1000))
            text += one
        }
        let segment = try XCTUnwrap(Segmenter.segments(in: text, speaker: "Client", place: { ($0 + 10, $0 != 1) }).first)
        XCTAssertEqual(segment.words, [.init("Never", start: 10), .init("mind", start: nil), .init("that.", start: 12)])
        XCTAssertEqual(segment.start, 10)
    }

    func testAConvertedBufferKeepsItsStamp() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        let target = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: false))
        let buffer = try XCTUnwrap(HeardBuffer(pcmFormat: format, frameCapacity: 480))
        buffer.frameLength = 480
        buffer.heard = 12.5
        XCTAssertEqual((try XCTUnwrap(BufferConverter(to: target).convert(buffer)) as? HeardBuffer)?.heard, 12.5)
    }

    // MARK: with the recognizer

    /// A side the test feeds with what it wants heard.
    private final class FedSource: AudioSource, @unchecked Sendable {
        var onProblem: ((String) -> Void)?
        private var hear: ((AVAudioPCMBuffer) -> Void)?
        func start(format: AVAudioFormat, onBuffer: @escaping (AVAudioPCMBuffer) -> Void) async throws {
            let converter = BufferConverter(to: format)
            hear = { converter.convert($0).map(onBuffer) }
        }
        func stop() async { hear = nil }

        func feed(_ samples: ArraySlice<Float>, rate: Double, as format: AVAudioFormat, heard: Double?) {
            // Every second or third sample again, for a device at a higher rate.
            let times = Int(format.sampleRate / rate), frames = samples.count * times
            guard let buffer = HeardBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { return }
            buffer.frameLength = AVAudioFrameCount(frames)
            for channel in 0..<Int(format.channelCount) {
                for i in 0..<frames { buffer.floatChannelData![channel][i] = samples[samples.startIndex + i / times] }
            }
            buffer.heard = heard
            hear?(buffer)
        }
    }

    private static let rate = 16000.0
    private static let lines: [(speaker: String, at: Double, words: String, key: String)] = [
        ("Therapist", 1, "How did you sleep?", "sleep"), ("Client", 4, "Much better, thank you.", "better"),
        ("Therapist", 14, "What do you think helped?", "think"), ("Client", 17, "I stopped drinking coffee.", "coffee"),
        ("Therapist", 20, "And how is your sister?", "sister"), ("Client", 23, "She moved to another city.", "city"),
    ]

    /// Each side's sound for the whole session, spoken into files.
    private func sound() throws -> [String: [Float]] {
        var sides = ["Therapist": [Float](repeating: 0, count: Int(26 * Self.rate)), "Client": [Float](repeating: 0, count: Int(26 * Self.rate))]
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: 1))
        for line in Self.lines {
            let url = FileManager.default.temporaryDirectory.appending(path: "relay-line-\(UUID().uuidString).aiff")
            defer { try? FileManager.default.removeItem(at: url) }
            let say = Process()
            say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            say.arguments = ["-o", url.path, line.words]
            try say.run()
            say.waitUntilExit()
            let file = try AVAudioFile(forReading: url)
            let whole = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
            try file.read(into: whole)
            let spoken = try XCTUnwrap(BufferConverter(to: format).convert(whole))
            for i in 0..<Int(spoken.frameLength) { sides[line.speaker]![Int(line.at * Self.rate) + i] = spoken.floatChannelData![0][i] }
        }
        return sides
    }

    func testTheLinesStayInOrderWhateverASideMisses() async throws {
        let installed = await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47) == "en-US" }
        try XCTSkipUnless(SpeechTranscriber.isAvailable && installed, "the en-US speech model isn't on this Mac")
        let sound = try sound()
        let mono = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: 1))
        let other = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
        /// Who misses what, from when to when; and whether that is a pause, for both.
        let cases: [(name: String, side: String, missing: Range<Double>, isPause: Bool)] = [
            ("nothing missing", "", 0..<0, false), ("a call side that comes up late", "Client", 0..<3.9, false),
            ("the microphone gone for 6 s", "Therapist", 7..<13, false), ("the call gone for 6 s", "Client", 7..<13, false),
            ("a pause", "", 7..<13, true), ("another microphone", "Therapist", 7..<13, false),
            ("no stamps, and the call gone", "Client", 7..<13, false), ("a stamp that jumps back", "Client", 7..<13, false),
        ]
        for (name, side, missing, isPause) in cases {
            let clock = Clock(), microphone = FedSource(), call = FedSource()
            let session = CaptureSession(time: clock.session) { _ in (microphone, call) }
            try await session.start(locale: Locale(identifier: "en-US"))
            let began = clock.now
            session.begin()
            for tick in 0..<260 {
                let at = Double(tick) / 10, from = Int(at * Self.rate), isMissing = missing.contains(at)
                clock.now = began + at
                if isPause, at == missing.lowerBound { session.pause() }
                if isPause, at == missing.upperBound { session.resume() }
                clock.now = began + at + 0.1
                for (source, speaker) in [(microphone, "Therapist"), (call, "Client")] where !isMissing || speaker != side {
                    let changed = name == "another microphone" && speaker == side && at >= missing.upperBound
                    let heard: Double? = name.hasPrefix("no stamps") ? nil : name.hasPrefix("a stamp") && tick == 60 ? began + 2 : began + at
                    source.feed(sound[speaker]![from..<from + Int(Self.rate / 10)], rate: Self.rate, as: changed ? other : mono, heard: heard)
                }
            }
            let segments = await session.stop()
            let turns = Transcript.turns(segments, mic: "Therapist", system: "Client", dedupe: nil)
            XCTAssertEqual(turns.map(\.speaker), Self.lines.map(\.speaker), "\(name): \(Transcript.render(turns))")
            for (turn, line) in zip(turns, Self.lines) {
                XCTAssertTrue(turn.text.lowercased().contains(line.key), "\(name): “\(turn.text)” isn't “\(line.words)”")
                let expected = line.at - (isPause && line.at > missing.lowerBound ? missing.upperBound - missing.lowerBound : 0)
                XCTAssertEqual(turn.start, expected, accuracy: 0.6, "\(name): “\(line.words)” is at the wrong time")
            }
        }
    }
}
