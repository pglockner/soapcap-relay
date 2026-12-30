import SoapcapDeidentify
import XCTest

/// C5: finding and removing what de-identifying missed. What is compared is
/// the text that comes out, as the approved mockup has it, and never how the
/// words are cut up inside.
final class RemovalTests: XCTestCase {
    /// How the words are asked for.
    private enum Ask {
        /// A click on the nth `word` of a turn.
        case click(String, turn: Int = 0, nth: Int = 0)
        /// A click on the first word, and a shift-click on the last.
        case pick(String, String, turn: Int = 0)
        case type(String)
    }

    private func removal(_ turns: [String]) async throws -> Removal {
        Removal(try await deidentified(turns.map { "Client: \($0)" }))
    }

    /// Where the nth `word` of a turn stands: a piece that is that word, or
    /// one with it at its start, as a possessive may be kept in one piece.
    private func place(_ word: String, turn: Int = 0, nth: Int = 0, in r: Removal,
                       file: StaticString = #filePath, line: UInt = #line) throws -> Removal.Place {
        let pieces = r.pieces(ofTurn: turn)
        let exact = pieces.indices.filter { pieces[$0].kind == .word && pieces[$0].text == word }
        let near = pieces.indices.filter { pieces[$0].kind == .word && (pieces[$0].text == word || pieces[$0].text.hasPrefix(word + "'") || pieces[$0].text.hasPrefix(word + "’")) }
        let found = near.count > exact.count ? near : exact
        guard nth < found.count else {
            XCTFail("“\(word)” can't be clicked in turn \(turn): \(pieces.map(\.text))", file: file, line: line)
            throw CancellationError()
        }
        return Removal.Place(turn: turn, piece: found[nth])
    }

    private func ask(_ ask: Ask, of r: inout Removal, file: StaticString = #filePath, line: UInt = #line) throws {
        switch ask {
        case .click(let word, let turn, let nth):
            r.click(try place(word, turn: turn, nth: nth, in: r, file: file, line: line))
        case .pick(let first, let last, let turn):
            r.click(try place(first, turn: turn, in: r, file: file, line: line))
            r.click(try place(last, turn: turn, in: r, file: file, line: line), shift: true)
        case .type(let text):
            r.type(text)
        }
    }

    private func words(_ r: Removal) -> [String] { r.transcript.lines.map(\.words) }

    /// Asks, looks at the count, removes, and compares the turns.
    private func check(_ what: String, _ turns: [String], _ asks: Ask..., found: Int, leaves: [String],
                       file: StaticString = #filePath, line: UInt = #line) async throws {
        for ask in asks {
            var r = try await removal(turns)
            guard (try? self.ask(ask, of: &r, file: file, line: line)) != nil else { continue }
            XCTAssertEqual(r.asked?.found, found, "\(what), \(ask): times found", file: file, line: line)
            XCTAssertEqual(r.asked?.hits.count, found, "\(what), \(ask): places to go", file: file, line: line)
            r.remove()
            XCTAssertEqual(words(r), leaves, "\(what), \(ask)", file: file, line: line)
            XCTAssertNil(r.asked, "\(what): nothing is asked for once it is removed", file: file, line: line)
            XCTAssertEqual(r.removedCount, found, what, file: file, line: line)
        }
    }

    private func offered(_ r: Removal) -> [String] { (r.asked?.offers ?? []).map { "\($0.word.lowercased()) \($0.count)" } }

    private func tickAll(_ r: inout Removal) { for offer in r.asked?.offers ?? [] { r.tick(offer.id, true) } }

    /// A word's letters and figures, whatever stands between them.
    private func letters(_ word: String) -> String { word.lowercased().filter { $0.isLetter || $0.isNumber } }

    private func pickedWords(_ r: Removal) -> String? {
        r.picked.map { run in r.pieces(ofTurn: run.turn)[run.pieces].map(\.text).joined() }
    }

    // MARK: one word

    func testC5_wholeWordsMatchWhateverTheirCapitalsOrPunctuation() async throws {
        try await check("capitals", ["Sam came. sam left. SAM stayed."], .click("Sam"), .click("SAM"), .type("sam"), found: 3,
                        leaves: ["[REMOVED_1] came. [REMOVED_1] left. [REMOVED_1] stayed."])
        try await check("punctuation", ["Sam, \"Sam\" (Sam) Sam? Sam! Sam; Sam: Sam… “Sam” Sam."], .click("Sam"), .type("Sam"), .type(" Sam, "), found: 10,
                        leaves: ["[REMOVED_1], \"[REMOVED_1]\" ([REMOVED_1]) [REMOVED_1]? [REMOVED_1]! [REMOVED_1]; [REMOVED_1]: [REMOVED_1]… “[REMOVED_1]” [REMOVED_1]."])
        try await check("every turn", ["Sam?", "No.", "I said Sam"], .click("Sam", turn: 2), .type("SAM"), found: 2,
                        leaves: ["[REMOVED_1]?", "No.", "I said [REMOVED_1]"])
        try await check("a dash right after it", ["Sam—he left. It was Sam — really."], .click("Sam"), .type("Sam"), found: 2,
                        leaves: ["[REMOVED_1]—he left. It was [REMOVED_1] — really."])
        try await check("a number", ["Room 40-17B. Yes, 40-17B!"], .click("40-17B"), .type("40-17B"), found: 2,
                        leaves: ["Room [REMOVED_1]. Yes, [REMOVED_1]!"])
    }

    func testC5_possessivesMatch() async throws {
        try await check("possessives", ["Sam's car, Sam’s bike, and Sam."], .click("Sam", nth: 0), .click("Sam", nth: 1), .click("Sam", nth: 2),
                        .type("Sam"), .type("Sam's"), .type("Sam’s"), found: 3,
                        leaves: ["[REMOVED_1]'s car, [REMOVED_1]’s bike, and [REMOVED_1]."])
    }

