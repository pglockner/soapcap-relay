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
        func offered(_ r: Removal) -> [String] { (r.asked?.offers ?? []).map { "\($0.word.lowercased()) \($0.count)" } }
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
        // An ordinary word of the phrase isn't a name, and isn't offered.
        var r = try await removal(["We went to Castlebridge. I went to bed."])
        try ask(.pick("to", "Castlebridge"), of: &r)
        XCTAssertEqual(r.asked?.offers.map(\.word), [])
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
        let hard = ["  two  spaces, and a tab\there ", "…well—I—“don't” know?! 5'10\", 24/7, A.B.", "[DATE_1][DATE_2]x[PHONE_1]", "e\u{301}😀 — ok", "-- - —", "it's James's and the boys'"]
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
        r.type("Sa")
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
            let gone = all.filter { $0 == word || $0 == word + "s" }.count
            XCTAssertEqual(r.asked?.found, gone, word)
            r.remove()
            XCTAssertEqual(cut(r).filter { !$0.hasPrefix("removed_") }, all.filter { $0 != word && $0 != word + "s" }, "after removing “\(word)”")
        }
    }
}
