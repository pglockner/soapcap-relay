import SoapcapDeidentify
import SoapcapPII
import XCTest

/// What de-identifying hands on, and what it leaves alone. That nothing else
/// can make a de-identified transcript is checked on the built modules, in
/// Checks/source.py.
final class DeidentifyTests: XCTestCase {
    private let roles = Set(SpeakerRole.allCases.map { $0.rawValue.lowercased() } + ["therapist", "client", "clinician"])

    func testC1_theTranscriptIsWhatDeidentifyingLeft() async throws {
        let made = try await deidentified(["Therapist: Hi Bob, call 555-0133-99.", "Client: Bob's fine, in March."], finding: ["Bob": "FIRST_NAME"])
        XCTAssertEqual(made.text, "Therapist: Hi [FIRST_NAME_1], call [ID_NUM_1].\nClient: [FIRST_NAME_1]'s fine, in [DATE_1].")
        XCTAssertEqual(made.lines.map(\.speaker), [.therapist, .client])
        XCTAssertTrue(made.namesFound)
        XCTAssertFalse(made.summary.isEmpty)
    }

    func testC1_aFailingModelGivesNoTranscript() async {
        let detector = WordDetector(["Bob": "FIRST_NAME"])
        detector.fail(with: Stopped())
        do {
            let made = try await Deidentifier(detector: detector).transcript("Therapist: Hi Bob")
            XCTFail("a model that failed still gave “\(made.text)”")
        } catch {}
    }

    /// A label isn't read by the model, so one that isn't a role mustn't
    /// pass for a label.
    func testC6_aNameInTheLabelsPlaceIsNotLeftIn() async throws {
        let made = try await deidentified(["Dana Whitlock: Hi there.", "Client: She said: Dana Whitlock did."],
                                          finding: ["Dana": "FIRST_NAME", "Whitlock": "LAST_NAME"])
        XCTAssertFalse(made.text.isEmpty)
        XCTAssertFalse(made.text.contains("Dana") || made.text.contains("Whitlock"), made.text)
        XCTAssertEqual(made.lines.last?.speaker, .client)
        XCTAssertTrue(made.text.contains("Hi there."), "the words are kept: \(made.text)")
    }

    func testC7_roleWordsAreNotSomeonesOccupation() async throws {
        for role in roles.sorted() {
            for said in [role, role.capitalized, role + "s"] {
                let line = "Client: My \(said) was a plumber once."
                let made = try await deidentified([line], finding: [said: "OCCUPATION", "plumber": "OCCUPATION"])
                XCTAssertEqual(made.text, "Client: My \(said) was a [OCCUPATION_1] once.")
            }
        }
    }

    func testC7_aRealOccupationStillGoes() async throws {
        // One with a role word in it is a real one too.
        for job in ["nurse", "warehouse manager", "massage therapist", "client services manager"] {
            let made = try await deidentified(["Client: I'm a \(job), and my therapist knows."], finding: [job: "OCCUPATION"])
            XCTAssertEqual(made.text, "Client: I'm a [OCCUPATION_1], and my therapist knows.")
        }
    }

    /// The same with the model itself, on words it was seen to take for an
    /// occupation. It only reads the model, wherever SOAPCAP_DEIDENTIFY_MODEL says.
    func testC7_withTheRealModel() async throws {
        try XCTSkipUnless(ModelFiles.isReady(), "the de-identification model isn't on this Mac")
        let lines = ["Therapist: As your therapist I'd like to check in. You told Jordan Fitzgerald you work as a plumber?",
                     "Client: Yes, I'm a plumber. My last therapist was a clinician at a clinic, and every client there knew the therapist."]
        let made = try await Deidentifier(detector: OpenMedDetector()).transcript(lines.joined(separator: "\n"))
        for role in ["therapist", "clinician", "client"] {
            let there = lines.joined(separator: "\n").lowercased().components(separatedBy: role).count
            XCTAssertEqual(made.text.lowercased().components(separatedBy: role).count, there, "“\(role)” was replaced: \(made.text)")
        }
        XCTAssertFalse(made.text.contains("plumber"), made.text)
        XCTAssertFalse(made.text.contains("Jordan") || made.text.contains("Fitzgerald"), made.text)
    }

    // MARK: C9: the whole of a name, and its plural