    func testC5_pluralsMatch() async throws {
        let turns = ["Every Sunday.", "Sundays are hard, and SUNDAY too."]
        try await check("plurals", turns, .click("Sunday"), .click("Sundays", turn: 1), .type("sunday"), .type("sundays"), found: 3,
                        leaves: ["Every [REMOVED_1].", "[REMOVED_1] are hard, and [REMOVED_1] too."])
        // A short word with an s after it is another word, not its plural.
        try await check("not every s is a plural", ["I know it is. I do."], .click("I"), .type("I"), found: 2,
                        leaves: ["[REMOVED_1] know it is. [REMOVED_1] do."])
        for (one, many) in [("Jones", "Joneses"), ("Ross", "Rosses"), ("Cox", "Coxes"), ("Walsh", "Walshes"), ("Lopez", "Lopezes")] {
            try await check("a plural es", ["\(one) rang. The \(many) did, all the \(many.uppercased()), and \(one)'s son."], .click(one), .click(many), .type(one.lowercased()), .type(many),
                            found: 4, leaves: ["[REMOVED_1] rang. The [REMOVED_1] did, all the [REMOVED_1], and [REMOVED_1]'s son."])
        }
        // An es makes a plural only after a sound like s: Jones isn't more than one Jon.
        try await check("not every es is a plural", ["Jon met Jones and the Joneses."], .click("Jon"), .type("Jon"), found: 1,
                        leaves: ["[REMOVED_1] met Jones and the Joneses."])
        try await check("nor the other way round", ["Jon met Jones and the Joneses."], .click("Jones"), .click("Joneses"), .type("Jones"), found: 2,
                        leaves: ["Jon met [REMOVED_1] and the [REMOVED_1]."])
    }

    func testC5_namesInsideLongerWordsStay() async throws {
        try await check("inside longer words", ["Sam did the same. Samantha and flotsam, Samuel, Sam."], .click("Sam"), .type("sam"), found: 2,
                        leaves: ["[REMOVED_1] did the same. Samantha and flotsam, Samuel, [REMOVED_1]."])
        // The word itself was found, so words with it inside aren't offered.
        var r = try await removal(["Sam and Samantha"])
        r.type("Sam")
        XCTAssertEqual(r.asked?.offers.map(\.word), [])
    }

    /// "Smith-Jones" is another word than "Smith", and still has the name in it.
    func testC5_wordsJoinedToTheOneAskedForAreOfferedUntickedAndGetItsToken() async throws {
        let turns = ["Smith rang. Pat Smith-Jones did, and Smith-Jones's mother.", "Write to smith@fakemail.example or Pat.Smith, not Jones/Smith.",
                     "Smithson, the Smithsonian and goldsmith-made are others; Smith."]
        let joined = ["smith-jones 2", "smith@fakemail.example 1", "pat.smith 1", "jones/smith 1"]
        for ask in [Ask.click("Smith"), .type("smith"), .type("Smith's")] {
            var r = try await removal(turns)
            try self.ask(ask, of: &r)
            XCTAssertEqual(r.asked?.found, 2, "\(ask): the joined ones aren't counted with it")
            XCTAssertEqual(Set(offered(r)), Set(joined), "\(ask)")
            XCTAssertEqual(r.asked?.offers.contains { $0.isTicked }, false)
            XCTAssertEqual(r.asked?.hits.count, 2, "\(ask): an offer not ticked isn't removed")
            XCTAssertEqual(r.asked?.places.count, 7, "\(ask): but each can be looked at")

            var unticked = r
            unticked.remove()
            XCTAssertEqual(words(unticked), ["[REMOVED_1] rang. Pat Smith-Jones did, and Smith-Jones's mother.", turns[1],
                                             "Smithson, the Smithsonian and goldsmith-made are others; [REMOVED_1]."])

            let before = r.transcript
            for offer in r.asked?.offers ?? [] where !offer.word.lowercased().contains("pat") { r.tick(offer.id, true) }
            XCTAssertEqual(r.asked?.hits.count, 6)
            r.remove()
            XCTAssertEqual(words(r), ["[REMOVED_1] rang. Pat [REMOVED_1] did, and [REMOVED_1]'s mother.",
                                      "Write to [REMOVED_1] or Pat.Smith, not [REMOVED_1].",
                                      "Smithson, the Smithsonian and goldsmith-made are others; [REMOVED_1]."], "\(ask)")
            XCTAssertEqual(r.removedCount, 6)
            r.undo()
            XCTAssertEqual(r.transcript, before, "all of it was one removal")
        }

        // Whatever joins them, wherever in the word it is.
        for word in ["Smith-Jones", "Jones-Smith", "Ann-Smith-Jones", "Jones/Smith", "smith.k@fakemail.example", "k.smith@fakemail.example", "SMITH-Jones"] {
            var r = try await removal(["Smith and \(word)."])
            r.type("Smith")
            XCTAssertEqual(r.asked?.offers.map(\.word), [word], "joined to it")
        }
        for word in ["Smithson", "Smithson-Jones", "goldsmith", "goldsmith@fakemail.example", "Jones-Hammersmith"] {
            var r = try await removal(["Smith and \(word)."])
            r.type("Smith")
            XCTAssertEqual(r.asked?.offers.map(\.word), [], "\(word) is another word")
        }

        // Nowhere on its own: then it is only found inside others.
        var r = try await removal(["Pat Smith-Jones wrote from smith@fakemail.example."])
        r.type("Smith")
        XCTAssertEqual(r.asked?.found, 0)
        XCTAssertEqual(Set(offered(r)), ["smith-jones 1", "smith@fakemail.example 1"])
        XCTAssertEqual(r.asked?.hits, [])
        for offer in r.asked?.offers ?? [] { r.tick(offer.id, true) }
        r.remove()
        XCTAssertEqual(words(r), ["Pat [REMOVED_1] wrote from [REMOVED_1]."])
    }

    func testC5_anEmailAddressIsOneWord() async throws {
        try await check("an email address", ["Write to sam.k85@fakemail.example, or to pat@fakemail.example."],
                        .click("sam.k85@fakemail.example"), .type("sam.k85@fakemail.example"), found: 1,
                        leaves: ["Write to [REMOVED_1], or to pat@fakemail.example."])
    }

    func testC5_nonEnglishLettersMatch() async throws {
        try await check("José", ["José met Josette. JOSÉ left, and José's bag."], .click("José"), .type("josé"), found: 3,
                        leaves: ["[REMOVED_1] met Josette. [REMOVED_1] left, and [REMOVED_1]'s bag."])
        try await check("an accent written as a mark of its own", ["Jose\u{301} and José."], .type("José"), .type("Jose\u{301}"), found: 2,
                        leaves: ["[REMOVED_1] and [REMOVED_1]."])
        try await check("accents at the ends", ["Émilie, Zoë; Łukasz. Zo and mile."], .click("Zoë"), .type("zoë"), found: 1,
                        leaves: ["Émilie, [REMOVED_1]; Łukasz. Zo and mile."])
        try await check("another script", ["Олег пришёл. Да, Олег!"], .click("Олег"), .type("олег"), found: 2,
                        leaves: ["[REMOVED_1] пришёл. Да, [REMOVED_1]!"])
    }

