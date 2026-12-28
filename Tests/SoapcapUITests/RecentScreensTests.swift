import AppKit
import SoapcapCore
import SoapcapDeidentify
import SwiftUI
import XCTest
@testable import SoapcapUI

/// The window with recent transcripts in it, off screen: the tag field's keys
/// and clicks, what one transcript's screen must not hand to the next, and what
/// the screens say.
@MainActor final class RecentScreensTests: XCTestCase {
    private let pasteboard = NSPasteboard.withUniqueName()
    private let defaults = MemoryDefaults()
    /// A Tuesday afternoon.
    private let now = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 12, hour: 13, minute: 55))!
    private var m: SessionModel!
    private var screen: OffScreen!
    /// Today's sessions of 11:00 and 9:00, and one on its last day.
    private var eleven = UUID(), nine = UUID(), old = UUID()

    override func setUp() async throws {
        defaults.set(AppVersion.current.marketing, forKey: SessionSettings.Key.betaNoticeSeen)
        m = SessionModel(pasteboard: pasteboard, makeCapture: { FakeCapture() }, now: { [now] in now },
                         settings: SessionSettings(defaults: defaults), deidentifying: FakeDeidentifier(),
                         setup: ModelSetup(download: { _ in }, verify: {}, presence: { .complete }, defaults: MemoryDefaults(), delete: {}),
                         launcher: Launcher(appURL: { _ in nil }, openApp: { _ in }, openPage: { _ in }), checks: { [] })
        eleven = try await add(daysAgo: 0, hour: 11, minutes: 49, tags: ["Sleep"])
        nine = try await add(daysAgo: 0, hour: 9, minutes: 53, tags: ["Anxiety"])
        old = try await add(daysAgo: 7, hour: 15, minutes: 47, tags: ["Anxiety", "Anger"])
        screen = OffScreen(ContentView().environmentObject(m).defaultAppStorage(defaults), size: NSSize(width: 640, height: 600))
        await screen.settle(0.3)
    }

    override func tearDown() async throws {
        screen = nil
        m.endEverything()
        pasteboard.releaseGlobally()
    }

    /// One long enough to scroll.
    private func add(daysAgo: Int, hour: Int, minutes: Int, tags: [String]) async throws -> UUID {
        let day = Calendar.current.date(byAdding: .day, value: -daysAgo, to: now)!
        let began = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: day)!
        let words = (1...80).map { "Client: Line \($0) of what was said at \(hour)." }.joined(separator: "\n")
        var session = KeptSession(details: .init(began: began, stopped: began + Double(minutes * 60), seconds: minutes * 60, lineTimes: [], tags: tags))
        session.transcript = try await Deidentifier(detector: ScriptedDetector()).transcript(words)
        m.recent.add(session)
        return session.id
    }

    private func tags(_ id: UUID) -> [String] { m.recent[id]?.details.tags ?? [] }

    /// Opens the tag field of the 11:00 session, from the list unless another
    /// screen with its + Tag is up.
    private func openField() async {
        if m.phase != .transcript { m.showRecent() }
        await screen.settle(0.3)
        await screen.press("Add a tag to Today 11:00 AM")
        await screen.settle(0.3)
        XCTAssertNotNil(screen.tagField?.currentEditor(), "the field hasn't the keyboard")
    }

    private func returnKey() async { await screen.key("\r", code: 36) }
    private func tabKey() async { await screen.key("\t", code: 48) }
    private func deleteKey() async { await screen.key("\u{7F}", code: 51) }
    private func escapeKey() async { await screen.key("\u{1B}", code: 53) }
    private func downKey() async { await screen.key("\u{F701}", code: 125) }
    private func upKey() async { await screen.key("\u{F700}", code: 126) }
    private func leftKey() async { await screen.key("\u{F702}", code: 123) }

    // MARK: the tag field

    func testReturnAndTabTakeWhatTheFieldShows() async {
        await openField()
        await screen.type("an")
        XCTAssertEqual(screen.tagField?.stringValue, "Anxiety")
        XCTAssertEqual(screen.tagField?.currentEditor()?.selectedRange, NSRange(location: 2, length: 5), "what was filled in isn't marked")
        await returnKey()
        XCTAssertEqual(tags(eleven), ["Sleep", "Anxiety"])
        XCTAssertEqual(screen.tagField?.stringValue, "", "the field doesn't wait for the next")

        await screen.type("an")
        XCTAssertEqual(screen.tagField?.stringValue, "Anger", "a tag it already has is offered")
        await tabKey()
        XCTAssertEqual(tags(eleven), ["Sleep", "Anxiety", "Anger"])

        await returnKey()
        XCTAssertNil(screen.tagField, "Return on the empty field doesn't close it")
    }

    func testTypingOnOverridesWhatWasFilledIn() async {
        await openField()
        await screen.type("an")
        await screen.type("g")
        XCTAssertEqual(screen.tagField?.stringValue, "Anger")
        await screen.type("lia")
        XCTAssertEqual(screen.tagField?.stringValue, "anglia")
        await returnKey()
        XCTAssertEqual(tags(eleven), ["Sleep", "anglia"])
    }

    func testDeleteDropsTheFilledPartSoThatReturnTakesWhatWasTyped() async {
        await openField()
        await screen.type("an")
        await deleteKey()
        XCTAssertEqual(screen.tagField?.stringValue, "an")
        await returnKey()
        XCTAssertEqual(tags(eleven), ["Sleep", "an"])
    }

    func testTheArrowsPickAnother() async {
        await openField()
        await screen.type("an")
        await downKey()
        XCTAssertEqual(screen.tagField?.stringValue, "Anger")
        await upKey()
        await upKey()
        XCTAssertEqual(screen.tagField?.stringValue, "an", "above the first is what was typed")
        await downKey()
        await downKey()
        await returnKey()
        XCTAssertEqual(tags(eleven), ["Sleep", "Anger"])
    }

    func testEscapeDropsWhatIsTypedAndThenCloses() async {
        await openField()
        await screen.type("an")
        await escapeKey()
        XCTAssertEqual(screen.tagField?.stringValue, "")
        await escapeKey()
        XCTAssertNil(screen.tagField)
        XCTAssertEqual(tags(eleven), ["Sleep"])
    }

    func testAClickElsewhereKeepsWhatTheFieldShows() async {
        await openField()
        await screen.type("an")
        await screen.click(x: 300, y: 500)
        XCTAssertNil(screen.tagField)
        XCTAssertEqual(tags(eleven), ["Sleep", "Anxiety"])
    }

    /// The list and the row's tags are part of the field: clicking in them
    /// mustn't also keep what the field happens to show. A made-up click
    /// doesn't reach a SwiftUI button off screen, so each is clicked, for the
    /// field to see, and then pressed, for what the button does.
    func testAClickInTheListOrOnATagLeavesTheFieldAlone() async {
        await openField()
        await screen.type("an")
        await screen.click("Anger")
        XCTAssertEqual(tags(eleven), ["Sleep"], "the click in the list kept what the field showed")
        XCTAssertNotNil(screen.tagField)
        await screen.press("Anger")
        XCTAssertEqual(tags(eleven), ["Sleep", "Anger"])

        await screen.type("an")
        await screen.click("Remove tag Sleep, Today 11:00 AM")
        XCTAssertEqual(tags(eleven), ["Sleep", "Anger"], "the click on a tag kept what the field showed")
        await screen.press("Remove tag Sleep, Today 11:00 AM")
        XCTAssertEqual(tags(eleven), ["Anger"])
        XCTAssertNotNil(screen.tagField, "taking a tag off closed the field")
        XCTAssertEqual(screen.tagField?.stringValue, "Anxiety", "what was being typed is gone")
    }

    func testEditingInTheMiddleOfATagLeavesTheCursorThere() async throws {
        await openField()
        await screen.type("intke")
        let field = try XCTUnwrap(screen.tagField)
        func cursor() -> NSRange? { field.currentEditor()?.selectedRange }
        await leftKey()
        await leftKey()
        await screen.type("ab")
        XCTAssertEqual(field.stringValue, "intabke")
        XCTAssertEqual(cursor(), NSRange(location: 5, length: 0))
        await deleteKey()
        await deleteKey()
        XCTAssertEqual(field.stringValue, "intke")
        XCTAssertEqual(cursor(), NSRange(location: 3, length: 0))

        // One cut to its longest in the middle too.
        await escapeKey()
        await screen.type("abcdefghijklmnopqrstuvwx")
        await leftKey()
        await leftKey()
        await leftKey()
        await screen.type("Z")
        XCTAssertEqual(field.stringValue, "abcdefghijklmnopqrstuZvw")
        XCTAssertEqual(cursor(), NSRange(location: 22, length: 0))
    }

    /// An accent typed over what was filled in stays being made until its
    /// letter comes.
    func testAnAccentedLetterBeingMadeIsLeftAlone() async throws {
        await openField()
        await screen.type("an")
        let text = try XCTUnwrap(screen.tagField?.currentEditor() as? NSTextView)
        text.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        // The field is drawn again meanwhile, as when something changes elsewhere.
        m.recent.addTag("Intake", to: nine)
        await screen.settle(0.3)
        XCTAssertTrue(text.hasMarkedText(), "the accent was taken out from under the keyboard")
        text.insertText("é", replacementRange: NSRange(location: NSNotFound, length: 0))
        await screen.settle(0.3)
        XCTAssertEqual(screen.tagField?.stringValue, "ané")
        await returnKey()
        XCTAssertEqual(tags(eleven), ["Sleep", "ané"])
    }

    // MARK: one transcript's screen and the next

    private func openEleven() async {
        m.open(eleven)
        await screen.settle(0.4)
    }

    /// Another transcript directly from the one that is open, as “Open it”
    /// in the strip above does.
    private func openNine() async {
        m.open(nine)
        await screen.settle(0.5)
    }

    private func search(_ text: String) async throws {
        let field = try XCTUnwrap(screen.searchField)
        screen.window.makeFirstResponder(field)
        await screen.settle()
        await screen.type(text)
    }

    func testASearchStillWaitingIsNotMadeInTheNextTranscript() async throws {
        await openEleven()
        try await search("said")
        XCTAssertEqual(m.removal?.typed, "", "the search didn't wait, so this shows nothing")
        await openNine()
        XCTAssertEqual(m.removal?.typed, "")
        XCTAssertEqual(screen.searchField?.stringValue, "")
    }

    func testTheCursorDoesNotStayInTheSearchField() async throws {
        await openEleven()
        try await search("said")
        await screen.settle(0.4)
        await openNine()
        XCTAssertFalse(screen.window.firstResponder is NSTextView, "keys typed now would search the next transcript")
    }

    func testTheNextTranscriptStartsAtItsTop() async throws {
        await openEleven()
        let top = try XCTUnwrap(screen.scroller).documentVisibleRect.minY
        let scroller = try XCTUnwrap(screen.scroller)
        scroller.contentView.scroll(to: NSPoint(x: 0, y: top + 600))
        scroller.reflectScrolledClipView(scroller.contentView)
        await screen.settle(0.3)
        XCTAssertGreaterThan(scroller.documentVisibleRect.minY, top + 300, "it didn't scroll, so this shows nothing")
        await openNine()
        XCTAssertEqual(try XCTUnwrap(screen.scroller).documentVisibleRect.minY, top, accuracy: 1)
    }

    func testATagBeingTypedStaysWithItsTranscript() async {
        await openEleven()
        await openField()
        await screen.type("an")
        await openNine()
        XCTAssertNil(screen.tagField, "the field is open on the next transcript")
        XCTAssertEqual(tags(eleven), ["Sleep", "Anxiety"])
        XCTAssertEqual(tags(nine), ["Anxiety"])
        await screen.type("x")
        await returnKey()
        XCTAssertEqual(tags(nine), ["Anxiety"])
    }

    /// The line under the text to be copied, and the copy button, each name
    /// the session they mean, going from one transcript to the other.
    func testTheCopiedLineNamesTheSessionThatWasCopied() async {
        m.service = .claude
        m.settings.accountCovered(.claude)
        func said() -> String { screen.words.joined(separator: "\n").replacingOccurrences(of: "\u{202F}", with: " ") }
        func handOff(_ id: UUID) async {
            m.open(id)
            await screen.settle(0.3)
            m.go(to: .handoff)
            await screen.settle(0.3)
        }

        await handOff(eleven)
        await screen.press("Copy 11:00 AM session and open Claude")
        XCTAssertTrue(said().contains("Copied the 11:00 AM session (Today)."), said())

        await handOff(nine)
        XCTAssertTrue(said().contains("The clipboard holds what you copied from the Today 11:00 AM session."), said())
        XCTAssertFalse(said().contains("Copied the 9:00 AM session"), said())
        XCTAssertFalse(screen.buttons.contains { $0.contains("11:00") }, "a button for the other session: \(screen.buttons)")
        await screen.press("Copy 9:00 AM session and open Claude")
        XCTAssertTrue(said().contains("Copied the 9:00 AM session (Today)."), said())
        XCTAssertFalse(said().contains("Copied the 11:00 AM session"), said())

        await handOff(eleven)
        XCTAssertTrue(said().contains("The clipboard holds what you copied from the Today 9:00 AM session."), said())
        XCTAssertFalse(said().contains("Copied the 11:00 AM session"), said())
    }

    // MARK: what VoiceOver is given

    func testTheRowsTheirStatesAndTheirTagsAreNamed() async {
        m.showRecent()
        await screen.settle(0.3)
        let said = screen.words.map { $0.replacingOccurrences(of: "\u{202F}", with: " ") }
        for words in ["Today 11:00 AM, 49 min, To hand off", "Tue, Jan 5 3:00 PM, 47 min, Last day", "To hand off", "Last day",
                      "Open Today 11:00 AM", "Remove tag Sleep, Today 11:00 AM", "Add a tag to Today 11:00 AM", "Delete Today 11:00 AM…"] {
            XCTAssertTrue(said.contains(words), "no “\(words)” in \(said)")
        }
    }

    func testThePillSaysHowManyWaitAlsoWhereItShowsNoNumber() async {
        for narrow in [false, true] {
            let pill = OffScreen(RecentButton(m: m, narrow: narrow), size: NSSize(width: 200, height: 40))
            await pill.settle()
            XCTAssertEqual(pill.buttons, ["Recent transcripts, 3 to hand off, 1 on its last day"])
        }
    }
}
