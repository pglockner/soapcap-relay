import XCTest
@testable import SoapcapDeidentify

private func span(_ text: String, _ piece: String, _ label: String, confidence: Double = 0.9) -> Span {
    Span(text.range(of: piece)!, label, confidence: confidence)
}

/// A detector that reports fixed pieces of whatever text it is given.
private struct ScriptedDetector: PIIDetector {
    var pieces: [(String, String)] = []
    var fails = false
    var seen: @Sendable (String) -> Void = { _ in }

    func spans(in text: String) async throws -> [Span] {
        seen(text)
        if fails { throw CocoaError(.fileNoSuchFile) }
        return pieces.compactMap { piece, label in text.range(of: piece).map { Span($0, label, confidence: 0.9) } }
    }
}

/// The same cases as soapcap's test/deidentify.py.
final class RulesTests: XCTestCase {
    private func found(_ text: String) -> [String] { Rules.spans(in: text).map { "\(text[$0.range])=\($0.label)" } }

    func testAMonthTakesItsDayAndLowercaseMayIsLeft() {
        XCTAssertEqual(found("born March 14th, I may go"), ["March 14th=DATE"])
    }

    func testLongNumbersArePhonesOrIDs() {
        XCTAssertEqual(found("call 555-0199 or 988"), ["555-0199=PHONE"])
        XCTAssertEqual(found("id 123-456789"), ["123-456789=ID_NUM"])
    }

    func testRangesHoldAfterAnEmDashAndAnEmoji() {
        let text = "fine — really 👍🏽 — until August 3rd, call 555-0199"
        XCTAssertEqual(found(text), ["August 3rd=DATE", "555-0199=PHONE"])
    }
}

final class RedactorTests: XCTestCase {
    func testTheSameTextGetsTheSameToken() {
        let text = "Ana met Ben. Ana left."
        let spans = [Span(text.range(of: "Ana")!, "FIRST_NAME"), span(text, "Ben", "FIRST_NAME"),
                     Span(text.range(of: "Ana", options: .backwards)!, "FIRST_NAME")]
        let (out, summary) = Redactor.redact(text, spans)
        XCTAssertEqual(out, "[FIRST_NAME_1] met [FIRST_NAME_2]. [FIRST_NAME_1] left.")
        XCTAssertEqual(summary, "3 identifying details replaced (first name)")
    }

    func testANestedSpanIsDropped() {
        let text = "my sister Camila has"
        let spans = [span(text, "Camila", "FIRST_NAME"), span(text, "ila", "FIRST_NAME", confidence: 0.99)]
        XCTAssertEqual(Redactor.redact(text, spans).text, "my sister [FIRST_NAME_1] has")
    }

    func testTheLongerSpanWinsAtTheSameStart() {
        let text = "call 555-0233 now"
        let spans = [span(text, "555-0233", "PHONE", confidence: 1), span(text, "555", "PHONE", confidence: 0.6)]
        XCTAssertEqual(Redactor.redact(text, spans.reversed()).text, "call [PHONE_1] now")
    }

    func testNothingFound() {
        XCTAssertEqual(Redactor.redact("hello", []).text, "hello")
        XCTAssertEqual(Redactor.redact("hello", []).summary, "no identifying details found")
    }

    func testTheSummaryCountsEachCategoryInOrderOfAppearance() {
        let text = "Ana, 555-0199, Ben"
        let spans = [span(text, "Ben", "FIRST_NAME"), span(text, "555-0199", "PHONE"), span(text, "Ana", "FIRST_NAME")]
        XCTAssertEqual(Redactor.redact(text, spans).summary, "3 identifying details replaced (first name, phone)")
    }
}

final class SpanFilterTests: XCTestCase {
    func testClockTimesAreLeftInTheText() {
        let text = "we met 3:00 to 3:50, call Ana"
        let usable = SpanFilter.usable([span(text, "3:00", "TIME"), span(text, "3:50", "TIME"), span(text, "Ana", "FIRST_NAME")], in: text)
        XCTAssertEqual(usable.map(\.label), ["FIRST_NAME"])
        XCTAssertEqual(Redactor.redact(text, usable).text, "we met 3:00 to 3:50, call [FIRST_NAME_1]")
    }

    func testDatesAreStillRedacted() {
        let text = "on 03/05 at noon"
        XCTAssertEqual(Redactor.redact(text, SpanFilter.usable([span(text, "03/05", "DATE")], in: text)).text, "on [DATE_1] at noon")
    }