    func testC5_accentsAreIgnored() async throws {
        try await check("with an accent or without", ["Jose met Josette. José left, JOSÉ's bag stayed, and Jose\u{301}."], .click("Jose"), .click("José"), .type("jose"), .type("José"), .type("JOSÉ"),
                        found: 4, leaves: ["[REMOVED_1] met Josette. [REMOVED_1] left, [REMOVED_1]'s bag stayed, and [REMOVED_1]."])
        try await check("wherever it is", ["Zoe, Zoë. Emilie and Émilie Núñez, Emilie Nunez."], .type("Zoe"), .click("Zoë"), found: 2,
                        leaves: ["[REMOVED_1], [REMOVED_1]. Emilie and Émilie Núñez, Emilie Nunez."])
        try await check("in a phrase", ["Zoe, Zoë. Emilie and Émilie Núñez, Emilie Nunez."], .type("emilie nunez"), .type("Émilie Núñez"), found: 2,
                        leaves: ["Zoe, Zoë. Emilie and [REMOVED_1], [REMOVED_1]."])
    }

    func testC5_aWordBesideATokenIsStillAWord() async throws {
        try await check("after a token", ["[FIRST_NAME_1] Denholm called, Denholm did."], .click("Denholm"), .type("denholm"), found: 2,
                        leaves: ["[FIRST_NAME_1] [REMOVED_1] called, [REMOVED_1] did."])
        try await check("before a token", ["It was Priya [LAST_NAME_1]'s."], .click("Priya"), .type("Priya"), found: 1,
                        leaves: ["It was [REMOVED_1] [LAST_NAME_1]'s."])
        // Half a double name, the other half found: it must be possible to take out.
        try await check("joined to a token", ["[FIRST_NAME_1]-Marie came. Marie?"], .click("Marie"), .type("Marie"), found: 2,
                        leaves: ["[FIRST_NAME_1]-[REMOVED_1] came. [REMOVED_1]?"])
    }

    // MARK: a phrase

    func testC5_aPhraseMatchesAcrossItsPunctuation() async throws {
        let turns = ["Priya Denholm rang.", "Was it Priya, Denholm? PRIYA — DENHOLM, or Priya—Denholm—yes. Priya Denholm's."]
        try await check("a phrase", turns, .pick("Priya", "Denholm"), .type("priya denholm"), .type("Priya, Denholm"), found: 5,
                        leaves: ["[REMOVED_1] rang.", "Was it [REMOVED_1]? [REMOVED_1], or [REMOVED_1]—yes. [REMOVED_1]'s."])
        try await check("a phrase with a plural", ["Soccer Sunday and soccer Sundays."], .pick("Soccer", "Sunday"), .type("soccer sundays"), found: 2,
                        leaves: ["[REMOVED_1] and [REMOVED_1]."])
        try await check("only the whole phrase", ["Priya Denholm. Priya Den. Denholm Priya. Priya and Denholm."], .pick("Priya", "Denholm"), found: 1,
                        leaves: ["[REMOVED_1]. Priya Den. Denholm Priya. Priya and Denholm."])
    }

    func testC5_aPhraseNeverMatchesAcrossTurnsOrAToken() async throws {
        try await check("across turns", ["I saw Priya", "Denholm was there", "Priya Denholm"], .pick("Priya", "Denholm", turn: 2), .type("Priya Denholm"), found: 1,
                        leaves: ["I saw Priya", "Denholm was there", "[REMOVED_1]"])
        try await check("across a token", ["Priya [LAST_NAME_1] Denholm, Priya Denholm"], .type("Priya Denholm"), found: 1,
                        leaves: ["Priya [LAST_NAME_1] Denholm, [REMOVED_1]"])
    }

    func testC5_aPhrasesNamesOnTheirOwnAreOfferedUntickedAndGetItsToken() async throws {
        let turns = ["I work at Castlebridge Analytics now.", "Castlebridge is big, the work isn't.", "Castlebridge's office, Castlebridge Analytics."]
        for ask in [Ask.pick("Castlebridge", "Analytics"), .type("Castlebridge Analytics")] {
            var r = try await removal(turns)
            try self.ask(ask, of: &r)
            XCTAssertEqual(r.asked?.found, 2)
            XCTAssertEqual(r.asked?.offers.map(\.word), ["Castlebridge"], "only the name that also stands alone")
            XCTAssertEqual(r.asked?.offers.first?.count, 2, "those in the phrase aren't counted")
            XCTAssertEqual(r.asked?.offers.first?.isTicked, false)
            XCTAssertEqual(r.asked?.hits.count, 2, "an offer not ticked isn't removed")
            XCTAssertEqual(r.asked?.places.count, 4, "but it can be looked at")

            var unticked = r
            unticked.remove()
            XCTAssertEqual(words(unticked), ["I work at [REMOVED_1] now.", "Castlebridge is big, the work isn't.", "Castlebridge's office, [REMOVED_1]."])

            let id = try XCTUnwrap(r.asked?.offers.first?.id)
            r.tick(id, true)
            XCTAssertEqual(r.asked?.offers.first?.isTicked, true)
            XCTAssertEqual(r.asked?.hits.count, 4)
            r.tick(id, false)
            XCTAssertEqual(r.asked?.hits.count, 2, "the tick can be taken away")
            r.tick(id, true)
            r.remove()
            XCTAssertEqual(words(r), ["I work at [REMOVED_1] now.", "[REMOVED_1] is big, the work isn't.", "[REMOVED_1]'s office, [REMOVED_1]."])
            XCTAssertEqual(r.removedCount, 4)
        }
        // Nor is a word joined to one of its names passed over, and "Smithson" is still another word.
        var smith = try await removal(["Pat Smith rang. Mrs. Smith-Jones did not, nor Smithson."])
        smith.type("Pat Smith")
        XCTAssertEqual(offered(smith), ["smith-jones 1"])
        XCTAssertEqual(smith.asked?.offers.first?.isTicked, false)
        tickAll(&smith)
        smith.remove()
        XCTAssertEqual(words(smith), ["[REMOVED_1] rang. Mrs. [REMOVED_1] did not, nor Smithson."])
        // An ordinary word of the phrase isn't a name, and isn't offered.
        var r = try await removal(["We went to Castlebridge. I went to bed."])
        try ask(.pick("to", "Castlebridge"), of: &r)
        XCTAssertEqual(r.asked?.offers.map(\.word), [])
    }

