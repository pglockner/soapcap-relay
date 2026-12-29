import AVFoundation
import os
import SoapcapCore
import Speech
import XCTest
@testable import SoapcapCapture

/// Both sides by one clock: what is missing from one, or stamped wrongly,
/// puts none of its lines in another place.
final class SessionTimeTests: XCTestCase {
    // MARK: the arithmetic

    func testSoundFromBeforeTheSessionOrFromAPauseIsLeftOutHoweverLateItComes() throws {
        let clock = TestClock(), session = clock.session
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
        let clock = TestClock(), session = clock.session
        var stamps = Stamps()
        session.run()
        clock.now = 1020
        XCTAssertEqual(stamps.trusted(1019.9, arriving: clock.now), 1019.9)
        for heard in [nil, 0, 900, 5000] as [Double?] { XCTAssertNil(stamps.trusted(heard, arriving: clock.now)) }
        let place = try XCTUnwrap(session.place(heard: nil, length: 0.1))
        XCTAssertEqual(place.start, 19.9, accuracy: 0.001)
        XCTAssertFalse(place.isSure)
    }

    /// Sound held up by a busy Mac keeps its stamp. A source that is always
    /// as late stamps wrongly: by its stamps its first seconds would be lost.
    func testStampsThatAreAlwaysLateAreNotGoneByAndThoseHeldUpAre() {
        var steady = Stamps(), heldUp = Stamps()
        for i in 0..<100 {
            let now = 1000 + Double(i) / 10
            XCTAssertNil(steady.trusted(now - 5, arriving: now))
            XCTAssertEqual(heldUp.trusted(now - 0.1, arriving: now), now - 0.1)
        }
        for late in [2.0, 6] { XCTAssertEqual(heldUp.trusted(1010, arriving: 1010 + late), 1010) }
        // Another device, and that one stamps wrongly.
        for i in 0..<200 { _ = heldUp.trusted(1011 + Double(i) / 10, arriving: 1016 + Double(i) / 10) }
        XCTAssertNil(heldUp.trusted(1031, arriving: 1036))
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

    /// The clock is often put right by a little next to a gap.
    func testASmallAdjustmentBesideAGapDoesNotHideIt() {
        var times = SoundTimes()
        for (length, start) in [(5.0, 0.0), (0.1, 11), (5, 11.2), (0.1, 16.3), (5, 30)] { times.add(length: length, start: start, isSure: true) }
        XCTAssertEqual([4.4, 4.8, 5.3, 5.7, 9.4, 9.8, 10.4, 10.8].map { times.place($0).isSure }, [true, false, false, true, true, false, false, true])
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

        // Several words timed as one, the last of them past a gap.
        text = AttributedString("Never mind that.")
        text.audioTimeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: 2, preferredTimescale: 1000))
        let crossing = try XCTUnwrap(Segmenter.segments(in: text, speaker: "Client", place: { ($0 < 1 ? $0 : $0 + 6, $0 < 1) }).first)
        XCTAssertEqual(crossing.words.map(\.start), [nil, nil, nil])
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

    private static let rate = 16000.0
    private static let lines: [(speaker: String, at: Double, words: String, key: String)] = [
        ("Therapist", 1, "How did you sleep?", "sleep"), ("Client", 4, "Much better, thank you.", "better"),
        ("Therapist", 14, "What do you think helped?", "think"), ("Client", 17, "I stopped drinking coffee.", "coffee"),
        ("Therapist", 20, "And how is your sister?", "sister"), ("Client", 23, "She moved to another city.", "city"),
    ]

    /// Each side's sound for the whole session, spoken into files.
    private func sound() throws -> [String: [Float]] {
        var sides = ["Therapist": [Float](repeating: 0, count: Int(26 * Self.rate)), "Client": [Float](repeating: 0, count: Int(26 * Self.rate))]
        for line in Self.lines {
            let spoken = try FedSource.say(line.words, rate: Self.rate)
            for (i, sample) in spoken.enumerated() { sides[line.speaker]![Int(line.at * Self.rate) + i] = sample }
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
            ("stamps 5 s behind", "Therapist", 0..<0, false),
        ]
        for (name, side, missing, isPause) in cases {
            let clock = TestClock(), microphone = FedSource(), call = FedSource()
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
                    let heard: Double? = name.hasPrefix("no stamps") ? nil : name.hasPrefix("a stamp") && tick == 60 ? began + 2
                        : name.hasPrefix("stamps") && speaker == side ? began + at - 5 : began + at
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