    func testAOneCharacterSpanIsDropped() {
        let text = "I haven't seen Ana"
        XCTAssertEqual(SpanFilter.usable([span(text, "t", "FIRST_NAME"), span(text, "Ana", "FIRST_NAME")], in: text).count, 1)
    }

    func testASpanGivesBackTheSentencesPunctuationSoItsRepeatsAreCaught() {
        let text = "It's Mary. Later Mary said hi."
        let usable = SpanFilter.usable([span(text, "Mary.", "USERNAME")], in: text)
        XCTAssertEqual(usable.map { String(text[$0.range]) }, ["Mary"])
        let all = usable + RepeatNames.spans(in: text, found: usable)
        XCTAssertEqual(Redactor.redact(text, SpanFilter.removingOverlaps(all)).text, "It's [USERNAME_1]. Later [USERNAME_1] said hi.")
    }

    func testASpanRightBesideAnotherIsApartFromIt() {
        let text = "abcdef"
        func span(_ part: String) -> Span { Span(text.range(of: part)!, "X") }
        XCTAssertEqual(SpanFilter.apart(["ab", "bc", "de", "ef"].map(span), from: [span("cd")]).map { String(text[$0.range]) }, ["ab", "ef"])
    }

    func testASpanIsSplitAtALineBreak() {
        let text = "at 12 Elm\nStreet today"
        let pieces = SpanFilter.splitAtLineBreaks([span(text, "12 Elm\nStreet", "STREET_ADDRESS")], in: text)
        XCTAssertEqual(pieces.map { String(text[$0.range]) }, ["12 Elm", "Street"])
    }

    func testAMergedSpanKeepsTheSurerLabelAndASpanInsideChangesNothing() {
        let text = "call 555 201 4477 today"
        func labels(_ first: String, _ a: Double, _ second: String, _ b: Double) -> String {
            let spans = [Span(text.range(of: first)!, "SSN", confidence: a), Span(text.range(of: second)!, "PHONE_NUMBER", confidence: b)]
            return Redactor.redact(text, SpanFilter.mergingOverlaps(spans)).text
        }
        XCTAssertEqual(labels("555 201", 0.6, "201 4477", 0.9), "call [PHONE_NUMBER_1] today")
        XCTAssertEqual(labels("555 201", 0.9, "201 4477", 0.6), "call [SSN_1] today")
        XCTAssertEqual(labels("201", 0.9, "555 201 4477", 0.7), "call [PHONE_NUMBER_1] today")
    }
}

final class RepeatNamesTests: XCTestCase {
    func testAMissedRepeatIsCaughtAsAWholeWord() {
        let text = "Sam called. The Sam dinner, not the Samuel one."
        let found = RepeatNames.spans(in: text, found: [Span(text.range(of: "Sam")!, "FIRST_NAME")])
        XCTAssertEqual(found.map { text.distance(from: text.startIndex, to: $0.range.lowerBound) }, [0, 16])
        XCTAssertEqual(Set(found.map { String(text[$0.range]) }), ["Sam"])
    }

    func testANameTakenForAUsernameIsCaughtAgainToo() {
        // From a test session: the model called the first Mary a username and missed the second.
        let text = "It's Mary. Mary. Okay."
        let found = RepeatNames.spans(in: text, found: [span(text, "Mary", "USERNAME")])
        XCTAssertEqual(found.map { text.distance(from: text.startIndex, to: $0.range.lowerBound) }, [5, 11])
        XCTAssertEqual(Set(found.map(\.label)), ["USERNAME"])
    }

    func testOtherCategoriesAreNotRepeated() {
        let text = "at noon, around noon"
        XCTAssertEqual(RepeatNames.spans(in: text, found: [span(text, "noon", "TIME")]), [])
    }

    /// The model's findings don't always begin and end with the name.
    func testAFindingThatTakesInAHyphenOrAPossessiveIsStillThatName() {
        let text = "Ana Smith-Jones's dog. Ben's. Ben and Jones."
        let found = [span(text, "-Jones", "LAST_NAME"), span(text, "Ben's", "FIRST_NAME")]
        XCTAssertEqual(Redactor.redact(text, RepeatNames.spans(in: text, found: found)).text,
                       "Ana [LAST_NAME_1]'s dog. [FIRST_NAME_1]'s. [FIRST_NAME_1] and [LAST_NAME_2].")
    }

