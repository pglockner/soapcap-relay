import SoapcapDeidentify
import SwiftUI
import XCTest
@testable import SoapcapUI

@MainActor final class RemovalBarTests: XCTestCase {
    /// In a small window the bar was squashed, and its words spilled out of it.
    func testTheBarKeepsItsHeightWhenThereIsLittleRoom() async throws {
        let text = "Client: Castleford, Castlebridge, Castleton, Newcastle and Castlerock."
        var removal = Removal(try await Deidentifier(detector: ScriptedDetector()).transcript(text))
        removal.type("castle")
        let bar = NSHostingController(rootView: RemovalBar(removal: removal, searching: true, change: { _ in }, step: { _ in }))
        let roomy = bar.sizeThatFits(in: CGSize(width: 528, height: 1000)).height
        XCTAssertGreaterThan(roomy, 120)
        XCTAssertEqual(bar.sizeThatFits(in: CGSize(width: 528, height: 60)).height, roomy)
    }
}
