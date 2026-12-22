import SoapcapDeidentify
import XCTest
@testable import SoapcapUI

/// The view's side of picking a word: what a click on one passes on. macOS
/// delivers no clicks to a window that isn't on screen, so the click itself
/// is for a person to try.
@MainActor
final class TranscriptWordTests: XCTestCase {
    func testAWordsLinkComesBackAsItsPlaceAndNothingElseDoes() {
        let place = Removal.Place(turn: 12, piece: 40)
        XCTAssertEqual(TurnText.place(TurnText.link(place)), place)
        for other in ["https://example.com/12.40", "relay-word:12", "relay-word:a.b"] {
            XCTAssertNil(TurnText.place(URL(string: other)!), other)
        }
    }
}