    func testANameWithPunctuationInItIsMatchedLiterally() {
        let text = "Ms. O'Neil-Reyes (again O'Neil-Reyes)"
        XCTAssertEqual(RepeatNames.spans(in: text, found: [span(text, "O'Neil-Reyes", "LAST_NAME")]).count, 2)
    }

    /// As Deidentifier puts them together: the names found give way to what
    /// RepeatNames says is to go for them.
    private func redacted(_ text: String, _ found: [Span]) -> String {
        let others = found.filter { !Deidentifier.nameLabels.contains($0.label) }
        return Redactor.redact(text, SpanFilter.mergingOverlaps(others + RepeatNames.spans(in: text, found: found))).text
    }

    /// Or a barely found name would outrank whatever it overlaps.
    func testARepeatIsOnlyAsSureAsTheFindingItRepeats() {
        let address = "123 Oak Lane is near."
        XCTAssertEqual(redacted(address, [span(address, "123 Oak", "STREET_ADDRESS", confidence: 0.99),
                                          span(address, "Oak Lane", "FIRST_NAME", confidence: 0.51)]),
                       "[STREET_ADDRESS_1] is near.")
        // Found twice under two labels: the surer one goes for both.
        let twice = "Jordan and Jordan."
        let second = Span(twice.range(of: "Jordan", options: .backwards)!, "LAST_NAME", confidence: 0.6)
        XCTAssertEqual(redacted(twice, [span(twice, "Jordan", "FIRST_NAME"), second]), "[FIRST_NAME_1] and [FIRST_NAME_1].")
    }

    /// A part and a plural come from the joined name too, however the parts
    /// were found by themselves.
    func testAPartAndAPluralAreAsSureAsTheSurestNameTheyComeFrom() {
        let text = "Jones saw Smith-Jones and the Joneses."
        XCTAssertEqual(redacted(text, [span(text, "Jones", "LAST_NAME", confidence: 0.6),
                                       span(text, "Smith-Jones", "FIRST_NAME", confidence: 0.9)]),
                       "[FIRST_NAME_1] saw [FIRST_NAME_2] and the [FIRST_NAME_1].")
        let found = RepeatNames.spans(in: text, found: [span(text, "Smith-Jones", "FIRST_NAME", confidence: 0.9)])
        XCTAssertEqual(found.map(\.confidence), [0.9, 0.9, 0.9])
    }
}

/// The scripted detector finds each piece once, where it stands first; the
/// rest is what following a place adds.
final class RepeatPlacesTests: XCTestCase {
    func testAPlaceGoesWhereverItStandsButNotTheOrdinaryWord() async throws {
        try await check("He lives in Reading. I sat reading.\nReading's far, not Readington. A Reading-based firm.", [("Reading", "LOCATION")],
                        "He lives in [LOCATION_1]. I sat reading.\n[LOCATION_1]'s far, not Readington. A [LOCATION_1]-based firm.")
        try await check("From LA. A COLA in LA. By the lake, that lake.", [("LA", "LOCATION"), ("lake", "LOCATION")],
                        "From [LOCATION_1]. A COLA in [LOCATION_1]. By the [LOCATION_2], that lake.")
        try await check("In L.A. for U.C.L.A. and L.A.X., an LPA, then L.A. again.", [("L.A.", "LOCATION")],
                        "In [LOCATION_1]. for U.C.L.A. and L.A.X., an LPA, then [LOCATION_1]. again.")
        // A lost space hides neither.
        try await check("In Boston. In Boston.I like it. In L.A. and hot.L.A. again.", [("Boston", "LOCATION"), ("L.A.", "LOCATION")],
                        "In [LOCATION_1]. In [LOCATION_1].I like it. In [LOCATION_2]. and hot.[LOCATION_2]. again.")
        // Unlike a name, neither its plural nor what is joined to it.
        try await check("Stratford-Upon-Avon, then Paris. Two Parises. Avon is nice.", [("Stratford", "LOCATION"), ("Paris", "LOCATION")],
                        "[LOCATION_1]-Upon-Avon, then [LOCATION_2]. Two Parises. Avon is nice.")
    }

