import XCTest
@testable import SoapcapUI

/// The edges of typing a tag that the field's own tests don't reach.
final class TagEntryTests: XCTestCase {
    private let tags = ["Anxiety", "Social anxiety", "Émotions"]

    private func finding(_ typed: String) -> [String] {
        tags.filter { $0.range(of: typed, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    private func typed(_ text: String, completing: Bool = true) -> TagEntry {
        var entry = TagEntry()
        for end in text.indices {
            entry.type(String(text[...end]), completing: completing, finding: finding)
        }
        return entry
    }

    /// Filled in by the tag's own spelling, capitals and accents aside; typed
    /// on, what was typed stays as it was typed.
    func testWhatWasTypedKeepsItsOwnSpelling() {
        var entry = typed("emo")
        XCTAssertEqual(entry.shown, "Émotions")
        XCTAssertEqual(entry.filledFrom, 3)
        entry.type("Émox", completing: true, finding: finding)
        XCTAssertEqual(entry.shown, "emox")
    }

    /// A tag in which a later word matches is listed, not filled in.
    func testAMatchInALaterWordIsNotFilledIn() {
        var entry = typed("social a")
        XCTAssertEqual(entry.shown, "Social anxiety")
        entry = typed("iety")
        XCTAssertEqual(entry.matches.first, "Anxiety")
        XCTAssertEqual(entry.shown, "iety")
    }

    func testTheFieldTakesNoMoreThanATagHolds() {
        let entry = typed(String(repeating: "a", count: 30), completing: false)
        XCTAssertEqual(entry.shown.count, RecentSessions.tagLength)
    }

    /// Moving the cursor into what was filled in makes it the typed text.
    func testMovingIntoTheFilledPartKeepsIt() {
        var entry = typed("anx")
        XCTAssertEqual(entry.press(.cursor, finding: finding), .pass)
        XCTAssertEqual(entry.press(.delete, finding: finding), .pass)
        XCTAssertEqual(entry.press(.enter, finding: finding), .add("Anxiety"))
    }

    func testOnAnEmptyFieldTabMovesOnAndReturnCloses() {
        var entry = TagEntry()
        XCTAssertEqual(entry.press(.tab, finding: finding), .pass)
        XCTAssertEqual(entry.press(.enter, finding: finding), .close)
        entry.type("  ", completing: true, finding: finding)
        XCTAssertEqual(entry.press(.enter, finding: finding), .close, "spaces are no tag")
    }
}
