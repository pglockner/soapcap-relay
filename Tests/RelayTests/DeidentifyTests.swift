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
    /// name, ‹u:mary› a user name and ‹l:Paris› a place.
    private func found(_ lines: [String]) async throws -> DeidentifiedTranscript {
        let labels = ["f": "FIRST_NAME", "u": "USERNAME", "l": "LOCATION", "a": "STREET_ADDRESS", "o": "OTHER"]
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

    /// Unlike a name's.
    func testC9_aPlaceGoesWhereverItStandsButNotItsPluralOrWhatIsJoinedToItNorOtherDetails() async throws {
        let made = try await found(["I left ‹l:Stratford›-Upon-Avon for ‹l:Paris›, one of two Parises.", "Upon my word, Avon is nice, and so is Paris."])
        XCTAssertEqual(made.lines.map(\.words), ["I left [LOCATION_1]-Upon-Avon for [LOCATION_2], one of two Parises.", "Upon my word, Avon is nice, and so is [LOCATION_2]."])
        // No other detail does.
        let address = try await found(["I'm on ‹a:Oak Street›, by the oak.", "Oak Street, yes."])
        XCTAssertEqual(address.lines.map(\.words), ["I'm on [STREET_ADDRESS_1], by the oak.", "Oak Street, yes."])
    }

    /// Taking in the rest of a word may run into something else that goes.
    /// All of both goes then, in one token or two: [X] here either way.
    func testC9_aNameJoinedToAnotherDetailGoesWithIt() async throws {
        for (line, expected) in [
            ("The address is ‹a:12 Oak Street›-‹Harris›, and ‹Harris› lives there.", "The address is [X], and [X] lives there."),
            ("The address is ‹a:12 Oak Street›-Harris, and ‹Harris› lives there.", "The address is [X], and [X] lives there."),
            ("Meet me at the ‹l:San Juan›-‹Hernandez› clinic.", "Meet me at the [X] clinic."),
            ("My cousin ‹f:Maria›-‹l:Los Angeles› rang.", "My cousin [X] rang."),
            ("The ‹Hernandez›-‹l:San Juan› clinic, not ‹Hernandez›'s.", "The [X] clinic, not [X]'s."),
            ("She goes by ‹l:New York›-‹Smith›-Jones, or Jones.", "She goes by [X], or [X]."),
            ("At Pro‹o:cter & Gamble›-‹Wilson› today.", "At Pro[X] today."),
            ("From ‹l:Saint John›’‹Smith›, ‹l:San Juan›-‹Reyes›-‹l:Los Angeles› and back.", "From [X], [X] and back."),
            ("‹f:Pat› ‹Smith›-‹l:New York› rang.", "[X] [X] rang."),
        ] {
            let words = try await found([line]).lines[0].words
            XCTAssertEqual(words.replacing(#/\[[A-Z_]+_\d+\](?:[-'’]?\[[A-Z_]+_\d+\])*/#, with: "[X]"), expected, "\(line) came out as “\(words)”")
        }
    }

    /// Whatever the rules for names do, what the model found is gone.
    func testC9_nothingThatWasFoundIsLeftIn() async throws {
        try await throwFindings(overlapping: false)
    }

    /// The model reads the text twice, cut differently, so one finding can
    /// begin in the middle of another.
    func testC9_nothingIsLeftInWhereFindingsOverlap() async throws {
        try await throwFindings(overlapping: true)
    }

    /// Throws findings over made-up text at random, across words and turns,
    /// the same ones every time, and looks for what is left of them.
    private func throwFindings(overlapping: Bool) async throws {
        var seed: UInt64 = 11
        func random(_ below: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(below))
        }
        let words = ["Smith", "Jones", "Maria", "Los", "Angeles", "San", "Juan", "Oak", "Street", "O'Brien", "Harris", "McDonald", "García", "Will", "Smiths",
                     "will", "de", "the", "12", "clinic", "therapist"]
        let between = [" ", " ", " ", "-", "-", "-", "'", "’", ", ", ". ", "\n", "/", " - "]
        let labels = ["FIRST_NAME", "LAST_NAME", "LAST_NAME", "USERNAME", "STREET_ADDRESS", "LOCATION", "OTHER", "OCCUPATION", "DATE", "TIME"]
        var left: [(size: Int, said: String)] = [], replaced = 0
        for _ in 0..<6000 {
            var text = "", starts: [Int] = [], ends: [Int] = []
            for i in 0..<(3 + random(7)) {
                if i > 0 { text += between[random(between.count)] }
                starts.append(text.count)
                text += words[random(words.count)] + (random(9) == 0 ? "'s" : "")
                ends.append(text.count)
            }
            let letters = Array(text)
            var findings: [Finding] = []
            for _ in 0..<(1 + random(4)) {
                let word = random(starts.count), last = min(word + random(3), starts.count - 1)
                // Now and then it begins or ends within a word, but never beside one.
                var from = starts[word] + (random(5) == 0 ? random(3) : 0), to = ends[last] - (random(5) == 0 ? random(3) : 0)
                while from < to, !isWord(letters[from]) { from += 1 }
                while from < to, !isWord(letters[to - 1]) { to -= 1 }
                guard to - from > 1, overlapping || findings.allSatisfy({ to <= $0.from || $0.to <= from }) else { continue }
                findings.append(Finding(from: from, to: to, label: labels[random(labels.count)]))
            }
            guard !findings.isEmpty else { continue }
            let made = try await Deidentifier(detector: FindingsDetector(text: text, findings: findings)).transcript(text)
            if made.text != text { replaced += 1 }
            if !isGone(findings, from: letters, in: made.text) {
                left.append((text.count, "“\(text)” with \(findings.map(\.description).joined(separator: ", ")) came out as “\(made.text)”".replacing("\n", with: " / ")))
            }
        }
        XCTAssertGreaterThan(replaced, 3000, "next to nothing was replaced, so this shows nothing")
        // The shortest say most plainly what is wrong.
        for one in left.sorted(by: { $0.size < $1.size }).prefix(3) { XCTFail("left in, in \(left.count) of 6000 texts: \(one.said)") }
    }

    private func isWord(_ c: Character) -> Bool { c.isLetter || c.isNumber }

    /// Whether `made` can be read as `text` with every letter and digit that
    /// was found inside a token, and with it every place where a name that
    /// was found stands again as a word.
    private func isGone(_ findings: [Finding], from text: [Character], in made: String) -> Bool {
        var goes = [Bool](repeating: false, count: text.count)
        for finding in findings where finding.label != "TIME" {
            let isName = ["FIRST_NAME", "LAST_NAME", "USERNAME"].contains(finding.label)
            for piece in text[finding.from..<finding.to].indices.split(whereSeparator: { text[$0] == "\n" }) {
                var (a, b) = (piece.lowerBound, piece.upperBound)
                while a < b, !isWord(text[a]) { a += 1 }
                while a < b, !isWord(text[b - 1]) { b -= 1 }
                // Kept on purpose: a role word, and the possessive 's of a name.
                if finding.label == "OCCUPATION", ["therapist", "therapist's"].contains(String(text[a..<b])) { continue }
                if isName, b - a > 1, text[b - 1] == "s", "'’".contains(text[b - 2]) { b -= 2 }
                guard a < b else { continue }
                for i in a..<b where isWord(text[i]) { goes[i] = true }
                guard isName, b - a > 1, text[a].isUppercase else { continue }
                for i in 0...(text.count - (b - a)) where text[i..<(i + b - a)] == text[a..<b] {
                    let end = i + b - a
                    if (i == 0 || !isWord(text[i - 1])) && (end == text.count || !isWord(text[end])) {
                        for j in i..<end where isWord(text[j]) { goes[j] = true }
                    }
                }
            }
        }
        // Every place in `text` that what was read so far can have come to.
        var places: Set<Int> = [0], rest = Substring(made)
        while let next = rest.first {
            if let token = rest.prefixMatch(of: #/\[[A-Z_]+_\d+\]/#) {
                places = places.min().map { Set(($0 + 1)..<(text.count + 1)) } ?? []
                rest = rest[token.range.upperBound...]
            } else {
                places = Set(places.compactMap { $0 < text.count && text[$0] == next && !goes[$0] ? $0 + 1 : nil })
                rest = rest.dropFirst()
            }
            if places.isEmpty { return false }
        }
        return places.contains(text.count)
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

    // MARK: C10: characters the model doesn't know

    /// What the real model leaves of `text`, in which each ~ is `sign`, with
    /// the signs taken out again and the spaces around them made one.
    private func left(of text: String, sign: String, by detector: OpenMedDetector) async throws -> String {
        let made = try await Deidentifier(detector: detector).transcript(text.replacing("~", with: sign)).text
        if sign != " " {
            XCTAssertEqual(made.unicodeScalars.count { $0 == sign.unicodeScalars.first! }, text.count { $0 == "~" }, "“\(sign)” isn't still in the transcript: \(made)")
        }
        return made.replacing(sign, with: " ").replacing("\n", with: " / ").replacing(#/\ +/#, with: " ")
    }

    func testC10_aSignTheModelDoesNotKnowChangesNothingElse() async throws {
        try XCTSkipUnless(ModelFiles.isReady(), "the de-identification model isn't on this Mac")
        let detector = OpenMedDetector()
        let text = "Client: Sarah Miller called ~. Then Kevin Becker met Dana Whitfield, and~ Sarah agreed.\nTherapist: ~ Did Kevin tell Laura Bennett?"
        let without = try await left(of: text, sign: " ", by: detector)
        for name in ["Sarah", "Miller", "Kevin", "Becker", "Dana", "Whitfield", "Laura", "Bennett"] {
            XCTAssertFalse(without.contains(name), "“\(name)” is left in without any sign, so this shows nothing: \(without)")
        }
        var changed: [String] = []
        for (what, sign) in [
            ("an emoji", "👍"), ("an emoji of two", "👍🏽"), ("an emoji of five", "👨‍👩‍👧"), ("a flag", "🇨🇦"), ("a heart", "❤️"),
            ("a music note", "♪"), ("a check mark", "✓"), ("a unit", "℃"), ("a soft hyphen", "\u{AD}"),
            ("a Korean letter", "한"), ("an Ethiopic letter", "አ"), ("a character that was lost", "\u{FFFD}"),
        ] {
            let with = try await left(of: text, sign: sign, by: detector)
            if with != without { changed.append("with \(what): \(with)") }
        }
        // One failure for all: XCTest loses some of many in a row.
        if let first = changed.first { XCTFail("\(changed.count) of 12 signs change what is found; \(first) | without a sign: \(without)") }
    }

    /// Through every chunk of a longer session, with signs of one to five
    /// scalars, where a place that is off by a little adds up.
    func testC10_signsAllThroughASessionChangeNothingElse() async throws {
        try XCTSkipUnless(ModelFiles.isReady(), "the de-identification model isn't on this Mac")
        let detector = OpenMedDetector(), signs = ["👨‍👩‍👧", "♪", "한", "👍🏽", "\u{AD}", "✓"]
        let turns = try fixture("names-to-catch.txt").trimmingCharacters(in: .newlines).components(separatedBy: "\n")
        func session(_ sign: (Int) -> String) -> String {
            turns.enumerated().map { $1.replacing(": ", with: ": \(sign($0)) ", maxReplacements: 1) }.joined(separator: "\n")
        }
        let plain = try await Deidentifier(detector: detector).transcript(session { _ in " " })
        let signed = try await Deidentifier(detector: detector).transcript(session { signs[$0 % signs.count] })
        XCTAssertTrue(plain.namesFound)
        XCTAssertEqual(signed.lines.count, turns.count)
        let changed = zip(signed.lines, plain.lines).enumerated().filter { i, turn in
            turn.0.words != signs[i % signs.count] + turn.1.words.dropFirst()
        }
        if let first = changed.first { XCTFail("\(changed.count) of \(turns.count) turns differ; with a sign: \(first.element.0.words) | without: \(first.element.1.words)") }
    }

    /// The model reads neither capitals nor accents as such, but it knows
    /// them: they aren't to be blanked out with the signs.
    func testC10_namesWithAccentsAreStillFound() async throws {
        try XCTSkipUnless(ModelFiles.isReady(), "the de-identification model isn't on this Mac")
        let detector = OpenMedDetector(), text = "Client: My brother José Muñoz called ~. Then Zoë Lefèvre met André Gonçalves in Québec."
        for (how, text) in [("as one character", text), ("as two", text.decomposedStringWithCanonicalMapping)] {
            for sign in [" ", "♪"] {
                let made = try await left(of: text, sign: sign, by: detector)
                let left = ["Jos", "Mu", "oz", "Zo", "Lef", "vre", "Andr", "Gon", "alves", "Qu", "bec"].filter(made.contains)
                XCTAssertEqual(left, [], "left in, with accents written \(how) and “\(sign)” before them: \(made)")
            }
        }
    }
}

/// Something found, by the places of its first character and the one after its last.
private struct Finding: CustomStringConvertible {
    let from: Int, to: Int, label: String
    var description: String { "\(label) \(from)..<\(to)" }
}

/// Finds `findings` in `text`, and nothing in any other.
private struct FindingsDetector: PIIDetector {
    let text: String
    let findings: [Finding]

    func spans(in given: String) async throws -> [Span] {
        guard given == text else { return [] }
        return findings.map { Span(given.index(given.startIndex, offsetBy: $0.from)..<given.index(given.startIndex, offsetBy: $0.to), $0.label, confidence: 0.9) }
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