    /// One place, one number, however it is typed.
    func testApostrophesAndAccentsAreReadEitherWay() async throws {
        try await check("From Côte d'Ivoire to Côte d’Ivoire and Co\u{302}te d'Ivoire.", [("Côte d'Ivoire", "LOCATION")],
                        "From [LOCATION_1] to [LOCATION_1] and [LOCATION_1].")
    }

    func testAPlaceOfSeveralWordsIsFollowedAsAWhole() async throws {
        try await check("In San Diego, again San Diego. San Jose, Diego and a New one.", [("San Diego", "LOCATION")],
                        "In [LOCATION_1], again [LOCATION_1]. San Jose, Diego and a New one.")
        // One place inside a longer one that was found, and the other way round.
        try await check("York, then New York and York. New York.", [("York", "LOCATION"), ("New York", "LOCATION")],
                        "[LOCATION_1], then [LOCATION_2] and [LOCATION_1]. [LOCATION_2].")
    }

    /// As the model does it: "New" of "New Zealand", and nothing else.
    func testTheBeginningOfAPlaceIsNotFollowedByItself() async throws {
        try await check("To New Zealand. New shoes, New Year. Is New Zealand far?", [("New", "LOCATION")],
                        "To [LOCATION_1]. New shoes, New Year. Is [LOCATION_1] far?")
        try await check("To West Palm Beach Monday. West of it. West Palm Beach is dry.", [("West", "LOCATION")],
                        "To [LOCATION_1] Monday. West of it. [LOCATION_1] is dry.")
        try await check("From St. Louis to St. Paul on Oak St. and St. Louis.", [("St.", "LOCATION")], "From [LOCATION_1] to St. Paul on Oak St. and [LOCATION_1].")
        try await check("From Ft. Worth to Mt. Rainier and East St. Louis.", [("Ft.", "LOCATION"), ("Mt.", "LOCATION"), ("East St.", "LOCATION")],
                        "From [LOCATION_1] to [LOCATION_2] and [LOCATION_3].")
        // It takes in nothing that can't be more of a place, or already goes.
        for rest in [" Monday", " A.A. group", " AA group", " Dr. Kim", " I went", "\nHaven", ", Haven"] {
            try await check("Up North\(rest). North of here.", [("North", "LOCATION")], "Up [LOCATION_1]\(rest). North of here.")
        }
        try await check("In New York. New York.", [("New", "LOCATION"), ("York", "LAST_NAME")], "In [LOCATION_1] [LAST_NAME_1]. New [LAST_NAME_1].")
    }

    /// Whatever stands after it, however often.
    func testAnyOtherPlaceTakesInNothing() async throws {
        for next in ["Monday", "Mom", "A.A.", "AA", "D.C.", "Dr. Kim", "Medical Center"] {
            try await check("In Denver \(next) rang. In Denver \(next) cried. Denver was nice.", [("Denver", "LOCATION")],
                            "In [LOCATION_1] \(next) rang. In [LOCATION_1] \(next) cried. [LOCATION_1] was nice.")
        }
        // Nor a place made of two beginnings, found whole or in part.
        for (place, found) in [("Little Rock", "Little Rock"), ("Little Rock", "Little"), ("Cape Coral", "Cape Coral"), ("Silver Spring", "Silver Spring"), ("Salt Lake", "Salt Lake")] {
            try await check("In \(place) Mom called. \(place) is hot.", [(found, "LOCATION")], "In [LOCATION_1] Mom called. [LOCATION_1] is hot.")
        }
    }

    /// Whatever else goes keeps its token, also where a place is a part of it.
    func testNothingElseThatGoesIsChangedByAPlace() async throws {
        try await check("Mr. York left New York. New York is loud.", [("York", "LAST_NAME"), ("New York", "LOCATION")],
                        "Mr. [LAST_NAME_1] left [LOCATION_1]. New [LAST_NAME_1] is loud.")
        try await check("In Boston, at 5 Boston Road, not 7 Boston Road.", [("Boston", "LOCATION"), ("5 Boston Road", "STREET_ADDRESS")],
                        "In [LOCATION_1], at [STREET_ADDRESS_1], not 7 [LOCATION_1] Road.")
    }

    /// An address may be anything, down to "Main Street", so it isn't followed.
    func testAStreetAddressIsNotFollowed() async throws {
        try await check("On Main Street. That main street, Main Street.", [("Main Street", "STREET_ADDRESS")], "On [STREET_ADDRESS_1]. That main street, Main Street.")
    }