    /// De-identifies `lines`, in which the model finds what stands between
    /// ‹ and › and nothing else: ‹Smith› is a last name, ‹f:Pat› a first
    /// name, ‹u:mary› a user name and ‹c:Paris› a place.
    private func found(_ lines: [String]) async throws -> DeidentifiedTranscript {
        let labels = ["f": "FIRST_NAME", "u": "USERNAME", "c": "CITY"]
        var plain: [String] = [], marks: [MarkDetector.Mark] = []
        for line in lines {
            var out = ""
            for (i, part) in line.split(separator: "‹", omittingEmptySubsequences: false).enumerated() {
                guard i > 0, let end = part.firstIndex(of: "›") else { out += part; continue }
                let named = part[..<end].split(separator: ":"), word = String(named.last!)
                marks.append(.init(line: plain.count, at: out.count, count: word.count, label: named.count > 1 ? labels[String(named[0])]! : "LAST_NAME"))
                out += word + part[part.index(after: end)...]
            }
            plain.append(out)
        }
        return try await Deidentifier(detector: MarkDetector(lines: plain, marks: marks)).transcript(plain.map { "Client: \($0)" }.joined(separator: "\n"))
    }

    /// The words as they come out, with [N] for the token of any name: which
    /// kind of name it is called is the model's to say.
    private func out(_ made: DeidentifiedTranscript) -> [String] {
        made.lines.map { $0.words.replacing(#/\[(FIRST_NAME|LAST_NAME|USERNAME)_\d+\]/#, with: "[N]") }
    }

    private func check(_ what: String, _ lines: [String], _ expected: [String], line: UInt = #line) async throws {
        let made = try await found(lines)
        XCTAssertEqual(out(made), expected, what, line: line)
    }

    func testC9_aNameTakesInTheRestOfTheWordItIsJoinedInto() async throws {
        try await check("the other half", ["I met ‹Smith›-Jones today."], ["I met [N] today."])
        try await check("the half before it", ["I met Smith-‹Jones› today."], ["I met [N] today."])
        try await check("both halves were found", ["I met ‹Smith›-‹Jones› today."], ["I met [N] today."])
        try await check("on both sides", ["Dr. Anne-‹f:Marie›-Louise rang."], ["Dr. [N] rang."])
        try await check("more than one part to a side", ["‹Smith›-Jones-Brown met Brown-Jones-‹Smith›."], ["[N] met [N]."])
        try await check("what an apostrophe joins", ["Is O'‹Brien› in? Or O’‹Brien›, D'‹Angelo›."], ["Is [N] in? Or [N], [N]."])
        try await check("an apostrophe and a hyphen", ["Ask ‹Smith›-O'Brien, O'‹Neil›-Reyes."], ["Ask [N], [N]."])
        try await check("letters written straight onto it", ["The form says O‹Brien›, and Mc‹Donald› and ‹f:De›Shawn."], ["The form says [N], and [N] and [N]."])
        try await check("a part of a name", ["Cam‹f:ila› rang ‹f:Cam›ila."], ["[N] rang [N]."])
        try await check("other letters", ["José-‹María› met ‹Núñez›-García."], ["[N] met [N]."])
        try await check("beside another name", ["‹f:Pat› ‹Smith›-Jones rang."], ["[N] [N] rang."])
        try await check("a full name found as one", ["‹Pat Smith›-Jones rang."], ["[N] rang."])
        try await check("elsewhere, once it was found alone", ["‹Smith› rang.", "Then Smith-Jones did, and Jones-Smith."], ["[N] rang.", "Then [N] did, and [N]."])
    }

    func testC9_whatIsNotPartOfTheNameStays() async throws {
        try await check("a possessive", ["‹Smith›-Jones's car, O'‹Brien›’s dog, ‹Smith›'s."], ["[N]'s car, [N]’s dog, [N]'s."])
        try await check("a part in small letters", ["A ‹Smith›-like man, non-‹Smith›, anti-‹Smith›-Jones."], ["A [N]-like man, non-[N], anti-[N]."])
        try await check("a short form", ["‹f:Sam›'ll come, and ‹f:Sam›’d stay."], ["[N]'ll come, and [N]’d stay."])
        try await check("quotation marks", ["He said '‹Smith›' and ‘‹Smith›’."], ["He said '[N]' and ‘[N]’."])
        try await check("a dash", ["‹Smith› - Then he left. ‹Smith›—Then he came, ‹Smith› – Yes."], ["[N] - Then he left. [N]—Then he came, [N] – Yes."])
        try await check("the next word", ["‹Smith› Jones, ‹Smith›. Jones"], ["[N] Jones, [N]. Jones"])
        try await check("the next turn", ["I saw ‹Smith›", "Jones was there"], ["I saw [N]", "Jones was there"])
    }

    func testC9_eachPartOfItIsANameToo() async throws {
        try await check("alone", ["‹Smith›-Jones came.", "Jones left, and Smith, and Jones's son."], ["[N] came.", "[N] left, and [N], and [N]'s son."])
        try await check("before it", ["Jones left. Then ‹Smith›-Jones came."], ["[N] left. Then [N] came."])
        try await check("two letters", ["‹f:Anne›-Jo came. Jo left."], ["[N] came. [N] left."])
        try await check("one letter is not", ["O'‹Brien› came. O well, Brien left, plan O."], ["[N] came. O well, [N] left, plan O."])
        try await check("a small word that looks like it is not", ["‹f:Will›-Grace came. He will, by grace."], ["[N] came. He will, by grace."])
        try await check("nor is a longer one", ["‹Smith›-Jones came. Jonesville did not."], ["[N] came. Jonesville did not."])
    }

    func testC9_thePluralOfANameGetsItsToken() async throws {
        for (lines, plurals) in [
            (["‹Smith› rang.", "The Smiths did, all the Smiths."], 2), (["The Smiths rang. Then ‹Smith› did."], 1),
            (["‹Jones› rang.", "The Joneses did."], 1), (["‹Ross›, the Rosses."], 1), (["‹Lopez›, the Lopezes."], 1), (["‹Walsh›, the Walshes."], 1),
            (["‹f:Sam› is one of two Sams."], 1), (["‹u:Mary› is one of three Marys."], 1),
            // The model found the plural itself.
            (["‹Smith› and all the ‹Smiths›."], 1),
            (["‹Smith-Jones›, of the Smith-Joneses."], 1),
        ] {
            let made = try await found(lines), tokens = made.text.matches(of: #/\[[A-Z_]+_\d+\]/#).map { String($0.output) }
            XCTAssertEqual(tokens.count, plurals + 1, "\(lines): \(made.text)")
            XCTAssertEqual(Set(tokens).count, 1, "\(lines): the plural has a token of its own: \(made.text)")
        }
        // Of a part, which is a name found.
        try await check("of a part", ["‹Smith›-Jones came. The Joneses and the Smiths did."], ["[N] came. The [N] and the [N] did."])
        try await check("with an apostrophe after it", ["‹Smith›. The Smiths' house."], ["[N]. The [N]' house."])
        try await check("no small word is one", ["‹f:Will› signed the wills. He wills it, and Will knows."], ["[N] signed the wills. He wills it, and [N] knows."])
    }

    func testC9_longerWordsThatBeginWithTheNameStay() async throws {
        try await check("longer words", ["‹Smith› rang.", "Smithson, the Smithsonian, Smithfield and a goldsmith did not."], ["[N] rang.", "Smithson, the Smithsonian, Smithfield and a goldsmith did not."])
        try await check("longer names", ["‹f:Sam› did the same as Samantha and Samuel."], ["[N] did the same as Samantha and Samuel."])
    }

    func testC9_onlyNamesAndNotPlacesOrOtherDetails() async throws {
        let made = try await found(["I left ‹c:Stratford›-Upon-Avon for ‹c:Paris›, one of two Parises.", "Upon my word, Avon is nice."])
        XCTAssertEqual(made.lines.map(\.words), ["I left [CITY_1]-Upon-Avon for [CITY_2], one of two Parises.", "Upon my word, Avon is nice."])
    }

    func testC9_namesToCatchWithTheRealModel() async throws {
        try XCTSkipUnless(ModelFiles.isReady(), "the de-identification model isn't on this Mac")
        let session = try fixture("names-to-catch.txt").trimmingCharacters(in: .newlines)
        XCTAssertTrue(["Smith-Jones", "Smiths", "Joneses", "O'Brien", "OBrien"].allSatisfy(session.contains), "it lacks the names to catch, so this shows nothing")
        let made = try await Deidentifier(detector: OpenMedDetector()).transcript(session)
        // Told where: a failure that prints the turn says which form was left.
        for line in made.lines {
            for left in line.words.matches(of: #/(?i)\w*(smith|jones|brien)\w*|\bO['’]|\bOB/#) {
                XCTFail("“\(left.output.0)” is left in: \(line.words)")
            }
        }
        XCTAssertEqual(made.lines.count, session.split(separator: "\n").count)
        XCTAssertTrue(made.text.contains("I sat in my car in") && made.text.contains("wants a copy too"), "more than the names is gone")
    }
}

/// Finds what it is told to, where it is told to, in the lines it was made with.
private struct MarkDetector: PIIDetector {
    struct Mark { let line: Int, at: Int, count: Int, label: String }
    let lines: [String]
    let marks: [Mark]

    func spans(in text: String) async throws -> [Span] {
        var starts: [String.Index?] = [], from = text.startIndex
        for line in lines {
            let place = text.range(of: line, range: from..<text.endIndex)
            starts.append(place?.lowerBound)
            from = place?.upperBound ?? from
        }
        return marks.compactMap { mark in
            guard let line = starts[mark.line] else { return nil }
            let start = text.index(line, offsetBy: mark.at)
            return Span(start..<text.index(start, offsetBy: mark.count), mark.label, confidence: 0.9)
        }
    }
}
