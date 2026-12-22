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
}