    /// The model took one word for a place here and for a person there.
    func testAWordFoundAsANameStaysOneWhereverTheModelDidNotCallItAPlace() async throws {
        let text = "I flew to Jordan. Then Jordan rang. Ask Jordan."
        let place = text.range(of: "Jordan")!, name = text.range(of: "Jordan", range: place.upperBound..<text.endIndex)!
        let spans = [Span(place, "LOCATION", confidence: 0.9), Span(name, "FIRST_NAME", confidence: 0.6)]
        let made = try await Deidentifier(detector: FixedDetector(found: spans)).deidentify(text, kind: .note)
        XCTAssertEqual(made.text, "I flew to [LOCATION_1]. Then [FIRST_NAME_1] rang. Ask [FIRST_NAME_1].")
    }
}

final class InitialsTests: XCTestCase {
    func testInitialsWithPeriodsGo() async throws {
        try await check("J.D. rang. J.D.'s wife, J.D, and P.J. Miller.", [], "[INITIALS_1]. rang. [INITIALS_1].'s wife, [INITIALS_1], and [INITIALS_2]. Miller.")
    }

    /// To lose one of these changes the note.
    func testWhatANoteIsAboutIsNobodysInitials() async throws {
        for said in ["A.A.", "N.A.", "O.A.", "E.R.", "S.I.", "H.I.", "D.V.", "S.A.", "E.D.", "O.D.", "P.T.", "R.X.", "D.X.", "V.A.", "M.D.", "D.O.", "N.P.", "R.N.", "P.A.",
                     "B.P.", "U.S.", "D.C.", "O.C.D.", "P.T.S.D.", "C.B.T", "O. C. D."] {
            try await check("It was \(said) again.", [], "It was \(said) again.")
        }
        for said in ["e.g. this", "at 9 p.m.", "3.5 or 1.0", "Plan B. I took vitamin D. A week later", "got a B. D. said so", "plan B.Then", "OCD, ER, JD"] {
            try await check(said, [], said)
        }
    }

    /// Whatever the model found there stands, however unsure it was.
    func testInitialsGiveWayToAnythingFound() async throws {
        try await check("From C.A. to C.A. again.", [("C.A.", "LOCATION")], "From [LOCATION_1]. to [LOCATION_1]. again.")
        // Overlapped in part, they join nothing and split nobody in two.
        try await check("Dr. J.D. Smith rang. D. Smith left.", [("D. Smith", "LAST_NAME")], "Dr. J.[LAST_NAME_1] rang. [LAST_NAME_1] left.")
        let text = "J.D. rang. J.D. left.", unsure = Span(text.range(of: "J.D")!, "FIRST_NAME", confidence: 0.5)
        let made = try await Deidentifier(detector: FixedDetector(found: [unsure])).deidentify(text, kind: .note)
        XCTAssertEqual(made.text, "[FIRST_NAME_1]. rang. [FIRST_NAME_1]. left.")
        XCTAssertTrue(made.namesFound)
    }

    /// Or the warning that no names were found, by which a model that has
    /// stopped working is noticed, would stay away.
    func testInitialsAreNoNameTheModelFound() async throws {
        let made = try await Deidentifier(detector: ScriptedDetector()).deidentify("J.D. rang.", kind: .note)
        XCTAssertFalse(made.namesFound)
    }

    /// Nor of a name the model found so.
    func testThePossessiveOfInitialsIsNoWordToPick() async throws {
        for pieces in [[], [("J.D.", "FIRST_NAME")]] {
            let made = try await Deidentifier(detector: ScriptedDetector(pieces: pieces)).transcript("Client: J.D.'s wife, J.D.’s dog, J.D.'S cat, J.D.'so what.")
            XCTAssertEqual(Removal(made).pieces(ofTurn: 0).filter { $0.kind == .word }.map(\.text), ["wife", "dog", "cat", "so", "what"])
        }
    }
}

/// `text` as it comes out when each of `pieces` is found once.
private func check(_ text: String, _ pieces: [(String, String)], _ expected: String, line: UInt = #line) async throws {
    let made = try await Deidentifier(detector: ScriptedDetector(pieces: pieces)).deidentify(text, kind: .note)
    XCTAssertEqual(made.text, expected, line: line)
}

private struct FixedDetector: PIIDetector {
    let found: [Span]
    func spans(in text: String) async throws -> [Span] { found }
}