    /// Few people type a capital in a search, and speech recognition leaves
    /// some out: one anywhere is enough to tell a name by.
    func testC5_aPhrasesNamesAreKnownByACapitalAnywhere() async throws {
        let cases: [(String, [String], [Ask], Set<String>)] = [
            ("a capital in the phrase as it stands", ["Pat Smith rang. Then pat did, and smith too."], [.type("pat smith"), .type("PAT SMITH"), .pick("Pat", "Smith")], ["pat 1", "smith 1"]),
            ("a capital only where each stands alone", ["pat smith rang.", "Pat did, Smith didn't."], [.type("pat smith"), .pick("pat", "smith")], ["pat 1", "smith 1"]),
            ("a capital only in what was typed", ["pat smith rang.", "pat did, smith didn't."], [.type("Pat Smith")], ["pat 1", "smith 1"]),
            ("one of the places has it", ["pat smith rang.", "a pat on the back from Pat."], [.type("pat smith"), .pick("pat", "smith")], ["pat 2"]),
            ("two letters are enough", ["Jo Smith came. Jo left."], [.type("Jo Smith"), .type("jo smith"), .pick("Jo", "Smith")], ["jo 1"]),
            ("also where it is small", ["jo smith came.", "Jo left."], [.type("jo smith"), .pick("jo", "smith")], ["jo 1"]),
            ("one letter is not", ["J Smith came. J left."], [.type("J Smith"), .pick("J", "Smith")], []),
            ("ordinary words are not", ["We went to Castlebridge. I went to bed, we did."], [.type("went to castlebridge"), .pick("went", "Castlebridge")], []),
        ]
        for (what, turns, asks, expected) in cases {
            for ask in asks {
                var r = try await removal(turns)
                try self.ask(ask, of: &r)
                XCTAssertEqual(r.asked?.found, 1, "\(what), \(ask)")
                XCTAssertEqual(Set(offered(r)), expected, "\(what), \(ask)")
                XCTAssertEqual(r.asked?.offers.count, expected.count, "\(what), \(ask): each once")
                XCTAssertEqual(r.asked?.offers.contains { $0.isTicked }, false, "\(what), \(ask)")
                let before = r.transcript
                tickAll(&r)
                r.remove()
                let left = words(r).joined(separator: " ").lowercased().split { !$0.isLetter }.map(String.init)
                for name in expected { XCTAssertFalse(left.contains(String(name.split(separator: " ")[0])), "\(what), \(ask): \(words(r))") }
                XCTAssertFalse(words(r).joined().contains("[REMOVED_2]"), "\(what): they get the phrase's token")
                r.undo()
                XCTAssertEqual(r.transcript, before, what)
            }
        }
    }

    /// With no capital anywhere there is nothing to tell a name by, so where
    /// nothing else is found the phrase's own words are offered.
    func testC5_aPhraseInSmallLettersOffersItsWordsWhereNothingElseIsFound() async throws {
        let cases: [(String, [String], String, Set<String>)] = [
            ("each stands apart", ["pat rang.", "I told smith, and smith knew."], "pat smith", ["pat 1", "smith 2"]),
            ("only one of them is there", ["I told smith."], "pat smith", ["smith 1"]),
            ("three words", ["mary met lee, then jo."], "mary jo lee", ["mary 1", "jo 1", "lee 1"]),
            ("one letter isn't enough", ["j rang, smith didn't."], "j smith", ["smith 1"]),
            ("inside longer words they aren't there", ["patrick met smithson."], "pat smith", []),
            // In every other case it is still a capital that makes a name.
            ("the phrase is there", ["pat smith rang. pat did, smith didn't."], "pat smith", []),
            ("a capital on one of them", ["Pat rang, smith didn't."], "pat smith", ["pat 1"]),
            ("the phrase written another way", ["patsmith rang. pat did."], "pat smith", ["patsmith 1"]),
        ]
        for (what, turns, typed, expected) in cases {
            var r = try await removal(turns)
            r.type(typed)
            XCTAssertEqual(r.asked?.found, what == "the phrase is there" ? 1 : 0, "\(what): times the phrase is found")
            XCTAssertEqual(Set(offered(r)), expected, what)
            XCTAssertEqual(r.asked?.offers.count, expected.count, "\(what): each once")
            XCTAssertEqual(r.asked?.offers.contains { $0.isTicked }, false, "\(what): none is ticked")
            XCTAssertEqual(r.asked?.hits.count, r.asked?.found, "\(what): an offer not ticked isn't removed")
            guard r.asked?.found == 0, !expected.isEmpty else { continue }
            let before = r.transcript
            tickAll(&r)
            r.remove()
            let left = words(r).joined(separator: " ").split { !$0.isLetter }.map(String.init)
            for name in expected { XCTAssertFalse(left.contains(String(name.split(separator: " ")[0])), "\(what): \(words(r))") }
            XCTAssertTrue(words(r).joined().contains("[REMOVED_1]"), what)
            XCTAssertFalse(words(r).joined().contains("[REMOVED_2]"), "\(what): they were asked for as one")
            r.undo()
            XCTAssertEqual(r.transcript, before, what)
        }
    }

    // MARK: the same letters written another way

    /// Each lot is one name in all the ways it may have been written down,
    /// and the words of each to click on.
    private static let writings: [[(String, [String])]] = [
        [("McDonald", ["McDonald"]), ("Mc Donald", ["Mc", "Donald"])],
        [("Castlebridge", ["Castlebridge"]), ("Castle Bridge", ["Castle", "Bridge"])],
        [("DeShawn", ["DeShawn"]), ("De Shawn", ["De", "Shawn"])],
        [("Maryanne", ["Maryanne"]), ("Mary Anne", ["Mary", "Anne"]), ("Mary-Anne", ["Mary-Anne"])],
        [("Smith-Jones", ["Smith-Jones"]), ("Smith Jones", ["Smith", "Jones"])],
        [("OBrien", ["OBrien"]), ("O'Brien", ["O'Brien"]), ("O Brien", ["O", "Brien"])],
        [("PT", ["PT"]), ("P.T.", ["P.T"]), ("P. T.", ["P", "T"])], // nobody's initials, or they would be gone already
        [("555123", ["555123"]), ("555-123", ["555-123"]), ("555 123", ["555", "123"])],
        [("Vanderberg", ["Vanderberg"]), ("Van der Berg", ["Van", "Berg"])],
    ]

