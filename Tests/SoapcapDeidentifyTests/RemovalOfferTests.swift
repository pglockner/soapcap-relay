import XCTest
@testable import SoapcapDeidentify

final class RemovalOfferTests: XCTestCase {
    private struct FindsNothing: PIIDetector {
        func spans(in text: String) async throws -> [Span] { [] }
    }

    func testAPhrasesNamesAlsoOfferTheWordsJoinedToThem() async throws {
        let transcript = try await Deidentifier(detector: FindsNothing())
            .transcript("Client: Pat Smith called. Mrs. Smith-Jones did not.\nClient: Smithson did.")
        var removal = Removal(transcript)
        removal.type("Pat Smith")
        XCTAssertEqual(removal.asked?.found, 1)
        XCTAssertEqual(removal.asked?.offers.map(\.word), ["Smith-Jones"])
        XCTAssertEqual(removal.asked?.offers.first?.isTicked, false)
        removal.tick("Smith-Jones", true)
        removal.remove()
        XCTAssertEqual(removal.transcript.text, "Client: [REMOVED_1] called. Mrs. [REMOVED_1] did not.\nClient: Smithson did.")
    }

    /// With no capital anywhere neither word is known as a name. The words are
    /// still there, so saying the phrase isn't would be wrong.
    func testAPhraseWhoseWordsOnlyStandApartInSmallLettersOffersThem() async throws {
        let transcript = try await Deidentifier(detector: FindsNothing()).transcript("Client: then pat came, and smith did too.")
        var removal = Removal(transcript)
        removal.type("pat smith")
        XCTAssertEqual(removal.asked?.found, 0)
        XCTAssertEqual(removal.asked?.offers.map(\.word), ["pat", "smith"])
        XCTAssertEqual(removal.asked?.hits, [])
    }

    /// Half the words have any two letters in them, and lighting them all up is
    /// slow. A client can still be called Jo or Al.
    func testOneOrTwoLettersFindOnlyWholeWords() async throws {
        let transcript = try await Deidentifier(detector: FindsNothing()).transcript("Client: Jo and Al met Joanna. Also Major.")
        var removal = Removal(transcript)
        for name in ["Jo", "Al"] {
            removal.type(name)
            XCTAssertEqual(removal.asked?.found, 1, name)
            XCTAssertEqual(removal.asked?.offers, [], name)
        }
        removal.type("an")
        XCTAssertEqual(removal.asked?.places, [], "two letters inside words offer nothing")
        removal.type("ajo")
        XCTAssertEqual(removal.asked?.offers.map(\.word), ["Major"], "three do")
    }

    func testASearchStartsAtTheFirstPlaceFoundNotAtAnOfferBeforeIt() async throws {
        let transcript = try await Deidentifier(detector: FindsNothing())
            .transcript("Client: Doom was on.\nClient: Then Chocolate Doom, and Doom again.")
        var removal = Removal(transcript)
        removal.type("chocolate doom")
        let asked = try XCTUnwrap(removal.asked)
        XCTAssertEqual(asked.places.count, 3)
        XCTAssertEqual(asked.places[asked.current], asked.hits.first)
        removal.step(by: -1)
        XCTAssertEqual(removal.asked?.current, 0, "the offer before it is still a step away")
    }
}
