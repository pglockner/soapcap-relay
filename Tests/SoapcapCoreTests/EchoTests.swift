import XCTest
@testable import SoapcapCore

/// A line somebody said, from `start` on, with a word every 0.35 s.
func said(_ speaker: String, _ start: Double, _ text: String, id: Int = 0) -> Segment {
    let words = text.split(separator: " ").enumerated().map { Segment.Word(String($1), start: start + 0.35 * Double($0)) }
    return Segment(speaker: speaker, start: start, end: start + 0.35 * Double(words.count), id: id, text: text, words: words)
}

/// What the microphone hears of the call goes; whatever the therapist says stays.
final class EchoTests: XCTestCase {
    private func kept(_ segments: [Segment]) -> [String] {
        Transcript.removingEchoes(segments, mic: "Therapist", system: "Client").filter { $0.speaker == "Therapist" }.map(\.text)
    }

    func testATherapistWhoSaysTheClientsWordsBackIsKept() {
        // The client's last word begins at 2.4 s; it is said back at once.
        XCTAssertEqual(kept([said("Client", 1, "I just feel so tired"), said("Therapist", 2.9, "So tired.")]), ["So tired."])
        XCTAssertEqual(kept([said("Client", 1, "I just feel so tired"), said("Therapist", 2.9, "You feel so tired.")]), ["You feel so tired."])
    }

    func testBothSpeakingAtOnceWithDifferentWordsIsKept() {
        XCTAssertEqual(kept([said("Client", 1, "and then I went back to work again"), said("Therapist", 1.2, "I see, and what was that like?")]),
                       ["I see, and what was that like?"])
    }

    func testAnEchoGoesHoweverEitherSideWasCut() {
        let client = [said("Client", 1, "I barely slept at all"), said("Client", 2.75, "last week, honestly.")]
        XCTAssertEqual(kept(client + [said("Therapist", 1.15, "I barely slept at all last week honestly")]), [])
        XCTAssertEqual(kept([said("Client", 1, "I barely slept at all last week, honestly.")]
                            + [said("Therapist", 1.15, "I barely"), said("Therapist", 1.85, "slept at all last"), said("Therapist", 3.25, "week honestly")]), [])
        XCTAssertEqual(kept(client + [said("Therapist", 1.15, "I nearly slept at all last weak honestly")]), [], "two words misheard")
    }

    /// A question longer than a segment is cut in two. The client's answer
    /// takes up its words, and used to take its first half out.
    func testAQuestionCutInTwoIsKeptWhole() {
        let question = [said("Therapist", 1, "What would you like to work on"), said("Therapist", 3.45, "next?")]
        for answered in [3.9, 4.5] {
            XCTAssertEqual(kept(question + [said("Client", answered, "I would like to work on what you said")]).count, 2)
        }
    }

    /// A word sounds once, so it echoes once: in one line, or in the next.
    func testOneWordOfTheClientsIsNotTheEchoOfSeveral() {
        func quick(_ speaker: String, _ start: Double, _ text: String) -> Segment {
            var line = said(speaker, start, text)
            for i in line.words.indices { line.words[i].start = start + 0.1 * Double(i) }
            return line
        }
        XCTAssertEqual(kept([quick("Client", 40, "No, stop."), quick("Therapist", 40.05, "No, no, no, stop talking.")]), ["No, no, no, stop talking."])
        XCTAssertEqual(kept([quick("Client", 40, "No, stop."), quick("Therapist", 40.05, "No, stop."), quick("Therapist", 40.2, "No, stop.")]), ["No, stop."])
    }

    func testNumbersThatOnlyShareTheirDigitsAreDifferent() {
        for (theirs, mine) in [("take 3.5 now", "take 35 now"), ("around 10:30 then", "around 1030 then")] {
            XCTAssertEqual(kept([said("Client", 1, theirs), said("Therapist", 1.1, mine)]), [mine])
            XCTAssertEqual(kept([said("Client", 1, theirs), said("Therapist", 1.1, theirs + ".")]), [])
        }
    }

    func testAWordTheClockCannotPlaceIsNotAnEcho() {
        let client = said("Client", 1, "I barely slept at all"), echo = said("Therapist", 1.15, "I barely slept at all")
        for side in ["Client", "Therapist"] {
            let segments = [client, echo].map { segment in
                var segment = segment
                // Three words of five, on either side: too few are sure to be the same.
                if segment.speaker == side { for i in 0..<3 { segment.words[i].start = nil } }
                return segment
            }
            XCTAssertEqual(kept(segments), [echo.text], side)
        }
    }
}