    func testC5_theSameLettersWrittenAnotherWayAreOfferedWhenTheWordIsFound() async throws {
        for ways in Self.writings {
            let turns = ways.map { "I saw \($0.0) today." }
            for (own, (asked, clicks)) in ways.enumerated() {
                let click = clicks.count == 1 ? Ask.click(clicks[0], turn: own) : .pick(clicks[0], clicks[1], turn: own)
                for ask in [click, .type(asked), .type(asked.lowercased())] {
                    let what = "\(ask) among \(ways.map(\.0))"
                    var r = try await removal(turns)
                    guard (try? self.ask(ask, of: &r)) != nil else { continue }
                    XCTAssertEqual(r.asked?.found, 1, what)
                    XCTAssertEqual(r.asked?.hits.map(\.turn), [own], "\(what): what isn't ticked isn't removed")
                    XCTAssertEqual(r.asked?.offers.reduce(0) { $0 + $1.count }, ways.count - 1, "\(what): \(offered(r))")
                    XCTAssertEqual(r.asked?.offers.contains { $0.isTicked }, false, what)
                    for offer in r.asked?.offers ?? [] { XCTAssertEqual(letters(offer.word), letters(asked), "\(what): the offer reads as it stands") }
                    XCTAssertEqual(r.asked?.places.map(\.turn), Array(ways.indices), "\(what): each can be looked at")

                    let before = r.transcript
                    var unticked = r
                    unticked.remove()
                    for turn in turns.indices where turn != own { XCTAssertEqual(words(unticked)[turn], turns[turn], what) }
                    tickAll(&r)
                    XCTAssertEqual(r.asked?.hits.count, ways.count, what)
                    r.remove()
                    // The last period of "P. T." may stay behind.
                    XCTAssertEqual(words(r).map { $0.replacingOccurrences(of: "].", with: "]") }, turns.map { _ in "I saw [REMOVED_1] today." }, what)
                    XCTAssertEqual(r.removedCount, ways.count, what)
                    r.undo()
                    XCTAssertEqual(r.transcript, before, "\(what): all of it was one removal")
                    XCTAssertEqual(r.removedCount, 0)
                }
            }
        }
    }

    func testC5_theSameLettersWrittenAnotherWayAreOfferedWhenTheWordIsNot() async throws {
        for ways in Self.writings {
            for (own, (asked, _)) in ways.enumerated() {
                let turns = ways.indices.filter { $0 != own }.map { "I saw \(ways[$0].0) today." }
                for typed in [asked, asked.lowercased(), " \(asked) "] {
                    let what = "“\(typed)” in \(turns)"
                    var r = try await removal(turns)
                    r.type(typed)
                    XCTAssertEqual(r.asked?.found, 0, what)
                    XCTAssertEqual(r.asked?.hits, [], what)
                    XCTAssertEqual(r.asked?.offers.reduce(0) { $0 + $1.count }, turns.count, "\(what): \(offered(r))")
                    XCTAssertEqual(r.asked?.places.map(\.turn), Array(turns.indices), what)
                    tickAll(&r)
                    r.remove()
                    XCTAssertEqual(words(r).map { $0.replacingOccurrences(of: "].", with: "]") }, turns.map { _ in "I saw [REMOVED_1] today." }, what)
                    r.undo()
                    XCTAssertEqual(words(r), turns, what)
                }
            }
        }
    }

    func testC5_anotherWritingIsFoundLikeAnyWord() async throws {
        func check(_ typed: String, _ line: String, _ count: Int, leaves: String, line at: UInt = #line) async throws {
            var r = try await removal([line])
            r.type(typed)
            tickAll(&r)
            XCTAssertEqual(r.asked?.hits.count, count, "“\(typed)” in “\(line)”: \(offered(r))", line: at)
            r.remove()
            XCTAssertEqual(words(r), [leaves], "“\(typed)”", line: at)
        }
        try await check("McDonald", "MC DONALD's car, the Mc Donalds, a mc-donald, and \"Mc Donald\"!", 4,
                        leaves: "[REMOVED_1]'s car, the [REMOVED_1], a [REMOVED_1], and \"[REMOVED_1]\"!")
        try await check("Mc Donald", "Mc Donald rang; McDonald's car, and the McDonalds.", 3,
                        leaves: "[REMOVED_1] rang; [REMOVED_1]'s car, and the [REMOVED_1].")
        try await check("OBrien", "O’Brien, O'Brien's and the O’Briens.", 3, leaves: "[REMOVED_1], [REMOVED_1]'s and the [REMOVED_1].")
        try await check("Marijose", "Mari José and Mari-Jose came.", 2, leaves: "[REMOVED_1] and [REMOVED_1] came.")
        // The rest of a longer name goes with it, and is counted once.
        try await check("DeShawn Smith", "DeShawn Smith rang. De Shawn Smith did, and Smith did.", 3,
                        leaves: "[REMOVED_1] rang. [REMOVED_1] did, and [REMOVED_1] did.")
        try await check("Smith Jones", "Smith Jones rang. Smith-Jones did, and Jones did.", 3,
                        leaves: "[REMOVED_1] rang. [REMOVED_1] did, and [REMOVED_1] did.")
    }

    func testC5_lettersThatOnlyHappenToJoinUpAreNotFound() async throws {
        for (typed, line) in [("Sam", "It was a man, his amp."), ("Theo", "the other one"), ("Maryanne", "Rosemary Anne came."), ("Maryanne", "Mary Annette came."),
                              ("DeShawn", "de Shawna made Shawn go"), ("McDonald", "Mc Donaldson"), ("JR", "J. Ramirez, and AJ R."), ("555123", "555 1234 or 1555 123")] {
            var r = try await removal([line])
            r.type(typed)
            XCTAssertEqual(r.asked?.found, 0, "“\(typed)” in “\(line)”")
            XCTAssertEqual(r.asked?.places, [], "“\(typed)” in “\(line)”: \(offered(r))")
        }
        var r = try await removal(["Sam was a man."])
        r.type("Sam")
        XCTAssertEqual(offered(r), [], "nor when the word itself is found")
    }

    func testC5_anotherWritingIsNeverAcrossTurnsTokensOrARemovedWord() async throws {
        for turns in [["I saw Mc", "Donald came"], ["Mc [DATE_1] Donald"], ["Mc[DATE_1]Donald"], ["Mc-[DATE_1]-Donald"], ["[LAST_NAME_1] Mc", "[LAST_NAME_1]", "Donald"]] {
            var r = try await removal(turns)
            r.type("McDonald")
            XCTAssertEqual(r.asked?.found, 0)
            XCTAssertEqual(r.asked?.places, [], "\(turns)")
        }
        var r = try await removal(["Mc Priya Donald on [DATE_1]"])
        r.type("Priya")
        r.remove()
        for typed in ["McDonald", "DATE1", "date 1", "REMOVED1", "removed 1", "McREMOVED1", "on DATE 1"] {
            r.type(typed)
            tickAll(&r)
            XCTAssertEqual(r.asked?.places.filter { run in r.pieces(ofTurn: run.turn)[run.pieces].contains { $0.kind == .token } }, [], "“\(typed)” takes in a token")
            if typed != "on DATE 1" { XCTAssertEqual(r.asked?.places, [], "“\(typed)”") }
        }
    }