/// The label handling soapcap's test/run.sh checks with stub helpers.
final class DeidentifierTests: XCTestCase {
    func testSpeakerLabelsAreNeverSentToTheDetectorOrReplaced() async throws {
        let seen = Seen()
        let detector = ScriptedDetector(pieces: [("Sarah", "FIRST_NAME"), ("Camila", "FIRST_NAME")]) { seen.text = $0 }
        let result = try await Deidentifier(detector: detector)
            .deidentify("Sarah: hi there, with Camila.\nClient: Sarah said so.", kind: .transcript)
        XCTAssertEqual(seen.text, "hi there, with Camila.\nSarah said so.")
        XCTAssertEqual(result.text, "Sarah: hi there, with [FIRST_NAME_1].\nClient: [FIRST_NAME_2] said so.")
        XCTAssertEqual(result.summary, "2 identifying details replaced (first name)")
    }

    func testInANoteTheTextBeforeAColonIsRedactedToo() async throws {
        let detector = ScriptedDetector(pieces: [("Camila", "FIRST_NAME")])
        let result = try await Deidentifier(detector: detector)
            .deidentify("PLAN:\nCamila will call on Friday: she agreed.", kind: .note)
        XCTAssertEqual(result.text, "PLAN:\n[FIRST_NAME_1] will call on Friday: she agreed.")
    }

    func testNothingFoundLeavesTheTextUnchanged() async throws {
        let result = try await Deidentifier(detector: ScriptedDetector()).deidentify("Therapist: How was your week", kind: .transcript)
        XCTAssertEqual(result, Deidentified(text: "Therapist: How was your week", summary: "no identifying details found", namesFound: false))
    }

    func testOnlyANameCountsAsANameFound() async throws {
        let text = "Client: On March 4th I rang 555-0199 and wrote to me@example.com."
        let others = try await Deidentifier(detector: ScriptedDetector(pieces: [("me@example.com", "EMAIL")])).deidentify(text, kind: .transcript)
        XCTAssertFalse(others.namesFound)
        XCTAssertTrue(others.summary.hasPrefix("3 identifying details replaced"), others.summary)
        let username = try await Deidentifier(detector: ScriptedDetector(pieces: [("Mary", "USERNAME")])).deidentify("Client: It's Mary.", kind: .transcript)
        XCTAssertTrue(username.namesFound)
        // A name the redactor dropped inside a longer span wasn't replaced as a name.
        let inside = try await Deidentifier(detector: ScriptedDetector(pieces: [("me@example.com", "EMAIL"), ("me", "FIRST_NAME")]))
            .deidentify("Client: write to me@example.com", kind: .transcript)
        XCTAssertFalse(inside.namesFound)
    }

    func testAFailingDetectorThrowsInsteadOfPassingTextThrough() async {
        do {
            _ = try await Deidentifier(detector: ScriptedDetector(fails: true)).deidentify("Therapist: Hi Sarah", kind: .transcript)
            XCTFail("expected a throw")
        } catch {}
    }

    func testRulesAndRepeatsAreAddedToWhatTheDetectorFinds() async throws {
        let detector = ScriptedDetector(pieces: [("Sam", "FIRST_NAME"), ("3:00", "TIME")])
        let result = try await Deidentifier(detector: detector)
            .deidentify("Client: Sam rang at 3:00 on March 4th from 555-0199.\nClient: The Sam thing — again.", kind: .transcript)
        XCTAssertEqual(result.text, "Client: [FIRST_NAME_1] rang at 3:00 on [DATE_1] from [PHONE_1].\nClient: The [FIRST_NAME_1] thing — again.")
    }

    func testTheNumberOfLinesNeverChanges() async throws {
        let text = "A: lives at 12 Elm\nB: Street, he said\n\nB: ok"
        let detector = ScriptedDetector(pieces: [("12 Elm\nStreet", "STREET_ADDRESS")])
        let result = try await Deidentifier(detector: detector).deidentify(text, kind: .transcript)
        XCTAssertEqual(result.text, "A: lives at [STREET_ADDRESS_1]\nB: [STREET_ADDRESS_2], he said\n\nB: ok")
    }

    func testEmptyTextSkipsTheDetector() async throws {
        let result = try await Deidentifier(detector: ScriptedDetector(fails: true)).deidentify("\n", kind: .note)
        XCTAssertEqual(result.text, "\n")
    }
}

private final class Seen: @unchecked Sendable { var text = "" }