    /// Names thrown together in every order, beyond what the cases above
    /// think of. With everything offered ticked: no way of writing what was
    /// asked for is left, nothing else is gone, and the counts are right.
    func testC5_nothingAskedForIsLeftHoweverItIsWritten() async throws {
        let some = ["Mc", "Donald", "McDonald", "Mc-Donald", "Ann", "Annann", "Ann-Ann", "O'Brien", "O", "Brien", "P.T.", "P.", "T.", "PT", "and", "[DATE_1]"]
        let asked = ["McDonald", "Mc Donald", "AnnAnn", "Ann Ann", "OBrien", "O'Brien", "O Brien", "PT", "P. T."]
        var seed: UInt64 = 7
        func next(_ below: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(below))
        }
        var offers = 0
        for _ in 0..<150 {
            let start = try await removal((0..<2).map { _ in (0..<7).map { _ in some[next(some.count)] }.joined(separator: " ") })
            for typed in asked {
                // One failure tells enough; hundreds would bury the other checks'.
                if (testRun?.failureCount ?? 0) > 0 { return }
                var r = start
                r.type(typed)
                let what = "“\(typed)” in \(words(start))"
                tickAll(&r)
                guard let found = r.asked else { return XCTFail(what) }
                let count = found.found + found.offers.reduce(0) { $0 + $1.count }
                offers += found.offers.count
                XCTAssertEqual(found.hits.count, count, "\(what): the counts don't add up")
                let taken = found.hits.flatMap { run in run.pieces.map { Removal.Place(turn: run.turn, piece: $0) } }
                guard Set(taken).count == taken.count else { return XCTFail("\(what): two places overlap") }
                var expected = start.transcript.lines.indices.map { start.pieces(ofTurn: $0).map(\.text) }
                for run in found.hits {
                    let word = letters(expected[run.turn][run.pieces].joined()), isWhole = word == letters(typed)
                    let isPart = typed.split(separator: " ").contains { $0.count > 1 && !$0.contains(".") && word.contains(letters(String($0))) }
                    XCTAssertTrue(isWhole || typed.contains(" ") && isPart, "\(what): “\(word)” is something else")
                    for piece in run.pieces { expected[run.turn][piece] = piece == run.pieces.lowerBound ? "[REMOVED_1]" : "" }
                }
                r.remove()
                XCTAssertEqual(words(r), expected.map { $0.joined() }, what)
                XCTAssertEqual(r.removedCount, count, what)
                for part in words(r).flatMap({ $0.split(separator: #/\[[A-Z]+_1\]/#) }) {
                    let left = part.split(separator: " ").map { letters(String($0)) }.filter { !$0.isEmpty }
                    for from in left.indices { for to in from..<left.count {
                        XCTAssertNotEqual(left[from...to].joined(), letters(typed), "\(what): still in \(words(r))")
                    } }
                }
                if count > 0 { r.undo() }
                XCTAssertEqual(r.transcript, start.transcript, what)
            }
        }
        XCTAssertGreaterThan(offers, 500, "hardly anything was offered, so this shows little")
    }

    // MARK: picking

    func testC5_shiftClickTakesInAndDrops() async throws {
        let line = "one, two three — four five"
        func after(_ clicks: [(String, Bool)]) async throws -> String? {
            var r = try await removal([line, "other words"])
            for (word, shift) in clicks { r.click(try place(word, in: r), shift: shift) }
            return pickedWords(r)
        }
        let cases: [([(String, Bool)], String?, String)] = [
            ([("two", false)], "two", "a click picks a word"),
            ([("two", false), ("four", false)], "four", "another click picks that one instead"),
            ([("two", false), ("four", true)], "two three — four", "shift takes in everything between"),
            ([("four", false), ("two", true)], "two three — four", "backward too"),
            ([("two", false), ("three", true), ("five", true)], "two three — four five", "shift again takes in more after"),
            ([("two", false), ("three", true), ("one", true)], "one, two three", "or before"),
            ([("two", false), ("four", true), ("two", true)], "three — four", "a picked word at the start is dropped alone"),
            ([("two", false), ("four", true), ("four", true)], "two three", "so is one at the end"),
            ([("one", false), ("five", true), ("three", true)], "one, two", "from the middle, what stands before it stays"),
            ([("two", false), ("two", true)], nil, "the only word picked is dropped"),
        ]
        for (clicks, expected, why) in cases {
            let found = try await after(clicks)
            XCTAssertEqual(found, expected, why)
        }
        var r = try await removal([line, "other words"])
        r.click(try place("two", in: r))
        r.click(try place("other", turn: 1, in: r), shift: true)
        XCTAssertEqual(r.picked?.turn, 1)
        XCTAssertEqual(pickedWords(r), "other", "a phrase stays within one turn")
    }

    func testC5_labelsAndTokensCantBePicked() async throws {
        let transcript = try await deidentified(["Therapist: Hi [FIRST_NAME_1], it's [DATE_1]/[DATE_2].", "Client: Dr. [LAST_NAME_1]'s, yes"])
        let lines = ["Hi [FIRST_NAME_1], it's [DATE_1]/[DATE_2].", "Dr. [LAST_NAME_1]'s, yes"]
        var r = Removal(transcript)
        var tokens: [String] = []
        for turn in lines.indices {
            let pieces = r.pieces(ofTurn: turn)
            // Joined they are the words, without the label, so no click can be on one.
            XCTAssertEqual(pieces.map(\.text).joined(), lines[turn])
            for (i, piece) in pieces.enumerated() where piece.kind != .word {
                if piece.kind == .token { tokens.append(piece.text) }
                r.click(Removal.Place(turn: turn, piece: i))
                XCTAssertNil(r.asked, "“\(piece.text)” was picked")
                XCTAssertNil(r.picked)
            }
            XCTAssertFalse(pieces.contains { $0.kind == .word && $0.text.contains("_") }, "part of a token can be picked: \(pieces.map(\.text))")
        }
        XCTAssertEqual(tokens, ["[FIRST_NAME_1]", "[DATE_1]", "[DATE_2]", "[LAST_NAME_1]"])
        for typed in ["FIRST_NAME_1", "[FIRST_NAME_1]", "Therapist", "NAME"] {
            r.type(typed)
            XCTAssertEqual(r.asked?.hits.count ?? 0, 0, "“\(typed)” was found in a label or a token")
            XCTAssertEqual(r.asked?.offers.count ?? 0, 0, "“\(typed)” was found in a label or a token")
            r.remove()
        }
        XCTAssertEqual(r.transcript, transcript, "nothing changed")

        // Nor taken in between two words.
        r = try await removal(["one [DATE_1] two"])
        r.click(try place("one", in: r))
        r.click(try place("two", in: r), shift: true)
        XCTAssertEqual(pickedWords(r), "one")
        r.remove()
        XCTAssertEqual(words(r), ["[REMOVED_1] [DATE_1] two"])
    }

    func testC5_piecesAreExactlyTheText() async throws {
        let hard = ["  two  spaces, and a tab\there ", "…well—I—“don't” know?! 5'10\", 24/7, P.T.", "[DATE_1][DATE_2]x[PHONE_1]", "e\u{301}😀 — ok", "-- - —", "it's James's and the boys'"]
        let transcript = try await deidentified(hard.map { "Client: \($0)" })
        XCTAssertEqual(transcript.lines.count, hard.count)
        let r = Removal(transcript)
        for (i, line) in transcript.lines.enumerated() {
            XCTAssertEqual(r.pieces(ofTurn: i).map(\.text).joined(), line.words)
            XCTAssertEqual(squeezed(line.words), squeezed(hard[i]), "de-identifying changed words it found nothing in")
        }
    }

    // MARK: searching

    func testC5_whatIsOnlyInsideWordsIsListedToBeTicked() async throws {
        var r = try await removal(["Castlebridge is far. The newcastle train, Castlebridge's own.", "No castles"])
        r.type("castl")
        XCTAssertEqual(r.asked?.found, 0)
        XCTAssertEqual(r.asked?.hits, [])
        XCTAssertEqual(Set(r.asked?.offers.map { "\($0.word.lowercased()) \($0.count)" } ?? []), ["castlebridge 2", "newcastle 1", "castles 1"])
        XCTAssertEqual(r.asked?.offers.contains { $0.isTicked }, false)
        XCTAssertEqual(r.asked?.places.count, 4, "each is lit up")
        XCTAssertEqual(r.asked?.current, 0, "the first is outlined")
        let before = r.transcript
        r.remove()
        XCTAssertEqual(r.transcript, before, "nothing is ticked, so nothing goes")

        r.type("castl")
        let id = try XCTUnwrap(r.asked?.offers.first { $0.word.lowercased() == "castlebridge" }?.id)
        r.tick(id, true)
        XCTAssertEqual(r.asked?.hits.count, 2)
        r.remove()
        XCTAssertEqual(words(r), ["[REMOVED_1] is far. The newcastle train, [REMOVED_1]'s own.", "No castles"])
    }

    /// Half the words have any two letters in them; a client can still be called Jo.
    func testC5_oneOrTwoLettersFindOnlyWholeWords() async throws {
        let cases: [(String, String, Int, Set<String>)] = [
            ("jo", "Joanna met Major.", 0, []),
            ("joa", "Joanna met Major.", 0, ["joanna 1"]),
            ("ajo", "Joanna met Major.", 0, ["major 1"]),
            ("jo", "Joanna met Jo. Major did too.", 1, []),
            ("j", "Joanna met Major.", 0, []),
            ("j", "Joanna met J. Major did too.", 1, []),
        ]
        for (typed, line, found, expected) in cases {
            var r = try await removal([line])
            r.type(typed)
            let what = "“\(typed)” in “\(line)”"
            XCTAssertEqual(r.asked?.found, found, what)
            XCTAssertEqual(Set(offered(r)), expected, what)
            XCTAssertEqual(r.asked?.places.count, found + expected.count, "\(what): what isn't offered isn't lit up")
        }
    }

    func testC5_whatIsNotThereSaysSoAndNothingTypedAsksNothing() async throws {
        var r = try await removal(["Sam came."])
        r.type("zebra")
        let asked = try XCTUnwrap(r.asked, "a search that finds nothing still answers")
        XCTAssertEqual(asked.found, 0)
        XCTAssertEqual(asked.offers, [])
        XCTAssertEqual(asked.places, [])
        XCTAssertEqual(asked.phrase, "zebra")
        r.pressReturn(inSearchField: true); r.step(by: 1); r.step(by: -1); r.remove()       // no harm done
        XCTAssertEqual(words(r), ["Sam came."])
        XCTAssertFalse(r.canUndo)
        for nothing in ["", "   ", "?!"] {
            r.type(nothing)
            XCTAssertNil(r.asked, "“\(nothing)” asks for nothing")
        }
    }

    func testC5_theArrowsAndReturnStepThroughThePlaces() async throws {
        var r = try await removal(["Sam and Sam", "nobody", "Sam"])
        r.type("Sam")
        let places = try XCTUnwrap(r.asked?.places)
        XCTAssertEqual(places.map(\.turn), [0, 0, 2], "in the order they are read, on screen or not")
        guard places.count == 3 else { return }
        XCTAssertLessThan(places[0].pieces.lowerBound, places[1].pieces.lowerBound)
        var seen = [r.asked?.current]
        for _ in 0..<3 { r.step(by: 1); seen.append(r.asked?.current) }
        XCTAssertEqual(seen, [0, 1, 2, 0], "round again at the end")
        r.step(by: -1)
        XCTAssertEqual(r.asked?.current, 2)
        r.pressReturn(inSearchField: true)
        XCTAssertEqual(r.asked?.current, 0, "Return in the search field goes to the next one")
        XCTAssertEqual(words(r), ["Sam and Sam", "nobody", "Sam"], "and never removes")
        r.step(by: 1)
        r.type("Sam's")
        XCTAssertEqual(r.asked?.places.count, 3)
        XCTAssertEqual(r.asked?.current, 0, "another search starts at its first")
    }

    func testC5_returnRemovesWhatIsPickedAndEscapeCancels() async throws {
        var r = try await removal(["Sam came."])
        r.click(try place("Sam", in: r))
        r.cancel()
        XCTAssertNil(r.asked)
        XCTAssertNil(r.picked)
        r.type("Sam")
        r.cancel()
        XCTAssertNil(r.asked)
        XCTAssertEqual(r.typed, "")
        XCTAssertEqual(words(r), ["Sam came."])
        r.click(try place("Sam", in: r))
        r.pressReturn(inSearchField: false)
        XCTAssertEqual(words(r), ["[REMOVED_1] came."])
    }

    func testC5_shiftClickCarriesOnFromASearch() async throws {
        let turns = ["At Castlebridge Analytics we met.", "Fine by me."]
        func after(_ typed: String, _ word: String, turn: Int = 0) async throws -> (String?, String) {
            var r = try await removal(turns)
            r.type(typed)
            r.click(try place(word, turn: turn, in: r), shift: true)
            return (pickedWords(r), r.typed)
        }
        let onIt = try await after("castlebridge", "Castlebridge")
        XCTAssertEqual(onIt.0, "Castlebridge", "on the word found, it picks it")
        XCTAssertEqual(onIt.1, "", "what is picked takes the search's place")
        let inside = try await after("Castle", "Analytics")
        XCTAssertEqual(inside.0, "Castlebridge Analytics", "on another in the turn, all between them, also from a word it is only inside")
        let before = try await after("analytics", "At")
        XCTAssertEqual(before.0, "At Castlebridge Analytics")
        let elsewhere = try await after("Castlebridge", "Fine", turn: 1)
        XCTAssertEqual(elsewhere.0, "Fine", "in a turn where it isn't found, only that word")
        var r = try await removal(turns)
        r.type("Castlebridge")
        r.click(try place("met", in: r))
        XCTAssertEqual(pickedWords(r), "met", "a plain click starts afresh")
        XCTAssertEqual(r.typed, "")
    }

    // MARK: tokens and undo

    func testC5_eachRemovalGetsItsOwnTokenAndUndoTakesTheLatestBackFirst() async throws {
        var r = try await removal(["Sam met Priya and Theo.", "Theo's Sam."])
        var steps = [r.transcript]
        for name in ["Sam", "Priya", "Theo"] {
            r.type(name)
            r.remove()
            steps.append(r.transcript)
        }
        XCTAssertEqual(words(r), ["[REMOVED_1] met [REMOVED_2] and [REMOVED_3].", "[REMOVED_3]'s [REMOVED_1]."])
        XCTAssertEqual(r.removedCount, 5)
        for step in steps.dropLast().reversed() {
            XCTAssertTrue(r.canUndo)
            r.undo()
            XCTAssertEqual(r.transcript, step)
        }
        XCTAssertFalse(r.canUndo)
        XCTAssertEqual(r.removedCount, 0)
        r.undo()        // no harm done
        XCTAssertEqual(r.transcript, steps[0])

        // After an undo, a new removal still can't be taken for an earlier one.
        r.type("Sam"); r.remove(); r.type("Priya"); r.remove(); r.undo(); r.type("Theo"); r.remove()
        let first = try XCTUnwrap(words(r).first), theo = try XCTUnwrap(first.components(separatedBy: " and ").last)
        XCTAssertTrue(first.hasPrefix("[REMOVED_1] met Priya and [REMOVED_"), first)
        XCTAssertNotEqual(theo, "[REMOVED_1].")
    }

    func testC5_nothingElseCanBeChanged() async throws {
        let before = try await deidentified(["Therapist: Hi Sam.", "Client: Hello, [FIRST_NAME_1] here.", "Therapist: Good."])
        var r = Removal(before)
        r.type("Sam")
        r.remove()
        XCTAssertEqual(r.transcript.lines.map(\.speaker), [.therapist, .client, .therapist])
        XCTAssertEqual(r.transcript.text, "Therapist: Hi [REMOVED_1].\nClient: Hello, [FIRST_NAME_1] here.\nTherapist: Good.")
        XCTAssertEqual(r.transcript.namesFound, before.namesFound)
    }

    /// Any word of a whole hour, not only those in the cases above: once it
    /// is removed it is nowhere, and every other word is where it was.
    func testC5_aRemovedWordIsGoneFromAWholeSession() async throws {
        let lines = try fixture("sessions/08-full-session-60min.txt").split(separator: "\n").map(String.init)
        let start = Removal(try await deidentified(lines))
        XCTAssertEqual(start.transcript.lines.count, lines.count)
        func bare(_ word: some StringProtocol) -> String {
            var w = word.lowercased().trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            for ending in ["'s", "’s"] where w.hasSuffix(ending) { w.removeLast(2) }
            return w
        }
        func cut(_ r: Removal) -> [String] {
            r.transcript.lines.flatMap { $0.words.split { $0.isWhitespace || $0 == "—" }.map(bare) }.filter { !$0.isEmpty }
        }
        let all = cut(start), distinct = Array(Set(all)).sorted().filter { $0.count > 3 && !$0.hasSuffix("s") }
        guard distinct.count > 500 else { return XCTFail("the hour's words aren't there: \(distinct.count)") }
        for word in stride(from: 0, to: distinct.count, by: distinct.count / 25).map({ distinct[$0] }) {
            var r = start
            r.type(word)
            // An es is a plural only after such an ending.
            let same = [word, word + "s"] + (["x", "z", "ch", "sh"].contains { word.hasSuffix($0) } ? [word + "es"] : [])
            XCTAssertEqual(r.asked?.found, all.filter { same.contains($0) }.count, word)
            r.remove()
            XCTAssertEqual(cut(r).filter { !$0.hasPrefix("removed_") }, all.filter { !same.contains($0) }, "after removing “\(word)”")
        }

        // Two words of it typed as one: found wherever they stand together,
        // neither being half of a longer word.
        let pairs = start.transcript.lines.flatMap { $0.words.matches(of: #/ ([a-z]{4,}) ([a-z]{4,}) /#).map { (String($0.output.1), String($0.output.2)) } }
        guard pairs.count > 300 else { return XCTFail("the hour's words aren't there: \(pairs.count)") }
        for (one, two) in stride(from: 0, to: pairs.count, by: pairs.count / 15).map({ pairs[$0] }) {
            var r = start
            r.type(one + two)
            for offer in r.asked?.offers ?? [] where letters(offer.word) == one + two { r.tick(offer.id, true) }
            XCTAssertGreaterThan(r.asked?.hits.count ?? 0, 0, "“\(one + two)” isn't found as “\(one) \(two)”")
            r.remove()
            let together = try Regex(" " + one + " " + two + " ").ignoresCase()
            XCTAssertFalse(r.transcript.text.contains(together), "“\(one) \(two)” is still there")
        }
    }
}
